-- Public reference edition: retain structural constraint, omit private configuration, local approval and project binding.
alter table pogo.resource_history add constraint resource_reconciliation_audit_integrity check (kind<>'reconciliation' or (jsonb_typeof(before_data)='object' and jsonb_typeof(after_data)='object' and before_data?'quantity' and after_data?'quantity' and before_data?'version' and after_data?'version' and ((after_data->>'version')::bigint=(before_data->>'version')::bigint+1) and before_data->>'needs_reconcile'='true') is true);
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.8','0.7.6',body || E'\n\nResource reconciliation V2: controlled preview/apply, immutable original evidence, local role and pool release gate. See docs/resource-reconciliation.md. Configure local rules and publish the local contract before use. No automatic authorization.'
FROM pogo_meta.technical_contracts WHERE version='0.8.7';
UPDATE pogo_meta.system_state SET schema_version='0.7.6',contract_version='0.8.8',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.5' AND contract_version='0.8.7';
