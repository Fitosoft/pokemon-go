CREATE OR REPLACE FUNCTION pogo.guard_resource_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare ctx text;
begin
 get diagnostics ctx=PG_CONTEXT;
 if TG_OP in ('DELETE','TRUNCATE') or (TG_TABLE_NAME in ('resource_catalog','resource_history') and TG_OP<>'INSERT') or not exists(select 1 from regexp_split_to_table(ctx,chr(10)) line where line ~ '^PL/pgSQL function (pogo\.)?(publish_resource_catalog|write_resource_batch|reconcile_resource_batch)\(text,text,jsonb\) line [0-9]+ at SQL statement$') then raise exception using errcode='P0301',message='direct resource write blocked';end if;
 return null;
end $function$;

alter table pogo.resource_operations drop constraint resource_operations_kind_check, add constraint resource_operations_kind_check check(kind in ('catalog','batch','reconcile'));
alter table pogo.resource_history alter column amount drop not null, drop constraint resource_history_kind_check, drop constraint resource_history_check,
 add constraint resource_history_kind_check check(kind in ('snapshot','movement','reconciliation')),
 add constraint resource_history_check check(
 (kind='snapshot' and amount is not null and amount>=0) or
 (kind='movement' and amount is not null and amount<>0 and verification_status='verified') or
 (kind='reconciliation' and verification_status='verified' and precision_code='unknown' and
 ((amount is not null and amount>=0 and amount is not distinct from (after_data->>'quantity')::bigint) or
 (amount is null and after_data->>'quantity' is null and disposition='pending' and after_data->>'needs_reconcile'='true'))
 and ((disposition='applied' and amount is not null and after_data->>'needs_reconcile'='false') or
 (disposition='pending' and after_data->>'needs_reconcile'='true' and discrepancy is null and
 (before_data-array['version','updated_at'])=(after_data-array['version','updated_at'])))));

create function pogo.resource_reconcile_prior(p_balance uuid,p_history uuid,p_section text) returns jsonb
language sql stable security invoker set search_path='' as $f$
 select j.v||jsonb_build_object('audit_id',h.id) from pogo.resource_history h
 join pogo.resource_operations o on o.id=h.operation_id
 cross join lateral jsonb_array_elements(o.result->'entries') ent(v)
 cross join lateral jsonb_array_elements(coalesce(ent.v->p_section,'[]'::jsonb)) j(v)
 where h.balance_id=p_balance and h.kind='reconciliation' and ent.v->>'balance_id'=p_balance::text
 and j.v->>'history_id'=p_history::text
 order by (h.after_data->>'version')::bigint desc limit 1
$f$;

create function pogo.resource_reconcile_case(p_id uuid) returns jsonb
language sql stable security invoker set search_path='' as $f$
 select jsonb_build_object('catalog',to_jsonb(c),'balance',to_jsonb(b),'clean_version',coalesce(k.v,0),
 'pending',coalesce((select jsonb_agg(to_jsonb(h)||jsonb_build_object('attestation',a.att,'prior_decision',a.dec,
 'effective_verification_status',case when a.att is not null then 'verified' else h.verification_status end,
 'effective_disposition',case when a.dec->>'resolution'='duplicate' then 'duplicate' else 'pending' end) order by (h.after_data->>'version')::bigint)
 from pogo.resource_history h cross join lateral (select pogo.resource_reconcile_prior(b.id,h.id,'attestations') att,pogo.resource_reconcile_prior(b.id,h.id,'decisions') dec) a
 where h.balance_id=b.id and h.kind in ('snapshot','movement') and h.disposition='pending' and (h.after_data->>'version')::bigint>coalesce(k.v,0)),'[]'::jsonb),
 'state_movement_ids',coalesce((select jsonb_agg(z.id order by z.id) from (
 select h.id from pogo.resource_history h where h.balance_id=b.id and h.kind='movement' and h.disposition='applied' and (h.after_data->>'version')::bigint>=s.v
 union select (j.v->>'history_id')::uuid from pogo.resource_history h join pogo.resource_operations o on o.id=h.operation_id
 cross join lateral jsonb_array_elements(o.result->'entries') ent(v)
 cross join lateral jsonb_array_elements(ent.v->'decisions') j(v)
 where h.balance_id=b.id and h.kind='reconciliation' and (h.after_data->>'version')::bigint>=s.v and ent.v->>'balance_id'=b.id::text and j.v->>'resolution'='apply_movement') z),'[]'::jsonb),
 'last_reconciliation_ref',(select h.id from pogo.resource_history h where h.balance_id=b.id and h.kind='reconciliation' order by (h.after_data->>'version')::bigint desc limit 1))
 from pogo.resource_balances b join pogo.resource_catalog c on c.id=b.resource_id
 left join lateral (select max((h.after_data->>'version')::bigint) v from pogo.resource_history h where h.balance_id=b.id and h.after_data->>'needs_reconcile'='false') k on true
 left join lateral (select max((h.after_data->>'version')::bigint) v from pogo.resource_history h where h.balance_id=b.id and h.after_data->>'basis_history_id'=b.basis_history_id::text and (h.before_data->>'basis_history_id') is distinct from b.basis_history_id::text) s on true
 where b.id=p_id
