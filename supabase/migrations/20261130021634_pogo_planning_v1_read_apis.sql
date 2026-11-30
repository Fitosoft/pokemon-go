create function pogo.planning_execution_total(p_action_id uuid) returns bigint language sql stable set search_path='' as $f$
select coalesce(sum((r.document->>'quantity')::bigint),0)::bigint from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where o.kind='execution' and r.document->>'status'='confirmed' and (r.document->'action'->>'id')::uuid=p_action_id
$f$;
create function pogo.planning_cost_state(j jsonb) returns jsonb language plpgsql stable set search_path='' as $f$
declare c pogo.resource_catalog%rowtype;b pogo.resource_balances%rowtype;avail bigint;need bigint;quality text;
begin
 select * into c from pogo.resource_catalog where code=j->>'code';
 if not found then return jsonb_build_object('quality','unknown_catalog','shortfall',null);end if;
 select * into b from pogo.resource_balances where resource_id=c.id and period_start=case when c.periodic then pogo.planning_time(j->'period_start') else '-infinity'::timestamptz end and (not c.periodic or period_end=pogo.planning_time(j->'period_end'));
 need:=(j->>'quantity')::bigint;
 quality:=case when b.id is null or b.quantity is null then 'unknown' when b.needs_reconcile then 'needs_reconcile' when j->>'balance_id' is null then 'unreviewed_balance' when (j->>'balance_id')::uuid<>b.id or (j->>'balance_version')::bigint<>b.version then 'changed_balance' else 'reviewed_balance' end;
 avail:=case when quality='reviewed_balance' then b.quantity end;
 return jsonb_build_object('code',c.code,'direction',j->>'direction','planned_quantity',need,'cost_quality',j->>'quality','balance_id',b.id,'balance_version',b.version,'observed_quantity',b.quantity,'basis_from',b.basis_from,'basis_to',b.basis_to,'needs_reconcile',b.needs_reconcile,'quality',quality,'shortfall',case when j->>'direction'='consume' and avail is not null and need is not null then greatest(need-avail,0) end);
end $f$;
create function pogo.planning_assessment_state(d jsonb) returns jsonb language plpgsql stable set search_path='' as $f$
declare s jsonb; reasons text[]:=array[]::text[];
begin
 select to_jsonb(p) into s from pogo.pokemon p where id=(d->>'pokemon_id')::uuid;
 if s is null or pogo.planning_pokemon_basis(s,d->>'domain') is distinct from d->'basis' then reasons:=array_append(reasons,'pokemon_basis_changed');end if;
 if pogo.planning_time(d->'valid_until')<=statement_timestamp() then reasons:=array_append(reasons,'validity_expired');end if;
 if d->>'status'<>'current' then reasons:=array_append(reasons,'assessment_not_current');end if;
 return jsonb_build_object('needs_review',cardinality(reasons)>0,'reasons',to_jsonb(reasons),'current_pokemon_version',s->'version');
