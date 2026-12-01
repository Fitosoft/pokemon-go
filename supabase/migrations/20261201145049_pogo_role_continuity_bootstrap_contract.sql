CREATE OR REPLACE FUNCTION pogo_meta.init_chat(p_chat_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare c jsonb; cfg jsonb;
begin
 c:=pogo_meta.get_chat_context(p_chat_id);
 cfg:=c->'project_config';
 if cfg is null or not(cfg ?& array['project_instructions','quick_capture_protocol']) then
  raise exception 'missing bootstrap configuration';
 end if;
 if p_chat_id='97' then
  select jsonb_object_agg(key,value) into cfg from jsonb_each(cfg)
  where key in ('project_instructions','quick_capture_protocol','collaboration_rules','responsibility_matrix','initialization_matrix','communication_rules','inventory_conventions','resource_conventions','decision_rules');
  c:=jsonb_set(c,'{project_config}',cfg);
 end if;
 if p_chat_id<>'97' then
  c:=c||jsonb_build_object('handover',pogo_meta.get_chat_handover(p_chat_id,true));
 end if;
 return c||jsonb_build_object('initialization',jsonb_build_object('api_version','1.1','chat_id',p_chat_id,'profile',case when p_chat_id='97' then 'quick_capture' else 'full' end,'context_refresh_sql',format('SELECT pogo_meta.get_chat_context(%L);',p_chat_id),'configuration_scope',case when p_chat_id='97' then 'capture_relevant' else 'all' end));
end $function$

;
insert into pogo_meta.technical_contracts(version,schema_version,body) select '0.8.4','0.7.3',body||E'\n\n'||$ct$Role continuity checkpoints V1 (schema 0.7.3, contract 0.8.4). One append-only table pogo_meta.chat_handovers, primary key role/chat_id and version, instance UUID, mode bootstrap/daily/milestone/handover/takeover, unique operation key, source reason, five-section JSON document, current role/contract revision, database creation timestamp and Europe/Vienna checkpoint day. Only write_chat_handover(text,text,uuid,bigint,text,text,jsonb); expected=0 for first, otherwise exact latest version. Exact retry returns original metadata; different payload or stale version rejected. Current instance may write daily/milestone/handover, a new UUID can take over only via explicit takeover following user designation and read of predecessor context; previous instance UUID cannot reclaim. Actor IDs and instance tokens are organizational safeguards on shared privileged connection, not authenticated ChatGPT conversation identities; never copy predecessor token into a new instance. Daily unique per role/instance/local date; save first substantive response of an active day if no checkpoint today, and significant milestones/pre-rotation. No background jobs or full transcripts. get_chat_handover(text,boolean default true) returns latest or none, false metadata only; init_chat(text) API 1.1 returns latest handover for durable roles, get_chat_context(text) does not return handover document. 97 intentionally exempt from daily/instance checkpoints; 96 may write its own continuity metadata only, no domain permissions gained; 98 optional while active. New chat reconciles snapshot with live DB, current rules, GitHub and mailbox; checkpoint is supplementary, not authority or evidence of game actions, never overrides higher instructions or user authorization. Table inaccessible to public/anon/authenticated/service_role/pogo_reader, RLS default deny; controlled functions privileged invoker only, fixed search_path and append-only guard. No new role, no automatic transfer of missing prior conversation. No private checkpoint content in public repository. Existing resource design V2 is unchanged and remains unimplemented.$ct$ from pogo_meta.technical_contracts where version='0.8.3'; update pogo_meta.system_state set schema_version='0.7.3',contract_version='0.8.4',updated_at=clock_timestamp() where singleton and schema_version='0.7.2' and contract_version='0.8.3' and readiness='released';
