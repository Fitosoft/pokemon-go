CREATE OR REPLACE FUNCTION pogo_meta.sync_chat_context(p_chat_id text, p_known jsonb DEFAULT NULL::jsonb, p_topics text[] DEFAULT NULL::text[], p_mode text DEFAULT 'full'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare own jsonb; st jsonb; ct jsonb; prof jsonb; cfg jsonb; versions jsonb; rv jsonb; dir jsonb; mb jsonb; day date; baseline jsonb; header jsonb; manifest jsonb; required text[]; topic text; item text; selected jsonb; unknown_keys text[]; profile_keys text[]; unassigned_keys text[]; stale_mapping_keys text[]; mapped_keys text[]; warnings jsonb; base_required text[]; changed boolean; fallback boolean:=false; known_ok boolean:=false; core_keys constant text[]:=array['project_instructions','collaboration_rules','communication_rules','responsibility_matrix']; note text;
begin
 if p_mode is null or p_mode not in ('full','sync','readback','delta','warm') then raise exception 'invalid context mode';end if;
 if p_topics is not null and (cardinality(p_topics)>40 or array_ndims(p_topics)>1 or exists(select 1 from unnest(p_topics) t where t is null or t !~ '^[a-z][a-z0-9_]{0,127}$') or cardinality(p_topics)<>(select count(distinct t) from unnest(p_topics) t)) then raise exception 'invalid or duplicate context topics';end if;
 if p_mode='readback' and coalesce(cardinality(p_topics),0)>0 then raise exception 'readback cannot select topics';end if;
 if p_mode in ('full','sync') and p_known is not null and p_known<>'{}'::jsonb then raise exception 'full/sync must not suppress mandatory content';end if;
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
 -- A description alone is not a classification.
 if jsonb_typeof(prof->'profiles') is distinct from 'object' or jsonb_typeof(prof->'on_demand') is distinct from 'array' or jsonb_typeof(prof->'metadata') is distinct from 'array' then raise exception 'invalid context classification; use full legacy context';end if;
 if exists(select 1 from jsonb_each(prof->'profiles') e where jsonb_typeof(e.value)<>'array' or e.key !~ '^[0-9]{2}$') or exists(select 1 from jsonb_each(prof->'task_packs') e where jsonb_typeof(e.value)<>'array') then raise exception 'invalid context mapping; use full legacy context';end if;
 if exists(select 1 from pogo_meta.project_chats c where c.is_current and c.status<>'retired' and not((prof->'profiles')?c.chat_id)) then raise exception 'missing role profile; use full legacy context';end if;
 if exists(select 1 from (select jsonb_array_elements(prof->'on_demand') v union all select jsonb_array_elements(prof->'metadata') union all select a.v from jsonb_each(prof->'profiles') e cross join lateral jsonb_array_elements(e.value) a(v) union all select a.v from jsonb_each(prof->'task_packs') e cross join lateral jsonb_array_elements(e.value) a(v)) x where jsonb_typeof(x.v)<>'string' or (x.v#>>'{}') !~ '^[a-z][a-z0-9_]{0,127}$') then raise exception 'invalid context assignment; use full legacy context';end if;
 select array_agg(distinct k order by k) into mapped_keys from (
 select unnest(core_keys) k union all select jsonb_array_elements_text(prof->'on_demand') union all select jsonb_array_elements_text(prof->'metadata')
 union all select a.k from jsonb_each(prof->'profiles') e cross join lateral jsonb_array_elements_text(e.value) a(k)
 union all select a.k from jsonb_each(prof->'task_packs') e cross join lateral jsonb_array_elements_text(e.value) a(k)) z;
 select array_agg(key order by key) into unknown_keys from jsonb_object_keys(versions) key where jsonb_typeof(prof->'descriptions'->key) is distinct from 'string' or nullif(btrim(prof->'descriptions'->>key),'') is null;
 select array_agg(key order by key) into profile_keys from jsonb_object_keys(prof->'descriptions') key where not(versions?key);
 select array_agg(key order by key) into unassigned_keys from jsonb_object_keys(versions) key where not(key=any(mapped_keys));
 select array_agg(key order by key) into stale_mapping_keys from unnest(mapped_keys) key where not(versions?key);
 fallback:=coalesce(cardinality(unknown_keys),0)>0 or coalesce(cardinality(profile_keys),0)>0 or coalesce(cardinality(unassigned_keys),0)>0 or coalesce(cardinality(stale_mapping_keys),0)>0;
 warnings:=jsonb_build_object('missing_descriptions',to_jsonb(coalesce(unknown_keys,'{}'::text[])),'unassigned_keys',to_jsonb(coalesce(unassigned_keys,'{}'::text[])),'stale_descriptions',to_jsonb(coalesce(profile_keys,'{}'::text[])),'stale_mappings',to_jsonb(coalesce(stale_mapping_keys,'{}'::text[])),'notify_99',fallback);
 base_required:=core_keys||array(select jsonb_array_elements_text(prof->'profiles'->p_chat_id));
 if exists(select 1 from unnest(base_required) k where k is null or not(versions?k)) then raise exception 'missing required context item; use full legacy context';end if;
 select jsonb_object_agg(chat_id,version),jsonb_agg(jsonb_build_object('id',chat_id,'name',display_name,'status',status,'v',version) order by chat_id) into rv,dir from pogo_meta.project_chats where is_current;
 select jsonb_build_object('incoming',coalesce((select jsonb_agg(to_jsonb(m) order by case m.priority when 'urgent' then 1 when 'high' then 2 when 'normal' then 3 else 4 end,m.created_at) from pogo_meta.chat_messages m where recipient=p_chat_id and ((kind='message' and read_at is null) or (kind='task' and status in ('open','in_progress')))),'[]'::jsonb),'outgoing_open',coalesce((select jsonb_agg(to_jsonb(m) order by created_at) from pogo_meta.chat_messages m where sender=p_chat_id and kind='task' and status in ('open','in_progress')),'[]'::jsonb),'outgoing_results',coalesce((select jsonb_agg(to_jsonb(m) order by updated_at) from pogo_meta.chat_messages m where sender=p_chat_id and kind='task' and status in ('completed','cancelled') and sender_seen_version<version),'[]'::jsonb)) into mb;
 day:=(statement_timestamp() at time zone 'Europe/Vienna')::date;
 baseline:=jsonb_build_object('role_id',p_chat_id,'role_version',own->'version','roles',rv,'contract',st->'contract_version','schema',st->'schema_version','project_ref',st->'project_ref','readiness',st->'readiness','config',versions,'refresh_day',day);
 changed:=(p_known->'basis') is distinct from baseline;
 header:=jsonb_build_object('context_api','2.0','mode',p_mode,'system_state',st,'role',jsonb_build_object('id',p_chat_id,'status',own->'status','v',own->'version'),'refresh_day',day,'loaded_at',statement_timestamp(),'mailbox',mb,'profile_warnings',warnings);
 if p_mode='readback' then
 return header||jsonb_build_object('basis',baseline,'requires_sync',changed or exists(select 1 from unnest(case when fallback then array(select jsonb_object_keys(versions)) else base_required end) k where (p_known->'loaded'->k) is distinct from (versions->k)) or exists(select 1 from jsonb_each(coalesce(p_known->'loaded','{}'::jsonb)) e where (versions->e.key) is distinct from e.value),'complete_work_context',false,'rule','Nur Abschluss/Readback nach Vollabruf derselben Bearbeitung. Bei Abweichung, neuen Aufgaben, fehlendem Kontext oder unklarem Status full ausführen. Profilwarnungen an 99 melden; bei gleicher Basis und vollständig geladenem Fallback kein endloser Neuabruf. Kein neuer Kenntnisnachweis. Neue erledigbare Ergebnisse bearbeiten und erneut prüfen.');
 end if;
 required:=base_required;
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
 known_ok:=p_mode in ('delta','warm') and not changed and not fallback and not exists(select 1 from unnest(base_required) k where (p_known->'loaded'->k) is distinct from (versions->k)) and not exists(select 1 from jsonb_each(coalesce(p_known->'loaded','{}'::jsonb)) e where (versions->e.key) is distinct from e.value);
 select coalesce(jsonb_object_agg(c.config_key,to_jsonb(c)),'{}'::jsonb) into selected from pogo_meta.project_config c where c.is_current and c.config_key=any(required) and (not known_ok or (p_known->'loaded'->c.config_key) is distinct from to_jsonb(c.version));
 select jsonb_object_agg(c.config_key,jsonb_build_object('v',c.version,'title',c.title,'topics',coalesce(prof->'descriptions'->>c.config_key,'Nicht klassifiziert – vollständigen Kontext prüfen'),'scope',case when c.config_key=any(coalesce(unassigned_keys,'{}'::text[])) then 'unclassified' when c.config_key=any(core_keys) then 'core' when c.config_key=any(required) then 'required' when (prof->'on_demand')?c.config_key then 'on_demand' when (prof->'metadata')?c.config_key then 'metadata' else 'conditional' end)) into manifest from pogo_meta.project_config c where c.is_current;
 note:='Neue Nutzeraufgabe: full (Alias sync) ohne known. Aufgabenpakete vor fachübergreifenden/risikorelevanten Entscheidungen vollständig laden, bei langem Zwischenkontext oder Unsicherheit erneut full. Delta (Alias warm) nur innerhalb derselben laufenden Bearbeitung mit tatsächlich verfügbaren Volltexten; kein Beweis von Modellgedächtnis. Bei Unsicherheit vollständigen relevanten Kontext oder get_chat_context laden. Keine Schreibfreigabe durch Kontext. Neue Revisionen nicht aus Manifest als bekannt übernehmen. Bei profile_warnings.notify_99=true Vollkontext berücksichtigen und 99 informieren.';
 return header||jsonb_build_object('basis',baseline,'known',jsonb_build_object('basis',baseline,'loaded',(select jsonb_object_agg(k,versions->k) from unnest(required) k)),'manifest',jsonb_build_object('config',manifest,'contract',st->'contract_version','roles',dir),'required',to_jsonb(required),'task_packs',prof->'task_packs','fallback_full',fallback,'effective_mode',case when known_ok then 'delta' else 'full' end,'warm_reused',known_ok,'complete_work_context',not known_ok,'rule',note,'items',jsonb_build_object('project_config',selected)||case when known_ok then '{}'::jsonb else jsonb_build_object('own_chat',own,'technical_contract',ct) end,'available_modules',jsonb_build_array('inventory','project_context','mailbox','resources','database_size_monitoring','research','strategic_goals','planned_actions','decisions','assessments','planning_pilot'),'unavailable_modules',jsonb_build_array('events','teams','pokedex','mega'));
end $function$;
-- Local context_profiles revision must explicitly assign on_demand and metadata keys.
