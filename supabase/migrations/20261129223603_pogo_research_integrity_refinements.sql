CREATE OR REPLACE FUNCTION pogo.write_research_instance(p_key text, p_actor text, p_instance_key text, p_definition_id uuid, p_definition_version bigint, p_expected bigint, p_state jsonb, p_evidence jsonb, p_mode text DEFAULT 'apply'::text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.research_operations%rowtype;old pogo.research_instances%rowtype;d pogo.research_definitions%rowtype;basis pogo.research_observations%rowtype;pl jsonb;answer jsonb;pid uuid;oid uuid:=gen_random_uuid();disp text;selected boolean:=false;lo timestamptz;hi timestamptz;blo timestamptz;bhi timestamptz;sk text;st jsonb;oldstage bigint;newstage bigint;
begin
 if p_actor is null or p_actor not in ('04','99') or nullif(btrim(p_key),'') is null or p_instance_key is null or p_expected is null or p_expected<0 or coalesce(p_mode,'') not in ('apply','observe','correct') then raise exception 'invalid research instance request';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released') and (exists(select 1 from pogo_meta.project_config where config_key='research_conventions' and is_current) or p_actor='99')) then raise exception 'research writes not released';end if;
 perform pg_advisory_xact_lock(730030,4);
 pl:=jsonb_build_object('actor',p_actor,'kind','instance','instance_key',p_instance_key,'definition_id',p_definition_id,'definition_version',p_definition_version,'expected',p_expected,'state',p_state,'evidence',p_evidence,'mode',p_mode,'reason',p_reason);
 select * into op from pogo.research_operations where operation_key=p_key;
 if found then if op.payload is distinct from pl then raise exception 'idempotency conflict';end if;return op.result;end if;
 select * into d from pogo.research_definitions where id=p_definition_id and version=p_definition_version;
 if not found then raise exception 'unknown research definition revision';end if;
 perform pogo.research_validate_state(d.document,p_state);perform pogo.research_validate_evidence(p_evidence,false);
 select * into old from pogo.research_instances where instance_key=p_instance_key for update;
 if coalesce(old.version,0)<>p_expected or (old.id is not null and old.definition_id<>p_definition_id) then raise exception 'research instance version or identity conflict';end if;
 if p_mode='correct' and (p_evidence->>'verification_status'<>'verified' or nullif(btrim(p_reason),'') is null) then raise exception 'correction needs verified evidence and reason';end if;
 if p_mode<>'observe' and p_evidence->>'verification_status'='conflicting' then raise exception 'conflicting research evidence must be observed';end if;
 if old.id is null then
 if p_mode<>'apply' then raise exception 'new research instance requires initial observation';end if;
 if d.document->>'repeatable'='false' and exists(select 1 from pogo.research_instances where definition_id=p_definition_id) then raise exception 'nonrepeatable research already exists';end if;
 selected:=true;disp:='selected';pid:=gen_random_uuid();
 else
 pid:=old.id;select * into basis from pogo.research_observations where id=old.basis_observation_id;
 lo:=(p_evidence->>'observed_from')::timestamptz;hi:=(p_evidence->>'observed_to')::timestamptz;blo:=(basis.evidence->>'observed_from')::timestamptz;bhi:=(basis.evidence->>'observed_to')::timestamptz;
 if p_mode='observe' then disp:=case when p_evidence->>'verification_status'='conflicting' then 'conflicting' when hi<blo then 'historical' else 'pending' end;
 elsif p_mode='correct' then selected:=true;disp:='corrected';
 else
 if lo is null or bhi is null or lo<=bhi then raise exception 'ambiguous or older observation: use observe or justified correction';end if;
 selected:=true;disp:='selected';
 end if;
 if selected then
 if p_definition_version<old.definition_version then raise exception 'cannot select older definition revision';end if;
 if p_mode<>'correct' then
 if old.state->>'status' in ('completed','expired') and p_state->>'status' is distinct from old.state->>'status' then raise exception 'terminal research change requires correction';end if;
 oldstage:=(d.document->'stages'->(old.state->>'current_stage')->>'number')::bigint;newstage:=(d.document->'stages'->(p_state->>'current_stage')->>'number')::bigint;
 if oldstage is not null and (newstage is null or newstage<oldstage) then raise exception 'stage regression requires correction';end if;
 for sk,st in select key,value from jsonb_each(old.state->'stages') loop
 if not(p_state->'stages'?sk) or exists(select 1 from jsonb_object_keys(st->'tasks') k where not(p_state->'stages'->sk->'tasks'?k)) or exists(select 1 from jsonb_object_keys(st->'rewards') k where not(p_state->'stages'->sk->'rewards'?k)) then raise exception 'carry forward prior stage observations or correct explicitly';end if;
 if exists(select 1 from jsonb_each(st->'tasks') x where (x.value->>'status'='completed' and (p_state->'stages'->sk->'tasks'->x.key->>'status') is distinct from 'completed') or (x.value->>'progress' is not null and ((p_state->'stages'->sk->'tasks'->x.key->>'progress') is null or (p_state->'stages'->sk->'tasks'->x.key->>'progress')::numeric<(x.value->>'progress')::numeric))) or exists(select 1 from jsonb_each(st->'rewards') x where (x.value->>'status'='claimed' and (p_state->'stages'->sk->'rewards'->x.key->>'status') is distinct from 'claimed') or (x.value->>'encounter_state'='caught' and (p_state->'stages'->sk->'rewards'->x.key->>'encounter_state') is distinct from 'caught')) then raise exception 'research progress regression requires correction';end if;
 end loop;
 end if;
 end if;
 end if;
 insert into pogo.research_operations(operation_key,actor,kind,payload) values(p_key,p_actor,'instance',pl) returning * into op;
 if old.id is null then insert into pogo.research_instances(id,instance_key,definition_id,definition_version,version,state,basis_observation_id) values(pid,p_instance_key,p_definition_id,p_definition_version,1,p_state,oid);
 else update pogo.research_instances set version=p_expected+1,definition_version=case when selected then p_definition_version else old.definition_version end,state=case when selected then p_state else old.state end,basis_observation_id=case when selected then oid else old.basis_observation_id end,updated_at=clock_timestamp() where id=pid;
 end if;
 insert into pogo.research_observations(id,instance_id,operation_id,definition_id,definition_version,instance_version,candidate_state,evidence,disposition,reason) values(oid,pid,op.id,p_definition_id,p_definition_version,p_expected+1,p_state,p_evidence,disp,p_reason);
 answer:=jsonb_build_object('instance_id',pid,'version',p_expected+1,'observation_id',oid,'disposition',disp,'operation_id',op.id);
 update pogo.research_operations set result=answer,completed_at=clock_timestamp() where id=op.id;return answer;
end $function$
;
CREATE OR REPLACE FUNCTION pogo.publish_research_definition(p_key text, p_actor text, p_definition_key text, p_expected bigint, p_document jsonb, p_evidence jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.research_operations%rowtype; old pogo.research_definitions%rowtype; newrow pogo.research_definitions%rowtype; pl jsonb; answer jsonb; sk text; st jsonb;
begin
 if p_actor is null or p_actor not in ('04','99') or nullif(btrim(p_key),'') is null or p_definition_key is null or p_expected is null or p_expected<0 then raise exception 'invalid research definition request';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released') and (exists(select 1 from pogo_meta.project_config where config_key='research_conventions' and is_current) or p_actor='99')) then raise exception 'research writes not released';end if;
 perform pg_advisory_xact_lock(730030,4);
 pl:=jsonb_build_object('actor',p_actor,'kind','definition','definition_key',p_definition_key,'expected',p_expected,'document',p_document,'evidence',p_evidence);
 select * into op from pogo.research_operations where operation_key=p_key;
 if found then if op.payload is distinct from pl then raise exception 'idempotency conflict';end if;return op.result;end if;
 perform pogo.research_validate_definition(p_document);perform pogo.research_validate_evidence(p_evidence,true);
 if p_evidence->>'verification_status'='conflicting' then raise exception 'conflicting definition cannot be published';end if;
 select * into old from pogo.research_definitions where definition_key=p_definition_key order by version desc limit 1;
 if coalesce(old.version,0)<>p_expected then raise exception 'research definition version conflict';end if;
 if old.id is not null then
 for sk,st in select key,value from jsonb_each(old.document->'stages') loop
 if not(p_document->'stages'?sk) or exists(select 1 from jsonb_object_keys(st->'tasks') k where not(p_document->'stages'->sk->'tasks'?k)) or exists(select 1 from jsonb_object_keys(st->'rewards') k where not(p_document->'stages'->sk->'rewards'?k)) then raise exception 'stable research keys cannot be removed';end if;
 end loop;
 end if;
 insert into pogo.research_operations(operation_key,actor,kind,payload) values(p_key,p_actor,'definition',pl) returning * into op;
 insert into pogo.research_definitions(id,definition_key,version,document,evidence,operation_id) values(coalesce(old.id,gen_random_uuid()),p_definition_key,p_expected+1,p_document,p_evidence,op.id) returning * into newrow;
 answer:=jsonb_build_object('definition_id',newrow.id,'version',newrow.version,'operation_id',op.id);
 update pogo.research_operations set result=answer,completed_at=clock_timestamp() where id=op.id;return answer;
end $function$
;
CREATE OR REPLACE FUNCTION pogo.research_validate_state(d jsonb, s jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare sk text;st jsonb;ds jsonb;tk text;t jsonb;dt jsonb;rk text;r jsonb;dr jsonb;n bigint;total bigint;
begin
 perform pogo.research_shape(s,array['status','current_stage','favorite','deadline','stages','notes','event_ref'],array['status','stages']);
 if coalesce(s->>'status','') not in ('active','completed','expired','unknown') or jsonb_typeof(s->'stages') is distinct from 'object' or (s->>'current_stage' is not null and not(d->'stages'?(s->>'current_stage'))) or (s->>'favorite' is not null and jsonb_typeof(s->'favorite')<>'boolean') then raise exception 'invalid research instance';end if;
 if s->>'deadline' is not null then
 perform pogo.research_shape(s->'deadline',array['from','to','precision','timezone'],array['from','to','precision']);
 if coalesce(s#>>'{deadline,precision}','') not in ('instant','day','month','year','interval') or coalesce(s#>>'{deadline,from}','') !~ '(Z|[+-][0-9]{2}:[0-9]{2})$' or coalesce(s#>>'{deadline,to}','') !~ '(Z|[+-][0-9]{2}:[0-9]{2})$' or not isfinite((s#>>'{deadline,from}')::timestamptz) or not isfinite((s#>>'{deadline,to}')::timestamptz) or (s#>>'{deadline,from}')::timestamptz>(s#>>'{deadline,to}')::timestamptz or (s#>>'{deadline,precision}'='instant' and (s#>>'{deadline,from}')::timestamptz<>(s#>>'{deadline,to}')::timestamptz) or (s#>>'{deadline,precision}' in ('day','month','year') and s#>>'{deadline,timezone}' is null) or (s#>>'{deadline,timezone}' is not null and not exists(select 1 from pg_timezone_names where name=s#>>'{deadline,timezone}')) then raise exception 'invalid research deadline';end if;
 end if;
 for sk,st in select key,value from jsonb_each(s->'stages') loop
 ds:=d->'stages'->sk;if ds is null then raise exception 'unknown research stage';end if;
 perform pogo.research_shape(st,array['tasks','rewards','completed_tasks_count','status','notes'],array['tasks','rewards']);
 if jsonb_typeof(st->'tasks') is distinct from 'object' or jsonb_typeof(st->'rewards') is distinct from 'object' or (st->>'status' is not null and st->>'status' not in ('open','completed','unknown')) or (st->>'completed_tasks_count' is not null and not pogo.research_integer(st->'completed_tasks_count')) then raise exception 'invalid stage observation';end if;
 n:=0;
 for tk,t in select key,value from jsonb_each(st->'tasks') loop
 dt:=ds->'tasks'->tk;if dt is null then raise exception 'unknown research task';end if;
 perform pogo.research_shape(t,array['status','progress','pokemon_id','notes'],array['status']);
 if coalesce(t->>'status','') not in ('open','completed','unknown') or (t->>'progress' is not null and (not pogo.research_integer(t->'progress') or (dt->>'target' is not null and (t->>'progress')::numeric>(dt->>'target')::numeric) or (dt->>'target' is not null and t->>'status'='completed' and (t->>'progress')::numeric<>(dt->>'target')::numeric) or (dt->>'target' is not null and t->>'status'='open' and (t->>'progress')::numeric=(dt->>'target')::numeric))) or (t->>'pokemon_id' is not null and not exists(select 1 from pogo.pokemon p where p.id=(t->>'pokemon_id')::uuid)) then raise exception 'invalid task progress';end if;
 if t->>'status'='completed' then n:=n+1;end if;
 end loop;
 if st->>'completed_tasks_count' is not null and ((st->>'completed_tasks_count')::numeric<n or (ds->>'tasks_complete'='true' and (st->>'completed_tasks_count')::numeric>(select count(*) from jsonb_object_keys(ds->'tasks')))) then raise exception 'invalid aggregate task completion';end if;
 for rk,r in select key,value from jsonb_each(st->'rewards') loop
 dr:=ds->'rewards'->rk;if dr is null then raise exception 'unknown research reward';end if;
 perform pogo.research_shape(r,array['status','encounter_state','pokemon_id','resource_event_key','selected_alternative','notes'],array['status']);
 if coalesce(r->>'status','') not in ('locked','claimable','claimed','expired','unknown') or (r->>'encounter_state' is not null and (dr->>'kind' not in ('encounter','choice','unknown') or r->>'encounter_state' not in ('unknown','triggered','caught','not_caught'))) or (r->>'pokemon_id' is not null and (r->>'encounter_state' is distinct from 'caught' or not exists(select 1 from pogo.pokemon p where p.id=(r->>'pokemon_id')::uuid))) or (r->>'encounter_state' in ('triggered','caught','not_caught') and r->>'status'<>'claimed') or (r->>'resource_event_key' is not null and (r->>'status'<>'claimed' or not pogo.research_text(r->'resource_event_key'))) then raise exception 'invalid reward observation';end if;
 end loop;
 end loop;
end $function$
;
