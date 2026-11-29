-- Public edition: omit deployment-specific contract and configuration content.
insert into pogo_meta.technical_contracts(version,schema_version,body) values ('0.6.3','0.5.3','Read-only chat initialization and quick capture; see docs/chat-initialization.md. Local configuration and authorization required.');
update pogo_meta.system_state set schema_version='0.5.3',contract_version='0.6.3',updated_at=now() where singleton and schema_version='0.5.2' and contract_version='0.6.2';
