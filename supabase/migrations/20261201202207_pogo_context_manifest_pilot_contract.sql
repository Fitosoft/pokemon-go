-- Sanitized public contract reference. The private 0.8.5 editorial revision and runtime profiles are not shipped.
INSERT INTO pogo_meta.technical_contracts(version,schema_version,body)
SELECT '0.8.6','0.7.4',body || E'\n\nContext API 2.0: see docs/context-sync.md. Configure local profiles and publish the local technical contract before using the pilot. Existing initialization, full refresh, handover and domain write APIs remain unchanged. No new authorization or automatic release.'
FROM pogo_meta.technical_contracts WHERE version='0.8.4';
UPDATE pogo_meta.system_state SET schema_version='0.7.4',contract_version='0.8.6',updated_at=clock_timestamp()
WHERE singleton AND schema_version='0.7.3' AND contract_version='0.8.4';
