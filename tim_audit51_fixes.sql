-- =====================================================================
-- TRUST IN MED — Fix 51 (SQL #51): full-audit fixes 2026-12-13.
-- Parent runs AFTER #50, in order. Worker did NOT run it.
-- Redefinitions only, signatures compatible, NULL-safe gates
-- (coalesce/is null, never bare <> on a nullable value).
-- Bogus/empty/null verification at the end (dummy credentials).
-- =====================================================================

-- ---- helpers (revoked: internal only) --------------------------------
-- Lecture visibility for list/get: Admin/SA all; bound doctor his
-- assigned groups + ملزمة ALL; shared Doctor code ALL only; Rep own
-- gender + ALL; scopeless/unassigned/unknown target = invisible.
create or replace function public.tim_audit51_lecture_visible(
  p_actor jsonb, p_row public.tim_lecture_files)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_kind text := coalesce(p_actor ->> 'kind', '');
  v_keys text[] := public.tim_a1_keys(coalesce(p_row.target_group, ''));
begin
  if p_actor is null then return false; end if;
  if v_kind in ('super', 'admin') then return true; end if;
  if v_keys is null then return false; end if;
  if v_kind = 'doctor-shared' then return v_keys = array['ALL']; end if;
  if v_kind = 'doctor' and v_keys = array['ALL'] then return true; end if;
  if v_kind in ('doctor', 'rep') then
    return public.tim_a1_scope_error(p_actor, v_keys, null) = '';
  end if;
  return false;
end;
$$;
revoke execute on function public.tim_audit51_lecture_visible(jsonb, public.tim_lecture_files)
  from public, anon, authenticated;

-- A doctor's job number from proven identity (email first, then a
-- name carried by exactly one active doctor row across both stores).
create or replace function public.tim_audit51_doctor_job(p_actor jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(coalesce(p_actor ->> 'email', ''));
  v_name text := btrim(coalesce(p_actor ->> 'name', ''));
  v_job text;
  v_n int;
begin
  if v_email <> '' then
    select nullif(btrim(coalesce(g.job_number, '')), '') into v_job
      from public.tim_google_users g
     where lower(g.email) = v_email and g.role = 'Doctor'
       and g.active is distinct from false
     limit 1;
    if v_job is not null then return v_job; end if;
  end if;
  if v_name = '' then return null; end if;
  select (select count(*) from public.tim_google_users g
           where g.role = 'Doctor' and g.active is distinct from false
             and lower(btrim(coalesce(g.name, ''))) = lower(v_name))
       + (select count(*) from public.tim_doctor_accounts a
           where a.active is distinct from false
             and lower(btrim(coalesce(a.name, ''))) = lower(v_name)
             and not exists (select 1 from public.tim_google_users g2
                              where g2.role = 'Doctor'
                                and lower(g2.email) = lower(coalesce(a.email, ''))))
    into v_n;
  if v_n <> 1 then return null; end if;
  select nullif(btrim(coalesce(g.job_number, '')), '') into v_job
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and lower(btrim(coalesce(g.name, ''))) = lower(v_name)
   limit 1;
  return v_job;
end;
$$;
revoke execute on function public.tim_audit51_doctor_job(jsonb)
  from public, anon, authenticated;

-- True only when exactly one active doctor (both stores) has the name.
create or replace function public.tim_audit51_name_unique(p_name text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_n int;
begin
  if btrim(coalesce(p_name, '')) = '' then return false; end if;
  select (select count(*) from public.tim_google_users g
           where g.role = 'Doctor' and g.active is distinct from false
             and lower(btrim(coalesce(g.name, ''))) = lower(btrim(p_name)))
       + (select count(*) from public.tim_doctor_accounts a
           where a.active is distinct from false
             and lower(btrim(coalesce(a.name, ''))) = lower(btrim(p_name))
             and not exists (select 1 from public.tim_google_users g2
                              where g2.role = 'Doctor'
                                and lower(g2.email) = lower(coalesce(a.email, ''))))
    into v_n;
  return v_n = 1;
end;
$$;
revoke execute on function public.tim_audit51_name_unique(text)
  from public, anon, authenticated;

create or replace function public.tim_doctor_change_own_code(
  p_name text, p_current text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_hash text := lower(btrim(coalesce(p_new_hash, '')));
  v_a record;
  v_n int;
  v_actor jsonb;
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  v_proven boolean := false;
begin
  if public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  select a.name, a.code_hash, a.active, a.email into v_a
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_a.active is false then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_a.code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_a.code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  -- FIX 51: no code set yet — the NAME alone never claims the
  -- account. Proven identity required: a job-session / bound-doctor
  -- credential in p_current matching this doctor, a Google JWT
  -- whose email is this doctor's, or an Admin/Super Admin actor.
  if v_a.code_hash is null then
    v_actor := public.tim_fix23_actor23(btrim(coalesce(p_current, '')));
    v_proven := coalesce(v_actor ->> 'kind', '') in ('super', 'admin')
      or (coalesce(v_actor ->> 'kind', '') = 'doctor'
          and ((coalesce(btrim(v_a.email), '') <> ''
                and lower(coalesce(v_actor ->> 'email', '')) = lower(v_a.email))
               or lower(btrim(coalesce(v_actor ->> 'name', ''))) = lower(v_name)))
      or (v_jwt is not null and coalesce(btrim(v_a.email), '') <> ''
          and v_jwt = lower(v_a.email));
    if not coalesce(v_proven, false) then
      return jsonb_build_object('ok', false, 'error', 'identity_proof_required');
    end if;
  end if;
  if public.tim_a2_doctor_hash_taken(v_hash, v_name, '') then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = v_hash, code_changed_at = now(), updated_at = now()
   where lower(btrim(a.name)) = lower(v_name);
  delete from public.tim_doctor_sessions ds
   where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(v_name)
      or (coalesce(btrim(v_a.email), '') <> ''
          and lower(ds.email) = lower(v_a.email));
  if coalesce(btrim(v_a.email), '') <> '' then
    delete from public.tim_device_sessions where lower(email) = lower(v_a.email);
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'section67', 'Doctor', v_name,
          nullif(lower(coalesce(v_a.email, '')), ''));
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_doctor_accounts a
     where lower(btrim(a.name)) = lower(v_name)
       and a.code_changed_at is not null));
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text) to anon, authenticated;

