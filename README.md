# Multi-Modal Ontology & Vector Search on Cloud Spanner for Smart Manufacturing

[![Cloud Spanner](https://img.shields.io/badge/Google%20Cloud-Spanner-4285F4?logo=googlecloud&logoColor=white)](https://cloud.google.com/spanner)
[![Spanner Graph](https://img.shields.io/badge/Spanner%20Graph-ISO%20GQL-34A853)](https://cloud.google.com/spanner/docs/graph/overview)
[![ScaNN Vector Search](https://img.shields.io/badge/Vector%20Search-ScaNN%20%26%20KNN-FBBC05)](https://cloud.google.com/spanner/docs/find-approximate-nearest-neighbors)
[![Estimated Time](https://img.shields.io/badge/Duration-~115%20min-EA4335)](#workshop-steps)

Build, query, and tune a **single unified Cloud Spanner multi-modal database** — combining **Property Graph (ISO GQL)**, **ScaNN Vector Search**, **Full-Text Search**, **Relational SQL**, and inline **Gemini Enterprise Agent Platform (`ML.PREDICT`)** embeddings — for industrial robotics and PLC root-cause analysis (RCA).

> **Ready to begin?** 👉 **[Start Step 1: Introduction & Scenario Overview →](./steps/01-introduction.md)**

![Migrating robotics ontology and vector search to Cloud Spanner](./img/architecture-migration.png)

---

## Workshop Steps

Navigate directly to any step below, or follow the **Previous / Next** links at the top and bottom of every page.

| Step | Topic | Duration | Who Runs | Companion SQL |
| :---: | :--- | :---: | :---: | :--- |
| **1** | [Introduction & Scenario Overview](./steps/01-introduction.md) | 10 min | All Participants | — |
| **2** | [Prerequisites: Spanner Instance, Developer IAM Accounts & Permissions](./steps/02-setup.md) | 15 min | Admin *(Pre-workshop)* | — |
| **3** | [Create Database, Tables, Property Graph & Embedding Model](./steps/03-schema-and-graph.md) | 15 min | **1 Designated Participant** | [`01_schema_graph_model.sql`](./sql/01_schema_graph_model.sql) |
| **4** | [Schema Design Best Practices](./steps/04-schema-best-practices.md) | 15 min | All Participants *(Read)* | — |
| **5** | [Populate Synthetic Robotics & PLC Data with Inline Embeddings](./steps/05-populate-data-and-embeddings.md) | 10 min | **1 Designated Participant** | [`02_populate_with_embeddings.sql`](./sql/02_populate_with_embeddings.sql)<br>[`03_postload_indexes.sql`](./sql/03_postload_indexes.sql) |
| **6** | [Multi-Modal Queries (Graph + Vector + Full-Text + Relational)](./steps/06-multimodal-queries.md) | 30 min | All Participants | [`04_multimodal_queries.sql`](./sql/04_multimodal_queries.sql) |
| **7** | [Graph Query Best Practices & Execution Plan Profiling](./steps/07-query-tuning.md) | 20 min | All Participants | [`05_query_tuning_before_after.sql`](./sql/05_query_tuning_before_after.sql) |
| **8** | [Clean Up](./steps/08-cleanup.md) | 5 min | Admin *(Post-workshop)* | — |

> [!IMPORTANT]
> **Shared Database Model:** All workshop participants work on the **same `mfg-ontology` database** inside the shared Spanner instance. To avoid DDL/DML conflicts, **only one designated participant (or the instructor)** should execute **Steps 3 through 5**. Once the database is created and populated, **all participants** run **Steps 6 and 7** concurrently against `mfg-ontology`.

---

## What You Will Learn

- **Consolidate Dual-Database Stacks:** Migrate from a split **Neo4j + Milvus** architecture to a single strongly consistent, ACID **Cloud Spanner** database with zero sync pipelines.
- **Zero-Python Inline Embeddings:** Provision a Cloud Spanner instance (Free Trial or Enterprise Edition) and generate 768-dimensional `text-embedding-005` vectors directly inside Spanner Studio via `CREATE MODEL` and `ML.PREDICT`.
- **Production Schema Design:** Apply Spanner Graph best practices including physical co-location (`INTERLEAVE IN PARENT`), cardinality-safe folded `N:1` edges, reverse covering indexes, and post-load ScaNN vector & full-text index builds.
- **Five Progressive Multi-Modal Queries:**
  1. Pure ISO GQL ontology traversal (`IS_A`, `HAS_PART`, `CAUSES`, `INDICATES`)
  2. Exact KNN (`COSINE_DISTANCE`) vs. ScaNN ANN (`APPROX_COSINE_DISTANCE`)
  3. Graph-First ontology localization + scoped vector retrieval
  4. Hybrid Tri-Modal Search (Graph + Vector + Full-Text with Reciprocal Rank Fusion)
  5. Reverse GraphRAG (Vector-First -> Reverse Graph Expansion -> Impacted P1 Assets)
- **Execution Plan Tuning:** Profile and optimize GQL queries in Spanner Studio's **Explanation** visualizer to eliminate full scans, star-query Cartesian explosions, and super-node fan-out.

---

## Prerequisites

- **Workshop Organizers / Admins:** Complete [Step 2: Prerequisites — Spanner Instance, Developer IAM Accounts & Permissions](./steps/02-setup.md) before the session to provision developer Cloud Identity accounts, the `spanner-workshop-devs` security group, Spanner-to-AI IAM (`roles/spanner.serviceAgent`), and the shared Spanner Enterprise instance (`YOUR_INSTANCE_ID`).
- **Workshop Participants:** Sign in to the **Google Cloud Console** with your assigned developer IAM account and open **Spanner Studio** — no local Python environment or external ETL scripts are required.

---

## Repository Structure

```text
.
├── README.md                                  # Workshop overview & step index
├── steps/                                     # Step-by-step hands-on lab guide
│   ├── 01-introduction.md
│   ├── 02-setup.md
│   ├── 03-schema-and-graph.md
│   ├── 04-schema-best-practices.md
│   ├── 05-populate-data-and-embeddings.md
│   ├── 06-multimodal-queries.md
│   ├── 07-query-tuning.md
│   └── 08-cleanup.md
├── sql/                                       # Ready-to-run SQL & ISO GQL scripts
│   ├── README.md
│   ├── 01_schema_graph_model.sql
│   ├── 02_populate_with_embeddings.sql
│   ├── 03_postload_indexes.sql
│   ├── 04_multimodal_queries.sql
│   └── 05_query_tuning_before_after.sql
└── img/                                       # Architecture & schema diagrams
    ├── architecture-migration.png
    └── schema-topology.png
```

---

👉 **[Begin the Workshop: Step 1 — Introduction & Scenario Overview →](./steps/01-introduction.md)**
