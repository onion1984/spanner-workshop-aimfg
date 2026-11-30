-- =============================================================================
-- Step 7: Graph Query Best Practices — Before & After Tuning Exercises
-- Inspect each pair in Spanner Studio -> Explanation tab (or --query-mode=PROFILE)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Exercise 7.1: Selective Anchor Ordering & Prefix Seeks
-- -----------------------------------------------------------------------------
-- [7.1 BEFORE] Unselective pattern first + non-sargable LOWER() prevents index seek
GRAPH MfgOntologyGraph
MATCH (eq:Concept)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept),
      (a:Asset)-[:InstanceOf]->(eq:Concept)
WHERE LOWER(a.asset_tag) = 'rob-6ax-01'
RETURN a.asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;

-- [7.1 AFTER] Anchor directly on selective indexed AssetByTag key + chain forward
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
      -[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN a.asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;

-- -----------------------------------------------------------------------------
-- Exercise 7.2: Eliminating Multi-Arm Star Query Cartesian Explosions
-- Hub 90002 (GeneralWorkcellAlarm) has 6 incoming Symptoms AND 2,000 outgoing Signals.
-- -----------------------------------------------------------------------------
-- [7.2 BEFORE] Comma-separated 2-arm MATCH creates 6 x 2,000 = 12,000 row Cartesian product!
GRAPH MfgOntologyGraph
MATCH (sym:Concept)-[r1:RelatedTo {rel_type: 'IS_A'}]->(hub:Concept {concept_code: 'DOM-GENERAL-ALARM'}),
      (hub)-[r2:RelatedTo {rel_type: 'MONITORS'}]->(sig:Concept)
RETURN
  hub.concept_code,
  COUNT(DISTINCT sym.concept_id) AS symptom_count,
  COUNT(DISTINCT sig.concept_id) AS signal_count;

-- [7.2 AFTER] Chained NEXT + GROUP BY evaluates each arm independently (6 + 2,000 rows!)
GRAPH MfgOntologyGraph
MATCH (hub:Concept {concept_code: 'DOM-GENERAL-ALARM'})
      <-[r1:RelatedTo {rel_type: 'IS_A'}]-(sym:Concept)
RETURN hub, COUNT(DISTINCT sym.concept_id) AS symptom_count
GROUP BY hub
NEXT
MATCH (hub:Concept)-[r2:RelatedTo {rel_type: 'MONITORS'}]->(sig:Concept)
RETURN
  hub.concept_code,
  symptom_count,
  COUNT(DISTINCT sig.concept_id) AS signal_count
GROUP BY hub.concept_code, symptom_count;

-- -----------------------------------------------------------------------------
-- Exercise 7.3: Always Re-Specify Node Labels Across NEXT
-- -----------------------------------------------------------------------------
-- [7.3 BEFORE] Omitting :Concept on eq after NEXT risks Distributed Union across node tables
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
RETURN a.asset_tag, eq
NEXT
MATCH (eq)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;

-- [7.3 AFTER] Explicitly re-specify (eq:Concept) in the NEXT MATCH stage
GRAPH MfgOntologyGraph
MATCH (a:Asset {asset_tag: 'ROB-6AX-01'})-[:InstanceOf]->(eq:Concept)
RETURN a.asset_tag, eq
NEXT
MATCH (eq:Concept)-[r:RelatedTo {rel_type: 'HAS_PART'}]->(sub:Concept)
RETURN asset_tag, eq.concept_code AS equipment_code, sub.concept_code AS subsystem_code
ORDER BY subsystem_code;

-- -----------------------------------------------------------------------------
-- Exercise 7.4: Bounding Super-Node Fan-Out (Hub Exclusion & IS_FIRST)
-- Traversing from ALM-SRV-410 hits hub DOM-GENERAL-ALARM (2,000 outgoing edges!).
-- -----------------------------------------------------------------------------
-- [7.4 BEFORE] Unbounded traversal explodes through hub 90002 into 2,000 synthetic signals
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      -[r:RelatedTo]->{1,2}(neighbor:Concept)
RETURN COUNT(DISTINCT neighbor.concept_id) AS reachable_concepts;

-- [7.4 AFTER A] Deterministic hub exclusion via precomputed is_hub flag (skips 2,000 noise edges)
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      ((c:Concept WHERE c.is_hub = FALSE)-[r:RelatedTo]->(next_c:Concept WHERE next_c.is_hub = FALSE)){1,2}(neighbor:Concept)
RETURN COUNT(DISTINCT neighbor.concept_id) AS reachable_concepts;

-- [7.4 AFTER B] Per-node edge cap using FILTER IS_FIRST(...) inside quantified edge subquery
GRAPH MfgOntologyGraph
MATCH (start_c:Concept {concept_code: 'ALM-SRV-410'})
      -[r:RelatedTo WHERE r IN {
          MATCH -[selected_r:RelatedTo]->
          FILTER IS_FIRST(5) OVER (
            PARTITION BY SOURCE_NODE_ID(selected_r)
            ORDER BY selected_r.confidence DESC
          )
          RETURN selected_r
        }]->{1,2}(neighbor:Concept)
RETURN
  neighbor.concept_code,
  neighbor.concept_type,
  neighbor.canonical_name
ORDER BY neighbor.concept_code
LIMIT 10;

-- -----------------------------------------------------------------------------
-- Exercise 7.5: Deep Quantified Paths — Lightweight Recursion & Late Materialization
-- -----------------------------------------------------------------------------
-- [7.5 BEFORE] Binding full path p + calling NODES(p) forces RecursiveScan to fetch
-- full Concept rows (including wide description columns) at every intermediate hop.
GRAPH MfgOntologyGraph
MATCH p = (eq:Concept {concept_code: 'EQ-ROBOT-6AXIS'})
          -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}(dst:Concept)