create or replace function public.tim_doctor_change_own_code(
  p_name text, p_current text, p_new_hash text, p_new_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_a record;
  v_n int;
  v_actor jsonb;
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  v_proven boolean := false;
begin
  if btrim(coalesce(p_new_code, '')) = ''
     or public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  select a.name, a.code_hash, a.active, a.email into v_a
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_a.active is false then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_a.code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_a.code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  -- FIX 51: no code set yet — the NAME alone never claims the
  -- account. Proven identity required: a job-session / bound-doctor
  -- credential in p_current matching this doctor, a Google JWT
  -- whose email is this doctor's, or an Admin/Super Admin actor.
  if v_a.code_hash is null then
    v_actor := public.tim_fix23_actor23(btrim(coalesce(p_current, '')));
    v_proven := coalesce(v_actor ->> 'kind', '') in ('super', 'admin')
      or (coalesce(v_actor ->> 'kind', '') = 'doctor'
          and ((coalesce(btrim(v_a.email), '') <> ''
                and lower(coalesce(v_actor ->> 'email', '')) = lower(v_a.email))
               or lower(btrim(coalesce(v_actor ->> 'name', ''))) = lower(v_name)))
      or (v_jwt is not null and coalesce(btrim(v_a.email), '') <> ''
          and v_jwt = lower(v_a.email));
    if not coalesce(v_proven, false) then
      return jsonb_build_object('ok', false, 'error', 'identity_proof_required');
    end if;
  end if;
  if public.tim_a2_doctor_code_taken(btrim(p_new_code), v_name, '') then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = public.tim_code_hash_new(btrim(p_new_code)),
         code_changed_at = now(), updated_at = now()
   where lower(btrim(a.name)) = lower(v_name);
  delete from public.tim_doctor_sessions ds
   where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(v_name)
      or (coalesce(btrim(v_a.email), '') <> ''
          and lower(ds.email) = lower(v_a.email));
  if coalesce(btrim(v_a.email), '') <> '' then
    delete from public.tim_device_sessions where lower(email) = lower(v_a.email);
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'section67', 'Doctor', v_name,
          nullif(lower(coalesce(v_a.email, '')), ''));
  return jsonb_build_object('ok', true, 'verified',
    public.tim_doctor_login(btrim(p_new_code)) is not null);
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text, text) to anon, authenticated;

create or replace function public.tim_list_lecture_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_items jsonb;
begin
  -- FIX 51: scoped per proven actor (see helper); a read never
  -- hard-deletes (purge is not a list side effect).
  if coalesce(v_actor ->> 'kind', '') not in
       ('super', 'admin', 'rep', 'doctor', 'doctor-shared') then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'lec_num',     f.lec_num
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
         and f.created_at > now() - interval '48 hours'
         and public.tim_audit51_lecture_visible(v_actor, f)
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_lecture_files(text) to anon, authenticated;

create or replace function public.tim_get_lecture_file(
  p_code text,
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  f public.tim_lecture_files%rowtype;
begin
  if coalesce(v_actor ->> 'kind', '') not in
       ('super', 'admin', 'rep', 'doctor', 'doctor-shared') then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- FIX 51: same scope as the list; out-of-scope = not found.
  if not public.tim_audit51_lecture_visible(v_actor, f) then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64,
    'division',    f.division,
    'target_group', f.target_group,
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name
  );
end;
$$;
grant execute on function public.tim_get_lecture_file(text, uuid) to anon, authenticated;

create or replace function public.tim_upload_lecture_file(
  p_code        text,
  p_subject     text,
  p_title       text,
  p_doctor      text,
  p_batch       text,
  p_target_date text,
  p_start_time  text,
  p_file_name   text,
  p_mime        text,
  p_data_base64 text,
  p_division    text,
  p_target_group text,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_role text;
  v_bound boolean := false;
  v_acct_name text;
  v_acct_subjects jsonb := '[]'::jsonb;
  v_acct_division text := 'both';
  v_bytes bytea;
  v_size int;
  v_id uuid;
  v_div text;
  v_target_group text;
  v_labels text[];
  v_keys text[] := '{}';
  v_label text;
  v_key text;
  v_record_role text;
  v_up_name text;
  v_up_email text;
  v_up_job text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to upload');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  v_div := case
    when lower(trim(coalesce(p_division, ''))) in
      ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
    when lower(trim(coalesce(p_division, ''))) in
      ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
    else null
  end;
  v_target_group := nullif(trim(coalesce(p_target_group, '')), '');
  if v_target_group is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_required');
  end if;

  -- FIX 21: validate EVERY label before anything is stored.
  v_labels := string_to_array(v_target_group, '|');
  foreach v_label in array v_labels loop
    v_label := btrim(v_label);
    if v_label = '' then
      return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
    end if;
    v_key := public.tim_fx1_target_key(v_label);
    if v_key is null then
      return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
    end if;
    if v_key ~ '^[0-9]+$' and (v_key::int < 1 or v_key::int > 19) then
      return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
    end if;
    if not (v_key = any (v_keys)) then
      v_keys := v_keys || v_key;
    end if;
  end loop;
  -- 'All' (ملزمة, everyone) only as the sole label: a mixed
  -- "All | Practical Group 05" is ambiguous and refused, never
  -- silently widened to everyone or narrowed to one group.
  if 'ALL' = any (v_keys) and array_length(v_keys, 1) > 1 then
    return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
  end if;

  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;
  v_role := v_actor ->> 'role';
  v_bound := coalesce((v_actor ->> 'bound')::boolean, false);
  v_acct_name := v_actor ->> 'bound_name';
  v_acct_subjects := coalesce(v_actor -> 'bound_subjects', '[]'::jsonb);
  v_acct_division := coalesce(v_actor ->> 'bound_division', 'both');
  v_record_role := v_actor ->> 'record_role';
  v_up_name := v_actor ->> 'name';
  v_up_email := v_actor ->> 'email';
  v_up_job := v_actor ->> 'job_number';
  if v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;

  -- FIX 51: the shared Doctor code proves no identity — refused
  -- always (was: only when a doctor account existed).
  if v_role = 'Doctor' and not v_bound then
    return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
  end if;
  -- FIX 51: bound doctor = assigned groups + assigned subject,
  -- never All (scope helper), subject required and valid.
  if v_bound then
    if nullif(trim(coalesce(p_subject, '')), '') is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
    if public.tim_a1_scope_error(
         jsonb_build_object('kind', 'doctor', 'role', 'Doctor',
           'email', coalesce(v_up_email, ''), 'name', coalesce(v_acct_name, '')),
         v_keys, trim(p_subject)) <> '' then
      return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
    end if;
  end if;

  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;

  if v_bound then
    p_doctor := v_acct_name;
  end if;

  if v_bound then
    if nullif(trim(coalesce(p_subject, '')), '') is not null then
      if v_acct_subjects is null
         or jsonb_typeof(v_acct_subjects) <> 'array'
         or not (v_acct_subjects @> jsonb_build_array(trim(p_subject))) then
        return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
      end if;
    end if;
    if v_div is not null
       and v_acct_division in ('prac', 'theo')
       and v_acct_division <> v_div then
      return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
    end if;
    -- FIX 21: EVERY key must be inside the assignment. 'All' is
    -- never an assigned group (tim_fx1_group_allowed refuses it),
    -- and a key of the other division is refused, as before.
    foreach v_key in array v_keys loop
      if v_div = 'prac' and v_key in ('A', 'B') then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
      if v_div = 'theo' and v_key ~ '^[0-9]+$' then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
      if not public.tim_fx1_group_allowed(
          case when v_key in ('A', 'B') then v_actor -> 'theo_groups'
               else v_actor -> 'prac_groups'
          end,
          v_key) then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
    end loop;
  end if;

  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role,
     division, target_group,
     uploaded_by_name, uploaded_by_email, uploaded_by_job_number)
  values
    (nullif(trim(coalesce(p_subject, '')), ''),
     nullif(trim(coalesce(p_title, '')), ''),
     nullif(trim(coalesce(p_doctor, '')), ''),
     nullif(trim(coalesce(p_batch, '')), ''),
     nullif(trim(coalesce(p_target_date, '')), ''),
     nullif(trim(coalesce(p_start_time, '')), ''),
     coalesce(nullif(trim(coalesce(p_file_name, '')), ''), 'lecture.pdf'),
     coalesce(nullif(trim(coalesce(p_mime, '')), ''), 'application/pdf'),
     v_size,
     p_data_base64,
     v_record_role,
     v_div,
     v_target_group,
     v_up_name, v_up_email, v_up_job)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size,
    'uploaded_by_role', v_record_role, 'uploaded_by_name', v_up_name,
    'uploaded_by_email', v_up_email, 'uploaded_by_job_number', v_up_job,
    'division', v_div, 'target_group', v_target_group);
