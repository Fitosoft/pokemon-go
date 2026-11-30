create function pogo.planning_links(j jsonb,k text) returns void language plpgsql stable set search_path='' as $f$
declare r jsonb;
begin
 for r in select value from jsonb_array_elements(pogo.planning_array(j)) loop perform pogo.planning_ref(r,k);end loop;
 if exists(select 1 from jsonb_array_elements(pogo.planning_array(j)) r group by r->>'id' having count(*)>1) then raise exception 'duplicate planning reference';end if;
end $f$;
create function pogo.planning_strings(j jsonb) returns void language plpgsql immutable set search_path='' as $f$
declare r jsonb;begin for r in select value from jsonb_array_elements(pogo.planning_array(j)) loop perform pogo.planning_string(r);end loop;end $f$;
create function pogo.planning_material(d jsonb) returns jsonb language sql immutable set search_path='' as $f$
select d-array['status','approval','blockers','notes','reason','correction_reason']::text[]
$f$;
create function pogo.planning_validate(p_kind text,d jsonb,e jsonb,p_actor text,p_id uuid) returns jsonb language plpgsql set search_path='' as $f$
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
 d:=d||jsonb_build_object('basis',pogo.planning_pokemon_basis(snap,dm));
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
 if pd->>'status'<>'confirmed' or pd->'selected_action'->>'id' is distinct from p_id::text or not exists(select 1 from pogo.planning_objects o where o.id=(d->'approval'->>'id')::uuid and o.current_version=(d->'approval'->>'version')::bigint) or pogo.planning_time(pd->'valid_until')<=clock_timestamp() then raise exception 'current confirmed decision required';end if;
 y:=pogo.planning_ref(pd->'selected_action','action');
 if pogo.planning_material(y) is distinct from pogo.planning_material(d) then raise exception 'approval does not cover material action fields';end if;
 if d->>'alternative_group' is not null and exists(select 1 from pogo.planning_objects o join pogo.planning_revisions v on v.object_id=o.id and v.version=o.current_version where o.kind='action' and o.id<>p_id and v.document->>'status'='approved' and v.document->>'alternative_group'=d->>'alternative_group') then raise exception 'alternative already approved';end if;
 end if;
 if st in ('ready','approved') and (pogo.planning_time(d->'due_at')<=clock_timestamp()) then raise exception 'expired action';end if;
 elsif p_kind='execution' then
 perform pogo.research_shape(d,array['event_key','action_type','quantity','unit','status','action','pokemon','research','costs','reconcile_status','deviation_reason','correction_reason','notes'],array['event_key','action_type','quantity','unit','status','reconcile_status']);
 perform pogo.planning_string(d->'event_key');perform pogo.planning_string(d->'unit');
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
 if p_kind='execution' and d->>'reconcile_status'='reconciled' and (x->>'history_id' is null or not exists(select 1 from pogo.resource_history h join pogo.resource_balances b on b.id=h.balance_id where h.id=(x->>'history_id')::uuid and not b.needs_reconcile and h.disposition in ('applied','covered','historical'))) then raise exception 'resource reconciliation not established';end if;
 end loop;
 return d;
end $f$;
create function pogo.write_planning_object(p_key text,p_actor text,p_kind text,p_object_key text,p_expected bigint,p_document jsonb,p_evidence jsonb) returns jsonb language plpgsql set search_path='' as $f$
declare op pogo.planning_operations%rowtype;old pogo.planning_objects%rowtype;pr pogo.planning_revisions%rowtype;pl jsonb;d jsonb;answer jsonb;pid uuid;ident text;old_status text;new_status text;
begin
 if p_actor is null or p_actor not in ('00','01','02','03','04','05','06','99') or p_kind is null or p_kind not in ('goal','assessment','decision','action','execution') or p_object_key is null or p_object_key!~'^[a-z0-9][a-z0-9_:.\\-]*$' or nullif(btrim(p_key),'') is null or p_expected is null or p_expected<0 then raise exception 'invalid planning write request';end if;
 if not exists(select 1 from pogo_meta.project_chats where chat_id=p_actor and is_current and status<>'retired') then raise exception 'unregistered planning role';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released')) or (p_actor<>'99' and not exists(select 1 from pogo_meta.project_config where config_key='planning_conventions' and is_current)) then raise exception 'planning writes not released';end if;
 if p_kind='goal' and p_actor not in ('00','99') then raise exception 'strategic goals reserved for 00';end if;
 if p_actor='99' and p_evidence->>'source_type' is distinct from 'test' then raise exception '99 writes only technical test data';end if;
 perform pg_advisory_xact_lock(730030,5);
 pl:=jsonb_build_object('actor',p_actor,'kind',p_kind,'object_key',p_object_key,'expected',p_expected,'document',p_document,'evidence',p_evidence);
 select * into op from pogo.planning_operations where operation_key=p_key;
 if found then if op.payload is distinct from pl then raise exception 'planning idempotency conflict';end if;return op.result;end if;
 select * into old from pogo.planning_objects where kind=p_kind and object_key=p_object_key for update;
 if coalesce(old.current_version,0)<>p_expected then raise exception 'planning revision conflict';end if;
 if old.id is not null and old.owner_role<>p_actor then raise exception 'planning owner mismatch';end if;
 pid:=coalesce(old.id,gen_random_uuid());d:=pogo.planning_validate(p_kind,p_document,p_evidence,p_actor,pid);
 ident:=case p_kind when 'assessment' then jsonb_build_array(d->>'pokemon_id',d->>'domain',d->>'context_key')::text when 'execution' then d->>'event_key' else p_object_key end;
 if old.id is not null then
 if old.identity_key<>ident then raise exception 'planning identity immutable';end if;
 select * into pr from pogo.planning_revisions where object_id=old.id and version=old.current_version;
 old_status:=pr.document->>'status';new_status:=d->>'status';
 if p_kind='execution' and pr.document is distinct from d then perform pogo.planning_string(d->'correction_reason');end if;
 if (old_status in ('achieved','abandoned','withdrawn','superseded','revoked','cancelled','rejected') and new_status<>old_status) then raise exception 'terminal status cannot be reopened; use new object';end if;
 end if;
 insert into pogo.planning_operations(operation_key,actor,payload) values(p_key,p_actor,pl) returning * into op;
 if old.id is null then insert into pogo.planning_objects(id,kind,object_key,identity_key,owner_role,current_version) values(pid,p_kind,p_object_key,ident,p_actor,1);
 else update pogo.planning_objects set current_version=p_expected+1 where id=pid;end if;
 insert into pogo.planning_revisions(object_id,kind,version,document,evidence,actor,operation_id) values(pid,p_kind,p_expected+1,d,p_evidence,p_actor,op.id);
 answer:=jsonb_build_object('object_id',pid,'kind',p_kind,'version',p_expected+1,'operation_id',op.id);
 update pogo.planning_operations set result=answer,completed_at=clock_timestamp() where id=op.id;return answer;
end $f$;
revoke all on function pogo.planning_links(jsonb,text),pogo.planning_strings(jsonb),pogo.planning_material(jsonb),pogo.planning_validate(text,jsonb,jsonb,text,uuid),pogo.write_planning_object(text,text,text,text,bigint,jsonb,jsonb) from public,anon,authenticated,service_role,pogo_reader;
