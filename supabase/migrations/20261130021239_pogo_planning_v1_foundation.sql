create table pogo.planning_operations(
 id uuid primary key default gen_random_uuid(), operation_key text not null unique check(btrim(operation_key)<>''), actor text not null check(actor in ('00','01','02','03','04','05','06','99')),
 payload jsonb not null check(jsonb_typeof(payload)='object'), result jsonb, created_at timestamptz not null default clock_timestamp(), completed_at timestamptz,
 check((result is null)=(completed_at is null))
);
create table pogo.planning_objects(
 id uuid primary key default gen_random_uuid(), kind text not null check(kind in ('goal','assessment','decision','action','execution')),
 object_key text not null check(object_key ~ '^[a-z0-9][a-z0-9_:.\-]*$'), identity_key text not null check(btrim(identity_key)<>''), owner_role text not null check(owner_role in ('00','01','02','03','04','05','06','99')),
 current_version bigint not null check(current_version>0), created_at timestamptz not null default clock_timestamp(),
 unique(kind,object_key),unique(kind,identity_key),unique(id,kind)
);
create table pogo.planning_revisions(
 object_id uuid not null, kind text not null, version bigint not null check(version>0), document jsonb not null check(jsonb_typeof(document)='object'), evidence jsonb not null check(jsonb_typeof(evidence)='object'),
 actor text not null check(actor in ('00','01','02','03','04','05','06','99')),operation_id uuid not null unique references pogo.planning_operations(id),
 created_at timestamptz not null default clock_timestamp(),primary key(object_id,version),foreign key(object_id,kind) references pogo.planning_objects(id,kind)
);
alter table pogo.planning_objects add constraint planning_current_revision_fk foreign key(id,current_version) references pogo.planning_revisions(object_id,version) deferrable initially deferred;
create index planning_revisions_pokemon_idx on pogo.planning_revisions((document->>'pokemon_id')) where kind='assessment';
create index planning_revisions_action_idx on pogo.planning_revisions((document->'action'->>'id')) where kind='execution';
create index planning_objects_kind_owner_idx on pogo.planning_objects(kind,owner_role);
create function pogo.planning_guard() returns trigger language plpgsql set search_path='' as $f$
declare ctx text;
begin
 get diagnostics ctx=pg_context;
 if tg_op in ('DELETE','TRUNCATE') or (tg_op='UPDATE' and tg_table_name='planning_revisions') or ctx not like '%pogo.write_planning_object(%' then raise exception using errcode='P0301',message='planning writes require controlled function';end if;
 return null;
end $f$;
do $f$ declare t text;begin
 foreach t in array array['planning_objects','planning_revisions','planning_operations'] loop
 execute format('alter table pogo.%I enable row level security',t);
 execute format('revoke all on pogo.%I from public,anon,authenticated,service_role,pogo_reader',t);
 execute format('grant select on pogo.%I to pogo_reader',t);
 execute format('create policy mobile_reader_select on pogo.%I for select to pogo_reader using (true)',t);
 execute format('create trigger planning_write_guard before insert or update or delete or truncate on pogo.%I for each statement execute function pogo.planning_guard()',t);
 end loop;
end $f$;
create function pogo.planning_array(j jsonb) returns jsonb language plpgsql immutable set search_path='' as $f$
begin
 if j is null then return '[]'::jsonb;end if;
 if jsonb_typeof(j)<>'array' then raise exception 'expected planning array';end if;
 return j;
end $f$;
create function pogo.planning_string(j jsonb) returns text language plpgsql immutable set search_path='' as $f$
begin
 if not pogo.research_text(j) then raise exception 'expected nonempty planning string';end if;
 return j#>>'{}';
