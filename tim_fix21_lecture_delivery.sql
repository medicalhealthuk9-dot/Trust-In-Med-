-- =====================================================================
-- TRUST IN MED — FIX 21 (SQL #30): lecture & library delivery
-- File: tim_fix21_lecture_delivery.sql
-- Run AFTER SQL #29 (tim_fix20_schedule_gender.sql). This file is
-- the LAST word on every function it redefines: re-running an older
-- file that also defines one of them (tim_fx1_target_multi.sql,
-- tim_upload_target_required_fix11.sql, tim_upload_identity.sql,
-- tim_rep_lecture_manage.sql, tim_fix16_lecture_opens.sql,
-- tim_fix12.sql) silently reverts the fix below. Safe to re-run
-- THIS file itself.
--
-- What it fixes (lecture audit 2026-12-11):
--  1. MULTI-GROUP DELIVERY (Risk #1, confirmed): a doctor/Admin
--     lecture encoded "Practical Group 05 | Practical Group 09" is
--     ONE row. Fix 2's ANY-key readers were silently reverted by
--     Fix 11's SQL to single-key (first label only), so the 2nd+
--     group never listed or downloaded it while the staff list
--     showed it fine. The scoped readers below match ANY key.
--     Empty/unknown target is still never served (Fix 11 kept),
--     and the 48-hour reader window is UNCHANGED (owner Step 82).
--     Bonus: the old get compared a NULL key with <>, which is
--     NULL, not true — an unknown-label row fell through and its
--     bytes were served to any student. ANY-key on an empty key
--     set is false, so that hole closes too.
--  2. STUDENT-CODE LEAK: the staff list/get gated only on
--     tim_code_role94(...) IS NOT NULL, and the shared Student
--     code resolves to 'student' — anyone holding it could list
--     and download EVERY group's lectures by calling the RPCs
--     directly. Both now refuse 'student'. Doctor private code,
--     job-number session token (both 'doctor_account'), Doctor /
--     Admin / Super Admin codes keep working.
--  3. REP LIST GENDER SCOPE: tim_rep_list_lecture_files returned
--     all metadata to any Rep (Fix 19 B-1..B-10 missed it) and a
--     scopeless Rep saw everything. Now filtered by rep_scope:
--     ملزمة 'All' + own-gender labels only; scopeless -> [].
--  4. UPLOAD VALIDATES EVERY LABEL: tim_upload_lecture_file only
--     checked the FIRST label server-side, so a tampered client
--     could smuggle an unassigned 2nd label, and an Admin/SA
--     unknown label was stored as a dead file no reader serves.
--     Every label must now parse to a known group (prac 1-19 /
--     theo A/B / sole 'All'); a bound doctor must hold EVERY key.
--  5. OPEN COUNTS PROVEN CALLER: tim_lecture_open_counts trusted
--     an unverified p_email hint — anyone passing a doctor's
--     email got his counts. The hint is now ignored; the caller
--     must prove Super Admin/Admin code, doctor private code,
--     job-number session token, or a Google JWT whose row is an
--     active Doctor. Recording an open now requires the file to
--     still be inside its 48-hour window.
--  6. QUIZ MULTI-GROUP SCOPE: a quiz from a multi-group lecture
--     reached only the first group. scope_value may now be a
--     comma list ("5,9" / "A,B"); validator, doctor assigned
--     check (EVERY token), student list and submit all match ANY
--     token. Single-value quizzes are unchanged. The doctor
--     quiz paths also accept a job-number session token (the
--     live doctor entry), not only the private code.
--  7. LIST LIMIT 100 -> 500 on every lecture reader, so a busy
--     48 hours no longer truncates silently (the client purge
--     guard keys off the same 500).
--
-- No role gate is weakened. No access code changes. The 48-hour
-- window itself does not move.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- 1) ANY-key helper (verbatim from tim_fx1_target_multi.sql) -----
-- 'Practical Group 05 | Practical Group 09' -> {5,9}
-- 'Group A – البنات' -> {A}   'All' -> {ALL}   '' / unknown -> {}
create or replace function public.tim_fx1_target_keys(p_target text)
returns text[]
language plpgsql immutable
as $$
declare
  v text := btrim(coalesce(p_target, ''));
  parts text[];
  out text[] := '{}';
  k text;
  i int;
begin
  if v = '' then return '{}'; end if;
  if lower(v) = 'all' then return array['ALL']; end if;
  parts := string_to_array(v, '|');
  for i in 1 .. coalesce(array_length(parts, 1), 0) loop
    k := public.tim_fx1_target_key(btrim(parts[i]));
    if k is not null and not (k = any (out)) then out := out || k; end if;
  end loop;
  return out;
end;
$$;
grant execute on function public.tim_fx1_target_keys(text) to anon, authenticated;

-- ---- 2) Student-scoped readers: ANY key ------------------------------
-- Based on the live Fix 11 bodies; only the key matching (ANY, not
-- first-label) and the list limit change. Empty target -> key set
-- {} -> never served. 48-hour window unchanged.
create or replace function public.tim_list_my_lecture_files(
  p_reg_id text,
  p_code   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_items jsonb;
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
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
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.created_at >= now() - interval '48 hours'
         and (
           -- FIX 21: ANY key of the (possibly multi-group) target.
           -- 'All' (ملزمة) reaches everyone by design; a محاضرة
           -- reaches each of its groups; empty/unknown target has
           -- an empty key set and reaches nobody.
           'ALL' = any (public.tim_fx1_target_keys(f.target_group))
           or (v_prac is not null
               and v_prac::text = any (public.tim_fx1_target_keys(f.target_group)))
           or (v_theo in ('A', 'B')
               and v_theo = any (public.tim_fx1_target_keys(f.target_group)))
         )
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_my_lecture_files(text, text) to anon, authenticated;

create or replace function public.tim_get_my_lecture_file(
  p_reg_id text,
  p_code   text default null,
  p_id     uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  f public.tim_lecture_files%rowtype;
  v_keys text[];
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- FIX 21: ANY key. Empty/unknown target -> {} -> refused (the
  -- old single-key NULL comparison fell through and served the
  -- bytes). Outside the caller's scopes: "not found" — existence
  -- is not revealed to a student from another group.
  v_keys := public.tim_fx1_target_keys(f.target_group);
  if not ('ALL' = any (v_keys)
          or (v_prac is not null and v_prac::text = any (v_keys))
          or (v_theo in ('A', 'B') and v_theo = any (v_keys))) then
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
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email,
    'uploaded_by_job_number', f.uploaded_by_job_number
  );
end;
$$;
grant execute on function public.tim_get_my_lecture_file(text, text, uuid) to anon, authenticated;

-- ---- 3) Staff list/get: refuse the shared Student code ---------------
-- Based on the live tim_upload_identity.sql bodies. The ONLY gate
-- change: 'student' is refused with the same error as a bad code.
-- Doctor / doctor_account (private code + job session) / Admin /
-- Super Admin keep working. 48-hour purge + window unchanged.
create or replace function public.tim_list_lecture_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_items jsonb;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or v_role = 'student' then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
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
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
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
  v_role text;
  f public.tim_lecture_files%rowtype;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or v_role = 'student' then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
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
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email,
    'uploaded_by_job_number', f.uploaded_by_job_number
  );
