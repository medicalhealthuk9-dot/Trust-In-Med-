-- =====================================================================
-- TRUST IN MED — Lecture Files Cloud Store (doctor uploads reach
-- every student device)
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- PREREQUISITE: tim_access_codes.sql must have been run FIRST — this
-- file reuses its public.tim_hash_code() function and the
-- public.tim_access_codes table to validate the uploader's code.
--
-- Why RPCs and not the workspace table / IndexedDB? The Doctor Portal
-- form «تقرير ورفع محاضرة الغد» used to store the plan in
-- extState.doctorTomorrowPlans and the PDF binary in the browser's
-- IndexedDB (extState.libraryFiles metadata) — both live ONLY on the
-- doctor's own device, so students on other phones never received the
-- file. Cross-device workspace-state sync is also unreliable for anon
-- clients after the PR #1 RLS fix, while the access-codes RPC path
-- works everywhere. Lecture files therefore follow the exact same
-- proven pattern as the access codes and the published schedule:
--
-- Design:
--  * Each uploaded file is one row: metadata (subject, title, doctor,
--    batch, target date, start time, file name, mime, size) plus the
--    file bytes as base64 text. Base64 in a row is deliberately
--    simple — no Storage bucket policies to misconfigure — and the
--    6 MB decoded-size cap keeps every row modest. (If files ever
--    outgrow this, migrate data_base64 to a Storage bucket behind
--    these same RPC signatures.)
--  * The table has RLS enabled and NO policies at all: nobody (anon
--    or authenticated) can read or write it directly. This does NOT
--    reintroduce the PR #1 public-write vulnerability — the file
--    bytes are never reachable except through the narrow functions
--    below.
--  * All access goes through four narrow SECURITY DEFINER functions:
--      - tim_upload_lecture_file(code, ...) -> validates the code
--        against the tim_access_codes SHA-256 hashes (same scheme as
--        tim_validate_code); ONLY 'Doctor', 'Admin' and 'Super Admin'
--        codes may upload. A Student code (or a wrong code) returns
--        {ok:false, error:...} and writes nothing. Files whose
--        DECODED size exceeds 6 MB are rejected the same way.
--      - tim_list_lecture_files() -> metadata ONLY (never the
--        base64 payload), newest first, limit 100. Callable by anon:
--        lecture files are meant for every student.
--      - tim_get_lecture_file(id) -> {file_name, mime_type,
--        data_base64} for ONE file, fetched on demand when a student
--        taps «فتح» / «تنزيل». Callable by anon.
--      - tim_delete_lecture_file(code, id) -> 'Admin' / 'Super
--        Admin' codes only.
--  * Because every device lists and fetches through the RPCs at
--    render time, a doctor's upload propagates to all students
--    instantly — no reliance on the workspace-state sync channel
--    and no reliance on the uploader's browser storage.
-- =====================================================================

create extension if not exists pgcrypto;

create table if not exists public.tim_lecture_files (
  id               uuid primary key default gen_random_uuid(),
  subject          text,
  title            text,
  doctor_name      text,
  batch            text,
  target_date      text,  -- YYYY-MM-DD, exactly as the doctor form's date input
  start_time       text,  -- as the form stores it (e.g. '08:00 AM')
  file_name        text,
  mime_type        text,
  size_bytes       int,
  data_base64      text,  -- the file bytes, base64-encoded (max 6 MB decoded)
  uploaded_by_role text,  -- role proven by the upload code: Doctor | Admin | Super Admin
  created_at       timestamptz not null default now()
);

alter table public.tim_lecture_files enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- Upload one lecture file. The caller must prove a Doctor, Admin or
-- Super Admin code (validated server-side against the
-- tim_access_codes hashes, using the same SHA-256 scheme as
-- tim_validate_code). Decoded size is capped at 6 MB.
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
  p_data_base64 text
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
  v_bytes bytea;
  v_size int;
  v_id uuid;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to upload');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  -- Cheap pre-check before decoding: base64 is 4 chars per 3 bytes,
  -- so anything longer than ~8.4M chars is certainly over 6 MB.
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  elsif r.doctor_hash is not null and h = r.doctor_hash then
    v_role := 'Doctor';
  else
    -- Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;
  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then  -- 6 MB decoded, hard cap
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role)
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
     v_role)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size, 'uploaded_by_role', v_role);
end;
$$;

-- List lecture-file metadata (NEVER the base64 payload), newest
-- first. Granted to anon on purpose: lecture files are for all
-- students; uploads and deletes remain code-gated.
create or replace function public.tim_list_lecture_files()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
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
               'created_at',  f.created_at
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- Fetch ONE file's bytes (base64) on demand — called when a student
-- taps «فتح» or «تنزيل» on a cloud file card.
create or replace function public.tim_get_lecture_file(
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  f public.tim_lecture_files%rowtype;
begin
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64
  );
end;
$$;

-- Delete one lecture file. Admin / Super Admin codes only (a Doctor
-- code is NOT enough to delete from the cloud).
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
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  delete from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object('ok', true, 'id', p_id, 'deleted_by', v_role);
end;
$$;

grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_lecture_files()        to anon, authenticated;
grant execute on function public.tim_get_lecture_file(uuid)      to anon, authenticated;
grant execute on function public.tim_delete_lecture_file(text, uuid) to anon, authenticated;

-- =====================================================================
-- No bootstrap needed: the first successful upload creates a row.
-- Until this file is run, the app feature-detects the missing RPCs
-- and silently keeps the old same-device (IndexedDB) behaviour.
-- =====================================================================
