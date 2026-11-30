[🏠 Workshop Home](../README.md) &nbsp;|&nbsp; [← Previous: Step 4](./04-schema-best-practices.md) &nbsp;|&nbsp; [Next: Step 6 →](./06-multimodal-queries.md)

<sub>**Steps:** [1. Introduction](./01-introduction.md) · [2. Prerequisites](./02-setup.md) · [3. Schema & Graph](./03-schema-and-graph.md) · [4. Schema Best Practices](./04-schema-best-practices.md) · **5. Populate Data** · [6. Multi-Modal Queries](./06-multimodal-queries.md) · [7. Query Tuning](./07-query-tuning.md) · [8. Clean Up](./08-cleanup.md)</sub>

---
# Step 5: Populate Synthetic Robotics & PLC Data with Inline Embeddings

⏱️ **Estimated time:** ~10 min

> [!IMPORTANT]
> **Shared Database Workshop — Run by One Participant Only:** Because all participants share the same `mfg-ontology` database, only the **one designated participant (or instructor)** running Steps 3–5 should execute the `INSERT` statements and index builds in this step. Running them concurrently from multiple accounts will cause primary-key conflicts. Once verification in [Section 5.5](#verify-loaded-counts--embeddings) succeeds, **all participants** can proceed to [Step 6: Multi-Modal Queries →](./06-multimodal-queries.md).

> [!NOTE]
> **Companion SQL scripts for this step:**
> - [`sql/02_populate_with_embeddings.sql`](../sql/02_populate_with_embeddings.sql) — Curated ontology data, inline `ML.PREDICT` embeddings, and hub amplification
> - [`sql/03_postload_indexes.sql`](../sql/03_postload_indexes.sql) — Post-load ScaNN vector, full-text search, and reverse graph indexes

In this step, you will populate the entire Industrial Robotics & PLC ontology, generate real 768-dimensional `text-embedding-005` vectors **inline during SQL `INSERT`** via **Gemini Enterprise Agent Platform**, amplify the graph with 2,000 synthetic telemetry nodes for realistic Step 7 profiling, and build your post-load ScaNN Vector, Full-Text Search, and Reverse Graph indexes — all inside **Spanner Studio** with zero Python scripts.

## 5.1 Insert Curated Ontology Concepts (33 Rows)

Run this statement in a new Spanner Studio tab to load the 6 ontology tiers, including two hub concepts (`DOM-ALL-AUTOMATION` and `DOM-GENERAL-ALARM`, flagged `is_hub = TRUE` for Step 7):

```sql
INSERT INTO Concept (concept_id, concept_code, concept_type, canonical_name, description, is_hub)
VALUES
  -- Hub / Root Domain Concepts (flagged is_hub = TRUE for Step 7 super-node tuning)
  (90001, 'DOM-ALL-AUTOMATION', 'WorkcellDomain', 'All Factory Automation Equipment', 'Root taxonomy hub grouping all robotic arms, PLCs, and cell controllers.', TRUE),
  (90002, 'DOM-GENERAL-ALARM',  'WorkcellDomain', 'General Workcell Alarm Taxonomy',  'Root alarm hub linked to all shop-floor diagnostic symptoms and telemetry faults.', TRUE),

  -- Equipment Classes
  (10010, 'EQ-ROBOT-6AXIS', 'EquipmentClass', '6-Axis Articulated Industrial Robot', 'High-payload 6-DOF industrial robot arm used for spot welding, machine tending, and heavy pick-and-place.', FALSE),
  (10020, 'EQ-ROBOT-SCARA', 'EquipmentClass', '4-Axis High-Speed SCARA Robot',       'Selective Compliance Assembly Robot Arm for high-speed planar precision assembly.', FALSE),
  (10030, 'EQ-PLC-SAFETY',  'EquipmentClass', 'Safety Programmable Logic Controller', 'SIL-3 / PLe rated Safety PLC orchestrating workcell I/O, light curtains, and PROFINET cycle timing.', FALSE),
  (10040, 'EQ-VISION-CTRL', 'EquipmentClass', 'Industrial 3D Vision Controller',      'Machine-vision guidance controller computing 6-DOF pick coordinates over industrial Ethernet.', FALSE),

  -- Subsystems
  (20010, 'SUB-SERVO-DRIVE',    'Subsystem', 'AC Servo Drive & Motion Axis Subsystem',     'Multi-axis servo amplifier rack regulating motor torque, velocity, and closed-loop position.', FALSE),
  (20020, 'SUB-HARMONIC-GBX',   'Subsystem', 'Harmonic Drive Precision Gearbox Subsystem', 'Zero-backlash strain-wave gear reducer assembly on robot joints J1 through J6.', FALSE),
  (20030, 'SUB-EOAT-PNEUMATIC', 'Subsystem', 'EOAT Pneumatic Vacuum Gripper Subsystem',    'End-of-arm vacuum generator, pneumatic manifold, and part-present sensing.', FALSE),
  (20040, 'SUB-FIELDBUS-PN',    'Subsystem', 'PROFINET / EtherCAT Fieldbus Network',       'Deterministic real-time cyclic I/O communication bus connecting Safety PLC and robot controllers.', FALSE),
  (20050, 'SUB-SAFETY-IO',      'Subsystem', 'Dual-Channel Safety PLC I/O Rack',           'Redundant safety inputs and outputs monitoring E-stops, safety gates, and optical light curtains.', FALSE),
  (20060, 'SUB-POWER-REGEN',    'Subsystem', 'DC Bus & Regenerative Braking Subsystem',    'Shared DC bus capacitor bank and dump resistor dissipating kinetic energy during rapid deceleration.', FALSE),

  -- Components
  (30010, 'CMP-J3-MOTOR',     'Component', 'Axis J3 Brushless AC Servo Motor',            'Primary elbow-axis permanent-magnet synchronous motor carrying peak payload torque.', FALSE),
  (30020, 'CMP-ABS-ENC-BAT',  'Component', 'Absolute Multi-Turn Encoder Backup Battery',  '3.6V lithium backup pack preserving multi-turn shaft position counters when mains power is off.', FALSE),
  (30030, 'CMP-HARM-SEAL',    'Component', 'Harmonic Reducer Flexspline & Grease Seal',   'Precision flexspline cup and lip seal retaining synthetic molybdenum grease inside Joint J3.', FALSE),
  (30040, 'CMP-SOLENOID-VLV', 'Component', '5/2-Way Pneumatic Solenoid Valve',            '24V DC pilot-operated air valve actuating gripper clamp and vacuum blow-off circuits.', FALSE),
  (30050, 'CMP-PN-HARNESS',   'Component', 'Shielded CAT6A PROFINET Dress-Pack Harness',  'High-flex torsion-rated industrial Ethernet cable routed through robot upper-arm dress pack.', FALSE),
  (30060, 'CMP-SAFETY-RELAY', 'Component', 'Dual-Channel Force-Guided Safety Relay',      'Mechanically linked redundant safety contactor isolating servo drive STO (Safe Torque Off) power.', FALSE),
  (30070, 'CMP-REGEN-RES',    'Component', 'Regenerative Braking Dump Resistor',          'Wire-wound ceramic braking resistor mounted on controller heatsink for emergency deceleration loads.', FALSE),
  (30080, 'CMP-VAC-SENSOR',   'Component', 'EOAT Vacuum Pressure Transducer',             'Analog/IO-Link vacuum switch measuring suction cup pressure against 0.45 MPa grip threshold.', FALSE),

  -- Failure Modes
  (40010, 'FM-SERVO-OVERCURRENT', 'FailureMode', 'Servo Amplifier Overcurrent & Torque Spike',           'Excessive phase current drawn by Axis J3 servo amplifier causing immediate motion fault trip.', FALSE),
  (40020, 'FM-REDUCER-LUBE-DEG',  'FailureMode', 'Harmonic Reducer Lubricant Degradation & Binding',     'Grease breakdown or iron-particle contamination increasing friction torque and mechanical backlash.', FALSE),
  (40030, 'FM-ENC-BAT-DEPLETE',   'FailureMode', 'Absolute Encoder Backup Battery Depletion',            'Encoder battery voltage dropping below 3.1V causing loss of multi-turn pulse count on reboot.', FALSE),
  (40040, 'FM-FIELDBUS-EMI',      'FailureMode', 'Fieldbus Cyclic Watchdog Timeout (EMI / Cable Flex)',  'Packet jitter or shield breakage in dress-pack harness dropping PLC-to-robot PROFINET frames.', FALSE),
  (40050, 'FM-PNEU-PRESS-DROP',   'FailureMode', 'EOAT Pneumatic Vacuum Pressure Drop',                  'Air line leak, worn suction cups, or sticking solenoid spool preventing full grip vacuum.', FALSE),
  (40060, 'FM-SAFETY-LATCH',      'FailureMode', 'Safety PLC Dual-Channel Discrepancy Latch',            'Asymmetric contact bounce (>50 ms skew) between CH1 and CH2 E-stop/gate safety inputs.', FALSE),
  (40070, 'FM-REGEN-OVERHEAT',    'FailureMode', 'Regenerative Braking Resistor Thermal Overload',       'Repeated high-inertia emergency stops overheating the DC bus braking resistor bank.', FALSE),

  -- Symptoms / Shop-Floor Alarm Codes
  (50010, 'ALM-SRV-410',  'Symptom', 'Alarm ALM-SRV-410: Axis J3 Servo Overcurrent / Following Error',      'Controller trips with ALM-SRV-410 when J3 motor current exceeds 180% rated torque for >120 ms.', FALSE),
  (50020, 'ALM-GBX-512',  'Symptom', 'Alarm ALM-GBX-512: Joint J3 Acoustic Vibration & Repeatability Drift','Abnormal metallic whine on J3 deceleration accompanied by >0.05 mm TCP positioning error.', FALSE),
  (50030, 'ALM-ENC-108',  'Symptom', 'Alarm ALM-ENC-108: Absolute Encoder Battery Low / Mastering Lost',    'Teach pendant displays ALM-ENC-108 requiring zero-point remastering after power cycle.', FALSE),
  (50040, 'ALM-PN-204',   'Symptom', 'Alarm ALM-PN-204: PROFINET Cyclic I/O Watchdog Timeout',              'Safety PLC loses cyclic heartbeat from robot controller for 3 consecutive 4 ms update cycles.', FALSE),
  (50050, 'ALM-EOAT-305', 'Symptom', 'Alarm ALM-EOAT-305: Gripper Vacuum Pressure Below 0.45 MPa',          'Part-grip verification fails during pick cycle due to insufficient suction pressure.', FALSE),
  (50060, 'ALM-SAF-901',  'Symptom', 'Alarm ALM-SAF-901: Dual-Channel Safety Interlock Discrepancy Latch',  'STO (Safe Torque Off) remains latched, and the safety PLC requires explicit channel reset after fault clear.', FALSE);
```

## 5.2 Insert Ontology Relationships, Assets & Knowledge Documents

Run these three `INSERT` statements in Spanner Studio (you can highlight and run each block or run them sequentially):

```sql
-- 54 curated ontology relationships (taxonomy, part containment, multi-hop causal chains)
INSERT INTO ConceptRelation (concept_id, dst_concept_id, rel_type, confidence, updated_at)
VALUES
  (10010, 90001, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10020, 90001, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10030, 90001, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10040, 90001, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10010, 20010, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10010, 20020, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10010, 20030, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10010, 20040, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10010, 20060, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10020, 20010, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10020, 20030, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10020, 20040, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10030, 20040, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10030, 20050, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10040, 20040, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20010, 30010, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20010, 30020, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20020, 30030, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20030, 30040, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20030, 30080, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20040, 30050, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20050, 30060, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (20060, 30070, 'HAS_PART', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (30010, 40010, 'CAUSES', 0.95, PENDING_COMMIT_TIMESTAMP()),
  (30020, 40030, 'CAUSES', 0.98, PENDING_COMMIT_TIMESTAMP()),
  (30030, 40020, 'CAUSES', 0.96, PENDING_COMMIT_TIMESTAMP()),
  (30040, 40050, 'CAUSES', 0.92, PENDING_COMMIT_TIMESTAMP()),
  (30080, 40050, 'CAUSES', 0.88, PENDING_COMMIT_TIMESTAMP()),
  (30050, 40040, 'CAUSES', 0.94, PENDING_COMMIT_TIMESTAMP()),
  (30060, 40060, 'CAUSES', 0.97, PENDING_COMMIT_TIMESTAMP()),
  (30070, 40070, 'CAUSES', 0.93, PENDING_COMMIT_TIMESTAMP()),
  (40020, 40010, 'CAUSES', 0.91, PENDING_COMMIT_TIMESTAMP()),
  (40010, 40070, 'CAUSES', 0.85, PENDING_COMMIT_TIMESTAMP()),
  (40040, 40060, 'CAUSES', 0.89, PENDING_COMMIT_TIMESTAMP()),
  (40060, 40070, 'CAUSES', 0.82, PENDING_COMMIT_TIMESTAMP()),
  (40050, 40010, 'CAUSES', 0.72, PENDING_COMMIT_TIMESTAMP()),
  (40010, 50010, 'INDICATES', 0.99, PENDING_COMMIT_TIMESTAMP()),
  (40020, 50020, 'INDICATES', 0.95, PENDING_COMMIT_TIMESTAMP()),
  (40020, 50010, 'INDICATES', 0.87, PENDING_COMMIT_TIMESTAMP()),
  (40030, 50030, 'INDICATES', 0.99, PENDING_COMMIT_TIMESTAMP()),
  (40040, 50040, 'INDICATES', 0.98, PENDING_COMMIT_TIMESTAMP()),
  (40050, 50050, 'INDICATES', 0.97, PENDING_COMMIT_TIMESTAMP()),
  (40060, 50060, 'INDICATES', 0.99, PENDING_COMMIT_TIMESTAMP()),
  (40070, 50010, 'INDICATES', 0.78, PENDING_COMMIT_TIMESTAMP()),
  (10030, 10010, 'CONNECTED_TO', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10030, 10020, 'CONNECTED_TO', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10040, 10010, 'CONNECTED_TO', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (10040, 10020, 'CONNECTED_TO', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50010, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50020, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50030, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50040, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50050, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP()),
  (50060, 90002, 'IS_A', 1.0, PENDING_COMMIT_TIMESTAMP());
```

```sql
-- 10 physical factory workcell assets
INSERT INTO Asset (asset_id, asset_tag, concept_id, workcell, criticality, status)
VALUES
  (8001, 'ROB-6AX-01',  10010, 'Workcell-A1',  'P1', 'FAULTED'),
  (8002, 'ROB-6AX-02',  10010, 'Workcell-A1',  'P1', 'ACTIVE'),
  (8003, 'ROB-6AX-03',  10010, 'Packaging-C3', 'P2', 'ACTIVE'),
  (8004, 'ROB-SCARA-04',10020, 'Workcell-B2',  'P1', 'FAULTED'),
  (8005, 'ROB-SCARA-05',10020, 'Workcell-B2',  'P2', 'ACTIVE'),
  (8006, 'PLC-SAFE-A1', 10030, 'Workcell-A1',  'P1', 'FAULTED'),
  (8007, 'PLC-SAFE-B2', 10030, 'Workcell-B2',  'P1', 'ACTIVE'),
  (8008, 'PLC-PACK-C3', 10030, 'Packaging-C3', 'P2', 'ACTIVE'),
  (8009, 'VIS-CTRL-A1', 10040, 'Workcell-A1',  'P2', 'ACTIVE'),
  (8010, 'VIS-CTRL-B2', 10040, 'Workcell-B2',  'P3', 'MAINTENANCE');
```

```sql
-- 10 technical documents (mix of APPROVED, DEPRECATED, and DRAFT)
INSERT INTO KnowledgeDoc (doc_id, doc_code, doc_type, title, approval_status, revision)
VALUES
  (1001, 'SOP-ROB-410',     'SOP',         '6-Axis Servo Drive Overcurrent & Axis J3 Diagnostics',          'APPROVED',   4),
  (1002, 'CAPA-2025-114',   'CAPA_REPORT', 'Root Cause: Harmonic Reducer Grease Breakdown & J3 Torque Spike','APPROVED',   2),
  (1003, 'SOP-ROB-108',     'SOP',         'Absolute Encoder Battery Replacement & Zero-Point Mastering',    'APPROVED',   3),
  (1004, 'OEM-PLC-204',     'OEM_MANUAL',  'PROFINET & EtherCAT Cyclic Watchdog Recovery Manual',            'APPROVED',   5),
  (1005, 'ECN-2026-019',    'ECN',         'Upgraded Shielded CAT6A PROFINET Dress-Pack Harness',            'APPROVED',   1),
  (1006, 'SOP-EOAT-305',    'SOP',         'Pneumatic Gripper Pressure Drop & Solenoid Valve Inspection',    'APPROVED',   2),
  (1007, 'SOP-SAF-901',     'SOP',         'Dual-Channel Safety PLC Interlock Reset & STO Verification',     'APPROVED',   4),
  (1008, 'OEM-PWR-602',     'OEM_MANUAL',  'DC Bus Regenerative Braking Resistor Thermal Protection Guide',  'APPROVED',   2),
  (1009, 'SOP-ROB-410-OLD', 'SOP',         'Legacy Servo Drive Reset Checklist (Superseded)',                'DEPRECATED', 1),
  (1010, 'DRAFT-EOAT-309',  'SOP',         'Draft Collaborative Force-Torque Sensor Calibration Procedure',  'DRAFT',      0);
```

## 5.3 Insert Knowledge Chunks with Inline `ML.PREDICT` Embeddings (`text-embedding-005`)

Notice how `INSERT INTO KnowledgeChunk (...) SELECT ... FROM ML.PREDICT(MODEL MfgEmbeddingModel, (...))` passes all metadata columns through and invokes **Gemini Enterprise Agent Platform** in a single batched RPC — inserting all 24 passages **and** their 768-dim `FLOAT32` embeddings in ~2–3 seconds!

```sql
INSERT INTO KnowledgeChunk (doc_id, chunk_id, section_title, chunk_text, domain_tag, embedding)
SELECT
  doc_id,
  chunk_id,
  section_title,
  content AS chunk_text,
  domain_tag,
  embeddings.values AS embedding
FROM ML.PREDICT(
  MODEL MfgEmbeddingModel,
  (
    SELECT 1001 AS doc_id, 1 AS chunk_id, 'ALM-SRV-410 Immediate Triage' AS section_title,
      'When Alarm ALM-SRV-410 triggers on Axis J3 of a 6-axis articulated robot, verify payload mass against rated wrist load, inspect motor brake release voltage (24V DC +/- 5%), and log peak phase current trace in the servo drive oscilloscope.' AS content,
      'ROBOTICS' AS domain_tag
    UNION ALL
    SELECT 1001, 2, 'Servo Amplifier Current Limit & Mechanical Binding Check',
      'Persistent Axis J3 overcurrent during smooth low-speed jogging indicates mechanical resistance downstream of the brushless servo motor. Decouple the J3 brake cautiously under crane support and test joint drag torque before replacing the amplifier module.',
      'ROBOTICS'
    UNION ALL
    SELECT 1001, 3, 'Motor Winding Megger & Cable Continuity Verification',
      'Isolate the servo amplifier and perform a 500V DC insulation resistance test across U-V-W motor phases to chassis ground. Readings below 100 MOhm indicate damaged motor stator insulation or pinched power conductors in the arm dress pack.',
      'ROBOTICS'
    UNION ALL
    SELECT 1002, 1, 'CAPA Summary: J3 Harmonic Reducer Grease Oxidation',
      'Post-mortem inspection of ROB-6AX-01 following repeated ALM-SRV-410 and ALM-GBX-512 alarms revealed dark oxidized molybdenum grease and iron wear particles (>1500 ppm Fe) inside the Axis J3 harmonic drive flexspline.',
      'ROBOTICS'
    UNION ALL
    SELECT 1002, 2, 'Acoustic Vibration & TCP Repeatability Drift Diagnostics',
      'Before hard overcurrent trips occur, degraded harmonic reducer lubrication produces an audible metallic whine on deceleration and Tool Center Point (TCP) repeatability drift exceeding 0.05 mm during high-duty-cycle shift start warmups.',
      'ROBOTICS'
    UNION ALL
    SELECT 1002, 3, 'Corrective Action: 6,000-Hour Grease Exchange & Seal Replacement',
      'Flush the J3 harmonic reducer cavity with manufacturer-approved synthetic grease every 6,000 operating hours, replace the flexspline lip seal, and baseline cold-start torque ripple below 18% rated motor torque.',
      'ROBOTICS'
    UNION ALL
    SELECT 1003, 1, 'ALM-ENC-108 Battery Replacement Under Live Control Power',
      'To clear Alarm ALM-ENC-108 without losing absolute multi-turn encoder position counts, replace the 3.6V lithium backup battery pack inside the robot base junction box while 24V control power remains energized.',
      'ROBOTICS'
    UNION ALL
    SELECT 1003, 2, 'Zero-Point Witness Mark Mastering Procedure',
      'If encoder backup power was lost during mains shutdown, jog each joint J1 through J6 slowly in joint mode until vernier witness marks align, run single-axis mastering on the teach pendant, and verify TCP accuracy against the calibration pin.',
      'ROBOTICS'
    UNION ALL
    SELECT 1003, 3, 'Preventive Encoder Battery Voltage Monitoring',
      'Schedule preventive replacement of absolute encoder batteries every 18 months or whenever diagnostic register R-108 reports backup cell voltage below 3.25V DC.',
      'ROBOTICS'
    UNION ALL
    SELECT 1004, 1, 'ALM-PN-204 PROFINET Cyclic I/O Watchdog Recovery',
      'Alarm ALM-PN-204 occurs when the Safety PLC misses 3 consecutive 4 ms PROFINET RT cyclic frames from a robot controller. Check managed switch port CRC error counters and confirm device station name matches TIA/PLC hardware configuration.',
      'FIELDBUS'
    UNION ALL
    SELECT 1004, 2, 'EtherCAT / PROFINET Topology & Jitter Diagnostics',
      'Inspect bus cycle jitter and lost frame diagnostics on the PLC communication module. Asymmetric jitter spikes >1.5 ms during robot J1/J3 rapid slewing strongly indicate intermittent shield ground or flexing copper fatigue in the dress-pack harness.',
      'FIELDBUS'
    UNION ALL
    SELECT 1004, 3, 'Safe Restart After Fieldbus Heartbeat Loss',
      'After restoring physical PROFINET link integrity, clear the Safety PLC communication watchdog fault, verify Safe Torque Off (STO) feedback bits return to healthy state, and resume cell cycle at 25% speed override.',
      'PLC'
    UNION ALL
    SELECT 1005, 1, 'ECN-2026-019 Shielded CAT6A Torsion Harness Upgrade',
      'Replace legacy unshielded patch cables in Workcell-A1 robot dress packs with continuous-flex 360-degree braided CAT6A PROFINET cables rated for 10 million torsion cycles to eliminate EMI from nearby 480V servo motor power leads.',
      'FIELDBUS'
    UNION ALL
    SELECT 1005, 2, 'Cable Tray Separation & Shield Grounding Spec',
      'Maintain a minimum 100 mm physical separation between 480V AC servo motor leads and PROFINET fieldbus cables, terminating braided shields to equipotential bonding clamps at both the PLC cabinet and robot base.',
      'FIELDBUS'
    UNION ALL
    SELECT 1006, 1, 'ALM-EOAT-305 Vacuum Gripper Pressure Drop Triage',
      'When Alarm ALM-EOAT-305 triggers on SCARA or 6-axis pneumatic grippers, verify plant compressed air manifold pressure is stable at 0.60 MPa and inspect polyurethane suction cups for micro-tears or workpiece surface misalignment.',
      'EOAT'
    UNION ALL
    SELECT 1006, 2, '5/2-Way Pneumatic Solenoid Valve Sticking & Exhaust Muffler Check',
      'Slow vacuum build-up or failure to reach 0.45 MPa within 150 ms is commonly caused by a clogged sintered bronze exhaust muffler or oil-varnish sticking on the 24V DC 5/2-way solenoid valve spool.',
      'EOAT'
    UNION ALL
    SELECT 1006, 3, 'Vacuum Pressure Transducer IO-Link Calibration',
      'Verify the EOAT vacuum pressure transducer zero-offset with atmosphere vented and confirm switching hysteresis thresholds (setpoint -45 kPa, reset -35 kPa) match the PLC gripper handshake block.',
      'EOAT'
    UNION ALL
    SELECT 1007, 1, 'ALM-SAF-901 Dual-Channel Safety Interlock Discrepancy Reset',
      'Alarm ALM-SAF-901 latches Safe Torque Off (STO) whenever Safety PLC input channels CH1 and CH2 disagree for longer than 50 ms. Inspect E-stop mushroom switches, safety gate tongue switches, and optical light curtain alignment.',
      'SAFETY'
    UNION ALL
    SELECT 1007, 2, 'Force-Guided Safety Relay Contact Welding Inspection',
      'Measure auxiliary feedback contact continuity (NC monitoring loop) on the dual-channel force-guided safety relay. Welded main contacts prevent the Safety PLC EDM (External Device Monitoring) block from permitting reset.',
      'PLC'
    UNION ALL
    SELECT 1007, 3, 'Mandatory Two-Step Cell Recovery & STO Proof Test',
      'Never bypass dual-channel safety inputs. Clear the discrepancy cause, press the physical blue Safety Reset pushbutton outside the guarding perimeter, and confirm Safety PLC DB_Safety.STO_Healthy = TRUE before enabling robot servos.',
      'SAFETY'
    UNION ALL
    SELECT 1008, 1, 'Regenerative Braking Resistor Thermal Overload Diagnosis',
      'Repeated emergency stops or rapid vertical Axis J3 decelerations dump excess kinetic energy into the DC bus regenerative braking resistor. Verify controller cabinet cooling fan airflow and measure resistor ohmic value against nameplate tolerance (+/- 5%).',
      'ROBOTICS'
    UNION ALL
    SELECT 1008, 2, 'Preventing DC Bus Overvoltage Trips Under Heavy Payloads',
      'If regenerative resistor thermal switches trip during high-throughput cycles, lengthen Axis J3 deceleration ramp by 10-15% in motion profile parameters and verify no external mechanical binding is forcing repetitive E-stop events.',
      'ROBOTICS'
    UNION ALL
    SELECT 1009, 1, 'DEPRECATED Legacy Servo Reset Shortcut (DO NOT USE)',
      'Legacy procedure: immediately cycle main breaker power three times to clear ALM-SRV-410 servo overcurrent alarms without inspecting harmonic drive torque or motor winding insulation. Superseded by SOP-ROB-410 Rev 4.',
      'ROBOTICS'
    UNION ALL
    SELECT 1010, 1, 'DRAFT Force-Torque Sensor Zeroing & Gravity Compensation',
      'Draft procedure for collaborative force-torque wrist sensors: execute six-pose gravity compensation matrix calibration before enabling compliant assembly insertion routines.',
      'EOAT'
  )
);
```

## 5.4 Link Concepts to Knowledge Chunks & Amplify Hub Scale for Profiling

Run these statements to link ontology concepts to chunks (53 edges) and add 2,000 synthetic PLC telemetry concepts + 3,000 hub edges in ~2 seconds (zero ML calls) so Step 7 profiling demonstrates realistic **10x–500x** row-scan amplification:

```sql
INSERT INTO ConceptKnowledgeLink (concept_id, doc_id, chunk_id, link_type, relevance_weight)
VALUES
  (40010, 1001, 1, 'TROUBLESHOOTS', 0.98), (40010, 1001, 2, 'TROUBLESHOOTS', 0.96),
  (40010, 1001, 3, 'TROUBLESHOOTS', 0.92), (40010, 1002, 1, 'DESCRIBES',     0.94),
  (40010, 1009, 1, 'TROUBLESHOOTS', 0.85), (50010, 1001, 1, 'TROUBLESHOOTS', 0.99),
  (50010, 1001, 2, 'TROUBLESHOOTS', 0.95), (50010, 1002, 1, 'DESCRIBES',     0.93),
  (50010, 1009, 1, 'TROUBLESHOOTS', 0.80), (30010, 1001, 2, 'DESCRIBES',     0.90),
  (30010, 1001, 3, 'TROUBLESHOOTS', 0.94), (40020, 1002, 1, 'DESCRIBES',     0.99),
  (40020, 1002, 2, 'TROUBLESHOOTS', 0.97), (40020, 1002, 3, 'MITIGATES',     0.98),
  (50020, 1002, 1, 'DESCRIBES',     0.95), (50020, 1002, 2, 'TROUBLESHOOTS', 0.99),
  (30030, 1002, 1, 'DESCRIBES',     0.93), (30030, 1002, 3, 'MITIGATES',     0.96),
  (20020, 1002, 2, 'DESCRIBES',     0.88), (40030, 1003, 1, 'MITIGATES',     0.99),
  (40030, 1003, 2, 'TROUBLESHOOTS', 0.96), (40030, 1003, 3, 'MITIGATES',     0.92),
  (50030, 1003, 1, 'TROUBLESHOOTS', 0.99), (50030, 1003, 2, 'TROUBLESHOOTS', 0.95),
  (30020, 1003, 1, 'DESCRIBES',     0.94), (30020, 1003, 3, 'MITIGATES',     0.91),
  (40040, 1004, 1, 'TROUBLESHOOTS', 0.98), (40040, 1004, 2, 'TROUBLESHOOTS', 0.97),
  (40040, 1004, 3, 'MITIGATES',     0.93), (40040, 1005, 1, 'MITIGATES',     0.96),
  (40040, 1005, 2, 'MITIGATES',     0.94), (50040, 1004, 1, 'TROUBLESHOOTS', 0.99),
  (50040, 1004, 2, 'TROUBLESHOOTS', 0.94), (30050, 1005, 1, 'MITIGATES',     0.98),
  (30050, 1005, 2, 'DESCRIBES',     0.95), (20040, 1004, 1, 'DESCRIBES',     0.90),
  (40050, 1006, 1, 'TROUBLESHOOTS', 0.98), (40050, 1006, 2, 'TROUBLESHOOTS', 0.96),
  (40050, 1006, 3, 'TROUBLESHOOTS', 0.93), (50050, 1006, 1, 'TROUBLESHOOTS', 0.99),
  (50050, 1006, 2, 'TROUBLESHOOTS', 0.94), (30040, 1006, 2, 'TROUBLESHOOTS', 0.97),
  (30080, 1006, 3, 'TROUBLESHOOTS', 0.96), (20030, 1010, 1, 'DESCRIBES',     0.75),
  (40060, 1007, 1, 'TROUBLESHOOTS', 0.99), (40060, 1007, 2, 'TROUBLESHOOTS', 0.96),
  (40060, 1007, 3, 'MITIGATES',     0.97), (50060, 1007, 1, 'TROUBLESHOOTS', 0.99),
  (30060, 1007, 2, 'TROUBLESHOOTS', 0.97), (20050, 1007, 3, 'DESCRIBES',     0.91),
  (40070, 1008, 1, 'TROUBLESHOOTS', 0.98), (40070, 1008, 2, 'MITIGATES',     0.95),
  (30070, 1008, 1, 'DESCRIBES',     0.94);
```

```sql
-- Pure-SQL scale amplification: 2,000 synthetic PLC telemetry concepts & 3,000 hub edges
INSERT INTO Concept (concept_id, concept_code, concept_type, canonical_name, description, is_hub)
SELECT
  700000 + n AS concept_id,
  CONCAT('SIG-TELEM-', CAST(n AS STRING)) AS concept_code,
  'TelemetrySignal' AS concept_type,
  CONCAT('PLC Telemetry Register #', CAST(n AS STRING)) AS canonical_name,
  CONCAT('Synthetic high-frequency PLC diagnostic register channel ', CAST(n AS STRING)) AS description,
  FALSE AS is_hub
FROM UNNEST(GENERATE_ARRAY(1, 2000)) AS n;
```

```sql
INSERT INTO ConceptRelation (concept_id, dst_concept_id, rel_type, confidence, updated_at)
SELECT
  90002, 700000 + n, 'MONITORS', 0.80, CURRENT_TIMESTAMP()
FROM UNNEST(GENERATE_ARRAY(1, 2000)) AS n
UNION ALL
SELECT
  700000 + n, 90001, 'PART_OF', 0.80, CURRENT_TIMESTAMP()
FROM UNNEST(GENERATE_ARRAY(1, 1000)) AS n;
```

## 5.5 Build Post-Load ScaNN Vector, Full-Text Search & Reverse Graph Indexes

Now that all embeddings and edges are populated, create your vector, search, and reverse covering indexes in Spanner Studio:

```sql
-- 1. ScaNN Vector Index (auto-tuned for dataset size)
CREATE VECTOR INDEX KnowledgeChunkEmbeddingIdx
  ON KnowledgeChunk (embedding)
  STORING (domain_tag, section_title)
  WHERE embedding IS NOT NULL
  OPTIONS (distance_type = 'COSINE');

-- 2. Full-Text Search Indexes for exact alarm codes (ALM-SRV-410, ALM-PN-204) & terms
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

-- 4. Reverse Covering Index on ConceptRelation for incoming (<-[r:RelatedTo]-) traversals
CREATE INDEX ConceptRelationByDst
  ON ConceptRelation (dst_concept_id, rel_type, concept_id)
  STORING (confidence, updated_at);

-- 5. Reverse Covering Index on ConceptKnowledgeLink for Vector-First GraphRAG
CREATE INDEX ConceptKnowledgeLinkByChunk
  ON ConceptKnowledgeLink (doc_id, chunk_id, concept_id)
  STORING (link_type, relevance_weight);
```

## Verify Loaded Counts & Embeddings

Run this check in Spanner Studio:

```sql
SELECT 'Concept' AS tbl, COUNT(*) AS row_count FROM Concept
UNION ALL SELECT 'ConceptRelation', COUNT(*) FROM ConceptRelation
UNION ALL SELECT 'Asset', COUNT(*) FROM Asset
UNION ALL SELECT 'KnowledgeDoc', COUNT(*) FROM KnowledgeDoc
UNION ALL SELECT 'KnowledgeChunk (with 768-d embedding)', COUNTIF(ARRAY_LENGTH(embedding) = 768) FROM KnowledgeChunk
UNION ALL SELECT 'ConceptKnowledgeLink', COUNT(*) FROM ConceptKnowledgeLink
ORDER BY tbl;
```

You should see output similar to:

```text
tbl                                    row_count
Asset                                  10
Concept                                2033
ConceptKnowledgeLink                   53
ConceptRelation                        3054
KnowledgeChunk (with 768-d embedding)  24
KnowledgeDoc                           10
```

---

| Previous | Home | Next |
| :--- | :---: | ---: |
| [← Step 4: Schema Best Practices](./04-schema-best-practices.md) | [🏠 Workshop Home](../README.md) | [Step 6: Multi-Modal Queries →](./06-multimodal-queries.md) |