end;
$$;
grant execute on function public.tim_get_lecture_file(text, uuid) to anon, authenticated;

-- ---- 4) Rep lecture list: gender-scoped ------------------------------
-- Based on tim_rep_lecture_manage.sql. A Rep sees ملزمة 'All' plus
-- her own gender's labels (boys: B + prac 10-19; girls: A + prac
-- 1-9) — ANY key, so a multi-group row touching her gender shows.
-- A scopeless Rep sees [] (fail closed, Fix 19 promise).
create or replace function public.tim_rep_list_lecture_files()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_scope text;
  v_allowed text[];
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  select g.rep_scope into v_scope
    from public.tim_google_users g
   where lower(g.email) = v_email
   limit 1;
  if v_scope = 'boys' then
    v_allowed := array['ALL', 'B', '10', '11', '12', '13', '14',
                       '15', '16', '17', '18', '19'];
  elsif v_scope = 'girls' then
    v_allowed := array['ALL', 'A', '1', '2', '3', '4', '5', '6',
                       '7', '8', '9'];
  else
    return '[]'::jsonb;
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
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
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where public.tim_fx1_target_keys(f.target_group) && v_allowed
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_rep_list_lecture_files() to anon, authenticated;

-- ---- 5) Upload: validate EVERY target label --------------------------
-- Based on the live Fix 11 13-arg body. Changes: (a) every label
-- of an encoded multi-group target must parse to a known group
-- (prac 1-19 / theo A/B), 'All' only as the sole label — an
-- unknown label is refused 'target_group_invalid' for EVERY role
-- instead of being stored as a dead file; (b) a bound doctor must
-- hold EVERY key (the old check proved only the first label).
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

  if v_role = 'Doctor' and not v_bound then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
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

