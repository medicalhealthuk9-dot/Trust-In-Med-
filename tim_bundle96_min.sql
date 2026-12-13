-- SQL #80 Bundle96 cells21-30 MINIMAL (parent after #79). Idempotent.
-- Definition-replace patches only; missing anchor raises, never silent partial.
alter table public.tim_quizzes add column if not exists batch_id73 uuid; alter table public.tim_students add column if not exists batch_id72 uuid; alter table public.tim_quiz_attempts add column if not exists answers jsonb;
create or replace function pg_temp.tim96_patch(p_sig text,p_marker text,p_pat text,p_rep text)
returns void language plpgsql as $$
declare v_def text; v_new text;
begin
  select pg_get_functiondef(to_regprocedure(p_sig)) into v_def;
  if v_def is null then raise exception 'tim96 missing function %',p_sig; end if;
  if position(p_marker in v_def)>0 then return; end if;
  v_new:=regexp_replace(v_def,p_pat,p_rep);
  if v_new=v_def then raise exception 'tim96 anchor not found in %',p_sig; end if;
  execute v_new;
end $$;
-- 21-23 matrix: Rep=Admin ceiling, never SA/Admin/Doctor target.
create or replace function public.tim_admin_can_manage(p_actor_role text,p_target_role text,p_new_role text)
returns boolean language plpgsql immutable as $$ begin
  if p_actor_role='Super Admin' then return p_new_role is null or p_new_role<>'Super Admin'; end if;
  if p_actor_role in ('Admin','Representative') then
    if p_target_role in ('Super Admin','Doctor','Admin') then return false; end if;
    return p_new_role is null or p_new_role in ('Representative','Student','Doctor');
  end if; return false; end $$;
revoke execute on function public.tim_admin_can_manage(text,text,text) from public,anon,authenticated;
-- 21 list: SA/Admin full; Rep staff+own-gender students, masked links, code date SA-only.
drop function if exists public.tim_google_list_users(text);
create function public.tim_google_list_users(p_code text default '')
returns table(email text,role text,subject text,name text,active boolean,linked_student_id text,
 first_seen timestamptz,last_seen timestamptz,code_changed_at timestamptz,job_number text,
 job_verified_at timestamptz,doctor_type text,prac_group text,theo_groups text,rep_scope text)
language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v->>'kind',''); v_scope text:=coalesce(v->>'scope','');
begin
  if v_kind in ('super','admin') then return query
    select g.email,g.role,g.subject,g.name,g.active,g.linked_student_id,g.first_seen,g.last_seen,
      case when v_kind='super' then g.code_changed_at else null end,
      g.job_number,g.job_verified_at,g.doctor_type,g.prac_group,g.theo_groups,g.rep_scope
    from public.tim_google_users g order by g.email; return; end if;
  if v_kind='rep' then return query
    select g.email,g.role,g.subject,g.name,g.active,
      case when g.linked_student_id is not null
        and public.tim_fix23_student_gender_scope(g.linked_student_id)=v_scope
        then g.linked_student_id else null end,
      g.first_seen,g.last_seen,null::timestamptz,
      g.job_number,g.job_verified_at,g.doctor_type,g.prac_group,g.theo_groups,g.rep_scope
    from public.tim_google_users g
    where g.role<>'Student' or (v_scope in ('boys','girls')
      and coalesce(btrim(g.linked_student_id),'')<>''
      and public.tim_fix23_student_gender_scope(g.linked_student_id)=v_scope)
    order by g.email; return; end if;
  return; end $$;
grant execute on function public.tim_google_list_users(text) to anon,authenticated;
drop function if exists public.tim_google_list_users_jwt();
create function public.tim_google_list_users_jwt()
returns table(email text,role text,subject text,name text,active boolean,linked_student_id text,
 first_seen timestamptz,last_seen timestamptz,code_changed_at timestamptz,job_number text,
 job_verified_at timestamptz,doctor_type text,prac_group text,theo_groups text,rep_scope text)
