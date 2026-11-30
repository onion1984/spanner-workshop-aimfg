[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 6](./06-multimodal-queries.md) &nbsp;|&nbsp; [Next: Step 8 →](./08-cleanup.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · **7. Query Tuning** · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 7: Graph Query Best Practices & Execution Plan Profiling

⏱️ **Estimated time:** ~20 min

> [!NOTE]
> **Companion SQL script:** [`sql/05_query_tuning_before_after.sql`](../sql/05_query_tuning_before_after.sql) — Before/After execution plan tuning benchmarks (Exercises 7.1–7.6).

In Spanner Graph, small structural differences in `MATCH` and `NEXT` statements can be the difference between scanning **12 rows** vs. scanning **12,000+ rows**.

In **Spanner Studio**, after running each **Before** and **After** query below, click the **Explanation** tab (next to **Results**) to inspect:

- **Rows Scanned** vs. **Rows Returned** (at the top summary bar and on each operator card)
- **Scan Type & `Full scan: true`**: Look for unwanted full table/index scans vs. targeted prefix seeks (`SeekableKeySize >= 1`)
- **Join Operators**: `Distributed Cross Apply` (targeted index seeks per input row) vs. `Hash Join` (bulk set-based scan + hash probe)

## Exercise 7.1: Selective Anchor Ordering & Sargable Prefix Seeks

Wrapping a key column in `LOWER(a.asset_tag)` and leading with an unselective pattern prevents Spanner from seeking `AssetByTag`, forcing a full scan across all 3,054 `ConceptRelation` edges.

### Before (Full Scan — ~3,107 rows scanned)

```sql
GRAPH MfgOntologyGraph
MATCH (eq:Concept)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept),
      (a:Asset)-[:InstanceOf]->(eq:Concept)
WHERE LOWER(a.asset_tag) = 'rob-6ax-01'
RETURN a.asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;
```

### After (Selective Prefix Seek — ~12 rows scanned, 259x reduction!)

```sql
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
      -[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN a.asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;
```

```text
Metric         Before (7.1)    After (7.1)    Improvement
Rows Scanned   3,107           12             259x fewer rows scanned
Scan Operator  Full Index Scan AssetByTag Seek Eliminated full scan
```

## Exercise 7.2: Eliminating Multi-Arm Star Query Cartesian Explosions

Hub concept `DOM-GENERAL-ALARM` has **6 incoming symptoms** AND **2,000 outgoing telemetry signals**. Querying both arms in one comma-separated `MATCH` produces a **$6 \times 2,000 = 12,000$-row Cartesian product** before aggregating!

### Before (Cartesian Product — ~12,013 rows scanned)

```sql
GRAPH MfgOntologyGraph
MATCH (sym:Concept)-[r1:RelatedTo {rel_type: 'IS_A'}]->(hub:Concept {concept_code: 'DOM-GENERAL-ALARM'}),
      (hub)-[r2:RelatedTo {rel_type: 'MONITORS'}]->(sig:Concept)
RETURN
  hub.concept_code,
  COUNT(DISTINCT sym.concept_id) AS symptom_count,
  COUNT(DISTINCT sig.concept_id) AS signal_count;
```

### After (Chained `NEXT` + Early `GROUP BY` — ~2,008 rows scanned, 6x reduction!)

Collapse each arm independently across `NEXT` stages ($6 + 2,000$ instead of $6 \times 2,000$):

```sql
GRAPH MfgOntologyGraph
MATCH (hub:Concept {concept_code: 'DOM-GENERAL-ALARM'})
      <-[r1:RelatedTo {rel_type: 'IS_A'}]-(sym:Concept)
RETURN hub, COUNT(DISTINCT sym.concept_id) AS symptom_count
GROUP BY hub
NEXT
MATCH (hub:Concept)-[r2:RelatedTo {rel_type: 'MONITORS'}]->(sig:Concept)
RETURN
  hub.concept_code,
  symptom_count,
  COUNT(DISTINCT sig.concept_id) AS signal_count
GROUP BY hub.concept_code, symptom_count;
```

```text
Metric         Before (7.2)    After (7.2)    Improvement
Rows Scanned   12,013          2,008          6x fewer rows scanned
Elapsed Time   ~69 ms          ~40 ms         ~42% lower latency
```

## Exercise 7.3: Always Re-Specify Node Labels Across `NEXT`

In graphs with multiple node tables (or polymorphic edges), omitting `:Concept` on a bound variable `eq` inside a subsequent `NEXT MATCH (eq)-...` can force Spanner to generate a **`Distributed Union`** across unrelated node tables. Always re-specify the label explicitly:

### Before (Unlabeled Variable After `NEXT`)

```sql
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
RETURN a.asset_tag, eq
NEXT
MATCH (eq)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;
```

### After (Explicit Label Re-Specified Across `NEXT`)

```sql
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
RETURN a.asset_tag, eq
NEXT
MATCH (eq:Concept)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;
```

## Exercise 7.4: Bounding Super-Node Fan-Out (`is_hub = FALSE` & `IS_FIRST`)

Starting from `ALM-SRV-410`, an unbounded 2-hop traversal walks into hub `DOM-GENERAL-ALARM` and fans out across all **2,000** synthetic telemetry registers!

### Before (Unbounded Hub Explosion — ~2,002 rows scanned)

```sql
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      -[r:RelatedTo]->{1,2}(neighbor:Concept)
RETURN COUNT(DISTINCT neighbor.concept_id) AS reachable_concepts;
```

### After A (Deterministic Hub Exclusion via `is_hub = FALSE` — ~4 rows scanned, 500x reduction!)

```sql
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      ((c:Concept WHERE c.is_hub = FALSE)-[r:RelatedTo]->(next_c:Concept WHERE next_c.is_hub = FALSE)){1,2}(neighbor:Concept)
RETURN COUNT(DISTINCT neighbor.concept_id) AS reachable_concepts;
```

### After B (Per-Node Edge Sampling Inside Quantified Paths via `IS_FIRST`)

When you *do* want to sample up to `k` highest-confidence neighbors per node without excluding hubs completely, use `FILTER IS_FIRST(5) OVER (PARTITION BY SOURCE_NODE_ID(selected_r) ORDER BY ...)`:

```sql
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      -[r:RelatedTo WHERE r IN {
          MATCH -[selected_r:RelatedTo]->
          FILTER IS_FIRST(5) OVER (
            PARTITION BY SOURCE_NODE_ID(selected_r)
            ORDER BY selected_r.confidence DESC
          )
          RETURN selected_r
        }]->{1,2}(neighbor:Concept)
RETURN
  neighbor.concept_code,
  neighbor.concept_type,
  neighbor.canonical_name
ORDER BY neighbor.concept_code
LIMIT 10;
```

```text
Metric         Before (7.4)    After A (is_hub=FALSE)  Improvement
Rows Scanned   2,002           4                       500x fewer rows scanned
```

## Exercise 7.5: Deep Quantified Paths (`{1,4}`) — Lightweight Recursion & Late Materialization

Binding `MATCH p = ...` and calling `NODES(p)` forces `RecursiveScan` to probe the `Concept` table at every intermediate hop and buffer full `ARRAY<GRAPH_NODE>` structs. Instead, extract intermediate IDs from the edge group variable (`ARRAY_TRANSFORM(r, e -> e.dst_concept_id)`), deduplicate destination keys first, and materialize wide columns (`dst.description`) only in the final `NEXT` stage.

### Before (Heavy Node Materialization — ~97 rows scanned, ~57 ms CPU)

```sql
GRAPH MfgOntologyGraph
MATCH p = (eq:Concept {concept_code: 'EQ-ROBOT-6AXIS'})
          -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}(dst:Concept)
WHERE dst.concept_type = 'Symptom'
RETURN
  dst.concept_code,
  dst.description,
  ARRAY_TRANSFORM(NODES(p), n -> n.concept_id) AS hop_node_ids,
  ARRAY_LENGTH(r) AS hops
ORDER BY hops, dst.concept_code;
```

### After (Lightweight Edge-Key Recursion + Late Materialization — ~70 rows scanned, ~39 ms CPU)

```sql
GRAPH MfgOntologyGraph
MATCH (eq:Concept {concept_code: 'EQ-ROBOT-6AXIS'})
      -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}(dst:Concept)
WHERE dst.concept_type = 'Symptom'
RETURN
  dst.concept_id AS target_id,
  MIN(ARRAY_LENGTH(r)) AS min_hops,
  ANY_VALUE(ARRAY_TRANSFORM(r, e -> e.dst_concept_id)) AS sample_edge_path
GROUP BY target_id
NEXT
MATCH (dst:Concept)
WHERE dst.concept_id = target_id
RETURN
  dst.concept_code,
  min_hops,
  sample_edge_path,
  dst.description
ORDER BY min_hops, dst.concept_code;
```

> [!TIP]
> **Converging Paths Hint:** On large graphs where thousands of multi-hop paths converge onto a few destination nodes, attach `@{factorized_mode=factorize_left}` directly before the destination node (`-[r:RelatedTo]->{1,4}@{factorized_mode=factorize_left}(dst:Concept)`) to deduplicate target keys before looking up destination properties. Always verify with the **Explanation** tab!

## Exercise 7.6: Decorrelating `NOT EXISTS` & Optimizer Hint Guardrails

When finding ontology concepts that lack any linked SOP chunks, prefer `OPTIONAL MATCH ... FILTER k IS NULL` over correlated `NOT EXISTS { MATCH ... WHERE c2 = c }` subqueries (which force row-by-row correlated execution when nested inside `OR` disjunctions or after `OPTIONAL MATCH`):

### Before (Correlated `NOT EXISTS`)

```sql
GRAPH MfgOntologyGraph
MATCH (c:Concept)
WHERE NOT EXISTS {
  MATCH (c2:Concept)-[:MentionsChunk]->(k:KnowledgeChunk)
  WHERE c2 = c
}
RETURN c.concept_type, COUNT(*) AS undocumented_concepts
GROUP BY c.concept_type
ORDER BY undocumented_concepts DESC;
```

### After (Decorrelated `OPTIONAL MATCH ... FILTER k IS NULL`)

```sql
GRAPH MfgOntologyGraph
MATCH (c:Concept)
OPTIONAL MATCH (c)-[:MentionsChunk]->(k:KnowledgeChunk)
FILTER k IS NULL
RETURN c.concept_type, COUNT(*) AS undocumented_concepts
GROUP BY c.concept_type
ORDER BY undocumented_concepts DESC;
```

## Optimizer Hint Guardrails (When to Use — and When NOT to Use — Hints)

| Workload Pattern | Recommended Hint Strategy | Guardrail |
| :--- | :--- | :--- |
| **Selective Anchor (1–3 hops)** | Trust default `Distributed Cross Apply`; use element hint `(@{FORCE_INDEX=AssetByTag} a:Asset ...)` only if wrong index chosen | Element hints go **first** inside `(...)` or `-[...]->`, never after the label. |
| **Bulk / Unselective Graph Scan** | Statement hint `@{JOIN_METHOD=HASH_JOIN}` before `GRAPH`, only if **Explanation** shows millions of random `Cross Apply` RPCs | **Never** force `HASH_JOIN` on anchored quantified paths (`-{1,3}->`) — it forces full-table scans at every recursion depth! |
| **Selective Reverse Traversal** | `<-[@{FORCE_INDEX=ConceptRelationByDst} r:RelatedTo]-` | Verify with **Explanation** that `Rows Scanned` and elapsed time drop; revert any hint that regresses latency. |
| **Passing Sets Across `NEXT`** | Pass the bound node variable directly (`RETURN DISTINCT c NEXT MATCH (c:Concept)...`) | **Never** pass `ARRAY_AGG(c.concept_id)` + `WHERE c.concept_id IN UNNEST(ids)` across `NEXT` — it forces a full scan with per-row `ArrayUnnest`. |

## Official Documentation

- [Best Practices for Tuning Spanner Graph Queries](https://docs.cloud.google.com/spanner/docs/graph/best-practices-tuning-queries) — Official Google Cloud reference on optimizing ISO GQL traversals, execution plans, join methods, and graph hints.
- [Cloud Spanner Vector Search Best Practices](https://docs.cloud.google.com/spanner/docs/vector-search-best-practices) — Official Google Cloud guide on ScaNN vector index tuning (`tree_depth`, `num_leaves`, `num_leaves_to_search`), filtered vector search, and KNN vs. ANN trade-offs.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 6: Multi-Modal Queries](./06-multimodal-queries.md) | [🏠 Workshop Home](../README.md) | [Step 8: Clean Up →](./08-cleanup.md) |
