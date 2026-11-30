-- =============================================================================
-- Step 5.8: Post-Load Vector Index, Full-Text Search Indexes & Graph Reverse Indexes
-- Best Practice: Build ScaNN Vector Indexes AFTER loading initial embedding data.
-- =============================================================================

-- 1. ScaNN Vector Index on KnowledgeChunk(embedding) for ANN search (APPROX_COSINE_DISTANCE)
-- Omitting tree_depth / num_leaves lets Spanner auto-tune for dataset size.
CREATE VECTOR INDEX KnowledgeChunkEmbeddingIdx
  ON KnowledgeChunk (embedding)
  STORING (domain_tag, section_title)
  WHERE embedding IS NOT NULL
  OPTIONS (distance_type = 'COSINE');

-- 2. Full-Text Search Indexes for exact PLC/Robot alarm codes (e.g., "ALM-SRV-410") & keywords
CREATE SEARCH INDEX KnowledgeChunkSearchIdx
  ON KnowledgeChunk (chunk_tokens)
  STORING (section_title, domain_tag);

CREATE SEARCH INDEX ConceptNameSearchIdx
  ON Concept (name_tokens)
  STORING (concept_code, canonical_name, concept_type);

-- 3. Forward Property-Filtering Covering Index on ConceptRelation
CREATE INDEX ConceptRelationBySrcType
  ON ConceptRelation (concept_id, rel_type, dst_concept_id)
  STORING (confidence, updated_at),
  INTERLEAVE IN Concept;

-- 4. Reverse Covering Index on ConceptRelation for incoming (<-[r:RelatedTo]-) & undirected traversals
CREATE INDEX ConceptRelationByDst
  ON ConceptRelation (dst_concept_id, rel_type, concept_id)
  STORING (confidence, updated_at);

-- 5. Reverse Covering Index on ConceptKnowledgeLink for Vector-First GraphRAG (Chunk <-[:MentionsChunk]- Concept)
CREATE INDEX ConceptKnowledgeLinkByChunk
  ON ConceptKnowledgeLink (doc_id, chunk_id, concept_id)
  STORING (link_type, relevance_weight);