language plpgsql security definer set search_path=public as $$
begin return query select * from public.tim_google_list_users(''); end $$;
grant execute on function public.tim_google_list_users_jwt() to anon,authenticated;
select pg_temp.tim96_patch('public.tim_google_admin_upsert(text,jsonb)','/*tim96up*/',
 'if\s+v_link\s+is\s+not\s+null\s+then',
 $r$/*tim96up*/ if v_actor->>'kind'='rep' then
    if coalesce(v_actor->>'scope','') not in ('boys','girls') then return jsonb_build_object('ok',false,'error','rep_scope_required'); end if;
    if v_has_prev and v_role='Student' and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)<>(v_actor->>'scope') then return jsonb_build_object('ok',false,'error','rep_scope_mismatch'); end if;
    if v_has_prev and v_role='Representative' and v_link is null and v_prev.linked_student_id is not null and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)<>(v_actor->>'scope') then v_link:=v_prev.linked_student_id;
    elsif v_has_prev and v_prev.linked_student_id is not null and v_link is distinct from v_prev.linked_student_id and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)<>(v_actor->>'scope') then return jsonb_build_object('ok',false,'error','rep_scope_mismatch'); end if;
    if v_link is not null and v_final_role in ('Student','Representative') and public.tim_fix23_student_gender_scope(v_link)<>(v_actor->>'scope') and not (v_has_prev and v_role='Representative' and v_final_role='Representative' and v_link=v_prev.linked_student_id) then return jsonb_build_object('ok',false,'error','rep_scope_mismatch'); end if;
  end if;
  if v_link is not null then$r$);
select pg_temp.tim96_patch('public.tim_google_admin_upsert(text,jsonb)','/*tim96mask*/',
 '''linked_student_id'',\s*v_saved\.linked_student_id',
 $r$'linked_student_id',/*tim96mask*/ case when v_actor->>'kind'='rep' and public.tim_fix23_student_gender_scope(v_saved.linked_student_id)<>coalesce(v_actor->>'scope','') then null else v_saved.linked_student_id end$r$);
-- 22/23 doctor path: same matrix, no side-door conversion.
select pg_temp.tim96_patch('public.tim_doctor_save_all23(text,jsonb)','/*tim96doc*/',
 'if\s+exists\s*\(\s*select\s+1\s+from\s+public\.tim_google_users\s+g\s+where\s+lower\(g\.email\)\s*<>\s*v_email\s+and\s+public\.tim_fix23_norm_job23\(g\.job_number\)\s*=\s*v_job\)',
 $r$/*tim96doc*/ if v_has_prev and coalesce(v_prev.role,'')<>'Doctor' and coalesce(v_actor->>'email','')<>'' and lower(v_actor->>'email')=v_email then return jsonb_build_object('ok',false,'error','self_lockout'); end if;
  if v_has_prev and coalesce(v_actor->>'kind','') in ('admin','rep') and coalesce(v_prev.role,'')='Admin' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_has_prev and coalesce(v_actor->>'kind','')='rep' and coalesce(v_prev.role,'') in ('Student','Representative') and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)<>coalesce(v_actor->>'scope','') then return jsonb_build_object('ok',false,'error','rep_scope_mismatch'); end if;
  if exists (select 1 from public.tim_google_users g where lower(g.email)<>v_email and public.tim_fix23_norm_job23(g.job_number)=v_job)$r$);
select pg_temp.tim96_patch('public.tim_delete_user_atomic23(text,text)','/*tim96del*/',
 'v_target\.role\s*<>\s*''Student''',
 $r$v_target.role not in ('Student','Representative') /*tim96del*/$r$);
select pg_temp.tim96_patch('public.tim_delete_user_atomic23(text,text)','/*tim96del2*/',
 'or\s+v_target\.linked_student_id\s+is\s+null\s+or\s+public\.tim_fix23_student_gender_scope\(v_target\.linked_student_id\)\s*<>\s*v_actor\s*->>\s*''scope''',
 $r$or (v_target.role='Student' and (v_target.linked_student_id is null or public.tim_fix23_student_gender_scope(v_target.linked_student_id)<>v_actor->>'scope')) /*tim96del2*/$r$);
create or replace function public.tim_fix12_student_scope(p_reg_id text)
returns table(prac text,theo text) language plpgsql security definer set search_path=public as $$
declare v_rec record; v_gender text;
begin
  if p_reg_id is null or btrim(p_reg_id)='' then return; end if;
  if (select count(*) from public.tim_students s where s.reg_id=btrim(p_reg_id))<>1 then return; end if;
  v_gender:=public.tim_fix23_student_gender_scope(btrim(p_reg_id));
  if coalesce(v_gender,'') not in ('boys','girls') then return query select null::text,''::text; return; end if;
  select s.prac_group,s.group_name into v_rec from public.tim_students s where s.reg_id=btrim(p_reg_id) limit 1;
  return query select coalesce(public.tim_fix23_prac_int(v_rec.prac_group),public.tim_fix23_prac_int(v_rec.group_name))::text,
    case when v_gender='girls' then 'A' else 'B' end;
