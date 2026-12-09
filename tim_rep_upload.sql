-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 1 (مندوب / Representative), file 1 of 5.
-- RUN ORDER: 1) tim_rep_upload.sql  2) tim_rep_lecture_manage.sql
--            3) tim_rep_attendance.sql  4) tim_rep_delete_student.sql
--            5) tim_admin_can_manage_doctor.sql
-- Run in Supabase Dashboard > SQL Editor, in this order. Idempotent
-- (CREATE OR REPLACE throughout). Do NOT run live from Muse — the
-- owner runs these in the dashboard and reports each result.
--
-- WHAT THIS FILE ADDS
--   tim_rep_upload_lecture(...) — Representative lecture upload.
--   The مندوب signs in with Google ONLY (no fifth access code, no
--   Admin code). His identity is proven by his GoTrue JWT: the
--   server reads auth.jwt() ->> 'email' and checks it against a
--   tim_google_users row whose role IS 'Representative' (active).
--   NO p_code argument exists on this RPC at all, so a Rep upload
--   can never be confused with an Admin upload, and an Admin code
--   alone can never call it.
--
--   Multi-group: p_target_groups is a comma-separated list of
--   target-group labels (e.g. "Practical Group 05, Practical Group
--   06, Group A – البنات"). One row is written per group, so the
--   lecture reaches every chosen group. If "All" is among the
--   targets, exactly ONE row with target_group 'All' is written.
--   p_target_group (single) is kept for the one-group case.
--
--   Uploader identity is stamped from the verified Google row
--   (uploaded_by_role = 'Representative', name + email from the
--   row) — never from a client string — so a Rep can later delete
--   ONLY his own uploads (file 2 enforces that).
--
-- DEPENDENCIES (already live): tim_google_users, tim_lecture_files,
--   tim_fx1_target_key() / tim_fx1_norm_group() (tim_upload_identity.sql).
--   If tim_fx1_target_key is missing, the group check falls back to a
--   plain label check (see below) — the upload never fails on it.
--
-- SECURITY: SECURITY DEFINER + JWT check; anon/authenticated execute
--   (the JWT inside is the authorization, as in
--   tim_google_list_users_jwt). RLS on tim_lecture_files stays closed;
--   all writes go through this function.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- shared Rep-JWT helper (defined in files 1-4 identically, so
-- each file is self-contained; CREATE OR REPLACE keeps them in sync).
-- Returns the caller's verified Representative email (lowercase), or
-- NULL when there is no Google JWT, no row, an inactive row, or a
-- row whose role is anything but 'Representative'.
create or replace function public.tim_rep_jwt_email()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.role into v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if v_role = 'Representative' then return lower(v_email); end if;
  return null;
end;
$$;

create or replace function public.tim_rep_upload_lecture(
  p_subject       text,
  p_title         text,
  p_doctor        text,
  p_batch         text,
  p_target_date   text,
  p_start_time    text,
  p_file_name     text,
  p_mime          text,
  p_data_base64   text,
  p_division      text,
  p_target_group  text,
  p_target_groups text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_bytes bytea;
  v_size int;
  v_targets text[] := '{}'::text[];
  v_t text;
  v_div text;
  v_id uuid;
  v_ids uuid[] := '{}'::uuid[];
  v_labels text[] := '{}'::text[];
  v_all boolean := false;
begin
  -- 1) Representative identity — JWT only, no code of any kind.
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to upload');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;

  -- 2) File validation — same limits as tim_upload_lecture_file.
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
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

  -- 3) Targets: the explicit multi-group list wins; otherwise the
  -- single target. Every label must be a known group label, else
  -- the whole upload is refused (nothing is written).
  if p_target_groups is not null and length(btrim(p_target_groups)) > 0 then
    v_targets := string_to_array(p_target_groups, ',');
  elsif p_target_group is not null and length(btrim(p_target_group)) > 0 then
    v_targets := array[p_target_group];
  end if;
  if array_length(v_targets, 1) is null then
    v_targets := array['All'];
  end if;
  foreach v_t in array v_targets loop
    v_t := btrim(v_t);
    if v_t = '' then continue; end if;
    if v_t = 'All' then v_all := true; continue; end if;
    if v_t ~ '^Practical Group [0-9]{2}$'
       or v_t ~ '^Group [AB]( .*)?$'
       or v_t in ('A', 'B') then
      if not (v_t = any(v_labels)) then v_labels := v_labels || v_t; end if;
    else
      return jsonb_build_object('ok', false, 'error', 'bad_target_group');
    end if;
  end loop;
  -- 'All' swallows specific groups: one row, visible to everyone.
  if v_all then v_labels := array['All']; end if;
  if array_length(v_labels, 1) is null then
    v_labels := array['All'];
  end if;

  -- 4) One row per target group. Division follows the target when
  -- the caller did not state one (Practical Group -> prac,
  -- Group A/B -> theo); an explicit division is normalised the
  -- same way tim_upload_lecture_file does.
  foreach v_t in array v_labels loop
    v_div := case
      when lower(trim(coalesce(p_division, ''))) in
        ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
      when lower(trim(coalesce(p_division, ''))) in
        ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
      when v_t like 'Practical Group%' then 'prac'
      when v_t like 'Group %' or v_t in ('A', 'B') then 'theo'
      else null
    end;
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
       'Representative',
       v_div,
       v_t,
       nullif(btrim(coalesce(v_name, '')), ''), v_email, null)
    returning id into v_id;
    v_ids := v_ids || v_id;
  end loop;

  return jsonb_build_object('ok', true, 'ids', to_jsonb(v_ids),
    'count', array_length(v_ids, 1),
    'targets', to_jsonb(v_labels),
    'size_bytes', v_size,
    'uploaded_by_role', 'Representative',
    'uploaded_by_name', v_name,
    'uploaded_by_email', v_email);
end;
$$;

grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_upload_lecture(text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;

-- =====================================================================
-- VERIFY (after running): in SQL Editor, as anon, this must fail
-- without a Google JWT; signed in as a Representative it must
-- accept. The app verifies every upload by re-reading the cloud
-- list and confirming the new id appears, before claiming success.
-- =====================================================================
