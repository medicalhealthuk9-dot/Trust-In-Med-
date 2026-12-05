-- =====================================================================
-- TRUST IN MED — §90 REPCLOUD90: lecture files carry their division
-- (نظري/عملي) + target group, and the Representative can publish.
-- Run in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- RUN AFTER: tim_lecture_files.sql → tim_doctor_accounts67.sql →
-- tim_card_rule_fix75.sql → tim_library83.sql (this file replaces
-- the §67 upload function and the §83 list/get functions; run it
-- LAST of the lecture-file files, and re-run it if any of them is
-- ever re-run). Idempotent: CREATE OR REPLACE + ADD COLUMN IF NOT
-- EXISTS + DROP IF EXISTS throughout.
--
-- Owner findings closed here (live-tested 2026-12-05):
--  1) A lecture uploaded through the staff Library form lived
--     ONLY in the uploader's device library — the cloud store is
--     what feeds every student's «☁️ السحابة», and §90's client
--     now uploads there too. But the cloud row carried NO
--     division: §87 could only DERIVE نظري/عملي from the
--     doctor's plan. From this file on, the division chosen at
--     upload is STORED on the row (division / target_group
--     columns), the list/get RPCs return it, and §87's explicit-
--     field rule (its step 1) files the lecture exactly where
--     the uploader put it.
--  2) The Representative persona can edit the Master Schedule
--     but the «📣 نشر الجدول للطلاب» button rendered only for
--     Admin / Super Admin personas — a CLIENT-side gate, fixed
--     in the §90 client (schedule_tabs_publish.js); the publish
--     RPCs already accept the Admin code the Representative
--     session holds, so NO schedule SQL changes here.
--
-- SIGNATURE DESIGN (read before editing): the canonical upload
-- function gains p_division + p_target_group as its 11th/12th
-- parameters, WITHOUT defaults, and the old 10-parameter
-- signature is dropped and recreated as a thin WRAPPER that
-- delegates with (null, null). Why not DEFAULT NULL on the new
-- parameters? PostgreSQL resolves an overloaded call by exact
-- argument count only when the extra parameters are NOT
-- defaulted: with a defaulted 12-parameter version AND a
-- 10-parameter wrapper both present, every legacy 10-argument
-- call becomes ambiguous («function tim_upload_lecture_file(...)
-- is not unique») and breaks. With NO defaults, a 10-argument
-- call can only match the wrapper and a 12-argument call only
-- the canonical function — deterministic under every caller
-- (PostgREST named-argument calls included: 10 keys → wrapper,
-- 12 keys → canonical). The wrapper IS the null-default
-- contract for legacy callers: an unstated division stores NULL
-- (no signal), exactly like every pre-§90 upload.
--
-- AUTHORIZATION: unchanged from §67/§75 except ONE addition —
-- a doctor BOUND to a §67 account who states a division files
-- under HIS account division: prac-bound cannot file نظري and
-- theo-bound cannot file عملي (refused with the attendance
-- vocabulary 'doctor_division_not_allowed'; a 'both' account
-- may file either; an upload stating NO division is never
-- refused). §67 deliberately added NO subject refusal to
-- uploads and this file keeps that design — subjects are NOT
-- newly gated here. Role-code callers (Doctor generic / Admin
-- / Super Admin) skip every bound check, byte-for-byte §67.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) The two stored columns (nullable; every pre-§90 row simply
--    has no stated division, and §87's derivation keeps filing
--    those rows from plans/cards exactly as before).
-- ---------------------------------------------------------------------
alter table public.tim_lecture_files
  add column if not exists division     text,
  add column if not exists target_group text;

-- ---------------------------------------------------------------------
-- 2) Drop the LIVE 10-parameter upload signature (the §67
--    definition). It is recreated as the wrapper in step 4 —
--    dropping first is what lets the 12-parameter canonical
--    function be created without leaving an ambiguous overload
--    pair behind. (On a re-run of this file, this drops the
--    wrapper from the previous run; step 4 recreates it.)
-- ---------------------------------------------------------------------
drop function if exists public.tim_upload_lecture_file(
  text, text, text, text, text, text, text, text, text, text);

