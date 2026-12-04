
create function pogo.resource_effective_disposition(p_history uuid) returns text
language sql stable security invoker set search_path='' as $f$
 select case
 when h.kind='reconciliation' then 'reconciliation'
 when h.disposition<>'pending' then h.disposition
 when d.j->>'resolution'='duplicate' then 'duplicate'
 when d.j->>'resolution' in ('apply_movement','selected') then 'applied'
 when d.j->>'resolution'='covered_movement' then 'covered'
 when d.j->>'resolution'='invalid_snapshot' then 'invalid'
 when d.j->>'resolution'='superseded_snapshot' then 'historical'
 when exists(select 1 from pogo.resource_history z where z.balance_id=h.balance_id and z.after_data->>'needs_reconcile'='false' and (z.after_data->>'version')::bigint>(h.after_data->>'version')::bigint) then case when h.kind='movement' then 'covered' else 'historical' end
 else 'pending' end
 from pogo.resource_history h cross join lateral (select pogo.resource_reconcile_prior(h.balance_id,h.id,'decisions') j) d
 where h.id=p_history
$f$;
revoke all on function pogo.resource_effective_disposition(uuid) from public,anon,authenticated,service_role,pogo_reader;

CREATE OR REPLACE FUNCTION pogo.reconcile_resource_batch(p_key text, p_actor text, p_entries jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.resource_operations%rowtype;b pogo.resource_balances%rowtype;e jsonb;x jsonb;prior jsonb;payload jsonb;preview jsonb;outs jsonb:='[]';hid uuid;answer jsonb;ev jsonb;v bigint;
begin
 if nullif(btrim(p_key),'') is null or length(p_key)>250 or p_actor is null or p_actor not in ('06','99') then raise exception 'invalid reconciliation actor or key';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released')) or not exists(select 1 from pogo_meta.project_chats where chat_id=p_actor and is_current and status<>'retired') then raise exception 'reconciliation writes not released';end if;
 perform pg_advisory_xact_lock(730030,2);
 payload:=jsonb_build_object('actor',p_actor,'kind','reconcile','entries',p_entries);
 select * into op from pogo.resource_operations where operation_key=p_key;
 if found then if op.payload is distinct from payload then raise exception 'idempotency conflict';end if;return op.result;end if;
 if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) not between 1 and 20 then raise exception 'invalid reconciliation batch';end if;
 for e in select value from jsonb_array_elements(p_entries) loop
 if e->'evidence'->>'verifier' is distinct from p_actor or (e->'evidence'->>'source_type'='test') is distinct from (p_actor='99') then raise exception 'actor must verify reconciliation; 99 synthetic test only';end if;
 if p_actor='06' and not exists(select 1 from pogo_meta.project_config where is_current and config_key='resource_conventions' and
 (position('Ressourcenabgleich V2: regulärer Fachbetrieb freigegeben' in content)>0 or
 (position('Ressourcenabgleich V2: kontrollierter Fachpilot freigegeben' in content)>0 and exists(select 1 from pogo.resource_balances pb join pogo.resource_catalog pc on pc.id=pb.resource_id where pb.id=(e->>'balance_id')::uuid and pc.code in ('candy:whismur','candy:squirtle','candy:krabby','coins'))))) then raise exception 'resource reconciliation not released for this pool';end if;
 perform 1 from pogo.resource_balances where id=(e->>'balance_id')::uuid for update;
 end loop;
 preview:=pogo.preview_resource_reconciliation(p_entries);
 if preview->>'ready'<>'true' then raise exception 'reconciliation blocked: %',preview->'blockers';end if;
 insert into pogo.resource_operations(operation_key,actor,kind,payload) values(p_key,p_actor,'reconcile',payload) returning * into op;
 for x in select value from jsonb_array_elements(preview->'entries') loop
 select * into b from pogo.resource_balances where id=(x->>'balance_id')::uuid for update;
 if b.version<>(x->>'expected')::bigint then raise exception 'resource version conflict';end if;
 select value into e from jsonb_array_elements(p_entries) where (value->>'balance_id')::uuid=b.id;
 ev:=e->'evidence';prior:=to_jsonb(b);v:=b.version;hid:=gen_random_uuid();
 update pogo.resource_balances set quantity=(x->>'quantity')::bigint,basis_history_id=(x->>'basis_history_id')::uuid,basis_from=(x->>'basis_from')::timestamptz,basis_to=(x->>'basis_to')::timestamptz,
 effective_from=(x->>'effective_from')::timestamptz,effective_to=(x->>'effective_to')::timestamptz,needs_reconcile=(x->>'needs_reconcile')::boolean,pending_until=(x->>'pending_until')::timestamptz,pending_unknown=(x->>'pending_unknown')::boolean,version=v+1,updated_at=clock_timestamp() where id=b.id returning * into b;
 insert into pogo.resource_history(id,balance_id,operation_id,event_key,kind,amount,precision_code,source_type,source_ref,verification_status,verified_at,disposition,reason,discrepancy,before_data,after_data)
 values(hid,b.id,op.id,'reconcile:'||op.id::text,'reconciliation',b.quantity,'unknown',ev->>'source_type',ev->>'source_ref','verified',(ev->>'verified_at')::timestamptz,case when b.needs_reconcile then 'pending' else 'applied' end,ev->>'reason',(x->>'discrepancy')::bigint,prior,to_jsonb(b));
 outs:=outs||jsonb_build_array(x||jsonb_build_object('history_id',hid,'version',b.version));
 end loop;
 answer:=jsonb_build_object('operation_id',op.id,'entries',outs);
 update pogo.resource_operations set result=answer,completed_at=clock_timestamp() where id=op.id;
 return answer;
