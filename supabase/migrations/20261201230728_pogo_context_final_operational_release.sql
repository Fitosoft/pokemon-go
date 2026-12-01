-- Public reference contract; private local profiles and runtime rules are not shipped.
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.7','0.7.5',body || E'\n\nContext API 2.0 final: full (sync alias), readback, delta (warm alias), explicit profile classification and warnings. See docs/context-sync.md. Configure local profiles and publish the local contract before use. No new domain authorization.'
FROM pogo_meta.technical_contracts WHERE version='0.8.6';
UPDATE pogo_meta.system_state SET schema_version='0.7.5',contract_version='0.8.7',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.4' AND contract_version='0.8.6';
