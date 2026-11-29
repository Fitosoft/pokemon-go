
create table pogo.research_operations(
 id uuid primary key default gen_random_uuid(), operation_key text unique not null check(btrim(operation_key)<>''), actor text not null check(actor in ('04','99')), kind text not null check(kind in ('definition','instance')), payload jsonb not null, result jsonb, created_at timestamptz not null default clock_timestamp(), completed_at timestamptz
);
create table pogo.research_definitions(
 id uuid not null, definition_key text not null check(definition_key ~ '^[a-z0-9][a-z0-9_:-]*$'), version bigint not null check(version>0), document jsonb not null, evidence jsonb not null, operation_id uuid not null references pogo.research_operations(id), created_at timestamptz not null default clock_timestamp(), primary key(id,version), unique(definition_key,version)
);
create table pogo.research_instances(
 id uuid primary key default gen_random_uuid(), instance_key text unique not null check(instance_key ~ '^[a-z0-9][a-z0-9_:-]*$'), definition_id uuid not null, definition_version bigint not null, version bigint not null check(version>0), state jsonb not null, basis_observation_id uuid not null, updated_at timestamptz not null default clock_timestamp(), foreign key(definition_id,definition_version) references pogo.research_definitions(id,version)
);
create table pogo.research_observations(
 id uuid primary key default gen_random_uuid(), instance_id uuid not null references pogo.research_instances(id), operation_id uuid unique not null references pogo.research_operations(id), definition_id uuid not null, definition_version bigint not null, instance_version bigint not null check(instance_version>0), candidate_state jsonb not null, evidence jsonb not null, disposition text not null check(disposition in ('selected','historical','pending','conflicting','corrected')), reason text, recorded_at timestamptz not null default clock_timestamp(), foreign key(definition_id,definition_version) references pogo.research_definitions(id,version), unique(instance_id,instance_version), unique(instance_id,id)
);
alter table pogo.research_instances add constraint research_basis_fk foreign key(id,basis_observation_id) references pogo.research_observations(instance_id,id) deferrable initially deferred;
create index research_instances_definition_idx on pogo.research_instances(definition_id,definition_version);
create index research_observations_definition_idx on pogo.research_observations(definition_id,definition_version);
create index research_definitions_operation_idx on pogo.research_definitions(operation_id);
create function pogo.research_guard() returns trigger language plpgsql security invoker set search_path='' as $$
declare ctx text;
begin
 get diagnostics ctx=pg_context;
 if tg_op in ('DELETE','TRUNCATE') or (tg_op='UPDATE' and tg_table_name in ('research_definitions','research_observations')) or (ctx not like '%pogo.publish_research_definition(%' and ctx not like '%pogo.write_research_instance(%') then raise exception using errcode='P0301',message='research writes require controlled functions';end if;
 return null;
end $$;
do $$ declare t text;begin
 foreach t in array array['research_operations','research_definitions','research_instances','research_observations'] loop
 execute format('alter table pogo.%I enable row level security',t);
 execute format('revoke all on pogo.%I from public,anon,authenticated,service_role,pogo_reader',t);
 execute format('grant select on pogo.%I to pogo_reader',t);
 execute format('create policy mobile_reader_select on pogo.%I for select to pogo_reader using (true)',t);
 execute format('create trigger research_write_guard before insert or update or delete or truncate on pogo.%I for each statement execute function pogo.research_guard()',t);
 end loop;
end $$;
create function pogo.research_shape(j jsonb, allowed text[], required text[] default '{}') returns void language plpgsql immutable security invoker set search_path='' as $$
begin
 if jsonb_typeof(j) is distinct from 'object' or not(j ?& required) or exists(select 1 from jsonb_object_keys(j) k where not(k=any(allowed))) then raise exception 'invalid research object shape';end if;
