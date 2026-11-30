# Companion SQL & ISO GQL Scripts

[🏠 Back to Workshop Home](../README.md)

This directory contains the complete, ready-to-run DDL, DML, index creation, multi-modal query, and query tuning scripts referenced throughout the workshop.

| Script | Workshop Step | Purpose |
| :--- | :--- | :--- |
| [`01_schema_graph_model.sql`](./01_schema_graph_model.sql) | [Step 3: Schema & Graph](../steps/03-schema-and-graph.md) | Creates core relational tables, interleaved child tables, `MfgOntologyGraph` property graph, and the `MfgEmbeddingModel` (`text-embedding-005`) `CREATE MODEL` definition. |
| [`02_populate_with_embeddings.sql`](./02_populate_with_embeddings.sql) | [Step 5: Populate Data](../steps/05-populate-data-and-embeddings.md) | Inserts curated industrial robotics & PLC ontology concepts, relationships, assets, documents, chunks with inline `ML.PREDICT` embeddings, and synthetic hub amplification rows. |
| [`03_postload_indexes.sql`](./03_postload_indexes.sql) | [Step 5: Populate Data](../steps/05-populate-data-and-embeddings.md#55-build-post-load-scann-vector-full-text-search--reverse-graph-indexes) | Builds the post-load ScaNN vector index, Full-Text search index, and reverse graph covering indexes. |
| [`04_multimodal_queries.sql`](./04_multimodal_queries.sql) | [Step 6: Multi-Modal Queries](../steps/06-multimodal-queries.md) | All five progressive multi-modal queries (Exercises 6.1 through 6.5). |
| [`05_query_tuning_before_after.sql`](./05_query_tuning_before_after.sql) | [Step 7: Query Tuning](../steps/07-query-tuning.md) | Side-by-side Before/After GQL tuning queries for execution plan profiling (Exercises 7.1 through 7.6). |

> [!IMPORTANT]
> Before running [`01_schema_graph_model.sql`](./01_schema_graph_model.sql), replace `YOUR_PROJECT_ID` in the `CREATE MODEL MfgEmbeddingModel` endpoint URL with your actual Google Cloud Project ID.