$f$;

create function pogo.get_resource_reconciliation_cases(p_code text default null) returns jsonb
language sql stable security invoker set search_path='' as $f$
 select coalesce(jsonb_agg(pogo.resource_reconcile_case(b.id) order by c.code,b.period_start),'[]'::jsonb)
 from pogo.resource_balances b join pogo.resource_catalog c on c.id=b.resource_id
 where b.needs_reconcile and (p_code is null or c.code=p_code)
$f$;

create function pogo.resource_reconcile_evidence(j jsonb,p_test boolean) returns timestamptz
language plpgsql stable security invoker set search_path='' as $f$
declare vt timestamptz;
begin
 if jsonb_typeof(j) is distinct from 'object' or not(j ?& array['source_type','source_ref','verifier','verified_at','reason']) then raise exception 'missing reconciliation evidence';end if;
 perform pogo.planning_string(j->'source_ref');perform pogo.planning_string(j->'reason');perform pogo.planning_string(j->'verifier');
 if j->>'source_type' is null or j->>'source_type' not in ('user','screenshot','scanner','legacy_chat','other','test') or (j->>'source_type'='test') is distinct from p_test or
 (p_test and j->>'verifier'<>'99') or (not p_test and j->>'verifier' not in ('00','01','02','03','04','05','06')) then raise exception 'invalid reconciliation evidence source or verifier';end if;
 vt:=pogo.planning_time(j->'verified_at');
 if vt is null or vt>statement_timestamp() then raise exception 'invalid reconciliation verification time';end if;
 return vt;
end $f$;

create function pogo.resource_reconcile_bounds(h pogo.resource_history,a jsonb,d jsonb,b pogo.resource_balances) returns timestamptz[]
language plpgsql stable security invoker set search_path='' as $f$
declare lo timestamptz; hi timestamptz; vt timestamptz;
begin
 vt:=coalesce(pogo.planning_time(a->'verified_at'),h.verified_at);
 lo:=h.observed_from;hi:=least(h.observed_to,h.recorded_at,vt);
 if h.observed_from is null then hi:=null;end if;
 if d is not null then
 lo:=pogo.planning_time(d->'observed_from');hi:=pogo.planning_time(d->'observed_to');
 if lo is null or hi is null or lo>=hi or hi>h.recorded_at or (vt is not null and hi>vt) or
 (h.observed_from is not null and (lo<h.observed_from or hi>h.observed_to)) then raise exception 'invalid derived bounds for history %',h.id;end if;
 end if;
 if lo is null or hi is null or lo>hi or not isfinite(lo) or not isfinite(hi) or hi>statement_timestamp() or
 (b.period_end is not null and (lo<b.period_start or lo>=b.period_end or hi>b.period_end or (lo=hi and hi=b.period_end))) then raise exception 'missing or inconsistent time bounds for history %',h.id;end if;
 return array[lo,hi];
end $f$;

create function pogo.resource_reconcile_entry(e jsonb) returns jsonb
language plpgsql stable security invoker set search_path='' as $f$
declare b pogo.resource_balances%rowtype;c pogo.resource_catalog%rowtype;h pogo.resource_history%rowtype;target pogo.resource_history%rowtype;
 cs jsonb; ev jsonb; x jsonb; prior jsonb; target_dec jsonb;
 m text; res text; hid uuid; sid uuid; refid uuid; active uuid[]; cov_seen uuid[]:='{}'; att_seen uuid[]:='{}'; bounds_seen uuid[]:='{}'; apply_seen uuid[]:='{}'; apply_expected uuid[]:='{}';
 atts jsonb:='{}'; bounds jsonb:='{}'; decisions jsonb:='{}'; new_atts jsonb; cov jsonb; moves jsonb; deriv jsonb; t timestamptz[];
 base_lo timestamptz; base_hi timestamptz; effective_lo timestamptz; effective_hi timestamptz; min_base_lo timestamptz; qty numeric; test boolean; vt timestamptz; state_proof jsonb; expected_order text;
