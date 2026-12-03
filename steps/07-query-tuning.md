[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 6](./06-multimodal-queries.md) &nbsp;|&nbsp; [Next: Step 8 →](./08-cleanup.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · **7. Query Tuning** · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 7: Graph Query Best Practices & Execution Plan Profiling

⏱️ **Estimated time:** ~20 min

> [!NOTE]
> **Companion SQL script:** [`sql/05_query_tuning_before_after.sql`](../sql/05_query_tuning_before_after.sql) — Before/After execution plan tuning benchmarks (Exercises 7.1–7.6).

## How Spanner Graph Tuning Works (Mental Model for First-Time GQL Users)

Even though ISO GQL looks like a graph pattern language (`(a)-[:RelatedTo]->(b)`), Cloud Spanner compiles every GQL query into a **distributed relational execution plan** over your underlying tables and indexes:

- Each **node or edge pattern** compiles into a table or secondary-index scan.
- Each **hop** (`->`) compiles into a join (typically a `Distributed Cross Apply` doing targeted key seeks, or a `Hash Join` for bulk sets).
- Each **variable-length path** (`->{1,4}`) compiles into a recursive loop (`RecursiveScan`) that repeats edge lookups hop by hop.

Because of this, small structural differences in how you write `MATCH`, `WHERE`, and `NEXT` can be the difference between scanning **12 rows** vs. scanning **12,000+ rows** — even when both queries return the exact same answer!

### How to Read Spanner Studio's **Explanation** Tab

After running each **Before** and **After** query below, click the **Explanation** tab (next to **Results**) and check three signals:

| What to Check | Healthy Plan (Fast) | Red Flag (Needs Tuning) |
| :--- | :--- | :--- |
| **Rows Scanned vs. Rows Returned** (top summary bar) | Close ratio (e.g., 12 scanned → 4 returned) | Huge gap (e.g., 12,013 scanned → 1 returned) |
| **Scan Type** (click any `Scan` operator card) | Prefix seek (`SeekableKeySize >= 1`) on primary key or covering index | `Full scan: true` across an entire table or index |
| **Join Operator** | `Distributed Cross Apply` for selective anchors; `Hash Join` for large unselective sets | `Cross Apply` fanning out over thousands of unwanted hub/Cartesian rows |

---

## Exercise 7.1: Selective Anchor Ordering & Sargable Prefix Seeks

**What goes wrong in Before:** Two subtle mistakes prevent Spanner from using the `AssetByTag` index:
1. **Non-sargable predicate (`LOWER(a.asset_tag) = ...`):** Wrapping an indexed column in a function like `LOWER()` hides the raw key value from the index, forcing Spanner to read every row and compute `LOWER()` on the fly (`Full scan: true`). (*"Sargable"* = Search ARGument-able, meaning the index can be sought directly.)
2. **Unselective starting pattern:** Leading the `MATCH` with `(eq)-[HAS_PART]->(sub)` starts from all 3,054 edges in `ConceptRelation` instead of starting from the single robot `ROB-6AX-01`.

**How After fixes it:** Start directly at the most selective anchor (`Asset {asset_tag: 'ROB-6AX-01'}` — 1 row) with a direct equality match so Spanner performs an `AssetByTag` prefix seek, then walks outward via cheap local key lookups.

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

---

## Exercise 7.2: Eliminating Multi-Arm Star Query Cartesian Explosions

**What goes wrong in Before:** Hub concept `DOM-GENERAL-ALARM` has **6 incoming symptoms** AND **2,000 outgoing telemetry signals**. When you put two independent branches in the same comma-separated `MATCH (arm1), (arm2)`, GQL pairs *every* match from arm 1 with *every* match from arm 2 — creating a **$6 \times 2{,}000 = 12{,}000$-row Cartesian product** in memory before `COUNT(DISTINCT ...)` collapses it back down to 1 row!

**How After fixes it:** Use `NEXT` (GQL's stage-chaining keyword, similar to a SQL CTE or Cypher `WITH`) plus an early `GROUP BY`. Stage 1 counts the 6 symptoms and collapses them into **1 row** (`hub, symptom_count`). Stage 2 then traverses the 2,000 telemetry edges only **once** for that single hub row — doing **$6 + 2{,}000$** work instead of **$6 \times 2{,}000$**!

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

---

## Exercise 7.3: Always Re-Specify Node Labels Across `NEXT`

**What goes wrong in Before:** Each `NEXT` block starts a fresh `MATCH` planning scope. Even though `eq` was bound as `:Concept` in stage 1, writing `(eq)-[r:RelatedTo]->(sub:Concept)` *without* `:Concept` in stage 2 leaves `eq`'s label unspecified. On graphs with multiple node tables (or polymorphic edges), this can force Spanner to generate a **`Distributed Union`** across unrelated node tables just to be safe.

**How After fixes it:** Explicitly re-specify `(eq:Concept)` in the `NEXT` stage. It tells the planner immediately that `eq` only lives in the `Concept` table, pruning all other node tables from the execution plan.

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

---

## Exercise 7.4: Bounding Super-Node Fan-Out (`is_hub = FALSE` & `IS_FIRST`)

**What goes wrong in Before:** Real-world manufacturing graphs contain **super-nodes** (taxonomy roots or global hubs like `DOM-GENERAL-ALARM` connected to thousands of telemetry tags). Starting from `ALM-SRV-410`, an unbounded 2-hop traversal steps into `DOM-GENERAL-ALARM` on hop 1 and then explodes across all **2,000** synthetic telemetry registers on hop 2!

**How After fixes it (two complementary strategies):**
- **After A (Deterministic Hub Exclusion):** Wrapping the hop in a parenthesized quantified path `((c:Concept WHERE c.is_hub = FALSE)-[r:RelatedTo]->(next_c:Concept WHERE next_c.is_hub = FALSE)){1,2}` checks `is_hub = FALSE` **at every hop**, stopping the walker from ever stepping into a super-node.
- **After B (Per-Node Top-K Edge Sampling):** When you *cannot* exclude hubs outright, embed a subquery using `FILTER IS_FIRST(5) OVER (PARTITION BY SOURCE_NODE_ID(selected_r) ORDER BY selected_r.confidence DESC)`. This bounds fan-out by keeping only the **top 5 highest-confidence outgoing edges per node** at each hop.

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

---

## Exercise 7.5: Deep Quantified Paths (`{1,4}`) — Lightweight Recursion & Late Materialization

**What goes wrong in Before:** Binding the full path `MATCH p = ...` and calling `NODES(p)` forces `RecursiveScan` to look up the full `Concept` node row at **every intermediate hop** (hops 1, 2, 3, and 4) and buffer arrays of full `GRAPH_NODE` structs in memory — even for intermediate nodes whose descriptions you never display, and even when multiple paths converge on the same destination symptom!

**How After fixes it (two key techniques):**
1. **Lightweight edge-key recursion:** Omit `p =` and `NODES(p)`. Because `r` is already a list of `ConceptRelation` edges carrying `e.dst_concept_id`, `ARRAY_TRANSFORM(r, e -> e.dst_concept_id)` builds the hop ID trail directly from the edge table without probing the `Concept` node table at intermediate hops.
2. **Late materialization (`GROUP BY` -> `NEXT`):** First deduplicate destination keys (`GROUP BY target_id`) to get the unique set of symptoms and their `min_hops`, and **only then** fetch the wide `dst.description` column once per unique symptom in the final `NEXT` stage.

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

---

## Exercise 7.6: Decorrelating `NOT EXISTS` & Optimizer Hint Guardrails

**What goes wrong in Before:** To find "undocumented" ontology concepts (concepts with no linked SOP chunks), a correlated `WHERE NOT EXISTS { MATCH (c2)-[:MentionsChunk]->(k) WHERE c2 = c }` subquery logically asks the engine to evaluate the inner lookup row-by-row for each outer `Concept` (which blocks set-based optimization, especially when combined with `OR` or `OPTIONAL MATCH`).

**How After fixes it:** Rewrite the check as an **`OPTIONAL MATCH`** (GQL's equivalent of a SQL `LEFT JOIN`) followed by **`FILTER k IS NULL`** (a left anti-join). This lets Spanner decorrelate the check and execute it cleanly as a bulk join.

> [!NOTE]
> **GQL `WHERE` vs. `FILTER` Rule:** Always use `FILTER k IS NULL` **after** `OPTIONAL MATCH` (not `WHERE` inside it). A `WHERE` inside `OPTIONAL MATCH` filters the right-hand side *before* the left join; `FILTER` runs *after* the left join so unmatched rows where `k IS NULL` can be isolated.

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

---

## Optimizer Hint Guardrails (When to Use — and When NOT to Use — Hints)

In most cases, structural tuning (Exercises 7.1–7.6) is all you need and lets Spanner's cost-based optimizer choose the best plan automatically. Only reach for explicit hints when the **Explanation** tab proves the optimizer picked a suboptimal index or join method:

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