end $function$;

CREATE OR REPLACE FUNCTION pogo.preview_resource_reconciliation(p_entries jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare e jsonb; x jsonb; outs jsonb:='[]'; blockers jsonb:='[]'; seen uuid[]:='{}'; bid uuid; msg text; state text; cs jsonb; refs jsonb;
begin
 if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) not between 1 and 20 or octet_length(p_entries::text)>1000000 then raise exception 'invalid reconciliation batch';end if;
 for e in select value from jsonb_array_elements(p_entries) loop
 begin
 bid:=null;bid:=(e->>'balance_id')::uuid;
 if bid=any(seen) then raise exception 'duplicate balance in reconciliation batch';end if;
 seen:=array_append(seen,bid);
 x:=pogo.resource_reconcile_entry(e);outs:=outs||jsonb_build_array(x);
 exception when others then
 msg:=sqlerrm;state:=sqlstate;cs:=null;refs:='[]';
 if bid is not null then
 cs:=pogo.resource_reconcile_case(bid);
 select coalesce(jsonb_agg(jsonb_build_object('history_id',j.v->>'id','source_ref',j.v->>'source_ref','kind',j.v->>'kind','amount',j.v->'amount','verification',j.v->>'effective_verification_status','original_reason',j.v->>'reason','required_decision',case when j.v->>'effective_disposition'='duplicate' then 'retain or explicitly supersede duplicate resolution' when j.v->>'effective_verification_status'<>'verified' then 'attest original if selecting; otherwise document valid resolution' when j.v->>'precision_code'='unknown' then 'provide genuine bounds if used in ordering, or evidence-based duplicate/invalid resolution' else 'document resolution and relative order with original evidence' end)),'[]'::jsonb) into refs from jsonb_array_elements(cs->'pending') j(v)
 where position(j.v->>'id' in msg)>0 or (msg like 'unresolved original history IDs:%' and not exists(select 1 from jsonb_array_elements(case when jsonb_typeof(e->'coverage')='array' then e->'coverage' else '[]'::jsonb end) cov(v) where cov.v->>'history_id'=j.v->>'id'));
 end if;
 blockers:=blockers||jsonb_build_array(jsonb_build_object('balance_id',e->>'balance_id','current_version',cs->'balance'->'version','message',msg,'sqlstate',state,'references',refs));
 end;
 end loop;
 return jsonb_build_object('ready',jsonb_array_length(blockers)=0,'entries',outs,'blockers',blockers);
end $function$;