end $f$;
create function pogo.planning_version(j jsonb) returns bigint language plpgsql immutable set search_path='' as $f$
begin
 if not pogo.research_integer(j,1) then raise exception 'expected positive revision';end if;
 return (j#>>'{}')::bigint;
end $f$;
create function pogo.planning_time(j jsonb) returns timestamptz language plpgsql stable set search_path='' as $f$
declare t timestamptz;
begin
 if j is null or j='null'::jsonb then return null;end if;
 if not pogo.research_text(j) or (j#>>'{}') !~ '(Z|[+-][0-9]{2}:[0-9]{2})$' then raise exception 'planning time requires explicit offset';end if;
 t:=(j#>>'{}')::timestamptz;
 if not isfinite(t) then raise exception 'invalid planning timestamp';end if;return t;
end $f$;
create function pogo.planning_ref(r jsonb,k text) returns jsonb language plpgsql stable set search_path='' as $f$
declare d jsonb;
begin
 perform pogo.research_shape(r,array['id','version'],array['id','version']);
 select document into d from pogo.planning_revisions where object_id=pogo.planning_string(r->'id')::uuid and version=pogo.planning_version(r->'version') and (k is null or kind=k);
 if not found then raise exception 'unknown planning object revision or kind';end if;return d;
end $f$;
create function pogo.planning_pokemon_snapshot(p_id uuid,p_version bigint) returns jsonb language plpgsql stable set search_path='' as $f$
declare d jsonb;
begin
 select to_jsonb(p) into d from pogo.pokemon p where id=p_id and version=p_version;
 if d is null then select after_data into d from pogo.change_log where pokemon_id=p_id and after_data->>'version'=p_version::text order by id desc limit 1;end if;
 if d is null then raise exception 'unknown pokemon revision';end if;return d;
end $f$;
create function pogo.planning_pokemon_basis(d jsonb,domain text) returns jsonb language sql immutable set search_path='' as $f$
 select jsonb_object_agg(k,coalesce(d->k,'null'::jsonb)) from unnest(
 array['pokedex_number','species_name','form','cp','max_hp','iv_attack','iv_defense','iv_stamina','level','is_shadow','is_purified','is_lucky','fast_move','charged_move_1','charged_move_2','status'] ||
 case when domain in ('pve','dyna','mega','rocket','action') then array['max_type','max_attack_level','max_guard_level','max_spirit_level','max_battle_eligible','max_move_name','max_move_type'] else array[]::text[] end ||
 case when domain in ('collection','trade','action') then array['is_shiny','size_class','gender','costume_code','background_code','caught_on','acquired_on','postcard_origin','collection_protected','protection_until'] else array[]::text[] end
 ) k
$f$;
create function pogo.planning_research_link(j jsonb) returns void language plpgsql stable set search_path='' as $f$
declare o pogo.research_observations%rowtype;d jsonb;
begin
 perform pogo.research_shape(j,array['instance_id','instance_version','definition_id','definition_version','basis_observation_id','stage_key','task_key','expected_delta','condition','confidence','status','actual_observation_id','note'],array['instance_id','instance_version','definition_id','definition_version','basis_observation_id','stage_key','task_key','status']);
 select * into o from pogo.research_observations where id=pogo.planning_string(j->'basis_observation_id')::uuid and instance_id=pogo.planning_string(j->'instance_id')::uuid and definition_id=pogo.planning_string(j->'definition_id')::uuid and definition_version=pogo.planning_version(j->'definition_version') and instance_version<=pogo.planning_version(j->'instance_version') and disposition in ('selected','corrected');
 if not found or not exists(select 1 from pogo.research_observations where instance_id=o.instance_id and instance_version=pogo.planning_version(j->'instance_version')) then raise exception 'invalid research observation reference';end if;
 select document into d from pogo.research_definitions where id=o.definition_id and version=o.definition_version;
 if not coalesce(d->'stages'->pogo.planning_string(j->'stage_key')->'tasks' ? pogo.planning_string(j->'task_key'),false) then raise exception 'unknown research task';end if;
 if j->>'status' not in ('expected','confirmed','not_counted','stale') or j->>'status' is null then raise exception 'invalid research link status';end if;
 if j->>'expected_delta' is not null and not pogo.research_integer(j->'expected_delta',0) then raise exception 'invalid research delta';end if;
 if j->>'status' in ('confirmed','not_counted') and not exists(select 1 from pogo.research_observations a where a.id=(j->>'actual_observation_id')::uuid and a.instance_id=o.instance_id and a.instance_version>=o.instance_version and a.disposition in ('selected','corrected') and (a.candidate_state->'stages'->(j->>'stage_key')->'tasks' ? (j->>'task_key'))) then raise exception 'actual research observation required';end if;
end $f$;
create function pogo.planning_cost(j jsonb,p_event text) returns void language plpgsql stable set search_path='' as $f$
declare c pogo.resource_catalog%rowtype;b jsonb;h pogo.resource_history%rowtype;sgn int;
begin
 perform pogo.research_shape(j,array['code','direction','quantity','unit','quality','source_ref','checked_at','period_start','period_end','balance_id','balance_version','history_id','operation_id','note'],array['code','direction','quantity','unit','quality','source_ref']);
 select * into c from pogo.resource_catalog where code=pogo.planning_string(j->'code');
 if not found or j->>'unit' is distinct from c.unit or j->>'direction' not in ('consume','gain') or j->>'direction' is null or j->>'quality' not in ('unknown','estimated','observed_preview','confirmed') or j->>'quality' is null then raise exception 'invalid resource cost';end if;
 perform pogo.planning_string(j->'source_ref');perform pogo.planning_time(j->'checked_at');
 if (j->>'quality'='unknown') is distinct from (j->>'quantity' is null) or (j->>'quantity' is not null and not pogo.research_integer(j->'quantity',0)) then raise exception 'invalid cost quantity/quality';end if;
 if p_event is null and (j->>'quality'='confirmed' or j->>'history_id' is not null or j->>'operation_id' is not null) then raise exception 'plan cannot assert actual resource movement';end if;
 if c.periodic then
 if pogo.planning_time(j->'period_start') is null or pogo.planning_time(j->'period_end') is null or pogo.planning_time(j->'period_end')<=pogo.planning_time(j->'period_start') then raise exception 'periodic cost requires valid period';end if;
 elsif j->>'period_start' is not null or j->>'period_end' is not null then raise exception 'unexpected nonperiodic interval';end if;
 if (j->>'balance_id' is null) is distinct from (j->>'balance_version' is null) then raise exception 'balance and version must be paired';end if;
 if j->>'balance_id' is not null then
 select to_jsonb(x) into b from pogo.resource_balances x where id=(j->>'balance_id')::uuid and version=pogo.planning_version(j->'balance_version');
 if b is null then select after_data into b from pogo.resource_history where balance_id=(j->>'balance_id')::uuid and after_data->>'version'=j->>'balance_version' order by recorded_at desc limit 1;end if;
 if b is null or b->>'resource_id' is distinct from c.id::text or (c.periodic and ((b->>'period_start')::timestamptz is distinct from pogo.planning_time(j->'period_start') or (b->>'period_end')::timestamptz is distinct from pogo.planning_time(j->'period_end'))) then raise exception 'invalid resource balance revision';end if;
 end if;
 if p_event is not null and j->>'history_id' is not null then
 select x.* into h from pogo.resource_history x join pogo.resource_balances rb on rb.id=x.balance_id where x.id=(j->>'history_id')::uuid and rb.resource_id=c.id and x.kind='movement' and x.event_key=p_event and (not c.periodic or (rb.period_start=pogo.planning_time(j->'period_start') and rb.period_end=pogo.planning_time(j->'period_end')));
 sgn:=case j->>'direction' when 'consume' then -1 else 1 end;
 if not found or j->>'quality'<>'confirmed' or h.amount is distinct from (j->>'quantity')::bigint*sgn or h.operation_id::text is distinct from j->>'operation_id' or h.verification_status<>'verified' then raise exception 'invalid execution ledger link';end if;
 elsif j->>'operation_id' is not null then raise exception 'operation requires history link';end if;
end $f$;
revoke all on function pogo.planning_guard(),pogo.planning_array(jsonb),pogo.planning_string(jsonb),pogo.planning_version(jsonb),pogo.planning_time(jsonb),pogo.planning_ref(jsonb,text),pogo.planning_pokemon_snapshot(uuid,bigint),pogo.planning_pokemon_basis(jsonb,text),pogo.planning_research_link(jsonb),pogo.planning_cost(jsonb,text) from public,anon,authenticated,service_role,pogo_reader;