end;
$$;
grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;

-- FIX 51: the 12-arg overload was an unscoped bypass — it now
-- delegates to the scoped 13-arg body (no actor hint).
create or replace function public.tim_upload_lecture_file(
  p_code text, p_subject text, p_title text, p_doctor text,
  p_batch text, p_target_date text, p_start_time text, p_file_name text,
  p_mime text, p_data_base64 text, p_division text, p_target_group text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.tim_upload_lecture_file(p_code, p_subject, p_title,
    p_doctor, p_batch, p_target_date, p_start_time, p_file_name,
    p_mime, p_data_base64, p_division, p_target_group, null);
end;
$$;
grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;

-- FIX 51: roster overrides — staff / bound doctor all, Rep own
-- gender only; shared Student/Doctor codes prove nothing here.
create or replace function public.tim_get_roster_overrides(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
  v_scope text := coalesce(v_actor ->> 'scope', '');
  v_lo int; v_hi int; v_theo text;
  v_items jsonb;
begin
  if v_kind not in ('super', 'admin', 'doctor', 'rep') then
    return '[]'::jsonb;
  end if;
  if v_kind = 'rep' and v_scope not in ('boys', 'girls') then
    return '[]'::jsonb;
  end if;
  v_lo := case when v_scope = 'boys' then 10 else 1 end;
  v_hi := case when v_scope = 'boys' then 19 else 9 end;
  v_theo := case when v_scope = 'boys' then 'B' else 'A' end;
  select coalesce(jsonb_agg(row_json order by created_at, id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('action', o.action, 'data', o.data,
               'created_at', o.created_at) as row_json,
             o.created_at as created_at, o.id as id
        from public.tim_roster_overrides o
       where v_kind in ('super', 'admin', 'doctor')
          or (coalesce(o.data ->> 'group', '') ~ '^[0-9]{1,2}$'
              and (o.data ->> 'group')::int between v_lo and v_hi)
          or upper(btrim(coalesce(o.data ->> 'group', ''))) = v_theo
          or coalesce(o.data ->> 'gender', '') =
               case when v_scope = 'boys' then 'ذكر' else 'أنثى' end
       order by o.created_at, o.id
       limit 5000
    ) q;
  return v_items;
end;
$$;
grant execute on function public.tim_get_roster_overrides(text) to anon, authenticated;

-- Same scoping for the JWT Rep reader (was: every override).
create or replace function public.tim_rep_get_roster_overrides()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(nullif(auth.jwt() ->> 'email', ''));
  v_scope text; v_lo int; v_hi int; v_theo text; v_items jsonb;
begin
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  select g.rep_scope into v_scope from public.tim_google_users g
   where lower(g.email) = v_email and g.role = 'Representative'
     and g.active is distinct from false
   limit 1;
  if coalesce(v_scope, '') not in ('boys', 'girls') then
    return '[]'::jsonb;
  end if;
  v_lo := case when v_scope = 'boys' then 10 else 1 end;
  v_hi := case when v_scope = 'boys' then 19 else 9 end;
  v_theo := case when v_scope = 'boys' then 'B' else 'A' end;
  select coalesce(jsonb_agg(row_json order by created_at, id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('action', o.action, 'data', o.data,
               'created_at', o.created_at) as row_json,
             o.created_at as created_at, o.id as id
        from public.tim_roster_overrides o
       where (coalesce(o.data ->> 'group', '') ~ '^[0-9]{1,2}$'
              and (o.data ->> 'group')::int between v_lo and v_hi)
          or upper(btrim(coalesce(o.data ->> 'group', ''))) = v_theo
          or coalesce(o.data ->> 'gender', '') =
               case when v_scope = 'boys' then 'ذكر' else 'أنثى' end
       order by o.created_at, o.id
       limit 5000
    ) q;
  return v_items;
end;
$$;
grant execute on function public.tim_rep_get_roster_overrides() to anon, authenticated;

create or replace function public.tim_fx1_resolve_actor(
  p_code text,
  p_actor_email text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_bound boolean := false;
  v_acct_name text;
  v_acct_subjects jsonb := '[]'::jsonb;
  v_acct_division text := 'both';
  v_email text := lower(btrim(coalesce(p_actor_email, '')));
  v_g_name text;
  v_g_role text;
  v_g_job text;
  v_g_prac text;
  v_g_theo text;
  v_found boolean := false;
  v_record_role text;
  v_name text;
  v_job text;
  v_prac text[] := '{}'::text[];
  v_theo text[] := '{}'::text[];
  v_sess_name text;
  v_sess_subjects jsonb;
  v_sess_division text;
  v_sess_email text;
  v_pc_name text;
  v_pc_subject text;
  v_pc_email text;
  v_bound_email text := '';
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  v_hint_proven boolean := false;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role is null then
    begin
      select a.name, a.subjects, a.division
        into v_acct_name, v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active and a.code_hash is not null
         and public.tim_code_verify(p_code, a.code_hash);
      if found then
        v_role := 'Doctor';
        v_bound := true;
      end if;
    exception when others then
      v_acct_name := null;
      v_bound := false;
    end;
  end if;
  -- PHASE2-C: a live job-number session token binds the doctor
  -- exactly like a §67 private code. The session row's email is
  -- server-proven (it was minted after the job-number proof), so
  -- it drives the Google-row lookup below — the client hint is
  -- never trusted for the binding.
  if v_role is null then
    begin
      select s.doctor_name, s.subjects, s.division, s.email
        into v_sess_name, v_sess_subjects, v_sess_division, v_sess_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(btrim(p_code))
         and s.expires_at > now()
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_sess_name;
        v_acct_subjects := coalesce(v_sess_subjects, '[]'::jsonb);
        v_acct_division := coalesce(v_sess_division, 'both');
        v_email := lower(btrim(v_sess_email));
        v_bound_email := v_email;
      end if;
    exception when others then
      v_bound := false;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code binds him
  -- the same way (his google row proves name/subject/email, which
  -- drive the group lookup below).
  if v_role is null then
    begin
      select g.name, g.subject, g.email
        into v_pc_name, v_pc_subject, v_pc_email
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and public.tim_code_verify(p_code, g.personal_code_hash)
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_pc_name;
        v_acct_subjects := case when nullif(btrim(coalesce(v_pc_subject, '')), '') is not null
                                then jsonb_build_array(btrim(v_pc_subject)) else '[]'::jsonb end;
        v_email := lower(btrim(v_pc_email));
        v_bound_email := v_email;
      end if;
    exception when others then
      v_bound := false;
    end;
  end if;
  -- FIX 51: bound private-code account email is proven identity.
  if v_bound and v_bound_email = '' and v_acct_name is not null then
    select lower(btrim(coalesce(a.email, ''))) into v_bound_email
      from public.tim_doctor_accounts a
     where a.active and lower(btrim(a.name)) = lower(btrim(v_acct_name))
     limit 1;
    v_bound_email := coalesce(v_bound_email, '');
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  -- FIX 51: the email hint is used ONLY when proven — it equals
  -- the Google JWT email or the bound doctor's proven email. An
  -- unproven hint discloses no name/role/job/groups and stamps
  -- no attribution (email/job return null below).
  v_hint_proven := v_email <> ''
    and ((v_jwt is not null and v_email = v_jwt)
         or (v_bound_email <> '' and v_email = v_bound_email));
  if not v_hint_proven and not v_bound then v_email := ''; end if;
  if v_hint_proven then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and lower(g.email) = v_email
       limit 1;
      v_found := found;
    exception when others then
      v_found := false;
    end;
  end if;
  -- Bound doctor with no email match: fall back to the Google row
  -- for the same person, matched by account NAME (Doctor rows only).
  if not v_found and v_bound and v_acct_name is not null then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and g.role = 'Doctor'
         and lower(btrim(coalesce(g.name, ''))) = lower(btrim(v_acct_name))
       limit 1;
      v_found := found;
      if v_found then v_email := ''; end if; -- email NOT proven by this match
    exception when others then
      v_found := false;
    end;
  end if;

  if v_found then
    v_prac := public.tim_fx1_parse_list(v_g_prac);
    v_theo := public.tim_fx1_parse_list(v_g_theo);
    -- Normalise group keys for comparison ('05' -> '5').
    v_prac := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_prac) as x);
    v_theo := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_theo) as x);
  end if;

  -- Stored role: the Google row's role when one matched (this is
  -- what makes a Representative on the Admin code honest), with
  -- the Super Admin guard; else the code's role.
  v_record_role := v_role;
  if v_found and v_g_role is not null and v_g_role <> '' then
    if not (v_g_role = 'Super Admin' and v_role <> 'Super Admin') then
      v_record_role := v_g_role;
    end if;
  end if;
  if v_bound then v_record_role := 'Doctor'; end if;

  -- Stored name: bound account name first, else the Google row's
  -- name; never a client string, never a generic role label.
  v_name := null;
  if v_bound and v_acct_name is not null then
    v_name := v_acct_name;
  elsif v_found and nullif(btrim(coalesce(v_g_name, '')), '') is not null then
    v_name := btrim(v_g_name);
  end if;
  v_job := null;
  if v_found and nullif(btrim(coalesce(v_g_job, '')), '') is not null then
    v_job := btrim(v_g_job);
  end if;

  return jsonb_build_object(
    'ok', true,
    'role', v_role,
    'record_role', v_record_role,
    'name', v_name,
    'email', case when v_found and v_email <> '' then v_email else null end,
    'job_number', v_job,
    'bound', v_bound,
    'bound_name', v_acct_name,
    'bound_subjects', coalesce(v_acct_subjects, '[]'::jsonb),
    'bound_division', coalesce(v_acct_division, 'both'),
    'prac_groups', to_jsonb(v_prac),
    'theo_groups', to_jsonb(v_theo)
  );