WHERE dst.concept_type = 'Symptom'
RETURN
  dst.concept_code,
  dst.description,
  ARRAY_TRANSFORM(NODES(p), n -> n.concept_id) AS hop_node_ids,
  ARRAY_LENGTH(r) AS hops
ORDER BY hops, dst.concept_code;

-- [7.5 AFTER] Lightweight edge-key recursion (ARRAY_TRANSFORM on edges) + late materialization
-- Deduplicate destination keys first, then fetch wide description ONLY for surviving rows.
GRAPH MfgOntologyGraph
MATCH (eq:Concept {concept_code: 'EQ-ROBOT-6AXIS'})
      -[r:RelatedTo WHERE r.rel_type IN ('HAS_PART', 'CAUSES', 'INDICATES')]->{1,4}(dst:Concept)
WHERE dst.concept_type = 'Symptom'
RETURN
  dst.concept_id AS target_id,
  MIN(ARRAY_LENGTH(r)) AS min_hops,
  ANY_VALUE(ARRAY_TRANSFORM(r, e -> e.dst_concept_id)) AS sample_edge_path
GROUP BY target_id
NEXT
MATCH (dst:Concept)
WHERE dst.concept_id = target_id
RETURN
  dst.concept_code,
  min_hops,
  sample_edge_path,
  dst.description
ORDER BY min_hops, dst.concept_code;

-- -----------------------------------------------------------------------------
-- Exercise 7.6: Decorrelating NOT EXISTS -> OPTIONAL MATCH ... FILTER IS NULL
-- Find Concepts in the amplified graph that have NO linked KnowledgeChunks yet.
-- -----------------------------------------------------------------------------
-- [7.6 BEFORE] Correlated NOT EXISTS subquery executes row-by-row Anti-Semi Apply
GRAPH MfgOntologyGraph
MATCH (c:Concept)
WHERE NOT EXISTS {
  MATCH (c2:Concept)-[:MentionsChunk]->(k:KnowledgeChunk)
  WHERE c2 = c
}
RETURN c.concept_type, COUNT(*) AS undocumented_concepts
GROUP BY c.concept_type
ORDER BY undocumented_concepts DESC;

-- [7.6 AFTER] Decorrelated OPTIONAL MATCH + FILTER k IS NULL -> set-based anti-semi join
GRAPH MfgOntologyGraph
MATCH (c:Concept)
OPTIONAL MATCH (c)-[:MentionsChunk]->(k:KnowledgeChunk)
FILTER k IS NULL
RETURN c.concept_type, COUNT(*) AS undocumented_concepts
GROUP BY c.concept_type
ORDER BY undocumented_concepts DESC;