CREATE OR REPLACE FUNCTION pogo.planning_validate(p_kind text, d jsonb, e jsonb, p_actor text, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare x jsonb;y jsonb;z jsonb; snap jsonb; pd jsonb;refid uuid;rv bigint;st text;dm text;k text;seen text[]:=array[]::text[];pkeys text[]:=array[]::text[];t timestamptz;
begin
 if jsonb_typeof(d) is distinct from 'object' then raise exception 'planning document must be object';end if;
 perform pogo.research_validate_evidence(e,true);
 if e->>'verification_status'='conflicting' then raise exception 'resolve conflicting evidence before planning write';end if;
 st:=pogo.planning_string(d->'status');
 if p_kind='goal' then
 perform pogo.research_shape(d,array['title','purpose','horizon','priority','success_criterion','target_value','target_unit','due_at','due_precision','status','blockers','parent','notes','achievement_ref'],array['title','purpose','horizon','priority','success_criterion','status']);
 perform pogo.planning_string(d->'title');perform pogo.planning_string(d->'purpose');perform pogo.planning_string(d->'success_criterion');
 if d->>'horizon' not in ('short','medium','long','ongoing') or d->>'priority' not in ('low','normal','high','urgent') or d->>'horizon' is null or d->>'priority' is null or st not in ('proposed','active','paused','achieved','abandoned') then raise exception 'invalid goal fields';end if;
 if d->>'target_value' is not null then if jsonb_typeof(d->'target_value')<>'number' or (d->>'target_value')::numeric<0 then raise exception 'invalid target';end if;perform pogo.planning_string(d->'target_unit');end if;
 if st='achieved' then perform pogo.planning_string(d->'achievement_ref');if e->>'verification_status'<>'verified' then raise exception 'goal achievement requires evidence';end if;end if;
 if d->'parent' is not null then
 perform pogo.planning_ref(d->'parent','goal');
 if exists(with recursive path(id) as (select (d->'parent'->>'id')::uuid union select (r.document->'parent'->>'id')::uuid from path a join pogo.planning_objects o on o.id=a.id join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where r.document->'parent'->>'id' is not null) select 1 from path where id=p_id) then raise exception 'goal parent cycle';end if;
 end if;
 elsif p_kind='assessment' then
 perform pogo.research_shape(d,array['pokemon_id','pokemon_version','domain','context_key','context','method','source_ref','verdict','reason','uncertainty','status','valid_until','metrics','costs','notes'],array['pokemon_id','pokemon_version','domain','context_key','context','method','source_ref','verdict','reason','uncertainty','status']);
 dm:=pogo.planning_string(d->'domain');
 if dm not in ('collection','trade','pvp','pve','dyna','mega','rocket','research','event','resources') or st not in ('draft','current','superseded','withdrawn') or d->>'uncertainty' not in ('low','medium','high','unknown') or d->>'uncertainty' is null then raise exception 'invalid assessment fields';end if;
 if p_actor<>'99' and not ((p_actor='01' and dm in ('collection','trade')) or (p_actor='02' and dm='pvp') or (p_actor='03' and dm in ('pve','dyna','mega','rocket')) or (p_actor='04' and dm='research') or (p_actor='05' and dm='event') or (p_actor='06' and dm='resources') or p_actor='00') then raise exception 'assessment domain outside role';end if;
 foreach k in array array['context_key','method','source_ref','verdict','reason'] loop perform pogo.planning_string(d->k);end loop;
 perform pogo.research_shape(d->'context',array['format','target_species','target_form','build','scenario','opponent','role','eligibility','rule_version','meta_version','moves','notes','team_ref','machbarkeit'],array[]::text[]);
 for k,y in select key,value from jsonb_each(d->'context') loop
 if k='moves' then perform pogo.planning_strings(y);elsif y<>'null'::jsonb then perform pogo.planning_string(y);end if;
 end loop;
 if dm='pvp' and coalesce(d->'context'->>'eligibility','unknown') not in ('eligible','ineligible','conditional','unknown') then raise exception 'invalid PvP eligibility';end if;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'metrics')) loop
 perform pogo.research_shape(x,array['key','value','unit','method','source_ref','note'],array['key','value']);
 k:=pogo.planning_string(x->'key');if k=any(seen) then raise exception 'duplicate metric';end if;seen:=array_append(seen,k);
 if jsonb_typeof(x->'value') not in ('number','string','boolean','null') then raise exception 'invalid metric value';end if;
 if x->>'unit' is not null then perform pogo.planning_string(x->'unit');end if;
 if x->>'method' is not null then perform pogo.planning_string(x->'method');end if;
 end loop;
 snap:=pogo.planning_pokemon_snapshot(pogo.planning_string(d->'pokemon_id')::uuid,pogo.planning_version(d->'pokemon_version'));
 d:=d||jsonb_build_object('pokemon_id',(d->>'pokemon_id')::uuid,'basis',pogo.planning_pokemon_basis(snap,dm));
 elsif p_kind='decision' then
 perform pogo.research_shape(d,array['title','status','choice','reason','alternatives','goals','actions','assessments','selected_action','confirmation_ref','valid_until','notes'],array['title','status','choice','reason']);
 foreach k in array array['title','choice','reason'] loop perform pogo.planning_string(d->k);end loop;
 if st not in ('proposed','recommended','confirmed','rejected','superseded','revoked') then raise exception 'invalid decision status';end if;
 perform pogo.planning_strings(d->'alternatives');perform pogo.planning_links(d->'goals','goal');perform pogo.planning_links(d->'actions','action');perform pogo.planning_links(d->'assessments','assessment');
 if d->'selected_action' is not null then perform pogo.planning_ref(d->'selected_action','action');end if;
 if st='confirmed' then
 perform pogo.planning_string(d->'confirmation_ref');
 if e->>'verification_status'<>'verified' or (e->>'source_type' not in ('user','legacy_chat','screenshot') and not(p_actor='99' and e->>'source_type'='test')) then raise exception 'confirmed decision requires verified user evidence';end if;
 end if;
 elsif p_kind='action' then
 perform pogo.research_shape(d,array['title','action_type','quantity','unit','priority','status','pokemon','goals','assessments','research','costs','requires','alternative_group','blockers','approval','earliest_at','due_at','due_precision','event_ref','target_state','reason','notes'],array['title','action_type','quantity','unit','priority','status']);
 perform pogo.planning_string(d->'title');perform pogo.planning_string(d->'unit');
 if d->>'priority' not in ('low','normal','high','urgent') or d->>'priority' is null or st not in ('proposed','reviewed','ready','blocked','deferred','approved','rejected','cancelled','superseded') then raise exception 'invalid action status/priority';end if;
 if not pogo.research_integer(d->'quantity',1) then raise exception 'invalid action quantity';end if;
 if d->'target_state' is not null and jsonb_typeof(d->'target_state')<>'object' then raise exception 'target_state must be object';end if;
 if d->>'alternative_group' is not null then perform pogo.planning_string(d->'alternative_group');end if;
 perform pogo.planning_links(d->'goals','goal');perform pogo.planning_links(d->'assessments','assessment');perform pogo.planning_links(d->'requires','action');
 if exists(with recursive path(id) as (select (r->>'id')::uuid from jsonb_array_elements(pogo.planning_array(d->'requires')) r union select (r->>'id')::uuid from path a join pogo.planning_objects o on o.id=a.id join pogo.planning_revisions v on v.object_id=o.id and v.version=o.current_version cross join lateral jsonb_array_elements(pogo.planning_array(v.document->'requires')) r) select 1 from path where id=p_id) then raise exception 'action dependency cycle';end if;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'pokemon')) loop
 perform pogo.research_shape(x,array['id','version','role'],array['id','version']);refid:=pogo.planning_string(x->'id')::uuid;rv:=pogo.planning_version(x->'version');
 if refid::text=any(pkeys) then raise exception 'duplicate pokemon link';end if;pkeys:=array_append(pkeys,refid::text);
 snap:=pogo.planning_pokemon_snapshot(refid,rv);
 if x->>'role' is not null then perform pogo.planning_string(x->'role');end if;
 if st in ('ready','approved') then
 select to_jsonb(p) into y from pogo.pokemon p where id=refid;
 if y->>'status' is distinct from 'owned' or pogo.planning_pokemon_basis(snap,'action') is distinct from pogo.planning_pokemon_basis(y,'action') then raise exception 'pokemon reference needs recheck';end if;
 if d->>'action_type' in ('trade','transfer') and coalesce((y->>'collection_protected')::boolean,false) then raise exception 'protected pokemon';end if;
 end if;
 end loop;
 if st in ('ready','approved') and jsonb_array_length(pogo.planning_array(d->'blockers'))>0 then raise exception 'action has blockers';end if;
 if d->'approval' is not null then perform pogo.planning_ref(d->'approval','decision');end if;
 if st='approved' then
 pd:=pogo.planning_ref(d->'approval','decision');
 if pd->>'status' is distinct from 'confirmed' or pd->>'choice' is distinct from 'approve' or pd->'selected_action'->>'id' is distinct from p_id::text or not exists(select 1 from pogo.planning_objects o where o.id=(d->'approval'->>'id')::uuid and o.current_version=(d->'approval'->>'version')::bigint) or pogo.planning_time(pd->'valid_until')<=clock_timestamp() then raise exception 'current confirmed decision required';end if;
 y:=pogo.planning_ref(pd->'selected_action','action');
 if pogo.planning_material(y) is distinct from pogo.planning_material(d) then raise exception 'approval does not cover material action fields';end if;
 if d->>'alternative_group' is not null and exists(select 1 from pogo.planning_objects o join pogo.planning_revisions v on v.object_id=o.id and v.version=o.current_version where o.kind='action' and o.id<>p_id and v.document->>'status'='approved' and v.document->>'alternative_group'=d->>'alternative_group') then raise exception 'alternative already approved';end if;
 end if;
 if st in ('ready','approved') and (pogo.planning_time(d->'due_at')<=clock_timestamp()) then raise exception 'expired action';end if;
 elsif p_kind='execution' then
 perform pogo.research_shape(d,array['event_key','action_type','quantity','unit','status','action','pokemon','research','costs','reconcile_status','deviation_reason','correction_reason','notes'],array['event_key','action_type','quantity','unit','status','reconcile_status']);
 perform pogo.planning_string(d->'event_key');perform pogo.planning_string(d->'unit');
 if d->>'event_key'<>btrim(d->>'event_key') then raise exception 'event key must be canonical';end if;
 if d->>'reconcile_status'='reconciled' and jsonb_typeof(d->'costs') is distinct from 'array' then raise exception 'reconciled execution requires explicit cost list';end if;
 if st<>'confirmed' or not pogo.research_integer(d->'quantity',1) or d->>'reconcile_status' not in ('unknown','open','reconciled','needs_review') or d->>'reconcile_status' is null or e->>'verification_status'<>'verified' or e->>'source_type'='external' then raise exception 'execution requires verified actual evidence';end if;
 if d->'action' is not null then
 pd:=pogo.planning_ref(d->'action','action');
 if pd->>'action_type' is distinct from d->>'action_type' or pd->>'unit' is distinct from d->>'unit' then raise exception 'execution incompatible with action';end if;
 if (d->>'quantity')::bigint+(select coalesce(sum((v.document->>'quantity')::bigint),0) from pogo.planning_objects o join pogo.planning_revisions v on v.object_id=o.id and v.version=o.current_version where o.kind='execution' and o.id<>p_id and v.document->'action'->>'id'=d->'action'->>'id')>(pd->>'quantity')::bigint then perform pogo.planning_string(d->'deviation_reason');end if;
 end if;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'pokemon')) loop
 perform pogo.research_shape(x,array['id','before_version','after_version','role'],array['id']);refid:=pogo.planning_string(x->'id')::uuid;
 if not exists(select 1 from pogo.pokemon where id=refid) then raise exception 'unknown pokemon';end if;
 if refid::text=any(pkeys) then raise exception 'duplicate pokemon link';end if;pkeys:=array_append(pkeys,refid::text);
 if x->>'before_version' is not null then perform pogo.planning_pokemon_snapshot(refid,pogo.planning_version(x->'before_version'));end if;
 if x->>'after_version' is not null then perform pogo.planning_pokemon_snapshot(refid,pogo.planning_version(x->'after_version'));end if;
 if (x->>'after_version')::bigint<(x->>'before_version')::bigint then raise exception 'execution pokemon version regression';end if;
 end loop;
 else raise exception 'invalid planning kind';end if;
 if d->>'due_precision' is not null and (d->>'due_precision' not in ('instant','day','month','year','interval','unknown') or (d->>'due_precision'='unknown' and d->>'due_at' is not null)) then raise exception 'invalid deadline precision';end if;
 if p_kind in ('action','execution') and (d->>'action_type' is null or d->>'action_type' not in ('evolve','power_up','max_upgrade','max_unlock','change_move','trade','transfer','purify','buddy_change','convert_candy','catch','raid','collect','research_step','other')) then raise exception 'invalid action type';end if;
 foreach k in array array['due_at','valid_until','earliest_at'] loop perform pogo.planning_time(d->k);end loop;
 if pogo.planning_time(d->'earliest_at')>pogo.planning_time(d->'due_at') then raise exception 'invalid action window';end if;
 perform pogo.planning_strings(d->'blockers');
 seen:=array[]::text[];
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'research')) loop
 perform pogo.planning_research_link(x);k:=jsonb_build_array(x->>'instance_id',x->>'stage_key',x->>'task_key')::text;
 if k=any(seen) then raise exception 'duplicate research link';end if;seen:=array_append(seen,k);
 if p_kind='action' and x->>'status' not in ('expected','stale') then raise exception 'plan cannot assert actual progress';end if;
 end loop;
 seen:=array[]::text[];
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'costs')) loop
 perform pogo.planning_cost(x,case when p_kind='execution' then d->>'event_key' end);
 k:=jsonb_build_array(x->>'code',x->>'direction',x->>'period_start',x->>'period_end')::text;if k=any(seen) then raise exception 'duplicate resource pool position';end if;seen:=array_append(seen,k);
 if p_kind='execution' and d->>'reconcile_status'='reconciled' and (x->>'history_id' is null or not exists(select 1 from pogo.resource_history h join pogo.resource_balances b on b.id=h.balance_id where h.id=(x->>'history_id')::uuid and not b.needs_reconcile and h.kind='movement' and pogo.resource_effective_disposition(h.id) in ('applied','covered','historical'))) then raise exception 'resource reconciliation not established';end if;
 end loop;
 return d;