end;
$$;
revoke execute on function public.tim_fx1_resolve_actor(text, text) from public, anon, authenticated;

create or replace function public.tim_a1_soft_delete_lecture(
  p_code text, p_id uuid, p_reason text default 'delete',
  p_new_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_reason text := case when coalesce(p_reason, '') in ('undo_publish', 'replace')
                        then coalesce(p_reason, '') else 'delete' end;
  v_new_keys text[];
  v_notice_keys text[] := '{}';
  v_keys text[];
  v_err text;
  v_scopes text[];
  v_new public.tim_lecture_files%rowtype;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if not public.tim_a1_can_manage(v_actor, f) then
    return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'duplicate', true,
      'lecture', public.tim_a1_row_json(f));
  end if;
  if v_reason = 'undo_publish'
     and f.created_at < now() - interval '15 minutes' then
    return jsonb_build_object('ok', false, 'error', 'undo_window_expired');
  end if;
  v_keys := public.tim_a1_keys(coalesce(f.target_group, ''));
  if v_keys is not null then
    v_err := public.tim_a1_scope_error(v_actor, v_keys, null);
    if v_err <> '' then
      return jsonb_build_object('ok', false, 'error', v_err);
    end if;
  end if;
  -- FIX 51: a replace notice may name the NEW row's groups only
  -- when the actor may manage that row AND it is in his scope —
  -- checked BEFORE the delete/notice, never after.
  if v_reason = 'replace' and p_new_id is not null then
    select * into v_new from public.tim_lecture_files n
     where n.id = p_new_id and n.deleted_at is null;
    if not found
       or not public.tim_a1_can_manage(v_actor, v_new) then
      return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
    end if;
    v_new_keys := public.tim_a1_keys(coalesce(v_new.target_group, ''));
    if v_new_keys is null
       or public.tim_a1_scope_error(v_actor, v_new_keys, null) <> '' then
      return jsonb_build_object('ok', false, 'error', 'scope_not_assigned');
    end if;
  end if;
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = v_actor ->> 'role',
         deleted_by_name = v_actor ->> 'name',
         deleted_by_email = nullif(coalesce(v_actor ->> 'email', ''), '')
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id,
    case when v_reason = 'replace' then 'replace_delete' else v_reason end,
    null, public.tim_a1_row_json(f));
  if v_reason = 'replace' then
    -- Replace flow: the new row is already live; students get ONE
    -- correction notice scoped old ∪ new, never a delete alarm.
    if v_keys is not null then v_notice_keys := v_keys; end if;
    if p_new_id is not null then
      if v_new_keys is not null then
        select coalesce(array_agg(distinct x), '{}') into v_notice_keys
          from unnest(v_notice_keys || v_new_keys) x;
      end if;
    end if;
    v_scopes := public.tim_a1_notice(v_actor, 'تم تصحيح محاضرة',
      'تم استبدال ملف محاضرة «' || coalesce(f.title, f.file_name, '') ||
      '» (' || coalesce(f.subject, '') ||
      ') بالنسخة الصحيحة — افتح المكتبة لعرضها.',
      v_notice_keys);
  else
    v_scopes := public.tim_a1_notice(v_actor,
      case when v_reason = 'undo_publish' then 'تم سحب محاضرة'
           else 'تم حذف محاضرة' end,
      'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
      coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.' ||
      ' إن نُشرت بالخطأ فالنسخة الصحيحة تصل من صاحبها.',
      coalesce(v_keys, '{}'));
  end if;
  return jsonb_build_object('ok', true, 'duplicate', false,
    'lecture', public.tim_a1_row_json(f),
    'notice_scopes', to_jsonb(v_scopes));