end $f$;
create function pogo.planning_action_state(p_id uuid,d jsonb) returns jsonb language plpgsql stable set search_path='' as $f$
declare x jsonb;y jsonb;z jsonb;reasons text[]:=array[]::text[];blocked text[]:=array[]::text[];actual bigint;planned bigint;st text;review_state text;
begin
 actual:=pogo.planning_execution_total(p_id);planned:=(d->>'quantity')::bigint;st:=d->>'status';
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'pokemon')) loop
 select to_jsonb(p) into y from pogo.pokemon p where id=(x->>'id')::uuid;
 z:=pogo.planning_pokemon_snapshot((x->>'id')::uuid,(x->>'version')::bigint);
 if y->>'status' is distinct from 'owned' then blocked:=array_append(blocked,'pokemon_not_owned:'||(x->>'id'));end if;
 if pogo.planning_pokemon_basis(z,'action') is distinct from pogo.planning_pokemon_basis(y,'action') then reasons:=array_append(reasons,'pokemon_basis_changed:'||(x->>'id'));end if;
 if d->>'action_type' in ('trade','transfer') and coalesce((y->>'collection_protected')::boolean,false) then blocked:=array_append(blocked,'protected_pokemon:'||(x->>'id'));end if;
 end loop;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'assessments')) loop
 select r.document into y from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where o.id=(x->>'id')::uuid and o.current_version=(x->>'version')::bigint;
 if y is null or coalesce((pogo.planning_assessment_state(y)->>'needs_review')::boolean,true) then reasons:=array_append(reasons,'assessment_changed:'||(x->>'id'));end if;
 end loop;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'requires')) loop
 select r.document into y from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where o.id=(x->>'id')::uuid;
 if not exists(select 1 from pogo.planning_objects o where o.id=(x->>'id')::uuid and o.current_version=(x->>'version')::bigint) then reasons:=array_append(reasons,'dependency_revision_changed:'||(x->>'id'));end if;
 if pogo.planning_execution_total((x->>'id')::uuid)<(y->>'quantity')::bigint then blocked:=array_append(blocked,'dependency_not_executed:'||(x->>'id'));end if;
 end loop;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'research')) loop
 if not exists(select 1 from pogo.research_instances i where i.id=(x->>'instance_id')::uuid and i.version=(x->>'instance_version')::bigint and i.basis_observation_id=(x->>'basis_observation_id')::uuid) then reasons:=array_append(reasons,'research_basis_changed:'||(x->>'instance_id'));end if;
 end loop;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'costs')) loop
 y:=pogo.planning_cost_state(x);
 if y->>'quality'<>'reviewed_balance' or x->>'quality'='unknown' then reasons:=array_append(reasons,'cost_or_balance_review:'||(x->>'code'));end if;
 if (y->>'shortfall')::bigint>0 then blocked:=array_append(blocked,'resource_shortfall:'||(x->>'code'));end if;
 end loop;
 if st='approved' then
 select r.document into y from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where o.id=(d->'approval'->>'id')::uuid and o.current_version=(d->'approval'->>'version')::bigint;
 if y is null or y->>'status'<>'confirmed' or pogo.planning_time(y->'valid_until')<=statement_timestamp() then reasons:=array_append(reasons,'approval_changed_or_expired');end if;
 end if;
 if pogo.planning_time(d->'due_at')<=statement_timestamp() then blocked:=array_append(blocked,'action_expired');end if;
 if pogo.planning_time(d->'earliest_at')>statement_timestamp() then blocked:=array_append(blocked,'not_yet_due');end if;
 for x in select value from jsonb_array_elements(pogo.planning_array(d->'blockers')) loop blocked:=array_append(blocked,x#>>'{}');end loop;
 review_state:=case when actual>=planned then 'executed' when st in ('rejected','cancelled','superseded') then 'closed' when cardinality(blocked)>0 then 'blocked' when cardinality(reasons)>0 then 'needs_review' when st='approved' then 'approved' when st='ready' then 'ready' else 'planned' end;
 return jsonb_build_object('execution_status',case when actual>=planned then 'executed' when actual>0 then 'partial' else 'not_started' end,'confirmed_quantity',actual,'planned_quantity',planned,'readiness',review_state,'needs_review',cardinality(reasons)>0,'review_reasons',to_jsonb(reasons),'blockers',to_jsonb(blocked));
end $f$;
create function pogo.get_planning_overview(p_kind text default null,p_status text default null) returns jsonb language sql stable set search_path='' as $f$
select coalesce(jsonb_agg(jsonb_build_object('object_id',o.id,'kind',o.kind,'object_key',o.object_key,'owner_role',o.owner_role,'version',r.version,'document',r.document,'evidence',r.evidence,'recorded_at',r.created_at,'derived',case o.kind when 'assessment' then pogo.planning_assessment_state(r.document) when 'action' then pogo.planning_action_state(o.id,r.document) else '{}'::jsonb end) order by o.kind,r.created_at desc,o.id),'[]'::jsonb)
from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version where (p_kind is null or o.kind=p_kind) and (p_status is null or r.document->>'status'=p_status)
$f$;
create function pogo.get_pokemon_assessments(p_pokemon_id uuid,p_domain text default null) returns jsonb language sql stable set search_path='' as $f$
select coalesce(jsonb_agg(x order by x->>'recorded_at' desc),'[]'::jsonb) from jsonb_array_elements(pogo.get_planning_overview('assessment',null)) x where (x->'document'->>'pokemon_id')::uuid=p_pokemon_id and (p_domain is null or x->'document'->>'domain'=p_domain)
$f$;
create function pogo.get_action_requirements(p_action_id uuid default null) returns jsonb language sql stable set search_path='' as $f$
select coalesce(jsonb_agg(jsonb_build_object('action_id',o.id,'action_version',r.version,'action_key',o.object_key,'alternative_group',r.document->>'alternative_group','cost',j,'live',pogo.planning_cost_state(j)) order by o.id,j->>'code'),'[]'::jsonb)
from pogo.planning_objects o join pogo.planning_revisions r on r.object_id=o.id and r.version=o.current_version cross join lateral jsonb_array_elements(pogo.planning_array(r.document->'costs')) j where o.kind='action' and (p_action_id is null or o.id=p_action_id) and (p_action_id is not null or r.document->>'status' not in ('rejected','cancelled','superseded'))
$f$;
revoke all on function pogo.planning_execution_total(uuid),pogo.planning_cost_state(jsonb),pogo.planning_assessment_state(jsonb),pogo.planning_action_state(uuid,jsonb),pogo.get_planning_overview(text,text),pogo.get_pokemon_assessments(uuid,text),pogo.get_action_requirements(uuid) from public,anon,authenticated,service_role,pogo_reader;
