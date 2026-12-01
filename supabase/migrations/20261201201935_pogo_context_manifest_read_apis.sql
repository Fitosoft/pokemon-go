create function pogo_meta.read_context_items(p_chat_id text,p_items jsonb)
returns jsonb language plpgsql stable security invoker set search_path='' as $f$
declare st record; r jsonb; k text; id text; v text; item jsonb; current_v text; out_items jsonb:='[]'; seen text[]:='{}'; ident text;
begin
 if not exists(select 1 from pogo_meta.project_chats where chat_id=p_chat_id and is_current and status<>'retired') then raise exception 'unknown or retired chat identity';end if;
 select s.schema_version,s.contract_version,s.readiness into st from pogo_meta.system_state s join pogo_meta.technical_contracts t on t.version=s.contract_version and t.schema_version=s.schema_version where s.singleton;
 if not found then raise exception 'missing or inconsistent contract';end if;
 if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) not between 1 and 40 or octet_length(p_items::text)>16000 then raise exception 'invalid context item request';end if;
 for r in select value from jsonb_array_elements(p_items) loop
 if jsonb_typeof(r)<>'object' or not(r?'kind') or exists(select 1 from jsonb_object_keys(r) x where x not in ('kind','key','version')) or jsonb_typeof(r->'kind')<>'string' then raise exception 'invalid context item';end if;
 k:=r->>'kind';id:=r->>'key';v:=r->>'version';item:=null;current_v:=null;
 if k='contract' then
 if r?'key' or (r?'version' and (jsonb_typeof(r->'version')<>'string' or v !~ '^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$')) then raise exception 'invalid contract reference';end if;
 current_v:=st.contract_version;v:=coalesce(v,current_v);
 select to_jsonb(t) into item from pogo_meta.technical_contracts t where version=v;
 elsif k in ('config','role') then
 if jsonb_typeof(r->'key') is distinct from 'string' or (k='config' and id !~ '^[a-z][a-z0-9_]{0,127}$') or (k='role' and id !~ '^[0-9]{2}$') or (r?'version' and (jsonb_typeof(r->'version')<>'number' or v !~ '^[1-9][0-9]{0,8}$')) then raise exception 'invalid versioned item reference';end if;
 if k='config' then
 select version::text into current_v from pogo_meta.project_config where config_key=id and is_current;
 v:=coalesce(v,current_v);
 select to_jsonb(t) into item from pogo_meta.project_config t where config_key=id and version=v::integer;
 else
 select version::text into current_v from pogo_meta.project_chats where chat_id=id and is_current;
 v:=coalesce(v,current_v);
 select to_jsonb(t) into item from pogo_meta.project_chats t where chat_id=id and version=v::integer;
 end if;
 else raise exception 'unknown context item kind';end if;
 if item is null or current_v is null then raise exception 'context item not found: % % %',k,id,v;end if;
 ident:=k||':'||coalesce(id,'')||':'||v;
 if ident=any(seen) then raise exception 'duplicate context item';end if;
 seen:=array_append(seen,ident);
 out_items:=out_items||jsonb_build_array(jsonb_build_object('kind',k,'key',id,'version',v,'current_version',current_v,'is_current',v=current_v,'item',item));
 end loop;
 return jsonb_build_object('items',out_items,'contract_version',st.contract_version,'loaded_at',statement_timestamp(),'refresh_day',(statement_timestamp() at time zone 'Europe/Vienna')::date);
end $f$;