end;
$$;
grant execute on function public.tim_a1_soft_delete_lecture(text, uuid, text, uuid) to anon, authenticated;

create or replace function public.tim_b3_doctor_timeline(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_name text := btrim(coalesce(v_actor ->> 'name', ''));
  v_job text;
  v_name_unique boolean;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email = '' and v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
  end if;
  -- FIX 51: identity = email / job number; name only when exactly
  -- one active doctor carries it.
  v_job := public.tim_audit51_doctor_job(v_actor);
  v_name_unique := public.tim_audit51_name_unique(v_name);
  return jsonb_build_object(
    'ok', true,
    'doctor', jsonb_build_object('name', v_name, 'email', v_email),
    'lectures', (select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', f.id, 'subject', f.subject, 'title', f.title,
              'target_group', f.target_group, 'target_date', f.target_date,
              'created_at', f.created_at,
              'expired', f.created_at < now() - interval '48 hours',
              'opens', (select count(*) from public.tim_lecture_opens o
                         where o.file_id = f.id::text),
              'unique_devices', null) as row_json,
            f.created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
         and f.created_at > now() - interval '48 hours'
         and ((v_email <> '' and lower(coalesce(f.uploaded_by_email, '')) = v_email)
          or (coalesce(v_job, '') <> ''
              and btrim(coalesce(f.uploaded_by_job_number, '')) = v_job)
          or (v_name_unique and coalesce(f.uploaded_by_email, '') = ''
              and btrim(coalesce(f.doctor_name, '')) = v_name))
       order by f.created_at desc limit 50) s),
    'sheets', (select coalesce(jsonb_agg(row_json order by session_date desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', sh.id, 'subject', sh.subject, 'kind', sh.kind,
              'grp', sh.grp, 'lecture_key', sh.lecture_key,
              'session_date', sh.session_date,
              'present', case when jsonb_typeof(sh.payload -> 'present') = 'array'
                              then jsonb_array_length(sh.payload -> 'present') else 0 end,
              'absent', case when jsonb_typeof(sh.payload -> 'absent') = 'array'
                             then jsonb_array_length(sh.payload -> 'absent') else 0 end)
              as row_json,
            sh.session_date
        from public.tim_attendance_sheets sh
       where (v_email <> '' and lower(coalesce(sh.saved_by_email, '')) = v_email)
          or (v_name_unique and coalesce(sh.saved_by_email, '') = ''
              and btrim(coalesce(sh.saved_by_name, '')) = v_name)
       order by sh.session_date desc, sh.updated_at desc limit 30) s));
end;
$$;
grant execute on function public.tim_b3_doctor_timeline(text) to anon, authenticated;

