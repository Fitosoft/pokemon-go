-- Public schema reconstruction (psql, fresh Supabase-compatible database).
-- Contains no production rows. See migrations/README.md.
\set ON_ERROR_STOP on
BEGIN;
\ir migrations/20261126150926_pogo_poc_initial.sql
\ir migrations/20261126161055_pogo_poc_restore_test.sql
\ir migrations/20261126173138_pogo_meta_ideas_initial.sql
\ir migrations/20261126183542_pogo_meta_contract_initial.sql
\ir migrations/20261126184933_pogo_base_tables.sql
\ir migrations/20261126184956_pogo_controlled_write_functions.sql
\ir migrations/20261126185036_pogo_base_contract_publish.sql
\ir migrations/20261126193330_pogo_guard_write_context.sql
\ir migrations/20261126193401_pogo_pilot_contract.sql
\ir migrations/20261126213352_pogo_mobile_reader.sql
\ir migrations/20261126213416_pogo_pilot_release_and_backlog.sql
\ir migrations/20261127013156_pogo_project_context.sql
\ir migrations/20261127013255_pogo_project_context_contract.sql
\ir migrations/20261127020047_pogo_chat_mailbox.sql
\ir migrations/20261127020100_pogo_mailbox_context.sql
\ir migrations/20261127020118_pogo_mailbox_contract.sql
\ir migrations/20261128113942_pogo_resource_ledger.sql
\ir migrations/20261128114022_pogo_resource_context.sql
\ir migrations/20261128114038_pogo_resource_contract.sql
\ir migrations/20261128114418_pogo_resource_catalog_delegation.sql
\ir migrations/20261128114431_pogo_resource_catalog_delegation_contract.sql
\ir migrations/20261128140051_pogo_inventory_extensions.sql
\ir migrations/20261128140127_pogo_inventory_extensions_contract.sql
\ir migrations/20261129153201_pogo_chat_initialization.sql
\ir migrations/20261129153415_pogo_chat_initialization_contract.sql
\ir migrations/20261129210119_pogo_database_size_history.sql
\ir migrations/20261129211602_pogo_database_size_monitoring_contract.sql
\ir migrations/20261129214858_pogo_research_v1.sql
\ir migrations/20261129223603_pogo_research_integrity_refinements.sql
\ir migrations/20261129223722_pogo_research_v1_contract.sql
\ir migrations/20261130021239_pogo_planning_v1_foundation.sql
\ir migrations/20261130021500_pogo_planning_v1_controlled_writes.sql
\ir migrations/20261130021634_pogo_planning_v1_read_apis.sql
\ir migrations/20261130021752_pogo_planning_v1_link_validation_fix.sql
\ir migrations/20261130022102_pogo_planning_v1_integrity_and_pool_summary.sql
\ir migrations/20261130022220_pogo_planning_v1_pilot_contract.sql
\ir migrations/20261130204907_pogo_observed_appraisal_stars.sql
\ir migrations/20261130205044_pogo_appraisal_stars_contract.sql
\ir migrations/20261130210100_pogo_appraisal_nundo_category.sql
\ir migrations/20261130210118_pogo_appraisal_nundo_contract.sql
\ir migrations/20261130225421_pogo_planning_operational_acceptance_contract.sql
\ir migrations/20261201144943_pogo_role_continuity_checkpoints.sql
\ir migrations/20261201145049_pogo_role_continuity_bootstrap_contract.sql
\ir migrations/20261201201935_pogo_context_manifest_read_apis.sql
\ir migrations/20261201202028_pogo_context_readback_require_loaded_profile.sql
\ir migrations/20261201202207_pogo_context_manifest_pilot_contract.sql
\ir migrations/20261201230526_pogo_context_final_modes_classification.sql
\ir migrations/20261201230728_pogo_context_final_operational_release.sql
\ir migrations/20261201232712_pogo_resource_reconciliation_v2.sql
\ir migrations/20261201233059_pogo_resource_reconciliation_guards_and_diagnostics.sql
\ir migrations/20261201233359_pogo_resource_reconciliation_v2_pilot_contract.sql
\ir migrations/20261204190213_pogo_retention_v1_assertion_pilot.sql
\ir migrations/20261204190417_pogo_retention_v1_iv_observation_clock_guard.sql
; -- terminate the exact ledger statement if it lacked a final semicolon
\ir migrations/20261204190830_pogo_retention_v1_conflict_and_plan_guards.sql
\ir migrations/20261204190954_pogo_retention_v1_slot_consistency.sql
\ir migrations/20261204191019_pogo_retention_v1_slot_alias_fix.sql

-- Public reconstruction only: local runtime configuration and authorization are not shipped.
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.14','0.7.7',body || E'\n\nRetention V1: conservative assertion-only pilot, typed IV range evidence, read-only preview. Requires locally configured and explicitly approved pilot rule pack. No production authorization or transfer recommendation. See docs/retention.md.'
FROM pogo_meta.technical_contracts WHERE version='0.8.8';
UPDATE pogo_meta.system_state SET schema_version='0.7.7',contract_version='0.8.14',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.6' AND contract_version='0.8.8' AND readiness='building';

\ir migrations/20261207050418_pogo_retention_v1_collection_evidence.sql
\ir migrations/20261207050429_pogo_retention_v1_collection_preview.sql
\ir migrations/20261207050657_pogo_retention_v1_collection_scope_refinement.sql
\ir migrations/20261207050816_pogo_retention_v1_collection_alias_fix.sql

-- Public reference metadata only; no local pack or release authorization.
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.16','0.7.8',body || E'\n\nRetention V1 collection increment: verified positive collection references, explicit scoped coverage, IV comparison hints. Private typed pack required; no production writes or transfer recommendation. See docs/retention.md.'
FROM pogo_meta.technical_contracts WHERE version='0.8.14';
UPDATE pogo_meta.system_state SET schema_version='0.7.8',contract_version='0.8.16',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.7' AND contract_version='0.8.14' AND readiness='building';

\ir migrations/20261207113210_pogo_retention_v1_combat_demand.sql
\ir migrations/20261207113354_pogo_retention_v1_combat_alias_fix.sql
\ir migrations/20261207113414_pogo_retention_v1_combat_json_precedence_fix.sql

-- Public reference metadata only; no local pack or release authorization.
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.18','0.7.9',body || E'\n\nRetention V1 combat increment: bounded typed demand, separately verified role and scenario assertions, historical activation references, no assignment or transfer. Private rule pack required. See docs/retention.md.'
FROM pogo_meta.technical_contracts WHERE version='0.8.16';
UPDATE pogo_meta.system_state SET schema_version='0.7.9',contract_version='0.8.18',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.8' AND contract_version='0.8.16' AND readiness='building';

\ir migrations/20261207154402_pogo_retention_v1_allocation_pilot.sql
\ir migrations/20261207161107_pogo_retention_v1_allocation_witness_guards.sql
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body) SELECT '0.8.19','0.7.10',body || E'\nAllocation pilot: read-only positive collection slots and replacement blockers; no operative release.' FROM pogo_meta.technical_contracts WHERE version='0.8.18';
UPDATE pogo_meta.system_state SET schema_version='0.7.10',contract_version='0.8.19',updated_at=clock_timestamp() WHERE singleton AND schema_version='0.7.9' AND contract_version='0.8.18' AND readiness='building';
COMMIT;
-- Optional platform-specific pg_cron extension and job: see docs/database-size-monitoring.md.
