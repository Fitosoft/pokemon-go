create function pogo.appraisal_stars_from_total(p_total integer) returns smallint language sql immutable strict set search_path='' as $f$
select case when p_total between 0 and 22 then 0 when p_total between 23 and 29 then 1 when p_total between 30 and 36 then 2 when p_total between 37 and 44 then 3 when p_total=45 then 4 end::smallint
$f$;
create function pogo.validate_appraisal_value(j jsonb) returns void language plpgsql immutable set search_path='' as $f$
begin
 if j='null'::jsonb then return;end if;
 if jsonb_typeof(j) is distinct from 'number' then raise exception 'appraisal_stars must be integer 0..4 or null';end if;
 if (j#>>'{}')::numeric not between 0 and 4 or (j#>>'{}')::numeric<>trunc((j#>>'{}')::numeric) then raise exception 'appraisal_stars must be integer 0..4 or null';end if;
end $f$;
alter table pogo.pokemon add column appraisal_stars smallint;
alter table pogo.pokemon add constraint pokemon_appraisal_stars_range check(appraisal_stars between 0 and 4);
alter table pogo.pokemon add constraint pokemon_appraisal_stars_iv_consistency check(appraisal_stars is null or (
 appraisal_stars >= pogo.appraisal_stars_from_total(coalesce(iv_attack,0)+coalesce(iv_defense,0)+coalesce(iv_stamina,0))
 and appraisal_stars <= pogo.appraisal_stars_from_total(coalesce(iv_attack,15)+coalesce(iv_defense,15)+coalesce(iv_stamina,15))
));
comment on column pogo.pokemon.appraisal_stars is 'Observed in-game appraisal category 0..4; NULL unknown. Derived categories are read-only and not stored as observations.';
create view pogo.pokemon_appraisal_overview with (security_invoker=true) as
select p.id as pokemon_id,p.version,p.status,p.species_name,p.cp,p.iv_attack,p.iv_defense,p.iv_stamina,
 p.appraisal_stars as observed_stars,
 coalesce(pogo.appraisal_stars_from_total(p.iv_attack+p.iv_defense+p.iv_stamina),p.appraisal_stars) as effective_stars,
 case when p.iv_attack is not null and p.iv_defense is not null and p.iv_stamina is not null then 'complete_iv' when p.appraisal_stars is not null then 'observed' else 'unknown' end as basis,
 e.source_type,e.source_ref,e.verification_status,e.observed_at,e.verified_at
from pogo.pokemon p left join pogo.pokemon_field_evidence e on e.pokemon_id=p.id and e.field_name='appraisal_stars' and e.is_current;
revoke all on pogo.pokemon_appraisal_overview from public,anon,authenticated,service_role,pogo_reader;
grant select on pogo.pokemon_appraisal_overview to pogo_reader;
revoke all on function pogo.appraisal_stars_from_total(integer),pogo.validate_appraisal_value(jsonb) from public,anon,authenticated,service_role,pogo_reader;
grant execute on function pogo.appraisal_stars_from_total(integer) to pogo_reader;
CREATE OR REPLACE FUNCTION pogo.write_pokemon(p_key text, p_id uuid, p_expected bigint, p_fields jsonb, p_evidence jsonb, p_batch jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.operations%rowtype; oldrow pogo.pokemon%rowtype; newrow pogo.pokemon%rowtype; payload jsonb; f text; ev jsonb; bid uuid; target uuid; answer jsonb; cols text; vals text; readiness_value text;
begin
 if p_key is null or btrim(p_key)='' or jsonb_typeof(p_fields) is distinct from 'object' or jsonb_typeof(p_evidence) is distinct from 'object' then raise exception 'invalid request'; end if;
 select readiness into readiness_value from pogo_meta.system_state where singleton;
 if readiness_value is null or readiness_value not in ('pilot','released') then raise exception 'writes not released'; end if;
 payload:=jsonb_build_object('id',p_id,'expected',p_expected,'fields',p_fields,'evidence',p_evidence,'batch',p_batch);
 insert into pogo.operations(idempotency_key,operation_type,payload) values(p_key,'write_pokemon',payload) on conflict(idempotency_key) do nothing;
 select * into op from pogo.operations where idempotency_key=p_key for update;
 if op.operation_type <> 'write_pokemon' or op.payload is distinct from payload then raise exception 'idempotency conflict'; end if;
 if op.result is not null then return op.result; end if;
 if p_fields='{}'::jsonb then raise exception 'empty fields'; end if;
 for f in select jsonb_object_keys(p_fields) loop
 if f not in ('pokedex_number','species_name','form','nickname','cp','max_hp','iv_attack','iv_defense','iv_stamina','level','is_shiny','is_shadow','is_purified','is_lucky','is_favorite','max_type','max_attack_level','max_guard_level','max_spirit_level','fast_move','charged_move_1','charged_move_2','size_class','gender','costume_code','background_code','acquisition_method','catch_location','caught_on','acquired_on','egg_received_on','hatched_on','traded_on','height_m','weight_kg','ball_type','status','postcard_origin','collection_protected','protection_reason','protection_until','current_hp','max_battle_eligible','max_move_name','max_move_type','appraisal_stars') then raise exception 'unknown or protected field %',f; end if;
 ev:=p_evidence->f;
 if jsonb_typeof(ev) is distinct from 'object' or coalesce(ev->>'source_ref','')='' or coalesce(ev->>'source_type','')='' or coalesce(ev->>'verification_status','')='' then raise exception 'missing evidence for %',f; end if;
 if ev->>'verification_status'='conflicting' then raise exception 'conflicting value must use observation function'; end if;
 if f in ('collection_protected','protection_reason','protection_until') and (ev->>'source_type' not in ('user','test') or ev->>'verification_status'<>'verified' or ev->>'verified_at' is null) then raise exception 'collection protection requires verified user decision'; end if;
 if f='appraisal_stars' then
 perform pogo.validate_appraisal_value(p_fields->f);
 if p_fields->f<>'null'::jsonb and ev->>'source_type'='derived' then raise exception 'store observed stars only; derive effective stars from IV';end if;
 end if;
 if f='current_hp' and p_fields->f<>'null'::jsonb then
 if jsonb_typeof(p_fields->f)<>'number' or (p_fields->>f)::numeric<>trunc((p_fields->>f)::numeric) or ev->>'observed_at' is null or not isfinite((ev->>'observed_at')::timestamptz) or (ev->>'observed_at')::timestamptz>clock_timestamp() then raise exception 'current HP requires integer and valid observation time'; end if;
 end if;
 end loop;
 if exists(select 1 from jsonb_object_keys(p_evidence) k where not p_fields ? k) then raise exception 'evidence without field'; end if;
 if p_batch is not null then
 if jsonb_typeof(p_batch) is distinct from 'object' or coalesce(p_batch->>'batch_key','')='' or coalesce(p_batch->>'source_item_key','')='' or coalesce(p_batch->>'source_type','')='' or coalesce(p_batch->>'source_ref','')='' then raise exception 'invalid batch'; end if;
 insert into pogo.import_batches(batch_key,source_type,source_ref) values(p_batch->>'batch_key',p_batch->>'source_type',p_batch->>'source_ref') on conflict(batch_key) do nothing;
 select id into bid from pogo.import_batches where batch_key=p_batch->>'batch_key' and source_type=p_batch->>'source_type' and source_ref=p_batch->>'source_ref' for update;
 if bid is null then raise exception 'batch identity conflict'; end if;
 select pokemon_id into target from pogo.import_items where batch_id=bid and source_item_key=p_batch->>'source_item_key';
 if target is not null then raise exception 'import item already processed; inspect existing mapping'; end if;
 end if;
 if p_id is null then
 if p_expected is not null then raise exception 'new record must not have expected version'; end if;
 newrow:=jsonb_populate_record(null::pogo.pokemon,p_fields);
 newrow.id:=gen_random_uuid();newrow.version:=1;newrow.created_at:=now();newrow.updated_at:=now();
 insert into pogo.pokemon select newrow.* returning * into newrow;
 else
 select * into oldrow from pogo.pokemon where id=p_id for update;
 if not found or p_expected is null or oldrow.version<>p_expected then raise exception 'version conflict or missing pokemon'; end if;
 newrow:=jsonb_populate_record(oldrow,p_fields);
 if oldrow.appraisal_stars is not null and not (p_fields?'appraisal_stars') and ((oldrow.iv_attack is not null and newrow.iv_attack is distinct from oldrow.iv_attack) or (oldrow.iv_defense is not null and newrow.iv_defense is distinct from oldrow.iv_defense) or (oldrow.iv_stamina is not null and newrow.iv_stamina is distinct from oldrow.iv_stamina) or (newrow.is_purified is true and oldrow.is_purified is distinct from true) or (newrow.traded_on is not null and newrow.traded_on is distinct from oldrow.traded_on) or (newrow.is_lucky is true and oldrow.is_lucky is distinct from true)) then raise exception 'refresh or explicitly clear appraisal_stars after IV-changing evidence';end if;
 if p_fields?'appraisal_stars' and p_fields->'appraisal_stars'<>'null'::jsonb and exists(select 1 from pogo.pokemon_field_evidence x where x.pokemon_id=p_id and x.field_name='appraisal_stars' and x.is_current and x.observed_at>(p_evidence->'appraisal_stars'->>'observed_at')::timestamptz) then raise exception 'older appraisal observation';end if;
 if oldrow.current_hp is not null and (newrow.max_hp is distinct from oldrow.max_hp or newrow.level is distinct from oldrow.level or newrow.pokedex_number is distinct from oldrow.pokedex_number or newrow.species_name is distinct from oldrow.species_name or newrow.form is distinct from oldrow.form) and not (p_fields?'current_hp') then raise exception 'refresh or clear current_hp when HP-related attributes change';end if;
 if p_fields?'current_hp' and p_fields->'current_hp'<>'null'::jsonb and exists(select 1 from pogo.pokemon_field_evidence x where x.pokemon_id=p_id and x.field_name='current_hp' and x.is_current and x.observed_at>(p_evidence->'current_hp'->>'observed_at')::timestamptz) then raise exception 'older current HP observation';end if;
 if (newrow.pokedex_number is distinct from oldrow.pokedex_number or newrow.species_name is distinct from oldrow.species_name or newrow.form is distinct from oldrow.form or newrow.max_type is distinct from oldrow.max_type or newrow.fast_move is distinct from oldrow.fast_move) and ((oldrow.max_move_name is not null and not(p_fields?'max_move_name')) or (oldrow.max_move_type is not null and not(p_fields?'max_move_type'))) then raise exception 'refresh or clear Max move after relevant change';end if;
 if (newrow.pokedex_number is distinct from oldrow.pokedex_number or newrow.species_name is distinct from oldrow.species_name or newrow.form is distinct from oldrow.form or newrow.max_type is distinct from oldrow.max_type) and oldrow.max_battle_eligible is not null and not(p_fields?'max_battle_eligible') then raise exception 'refresh or clear Max eligibility after relevant change';end if;
 select string_agg(format('%I',k),',' order by k),string_agg(format('($1).%I',k),',' order by k) into cols,vals from jsonb_object_keys(p_fields) k;
 execute format('update pogo.pokemon set (%s,version,updated_at)=(%s,version+1,clock_timestamp()) where id=$2 returning *',cols,vals) into newrow using newrow,p_id;
 end if;
 for f in select jsonb_object_keys(p_fields) loop
 ev:=p_evidence->f;
 update pogo.pokemon_field_evidence set is_current=false where pokemon_id=newrow.id and field_name=f and is_current;
 insert into pogo.pokemon_field_evidence(pokemon_id,field_name,observed_value,source_type,source_ref,verification_status,observed_at,verified_at,is_current,operation_id)
 values(newrow.id,f,to_jsonb(newrow)->f,ev->>'source_type',ev->>'source_ref',ev->>'verification_status',(ev->>'observed_at')::timestamptz,(ev->>'verified_at')::timestamptz,true,op.id);
 end loop;
 if bid is not null then insert into pogo.import_items values(bid,p_batch->>'source_item_key',newrow.id); end if;
 insert into pogo.change_log(pokemon_id,operation_id,action,before_data,after_data) values(newrow.id,op.id,case when p_id is null then 'insert' else 'update' end,case when p_id is null then null else to_jsonb(oldrow) end,to_jsonb(newrow));
 answer:=jsonb_build_object('pokemon_id',newrow.id,'version',newrow.version,'operation_id',op.id);
 update pogo.operations set result=answer,completed_at=now() where id=op.id;
 return answer;
end $function$
;
CREATE OR REPLACE FUNCTION pogo.record_observation(p_key text, p_id uuid, p_expected bigint, p_field text, p_value jsonb, p_evidence jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.operations%rowtype; r pogo.pokemon%rowtype; payload jsonb; answer jsonb; eid uuid;
begin
 if p_key is null or btrim(p_key)='' or p_value is null or jsonb_typeof(p_evidence) is distinct from 'object' then raise exception 'invalid observation'; end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released')) then raise exception 'writes not released'; end if;
 payload:=jsonb_build_object('id',p_id,'expected',p_expected,'field',p_field,'value',p_value,'evidence',p_evidence);
 insert into pogo.operations(idempotency_key,operation_type,payload) values(p_key,'record_observation',payload) on conflict(idempotency_key) do nothing;
 select * into op from pogo.operations where idempotency_key=p_key for update;
 if op.operation_type<>'record_observation' or op.payload is distinct from payload then raise exception 'idempotency conflict'; end if;
 if op.result is not null then return op.result; end if;
 select * into r from pogo.pokemon where id=p_id for update;
 if not found or p_expected is null or r.version<>p_expected then raise exception 'version conflict or missing pokemon'; end if;
 if p_field is null or not (to_jsonb(r) ? p_field) or p_field in ('id','version','created_at','updated_at') then raise exception 'unknown field'; end if;
 if p_field='appraisal_stars' then perform pogo.validate_appraisal_value(p_value);end if;
 insert into pogo.pokemon_field_evidence(pokemon_id,field_name,observed_value,source_type,source_ref,verification_status,observed_at,verified_at,is_current,operation_id)
 values(p_id,p_field,p_value,p_evidence->>'source_type',p_evidence->>'source_ref',p_evidence->>'verification_status',(p_evidence->>'observed_at')::timestamptz,(p_evidence->>'verified_at')::timestamptz,false,op.id) returning id into eid;
 insert into pogo.change_log(pokemon_id,operation_id,action,before_data,after_data) values(p_id,op.id,'evidence',to_jsonb(r),jsonb_build_object('evidence_id',eid,'field',p_field,'value',p_value));
 answer:=jsonb_build_object('pokemon_id',p_id,'version',r.version,'evidence_id',eid,'operation_id',op.id);
 update pogo.operations set result=answer,completed_at=now() where id=op.id;
 return answer;
end $function$
;
CREATE OR REPLACE FUNCTION pogo.planning_pokemon_basis(d jsonb, domain text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 select jsonb_object_agg(k,coalesce(d->k,'null'::jsonb)) || case when d->>'appraisal_stars' is not null and (d->>'iv_attack' is null or d->>'iv_defense' is null or d->>'iv_stamina' is null) then jsonb_build_object('appraisal_stars',d->'appraisal_stars') else '{}'::jsonb end from unnest(
 array['pokedex_number','species_name','form','cp','max_hp','iv_attack','iv_defense','iv_stamina','level','is_shadow','is_purified','is_lucky','fast_move','charged_move_1','charged_move_2','status'] ||
 case when domain in ('pve','dyna','mega','rocket','action') then array['max_type','max_attack_level','max_guard_level','max_spirit_level','max_battle_eligible','max_move_name','max_move_type'] else array[]::text[] end ||
 case when domain in ('collection','trade','action') then array['is_shiny','size_class','gender','costume_code','background_code','caught_on','acquired_on','postcard_origin','collection_protected','protection_until'] else array[]::text[] end
 ) k
$function$
;
