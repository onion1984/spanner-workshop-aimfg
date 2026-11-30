[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Workshop Home](../README.md) &nbsp;|&nbsp; [Next: Step 2 →](./02-setup.md)

<sub>**Steps:** **1. Introduction** · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 1: Introduction & Scenario Overview

⏱️ **Estimated time:** ~10 min

Modern smart manufacturing AI copilots and root-cause analysis (RCA) platforms typically combine two distinct retrieval paradigms:

1. **Ontology Graph Traversal:** Resolving physical factory equipment to canonical equipment classes, subsystems, components, failure modes, and shop-floor alarm codes across multi-hop relationships (`IS_A`, `HAS_PART`, `CAUSES`, `INDICATES`).
2. **Semantic & Lexical Knowledge Retrieval:** Retrieving relevant troubleshooting passages from Standard Operating Procedures (SOPs), OEM servo/PLC manuals, Corrective and Preventive Action (CAPA) reports, and Engineering Change Notices (ECNs) grounded in those ontology concepts.

Traditionally, engineering teams run a **dual-database stack** — such as **Neo4j** for the ontology graph paired with **Milvus** for vector embeddings — stitched together via application-side scatter-gather queries and asynchronous dual-write sync pipelines. Over time, this introduces metadata drift (for example, returning superseded SOP revisions), cross-cluster network latency, and dual operational overhead.

In this hands-on codelab, you will design, build, populate, query, and tune a **single unified Cloud Spanner database** that natively executes **Relational SQL, Property Graph (ISO GQL), ScaNN Vector Search, Full-Text Search, and inline Gemini Enterprise Agent Platform (ML.PREDICT) embeddings** in one strongly consistent, ACID engine.

![Migrating robotics ontology and vector search to Cloud Spanner](../img/architecture-migration.png)

## The Scenario: Industrial Robotics & PLC Root Cause Analysis

You are building the knowledge backbone for an automated factory floor running **6-axis articulated robots**, **high-speed SCARA robots**, **Safety PLCs**, and **machine-vision controllers** across multiple workcells (`Workcell-A1`, `Workcell-B2`, `Packaging-C3`).

When a shop-floor alarm fires — such as:

- **`ALM-SRV-410`** on 6-axis robot `ROB-6AX-01` (*Axis J3 servo amplifier overcurrent & torque spike*),
- **`ALM-PN-204`** on safety PLC `PLC-SAFE-A1` (*PROFINET cyclic I/O watchdog timeout*), or
- **`ALM-EOAT-305`** on SCARA robot `ROB-SCARA-04` (*EOAT pneumatic vacuum gripper pressure drop below 0.45 MPa*),

your application must traverse the robotics/PLC ontology to locate canonical root-cause concepts, rank the most relevant **`APPROVED`** SOP/CAPA excerpts semantically and lexically, and correlate live workcell criticality — all inside a single Spanner query.

## Migration Mental Model: Neo4j + Milvus to Cloud Spanner

| Capability | Legacy Neo4j / Milvus Pattern | Cloud Spanner Multi-Modal Equivalent |
| :--- | :--- | :--- |
| **Ontology Graph Traversal** | Neo4j Cypher (`MATCH (a)-[:CAUSES*1..3]->(b)`) | Spanner Graph ISO GQL (`GRAPH MfgOntologyGraph MATCH ... -[r:RelatedTo]->{1,3}`) |
| **Concept Metadata & Assets** | Node properties or external RDBMS | Strongly typed relational tables (`PRIMARY KEY`, `FOREIGN KEY`, `INTERLEAVE`) |
| **Embedding Generation** | External Python batch pipeline before Milvus upsert | In-database `CREATE MODEL` + `ML.PREDICT` via **Gemini Enterprise Agent Platform** (`text-embedding-005`) |
| **Graph-Scoped Vector Ranking** | Neo4j IDs passed to Milvus `IN [...]` filter (ANN recall risk) | Exact KNN (`COSINE_DISTANCE`) inside the same SQL+GQL query (100% recall on narrowed ontology candidates) |
| **Global Semantic Retrieval** | Milvus ANN (`HNSW` / `IVF_FLAT`) | Spanner ScaNN Vector Index (`CREATE VECTOR INDEX` + `APPROX_COSINE_DISTANCE`) for Vector-First GraphRAG |
| **Exact PLC / Servo Alarm Codes** | External BM25 or regex filtering | Native Full-Text Search (`TOKENIZE_FULLTEXT`, `CREATE SEARCH INDEX`, `SEARCH()`, `SCORE()`) |
| **Consistency & Operations** | Eventual sync across two clusters | Single global ACID transaction, zero sync pipelines, unified IAM and HA |

## Quick Cheat Sheet: Neo4j Cypher to Spanner ISO GQL

| Pattern | Neo4j Cypher | Spanner Graph (ISO GQL) |
| :--- | :--- | :--- |
| **Select Graph** | Implicit per database | `GRAPH MfgOntologyGraph` (or `FROM GRAPH_TABLE(MfgOntologyGraph ...)`) |
| **Variable-Length Path** | `-[r:CAUSES*1..3]->` | `-[r:RelatedTo WHERE r.rel_type = 'CAUSES']->{1,3}` |
| **Chained Stages** | `WITH a, COUNT(b) AS cnt MATCH ...` | `RETURN a, COUNT(b) AS cnt GROUP BY a NEXT MATCH ...` |
| **Post-Join Filter** | `WHERE b IS NULL` | `FILTER b IS NULL` (use `WHERE` inside `OPTIONAL MATCH`, `FILTER` after) |
| **Combine with SQL** | Application-side join | Native `SELECT ... FROM GRAPH_TABLE(MfgOntologyGraph ...) JOIN ...` |

## What You Will Learn

- Provision a Cloud Spanner instance (Free Trial or Enterprise Edition) in `regional-asia-southeast1` and integrate **Gemini Enterprise Agent Platform** (`text-embedding-005`).
- Design a production-grade Spanner Graph + Vector + Full-Text schema using interleaving, folded `N:1` edges, composite-key containment, and reverse covering indexes.
- Populate synthetic Robotics & PLC data and generate 768-dimensional embeddings **inline inside Spanner Studio** (zero Python scripts required).
- Build five progressive multi-modal queries: pure GQL traversal, Exact KNN vs. ScaNN ANN, Graph-First ontology-scoped vector search, Hybrid Tri-Modal search with Reciprocal Rank Fusion (RRF), and Vector-First GraphRAG.
- Diagnose and tune GQL execution plans in Spanner Studio's **Explanation** visualizer to eliminate full scans, star-query Cartesian explosions, and super-node fan-out.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Workshop Home](../README.md) | [🏠 Workshop Home](../README.md) | [Step 2: Prerequisites →](./02-setup.md) |
