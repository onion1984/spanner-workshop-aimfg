[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 5](./05-populate-data-and-embeddings.md) &nbsp;|&nbsp; [Next: Step 7 →](./07-query-tuning.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · **6. Multi-Modal Queries** · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 6: Multi-Modal Queries (Graph + Vector + Full-Text + Relational)

⏱️ **Estimated time:** ~30 min

> [!NOTE]
> **Companion SQL script:** [`sql/04_multimodal_queries.sql`](../sql/04_multimodal_queries.sql) — All five progressive multi-modal queries (Exercises 6.1–6.5).

Now you will execute five progressive multi-modal queries in **Spanner Studio** — evolving from pure graph traversal and vector search to unified Graph-First retrieval, Hybrid Tri-Modal Reciprocal Rank Fusion (RRF), and Vector-First GraphRAG.

## Architectural Guide: Exact KNN (`COSINE_DISTANCE`) vs. ScaNN ANN (`APPROX_COSINE_DISTANCE`)

Teams migrating from Neo4j + Milvus should apply this rule when designing Spanner vector queries:

| Pattern | Recommended Function | Why |
| :--- | :--- | :--- |
| **Graph-First -> Scoped Vector Ranking** (ontology traversal narrows candidates to tens or hundreds of linked chunks) | **Exact KNN** (`COSINE_DISTANCE`) | Guarantees **100% recall** over the exact ontology-scoped candidate set without ANN cluster misses, and supports inline `ML.PREDICT` via CTE in one SQL statement. |
| **Global / Domain-Wide Vector-First GraphRAG** (searching across hundreds of thousands or millions of chunks before graph expansion) | **ScaNN ANN** (`APPROX_COSINE_DISTANCE` + `CREATE VECTOR INDEX`) | Scales sub-linearly over huge corpora using ScaNN tree-leaf pruning (`num_leaves_to_search`). Requires a **bound query parameter (`@query_vector`) or literal constant** (not a scalar subquery) and an `ORDER BY ... LIMIT` clause. |

## Exercise 6.1: Pure Ontology Traversal (Cypher -> Spanner ISO GQL)

Start from physical 6-axis robot `ROB-6AX-01`, traverse its folded `InstanceOf` edge to `EQ-ROBOT-6AXIS`, and follow `HAS_PART`, `CAUSES`, and `INDICATES` across 1 to 4 hops to discover every reachable failure mode and alarm symptom.

```sql
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
      -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}
      (target:Concept WHERE target.concept_type IN ('FailureMode', 'Symptom'))
RETURN DISTINCT
  a.asset_tag,
  a.workcell,
  target.concept_type,
  target.concept_code,
  target.canonical_name
ORDER BY target.concept_type, target.concept_code;
```

You should see 12 rows (7 `FailureMode`s and 5 `Symptom`s) similar to:

```text
asset_tag   workcell     concept_type  concept_code          canonical_name
ROB-6AX-01  Workcell-A1  FailureMode   FM-ENC-BAT-DEPLETE    Absolute Encoder Backup Battery Depletion
ROB-6AX-01  Workcell-A1  FailureMode   FM-FIELDBUS-EMI       Fieldbus Cyclic Watchdog Timeout (EMI / Cable Flex)
ROB-6AX-01  Workcell-A1  FailureMode   FM-PNEU-PRESS-DROP    EOAT Pneumatic Vacuum Pressure Drop
ROB-6AX-01  Workcell-A1  FailureMode   FM-REDUCER-LUBE-DEG   Harmonic Reducer Lubricant Degradation & Binding
ROB-6AX-01  Workcell-A1  FailureMode   FM-REGEN-OVERHEAT     Regenerative Braking Resistor Thermal Overload
ROB-6AX-01  Workcell-A1  FailureMode   FM-SAFETY-LATCH       Safety PLC Dual-Channel Discrepancy Latch
ROB-6AX-01  Workcell-A1  FailureMode   FM-SERVO-OVERCURRENT  Servo Amplifier Overcurrent & Torque Spike
ROB-6AX-01  Workcell-A1  Symptom       ALM-ENC-108           Alarm ALM-ENC-108: Absolute Encoder Battery Low / Mastering Lost
ROB-6AX-01  Workcell-A1  Symptom       ALM-EOAT-305          Alarm ALM-EOAT-305: Gripper Vacuum Pressure Below 0.45 MPa
ROB-6AX-01  Workcell-A1  Symptom       ALM-GBX-512           Alarm ALM-GBX-512: Joint J3 Acoustic Vibration & Repeatability Drift
ROB-6AX-01  Workcell-A1  Symptom       ALM-PN-204            Alarm ALM-PN-204: PROFINET Cyclic I/O Watchdog Timeout
ROB-6AX-01  Workcell-A1  Symptom       ALM-SRV-410           Alarm ALM-SRV-410: Axis J3 Servo Overcurrent / Following Error
```

> [!TIP]
> **Tip — Spanner Studio Graph Visualization:** Bind the traversal to a path variable `p` and return `TO_JSON(p)` so Spanner Studio's **Graph** tab renders all intermediate nodes (`EquipmentClass`, `Subsystem`, `Component`, `FailureMode`, `Symptom`) and connecting edges (`InstanceOf`, `RelatedTo`) interactively:
>
> ```sql
> GRAPH MfgOntologyGraph
> MATCH p = (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
>           -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}
>           (target:Concept WHERE target.concept_type IN ('FailureMode', 'Symptom'))
> RETURN TO_JSON(p) AS path_json;
> ```
>
> After running the query, click the **Graph** tab in the Spanner Studio results pane to explore the ontology neighborhood visually.

## Exercise 6.2: Vector Search — Exact KNN vs. ScaNN ANN

### 6.2a Exact KNN (`COSINE_DISTANCE`) with Inline `ML.PREDICT`

Run a domain-filtered semantic search in a single Spanner Studio query using inline `text-embedding-005`:

```sql
WITH QueryVec AS (
  SELECT embeddings.values AS vec
  FROM ML.PREDICT(
    MODEL MfgEmbeddingModel,
    (SELECT 'Axis J3 motor drawing excessive torque and vibrating during deceleration' AS content)
  )
)
SELECT
  k.doc_id,
  k.chunk_id,
  k.domain_tag,
  k.section_title,
  ROUND(COSINE_DISTANCE(k.embedding, q.vec), 4) AS cosine_dist
FROM KnowledgeChunk AS k
CROSS JOIN QueryVec AS q
WHERE k.domain_tag = 'ROBOTICS'
  AND k.embedding IS NOT NULL
ORDER BY cosine_dist ASC
LIMIT 5;
```

You should see output similar to:

```text
doc_id  chunk_id  domain_tag  section_title                                                     cosine_dist
1001    2         ROBOTICS    Servo Amplifier Current Limit & Mechanical Binding Check          0.1956
1008    2         ROBOTICS    Preventing DC Bus Overvoltage Trips Under Heavy Payloads          0.2629
1008    1         ROBOTICS    Regenerative Braking Resistor Thermal Overload Diagnosis          0.2820
1002    3         ROBOTICS    Corrective Action: 6,000-Hour Grease Exchange & Seal Replacement  0.3374
1001    1         ROBOTICS    ALM-SRV-410 Immediate Triage                                      0.3525
```

### 6.2b ScaNN ANN (`APPROX_COSINE_DISTANCE`) Using Your Vector Index

Because `APPROX_COSINE_DISTANCE` requires a **constant literal or bound query parameter** (not an inline `ML.PREDICT` subquery), run this as a **two-statement workflow** — first generate the 768-dimensional embedding, then pass that vector into the ScaNN ANN search against `KnowledgeChunkEmbeddingIdx`:

**Statement 1 — Generate the query embedding with `ML.PREDICT()`:**

```sql
SELECT
  embeddings.values AS query_vector
FROM ML.PREDICT(
  MODEL MfgEmbeddingModel,
  (SELECT 'Axis J3 motor drawing excessive torque and vibrating during deceleration' AS content)
);
```

Copy the returned 768-float array from the `query_vector` result cell (everything inside `[...]`).

**Statement 2 — Run the ScaNN ANN vector search using the output of Statement 1:**

```sql
-- Paste the 768 floats from Statement 1 inside ARRAY<FLOAT32>[...]
-- (In production apps, bind this vector to a @query_vector ARRAY<FLOAT32> parameter instead.)
SELECT
  k.doc_id,
  k.chunk_id,
  k.domain_tag,
  k.section_title,
  APPROX_COSINE_DISTANCE(
    k.embedding,
    ARRAY<FLOAT32>[/* paste the 768 comma-separated floats from Statement 1 here */],
    options => JSON '{"num_leaves_to_search": 10}'
  ) AS approx_cosine_dist
FROM KnowledgeChunk@{FORCE_INDEX=KnowledgeChunkEmbeddingIdx} AS k
WHERE k.domain_tag = 'ROBOTICS'
  AND k.embedding IS NOT NULL
ORDER BY approx_cosine_dist ASC
LIMIT 5;
```

> [!WARNING]
> **Important Spanner ANN Constraints:**
> - `APPROX_COSINE_DISTANCE` only accepts a **typed `ARRAY<FLOAT32>` literal constant or bound query parameter (`@query_vector`)** as its second argument — bare `[...]` defaults to `ARRAY<FLOAT64>` and will fail type matching against `k.embedding`, and scalar subqueries like `(SELECT ... FROM ML.PREDICT(...))` are rejected.
> - You must order directly by the `APPROX_COSINE_DISTANCE` alias with a mandatory `LIMIT` clause (never wrap it in `ROUND()` inside `ORDER BY`).
> - In production services, embed the user prompt first (Statement 1 or Vertex AI SDK), then bind `@query_vector` (`ARRAY<FLOAT32>`) in Statement 2 to get both ScaNN index acceleration and query plan caching.

## Exercise 6.3: Core Migration Pattern — Graph-First Ontology Localization + Scoped Vector Retrieval

This single query directly replaces a **Neo4j Cypher call -> application-side ID join -> Milvus filtered vector search**. Given faulted robot `ROB-6AX-01` and an engineer's troubleshooting question:

1. `GRAPH_TABLE` traverses `ROB-6AX-01` -> `InstanceOf` -> 1..4 hops `HAS_PART`/`CAUSES`/`INDICATES` -> `MentionsChunk` -> `HasChunk` -> `KnowledgeDoc`.
2. Relational governance (`approval_status = 'APPROVED'`) automatically excludes the dangerous `DEPRECATED` shortcut (`SOP-ROB-410-OLD`) inside the same ACID snapshot.
3. Exact `COSINE_DISTANCE` ranks the narrowed ontology candidates with 100% recall against the live `text-embedding-005` query vector.

```sql
WITH QueryVec AS (
  SELECT embeddings.values AS vec
  FROM ML.PREDICT(
    MODEL MfgEmbeddingModel,
    (SELECT 'how to check grease degradation and mechanical binding before replacing the J3 servo drive' AS content)
  )
),
OntologyChunks AS (
  SELECT
    doc_id,
    chunk_id,
    doc_code,
    doc_type,
    ARRAY_AGG(DISTINCT concept_code ORDER BY concept_code) AS matched_concepts
  FROM GRAPH_TABLE (
    MfgOntologyGraph
    MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
          -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}(c:Concept)
          -[m:MentionsChunk]->(k:KnowledgeChunk)<-[:HasChunk]-(d:KnowledgeDoc {approval_status: 'APPROVED'})
    RETURN
      k.doc_id AS doc_id,
      k.chunk_id AS chunk_id,
      d.doc_code AS doc_code,
      d.doc_type AS doc_type,
      c.concept_code AS concept_code
  )
  GROUP BY doc_id, chunk_id, doc_code, doc_type
)
SELECT
  oc.doc_code,
  oc.doc_type,
  k.section_title,
  ARRAY_TO_STRING(oc.matched_concepts, ', ') AS matched_concepts,
  ROUND(COSINE_DISTANCE(k.embedding, q.vec), 4) AS cosine_dist,
  SUBSTR(k.chunk_text, 1, 120) AS snippet
FROM OntologyChunks AS oc
JOIN KnowledgeChunk AS k
  ON oc.doc_id = k.doc_id AND oc.chunk_id = k.chunk_id
CROSS JOIN QueryVec AS q
WHERE k.embedding IS NOT NULL
ORDER BY cosine_dist ASC
LIMIT 5;
```

You should see output similar to:

```text
doc_code       doc_type     section_title                                                     matched_concepts                                                                    cosine_dist
SOP-ROB-410    SOP          Servo Amplifier Current Limit & Mechanical Binding Check          ALM-SRV-410, CMP-J3-MOTOR, FM-SERVO-OVERCURRENT                                     0.2598
CAPA-2025-114  CAPA_REPORT  Corrective Action: 6,000-Hour Grease Exchange & Seal Replacement  CMP-HARM-SEAL, FM-REDUCER-LUBE-DEG                                                  0.2643
CAPA-2025-114  CAPA_REPORT  CAPA Summary: J3 Harmonic Reducer Grease Oxidation                ALM-GBX-512, ALM-SRV-410, CMP-HARM-SEAL, FM-REDUCER-LUBE-DEG, FM-SERVO-OVERCURRENT  0.3315
OEM-PWR-602    OEM_MANUAL   Preventing DC Bus Overvoltage Trips Under Heavy Payloads          FM-REGEN-OVERHEAT                                                                   0.3412
SOP-ROB-410    SOP          ALM-SRV-410 Immediate Triage                                      ALM-SRV-410, FM-SERVO-OVERCURRENT                                                   0.3433
```

Notice that `SOP-ROB-410-OLD` (`DEPRECATED`) does **not** appear, and both the SOP mechanical-binding check and the `CAPA-2025-114` harmonic reducer root-cause report rise immediately to the top!

## Exercise 6.4: Hybrid Tri-Modal Search (Graph + Vector + Full-Text with RRF)

### The Shop-Floor Use Case

On `Workcell-A1`, the safety PLC **`PLC-SAFE-A1`** suddenly faults with alarm **`ALM-PN-204`** whenever a nearby robot arm slews at high speed. A maintenance engineer asks the AI copilot:

> *"ALM-PN-204 PROFINET cyclic frames dropping during robot slewing"*

In real industrial troubleshooting, **no single search modality is sufficient on its own**:

| Modality Alone | Strength | Blind Spot |
| :--- | :--- | :--- |
| **Vector Search only** | Understands semantic intent (*"frames dropping during slewing"* → EMI, cable flex, fieldbus heartbeat loss). | Dense embeddings often blur exact alphanumeric alarm codes (`ALM-PN-204`) and protocol jargon. |
| **Full-Text Search only** | Matches exact tokens (`ALM-PN-204`, `PROFINET`, `jitter`) with high precision. | Misses conceptually relevant fixes (e.g., an ECN on cable-tray separation or torsion harnesses) that use different phrasing. |
| **No Graph Scope** | Searches the entire knowledge base at once. | Can surface irrelevant equipment manuals or `DEPRECATED` procedures unrelated to `PLC-SAFE-A1`. |

### How This Query Fuses All Three Modalities (CTE-by-CTE)

This single Cloud Spanner SQL statement runs a **4-stage retrieval pipeline** inside one ACID snapshot:

1. **`QueryVec` (Inline Embedding):** Calls `ML.PREDICT(MODEL MfgEmbeddingModel, ...)` to embed the engineer's prompt into a 768-dimensional vector.
2. **`ScopedChunks` (Modality 1 — Graph + Relational Governance):** Traverses `MfgOntologyGraph` from `PLC-SAFE-A1` across `HAS_PART`, `CAUSES`, `INDICATES`, and **`CONNECTED_TO`** (capturing connected fieldbus harnesses and downstream subsystems), filtering strictly to `approval_status = 'APPROVED'` documents.
3. **`VectorRanked` (Modality 2 — Semantic Vector Search):** Ranks those graph-scoped chunks by `COSINE_DISTANCE` and assigns a dense semantic rank (`vec_rank = 1, 2, 3, ...`).
4. **`FtsRanked` (Modality 3 — Exact Full-Text Search):** Uses `SEARCH()` and `SCORE()` over `chunk_tokens` to match exact industrial tokens (`ALM-PN-204 OR PROFINET OR jitter`) and assigns a lexical rank (`fts_rank = 1, 2, 3, ...`).
5. **Final `SELECT` (Reciprocal Rank Fusion — RRF):** Because cosine distance (`0..2`, lower is better) and full-text `SCORE()` (`0..∞`, higher is better) have incompatible scales, RRF fuses their **ranks** instead of raw scores using `1 / (60 + vec_rank) + 1 / (60 + fts_rank)`. Passages that perform well on **both** semantic meaning and exact alarm keywords rise to the top.

```sql
WITH QueryVec AS (
  SELECT embeddings.values AS vec
  FROM ML.PREDICT(
    MODEL MfgEmbeddingModel,
    (SELECT 'ALM-PN-204 PROFINET cyclic frames dropping during robot slewing' AS content)
  )
),
ScopedChunks AS (
  SELECT DISTINCT
    doc_id,
    chunk_id,
    doc_code
  FROM GRAPH_TABLE (
    MfgOntologyGraph
    MATCH (a:Asset {asset_tag: 'PLC-SAFE-A1'})-[:InstanceOf]->(eq:Concept)
          -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES', 'CONNECTED_TO')]->{1,4}(c:Concept)
          -[:MentionsChunk]->(k:KnowledgeChunk)<-[:HasChunk]-(d:KnowledgeDoc {approval_status: 'APPROVED'})
    RETURN k.doc_id AS doc_id, k.chunk_id AS chunk_id, d.doc_code AS doc_code
  )
),
VectorRanked AS (
  SELECT
    item.doc_id,
    item.chunk_id,
    item.doc_code,
    item.cosine_dist,
    (rank0 + 1) AS vec_rank
  FROM UNNEST(ARRAY(
    SELECT AS STRUCT
      sc.doc_id,
      sc.chunk_id,
      sc.doc_code,
      ROUND(COSINE_DISTANCE(k.embedding, q.vec), 4) AS cosine_dist
    FROM ScopedChunks AS sc
    JOIN KnowledgeChunk AS k
      ON sc.doc_id = k.doc_id AND sc.chunk_id = k.chunk_id
    CROSS JOIN QueryVec AS q
    WHERE k.embedding IS NOT NULL
    ORDER BY cosine_dist ASC
  )) AS item WITH OFFSET AS rank0
),
FtsRanked AS (
  SELECT
    item.doc_id,
    item.chunk_id,
    item.fts_score,
    (rank0 + 1) AS fts_rank
  FROM UNNEST(ARRAY(
    SELECT AS STRUCT
      sc.doc_id,
      sc.chunk_id,
      ROUND(SCORE(k.chunk_tokens, 'ALM-PN-204 OR PROFINET OR jitter'), 4) AS fts_score
    FROM ScopedChunks AS sc
    JOIN KnowledgeChunk AS k
      ON sc.doc_id = k.doc_id AND sc.chunk_id = k.chunk_id
    WHERE SEARCH(k.chunk_tokens, 'ALM-PN-204 OR PROFINET OR jitter')
    ORDER BY fts_score DESC
  )) AS item WITH OFFSET AS rank0
)
SELECT
  vr.doc_code,
  k.section_title,
  vr.cosine_dist,
  vr.vec_rank,
  fr.fts_score,
  fr.fts_rank,
  ROUND(
    COALESCE(1.0 / (60 + vr.vec_rank), 0.0) + COALESCE(1.0 / (60 + fr.fts_rank), 0.0),
    5
  ) AS rrf_score
FROM VectorRanked AS vr
LEFT JOIN FtsRanked AS fr
  ON vr.doc_id = fr.doc_id AND vr.chunk_id = fr.chunk_id
JOIN KnowledgeChunk AS k
  ON vr.doc_id = k.doc_id AND vr.chunk_id = k.chunk_id
ORDER BY rrf_score DESC
LIMIT 5;
```

You should see output similar to:

```text
doc_code      section_title                                        cosine_dist  vec_rank  fts_score  fts_rank  rrf_score
OEM-PLC-204   ALM-PN-204 PROFINET Cyclic I/O Watchdog Recovery     0.2272       1         3.4310     1         0.03279
OEM-PLC-204   EtherCAT / PROFINET Topology & Jitter Diagnostics    0.3167       2         3.3443     2         0.03226
OEM-PLC-204   Safe Restart After Fieldbus Heartbeat Loss           0.3389       3         1.2871     3         0.03175
ECN-2026-019  Cable Tray Separation & Shield Grounding Spec        0.3515       4         1.2871     5         0.03101
ECN-2026-019  ECN-2026-019 Shielded CAT6A Torsion Harness Upgrade  0.3716       6         1.2871     4         0.03078
```

**Reading the results:** Look at the fifth row (`ECN-2026-019 Shielded CAT6A Torsion Harness Upgrade`) — it ranked **#6** in pure vector search (`vec_rank = 6`, which would have been cut off by a vector-only `LIMIT 5`), but its lexical match (`fts_rank = 4`) lifted its fused `rrf_score` into the Top-5 alongside the immediate `ALM-PN-204` recovery SOP (`OEM-PLC-204`).

> [!TIP]
> **GoogleSQL Pattern Tip:** Cloud Spanner GoogleSQL does not implement `ROW_NUMBER()`. Wrapping an ordered `ARRAY(SELECT AS STRUCT ... ORDER BY ...)` with `UNNEST(...) WITH OFFSET AS rank0` is the clean, idiomatic way to compute dense ranks for Reciprocal Rank Fusion inside Spanner.

## Exercise 6.5: Reverse GraphRAG (Vector-First -> Reverse Graph Expansion -> Impacted P1 Assets)

Now flip the workflow: an operator asks a natural-language question with **no asset tag and no alarm code** (*"suction gripper failing to hold vacuum pressure and solenoid sticking during pick cycle"*). Spanner finds the Top-3 closest SOP chunks semantically, traverses **backwards** through `MentionsChunk` -> `RelatedTo` -> `InstanceOf` (leveraging your `ConceptKnowledgeLinkByChunk` and `ConceptRelationByDst` reverse covering indexes!), and surfaces every impacted **P1** factory asset:

```sql
WITH QueryVec AS (
  SELECT embeddings.values AS vec
  FROM ML.PREDICT(
    MODEL MfgEmbeddingModel,
    (SELECT 'suction gripper failing to hold vacuum pressure and solenoid sticking during pick cycle' AS content)
  )
),
SeedChunks AS (
  SELECT
    k.doc_id,
    k.chunk_id,
    k.section_title,
    ROUND(COSINE_DISTANCE(k.embedding, q.vec), 4) AS cosine_dist
  FROM KnowledgeChunk AS k
  CROSS JOIN QueryVec AS q
  WHERE k.embedding IS NOT NULL
  ORDER BY cosine_dist ASC
  LIMIT 3
),
ImpactedAssets AS (
  SELECT DISTINCT
    doc_id,
    chunk_id,
    concept_code,
    asset_tag,
    workcell,
    criticality,
    status
  FROM GRAPH_TABLE (
    MfgOntologyGraph
    MATCH (k:KnowledgeChunk)<-[:MentionsChunk]-(c:Concept)
          <-[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]-{1,4}(eq:Concept)
          <-[:InstanceOf]-(a:Asset)
    WHERE a.criticality = 'P1'
    RETURN
      k.doc_id AS doc_id,
      k.chunk_id AS chunk_id,
      c.concept_code AS concept_code,
      a.asset_tag AS asset_tag,
      a.workcell AS workcell,
      a.criticality AS criticality,
      a.status AS status
  )
)
SELECT
  ia.asset_tag,
  ia.workcell,
  ia.criticality,
  ia.status,
  ARRAY_TO_STRING(ARRAY_AGG(DISTINCT ia.concept_code ORDER BY ia.concept_code), ', ') AS linked_concepts,
  MIN(sc.cosine_dist) AS best_vector_dist,
  ANY_VALUE(sc.section_title) AS top_sop_section
FROM SeedChunks AS sc
JOIN ImpactedAssets AS ia
  ON sc.doc_id = ia.doc_id AND sc.chunk_id = ia.chunk_id
GROUP BY ia.asset_tag, ia.workcell, ia.criticality, ia.status
ORDER BY best_vector_dist ASC, ia.asset_tag ASC;
```

You should see output similar to:

```text
asset_tag     workcell     criticality  status   linked_concepts                                                     best_vector_dist  top_sop_section
ROB-6AX-01    Workcell-A1  P1           FAULTED  ALM-EOAT-305, CMP-SOLENOID-VLV, CMP-VAC-SENSOR, FM-PNEU-PRESS-DROP  0.2807            5/2-Way Pneumatic Solenoid Valve Sticking & Exhaust Muffler Check
ROB-6AX-02    Workcell-A1  P1           ACTIVE   ALM-EOAT-305, CMP-SOLENOID-VLV, CMP-VAC-SENSOR, FM-PNEU-PRESS-DROP  0.2807            5/2-Way Pneumatic Solenoid Valve Sticking & Exhaust Muffler Check
ROB-SCARA-04  Workcell-B2  P1           FAULTED  ALM-EOAT-305, CMP-SOLENOID-VLV, CMP-VAC-SENSOR, FM-PNEU-PRESS-DROP  0.2807            ALM-EOAT-305 Vacuum Gripper Pressure Drop Triage
```

> [!TIP]
> **Scaling Exercise 6.5 to Millions of Chunks:** In production, simply replace the `SeedChunks` CTE above with `SELECT k.doc_id, k.chunk_id, k.section_title, APPROX_COSINE_DISTANCE(k.embedding, @query_vector, options => JSON '{"num_leaves_to_search": 10}') AS approx_dist FROM KnowledgeChunk@{FORCE_INDEX=KnowledgeChunkEmbeddingIdx} AS k WHERE k.embedding IS NOT NULL ORDER BY approx_dist ASC LIMIT 3` — the downstream `GRAPH_TABLE` reverse traversal remains identical!

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 5: Populate Data](./05-populate-data-and-embeddings.md) | [🏠 Workshop Home](../README.md) | [Step 7: Query Tuning →](./07-query-tuning.md) |