-- ---------------------------------------------------------------------
-- 3) tim_upload_lecture_file — CANONICAL §90 definition (the §67
--    definition from tim_doctor_accounts67.sql, verbatim, plus
--    the §90 blocks marked inline with «-- §90 BEGIN» /
--    «-- §90 END». Every §67 block survives byte-for-byte —
--    mechanically verified by smoke_repcloud90.js.)
--
-- What the §90 blocks add:
--  1) declarations + normalisation of p_division into the
--     canonical 'theo' | 'prac' | null the §87 derivation reads
--     (the Arabic/English spellings are accepted; anything else
--     stores NULL = no signal);
--  2) the bound account's subjects/division, loaded alongside
--     (not inside) the §67 name resolution;
--  3) the bound-doctor division refusal;
--  4) the insert stores division + target_group, and the
--     success result echoes them.
-- ---------------------------------------------------------------------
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
  p_division    text,  -- §90: division chosen at upload ('theo' | 'prac' or a spelling of them); null = not stated
  p_target_group text  -- §90: target group label exactly as the forms store it; null = none stated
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
  -- §67 BEGIN (doctor-account declarations)
  v_acct_name text;             -- §67: bound doctor account name
  v_bound     boolean := false; -- §67: true when p_code is a doctor-account code
  -- §67 END
  -- §90 BEGIN (division declarations)
  v_div           text;   -- §90: p_division normalised to 'theo' | 'prac' | null
  v_target_group  text;   -- §90: p_target_group in stored form (trimmed; '' -> null)
  v_acct_subjects jsonb;  -- §90: bound account subjects (loaded by the §90 scope block below)
  v_acct_division text;   -- §90: bound account division (loaded by the §90 scope block below)
  -- §90 END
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
  -- §90 BEGIN (division normalisation): the division arrives as
  -- the client sends it — 'theo'/'prac' from the §90 forms, with
  -- the Arabic/English spellings accepted — and is stored ONLY
  -- in the canonical form §87's explicit-field rule reads first.
  -- Anything else (null, '', 'both', free text) stores NULL:
  -- no signal, exactly like a legacy upload.
  v_div := case
    when lower(trim(coalesce(p_division, ''))) in
      ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
    when lower(trim(coalesce(p_division, ''))) in
      ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
    else null
  end;
  v_target_group := nullif(trim(coalesce(p_target_group, '')), '');
  -- §90 END
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 BEGIN (doctor-account resolution): the code may not be a
  -- shared role code at all — resolve a doctor's PRIVATE account
  -- here. Only the NAME is resolved at this point; the caller
  -- becomes a bound Doctor in the chain below, and ONLY when no
  -- role hash matched before it. The lookup fails CLOSED: any
  -- anomaly leaves v_acct_name null and the ordinary refusal
  -- follows.
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = h;
  exception when others then
    v_acct_name := null;
  end;
  -- §67 END
  -- §90 BEGIN (bound account scope): the §67 resolution above
  -- loads the account NAME only; the division refusal below also
  -- needs the account's subjects/division (the same columns
  -- tim_save_attendance loads). Loaded only when an account
  -- matched; used only when the caller turns out BOUND — a
  -- role-code caller pays one extra indexed lookup and nothing
  -- else changes for him.
  if v_acct_name is not null then
    begin
      select a.subjects, a.division
        into v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active and a.name = v_acct_name;
    exception when others then
      v_acct_subjects := null;
      v_acct_division := null;
    end;
  end if;
  -- §90 END
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  elsif r.doctor_hash is not null and h = r.doctor_hash then
    v_role := 'Doctor';
  -- §67 BEGIN (doctor-account branch): an ACTIVE doctor account
  -- whose hash matched makes the caller a Doctor BOUND to that
  -- account. Deliberately NO subject/division refusal on uploads
  -- (the owner binds those in attendance only); provenance is
  -- forced below instead.
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  -- §67 END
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
  -- §67 BEGIN (provenance cannot be spoofed): a bound doctor's
  -- file is stored under HIS account name, whatever p_doctor the
  -- client claimed.
  if v_bound then
    p_doctor := v_acct_name;
  end if;
  -- §67 END
  -- §90 BEGIN (bound-doctor division): a doctor bound to a §67
  -- account files under HIS account division — a prac-bound
  -- doctor cannot file a نظري upload and a theo-bound doctor
  -- cannot file a عملي one (the attendance refusal vocabulary:
  -- doctor_division_not_allowed). A 'both' account may file
  -- either; an upload stating NO division (v_div null — every
  -- legacy/wrapper caller) is never refused by this block.
  -- NOTE on the §67 comment above ("no division refusal on
  -- uploads"): §90 supersedes it for the STATED-division case
  -- only, at the owner's §90 instruction; subject refusal on
  -- uploads remains deliberately absent, as §67 designed.
  if v_bound and v_div is not null
     and v_acct_division in ('prac', 'theo')
     and v_acct_division <> v_div then
    return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
  end if;
  -- §90 END
  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role,
     division, target_group)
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
     v_role,
     v_div,
     v_target_group)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size, 'uploaded_by_role', v_role,
                            'division', v_div, 'target_group', v_target_group);