create or replace function public.tim_b3_clone_draft(
  p_code text, p_sheet_id uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_name text := btrim(coalesce(v_actor ->> 'name', ''));
  v_mode text := coalesce(nullif(btrim(coalesce(p_mode, '')), ''), 'structure');
  sh record;
  v_mine boolean;
  v_job text;
  v_name_unique boolean;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_mode not in ('structure', 'absent_yesterday') then
    return jsonb_build_object('ok', false, 'error', 'bad_mode');
  end if;
  if p_sheet_id is null then
    return jsonb_build_object('ok', false, 'error', 'sheet_required');
  end if;
  select * into sh from public.tim_attendance_sheets where id = p_sheet_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'sheet_not_found');
  end if;
  v_job := public.tim_audit51_doctor_job(v_actor); -- job_number identity
  v_name_unique := public.tim_audit51_name_unique(v_name);
  v_mine := (v_email <> '' and lower(coalesce(sh.saved_by_email, '')) = v_email)
         or (v_name_unique and coalesce(sh.saved_by_email, '') = ''
             and btrim(coalesce(sh.saved_by_name, '')) = v_name);
  if not coalesce(v_mine, false) then
    -- Or: his assigned subject + assigned group (doctor account row).
    select exists (
      select 1 from public.tim_doctor_accounts d
       where coalesce(d.active, true)
         and ((v_email <> '' and lower(coalesce(d.email, '')) = v_email)
           or (v_name_unique and btrim(coalesce(d.name, '')) = v_name))
         and exists (select 1 from jsonb_array_elements_text(
                       coalesce(d.subjects, '[]'::jsonb)) s
                      where lower(btrim(s)) = lower(btrim(sh.subject)))
         and ((sh.kind = 'prac' and public.tim_fix22_parse_prac_groups(
                 coalesce(d.prac_group, '')) @> to_jsonb(sh.grp))
           or (sh.kind = 'theo' and public.tim_fix22_parse_theo_groups(
                 coalesce(d.theo_groups, '')) @> to_jsonb(sh.grp)))
    ) into v_mine;
  end if;
  if not coalesce(v_mine, false) then
    return jsonb_build_object('ok', false, 'error', 'sheet_not_yours');
  end if;
  return jsonb_build_object(
    'ok', true,
    'mode', v_mode,
    'source', jsonb_build_object(
      'id', sh.id, 'subject', sh.subject, 'kind', sh.kind, 'grp', sh.grp,
      'lecture_key', sh.lecture_key, 'session_date', sh.session_date),
    'absent_keys', case when v_mode = 'absent_yesterday'
                        then coalesce(sh.payload -> 'absent', '[]'::jsonb)
                        else '[]'::jsonb end,
    'roster', (select coalesce(jsonb_agg(row_json order by prac, name), '[]'::jsonb)
      from (select jsonb_build_object(
              'key', 'g' || public.tim_fix23_prac_int(st.prac_group)::text
                     || '|' || st.name,
              'name', st.name, 'reg_id', st.reg_id,
              'prac', public.tim_fix23_prac_int(st.prac_group)) as row_json,
            public.tim_fix23_prac_int(st.prac_group) as prac,
            st.name
        from public.tim_students st
       where public.tim_fix23_student_gender_scope(st.reg_id) <> ''
         and public.tim_fix23_prac_int(st.prac_group) is not null
         and ((sh.kind = 'prac'
               and public.tim_fix23_prac_int(st.prac_group)::text = sh.grp)
           or (sh.kind = 'theo'
               and public.tim_fix22_theo_letter(st.theo_group,
                     public.tim_fix23_prac_int(st.prac_group),
                     st.gender) = sh.grp))
       order by prac, st.name) s));
end;
$$;
grant execute on function public.tim_b3_clone_draft(text, uuid, text) to anon, authenticated;

create or replace function public.tim_b2_rep_today(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_scope text := coalesce(v_actor ->> 'scope', '');
  v_theo text;
  v_lo int;
  v_hi int;
  v_own_scopes text[];
  v_missing text[];
begin
  if coalesce(v_actor ->> 'kind', '') <> 'rep' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_scope not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  v_theo := case when v_scope = 'boys' then 'B' else 'A' end;
  v_lo := case when v_scope = 'boys' then 10 else 1 end;
  v_hi := case when v_scope = 'boys' then 19 else 9 end;
  v_own_scopes := array['sched-theo-' || v_theo] ||
    (select array_agg('sched-prac-' || g order by g)
       from generate_series(v_lo, v_hi) g);

  select coalesce(array_agg(s order by s), '{}') into v_missing
    from unnest(v_own_scopes) s
   where not exists (select 1 from public.tim_published_schedule p
                      where p.id = s);

  return jsonb_build_object(
    'ok', true,
    'scope', v_scope,
    'theo', v_theo,
    'server_time', now(),
    'students', (select count(*) from public.tim_students s
                  where public.tim_fix23_student_gender_scope(s.reg_id) = v_scope),
    'published', (select coalesce(jsonb_agg(jsonb_build_object(
        'scope', p.id, 'updated_at', p.updated_at, 'payload', p.payload)
        order by p.id), '[]'::jsonb)
      from public.tim_published_schedule p where p.id = any (v_own_scopes)),
    'missing_scopes', to_jsonb(coalesce(v_missing, '{}')),
    'lectures_recent', (select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', f.id, 'subject', f.subject, 'title', f.title,
              'doctor_name', f.doctor_name, 'target_group', f.target_group,
              'target_date', f.target_date, 'created_at', f.created_at) as row_json,
            f.created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
         and f.created_at > now() - interval '48 hours'
         and (public.tim_fx1_target_keys(f.target_group) && array['ALL', v_theo]
              or exists (select 1
                           from unnest(public.tim_fx1_target_keys(f.target_group)) k
                          where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))
       order by f.created_at desc limit 20) s),
    'sheets_today', (select count(*) from public.tim_attendance_sheets sh
      where sh.session_date = (now() at time zone 'Asia/Aden')::date
        and ((sh.kind = 'theo' and sh.grp = v_theo)
          or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
              and sh.grp::int between v_lo and v_hi))),
    'sheets_recent', (select coalesce(jsonb_agg(row_json order by session_date desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'subject', sh.subject, 'kind', sh.kind, 'grp', sh.grp,
              'lecture_key', sh.lecture_key, 'session_date', sh.session_date,
              'present', case when jsonb_typeof(sh.payload -> 'present') = 'array'
                              then jsonb_array_length(sh.payload -> 'present') else 0 end,
              'absent', case when jsonb_typeof(sh.payload -> 'absent') = 'array'
                             then jsonb_array_length(sh.payload -> 'absent') else 0 end)
              as row_json,
            sh.session_date
        from public.tim_attendance_sheets sh
       where (sh.kind = 'theo' and sh.grp = v_theo)
          or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
              and sh.grp::int between v_lo and v_hi)
       order by sh.session_date desc, sh.updated_at desc limit 15) s),
    'chase', (select coalesce(jsonb_agg(row_json order by pct, name), '[]'::jsonb)
      from (select jsonb_build_object(
              'name', st.name, 'reg_id', st.reg_id,
              'prac', public.tim_fix23_prac_int(st.prac_group),
              'held', agg.held, 'attended', agg.attended) as row_json,
            (agg.attended::numeric / agg.held) as pct,
            st.name
        from public.tim_students st
        join lateral (
          select count(*) as held,
                 count(*) filter (where exists (
                   select 1 from jsonb_each_text(
                     coalesce(sh.payload -> 'regIds', '{}'::jsonb)) e
                    where e.value = st.reg_id
                      and coalesce(sh.payload -> 'present', '[]'::jsonb)
                          @> to_jsonb(e.key))) as attended
            from public.tim_attendance_sheets sh
           where (sh.kind = 'theo' and sh.grp = v_theo)
              or (sh.kind = 'prac'
                  and sh.grp = public.tim_fix23_prac_int(st.prac_group)::text)
        ) agg on agg.held > 0
       where public.tim_fix23_student_gender_scope(st.reg_id) = v_scope
         and agg.attended::numeric / agg.held < 0.75
       order by pct, st.name limit 50) s));