end $$;
create function pogo.research_text(j jsonb) returns boolean language sql immutable security invoker set search_path='' as $$select coalesce(jsonb_typeof(j)='string' and btrim(j#>>'{}')<>'',false)$$;
create function pogo.research_integer(j jsonb, minimum bigint default 0) returns boolean language plpgsql immutable security invoker set search_path='' as $$
begin
 if jsonb_typeof(j) is distinct from 'number' then return false;end if;
 return (j#>>'{}')::numeric>=minimum and (j#>>'{}')::numeric=trunc((j#>>'{}')::numeric) and (j#>>'{}')::numeric<=9223372036854775807;
end $$;
create function pogo.research_validate_evidence(e jsonb, definition boolean) returns void language plpgsql security invoker set search_path='' as $$
declare lo timestamptz;hi timestamptz;v timestamptz;k text;
begin
 perform pogo.research_shape(e,array['source_type','source_ref','verification_status','precision','observed_from','observed_to','verified_at','timezone','note'],array['source_type','source_ref','verification_status','precision']);
 if not pogo.research_text(e->'source_ref') or coalesce(e->>'source_type','') not in ('user','screenshot','scanner','legacy_chat','derived','external','other','test') or (not definition and e->>'source_type'='external') or coalesce(e->>'verification_status','') not in ('verified','unverified','inferred','conflicting') or coalesce(e->>'precision','') not in ('instant','day','month','year','interval','unknown') then raise exception 'invalid research evidence';end if;
 foreach k in array array['observed_from','observed_to','verified_at'] loop
 if e->>k is not null and (not pogo.research_text(e->k) or (e->>k) !~ '(Z|[+-][0-9]{2}:[0-9]{2})$' or not isfinite((e->>k)::timestamptz)) then raise exception 'research timestamps require explicit offset';end if;
 end loop;
 lo:=(e->>'observed_from')::timestamptz; hi:=(e->>'observed_to')::timestamptz; v:=(e->>'verified_at')::timestamptz;
 if (e->>'precision'='unknown' and (lo is not null or hi is not null)) or (e->>'precision'<>'unknown' and (lo is null or hi is null or lo>hi or lo>clock_timestamp())) or (e->>'precision'='instant' and lo is distinct from hi) or (e->>'precision'<>'instant' and e->>'precision'<>'unknown' and lo=hi) or (e->>'verification_status'='verified' and v is null) or v>clock_timestamp() then raise exception 'invalid research observation interval';end if;
 if e->>'timezone' is not null and not exists(select 1 from pg_timezone_names where name=e->>'timezone') then raise exception 'invalid research timezone';end if;
 if e->>'precision' in ('day','month','year') and e->>'timezone' is null then raise exception 'calendar precision requires timezone';end if;
end $$;
create function pogo.research_validate_definition(d jsonb) returns void language plpgsql security invoker set search_path='' as $$
declare sk text;s jsonb;tk text;t jsonb;rk text;r jsonb;a jsonb; n bigint;
begin
 perform pogo.research_shape(d,array['title','category','type','variant','repeatable','stage_count','valid_from','valid_to','stages','notes'],array['title','stages']);
 if not pogo.research_text(d->'title') or jsonb_typeof(d->'stages') is distinct from 'object' or (d->>'stage_count' is not null and not pogo.research_integer(d->'stage_count',1)) or (d->>'repeatable' is not null and jsonb_typeof(d->'repeatable')<>'boolean') then raise exception 'invalid research definition';end if;
 for sk,s in select key,value from jsonb_each(d->'stages') loop
 if sk !~ '^[a-z0-9][a-z0-9_:-]*$' then raise exception 'invalid stage key';end if;
 perform pogo.research_shape(s,array['number','title','tasks','rewards','tasks_complete','rewards_complete','notes'],array['tasks','rewards']);
 if jsonb_typeof(s->'tasks') is distinct from 'object' or jsonb_typeof(s->'rewards') is distinct from 'object' or (s->>'number' is not null and (not pogo.research_integer(s->'number',1) or (d->>'stage_count' is not null and (s->>'number')::numeric>(d->>'stage_count')::numeric))) or (s->>'tasks_complete' is not null and jsonb_typeof(s->'tasks_complete')<>'boolean') or (s->>'rewards_complete' is not null and jsonb_typeof(s->'rewards_complete')<>'boolean') then raise exception 'invalid research stage';end if;
 if s->>'number' is not null and exists(select 1 from jsonb_each(d->'stages') x where x.key<>sk and x.value->>'number'=s->>'number') then raise exception 'duplicate stage number';end if;
 for tk,t in select key,value from jsonb_each(s->'tasks') loop
 if tk !~ '^[a-z0-9][a-z0-9_:-]*$' then raise exception 'invalid task key';end if;
 perform pogo.research_shape(t,array['text','target','unit','requirement','notes'],array['text']);
 if not pogo.research_text(t->'text') or (t->>'target' is not null and not pogo.research_integer(t->'target',1)) or (t->>'requirement' is not null and jsonb_typeof(t->'requirement')<>'object') then raise exception 'invalid research task';end if;
 end loop;
 for rk,r in select key,value from jsonb_each(s->'rewards') loop
 if rk !~ '^[a-z0-9][a-z0-9_:-]*$' then raise exception 'invalid reward key';end if;
 perform pogo.research_shape(r,array['kind','task_key','amount','resource_code','species_name','form','alternatives','condition','notes'],array['kind']);
 if coalesce(r->>'kind','') not in ('resource','encounter','choice','other','unknown') or (r->>'amount' is not null and not pogo.research_integer(r->'amount',1)) or (r->>'task_key' is not null and not(s->'tasks'?(r->>'task_key'))) or (r->>'resource_code' is not null and (r->>'kind'<>'resource' or not exists(select 1 from pogo.resource_catalog c where c.code=r->>'resource_code'))) or (r->>'alternatives' is not null and jsonb_typeof(r->'alternatives')<>'array') then raise exception 'invalid research reward';end if;
 end loop;
 end loop;
end $$;
create function pogo.research_validate_state(d jsonb,s jsonb) returns void language plpgsql security invoker set search_path='' as $$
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
 if coalesce(r->>'status','') not in ('locked','claimable','claimed','expired','unknown') or (r->>'encounter_state' is not null and (dr->>'kind' not in ('encounter','choice','unknown') or r->>'encounter_state' not in ('unknown','triggered','caught','not_caught'))) or (r->>'pokemon_id' is not null and (r->>'encounter_state' is distinct from 'caught' or not exists(select 1 from pogo.pokemon p where p.id=(r->>'pokemon_id')::uuid))) or (r->>'resource_event_key' is not null and (r->>'status'<>'claimed' or not pogo.research_text(r->'resource_event_key'))) then raise exception 'invalid reward observation';end if;
 end loop;
 end loop;
end $$;
create function pogo.publish_research_definition(p_key text,p_actor text,p_definition_key text,p_expected bigint,p_document jsonb,p_evidence jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare op pogo.research_operations%rowtype; old pogo.research_definitions%rowtype; newrow pogo.research_definitions%rowtype; pl jsonb; answer jsonb; sk text; st jsonb;
begin
 if p_actor is null or p_actor not in ('04','99') or nullif(btrim(p_key),'') is null or p_definition_key is null or p_expected is null or p_expected<0 then raise exception 'invalid research definition request';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released') and (contract_version='0.7.0' or p_actor='99')) then raise exception 'research writes not released';end if;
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
end $$;
create function pogo.write_research_instance(p_key text,p_actor text,p_instance_key text,p_definition_id uuid,p_definition_version bigint,p_expected bigint,p_state jsonb,p_evidence jsonb,p_mode text default 'apply',p_reason text default null) returns jsonb language plpgsql security invoker set search_path='' as $$
declare op pogo.research_operations%rowtype;old pogo.research_instances%rowtype;d pogo.research_definitions%rowtype;basis pogo.research_observations%rowtype;pl jsonb;answer jsonb;pid uuid;oid uuid:=gen_random_uuid();disp text;selected boolean:=false;lo timestamptz;hi timestamptz;blo timestamptz;bhi timestamptz;sk text;st jsonb;oldstage bigint;newstage bigint;
begin
 if p_actor is null or p_actor not in ('04','99') or nullif(btrim(p_key),'') is null or p_instance_key is null or p_expected is null or p_expected<0 or coalesce(p_mode,'') not in ('apply','observe','correct') then raise exception 'invalid research instance request';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released') and (contract_version='0.7.0' or p_actor='99')) then raise exception 'research writes not released';end if;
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
 if newstage<oldstage then raise exception 'stage regression requires correction';end if;
 for sk,st in select key,value from jsonb_each(old.state->'stages') loop
 if not(p_state->'stages'?sk) or exists(select 1 from jsonb_object_keys(st->'tasks') k where not(p_state->'stages'->sk->'tasks'?k)) or exists(select 1 from jsonb_object_keys(st->'rewards') k where not(p_state->'stages'->sk->'rewards'?k)) then raise exception 'carry forward prior stage observations or correct explicitly';end if;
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
end $$;
create function pogo.get_research_overview(p_status text default null) returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('instance',to_jsonb(i),'definition',d.document,'definition_key',d.definition_key,'definition_evidence',d.evidence,'basis_evidence',o.evidence,'basis_disposition',o.disposition) order by d.document->>'title',i.instance_key),'[]'::jsonb) from pogo.research_instances i join pogo.research_definitions d on d.id=i.definition_id and d.version=i.definition_version join pogo.research_observations o on o.id=i.basis_observation_id where p_status is null or i.state->>'status'=p_status
$$;
create function pogo.get_active_research_requirements() returns jsonb language sql stable security invoker set search_path='' as $$
select coalesce(jsonb_agg(jsonb_build_object('instance_id',i.id,'version',i.version,'title',d.document->>'title','stage_key',i.state->>'current_stage','task_key',t.key,'definition',t.value,'observation',i.state->'stages'->(i.state->>'current_stage')->'tasks'->t.key,'basis_evidence',o.evidence) order by i.instance_key,t.key),'[]'::jsonb)
from pogo.research_instances i join pogo.research_definitions d on d.id=i.definition_id and d.version=i.definition_version join pogo.research_observations o on o.id=i.basis_observation_id cross join lateral jsonb_each(coalesce(d.document->'stages'->(i.state->>'current_stage')->'tasks','{}')) t
where i.state->>'status'='active' and coalesce(i.state->'stages'->(i.state->>'current_stage')->'tasks'->t.key->>'status','unknown')<>'completed'
$$;
do $$ declare f record;begin
for f in select p.oid::regprocedure::text as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='pogo' and (p.proname like 'research_%' or p.proname in ('publish_research_definition','write_research_instance','get_research_overview','get_active_research_requirements')) loop
execute 'revoke all on function '||f.sig||' from public,anon,authenticated,service_role,pogo_reader';
end loop;end $$;