begin
 perform pogo.research_shape(e,array['balance_id','expected','mode','evidence','snapshot_history_id','coverage','apply_movement_ids','attestations','derived_bounds','state_coverage'],array['balance_id','expected','mode','evidence']);
 if not pogo.research_integer(e->'expected',1) then raise exception 'invalid expected balance version';end if;
 hid:=pogo.planning_string(e->'balance_id')::uuid;
 select * into b from pogo.resource_balances where id=hid;
 if not found or b.version<>(e->>'expected')::bigint then raise exception 'resource version conflict for balance %',hid;end if;
 if not b.needs_reconcile then raise exception 'balance % has no open reconciliation',hid;end if;
 select * into c from pogo.resource_catalog where id=b.resource_id;
 m:=e->>'mode';if m is null or m not in ('select_snapshot','apply_ordered_movements','clarify_evidence') then raise exception 'invalid reconciliation mode';end if;
 ev:=e->'evidence';perform pogo.research_shape(ev,array['source_type','source_ref','verifier','verified_at','reason'],array['source_type','source_ref','verifier','verified_at','reason']);
 test:=coalesce(ev->>'source_type'='test',false);vt:=pogo.resource_reconcile_evidence(ev,test);
 if test and left(c.code,15)<>'test_reconcile_' then raise exception 'test evidence restricted to synthetic resource pools';end if;
 cs:=pogo.resource_reconcile_case(b.id);
 active:=array(select (j.v->>'id')::uuid from jsonb_array_elements(cs->'pending') j(v));
 if cardinality(active)=0 then raise exception 'no active original history for balance %',b.id;end if;
 cov:=coalesce(e->'coverage','[]');new_atts:=coalesce(e->'attestations','[]');moves:=coalesce(e->'apply_movement_ids','[]');deriv:=coalesce(e->'derived_bounds','[]');
 if exists(select 1 from unnest(array[cov,new_atts,moves,deriv]) j where jsonb_typeof(j)<>'array') then raise exception 'reconciliation lists must be arrays';end if;
 if jsonb_array_length(cov)>1000 or jsonb_array_length(new_atts)>1000 or jsonb_array_length(moves)>1000 or jsonb_array_length(deriv)>1000 then raise exception 'reconciliation list too large';end if;
 if m='clarify_evidence' and (e?'snapshot_history_id' or e?'state_coverage' or jsonb_array_length(moves)>0 or jsonb_array_length(deriv)>0 or jsonb_array_length(cov)+jsonb_array_length(new_atts)=0) then raise exception 'clarification may only attest or document duplicates';end if;
 if m='apply_ordered_movements' and (e?'snapshot_history_id' or e?'state_coverage' or b.quantity is null) then raise exception 'ordered movements require current known base, not another snapshot';end if;
 for x in select value from jsonb_array_elements(cs->'pending') loop
 if x->>'attestation' is not null then atts:=atts||jsonb_build_object(x->>'id',x->'attestation');end if;
 end loop;
 for x in select value from jsonb_array_elements(new_atts) loop
 perform pogo.research_shape(x,array['history_id','amount','source_type','source_ref','verifier','verified_at','reason','supersedes'],array['history_id','amount','source_type','source_ref','verifier','verified_at','reason']);
 hid:=pogo.planning_string(x->'history_id')::uuid;
 if not(hid=any(active)) or hid=any(att_seen) then raise exception 'invalid or duplicate attestation history %',hid;end if;
 att_seen:=array_append(att_seen,hid);
 select * into h from pogo.resource_history where id=hid;
 if h.kind<>'snapshot' or h.verification_status='verified' or not pogo.research_integer(x->'amount',0) or h.amount is distinct from (x->>'amount')::bigint then raise exception 'attestation must reference exact nonverified snapshot %',hid;end if;
 vt:=pogo.resource_reconcile_evidence(x,test);
 if vt<h.observed_from then raise exception 'attestation precedes observation %',hid;end if;
 prior:=atts->(hid::text);
 if (prior is null and x?'supersedes') or (prior is not null and x->>'supersedes' is distinct from prior->>'audit_id') then raise exception 'attestation already exists; explicit supersession required %',hid;end if;
 atts:=atts||jsonb_build_object(hid::text,x);
 end loop;
 for x in select value from jsonb_array_elements(deriv) loop
 perform pogo.research_shape(x,array['history_id','observed_from','observed_to','source_type','source_ref','verifier','verified_at','reason'],array['history_id','observed_from','observed_to','source_type','source_ref','verifier','verified_at','reason']);
 hid:=pogo.planning_string(x->'history_id')::uuid;
 if not(hid=any(active)) or hid=any(bounds_seen) then raise exception 'invalid or duplicate derived bounds history %',hid;end if;
 bounds_seen:=array_append(bounds_seen,hid);
 vt:=pogo.resource_reconcile_evidence(x,test);
 select * into h from pogo.resource_history where id=hid;
 t:=pogo.resource_reconcile_bounds(h,atts->(hid::text),x,b);
 if t[2]>vt then raise exception 'bounds exceed verification time %',hid;end if;
 bounds:=bounds||jsonb_build_object(hid::text,x);
 end loop;
 for x in select value from jsonb_array_elements(cov) loop
 perform pogo.research_shape(x,array['history_id','resolution','source_type','source_ref','verifier','verified_at','reason','order','duplicate_reference','identity_ref','supersedes'],array['history_id','resolution','source_type','source_ref','verifier','verified_at','reason','order']);
 hid:=pogo.planning_string(x->'history_id')::uuid;res:=x->>'resolution';
 if not(hid=any(active)) or hid=any(cov_seen) then raise exception 'decision history not active or repeated %',hid;end if;
 cov_seen:=array_append(cov_seen,hid);
 perform pogo.resource_reconcile_evidence(x,test);
 select * into h from pogo.resource_history where id=hid;
 prior:=pogo.resource_reconcile_prior(b.id,hid,'decisions');
 if prior->>'resolution'='duplicate' then
 if res='duplicate' and x->>'duplicate_reference'=prior->>'duplicate_reference' then
 if m='clarify_evidence' then raise exception 'duplicate already clarified %',hid;end if;
 elsif x->>'supersedes' is distinct from prior->>'audit_id' then raise exception 'prior duplicate requires explicit supersession %',hid;end if;
 elsif x?'supersedes' then raise exception 'no prior duplicate decision to supersede %',hid;end if;
 if m='clarify_evidence' and res is distinct from 'duplicate' then raise exception 'partial clarification cannot resolve balance %',hid;end if;
 if res='duplicate' then
 if x->>'order' is distinct from 'same_event' then raise exception 'duplicate requires same_event proof %',hid;end if;
 refid:=pogo.planning_string(x->'duplicate_reference')::uuid;
 perform pogo.planning_string(x->'identity_ref');
 select * into target from pogo.resource_history where id=refid and balance_id=b.id;
 if not found or refid=hid or target.kind<>h.kind or target.amount is distinct from h.amount or target.pokemon_id is distinct from h.pokemon_id or
 (target.observed_from is not null and h.observed_from is not null and (target.observed_to<h.observed_from or h.observed_to<target.observed_from)) then raise exception 'duplicate identity inconsistent % -> %',hid,refid;end if;
 if target.verification_status<>'verified' and (atts->(refid::text)) is null and pogo.resource_reconcile_prior(b.id,refid,'attestations') is null then raise exception 'duplicate canonical evidence not verified %',refid;end if;
 elsif res='selected' then
 if m<>'select_snapshot' or h.kind<>'snapshot' or x->>'order' is distinct from 'selected' or hid::text is distinct from e->>'snapshot_history_id' then raise exception 'invalid selected snapshot %',hid;end if;
 elsif res in ('superseded_snapshot','invalid_snapshot') then
 expected_order:=case when res='invalid_snapshot' then 'invalid' else 'before_or_at' end;
 if h.kind<>'snapshot' or x->>'order' is distinct from expected_order then raise exception 'invalid snapshot resolution %',hid;end if;
 elsif res='covered_movement' then
 if h.kind<>'movement' or x->>'order' is distinct from 'before_or_at' then raise exception 'invalid movement coverage %',hid;end if;
 elsif res='apply_movement' then
 if h.kind<>'movement' or x->>'order' is distinct from 'after' then raise exception 'invalid movement application %',hid;end if;
 apply_expected:=array_append(apply_expected,hid);
 else raise exception 'unknown resolution for history %',hid;end if;
 if res<>'duplicate' and (x?'duplicate_reference' or x?'identity_ref') then raise exception 'unexpected duplicate fields %',hid;end if;
 decisions:=decisions||jsonb_build_object(hid::text,x);
 end loop;
 foreach hid in array active loop
 x:=coalesce(decisions->(hid::text),pogo.resource_reconcile_prior(b.id,hid,'decisions'));
 if x->>'resolution'='duplicate' then
 refid:=(x->>'duplicate_reference')::uuid;
 target_dec:=coalesce(decisions->(refid::text),pogo.resource_reconcile_prior(b.id,refid,'decisions'));
 if target_dec->>'resolution' in ('duplicate','invalid_snapshot') then raise exception 'duplicate target cannot be duplicate or invalid %',refid;end if;
 end if;
 end loop;
 if m='clarify_evidence' then
 return jsonb_build_object('balance_id',b.id,'code',c.code,'expected',b.version,'mode',m,'quantity',b.quantity,'basis_history_id',b.basis_history_id,
 'basis_from',b.basis_from,'basis_to',b.basis_to,'effective_from',b.effective_from,'effective_to',b.effective_to,'needs_reconcile',true,'pending_until',b.pending_until,'pending_unknown',b.pending_unknown,'attestations',new_atts,'decisions',cov,'discrepancy',null);
 end if;
 if cardinality(cov_seen)<>cardinality(active) then raise exception 'unresolved original history IDs: %',array(select unnest(active) except select unnest(cov_seen));end if;
 if m='select_snapshot' then
 sid:=pogo.planning_string(e->'snapshot_history_id')::uuid;
 if not(sid=any(active)) or decisions->(sid::text)->>'resolution' is distinct from 'selected' then raise exception 'selected snapshot not active %',sid;end if;
 select * into h from pogo.resource_history where id=sid;
 if h.kind<>'snapshot' or (h.verification_status<>'verified' and atts->(sid::text) is null) then raise exception 'selected snapshot requires verified evidence %',sid;end if;
 t:=pogo.resource_reconcile_bounds(h,atts->(sid::text),bounds->(sid::text),b);
 base_lo:=t[1];base_hi:=t[2];qty:=h.amount;
 if b.quantity is not null then
 if base_hi<b.effective_from then raise exception 'selected snapshot contradicts current effective state %',sid;end if;
 if base_lo<=b.effective_to or e?'state_coverage' then
 state_proof:=e->'state_coverage';perform pogo.research_shape(state_proof,array['basis_history_id','state_movement_ids','order','source_type','source_ref','verifier','verified_at','reason'],array['basis_history_id','state_movement_ids','order','source_type','source_ref','verifier','verified_at','reason']);
 if state_proof->>'basis_history_id' is distinct from b.basis_history_id::text or state_proof->>'order' is distinct from 'after_or_at' or jsonb_typeof(state_proof->'state_movement_ids') is distinct from 'array' or
 (select coalesce(jsonb_agg(j.v order by j.v),'[]') from jsonb_array_elements(state_proof->'state_movement_ids') j(v)) is distinct from (cs->'state_movement_ids') then raise exception 'selected snapshot needs proof covering current basis and all applied movements';end if;
 perform pogo.resource_reconcile_evidence(state_proof,test);
 base_lo:=greatest(base_lo,b.effective_from);
 end if;
 elsif e?'state_coverage' then raise exception 'unexpected prior state proof';end if;
 effective_lo:=base_lo;effective_hi:=base_hi;
 else
 sid:=b.basis_history_id;base_lo:=b.basis_from;base_hi:=b.basis_to;qty:=b.quantity;effective_lo:=b.effective_from;effective_hi:=b.effective_to;
 end if;
 min_base_lo:=base_lo;
 for x in select value from jsonb_array_elements(cov) where value->>'resolution' in ('covered_movement','superseded_snapshot') loop
 hid:=(x->>'history_id')::uuid;select * into h from pogo.resource_history where id=hid;
 t:=pogo.resource_reconcile_bounds(h,atts->(hid::text),bounds->(hid::text),b);
 if t[1]>base_hi then raise exception 'coverage contradicts selected snapshot: %',hid;end if;
 min_base_lo:=greatest(min_base_lo,t[1]);
 end loop;
 if m='select_snapshot' then base_lo:=min_base_lo;effective_lo:=base_lo;
 else effective_lo:=greatest(effective_lo,min_base_lo);end if;
 if effective_lo>effective_hi then raise exception 'contradictory covered event ordering';end if;
 for x in select value from jsonb_array_elements(moves) loop
 hid:=pogo.planning_string(x)::uuid;
 if not(hid=any(apply_expected)) or hid=any(apply_seen) then raise exception 'invalid or repeated applied movement %',hid;end if;
 apply_seen:=array_append(apply_seen,hid);
 select * into h from pogo.resource_history where id=hid;
 if h.kind<>'movement' or h.verification_status<>'verified' or c.measure not in ('stock','counter','claimable') then raise exception 'invalid applied movement %',hid;end if;
 t:=pogo.resource_reconcile_bounds(h,null,bounds->(hid::text),b);
 effective_lo:=greatest(effective_lo,t[1]);effective_hi:=t[2];
 if effective_lo>effective_hi then raise exception 'contradictory movement order %',hid;end if;
 qty:=qty+h.amount;
 if qty<0 or qty>9223372036854775807 then raise exception 'negative or overflowing balance at movement %',hid;end if;
 end loop;
 if cardinality(apply_seen)<>cardinality(apply_expected) then raise exception 'missing ordered movement IDs: %',array(select unnest(apply_expected) except select unnest(apply_seen));end if;
 return jsonb_build_object('balance_id',b.id,'code',c.code,'expected',b.version,'mode',m,'quantity',qty::bigint,'basis_history_id',sid,
 'basis_from',base_lo,'basis_to',base_hi,'effective_from',effective_lo,'effective_to',effective_hi,'needs_reconcile',false,'pending_until',null,'pending_unknown',false,
 'attestations',new_atts,'decisions',cov,'discrepancy',case when b.quantity is not null then (qty-b.quantity)::bigint end);
