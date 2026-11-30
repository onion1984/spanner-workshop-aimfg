-- =============================================================================
-- Step 3: Core Tables, Property Graph, and Embedding Model
-- Database: mfg-ontology (GoogleSQL dialect)
-- Note: Replace YOUR_PROJECT_ID in CREATE MODEL before running in Spanner Studio
-- =============================================================================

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
-- Note: Same-node-type edge (Concept -> Concept) uses INTERLEAVE IN PARENT Concept ON DELETE CASCADE
-- plus an enforced non-cascading FK on dst_concept_id (Spanner disallows dual cascades to the same table).
CREATE TABLE ConceptRelation (
  concept_id     INT64 NOT NULL,
  dst_concept_id INT64 NOT NULL,
  rel_type       STRING(32) NOT NULL, -- IS_A | PART_OF | CAUSES | INDICATES | MITIGATED_BY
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

-- 8. Remote Embedding Model via Gemini Enterprise Agent Platform (text-embedding-005)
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