-- ---- 6) Open counts: proven caller only ------------------------------
-- Based on tim_fix16_lecture_opens.sql. The p_email HINT is now
-- ignored (kept in the signature so the client call shape does
-- not change): identity comes only from a proven code, a live
-- job-number session token, or the Google JWT itself.
create or replace function public.tim_record_lecture_open(p_file_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_file text;
begin
  v_file := btrim(coalesce(p_file_id, ''));
  if v_file = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  -- FIX 21: only a file still inside its 48-hour window can gain
  -- opens (an expired-but-not-yet-purged row no longer counts).
  if not exists (
    select 1 from public.tim_lecture_files
     where id::text = v_file
       and created_at >= now() - interval '48 hours'
  ) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  insert into public.tim_lecture_opens (file_id) values (v_file);
  return jsonb_build_object('ok', true, 'recorded', true);
end;
$$;
grant execute on function public.tim_record_lecture_open(text) to anon, authenticated;

create or replace function public.tim_lecture_open_counts(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc_name text;
  v_proven_email text;
  v_jwt_email text;
  v_counts jsonb;
begin
  -- p_email is an unverified hint and is deliberately NOT read.
  if p_code is not null and btrim(p_code) <> '' then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      select coalesce(jsonb_agg(jsonb_build_object('file_id', file_id, 'opens', n) order by n desc), '[]'::jsonb)
        into v_counts
        from (select file_id, count(*)::int as n from public.tim_lecture_opens group by file_id) c;
      return jsonb_build_object('ok', true, 'counts', v_counts);
    end if;
    -- A doctor's private code resolves his account name.
    select name into v_doc_name
      from public.tim_doctor_accounts
     where code_hash is not null
       and code_hash = public.tim_hash_code(btrim(p_code))
       and active is distinct from false
     limit 1;
    -- A live job-number session token resolves name + email.
    if v_doc_name is null then
      select s.doctor_name, lower(s.email) into v_doc_name, v_proven_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(btrim(p_code))
         and s.expires_at > now()
       limit 1;
    end if;
  end if;
  -- A Google-signed-in doctor resolves from the JWT itself —
  -- never from a client-sent email string.
  if v_doc_name is null then
    v_jwt_email := nullif(lower(btrim(coalesce(auth.jwt() ->> 'email', ''))), '');
    if v_jwt_email is not null then
      select g.name into v_doc_name
        from public.tim_google_users g
       where lower(g.email) = v_jwt_email
         and g.role = 'Doctor'
         and g.active is distinct from false
       limit 1;
      if v_doc_name is not null then
        v_proven_email := v_jwt_email;
      end if;
    end if;
  end if;
  if v_doc_name is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- His files only: doctor_name match, or uploaded by his PROVEN
  -- email. Aggregate counts only — no names ever leave here.
  select coalesce(jsonb_agg(jsonb_build_object('file_id', file_id, 'opens', n) order by n desc), '[]'::jsonb)
    into v_counts
    from (
      select o.file_id, count(*)::int as n
        from public.tim_lecture_opens o
        join public.tim_lecture_files f on f.id::text = o.file_id
       where f.doctor_name = v_doc_name
          or (v_proven_email is not null
              and lower(coalesce(f.uploaded_by_email, '')) = v_proven_email)
       group by o.file_id
    ) c;
  return jsonb_build_object('ok', true, 'counts', v_counts);
end;
$$;
grant execute on function public.tim_lecture_open_counts(text, text) to anon, authenticated;

-- ---- 7) Quiz multi-group scope ---------------------------------------
-- Based on tim_fix12.sql. scope_value may be a comma list
-- ("5,9" prac / "A,B" theo) so a quiz made from a multi-group
-- lecture reaches EVERY group of that lecture, not only the
-- first. Doctor paths also accept a job-number session token.
create or replace function public.tim_fix12_quiz_error(p_quiz jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_q jsonb;
  v_c jsonb;
  v_tok text;
begin
  if p_quiz is null or jsonb_typeof(p_quiz) <> 'object' then return 'quiz_required'; end if;
  if p_quiz ->> 'title' is null or btrim(p_quiz ->> 'title') = '' or length(btrim(p_quiz ->> 'title')) > 120 then return 'title_required'; end if;
  if p_quiz ->> 'subject' is null or btrim(p_quiz ->> 'subject') = '' or length(btrim(p_quiz ->> 'subject')) > 80 then return 'subject_required'; end if;
  if p_quiz ->> 'scope_kind' is null or (p_quiz ->> 'scope_kind') not in ('prac', 'theo', 'all') then return 'scope_required'; end if;
  if (p_quiz ->> 'scope_kind') = 'prac' then
    if (p_quiz ->> 'scope_value') is null
       or btrim(p_quiz ->> 'scope_value') !~ '^[0-9]{1,2}(,[0-9]{1,2})*$' then
      return 'scope_value_required';
    end if;
    foreach v_tok in array string_to_array(btrim(p_quiz ->> 'scope_value'), ',') loop
      if v_tok::int < 1 or v_tok::int > 19 then return 'scope_value_required'; end if;
    end loop;
  end if;
  if (p_quiz ->> 'scope_kind') = 'theo' then
    if (p_quiz ->> 'scope_value') is null
       or upper(btrim(p_quiz ->> 'scope_value')) !~ '^[AB](,[AB])*$' then
      return 'scope_value_required';
    end if;
  end if;
  if p_quiz -> 'questions' is null or jsonb_typeof(p_quiz -> 'questions') <> 'array' then return 'questions_required'; end if;
  if jsonb_array_length(p_quiz -> 'questions') < 1 or jsonb_array_length(p_quiz -> 'questions') > 10 then return 'questions_1_to_10'; end if;
  for v_q in select * from jsonb_array_elements(p_quiz -> 'questions') loop
    if v_q ->> 'q' is null or btrim(v_q ->> 'q') = '' or length(btrim(v_q ->> 'q')) > 500 then return 'question_text_required'; end if;
    if v_q -> 'choices' is null or jsonb_typeof(v_q -> 'choices') <> 'array' or jsonb_array_length(v_q -> 'choices') <> 4 then return 'choices_4_required'; end if;
    for v_c in select * from jsonb_array_elements(v_q -> 'choices') loop
      if jsonb_typeof(v_c) <> 'string' or btrim(v_c #>> '{}') = '' or length(btrim(v_c #>> '{}')) > 200 then return 'choice_text_required'; end if;
    end loop;
    if v_q ->> 'answer' is null or (v_q ->> 'answer') !~ '^[0-3]$' then return 'answer_0_to_3'; end if;
    if v_q ->> 'explain' is not null and length(v_q ->> 'explain') > 500 then return 'explain_too_long'; end if;
  end loop;
  return '';
end;
$$;
grant execute on function public.tim_fix12_quiz_error(jsonb) to anon, authenticated;

create or replace function public.tim_publish_quiz(p_code text, p_quiz jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_err text;
  v_doc text;
  v_div text;
  v_subj text;
  v_kind text;
  v_val text;
  v_tok text;
  v_sess_subjects jsonb;
  v_g record;
  v_id uuid;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  v_err := public.tim_fix12_quiz_error(p_quiz);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  v_subj := btrim(p_quiz ->> 'subject');
  v_kind := p_quiz ->> 'scope_kind';
  v_val := coalesce(btrim(p_quiz ->> 'scope_value'), '');
  if v_kind = 'theo' then v_val := upper(v_val); end if;
  if v_role in ('Super Admin', 'Admin') then
    insert into public.tim_quizzes (title, subject, lecture_title, scope_kind, scope_value, questions, created_by, created_by_role)
    values (btrim(p_quiz ->> 'title'), v_subj, nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''), v_kind, case when v_kind = 'all' then '' else v_val end, p_quiz -> 'questions', v_role, v_role)
    returning id into v_id;
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;
  if v_role = 'Doctor' then
    return jsonb_build_object('ok', false, 'error', 'doctor_private_code_required');
  end if;
  -- Doctor private code?
  select a.name, a.division into v_doc, v_div
    from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code))
     and a.active is distinct from false
   limit 1;
  -- FIX 21: or a live job-number session token (the live doctor
  -- entry — without this the job-number doctor could never
  -- publish the questions the app offers him).
  if v_doc is null then
    select s.doctor_name, s.division, s.subjects
      into v_doc, v_div, v_sess_subjects
      from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
     limit 1;
  end if;
  if v_doc is null then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  -- Own subjects only (empty subjects array = legacy allow).
  if v_sess_subjects is not null and jsonb_typeof(v_sess_subjects) = 'array'
     and jsonb_array_length(v_sess_subjects) > 0 then
    if not exists (select 1 from jsonb_array_elements_text(v_sess_subjects) t(x) where btrim(t.x) = v_subj) then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
  elsif exists (select 1 from public.tim_doctor_accounts a where btrim(a.name) = btrim(v_doc) and a.subjects is not null and jsonb_array_length(a.subjects) > 0) then
    if not exists (select 1 from public.tim_doctor_accounts a, jsonb_array_elements_text(a.subjects) t(x) where btrim(a.name) = btrim(v_doc) and btrim(t.x) = v_subj) then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
  end if;
  -- Assigned groups only; never batch-wide. FIX 21: EVERY token
  -- of a multi-group scope must be assigned.
  if v_kind = 'all' then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  if v_kind = 'prac' and v_div not in ('prac', 'both') then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  if v_kind = 'theo' and v_div not in ('theo', 'both') then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  select g.prac_group, g.theo_groups, g.doctor_type into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false and btrim(g.name) = btrim(v_doc) limit 1;
  if found then
    foreach v_tok in array string_to_array(v_val, ',') loop
      if v_kind = 'prac' and v_g.prac_group is not null and btrim(v_g.prac_group) <> '' then
        if not exists (select 1 from unnest(string_to_array(v_g.prac_group, ',')) t(x) where btrim(t.x) = btrim(v_tok)) then
          return jsonb_build_object('ok', false, 'error', 'scope_not_assigned');
        end if;
      end if;
      if v_kind = 'theo' and v_g.theo_groups is not null and btrim(v_g.theo_groups) <> '' then
        if not exists (select 1 from unnest(string_to_array(v_g.theo_groups, ',')) t(x) where upper(btrim(t.x)) = upper(btrim(v_tok))) then
          return jsonb_build_object('ok', false, 'error', 'scope_not_assigned');
        end if;
      end if;
    end loop;
  end if;
  insert into public.tim_quizzes (title, subject, lecture_title, scope_kind, scope_value, questions, created_by, created_by_role)
  values (btrim(p_quiz ->> 'title'), v_subj, nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''), v_kind, v_val, p_quiz -> 'questions', v_doc, 'Doctor')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;
