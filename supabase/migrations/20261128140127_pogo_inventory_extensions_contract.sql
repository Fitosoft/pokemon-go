-- Public edition: omit deployment-specific contract and backlog content.
insert into pogo_meta.technical_contracts(version,schema_version,body) values ('0.6.2','0.5.2','Inventory extensions; see docs/inventory-extensions.md. Local validation and authorization required.');
update pogo_meta.system_state set schema_version='0.5.2',contract_version='0.6.2',updated_at=now() where singleton and schema_version='0.5.1' and contract_version='0.6.1';
