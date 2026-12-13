-- SQL #71 Bundle82 Rep = Admin except Settings/colleges/code-rotation. Parent after #70.

-- Gender scope for student data remains where existing functions enforce it.

create or replace function public.tim82_admin_like(p_code text) returns boolean language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin return coalesce(v->>'kind','') in ('super','admin','rep') or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') in ('Super Admin','Admin'); end; $$;

revoke execute on function public.tim82_admin_like(text) from public,anon,authenticated;



-- from tim_bundle_a1_lecture_correction.sql
create or replace function public.tim_a1_list_corrections(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_items jsonb;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if found then
    if not public.tim_a1_can_manage(v_actor, f) then
      return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
    end if;
  elsif coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'action', c.action,
           'actor_role', c.actor_role, 'actor_name', c.actor_name,
           'created_at', c.created_at) order by c.created_at desc),
         '[]'::jsonb)
    into v_items
    from public.tim_lecture_corrections c
   where c.lecture_id = p_id;
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;

grant execute on function public.tim_a1_list_corrections(text,uuid) to anon,authenticated;

-- from tim_bundle_b1_health.sql
create or replace function public.tim_b1_health(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_missing text[];
  v_all_rotated boolean := null;
  v_codes_version int := null;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;

  select coalesce(array_agg(s order by s), '{}') into v_missing
    from unnest(array['sched-theo-A', 'sched-theo-B'] ||
      (select array_agg('sched-prac-' || g) from generate_series(1, 19) g)) s
   where not exists (select 1 from public.tim_published_schedule p
                      where p.id = s);

  if to_regclass('public.tim_codes_rotation_state') is not null then
    execute 'select array[''super'', ''admin'', ''doctor'', ''student'']
                    <@ coalesce(rotated_roles, ''{}'')
               from public.tim_codes_rotation_state where id = ''official'''
      into v_all_rotated;
  end if;
  select codes_version into v_codes_version
    from public.tim_access_codes where id = 'official';

  return jsonb_build_object(
    'ok', true,
    'server_time', now(),
    'students', (select count(*) from public.tim_students),
    'closed_rows', (select count(*) from public.tim_students s
                     where public.tim_fix23_student_gender_scope(s.reg_id) = ''),
    'duplicate_reg_ids', (select count(*) from (
        select university_id from public.tim_roster94
         where btrim(coalesce(university_id, '')) <> ''
         group by university_id having count(*) > 1) d),
    'duplicate_job_numbers', (select count(*) from (
        select job_number from public.tim_google_users
         where btrim(coalesce(job_number, '')) <> ''
         group by job_number having count(*) > 1) d),
    'google_users', (select count(*) from public.tim_google_users),
    'google_by_role', (select coalesce(jsonb_object_agg(role, n), '{}'::jsonb)
        from (select role, count(*) n from public.tim_google_users
               group by role) r),
    'doctors', (select count(*) from public.tim_doctor_accounts
                 where coalesce(active, true)),
    'doctors_no_groups', (select count(*) from public.tim_doctor_accounts
        where coalesce(active, true)
          and btrim(coalesce(prac_group, '')) = ''
          and btrim(coalesce(theo_groups, '')) = ''),
    'lecture_files', (select count(*) from public.tim_lecture_files),
    'lecture_expired', (select count(*) from public.tim_lecture_files
                         where created_at < now() - interval '48 hours'),
    'lecture_bytes', (select coalesce(sum(size_bytes), 0)
                        from public.tim_lecture_files),
    'last_lecture_at', (select max(created_at) from public.tim_lecture_files),
    'attendance_sheets', (select count(*) from public.tim_attendance_sheets),
    'last_sheet_at', (select max(updated_at) from public.tim_attendance_sheets),
    'announcements_active', (select count(*) from public.tim_announcements
                              where expires_at > now()),
    'published_scopes', (select count(*) from public.tim_published_schedule
                          where id like 'sched-%'),
    'missing_scopes', to_jsonb(coalesce(v_missing, '{}')),
    'last_publish_at', (select max(updated_at) from public.tim_published_schedule),
    'results_rows', (select count(*) from public.tim_student_results),
    'audit_7d', (select count(*) from public.tim_audit_log
                  where created_at > now() - interval '7 days'),
    'failed_7d', (select count(*) from public.tim_audit_log
                   where created_at > now() - interval '7 days'
                     and action ilike '%fail%'),
    'codes_version', v_codes_version,
    'all_rotated', v_all_rotated);
end;
$$;

grant execute on function public.tim_b1_health(text) to anon,authenticated;

-- from tim_bundle_b4_backup_archive.sql
create or replace function public.tim_b4_archive_list(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'items', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'title', a.title, 'scope', a.scope,
      'created_by_name', a.created_by_name, 'created_by_role', a.created_by_role,
      'created_at', a.created_at, 'chars', length(a.body))
      order by a.created_at desc), '[]'::jsonb)
      from public.tim_b4_report_archive a
     where (v_a ->> 'kind') in ('super','admin','rep')
        or a.scope = (v_a ->> 'scope')));
end;
$$;

grant execute on function public.tim_b4_archive_list(text) to anon,authenticated;

-- from tim_bundle65_results_quiz.sql
create or replace function public.tim_bundle65_delete_all_results65(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code); v_deleted int; v_remaining int;
begin
  if v_actor is null or coalesce(v_actor->>'kind','') not in ('super','admin','rep') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  delete from public.tim_student_results;
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_student_results;
  perform public.tim_fix23_audit23(v_actor,'RESULTS_DELETE_ALL','rows '||v_deleted::text);
  return jsonb_build_object('ok', v_remaining=0, 'deleted', v_deleted,
    'remaining', v_remaining, 'verified_gone', v_remaining=0);
end; $$;

grant execute on function public.tim_bundle65_delete_all_results65(text) to anon,authenticated;

-- from tim_bundle78_global.sql
create or replace function public.tim_bundle75_anon_answer75(p_code text,p_id uuid,p_answer text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int; begin
 if coalesce(v_actor->>'kind','') not in ('super','admin','rep','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_answer,'')))<2 or length(p_answer)>1000 then return jsonb_build_object('ok',false,'error','bad_answer'); end if;
 update public.tim_anon_q75 set answer=left(btrim(p_answer),1000),answered_by=left(coalesce(v_actor->>'name',v_actor->>'kind'),80),answered_at=now() where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0); end; $$;

grant execute on function public.tim_bundle75_anon_answer75(text,uuid,text) to anon,authenticated;

-- from tim_bundle75_roadmap.sql
create or replace function public.tim_bundle75_office_add75(p_code text,p_doctor text,p_subject text,p_at timestamptz,p_cap int)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_id uuid; begin
 if coalesce(v_actor->>'kind','') not in ('super','admin','rep','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_doctor,'')))<2 or p_at is null or p_at<now() then return jsonb_build_object('ok',false,'error','bad_slot'); end if;
 insert into public.tim_office_slots75(doctor_name,subject,slot_at,capacity)
 values(btrim(p_doctor),left(btrim(coalesce(p_subject,'')),80),p_at,least(greatest(coalesce(p_cap,5),1),50)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_office_slots75 where id=v_id)); end; $$;

grant execute on function public.tim_bundle75_office_add75(text,text,text,timestamptz,int) to anon,authenticated;

-- from tim_bundle76_batch2.sql
create or replace function public.tim_bundle76_admin76(p_code text,p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int:=0; r jsonb; begin
 if coalesce(p_action,'') in ('promote','term_close','dean_schedule') then
  if coalesce(v_actor->>'kind','') not in ('super','admin','rep') and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') not in ('Super Admin','Admin') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 elsif not public.tim76_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if p_action='usage' then return jsonb_build_object('ok',true,'students',(select count(*) from public.tim_students),'refs',(select count(*) from public.tim_refs76),'support_open',(select count(*) from public.tim_support76 where status='open'),'essays',(select count(*) from public.tim_essays76),'qr_scans',(select count(*) from public.tim_qr_scans76));
 elsif p_action='audit' then return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('action',action,'details',details,'actor',actor_name,'at',created_at) order by created_at desc) from (select * from public.tim_audit_log order by created_at desc limit 50) a),'[]'::jsonb));
 elsif p_action='archive' then return jsonb_build_object('ok',true,'batches',coalesce((select jsonb_agg(jsonb_build_object('college',c.name,'batch',b.name)) from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id),'[]'::jsonb));
 elsif p_action='import' then
  for r in select * from jsonb_array_elements(coalesce(p_data->'rows','[]'::jsonb)) loop
   if btrim(coalesce(r->>'reg_id',''))<>'' and btrim(coalesce(r->>'name',''))<>'' then
    insert into public.tim_students(reg_id,name,group_name,theo_group,prac_group,batch,gender,updated_at) values(btrim(r->>'reg_id'),btrim(r->>'name'),coalesce(r->>'group_name',''),coalesce(r->>'theo_group',''),coalesce(r->>'prac_group',''),coalesce(r->>'batch',''),coalesce(r->>'gender',''),now())
    on conflict(reg_id) do update set name=excluded.name,updated_at=now(); v_n:=v_n+1; end if; end loop;
  return jsonb_build_object('ok',true,'imported',v_n);
 elsif p_action='promote' then
  update public.tim_students set batch_id72=(p_data->>'to_batch')::uuid where batch_id72=(p_data->>'from_batch')::uuid; get diagnostics v_n=row_count;
  return jsonb_build_object('ok',true,'promoted',v_n);
 elsif p_action in ('term_close','dean_schedule') then
  insert into public.tim_settings76(id,data) values(1,jsonb_build_object(p_action,p_data)) on conflict(id) do update set data=public.tim_settings76.data||jsonb_build_object(p_action,p_data),updated_at=now();
  perform public.tim_fix23_audit23(v_actor,upper(p_action),coalesce(p_data::text,''));
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_settings76 where id=1 and data ? p_action));
 end if;
 return jsonb_build_object('ok',false,'error','bad_action'); end; $$;

grant execute on function public.tim_bundle76_admin76(text,text,jsonb) to anon,authenticated;

-- from tim_bundle76_batch2.sql
create or replace function public.tim_bundle76_essay_mark76(p_code text,p_id uuid,p_score int,p_rubric text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_n int; begin
 if not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 update public.tim_essays76 set score=least(greatest(coalesce(p_score,0),0),100),rubric=left(btrim(coalesce(p_rubric,'')),1000) where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0); end; $$;

grant execute on function public.tim_bundle76_essay_mark76(text,uuid,int,text) to anon,authenticated;

-- from tim_bundle76_batch2.sql
create or replace function public.tim_bundle76_honor76(p_code text,p_reg_id text,p_reason text,p_approve boolean) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if coalesce(p_approve,false) and not public.tim76_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if not coalesce(p_approve,false) and not public.tim76_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 insert into public.tim_honor76(reg_id,name,reason,approved) select btrim(p_reg_id),coalesce((select name from public.tim_students where reg_id=btrim(p_reg_id)),''),left(btrim(coalesce(p_reason,'')),300),coalesce(p_approve,false) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'approved',coalesce(p_approve,false)); end; $$;

grant execute on function public.tim_bundle76_honor76(text,text,text,boolean) to anon,authenticated;

-- from tim_bundle77_audit.sql
create or replace function public.tim_bundle77_essay_queue77(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim77_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'reg_id',reg_id,'subject',subject,'prompt',prompt,'body',left(body,800),'score',score) order by created_at) from (select * from public.tim_essays76 where score is null order by created_at limit 50) e),'[]'::jsonb));
end; $$;

grant execute on function public.tim_bundle77_essay_queue77(text) to anon,authenticated;

-- from tim_bundle77_audit.sql
create or replace function public.tim_bundle77_health77(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim77_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,
  'db_bytes',(select coalesce(sum(pg_total_relation_size(c.oid)),0) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname like 'tim\_%' and c.relkind='r'),
  'limit_bytes',10737418240,
  'students',(select count(*) from public.tim_students),
  'lectures',(select count(*) from public.tim_lecture_files),
  'announcements',(select count(*) from public.tim_announcements),
  'sheets',(select count(*) from public.tim_attendance_sheets),
  'results',(select count(*) from public.tim_student_results),
  'quizzes',(select count(*) from public.tim_quizzes),
  'refs',(select count(*) from public.tim_refs76),
  'support_open',(select count(*) from public.tim_support76 where status='open'),
  'essays_unmarked',(select count(*) from public.tim_essays76 where score is null),
  'shared_pending',(select count(*) from public.tim_shared76 where not approved),
  'null_batch_lectures',(select count(*) from public.tim_lecture_files where batch_id73 is null),
  'null_batch_ann',(select count(*) from public.tim_announcements where batch_id73 is null),
  'null_batch_students',(select count(*) from public.tim_students where batch_id72 is null),
  'colleges',(select count(*) from public.tim_colleges72),
  'batches',(select count(*) from public.tim_batches72),
  'batches_list',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'college',c.name,'batch',b.name)) from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id),'[]'::jsonb));
end; $$;

grant execute on function public.tim_bundle77_health77(text) to anon,authenticated;

-- from tim_bundle_a2_hash_upgrade.sql
create or replace function public.tim_delete_lecture_file(
  p_code text,
  p_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_acct_name text;
  v_bound     boolean := false;
  f public.tim_lecture_files%rowtype;
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 account code (unchanged).
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and public.tim_code_verify(p_code, a.code_hash);
  exception when others then
    v_acct_name := null;
  end;
  -- FIX4: a live job-number session token proves the doctor named
  -- on the session row (minted only after the job number itself
  -- was proven). Only when no §67 account matched.
  if v_acct_name is null then
    begin
      select s.doctor_name into v_acct_name
        from public.tim_doctor_sessions s
       where s.token_hash = h
         and s.expires_at > now()
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code proves the
  -- doctor named on his google row. Only when nothing matched yet.
  if v_acct_name is null then
    begin
      select g.name into v_acct_name
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and public.tim_code_verify(p_code, g.personal_code_hash)
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  if r.super_hash is not null and public.tim_code_verify(p_code, r.super_hash) then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and public.tim_code_verify(p_code, r.admin_hash) then
    v_role := 'Admin';
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if v_bound and coalesce(f.doctor_name, '') is distinct from v_acct_name then
    return jsonb_build_object('ok', false, 'error', 'doctor_file_not_owned');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'id', p_id,
      'deleted_by', v_role, 'duplicate', true,
      'undo_until', f.undo_until);
  end if;
  v_actor := jsonb_build_object('kind',
      case when v_role = 'Super Admin' then 'super'
           when v_role = 'Admin' then 'admin' else 'doctor' end,
    'role', v_role,
    'name', coalesce(v_acct_name,
      case when v_role = 'Super Admin' then 'المشرف العام' else 'الإدارة' end),
    'email', '', 'scope', '');
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = v_role,
         deleted_by_name = v_actor ->> 'name',
         deleted_by_email = null
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id, 'delete', null,
    public.tim_a1_row_json(f));
  perform public.tim_a1_notice(v_actor, 'تم حذف محاضرة',
    'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
    coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.',
    coalesce(public.tim_a1_keys(coalesce(f.target_group, '')), '{}'));
  return jsonb_build_object('ok', true, 'id', p_id,
    'deleted_by', v_role, 'undo_until', f.undo_until);
end;
$$;

grant execute on function public.tim_delete_lecture_file(text,uuid) to anon,authenticated;

-- from tim_fix23_users_doctors.sql
create or replace function public.tim_doctor_delete_all23(
  p_code text, p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_target public.tim_google_users%rowtype;
  v_counts jsonb := '{}'::jsonb;
  v_n int;
  v_name_unique boolean;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if not public.tim_fix23_template_allows23(v_actor ->> 'role', 'canDelete') then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  if v_email = '' and v_name <> '' then
    select lower(g.email) into v_email
      from public.tim_google_users g
     where g.role = 'Doctor'
       and lower(btrim(coalesce(g.name, ''))) = lower(v_name)
     limit 2;
    if (select count(*) from public.tim_google_users g
         where g.role = 'Doctor'
           and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) <> 1 then
      v_email := '';
    end if;
  end if;
  if v_email <> '' then
    select * into v_target from public.tim_google_users
     where lower(email) = v_email;
    if found and coalesce(v_target.role, '') <> 'Doctor' then
      return jsonb_build_object('ok', false, 'error', 'not_a_doctor');
    end if;
    if v_name = '' then v_name := coalesce(v_target.name, ''); end if;
  end if;
  if v_email = '' and v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;
  select count(*) = 1 into v_name_unique
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_email <> '' then
    delete from public.tim_messages m
     where lower(coalesce(m.sender_email, '')) = v_email
        or lower(coalesce(m.recipient_email, '')) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n);
    delete from public.tim_quizzes q
     where lower(coalesce(q.created_by_email, '')) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('quizzes', v_n);
    update public.tim_student_results
       set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;
    delete from public.tim_doctor_sessions where lower(email) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('job_sessions', v_n);
    delete from public.tim_device_sessions where lower(email) = v_email;
    delete from public.tim_google_users where lower(email) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('google_rows', v_n);
  end if;
  if v_name <> '' and (v_email = '' or v_name_unique) then
    delete from public.tim_doctor_accounts a
     where lower(btrim(a.name)) = lower(v_name)
       and (v_email = ''
            or coalesce(lower(btrim(a.email)), '') in ('', v_email));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('accounts67', v_n);
  end if;
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_DELETE_ALL',
    coalesce(nullif(v_email, ''), v_name));
  return jsonb_build_object('ok', true, 'counts', v_counts,
    'verified_gone',
      (v_email = '' or not exists (
         select 1 from public.tim_google_users g
          where lower(g.email) = v_email))
      and (v_name = '' or not exists (
         select 1 from public.tim_doctor_accounts a
          where lower(btrim(a.name)) = lower(v_name)
            and (v_email = ''
                 or coalesce(lower(btrim(a.email)), '') in ('', v_email)))));
end;
$$;

grant execute on function public.tim_doctor_delete_all23(text,text,text) to anon,authenticated;

-- from tim_fix23_users_doctors.sql
create or replace function public.tim_doctor_divergence23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_rows jsonb;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by name), '[]'::jsonb)
    into v_rows
    from (
      select coalesce(g.name, a.name) as name,
             jsonb_build_object(
               'email', coalesce(lower(g.email), lower(a.email), ''),
               'name', coalesce(g.name, a.name),
               'subject', coalesce(g.subject, ''),
               'subjects', coalesce(a.subjects, '[]'::jsonb),
               'job_number', coalesce(g.job_number, ''),
               'doctor_type', coalesce(g.doctor_type, a.division, ''),
               'prac_group', coalesce(g.prac_group, a.prac_group, ''),
               'theo_groups', coalesce(g.theo_groups, a.theo_groups, ''),
               'active', coalesce(g.active, a.active, true),
               'issues', to_jsonb(array_remove(array[
                 case when g.email is null then 'no_google_row' end,
                 case when a.name is null then 'no_account67' end,
                 case when g.email is not null and a.name is not null
                           and lower(btrim(coalesce(g.name, '')))
                               <> lower(btrim(a.name))
                      then 'name_mismatch' end,
                 case when g.email is not null and a.name is not null
                           and (g.active is false) <> (a.active is false)
                      then 'active_mismatch' end,
                 case when g.email is not null
                           and public.tim_fix23_norm_job23(g.job_number) is null
                      then 'no_job_number' end,
                 case when g.email is not null and exists (
                        select 1 from public.tim_google_users g2
                         where lower(g2.email) <> lower(g.email)
                           and public.tim_fix23_norm_job23(g2.job_number)
                               = public.tim_fix23_norm_job23(g.job_number)
                           and public.tim_fix23_norm_job23(g.job_number)
                               is not null)
                      then 'duplicate_job_number' end
               ], null))
             ) as row_json
        from public.tim_google_users g
        left join lateral (
          select a.* from public.tim_doctor_accounts a
           where lower(btrim(coalesce(a.email, ''))) = lower(g.email)
              or (coalesce(btrim(a.email), '') = ''
                  and lower(btrim(a.name)) = lower(btrim(coalesce(g.name, ''))))
           limit 1) a on true
       where g.role = 'Doctor'
      union all
      select a.name,
             jsonb_build_object(
               'email', coalesce(lower(a.email), ''), 'name', a.name,
               'subject', '', 'subjects', coalesce(a.subjects, '[]'::jsonb),
               'job_number', '', 'doctor_type', coalesce(a.division, ''),
               'prac_group', coalesce(a.prac_group, ''),
               'theo_groups', coalesce(a.theo_groups, ''),
               'active', coalesce(a.active, true),
               'issues', to_jsonb(array['no_google_row']))
        from public.tim_doctor_accounts a
       where not exists (select 1 from public.tim_google_users g
                          where g.role = 'Doctor'
                            and (lower(btrim(coalesce(a.email, ''))) = lower(g.email)
                                 or (coalesce(btrim(a.email), '') = ''
                                     and lower(btrim(a.name))
                                         = lower(btrim(coalesce(g.name, ''))))))
    ) t;
  return jsonb_build_object('ok', true, 'rows', v_rows,
    'count', jsonb_array_length(v_rows));
end;
$$;

grant execute on function public.tim_doctor_divergence23(text) to anon,authenticated;

-- from tim_fix23_users_doctors.sql
create or replace function public.tim_doctor_save_all23(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_name text := btrim(coalesce(p_row ->> 'name', ''));
  v_old_name text := btrim(coalesce(p_row ->> 'old_name', ''));
  v_subjects text[];
  v_job text := public.tim_fix23_norm_job23(p_row ->> 'job_number');
  v_type text := lower(btrim(coalesce(p_row ->> 'doctor_type', '')));
  v_prac text;
  v_theo text;
  v_prev public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_active boolean;
  v_google jsonb;
  v_account jsonb;
  v_division text;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Cell 72: template permission enforced server-side.
  select * into v_prev from public.tim_google_users
   where lower(email) = v_email;
  v_has_prev := found;
  if not public.tim_fix23_template_allows23(
       v_actor ->> 'role', case when v_has_prev then 'canEdit' else 'canAdd' end) then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'doctor_email_required');
  end if;
  if (select count(*) from public.tim_google_users g
       where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  if v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_required');
  end if;
  select coalesce(array_agg(distinct btrim(x)), '{}') into v_subjects
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_row -> 'subjects') = 'array'
           then p_row -> 'subjects'
           else jsonb_build_array(coalesce(p_row ->> 'subject', '')) end) x
   where btrim(x) <> '';
  if coalesce(array_length(v_subjects, 1), 0) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
  end if;
  if v_job is null then
    return jsonb_build_object('ok', false, 'error', 'job_number_required');
  end if;
  if coalesce(v_type, '') not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
  end if;
  if v_type in ('prac', 'both') then
    v_prac := public.tim_fix23_canon_groups23('prac', p_row ->> 'prac_group');
    if v_prac is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_prac := '';
  end if;
  if v_type in ('theo', 'both') then
    v_theo := public.tim_fix23_canon_groups23('theo', p_row ->> 'theo_groups');
    if v_theo is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_theo := '';
  end if;
  -- Role conversion needs explicit confirmation (cell 76).
  if v_has_prev and coalesce(v_prev.role, '') <> 'Doctor'
     and coalesce((p_row ->> 'confirm_conversion')::boolean, false) is not true then
    return jsonb_build_object('ok', false,
      'error', 'role_conversion_requires_confirm');
  end if;
  if v_has_prev and coalesce(v_prev.role, '') = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Job uniqueness, normalized, whole refusal (cell 77). An inactive
  -- doctor's number still blocks reuse — named, never silent.
  if exists (select 1 from public.tim_google_users g
              where lower(g.email) <> v_email
                and public.tim_fix23_norm_job23(g.job_number) = v_job) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  -- Same-name section-67 ambiguity: an account with this name bound
  -- to a DIFFERENT email is never merged into this doctor.
  if exists (select 1 from public.tim_doctor_accounts a
              where lower(btrim(a.name)) = lower(v_name)
                and coalesce(lower(btrim(a.email)), '') <> ''
                and lower(btrim(a.email)) <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name)
     and exists (select 1 from public.tim_doctor_accounts a
                  where lower(btrim(a.name)) = lower(v_name)
                    and coalesce(lower(btrim(a.email)), '') <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  -- Active: omitted preserves; explicit boolean only (cell 78).
  if p_row ? 'active' and jsonb_typeof(p_row -> 'active') = 'boolean' then
    v_active := (p_row ->> 'active')::boolean;
  elsif p_row ? 'active' then
    return jsonb_build_object('ok', false, 'error', 'bad_active');
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_division := v_type;
  -- Google row (subject = first subject; full list lives in §67 +
  -- catalog, both written below/from the verified row).
  insert into public.tim_google_users
    (email, role, subject, name, linked_student_id, active,
     job_number, doctor_type, prac_group, theo_groups, rep_scope,
     first_seen, last_seen, updated_at)
  values (v_email, 'Doctor', v_subjects[1], v_name, null, v_active,
          v_job, case when v_type = 'both' then coalesce(nullif(v_prev.doctor_type, ''), 'prac') else v_type end,
          v_prac, v_theo, null, now(), now(), now())
  on conflict (email) do update set
    role = 'Doctor',
    subject = excluded.subject,
    name = excluded.name,
    linked_student_id = null,
    active = excluded.active,
    job_number = excluded.job_number,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = null,
    updated_at = now();
  -- Section-67 account: rename migrates the name-keyed row.
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name) then
    update public.tim_doctor_accounts a
       set name = v_name, updated_at = now()
     where lower(btrim(a.name)) = lower(v_old_name)
       and (coalesce(lower(btrim(a.email)), '') = ''
            or lower(btrim(a.email)) = v_email);
  end if;
  insert into public.tim_doctor_accounts
    (name, subjects, division, active, prac_group, theo_groups, email,
     created_at, updated_at)
  values (v_name, to_jsonb(v_subjects), v_division, v_active,
          nullif(v_prac, ''), nullif(v_theo, ''), v_email, now(), now())
  on conflict (name) do update set
    subjects = excluded.subjects,
    division = excluded.division,
    active = excluded.active,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    email = excluded.email,
    updated_at = now();
  -- Disable revokes sessions immediately (cell 78); the trigger in
  -- section 5 covers every other write path too.
  if v_active is false then
    delete from public.tim_doctor_sessions where lower(email) = v_email;
    delete from public.tim_device_sessions where lower(email) = v_email;
  end if;
  select jsonb_build_object(
           'email', lower(g.email), 'name', g.name, 'role', g.role,
           'subject', g.subject, 'job_number', g.job_number,
           'doctor_type', g.doctor_type, 'prac_group', g.prac_group,
           'theo_groups', g.theo_groups, 'active', g.active,
           'code_changed_at', g.code_changed_at)
    into v_google
    from public.tim_google_users g where lower(g.email) = v_email;
  select jsonb_build_object(
           'name', a.name, 'subjects', a.subjects,
           'division', a.division, 'active', a.active,
           'prac_group', coalesce(a.prac_group, ''),
           'theo_groups', coalesce(a.theo_groups, ''),
           'email', coalesce(a.email, ''),
           'has_code', a.code_hash is not null,
           'code_changed_at', a.code_changed_at)
    into v_account
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_SAVE_ALL',
    v_email || ' subjects=' || array_to_string(v_subjects, ','));
  return jsonb_build_object('ok', true, 'google', v_google,
    'account', v_account,
    'verified', v_google is not null and v_account is not null
      and coalesce(v_google ->> 'job_number', '') = v_job
      and coalesce(v_account ->> 'email', '') = v_email);
end;
$$;

grant execute on function public.tim_doctor_save_all23(text,jsonb) to anon,authenticated;

-- from tim_fix23_users_doctors.sql
create or replace function public.tim_duplicate_reg_ids23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_rows jsonb;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by reg_id), '[]'::jsonb)
    into v_rows
    from (
      select s.reg_id,
             jsonb_build_object(
               'reg_id', s.reg_id,
               'students', jsonb_agg(jsonb_build_object(
                 'name', s.name, 'gender', s.gender,
                 'theo_group', s.theo_group, 'prac_group', s.prac_group,
                 'group_name', s.group_name) order by s.name),
               'linked_emails', coalesce((
                 select jsonb_agg(lower(g.email) order by lower(g.email))
                   from public.tim_google_users g
                  where g.linked_student_id = s.reg_id), '[]'::jsonb)
             ) as row_json
        from public.tim_students s
       where nullif(btrim(coalesce(s.reg_id, '')), '') is not null
       group by s.reg_id
      having count(*) > 1
    ) t;
  return jsonb_build_object('ok', true, 'rows', v_rows,
    'count', jsonb_array_length(v_rows));
end;
$$;

grant execute on function public.tim_duplicate_reg_ids23(text) to anon,authenticated;

-- from tim_fix23_messaging_users.sql
create or replace function public.tim_google_admin_upsert(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_prev public.tim_google_users%rowtype;
  v_saved public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_role text;
  v_new_role text;
  v_final_role text;
  v_link text;
  v_job text;
  v_scope text;
  v_name text;
  v_subject text;
  v_doctor_type text;
  v_prac text;
  v_theo text;
  v_active boolean;
begin
  if v_actor is null or v_actor ->> 'kind' not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  v_role := coalesce(v_prev.role, 'Student');
  v_new_role := nullif(btrim(coalesce(p_row ->> 'role', '')), '');
  if v_new_role = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'no_google_super_admin');
  end if;
  if v_new_role is not null and v_new_role not in ('Student', 'Representative', 'Doctor', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  v_final_role := coalesce(v_new_role, v_role);
  -- Self-lockout first: nobody demotes/deactivates their own
  -- proven row (named honestly, not a generic forbidden).
  if lower(coalesce(v_actor ->> 'email', '')) = v_email
     and (v_final_role <> v_role
          or (p_row ? 'active' and (p_row ->> 'active') in ('false', 'f'))) then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if not public.tim_admin_can_manage(v_actor ->> 'role', v_role, v_new_role) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Active: omitted preserves; explicit must be a real boolean.
  if p_row ? 'active' then
    if jsonb_typeof(p_row -> 'active') = 'boolean' then
      v_active := (p_row ->> 'active')::boolean;
    elsif (p_row ->> 'active') in ('true', 'false') then
      v_active := (p_row ->> 'active')::boolean;
    else
      return jsonb_build_object('ok', false, 'error', 'bad_active');
    end if;
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_name is null then v_name := v_prev.name; end if;
  if v_final_role in ('Doctor', 'Representative', 'Admin')
     and coalesce(btrim(v_name), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'name_required');
  end if;
  -- Rep scope: required for a Rep, one ACTIVE seat per gender.
  if p_row ? 'rep_scope' then
    v_scope := nullif(btrim(coalesce(p_row ->> 'rep_scope', '')), '');
  else
    v_scope := v_prev.rep_scope;
  end if;
  if v_final_role = 'Representative' then
    if v_scope is null or v_scope not in ('boys', 'girls') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
    if v_active and exists (select 1 from public.tim_google_users g
                             where g.role = 'Representative'
                               and g.rep_scope = v_scope
                               and g.active is distinct from false
                               and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_taken');
    end if;
  else
    v_scope := null;
  end if;
  -- Link: omitted preserves, explicit empty clears. Doctor/Admin
  -- rows never carry a student link.
  if p_row ? 'linked_student_id' then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  if v_final_role in ('Doctor', 'Admin') then v_link := null; end if;
  if v_link is not null then
    if (select count(*) from public.tim_students st where st.reg_id = v_link) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not exists (select 1 from public.tim_students st where st.reg_id = v_link) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'regid_taken');
    end if;
    if v_link is distinct from v_prev.linked_student_id
       and exists (select 1 from public.tim_google_users g
                    where g.linked_student_id = v_link
                      and coalesce(btrim(g.personal_code_hash), '') <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
    if v_final_role = 'Representative'
       and public.tim_fix23_student_gender_scope(v_link) <> v_scope then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
  end if;
  -- Doctor assignment: subject + job + type + groups, canonical.
  if p_row ? 'job_number' then
    v_job := nullif(regexp_replace(btrim(coalesce(p_row ->> 'job_number', '')), '[\s-]', '', 'g'), '');
  else
    v_job := v_prev.job_number;
  end if;
  if v_final_role = 'Doctor' then
    v_subject := nullif(regexp_replace(btrim(coalesce(
      case when p_row ? 'subject' then p_row ->> 'subject' else v_prev.subject end, '')),
      '\s+', ' ', 'g'), '');
    if v_subject is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
    end if;
    if v_job is null then
      return jsonb_build_object('ok', false, 'error', 'job_number_required');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.job_number is not null
                  and regexp_replace(g.job_number, '[\s-]', '', 'g') = v_job
                  and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'job_number_taken');
    end if;
    v_doctor_type := nullif(btrim(coalesce(
      case when p_row ? 'doctor_type' then p_row ->> 'doctor_type'
           else v_prev.doctor_type end, '')), '');
    if v_doctor_type not in ('prac', 'theo') then
      return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
    end if;
    if v_doctor_type = 'prac' then
      v_prac := public.tim_fix23_canon_groups23('prac',
        case when p_row ? 'prac_group' then p_row ->> 'prac_group'
             else v_prev.prac_group end);
      if v_prac is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_theo := null;
    else
      v_theo := public.tim_fix23_canon_groups23('theo',
        case when p_row ? 'theo_groups' then p_row ->> 'theo_groups'
             else v_prev.theo_groups end);
      if v_theo is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_prac := null;
    end if;
  else
    v_subject := null; v_job := null; v_doctor_type := null;
    v_prac := null; v_theo := null;
  end if;

  insert into public.tim_google_users
    (email, role, subject, name, active, linked_student_id,
     first_seen, last_seen, code_changed_at, job_number,
     job_verified_at, doctor_type, prac_group, theo_groups, rep_scope,
     unlinked_at, updated_at)
  values
    (v_email, v_final_role, v_subject, v_name, v_active, v_link,
     coalesce(v_prev.first_seen, now()),
     v_prev.last_seen,
     v_prev.code_changed_at,
     v_job,
     case when v_job is distinct from v_prev.job_number then null
          else v_prev.job_verified_at end,
     v_doctor_type, v_prac, v_theo, v_scope,
     case when v_link is null and v_prev.linked_student_id is not null
          then now() else v_prev.unlinked_at end,
     now())
  on conflict (email) do update set
    role = excluded.role,
    subject = excluded.subject,
    name = excluded.name,
    active = excluded.active,
    linked_student_id = excluded.linked_student_id,
    job_number = excluded.job_number,
    job_verified_at = excluded.job_verified_at,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = excluded.rep_scope,
    unlinked_at = excluded.unlinked_at,
    updated_at = now()
  returning * into v_saved;
  perform public.tim_fix23_audit23(v_actor, 'USER_UPSERT',
    v_email || ' role ' || v_final_role
      || coalesce(' scope ' || v_scope, '')
      || coalesce(' reg ' || v_link, ''));
  return jsonb_build_object('ok', true, 'email', v_email, 'verified', true,
    'row', jsonb_build_object(
      'email', v_saved.email, 'role', v_saved.role,
      'subject', v_saved.subject, 'name', v_saved.name,
      'active', v_saved.active,
      'linked_student_id', v_saved.linked_student_id,
      'job_number', v_saved.job_number,
      'job_verified_at', v_saved.job_verified_at,
      'doctor_type', v_saved.doctor_type,
      'prac_group', v_saved.prac_group,
      'theo_groups', v_saved.theo_groups,
      'rep_scope', v_saved.rep_scope));
end;
$$;

grant execute on function public.tim_google_admin_upsert(text,jsonb) to anon,authenticated;

select 'admin76 bogus' as check_name, public.tim_bundle76_admin76('bogus-dummy','usage','{}'::jsonb) ->> 'error' as result
union all select 'health77 bogus', public.tim_bundle77_health77('bogus-dummy') ->> 'error'
union all select 'honor bogus', public.tim_bundle76_honor76('bogus-dummy','27120034','تفوق',true) ->> 'error'
union all select 'anon answer bogus', public.tim_bundle75_anon_answer75('bogus-dummy','00000000-0000-0000-0000-000000000000','جواب') ->> 'error'
union all select 'office add bogus', public.tim_bundle75_office_add75('bogus-dummy','دكتور','X',now()+interval '1 day',5) ->> 'error'
union all select 'rep helper bogus', public.tim82_admin_like('bogus-dummy')::text;