grant execute on function public.tim_publish_quiz(text, jsonb) to anon, authenticated;

create or replace function public.tim_list_quizzes(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', q.id, 'title', q.title, 'subject', q.subject,
               'lecture_title', q.lecture_title,
               'scope_kind', q.scope_kind, 'scope_value', q.scope_value,
               'created_by', q.created_by, 'created_at', q.created_at,
               'questions', (
                 select coalesce(jsonb_agg(jsonb_build_object('q', qq ->> 'q', 'choices', qq -> 'choices') order by ord), '[]'::jsonb)
                   from jsonb_array_elements(q.questions) with ordinality as t(qq, ord)
               )
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where q.scope_kind = 'all'
          or (q.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (string_to_array(q.scope_value, ',')))
          or (q.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (string_to_array(upper(q.scope_value), ',')))
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;

create or replace function public.tim_submit_quiz(p_reg_id text, p_code text, p_quiz_id uuid, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_quiz record;
  v_total int := 0;
  v_score int := 0;
  v_fb jsonb := '[]'::jsonb;
  v_i int := 0;
  v_q jsonb;
  v_given int;
  v_correct int;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select q.* into v_quiz from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if v_quiz is null then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  if not (v_quiz.scope_kind = 'all'
          or (v_quiz.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (string_to_array(v_quiz.scope_value, ',')))
          or (v_quiz.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (string_to_array(upper(v_quiz.scope_value), ',')))) then
    return jsonb_build_object('ok', false, 'error', 'quiz_not_in_scope');
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'answers_required');
  end if;
  v_total := jsonb_array_length(v_quiz.questions);
  for v_q in select * from jsonb_array_elements(v_quiz.questions) loop
    v_given := -1;
    if v_i < jsonb_array_length(p_answers) then
      begin v_given := (p_answers ->> v_i)::int; exception when others then v_given := -1; end;
    end if;
    v_correct := (v_q ->> 'answer')::int;
    if v_given = v_correct then v_score := v_score + 1; end if;
    v_fb := v_fb || jsonb_build_object('correct', v_given = v_correct, 'explain', coalesce(v_q ->> 'explain', ''), 'answer', v_correct);
    v_i := v_i + 1;
  end loop;
  insert into public.tim_quiz_attempts (reg_id, quiz_id, score, total)
  values (btrim(p_reg_id), p_quiz_id, v_score, v_total);
  return jsonb_build_object('ok', true, 'score', v_score, 'total', v_total, 'feedback', v_fb);
end;
$$;
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;

-- Doctor created-list / delete: same job-session branch.
create or replace function public.tim_list_created_quizzes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_items jsonb;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role in ('Super Admin', 'Admin') then
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object('id', q.id, 'title', q.title, 'subject', q.subject, 'scope_kind', q.scope_kind, 'scope_value', q.scope_value, 'created_by', q.created_by, 'created_at', q.created_at) as row_json,
               q.created_at as created_at
          from public.tim_quizzes q
         order by q.created_at desc
         limit 200
      ) s;
    return v_items;
  end if;
  select a.name into v_doc from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
  if v_doc is null then
    select s.doctor_name into v_doc from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
     limit 1;
  end if;
  if v_doc is null then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('id', q.id, 'title', q.title, 'subject', q.subject, 'scope_kind', q.scope_kind, 'scope_value', q.scope_value, 'created_by', q.created_by, 'created_at', q.created_at) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where btrim(q.created_by) = btrim(v_doc)
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_created_quizzes(text) to anon, authenticated;