end;
$$;
grant execute on function public.tim_b2_rep_today(text) to anon, authenticated;

create or replace function public.tim_b5_watchtower(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s jsonb := public.tim_b5_staff(p_code);
  v_scope text := coalesce(v_s ->> 'scope', '');
  v_theo text := coalesce(v_s ->> 'theo', '');
  v_lo int := coalesce((v_s ->> 'lo')::int, 1);
  v_hi int := coalesce((v_s ->> 'hi')::int, 19);
begin
  if not coalesce((v_s ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'scope', v_scope, 'feed', (
    select coalesce(jsonb_agg(row_json order by at desc), '[]'::jsonb)
      from (select row_json, at from (
        select jsonb_build_object('kind', 'lecture',
                 'title', coalesce(nullif(f.title, ''), f.subject, 'محاضرة'),
                 'scope', coalesce(f.target_group, ''), 'at', f.created_at,
                 'by', coalesce(f.uploaded_by_role, '')) as row_json,
               f.created_at as at
          from public.tim_lecture_files f
         where f.deleted_at is null
           and f.created_at > now() - interval '48 hours'
           and (v_scope = 'all'
             or public.tim_fx1_target_keys(f.target_group) && array['ALL', v_theo]
             or exists (select 1
                          from unnest(public.tim_fx1_target_keys(f.target_group)) k
                         where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'announcement', 'title', a.title,
                 'scope', coalesce(nullif(a.target_scope, ''), 'ALL'),
                 'at', a.created_at, 'by', coalesce(a.created_by_role, '')),
               a.created_at
          from public.tim_announcements a
         where a.created_at > now() - interval '14 days'
           and a.expires_at > now()
           and (v_scope = 'all'
             or coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
             or a.target_scope = 'theo-' || v_theo
             or (a.target_scope ~ '^prac-[0-9]{1,2}$'
                 and substring(a.target_scope from 6)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'schedule', 'title', 'نشر جدول ' || p.id,
                 'scope', p.id, 'at', p.updated_at,
                 'by', coalesce(p.published_by, '')),
               p.updated_at
          from public.tim_published_schedule p
         where p.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or p.id = 'sched-theo-' || v_theo
             or (p.id ~ '^sched-prac-[0-9]{1,2}$'
                 and substring(p.id from 12)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'sheet',
                 'title', sh.subject || ' ' || sh.lecture_key,
                 'scope', sh.kind || ' ' || sh.grp, 'at', sh.updated_at,
                 'by', coalesce(sh.saved_by_role, '')),
               sh.updated_at
          from public.tim_attendance_sheets sh
         where sh.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or (sh.kind = 'theo' and sh.grp = v_theo)
             or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
                 and sh.grp::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'audit', 'title', au.action,
                 'scope', '', 'at', au.created_at,
                 'by', coalesce(au.actor_role, '')),
               au.created_at
          from public.tim_audit_log au
         where v_scope = 'all'
           and au.created_at > now() - interval '14 days'
      ) feed
      order by at desc limit 50) s));
end;
$$;
grant execute on function public.tim_b5_watchtower(text) to anon, authenticated;

-- FIX 51 (#50): safe casts — wrong-typed prefs never throw.
create or replace function public.tim_c1_prefs_set(
  p_reg_id text, p_code text, p_prefs jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_clean jsonb; v_fs numeric; v_notif jsonb;
begin
  if coalesce(public.tim_ann_my_proof(p_reg_id, p_code), '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  if p_prefs is null or jsonb_typeof(p_prefs) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'bad_prefs'); end if;
  v_fs := case when jsonb_typeof(p_prefs -> 'fontScale') = 'number'
               then (p_prefs ->> 'fontScale')::numeric
               when coalesce(p_prefs ->> 'fontScale', '') ~ '^[0-9]{2,3}$'
               then (p_prefs ->> 'fontScale')::numeric else 100 end;
  v_notif := case when jsonb_typeof(p_prefs -> 'notif') = 'object'
                  then p_prefs -> 'notif' else '{}'::jsonb end;
  v_clean := jsonb_build_object(
    'fontScale', least(130, greatest(90, round(v_fs))),
    'dark', jsonb_typeof(p_prefs -> 'dark') = 'boolean'
            and (p_prefs ->> 'dark') = 'true',
    'notif', jsonb_build_object(
      'lecture', not (jsonb_typeof(v_notif -> 'lecture') = 'boolean'
                      and (v_notif ->> 'lecture') = 'false'),
      'announcement', not (jsonb_typeof(v_notif -> 'announcement') = 'boolean'
                      and (v_notif ->> 'announcement') = 'false'),
      'exam', not (jsonb_typeof(v_notif -> 'exam') = 'boolean'
                      and (v_notif ->> 'exam') = 'false'),
      'schedule', not (jsonb_typeof(v_notif -> 'schedule') = 'boolean'
                      and (v_notif ->> 'schedule') = 'false')));
  insert into public.tim_c1_student_prefs (reg_id, prefs, updated_at)
  values (btrim(p_reg_id), v_clean, now())
  on conflict (reg_id) do update set prefs = excluded.prefs, updated_at = now();
  return jsonb_build_object('ok', true, 'prefs', v_clean);
end;
$$;
grant execute on function public.tim_c1_prefs_set(text, text, jsonb) to anon, authenticated;

create or replace function public.tim_c3_fav_toggle(
  p_reg_id text, p_code text, p_file_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int; v_total int;
begin
  if coalesce(public.tim_ann_my_proof(p_reg_id, p_code), '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  if btrim(coalesce(p_file_id, '')) = '' or length(p_file_id) > 200 then
    return jsonb_build_object('ok', false, 'error', 'bad_file_id'); end if;
  delete from public.tim_c3_student_favs
   where reg_id = btrim(p_reg_id) and file_id = btrim(p_file_id);
  get diagnostics v_n = row_count;
  if v_n = 0 then
    -- FIX 51: favourite cap 200 per student.
    select count(*) into v_total from public.tim_c3_student_favs
     where reg_id = btrim(p_reg_id);
    if v_total >= 200 then
      return jsonb_build_object('ok', false, 'error', 'fav_cap_200');
    end if;
    insert into public.tim_c3_student_favs (reg_id, file_id)
    values (btrim(p_reg_id), btrim(p_file_id))
    on conflict do nothing;
    return jsonb_build_object('ok', true, 'fav', true);
  end if;
  return jsonb_build_object('ok', true, 'fav', false);
end;
$$;
grant execute on function public.tim_c3_fav_toggle(text, text, text) to anon, authenticated;

create or replace function public.tim_c5_error_log(
  p_code text, p_message text, p_build text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  -- FIX 51: shared Doctor code proves no identity; hourly cap.
  if coalesce(v_actor ->> 'kind', '') in ('', 'doctor-shared') then
    return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  if (select count(*) from public.tim_c5_error_log
       where actor_kind = v_actor ->> 'kind'
         and created_at > now() - interval '1 hour') >= 60 then
    return jsonb_build_object('ok', false, 'error', 'error_log_cap');
  end if;
  if btrim(coalesce(p_message, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'message_required'); end if;
  insert into public.tim_c5_error_log (actor_kind, message, build)
  values (v_actor ->> 'kind', left(p_message, 300), left(coalesce(p_build, ''), 40));
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_c5_error_log(text, text, text) to anon, authenticated;

create or replace function public.tim_b4_archive_save(
  p_code text, p_title text, p_scope text, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
  v_scope text := lower(btrim(coalesce(p_scope, '')));
  v_id uuid; v_n int;
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_scope not in ('boys', 'girls', 'all') then
    return jsonb_build_object('ok', false, 'error', 'bad_scope');
  end if;
  if (v_a ->> 'kind') = 'rep' and v_scope <> (v_a ->> 'scope') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if btrim(coalesce(p_title, '')) = '' or btrim(coalesce(p_body, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'title_and_body_required');
  end if;
  if length(p_body) > 200000 then
    return jsonb_build_object('ok', false, 'error', 'body_too_large');
  end if;
  -- FIX 51: archive save cap (500 rows per scope).
  select count(*) into v_n from public.tim_b4_report_archive
   where scope = v_scope;
  if v_n >= 500 then
    return jsonb_build_object('ok', false, 'error', 'archive_full');
  end if;
  insert into public.tim_b4_report_archive
    (title, scope, body, created_by_role, created_by_name, created_by_email)
  values (left(btrim(p_title), 200), v_scope, p_body,
          v_a ->> 'kind', v_a ->> 'name', v_a ->> 'email')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'scope', v_scope);
end;
$$;
grant execute on function public.tim_b4_archive_save(text, text, text, text) to anon, authenticated;

create or replace function public.tim_b4_archive_delete(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
  a record;
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select * into a from public.tim_b4_report_archive where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- FIX 51: Rep deletes only his own rows — non-empty email equality
  -- (empty = empty used to pass).
  if (v_a ->> 'kind') = 'rep'
     and (a.scope <> (v_a ->> 'scope')
          or btrim(coalesce(a.created_by_email, '')) = ''
          or btrim(coalesce(v_a ->> 'email', '')) = ''
          or lower(btrim(a.created_by_email)) <> lower(btrim(v_a ->> 'email'))) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_b4_report_archive where id = p_id;
  return jsonb_build_object('ok', true, 'deleted', p_id);
end;
$$;
grant execute on function public.tim_b4_archive_delete(text, uuid) to anon, authenticated;

-- 11) Internal helpers were callable by anon/authenticated.
revoke execute on function public.tim_a1_can_manage(jsonb, public.tim_lecture_files)
  from public, anon, authenticated;
revoke execute on function public.tim_a1_row_json(public.tim_lecture_files)
  from public, anon, authenticated;

-- =====================================================================
-- Verification (dummy credentials only): every result must be a
-- refusal (forbidden / invalid / identity_proof_required / []),
-- never data and never ok=true.
-- =====================================================================
select '51 doctor claim bogus refused' as check_name,
  public.tim_doctor_change_own_code('bogus-dummy-name', 'bogus-dummy-code',
    repeat('a', 64)) ->> 'error' as result
union all select '51 doctor claim null refused',
  public.tim_doctor_change_own_code(null, null, null, null) ->> 'error'
union all select '51 list bogus refused',
  public.tim_list_lecture_files('bogus-dummy-code') ->> 'error'
union all select '51 list null refused',
  public.tim_list_lecture_files(null) ->> 'error'
union all select '51 get bogus refused',
  public.tim_get_lecture_file('bogus-dummy-code', null) ->> 'error'
union all select '51 upload bogus refused',
  public.tim_upload_lecture_file('bogus-dummy-code', 's', 't', 'd', 'b',
    null, null, 'f.pdf', 'application/pdf', 'AAAA', 'prac',
    'Practical Group 17', null) ->> 'error'
union all select '51 overrides bogus empty',
  public.tim_get_roster_overrides('bogus-dummy-code')::text
union all select '51 overrides null empty',
  public.tim_get_roster_overrides(null)::text
union all select '51 soft-delete bogus refused',
  public.tim_a1_soft_delete_lecture('bogus-dummy-code', null, 'replace', null) ->> 'error'
union all select '51 b2 bogus refused',
  public.tim_b2_rep_today('bogus-dummy-code') ->> 'error'
union all select '51 b3 timeline bogus refused',
  public.tim_b3_doctor_timeline('bogus-dummy-code') ->> 'error'
union all select '51 b3 clone null refused',
  public.tim_b3_clone_draft(null, null, null) ->> 'error'
union all select '51 b5 watchtower null refused',
  public.tim_b5_watchtower(null) ->> 'error'
union all select '51 prefs bogus refused',
  public.tim_c1_prefs_set('00000000', 'bogus-dummy-code',
    '{"fontScale":"bogus","dark":"yes","notif":"x"}'::jsonb) ->> 'error'
union all select '51 fav bogus refused',
  public.tim_c3_fav_toggle('00000000', 'bogus-dummy-code', 'x') ->> 'error'
union all select '51 error-log bogus refused',
  public.tim_c5_error_log('bogus-dummy-code', 'x', 'b') ->> 'error'
union all select '51 archive save bogus refused',
  public.tim_b4_archive_save('bogus-dummy-code', 'x', 'all', 'y') ->> 'error'
union all select '51 archive delete null refused',
  public.tim_b4_archive_delete(null, null) ->> 'error';
