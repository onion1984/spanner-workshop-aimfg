-- =============================================================================
-- Step 6: Multi-Modal Queries (Graph + Vector + Full-Text + Relational + ML.PREDICT)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Exercise 6.1: Pure Ontology Traversal (Neo4j Cypher -> Spanner ISO GQL)
-- Start at physical asset ROB-6AX-01, traverse folded InstanceOf edge and
-- multi-hop HAS_PART / CAUSES / INDICATES edges to find FailureModes & Alarms.
-- -----------------------------------------------------------------------------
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

-- Optional (Exercise 6.1 Graph Visualization in Spanner Studio Graph tab):
-- GRAPH MfgOntologyGraph
-- MATCH p = (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
--           -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}
--           (target:Concept WHERE target.concept_type IN ('FailureMode', 'Symptom'))
-- RETURN TO_JSON(p) AS path_json;

-- -----------------------------------------------------------------------------
-- Exercise 6.2a: Exact Vector Search (KNN) with Inline ML.PREDICT
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- Exercise 6.2b: Approximate Vector Search (ScaNN ANN) Using Vector Index
-- Note: Spanner requires the query vector in APPROX_COSINE_DISTANCE() to be a
-- typed ARRAY<FLOAT32> literal or bound query parameter (@query_vector).
-- -----------------------------------------------------------------------------

-- Statement 1: Generate the 768-dimensional query embedding via ML.PREDICT()
SELECT
  embeddings.values AS query_vector
FROM ML.PREDICT(
  MODEL MfgEmbeddingModel,
  (SELECT 'Axis J3 motor drawing excessive torque and vibrating during deceleration' AS content)
);

-- Statement 2: Run ScaNN ANN vector search using the output of Statement 1
-- Paste the 768 floats from Statement 1 inside ARRAY<FLOAT32>[...]
-- (or replace ARRAY<FLOAT32>[...] with @query_vector in client SDKs / Parameters).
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

-- -----------------------------------------------------------------------------
-- Exercise 6.3: Core Migration Pattern — Graph-First Ontology Localization
--               -> Scoped Exact KNN Vector Retrieval (Single ACID Query!)
-- Replaces: Cypher query in Neo4j -> app-side ID list -> filtered query in Milvus.
-- Automatically filters to APPROVED documents (excludes DEPRECATED SOP-ROB-410-OLD).
-- -----------------------------------------------------------------------------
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
  SUBSTR(k.chunk_text, 1, 140) AS snippet
FROM OntologyChunks AS oc
JOIN KnowledgeChunk AS k
  ON oc.doc_id = k.doc_id AND oc.chunk_id = k.chunk_id
CROSS JOIN QueryVec AS q
WHERE k.embedding IS NOT NULL
ORDER BY cosine_dist ASC
LIMIT 5;

-- -----------------------------------------------------------------------------
-- Exercise 6.4: Hybrid Tri-Modal Search (Graph + Vector + Full-Text Search with RRF)
-- Combines ontology scope from PLC-SAFE-A1 with semantic vector similarity AND
-- exact lexical matching on alarm code "ALM-PN-204" via Reciprocal Rank Fusion.
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- Exercise 6.5: Vector-First GraphRAG (Semantic Entry -> Reverse Graph Expansion
--               -> Live Relational Workcell Asset Impact)
-- No asset tag or alarm code supplied! Raw natural-language symptom -> Vector Search
-- -> Reverse MentionsChunk & RelatedTo traversal -> Affected P1 workcell assets.
-- Note: Uses inline ML.PREDICT + COSINE_DISTANCE for 1-click Spanner Studio execution.
-- For million-row production corpora, swap SeedChunks to APPROX_COSINE_DISTANCE
-- with a bound @query_vector parameter (see Exercise 6.2b).
-- -----------------------------------------------------------------------------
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
