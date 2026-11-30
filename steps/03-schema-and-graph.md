[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 2](./02-setup.md) &nbsp;|&nbsp; [Next: Step 4 →](./04-schema-best-practices.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · **3. Schema & Graph** · [4. Schema Best Practices](./04-schema-best-practices.md) · [5. Populate Data](./05-populate-data-and-embeddings.md) · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 3: Create Database, Tables, Property Graph & Embedding Model

⏱️ **Estimated time:** ~15 min

> [!IMPORTANT]
> **Shared Database Workshop — Run by One Participant Only:** All participants work on the **same `mfg-ontology` database**. Only **one designated participant (or the instructor)** should execute **Steps 3 through 5** (database creation, schema DDL, data population, and index builds). All other participants can follow along, read [Step 4: Schema Design Best Practices](./04-schema-best-practices.md), and then join in at [Step 6: Multi-Modal Queries](./06-multimodal-queries.md) once the shared database is ready.

> [!NOTE]
> **Companion SQL script:** [`sql/01_schema_graph_model.sql`](../sql/01_schema_graph_model.sql) — Core tables, property graph, and embedding model DDL.

From this step through Step 7, you will perform all database creation, schema authoring, data loading, multi-modal querying, and execution plan profiling directly in **Spanner Studio** inside the Google Cloud Console.

## Review the Target Schema & Graph Topology

![Manufacturing ontology property graph and physical storage layout](../img/schema-topology.png)

Our schema models six strongly typed tables and projects them into a single property graph (`MfgOntologyGraph`):

- **Node Tables:**
  - `Concept`: the canonical ontology vocabulary storing all 6 abstract domain tiers (`WorkcellDomain`, `EquipmentClass`, `Subsystem`, `Component`, `FailureMode`, and `Symptom` alarm codes such as `ALM-SRV-410`), acting as the semantic spine that connects physical machines (`Asset`) to troubleshooting documents (`KnowledgeChunk`). It also serves as the `INTERLEAVE IN PARENT` anchor for outgoing graph edges and flags root taxonomy super-nodes via `is_hub`.
  - `Asset`: physical shop-floor robots and PLCs (e.g., `ROB-6AX-01` in `Workcell-A1`) with criticality and operational status.
  - `KnowledgeDoc` and `KnowledgeChunk`: OEM manuals, SOPs, CAPAs, and their embedded text chunks (`KnowledgeChunk` is an interleaved child of `KnowledgeDoc` with composite key `(doc_id, chunk_id)`).
- **Edge Tables:**
  - `ConceptRelation` (`RelatedTo`): self-referential ontology hierarchy and causal edges (`IS_A`, `HAS_PART`, `CAUSES`, `INDICATES`, `CONNECTED_TO`, `MONITORS`), interleaved in source `Concept`.
  - `Asset AS InstanceOf`: folded `N:1` edge mapping each physical robot/PLC to its `EquipmentClass` concept without an extra edge table.
  - `KnowledgeChunk AS HasChunk`: strict `1:N` containment edge reusing the interleaved child table.
  - `ConceptKnowledgeLink AS MentionsChunk`: `M:N` bridge linking ontology concepts to SOP/manual/CAPA chunks, interleaved in `Concept`.

> [!TIP]
> **Why does `Asset` (and `KnowledgeChunk`) appear in both `NODE TABLES` and `EDGE TABLES`?** A Spanner Property Graph is a *logical view* over relational tables—it does not duplicate data. Because each `Asset` belongs to **exactly one** `EquipmentClass` (`N:1`), its `concept_id` foreign key already lives on the `Asset` row, so projecting `Asset AS InstanceOf` eliminates an extra physical edge table and join hop. See [Step 4, Section 4: Cardinality-Safe Edge Folding](./04-schema-best-practices.md#4-cardinality-safe-edge-folding-asset-as-instanceof) for the design rules and guardrails.

## Create the `mfg-ontology` Database

1. In the Google Cloud Console, navigate to **Spanner** -> **Instances** -> **`YOUR_INSTANCE_ID`** *(e.g., `mfg-ontology-instance`)*.
2. Click **Create database**.
3. Set **Database name** to `mfg-ontology`.
4. Under **Database dialect**, select **GoogleSQL**.
5. Click **Create**.

## Apply Core Tables, Property Graph, and Embedding Model DDL

1. Open your newly created `mfg-ontology` database and click **Spanner Studio** in the left navigation menu.
2. Open a new query tab (**+ New tab**).
3. Copy the DDL below, **replace `YOUR_PROJECT_ID` in the `CREATE MODEL` statement at the bottom with your actual GCP Project ID**, and click **Run**.

```sql
-- 1. Ontology Concept Node Table
CREATE TABLE Concept (
  concept_id     INT64 NOT NULL,
  concept_code   STRING(64) NOT NULL,
  concept_type   STRING(32) NOT NULL, -- EquipmentClass | Subsystem | Component | FailureMode | Symptom | WorkcellDomain
  canonical_name STRING(256) NOT NULL,
  description    STRING(MAX),
  name_tokens    TOKENLIST AS (
                   TOKENIZE_FULLTEXT(CONCAT(concept_code, ' ', canonical_name, ' ', COALESCE(description, '')))
                 ) HIDDEN,
  is_hub         BOOL NOT NULL DEFAULT (FALSE),
) PRIMARY KEY (concept_id);

CREATE UNIQUE INDEX ConceptByCode
  ON Concept (concept_code)
  STORING (concept_type, canonical_name, is_hub);

-- 2. Physical Workcell Asset Node Table (with folded N:1 InstanceOf edge)
CREATE TABLE Asset (
  asset_id    INT64 NOT NULL,
  asset_tag   STRING(64) NOT NULL,
  concept_id  INT64 NOT NULL,
  workcell    STRING(64) NOT NULL,
  criticality STRING(16) NOT NULL, -- P1 | P2 | P3
  status      STRING(32) NOT NULL, -- ACTIVE | FAULTED | MAINTENANCE
  CONSTRAINT FK_Asset_Concept FOREIGN KEY (concept_id) REFERENCES Concept (concept_id),
) PRIMARY KEY (asset_id);

CREATE UNIQUE INDEX AssetByTag
  ON Asset (asset_tag)
  STORING (concept_id, workcell, criticality, status);

CREATE INDEX AssetByConcept
  ON Asset (concept_id, asset_id)
  STORING (asset_tag, workcell, criticality, status);

-- 3. Self-Referential Ontology Edge Table (Interleaved in source Concept)
CREATE TABLE ConceptRelation (
  concept_id     INT64 NOT NULL,
  dst_concept_id INT64 NOT NULL,
  rel_type       STRING(32) NOT NULL, -- IS_A | HAS_PART | CAUSES | INDICATES | CONNECTED_TO | MONITORS
  confidence     FLOAT64 NOT NULL DEFAULT (1.0),
  updated_at     TIMESTAMP NOT NULL OPTIONS (allow_commit_timestamp = true),
  CONSTRAINT FK_ConceptRelation_Dst FOREIGN KEY (dst_concept_id) REFERENCES Concept (concept_id),
) PRIMARY KEY (concept_id, dst_concept_id, rel_type),
  INTERLEAVE IN PARENT Concept ON DELETE CASCADE;

-- 4. Knowledge Document Parent Node Table (SOPs, OEM Manuals, CAPA Reports, ECNs)
CREATE TABLE KnowledgeDoc (
  doc_id          INT64 NOT NULL,
  doc_code        STRING(64) NOT NULL,
  doc_type        STRING(32) NOT NULL, -- SOP | OEM_MANUAL | CAPA_REPORT | ECN
  title           STRING(256) NOT NULL,
  approval_status STRING(32) NOT NULL, -- APPROVED | DRAFT | DEPRECATED
  revision        INT64 NOT NULL,
) PRIMARY KEY (doc_id);

-- 5. Strict 1:N Containment Child Node Table (Knowledge Chunks + FTS Tokens + 768-d Embeddings)
CREATE TABLE KnowledgeChunk (
  doc_id        INT64 NOT NULL,
  chunk_id      INT64 NOT NULL,
  section_title STRING(256) NOT NULL,
  chunk_text    STRING(MAX) NOT NULL,
  domain_tag    STRING(32) NOT NULL, -- ROBOTICS | PLC | FIELDBUS | EOAT | SAFETY
  chunk_tokens  TOKENLIST AS (
                  TOKENIZE_FULLTEXT(CONCAT(section_title, ' ', chunk_text))
                ) HIDDEN,
  embedding     ARRAY<FLOAT32>(vector_length=>768),
) PRIMARY KEY (doc_id, chunk_id),
  INTERLEAVE IN PARENT KnowledgeDoc ON DELETE CASCADE;

-- 6. M:N Concept-to-KnowledgeChunk Edge Table (Interleaved in source Concept)
CREATE TABLE ConceptKnowledgeLink (
  concept_id       INT64 NOT NULL,
  doc_id           INT64 NOT NULL,
  chunk_id         INT64 NOT NULL,
  link_type        STRING(32) NOT NULL, -- DESCRIBES | TROUBLESHOOTS | MITIGATES
  relevance_weight FLOAT64 NOT NULL,
  CONSTRAINT FK_CKL_Chunk FOREIGN KEY (doc_id, chunk_id)
    REFERENCES KnowledgeChunk (doc_id, chunk_id) ON DELETE CASCADE,
) PRIMARY KEY (concept_id, doc_id, chunk_id),
  INTERLEAVE IN PARENT Concept ON DELETE CASCADE;

-- 7. Property Graph Definition
CREATE OR REPLACE PROPERTY GRAPH MfgOntologyGraph
  NODE TABLES (
    Concept
      KEY (concept_id)
      LABEL Concept
      PROPERTIES (concept_id, concept_code, concept_type, canonical_name, description, is_hub),
    Asset
      KEY (asset_id)
      LABEL Asset
      PROPERTIES (asset_id, asset_tag, concept_id, workcell, criticality, status),
    KnowledgeDoc
      KEY (doc_id)
      LABEL KnowledgeDoc
      PROPERTIES (doc_id, doc_code, doc_type, title, approval_status, revision),
    KnowledgeChunk
      KEY (doc_id, chunk_id)
      LABEL KnowledgeChunk
      PROPERTIES (doc_id, chunk_id, section_title, chunk_text, domain_tag)
  )
  EDGE TABLES (
    ConceptRelation
      KEY (concept_id, dst_concept_id, rel_type)
      SOURCE KEY (concept_id) REFERENCES Concept (concept_id)
      DESTINATION KEY (dst_concept_id) REFERENCES Concept (concept_id)
      LABEL RelatedTo
      PROPERTIES (concept_id AS src_concept_id, dst_concept_id, rel_type, confidence, updated_at),
    Asset AS InstanceOf
      KEY (asset_id)
      SOURCE KEY (asset_id) REFERENCES Asset (asset_id)
      DESTINATION KEY (concept_id) REFERENCES Concept (concept_id)
      LABEL InstanceOf
      PROPERTIES (workcell, criticality),
    KnowledgeChunk AS HasChunk
      KEY (doc_id, chunk_id)
      SOURCE KEY (doc_id) REFERENCES KnowledgeDoc (doc_id)
      DESTINATION KEY (doc_id, chunk_id) REFERENCES KnowledgeChunk (doc_id, chunk_id)
      LABEL HasChunk
      PROPERTIES (section_title, domain_tag),
    ConceptKnowledgeLink AS MentionsChunk
      KEY (concept_id, doc_id, chunk_id)
      SOURCE KEY (concept_id) REFERENCES Concept (concept_id)
      DESTINATION KEY (doc_id, chunk_id) REFERENCES KnowledgeChunk (doc_id, chunk_id)
      LABEL MentionsChunk
      PROPERTIES (link_type, relevance_weight)
  );

-- 8. Remote Embedding Model on Gemini Enterprise Agent Platform (text-embedding-005)
-- IMPORTANT: Replace YOUR_PROJECT_ID with your actual GCP Project ID
CREATE MODEL MfgEmbeddingModel
INPUT (
  content STRING(MAX)
)
OUTPUT (
  embeddings STRUCT<values ARRAY<FLOAT32>>
)
REMOTE OPTIONS (
  endpoint = '//aiplatform.googleapis.com/projects/YOUR_PROJECT_ID/locations/asia-southeast1/publishers/google/models/text-embedding-005'
);
```

> [!WARNING]
> **Why did we NOT create `CREATE VECTOR INDEX` here?** Cloud Spanner's ScaNN vector index partitions your vector space into tree clusters based on the data present at build time. Creating a vector index on an *empty* table results in poor cluster centroids and degraded recall until rebuilt. Always build vector indexes **after** initial bulk data loading ([Step 5.5](./05-populate-data-and-embeddings.md#55-build-post-load-scann-vector-full-text-search--reverse-graph-indexes)).

## Verify the Created Schema Objects

Run this metadata check in Spanner Studio to confirm all 6 tables, `MfgOntologyGraph`, and `MfgEmbeddingModel` are registered:

```sql
SELECT 'TABLE' AS object_type, TABLE_NAME AS object_name
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = ''
UNION ALL
SELECT 'PROPERTY_GRAPH', PROPERTY_GRAPH_NAME
FROM INFORMATION_SCHEMA.PROPERTY_GRAPHS
WHERE PROPERTY_GRAPH_SCHEMA = ''
UNION ALL
SELECT 'MODEL', MODEL_NAME
FROM INFORMATION_SCHEMA.MODELS
WHERE MODEL_SCHEMA = ''
ORDER BY object_type, object_name;
```

You should see output similar to:

```text
object_type     object_name
MODEL           MfgEmbeddingModel
PROPERTY_GRAPH  MfgOntologyGraph
TABLE           Asset
TABLE           Concept
TABLE           ConceptKnowledgeLink
TABLE           ConceptRelation
TABLE           KnowledgeChunk
TABLE           KnowledgeDoc
```

In Spanner Studio's left-hand Explorer pane, expand **Graphs** -> **`MfgOntologyGraph`** to inspect the nodes, edges, and properties visually.

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 2: Prerequisites](./02-setup.md) | [🏠 Workshop Home](../README.md) | [Step 4: Schema Best Practices →](./04-schema-best-practices.md) |
