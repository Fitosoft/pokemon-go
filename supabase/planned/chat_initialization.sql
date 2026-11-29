create function pogo_meta.init_chat(p_chat_id text) returns jsonb
language plpgsql stable security invoker set search_path='' as $$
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
 return c||jsonb_build_object('initialization',jsonb_build_object('api_version','1.0','chat_id',p_chat_id,'profile',case when p_chat_id='97' then 'quick_capture' else 'full' end,'context_refresh_sql',format('SELECT pogo_meta.get_chat_context(%L);',p_chat_id),'configuration_scope',case when p_chat_id='97' then 'capture_relevant' else 'all' end));
end $$;
revoke all on function pogo_meta.init_chat(text) from public,anon,authenticated,service_role,pogo_reader;