end;
$$;

-- ---------------------------------------------------------------------
-- 4) tim_upload_lecture_file — LEGACY WRAPPER (the pre-§90
--    10-parameter signature). Delegates to the canonical
--    function with an UNSTATED division (null, null), so every
--    existing caller — the pre-§90 app builds still on student /
--    doctor phones included — keeps working byte-for-byte: the
--    §67 authorization chain runs unchanged and the row stores
--    NULL division/target_group, which §87's derivation treats
--    as "no explicit signal" exactly as it does today.
-- ---------------------------------------------------------------------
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
begin
  return public.tim_upload_lecture_file(
    p_code, p_subject, p_title, p_doctor, p_batch, p_target_date,
    p_start_time, p_file_name, p_mime, p_data_base64, null, null);
end;
$$;

-- ---------------------------------------------------------------------
-- 5) tim_list_lecture_files — REPLACED (the §83 body from
--    tim_library83.sql verbatim, plus the §90 fields marked
--    inline; deleting the marked lines reproduces the §83
--    function). The 48-hour purge is preserved EXACTLY: expired
--    rows are deleted BEFORE listing, on every call, from every
--    device. Metadata ONLY (never the base64 payload), newest
--    first, limit 100; the two new fields are APPENDED after
--    created_at so every existing field keeps its position.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_lecture_files()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  -- §83 BEGIN (48-hour cloud): purge every expired row BEFORE
  -- listing, so the cloud window is exactly 48 hours and the
  -- table (and the free-plan database) never grows beyond it.
  -- This list call is the ONLY cleanup trigger — it runs on every
  -- device, so expiry needs no scheduler.
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
  -- §83 END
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
               -- §90 BEGIN (stored division): the division chosen
               -- at upload + its target group ride the list, so
               -- §87's explicit-field rule files the lecture and
               -- the §83 on-device record inherits both fields.
               'division',    f.division,
               'target_group', f.target_group
               -- §90 END
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- 6) tim_get_lecture_file — REPLACED (the §83 body from
--    tim_library83.sql verbatim, plus the §90 fields in the
--    returned object). The §83 age check is preserved EXACTLY:
--    an expired row is indistinguishable from a missing one.
-- ---------------------------------------------------------------------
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
  -- §83 BEGIN (48-hour cloud): an expired row is indistinguishable
  -- from a missing one — its bytes are never served past the
  -- window, even if no list call has purged it yet.
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- §83 END
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64,
    -- §90 BEGIN (stored division): echoed for the single-file
    -- fetch too, so a viewer opened straight from a deep link
    -- still knows the lecture's division/target group.
    'division',    f.division,
    'target_group', f.target_group
    -- §90 END
  );
end;
$$;

grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_lecture_files()   to anon, authenticated;
grant execute on function public.tim_get_lecture_file(uuid) to anon, authenticated;

-- =====================================================================
-- No bootstrap needed. tim_delete_lecture_file is NOT replaced
-- here (the §67 definition stands: Admin / Super Admin any file,
-- a bound doctor only his own). From the moment this file runs,
-- uploads that state a division store it, the list/get RPCs
-- return it, and §87 files those lectures by the uploader's own
-- choice on every device — while every pre-§90 row and caller
-- behaves exactly as before.
-- =====================================================================