create or replace function public.tim_delete_quiz(p_code text, p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_owner text;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  select q.created_by into v_owner from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if v_owner is null then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role in ('Super Admin', 'Admin') then
    delete from public.tim_quizzes where id = p_quiz_id;
    return jsonb_build_object('ok', true);
  end if;
  select a.name into v_doc from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
  if v_doc is null then
    select s.doctor_name into v_doc from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
     limit 1;
  end if;
  if v_doc is not null and btrim(v_doc) = btrim(v_owner) then
    delete from public.tim_quizzes where id = p_quiz_id;
    return jsonb_build_object('ok', true);
  end if;
  return jsonb_build_object('ok', false, 'error', 'forbidden');
end;
$$;
grant execute on function public.tim_delete_quiz(text, uuid) to anon, authenticated;

-- ---- Verification (read-only) ----------------------------------------
-- Expect SELECT 1: 16 rows — the 15 functions below, with
-- tim_upload_lecture_file appearing TWICE (the old 10-arg wrapper
-- still exists beside the 13-arg one; the wrapper passes a null
-- target and is refused 'target_group_required', fail-closed).
select p.proname, pg_get_function_identity_arguments(p.oid) as args
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tim_fx1_target_keys',
                     'tim_list_my_lecture_files', 'tim_get_my_lecture_file',
                     'tim_list_lecture_files', 'tim_get_lecture_file',
                     'tim_rep_list_lecture_files',
                     'tim_upload_lecture_file',
                     'tim_record_lecture_open', 'tim_lecture_open_counts',
                     'tim_fix12_quiz_error', 'tim_publish_quiz',
                     'tim_list_quizzes', 'tim_submit_quiz',
                     'tim_list_created_quizzes', 'tim_delete_quiz')
 order by p.proname, args;