end $$;
revoke execute on function public.tim_fix12_student_scope(text) from public,anon,authenticated;
create or replace function public.tim_bundle96_default_batch96() returns uuid
language sql security definer set search_path=public as $$
  select b.id from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id
  where c.name='كلية الطب البشري' and b.name='الدفعة 11' limit 1 $$;
create or replace function public.tim_bundle96_student_batch96(p_reg_id text) returns uuid
language sql security definer set search_path=public as $$
  select coalesce((select s.batch_id72 from public.tim_students s
    where s.reg_id=btrim(coalesce(p_reg_id,'')) limit 1),public.tim_bundle96_default_batch96()) $$;
revoke execute on function public.tim_bundle96_default_batch96() from public,anon,authenticated;
revoke execute on function public.tim_bundle96_student_batch96(text) from public,anon,authenticated;
-- 27/28 list/submit batch patches; scores own-batch.
select pg_temp.tim96_patch('public.tim_list_quizzes(text,text)','/*tim96list*/',
 'where\s+q\.scope_kind\s*=\s*''all''(.*)(string_to_array\(public\.tim_fix23_canon_scope23\(''mixed'',\s*q\.scope_value\),\s*'',''\)\)\)\))\s+order\s+by\s+q\.created_at',
 $r$where /*tim96list*/ coalesce(q.batch_id73,public.tim_bundle96_default_batch96()) is not distinct from public.tim_bundle96_student_batch96(p_reg_id) and (q.scope_kind='all'\1\2) order by q.created_at$r$);
select pg_temp.tim96_patch('public.tim_submit_quiz(text,text,uuid,jsonb)','/*tim96sub*/',
 'if\s+not\s+found\s+then\s+return\s+jsonb_build_object\(''ok'',\s*false,\s*''error'',\s*''quiz_not_found''\);\s+end\s+if;',
 $r$if not found then return jsonb_build_object('ok',false,'error','quiz_not_found'); end if;
  /*tim96sub*/ if coalesce(v_quiz.batch_id73,public.tim_bundle96_default_batch96()) is distinct from public.tim_bundle96_student_batch96(p_reg_id) then return jsonb_build_object('ok',false,'error','quiz_not_in_scope'); end if;$r$);
select pg_temp.tim96_patch('public.tim_submit_quiz(text,text,uuid,jsonb)','/*tim96ans*/',
 '\(reg_id,\s*quiz_id,\s*score,\s*total,\s*official,\s*quiz_version\)',
 $r$(reg_id,quiz_id,score,total,official,quiz_version,answers) /*tim96ans*/$r$);
select pg_temp.tim96_patch('public.tim_submit_quiz(text,text,uuid,jsonb)','/*tim96ans2*/',
 'coalesce\(v_quiz\.version,\s*1\)\);',
 $r$coalesce(v_quiz.version,1),p_answers); /*tim96ans2*/$r$);
