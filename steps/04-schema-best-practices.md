[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 3](./03-schema-and-graph.md) &nbsp;|&nbsp; [Next: Step 5 →](./05-populate-data-and-embeddings.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · **4. Schema Best Practices** · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 4: Schema Design Best Practices

⏱️ **Estimated time:** ~15 min

Before populating data, take 15 minutes to understand the **physical storage engineering decisions** baked into Step 3. Teams migrating from Neo4j and Milvus often stumble if they treat Cloud Spanner like a single-node graph store.

## 1. Primary Keys: Avoid Hotspots & Keep Keys Compact

- **Never lead with monotonic timestamps or auto-incrementing integers:** Spanner distributes key ranges across storage splits. Sequential keys funnel all writes onto the last split, creating a write hotspot. In production, generate `INT64` primary keys via Spanner's bit-reversed sequence (`CREATE SEQUENCE ... OPTIONS (sequence_kind = 'bit_reversed_positive')`) or hashed/random IDs.
- **Prefer 8-byte `INT64` or native 16-byte `UUID` over `STRING(36)`:** String UUIDs are more than 4x wider than `INT64`, inflating every edge table, reverse index, and multi-hop join buffer.
- **Declare all primary key and endpoint foreign-key columns `NOT NULL`:** This lets Spanner's optimizer eliminate null-check branches during distributed graph joins.

## 2. Schematized vs. Schemaless (`DYNAMIC LABEL` / `DYNAMIC PROPERTIES`)

In this codelab, we chose a **Schematized** layout (`Concept`, `Asset`, `KnowledgeDoc`, `KnowledgeChunk`, `ConceptRelation`, `ConceptKnowledgeLink`) with a static `LABEL RelatedTo` and a typed `rel_type` filter. When migrating a large Neo4j ontology, use this decision matrix:

| Schema Style | Best For | Spanner DDL Mechanism |
| :--- | :--- | :--- |
| **Schematized (Used in This Lab)** | Stable domain models (<30–50 node/edge types), strong SQL typing (`TIMESTAMP`, `INT64`, `ARRAY<FLOAT32>`), native relational joins, and clean secondary indexing. | Dedicated typed tables with explicit static `LABEL` and `PROPERTIES (...)` declarations. |
| **Schemaless / Hybrid Properties** | Rapidly evolving Neo4j ontologies with **50+ node types and 150+ edge types**, polymorphic edges across many entity types, or latency-sensitive multi-label quantified paths (`-[:a|b|c]->{1,3}`). | Unified node and edge tables using `DYNAMIC LABEL (label)` + `DYNAMIC PROPERTIES (properties)` (`JSON`), keeping frequently filtered columns as static typed properties alongside the JSON payload. |

> [!WARNING]
> **Critical `DYNAMIC LABEL` Gotcha:** If you adopt schemaless dynamic labels in production, always store label values in **lowercase** and enforce `CHECK (label = LOWER(label))`. Rows containing uppercase or mixed-case values silently receive *no* dynamic label and disappear from labeled `MATCH` patterns.

## 3. Physical Co-Location: Interleaving & Composite Keys

- **Interleave `M:N` Edge Tables in Their Source Node (`INTERLEAVE IN PARENT`):** Both `ConceptRelation` and `ConceptKnowledgeLink` lead their primary key with `concept_id` and declare `INTERLEAVE IN PARENT Concept ON DELETE CASCADE`. Outgoing forward traversals (`(c)-[:RelatedTo]->` and `(c)-[:MentionsChunk]->`) execute as **local primary-key prefix seeks** inside the same storage split — zero cross-machine RPCs to find a node's adjacency list.
- **Strict `1:N` Containment Child Nodes:** Because every `KnowledgeChunk` belongs to exactly one parent `KnowledgeDoc`, interleaving `KnowledgeChunk` in `KnowledgeDoc` physically co-locates all chunks with their document AND lets `KnowledgeChunk` project directly as the `HasChunk` edge without a separate edge table.
- **Always Reference the Full Composite Key:** Interleaving changes `KnowledgeChunk`'s primary key to `(doc_id, chunk_id)`. Notice how both `MfgOntologyGraph` (`KEY (doc_id, chunk_id)`) and `ConceptKnowledgeLink` (`DESTINATION KEY (doc_id, chunk_id)`) reference **both** columns. Referencing only `chunk_id` against a composite key compiles but silently matches unrelated chunks sharing the same local `chunk_id`.

## 4. Cardinality-Safe Edge Folding (`Asset AS InstanceOf`)

Each physical factory `Asset` belongs to **exactly one** `EquipmentClass` (`many-to-1`). By storing `concept_id` directly on `Asset` and projecting `Asset AS InstanceOf` in `EDGE TABLES`, we eliminate an entire physical edge table and save a write on every asset insert.

- **Guardrail 1:** Never put `ON DELETE CASCADE` on a folded foreign key (`FK_Asset_Concept`), because deleting the `Concept` would delete the entire `Asset` row rather than just the edge.
- **Guardrail 2:** Never fold an `M:N` relationship (like `ConceptKnowledgeLink`) into a node table by adding target keys to the node's PK — doing so duplicates node rows and corrupts `COUNT(n)` node aggregations.

## 5. Referential Integrity, Destination Join Elimination & Reverse Indexes

- **Destination Foreign Keys Unlock Join Elimination:** Declaring `FOREIGN KEY (dst_concept_id) REFERENCES Concept (concept_id)` lets Spanner's optimizer skip scanning the destination `Concept` table entirely when a query only needs `dst_concept_id`.
- **Same-Node-Type Cascade Rule:** Because `ConceptRelation` connects `Concept` -> `Concept`, Spanner disallows combining `INTERLEAVE IN PARENT Concept ON DELETE CASCADE` with a second `ON DELETE CASCADE` FK pointing back to `Concept`. Our schema uses `INTERLEAVE IN PARENT Concept ON DELETE CASCADE` + an enforced non-cascading FK on `dst_concept_id` to maximize forward traversal locality while preserving strict referential integrity.
- **Hub Node Contention Trade-off:** If your production graph inserts thousands of concurrent edges per second into a single super-node, consider an informational foreign key (`NOT ENFORCED`) on the target table to eliminate write-lock contention on the hub row (accepting application-managed dangling-edge cleanup).
- **Reverse Covering Indexes (`STORING`):** Forward interleaving accelerates `(src)-[e]->(dst)`, but reverse (`(dst)<-[e]-(src)`) and undirected (`-[e]-`) traversals require a reverse index keyed by destination first (`ConceptRelationByDst` and `ConceptKnowledgeLinkByChunk`) with `STORING (...)` on non-key edge properties for 100% index-only scans. Never include PK columns inside `STORING` — Spanner already includes them automatically and rejects duplicates.

## 6. ScaNN Vector Index & Full-Text Search Best Practices

- **Fixed Dimension Constraint:** Declare `ARRAY<FLOAT32>(vector_length=>768)` matching `text-embedding-005` (`FLOAT32` cuts storage and memory bandwidth in half compared to `FLOAT64`).
- **Build After Bulk Load & Auto-Tune:** Omit `tree_depth` and `num_leaves` on small-to-medium tables so Spanner auto-selects cluster geometry. For large production tables, target **200 to 1,000 rows per leaf** (`tree_depth = 2` for <10M rows; `tree_depth = 3` up to ~10B rows).
- **Filtered Vector Search Layout:** Include low-cardinality filter columns in `STORING (domain_tag, section_title)` for leaf-level filtering (used in this lab), or add highly selective equality columns as extra key columns after the embedding column (`ON KnowledgeChunk(embedding, domain_tag)`), or build a partial vector index (`WHERE domain_tag = 'ROBOTICS' AND embedding IS NOT NULL`).

## Official Documentation

- [Cloud Spanner Schema Design Best Practices](https://docs.cloud.google.com/spanner/docs/schema-design) — Official Google Cloud guide covering primary key design, avoiding hotspots, table interleaving, secondary indexes, and foreign keys.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 3: Schema & Graph](./03-schema-and-graph.md) | [🏠 Workshop Home](../README.md) | [Step 5: Populate Data →](./05-populate-data-and-embeddings.md) |