-- Expect: {5,9} / {ALL} / {} / {} / {A,B} respectively.
select public.tim_fx1_target_keys('Practical Group 05 | Practical Group 09') as multi_prac_expect_5_9,
       public.tim_fx1_target_keys('All')                                     as malzama_expect_all,
       public.tim_fx1_target_keys('')                                        as empty_expect_empty,
       public.tim_fx1_target_keys('No Such Group')                           as unknown_expect_empty,
       public.tim_fx1_target_keys('Group A – البنات | Group B – العيال')     as theo_pair_expect_a_b;

-- Expect: '' (valid multi) / 'scope_value_required' (25 out of
-- range) / '' (valid theo pair) / 'scope_value_required' (bad token).
select public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"prac","scope_value":"5,9","questions":[{"q":"q","choices":["a","b","c","d"],"answer":0}]}'::jsonb) as quiz_multi_prac_expect_empty,
       public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"prac","scope_value":"5,25","questions":[{"q":"q","choices":["a","b","c","d"],"answer":0}]}'::jsonb) as quiz_bad_group_expect_scope_value_required,
       public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"theo","scope_value":"A,B","questions":[{"q":"q","choices":["a","b","c","d"],"answer":0}]}'::jsonb) as quiz_theo_pair_expect_empty,
       public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"prac","scope_value":"5,x","questions":[{"q":"q","choices":["a","b","c","d"],"answer":0}]}'::jsonb) as quiz_bad_token_expect_scope_value_required;

-- Expect: {"ok": false, "error": "forbidden"} — an email hint alone
-- proves nothing now. And {"ok": false, "error": "invalid access
-- code"} for a bogus staff code (gate runs before any purge).
select public.tim_lecture_open_counts('', 'hint-only@example.com') as open_counts_hint_expect_forbidden,
       public.tim_list_lecture_files('bogus-code-fix21')           as staff_list_bogus_expect_invalid;