create function pogo_meta.sync_chat_context(p_chat_id text,p_known jsonb default null,p_topics text[] default null,p_mode text default 'sync')
returns jsonb language plpgsql stable security invoker set search_path='' as $f$
declare own jsonb; st jsonb; ct jsonb; prof jsonb; cfg jsonb; versions jsonb; rv jsonb; dir jsonb; mb jsonb; day date; baseline jsonb; header jsonb; manifest jsonb; required text[]; topic text; item text; selected jsonb; unknown_keys text[]; profile_keys text[]; changed boolean; fallback boolean:=false; known_ok boolean:=false; core_keys constant text[]:=array['project_instructions','collaboration_rules','communication_rules','responsibility_matrix']; note text;
begin
 if p_mode is null or p_mode not in ('sync','readback','warm') then raise exception 'invalid context mode';end if;
 if p_topics is not null and (cardinality(p_topics)>40 or array_ndims(p_topics)>1 or exists(select 1 from unnest(p_topics) t where t is null or t !~ '^[a-z][a-z0-9_]{0,127}$') or cardinality(p_topics)<>(select count(distinct t) from unnest(p_topics) t)) then raise exception 'invalid or duplicate context topics';end if;
 if p_mode='readback' and coalesce(cardinality(p_topics),0)>0 then raise exception 'readback cannot select topics';end if;
 if p_mode='sync' and p_known is not null and p_known<>'{}'::jsonb then raise exception 'sync must not suppress mandatory content';end if;
 if p_known is not null and p_known<>'{}'::jsonb then
 if jsonb_typeof(p_known)<>'object' or octet_length(p_known::text)>24000 or not(p_known ?& array['basis','loaded']) or (select count(*) from jsonb_object_keys(p_known))<>2 or jsonb_typeof(p_known->'basis')<>'object' or jsonb_typeof(p_known->'loaded')<>'object' then raise exception 'invalid known context';end if;
 if not((p_known->'basis') ?& array['role_id','role_version','roles','contract','schema','project_ref','readiness','config','refresh_day']) or (select count(*) from jsonb_object_keys(p_known->'basis'))<>9 or jsonb_typeof(p_known->'basis'->'config')<>'object' or jsonb_typeof(p_known->'basis'->'roles')<>'object' or jsonb_typeof(p_known->'basis'->'role_id')<>'string' or jsonb_typeof(p_known->'basis'->'contract')<>'string' or jsonb_typeof(p_known->'basis'->'schema')<>'string' or jsonb_typeof(p_known->'basis'->'project_ref')<>'string' or jsonb_typeof(p_known->'basis'->'readiness')<>'string' or jsonb_typeof(p_known->'basis'->'refresh_day')<>'string' or jsonb_typeof(p_known->'basis'->'role_version')<>'number' or (p_known->'basis'->>'role_version') !~ '^[1-9][0-9]{0,8}$' then raise exception 'invalid known basis';end if;
 if exists(select 1 from jsonb_each(p_known->'loaded') e where jsonb_typeof(value)<>'number' or value::text !~ '^[1-9][0-9]{0,8}$' or key !~ '^[a-z][a-z0-9_]{0,127}$') or exists(select 1 from jsonb_each(p_known->'basis'->'config') e where jsonb_typeof(value)<>'number' or value::text !~ '^[1-9][0-9]{0,8}$' or key !~ '^[a-z][a-z0-9_]{0,127}$') or exists(select 1 from jsonb_each(p_known->'basis'->'roles') e where key !~ '^[0-9]{2}$' or jsonb_typeof(value)<>'number' or value::text !~ '^[1-9][0-9]{0,8}$') then raise exception 'invalid known revision';end if;
 end if;
 select to_jsonb(c) into own from pogo_meta.project_chats c where chat_id=p_chat_id and is_current and status<>'retired';
 if own is null then raise exception 'unknown or retired chat identity';end if;
 select to_jsonb(s),to_jsonb(t) into st,ct from pogo_meta.system_state s join pogo_meta.technical_contracts t on t.version=s.contract_version and t.schema_version=s.schema_version where s.singleton;
 if st is null then raise exception 'missing or inconsistent contract';end if;
 select jsonb_object_agg(config_key,version) into versions from pogo_meta.project_config where is_current;
 if versions is null or not(versions ?& core_keys) or not(versions?'context_profiles') then raise exception 'missing context profile or core configuration; use full context';end if;
 select content::jsonb into prof from pogo_meta.project_config where is_current and config_key='context_profiles';
 if jsonb_typeof(prof->'profiles'->p_chat_id) is distinct from 'array' or jsonb_typeof(prof->'descriptions') is distinct from 'object' or jsonb_typeof(prof->'task_packs') is distinct from 'object' or prof->'core' is distinct from to_jsonb(core_keys) then raise exception 'invalid context profile; use full context';end if;
 select array_agg(key order by key) into unknown_keys from jsonb_object_keys(versions) key where not((prof->'descriptions')?key);
 select array_agg(key order by key) into profile_keys from jsonb_object_keys(prof->'descriptions') key where not(versions?key);
 if coalesce(cardinality(unknown_keys),0)>0 or coalesce(cardinality(profile_keys),0)>0 then fallback:=true;end if;
 select jsonb_object_agg(chat_id,version),jsonb_agg(jsonb_build_object('id',chat_id,'name',display_name,'status',status,'v',version) order by chat_id) into rv,dir from pogo_meta.project_chats where is_current;
 select jsonb_build_object('incoming',coalesce((select jsonb_agg(to_jsonb(m) order by case m.priority when 'urgent' then 1 when 'high' then 2 when 'normal' then 3 else 4 end,m.created_at) from pogo_meta.chat_messages m where recipient=p_chat_id and ((kind='message' and read_at is null) or (kind='task' and status in ('open','in_progress')))),'[]'::jsonb),'outgoing_open',coalesce((select jsonb_agg(to_jsonb(m) order by created_at) from pogo_meta.chat_messages m where sender=p_chat_id and kind='task' and status in ('open','in_progress')),'[]'::jsonb),'outgoing_results',coalesce((select jsonb_agg(to_jsonb(m) order by updated_at) from pogo_meta.chat_messages m where sender=p_chat_id and kind='task' and status in ('completed','cancelled') and sender_seen_version<version),'[]'::jsonb)) into mb;
 day:=(statement_timestamp() at time zone 'Europe/Vienna')::date;
 baseline:=jsonb_build_object('role_id',p_chat_id,'role_version',own->'version','roles',rv,'contract',st->'contract_version','schema',st->'schema_version','project_ref',st->'project_ref','readiness',st->'readiness','config',versions,'refresh_day',day);
 changed:=(p_known->'basis') is distinct from baseline;
 header:=jsonb_build_object('context_api','2.0','mode',p_mode,'system_state',st,'role',jsonb_build_object('id',p_chat_id,'status',own->'status','v',own->'version'),'refresh_day',day,'loaded_at',statement_timestamp(),'mailbox',mb);
 if p_mode='readback' then
 return header||jsonb_build_object('basis',baseline,'requires_sync',changed or fallback,'complete_work_context',false,'rule','Nur Abschluss/Readback nach Vollabruf derselben Bearbeitung. Bei Abweichung, neuen Aufgaben, fehlendem Kontext oder unklarem Status sync ausführen. Kein neuer Kenntnisnachweis. Neue erledigbare Ergebnisse bearbeiten und erneut prüfen.');
 end if;
 required:=core_keys||array(select jsonb_array_elements_text(prof->'profiles'->p_chat_id));
 foreach topic in array coalesce(p_topics,'{}'::text[]) loop
 if (prof->'task_packs')?topic then
 if jsonb_typeof(prof->'task_packs'->topic)<>'array' then raise exception 'invalid task pack';end if;
 required:=required||array(select jsonb_array_elements_text(prof->'task_packs'->topic));
 elsif versions?topic then required:=array_append(required,topic);
 else raise exception 'unknown context topic: %',topic;end if;
 end loop;
 if exists(select 1 from unnest(required) k where k is null or not(versions?k)) then raise exception 'missing required context item; use full context';end if;
 if fallback then required:=array(select jsonb_object_keys(versions));end if;
 select array_agg(distinct k order by k) into required from unnest(required) k;
 -- Warm is only a same-interaction optimization. If ANY live version/epoch changes,
 -- conservatively send the full current required package instead of trusting a stale basis.
 known_ok:=p_mode='warm' and not changed and not fallback and not exists(select 1 from jsonb_each(coalesce(p_known->'loaded','{}'::jsonb)) e where (versions->e.key) is distinct from e.value);
 select coalesce(jsonb_object_agg(c.config_key,to_jsonb(c)),'{}'::jsonb) into selected from pogo_meta.project_config c where c.is_current and c.config_key=any(required) and (not known_ok or (p_known->'loaded'->c.config_key) is distinct from to_jsonb(c.version));
 select jsonb_object_agg(c.config_key,jsonb_build_object('v',c.version,'title',c.title,'topics',coalesce(prof->'descriptions'->>c.config_key,'Nicht klassifiziert – vollständigen Kontext prüfen'),'scope',case when c.config_key=any(core_keys) then 'core' when c.config_key=any(required) then 'required' when c.config_key=any(array['development_roadmap','planning_v1_design','resource_reconciliation_v2_design']) then 'on_demand' else 'conditional' end)) into manifest from pogo_meta.project_config c where c.is_current;
 note:='Neue Nutzeraufgabe: sync ohne known. Aufgabenpakete vor fachübergreifenden/risikorelevanten Entscheidungen vollständig laden. Warm nur innerhalb derselben laufenden Bearbeitung mit tatsächlich verfügbaren Volltexten; kein Beweis von Modellgedächtnis. Bei Unsicherheit vollständigen relevanten Kontext oder get_chat_context laden. Keine Schreibfreigabe durch Kontext. Neue Revisionen nicht aus Manifest als bekannt übernehmen.';
 return header||jsonb_build_object('basis',baseline,'known',jsonb_build_object('basis',baseline,'loaded',(select jsonb_object_agg(k,versions->k) from unnest(required) k)),'manifest',jsonb_build_object('config',manifest,'contract',st->'contract_version','roles',dir),'required',to_jsonb(required),'task_packs',prof->'task_packs','fallback_full',fallback,'warm_reused',known_ok,'complete_work_context',not known_ok,'rule',note,'items',jsonb_build_object('project_config',selected)||case when known_ok then '{}'::jsonb else jsonb_build_object('own_chat',own,'technical_contract',ct) end,'available_modules',jsonb_build_array('inventory','project_context','mailbox','resources','database_size_monitoring','research','strategic_goals','planned_actions','decisions','assessments','planning_pilot'),'unavailable_modules',jsonb_build_array('events','teams','pokedex','mega'));
end $f$;
revoke all on function pogo_meta.read_context_items(text,jsonb),pogo_meta.sync_chat_context(text,jsonb,text[],text) from public,anon,authenticated,service_role,pogo_reader;