end $f$;

create function pogo.preview_resource_reconciliation(p_entries jsonb) returns jsonb
language plpgsql stable security invoker set search_path='' as $f$
declare e jsonb; x jsonb; outs jsonb:='[]'; blockers jsonb:='[]'; seen uuid[]:='{}'; bid uuid;
begin
 if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) not between 1 and 20 or octet_length(p_entries::text)>1000000 then raise exception 'invalid reconciliation batch';end if;
 for e in select value from jsonb_array_elements(p_entries) loop
 begin
 bid:=(e->>'balance_id')::uuid;
 if bid=any(seen) then raise exception 'duplicate balance in reconciliation batch';end if;
 seen:=array_append(seen,bid);
 x:=pogo.resource_reconcile_entry(e);outs:=outs||jsonb_build_array(x);
 exception when others then
 blockers:=blockers||jsonb_build_array(jsonb_build_object('balance_id',e->>'balance_id','message',sqlerrm,'sqlstate',sqlstate));
 end;
 end loop;
 return jsonb_build_object('ready',jsonb_array_length(blockers)=0,'entries',outs,'blockers',blockers);
end $f$;

create function pogo.reconcile_resource_batch(p_key text,p_actor text,p_entries jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $f$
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
 if p_actor='06' and not exists(select 1 from pogo_meta.project_config where is_current and config_key='resource_conventions' and content like '%Ressourcenabgleich V2: kontrollierter Fachpilot freigegeben%') then raise exception 'resource reconciliation pilot not released';end if;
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
end $f$;

revoke all on function pogo.resource_reconcile_prior(uuid,uuid,text),pogo.resource_reconcile_case(uuid),pogo.resource_reconcile_evidence(jsonb,boolean),pogo.resource_reconcile_bounds(pogo.resource_history,jsonb,jsonb,pogo.resource_balances),pogo.resource_reconcile_entry(jsonb),pogo.get_resource_reconciliation_cases(text),pogo.preview_resource_reconciliation(jsonb),pogo.reconcile_resource_batch(text,text,jsonb) from public,anon,authenticated,service_role,pogo_reader;

CREATE OR REPLACE FUNCTION pogo.write_resource_batch(p_key text, p_actor text, p_entries jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare op pogo.resource_operations%rowtype;c pogo.resource_catalog%rowtype;b pogo.resource_balances%rowtype; e jsonb; payload jsonb; prior jsonb; answer jsonb; rows_out jsonb:='[]'; start_t timestamptz; end_t timestamptz; lo timestamptz; hi timestamptz; vt timestamptz; qty bigint; expected bigint; event_id text; action_kind text; prec text; verify text; disp text; why text; hid uuid; diff bigint; new_row boolean; reconcile boolean; v_before bigint; field text; seen uuid[]:='{}';
begin
 if nullif(btrim(p_key),'') is null or p_actor is null or jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries)=0 then raise exception 'invalid batch request';end if;
 if not exists(select 1 from pogo_meta.system_state where singleton and readiness in ('pilot','released')) then raise exception 'writes not released';end if;
 perform pg_advisory_xact_lock(730030,2);
 payload:=jsonb_build_object('actor',p_actor,'kind','batch','entries',p_entries);
 select * into op from pogo.resource_operations where operation_key=p_key;
 if found then if op.payload is distinct from payload then raise exception 'idempotency conflict';end if;return op.result;end if;
 if not exists(select 1 from pogo_meta.project_chats where chat_id=p_actor and is_current and status<>'retired') then raise exception 'invalid actor';end if;
 insert into pogo.resource_operations(operation_key,actor,kind,payload) values(p_key,p_actor,'batch',payload) returning * into op;
 for e in select value from jsonb_array_elements(p_entries) loop
 if jsonb_typeof(e) is distinct from 'object' or not(e ?& array['code','expected','event_key','kind','amount','precision','source_type','source_ref','verification_status']) or exists(select 1 from jsonb_object_keys(e) k where k not in ('code','expected','event_key','kind','amount','precision','observed_from','observed_to','source_type','source_ref','verification_status','verified_at','pokemon_id','related_ref','period_start','period_end','reconcile_reason')) or exists(select 1 from jsonb_each(e) j where j.key not in ('expected','amount') and jsonb_typeof(j.value) not in ('string','null')) or jsonb_typeof(e->'amount') is distinct from 'number' or jsonb_typeof(e->'expected') is distinct from 'number' or (e->>'amount')::numeric<>trunc((e->>'amount')::numeric) or (e->>'expected')::numeric<>trunc((e->>'expected')::numeric) then raise exception 'invalid resource entry';end if;
 expected:=(e->>'expected')::bigint;qty:=(e->>'amount')::bigint;event_id:=e->>'event_key';action_kind:=e->>'kind';prec:=e->>'precision';verify:=e->>'verification_status';
 if expected<0 or nullif(btrim(event_id),'') is null or action_kind is null or action_kind not in ('snapshot','movement') or prec is null or prec not in ('instant','day','month','year','interval','unknown') or verify is null or verify not in ('verified','unverified','inferred','conflicting') then raise exception 'invalid entry attributes';end if;
 foreach field in array array['observed_from','observed_to','verified_at','period_start','period_end'] loop
 if e->>field is not null and (e->>field !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$') then raise exception 'timestamp requires explicit offset: %',field;end if;
 end loop;
 lo:=(e->>'observed_from')::timestamptz;hi:=(e->>'observed_to')::timestamptz;vt:=(e->>'verified_at')::timestamptz;
 if (prec='unknown' and (lo is not null or hi is not null)) or (prec<>'unknown' and (lo is null or hi is null or lo>hi or (prec='instant' and lo<>hi) or (prec<>'instant' and lo=hi))) then raise exception 'invalid observation interval';end if;
 if lo>clock_timestamp() or (prec='instant' and hi>clock_timestamp()) or vt>clock_timestamp() or (verify='verified' and vt is null) or (verify='verified' and vt<lo) then raise exception 'invalid verification or future observation';end if;
 select * into c from pogo.resource_catalog where code=e->>'code';
 if not found then raise exception 'unknown resource code';end if;
 if c.periodic then
 start_t:=(e->>'period_start')::timestamptz;end_t:=(e->>'period_end')::timestamptz;
 if start_t is null or end_t is null or end_t<=start_t or (lo is not null and (lo<start_t or lo>=end_t or hi>end_t or (prec='instant' and hi=end_t))) then raise exception 'invalid explicit period';end if;
 if exists(select 1 from pogo.resource_balances x where x.resource_id=c.id and x.period_start<>start_t and x.period_start<end_t and x.period_end>start_t) then raise exception 'overlapping resource period';end if;
 else
 if e->>'period_start' is not null or e->>'period_end' is not null then raise exception 'nonperiodic resource';end if;
 start_t:='-infinity';end_t:=null;
 end if;
 if (action_kind='snapshot' and qty<0) or (action_kind='movement' and (qty=0 or verify<>'verified' or c.measure not in ('stock','counter','claimable'))) then raise exception 'invalid movement or quantity';end if;
 reconcile:=nullif(btrim(e->>'reconcile_reason'),'') is not null;
 if reconcile and (action_kind<>'snapshot' or verify<>'verified' or prec<>'instant') then raise exception 'reconciliation requires verified exact snapshot';end if;
 select * into b from pogo.resource_balances where resource_id=c.id and period_start=start_t for update;
 new_row:=not found;
 if new_row then
 if expected<>0 then raise exception 'resource version conflict';end if;
 insert into pogo.resource_balances(resource_id,period_start,period_end) values(c.id,start_t,end_t) returning * into b;
 prior:=null;v_before:=0;
 else
 if b.version<>expected or b.period_end is distinct from end_t then raise exception 'resource version conflict or period mismatch';end if;
 prior:=to_jsonb(b);v_before:=b.version;
 end if;
 if b.id=any(seen) then raise exception 'one entry per resource and period per batch';end if;seen:=array_append(seen,b.id);
 if exists(select 1 from pogo.resource_history where balance_id=b.id and kind=action_kind and event_key=event_id) then raise exception 'resource event already recorded';end if;
 hid:=gen_random_uuid();diff:=null;
 if action_kind='snapshot' then
 if b.quantity is not null and hi is not null and hi<b.basis_from then disp:='historical';why:='older than selected observation';
 elsif verify<>'verified' or prec='unknown' then
 disp:='pending';why:='not a verified, time-bounded observation';
 elsif b.effective_to is not null and lo<=b.effective_to then
 if prec='instant' and lo=b.basis_from and lo=b.effective_to and b.quantity=qty and not b.needs_reconcile then disp:='historical';why:='same value at same observation time';
 elsif hi<b.effective_from then disp:='historical';why:='older than effective balance';
 else disp:='pending';why:='overlapping observation or same-time conflict';end if;
 elsif b.pending_until is not null and lo<=b.pending_until then disp:='pending';why:='snapshot does not follow all unresolved events';
 elsif b.pending_unknown and not reconcile then disp:='pending';why:='unknown-time event requires explicit reconciliation';
 else
 disp:='applied';why:='new verified observation';if b.quantity is not null then diff:=qty-b.quantity;end if;
 b.quantity:=qty;b.basis_history_id:=hid;b.basis_from:=lo;b.basis_to:=hi;b.effective_from:=lo;b.effective_to:=hi;b.needs_reconcile:=false;b.pending_until:=null;b.pending_unknown:=false;
 if reconcile then why:=why||'; explicit reconciliation: '||(e->>'reconcile_reason');end if;
 end if;
 else
 if b.basis_from is not null and hi is not null and hi<b.basis_from then disp:='covered';why:='movement predates selected snapshot; not applied again';
 elsif b.quantity is null or prec='unknown' or b.needs_reconcile or lo<=b.effective_to then disp:='pending';why:='missing base, uncertain ordering, or unresolved balance';
 else
 if b.quantity::numeric+qty<0 then raise exception 'negative resource balance';end if;
 disp:='applied';why:='confirmed movement after current balance';b.quantity:=b.quantity+qty;b.effective_from:=lo;b.effective_to:=least(hi,vt,clock_timestamp());
 end if;
 end if;
 if disp='pending' then b.needs_reconcile:=true;b.pending_until:=greatest(b.pending_until,hi);b.pending_unknown:=b.pending_unknown or hi is null;end if;
 update pogo.resource_balances set quantity=b.quantity,basis_history_id=b.basis_history_id,basis_from=b.basis_from,basis_to=b.basis_to,effective_from=b.effective_from,effective_to=b.effective_to,needs_reconcile=b.needs_reconcile,pending_until=b.pending_until,pending_unknown=b.pending_unknown,version=v_before+1,updated_at=clock_timestamp() where id=b.id returning * into b;
 insert into pogo.resource_history(id,balance_id,operation_id,event_key,kind,amount,observed_from,observed_to,precision_code,source_type,source_ref,verification_status,verified_at,pokemon_id,related_ref,disposition,reason,discrepancy,before_data,after_data)
 values(hid,b.id,op.id,event_id,action_kind,qty,lo,hi,prec,e->>'source_type',e->>'source_ref',verify,vt,(e->>'pokemon_id')::uuid,e->>'related_ref',disp,why,diff,prior,to_jsonb(b));
 rows_out:=rows_out||jsonb_build_array(jsonb_build_object('code',c.code,'balance_id',b.id,'history_id',hid,'quantity',b.quantity,'version',b.version,'disposition',disp,'needs_reconcile',b.needs_reconcile,'discrepancy',diff));
 end loop;
 answer:=jsonb_build_object('operation_id',op.id,'entries',rows_out);
 update pogo.resource_operations set result=answer,completed_at=clock_timestamp() where id=op.id;
 return answer;
end $function$;
CREATE OR REPLACE FUNCTION pogo.get_resource_overview()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('catalog',to_jsonb(c),'balance',case when b.id is null then null else to_jsonb(b) end,'basis_evidence',case when h.id is null then null else jsonb_build_object('source_type',h.source_type,'source_ref',h.source_ref,'verification_status',h.verification_status,'verified_at',h.verified_at,'precision',h.precision_code) end,'balance_quality',case when b.quantity is null then 'unknown_base' when b.needs_reconcile then 'known_pending' else 'known_clean' end,'active_pending_count',case when b.needs_reconcile then (select count(*) from jsonb_array_elements(pogo.resource_reconcile_case(b.id)->'pending') j(v) where j.v->>'effective_disposition'='pending') else 0 end,'clarified_duplicate_count',case when b.needs_reconcile then (select count(*) from jsonb_array_elements(pogo.resource_reconcile_case(b.id)->'pending') j(v) where j.v->>'effective_disposition'='duplicate') else 0 end,'last_reconciliation_ref',(select x.id from pogo.resource_history x where x.balance_id=b.id and x.kind='reconciliation' order by (x.after_data->>'version')::bigint desc limit 1),'basis_attestation',pogo.resource_reconcile_prior(b.id,b.basis_history_id,'attestations'),'current_period',case when not c.periodic then true when b.id is null then null else statement_timestamp()>=b.period_start and statement_timestamp()<b.period_end end) order by c.code,b.period_start desc),'[]'::jsonb)
 from pogo.resource_catalog c left join lateral (select * from pogo.resource_balances x where x.resource_id=c.id order by period_start desc limit 1) b on true left join pogo.resource_history h on h.id=b.basis_history_id;
$function$;