create or replace function public.tim_my_quiz_scores(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  select coalesce(jsonb_agg(row_json order by quiz_id),'[]'::jsonb) into v_items from (
    select jsonb_build_object('quiz_id',a.quiz_id,'best',max(a.score) filter(where a.official),
      'official_score',max(a.score) filter(where a.official),
      'official_total',max(a.total) filter(where a.official),
      'practice_best',max(a.score) filter(where not a.official),
      'total',max(a.total) filter(where a.official),'attempts',count(*)) as row_json,a.quiz_id
    from public.tim_quiz_attempts a join public.tim_quizzes q on q.id=a.quiz_id
    where a.reg_id=btrim(p_reg_id)
      and coalesce(q.batch_id73,public.tim_bundle96_default_batch96())
          is not distinct from public.tim_bundle96_student_batch96(p_reg_id)
    group by a.quiz_id) s;
  return v_items; end $$;
grant execute on function public.tim_my_quiz_scores(text,text) to anon,authenticated;
-- 29/30 job uniqueness.
create or replace function public.tim_bundle96_norm_job96(p_job text) returns text
language sql immutable as $$ select nullif(regexp_replace(
  translate(btrim(coalesce(p_job,'')),'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789'),'[\s-]','','g'),'') $$;
revoke execute on function public.tim_bundle96_norm_job96(text) from public,anon,authenticated;
create or replace function public.tim_fix23_job_unique_guard23() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_norm text:=public.tim_bundle96_norm_job96(new.job_number);
begin
  new.job_number:=v_norm;
  if v_norm is not null then
    perform pg_advisory_xact_lock(hashtext('tim-job96:'||v_norm));
    if exists(select 1 from public.tim_google_users g where lower(g.email)<>lower(new.email)
      and public.tim_bundle96_norm_job96(g.job_number)=v_norm) then
      raise exception 'duplicate_job_number' using errcode='unique_violation'; end if;
  end if; return new; end $$;
drop trigger if exists tim_fix23_job_unique23 on public.tim_google_users;
create trigger tim_fix23_job_unique23 before insert or update of job_number,email on public.tim_google_users for each row execute function public.tim_fix23_job_unique_guard23();
do $$ declare v_dup int; begin
  select count(*) into v_dup from (select public.tim_bundle96_norm_job96(job_number) j
    from public.tim_google_users where public.tim_bundle96_norm_job96(job_number) is not null
    group by 1 having count(*)>1) d;
  if v_dup=0 then create unique index if not exists tim_bundle96_job_uidx96
    on public.tim_google_users(public.tim_bundle96_norm_job96(job_number))
    where public.tim_bundle96_norm_job96(job_number) is not null;
  else raise notice 'bundle96: % duplicate job group(s); resolve before index, trigger still guards',v_dup; end if;
end $$;
create or replace function public.tim_bundle96_job_check96(p_code text,p_job text,p_exclude_email text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_norm text:=public.tim_bundle96_norm_job96(p_job);
begin
  if v_actor is null or coalesce(v_actor->>'kind','') not in ('super','admin') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  return jsonb_build_object('ok',true,'normalized',coalesce(v_norm,''),
    'taken',v_norm is not null and exists(select 1 from public.tim_google_users g
      where public.tim_bundle96_norm_job96(g.job_number)=v_norm
        and lower(g.email)<>lower(btrim(coalesce(p_exclude_email,'')))),
    'duplicate_groups',(select count(*) from (select public.tim_bundle96_norm_job96(job_number) j
      from public.tim_google_users where public.tim_bundle96_norm_job96(job_number) is not null
      group by 1 having count(*)>1) d),
    'index_present',exists(select 1 from pg_indexes
      where schemaname='public' and indexname='tim_bundle96_job_uidx96'));
end $$;
grant execute on function public.tim_bundle96_job_check96(text,text,text) to anon,authenticated;
-- Verification: bogus refuse/empty.
select 'list bogus' as check_name,(select count(*)::text from public.tim_google_list_users('bogus-dummy')) as result
union all select 'upsert bogus',public.tim_google_admin_upsert('bogus-dummy','{"email":"bogus96@example.com","role":"Admin","name":"x"}'::jsonb)->>'error'
union all select 'delete bogus',public.tim_delete_user_atomic23('bogus-dummy','bogus96@example.com')->>'error'
union all select 'can_manage rep->doctor',public.tim_admin_can_manage('Representative','Student','Doctor')::text
union all select 'can_manage rep->admin',public.tim_admin_can_manage('Representative','Student','Admin')::text
union all select 'can_manage rep doctor target',public.tim_admin_can_manage('Representative','Doctor',null)::text
union all select 'quiz-list bogus',public.tim_list_quizzes('00000000','bogus-dummy')->>'error'
union all select 'quiz-submit bogus',public.tim_submit_quiz('00000000','bogus-dummy','00000000-0000-0000-0000-000000000000','[]'::jsonb)->>'error'
union all select 'scores bogus',public.tim_my_quiz_scores('00000000','bogus-dummy')->>'error'
union all select 'job-check bogus',public.tim_bundle96_job_check96('bogus-dummy','1024','')->>'error'
union all select 'duplicate job groups',(select count(*)::text from (select public.tim_bundle96_norm_job96(job_number) j from public.tim_google_users where public.tim_bundle96_norm_job96(job_number) is not null group by 1 having count(*)>1) d)
union all select 'job index present',(select count(*)::text from pg_indexes where schemaname='public' and indexname='tim_bundle96_job_uidx96');
