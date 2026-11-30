[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 7](./07-query-tuning.md) &nbsp;|&nbsp; [🏁 Workshop Home](../README.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · **8. Clean Up**</sub>

---
# Step 8: Clean Up

⏱️ **Estimated time:** ~5 min

> [!CAUTION]
> **Shared Workshop Instance:** Because all participants share the same Spanner instance and `mfg-ontology` database, only the **workshop organizer / admin** should run this cleanup step after **all** participants have completed the workshop.

To avoid incurring ongoing Cloud Spanner charges after completing this codelab, delete your `YOUR_INSTANCE_ID` Spanner instance (which automatically deletes the `mfg-ontology` database and all tables, graphs, and indexes inside it).

## Option 1: Delete via Google Cloud Console

1. Navigate to **Spanner** -> **Instances** -> **`YOUR_INSTANCE_ID`**.
2. Click **Delete instance** at the top of the page.
3. Type your instance ID to confirm and click **Delete**.

## Option 2: Delete via Cloud Shell (`gcloud`)

```bash
export INSTANCE_ID="YOUR_INSTANCE_ID"
gcloud spanner instances delete "${INSTANCE_ID}" --quiet
```

Verify that the instance has been removed:

```bash
gcloud spanner instances list
```

You should see output similar to:

```text
Listed 0 items.
```

## Congratulations!

You have successfully migrated a dual-database (**Neo4j + Milvus**) industrial robotics and PLC ontology architecture onto a single unified **Cloud Spanner** database — combining **ISO GQL property graph traversal, ScaNN vector search, full-text search, relational governance, and inline Gemini Enterprise Agent Platform `ML.PREDICT` embeddings** in one ACID query engine, and tuned your GQL queries using real execution plan profiling.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 7: Query Tuning](./07-query-tuning.md) | [🏠 Workshop Home](../README.md) | [🏁 Back to Workshop Home](../README.md) |