end $function$;

CREATE OR REPLACE FUNCTION pogo.planning_cost(j jsonb, p_event text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
 if not found or j->>'quality'<>'confirmed' or h.amount is distinct from (j->>'quantity')::bigint*sgn or h.operation_id::text is distinct from j->>'operation_id' or h.verification_status<>'verified' or pogo.resource_effective_disposition(h.id)='duplicate' then raise exception 'invalid execution ledger link';end if;
 elsif j->>'operation_id' is not null then raise exception 'operation requires history link';end if;
end $function$;

CREATE OR REPLACE FUNCTION pogo.get_resource_overview()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('catalog',to_jsonb(c),'balance',case when b.id is null then null else to_jsonb(b) end,'basis_evidence',case when h.id is null then null else jsonb_build_object('source_type',h.source_type,'source_ref',h.source_ref,'verification_status',h.verification_status,'verified_at',h.verified_at,'precision',h.precision_code) end,'balance_quality',case when b.quantity is null then 'unknown_base' when b.needs_reconcile then 'known_pending' else 'known_clean' end,'active_pending_count',case when b.needs_reconcile then (select count(*) from jsonb_array_elements(pogo.resource_reconcile_case(b.id)->'pending') j(v) where j.v->>'effective_disposition'='pending') else 0 end,'clarified_duplicate_count',case when b.needs_reconcile then (select count(*) from jsonb_array_elements(pogo.resource_reconcile_case(b.id)->'pending') j(v) where j.v->>'effective_disposition'='duplicate') else 0 end,'last_reconciliation_ref',(select x.id from pogo.resource_history x where x.balance_id=b.id and x.kind='reconciliation' order by (x.after_data->>'version')::bigint desc limit 1),'basis_attestation',pogo.resource_reconcile_prior(b.id,b.basis_history_id,'attestations'),'effective_basis_verification_status',case when h.id is null then null when pogo.resource_reconcile_prior(b.id,b.basis_history_id,'attestations') is not null then 'verified' else h.verification_status end,'current_period',case when not c.periodic then true when b.id is null then null else statement_timestamp()>=b.period_start and statement_timestamp()<b.period_end end) order by c.code,b.period_start desc),'[]'::jsonb)
 from pogo.resource_catalog c left join lateral (select * from pogo.resource_balances x where x.resource_id=c.id order by period_start desc limit 1) b on true left join pogo.resource_history h on h.id=b.basis_history_id;
$function$;
