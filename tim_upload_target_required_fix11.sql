-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 11 (scoping-leak fix), SQL file.
-- File: tim_upload_target_required_fix11.sql — RUN ONCE, AFTER #19
--   tim_exam_dates.sql (deploy.sql #19) and BEFORE
--   tim_role_publish_fix12.sql (the Fix 12 SQL file).
--   NUMBERING NOTE: MEMORY.md records tim_role_publish_fix12.sql
--   as #20 on the assumption Fix 11 had no SQL. This file runs
--   FIRST, so confirm the final numbers with the coordinator
--   before the browser run (this file #20, Fix 12 #21, tim_fix12
--   #22 — or as the coordinator directs).
-- Run in Supabase Dashboard > SQL Editor. Idempotent
-- (CREATE OR REPLACE throughout). Do NOT run live from Muse — the
-- owner runs these in the dashboard and reports each result.
-- NEVER re-run an earlier file afterwards — put later changes in
-- a NEW file. Never run tim_security_audit_stage2.sql,
-- tim_my_attendance.sql alone, or re-run tim_admin_write_rpc.sql.
--
-- WHAT THIS FILE FIXES (live DB verification 2026-12-10 20:09 +03):
--   * tim_lecture_files was EMPTY (0 rows): no lecture file had
--     ever reached the cloud table. The "ملزمة spreads to
--     everyone" the owner saw was a LOCAL-only file on a shared
--     device (Google-only sign-in holds no access code, so the
--     13-arg upload refused it and the file stayed local with a
--     "published" label) and/or a schedule entry published to all
--     scopes (S1/S2 client fix). This file makes target-less
--     uploads impossible server-side; the client now names the
--     true reason on failure instead of "session expired".
--   * tim_announcements holds 1 scoped row (prac-9): the leak was
--     on the READ side (A2) — shared-code students read the
--     unscoped list. The client fix routes students to the scoped
--     RPC; this file ALSO refuses Student codes on the staff list.
--   * tim_published_schedule holds 1 'official' row whose payload
--     still carries per-group prac/theo keys (last published
--     2026-12-07). Students must never read it: this file adds
--     tim_get_published_batch (catalogs + report only).
--   * tim_doctor_plans: 3 rows, no group column; plan items carry
--     only batch='Batch 11' (no targetGroup key) — legacy
--     batch-wide plans, visible to all BY DESIGN in the scoped
--     reader. NOT fixed here: new plans already carry targetGroup
--     (client multi-group plan creation); the 3 legacy rows need
--     re-publishing by their doctors with a group to become scoped.
--
--   L1 — tim_rep_upload_lecture: an empty target list used to
--     default to ['All']; now returns target_group_required.
--   L2 — tim_upload_lecture_file (13-arg ONLY): a NULL/empty
--     target used to skip the group check and be stored as NULL,
--     which the readers treat as visible to all; now returns
--     target_group_required. The 10-arg wrapper is untouched.
--     DELIBERATELY NOT DONE HERE: no JWT fallback for the 13-arg
--     (a Google-only Admin/Super Admin/Doctor still needs his
--     access code to upload — the client says so honestly now).
--     That widening of the upload authorization needs its own
--     decision; it is NOT smuggled into this file.
--   L2 readers — tim_list_my_lecture_files /
--     tim_get_my_lecture_file: a NULL/empty-target row used to be
--     served to every student; now never served (defence in depth
--     — no such row can be created any more, and the live table
--     is empty, so nothing is lost).
--   A2 server — tim_list_announcements (STAFF list): the Fix 12
--     gate patch is merged VERBATIM (job-number doctor session
--     tokens accepted as Doctor via tim_code_role94 — until this
--     lands, a job-number doctor's التعاميم view stays empty);
--     a Student code is refused outright (students must use
--     tim_list_my_announcements); the row shape now also returns
--     target_scope (same shape as the Rep list). created_by_email
--     is DELIBERATELY left out of this row shape: that column is
--     added by tim_role_publish_fix12.sql (#20), and this file
--     runs BEFORE #20 — referencing it here would break the staff
--     list until #20 runs. The Rep's own-delete reads it from his
--     own Rep list RPC, never from this staff list.
--   S3 — tim_get_published_batch (NEW): returns ONLY the
--     batch-public keys {catalogs, catalogsUpdatedAt, report,
--     reportPublishedAt} from the 'official' row — never the
--     per-group schedule keys. Gated like the schedule readers
--     (any role code, job-number session token, or Google JWT).
--
-- DEPENDENCIES (already live): tim_lecture_files,
--   tim_announcements, tim_published_schedule, tim_google_users,
--   tim_doctor_accounts, tim_fx1_target_key(),
--   tim_fx1_resolve_actor(), tim_fx1_group_allowed(),
--   tim_validate_code(), tim_code_role94(),
--   tim_my_student_allowed(), tim_my_student_scopes().
-- =====================================================================

-- ---- L1: Representative upload — empty target refused --------------
-- (tim_rep_jwt_email + tim_rep_upload_lecture, verbatim from
-- tim_rep_upload.sql except the two target-required changes.)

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
  -- PHASE 2 FIX 11 (L1): an empty target list is REFUSED — the old
  -- default to array['All'] turned any upload whose target was lost
  -- (stale outbox meta, retry) into a row visible to EVERYONE.
  -- An EXPLICIT 'All' (the uploader checked every group) still
  -- writes one 'All' row, as before.
  if array_length(v_targets, 1) is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_required');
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
  -- (Only when the uploader EXPLICITLY chose 'All'.)
  if v_all then v_labels := array['All']; end if;
  if array_length(v_labels, 1) is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_required');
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

-- ---- L2: 13-arg doctor/admin upload — NULL/empty target refused ----
-- (Verbatim from tim_upload_identity.sql except the one
-- target-required insertion. The 10-arg wrapper is untouched.)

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
  p_actor_email text default null  -- FIX1: Google-email HINT only; identity is resolved server-side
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
  v_target_key text;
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
  -- §90 division normalisation (unchanged).
  v_div := case
    when lower(trim(coalesce(p_division, ''))) in
      ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
    when lower(trim(coalesce(p_division, ''))) in
      ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
    else null
  end;
  v_target_group := nullif(trim(coalesce(p_target_group, '')), '');
  v_target_key := public.tim_fx1_target_key(v_target_group);
  -- PHASE 2 FIX 11 (L2): a target group is REQUIRED. A NULL/empty
  -- target used to skip the bound-doctor group check below and be
  -- stored as NULL — and the readers treat NULL as "visible to
  -- all", so a target-less upload leaked to every student. The
  -- Library and doctor forms always send a target; a missing one
  -- means the target was lost (stale outbox meta) and the upload
  -- must be refused, never defaulted.
  if v_target_group is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_required');
  end if;

  -- FIX1 actor resolution (role + bound account + Google row).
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

  -- FIX1 (U1/U5 — the §70 card rule, extended to uploads): a
  -- generic Doctor ROLE code may no longer upload once any active
  -- doctor account exists. He must use his private account code
  -- (bound) or a card — an unbound doctor can no longer publish
  -- as any doctor/subject/group. Zero active accounts preserves
  -- the legacy bootstrap behaviour.
  if v_role = 'Doctor' and not v_bound then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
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

  -- §67 provenance (unchanged): a bound doctor's file is stored
  -- under HIS account name, whatever p_doctor the client claimed.
  if v_bound then
    p_doctor := v_acct_name;
  end if;

  -- FIX1 (U1/U8 — bound-doctor scope, now subject + group):
  -- §90 kept §67's "no subject refusal on uploads"; this file
  -- supersedes that decision at the owner's FIX-1 instruction —
  -- a bound doctor may only file his own subjects, his own
  -- division, and his own assigned groups. (Admin / Super Admin
  -- callers skip every bound check, as before.)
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
    -- Group: 'All' is never an assigned group; an unparseable
    -- target cannot be proven inside the assignment; a specific
    -- group outside the recorded set is refused. When the
    -- account has NO groups recorded at all, the check passes
    -- (legacy) — see tim_fx1_group_allowed.
    if v_target_group is not null then
      -- An unparseable target label cannot be proven inside the
      -- assignment, so a bound doctor's upload with one is refused.
      if v_target_key is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
      if not public.tim_fx1_group_allowed(
          case when v_div = 'prac' then v_actor -> 'prac_groups'
               when v_div = 'theo' then v_actor -> 'theo_groups'
               else coalesce(v_actor -> 'prac_groups', '[]'::jsonb)
                    || coalesce(v_actor -> 'theo_groups', '[]'::jsonb)
          end,
          v_target_key) then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
    end if;
  end if;

  -- NOTE on p_doctor for Admin / Super Admin / Representative
  -- callers: doctor_name stays the AUTHOR the admin filed (an
  -- admin legitimately files another doctor's lecture). The
  -- UPLOADER is recorded separately in uploaded_by_* below and
  -- is never a client-sent doctor name.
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

-- ---- L2 readers: a target-less row is never served to a student ----
-- (Verbatim from tim_my_schedule_lecture_files.sql except the
-- empty-target branches.)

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
           -- PHASE 2 FIX 11 (L2): a row with NO target is never
           -- served — the old first branch made every target-less
           -- row visible to all. Target-less uploads are refused
           -- at write time now; this is defence in depth.
           -- "All" reaches everyone by design (portal rule)
           public.tim_fx1_target_key(f.target_group) = 'ALL'
           -- the caller's own practical group
           or (v_prac is not null and public.tim_fx1_target_key(f.target_group) = v_prac::text)
           -- the caller's own theory group
           or (v_theo in ('A', 'B') and public.tim_fx1_target_key(f.target_group) = v_theo)
         )
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;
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
  v_key text;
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
  -- PHASE 2 FIX 11 (L2): a row with no target is NEVER served —
  -- the old rule fell through and returned its bytes to any
  -- student. Target-less uploads are refused at write time now;
  -- this is defence in depth for any such row that already exists.
  if coalesce(btrim(f.target_group), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  v_key := public.tim_fx1_target_key(f.target_group);
  if v_key <> 'ALL'
     and not (v_prac is not null and v_key = v_prac::text)
     and not (v_theo in ('A', 'B') and v_key = v_theo) then
    -- Outside the caller's scopes: report "not found" — existence is
    -- not revealed to a student from another group.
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
grant execute on function public.tim_list_my_lecture_files(text, text) to anon, authenticated;
grant execute on function public.tim_get_my_lecture_file(text, text, uuid) to anon, authenticated;

-- ---- A2 server: staff announcement list (Fix 12 gate merged) -------
-- (Verbatim from tim_announcements84.sql except the merged gate
-- patch, the Student refusal, and the two extra row keys.)

create or replace function public.tim_list_announcements(
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role  text;
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list announcements');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  -- PHASE 2 FIX 12 (FIX C, merged into Fix 11's version): a doctor
  -- signed in by job number holds a session token, not a shared
  -- code — accept it as a Doctor gate via tim_code_role94, so his
  -- التعاميم view stops being empty. (Patch verbatim from
  -- tim_role_publish_fix12.sql header.)
  if v_role is null then
    begin
      if public.tim_code_role94(trim(p_code)) is not null
        then v_role := 'Doctor';
      end if;
    exception when others then v_role := null;
    end;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  -- PHASE 2 FIX 11 (A2): this is the STAFF list — a student code
  -- must never read it (students use tim_list_my_announcements).
  -- A stale cached app calling with the shared student code gets
  -- a refusal, not the whole batch's announcements.
  if v_role = 'Student' then
    return jsonb_build_object('ok', false, 'error', 'student_use_scoped_list');
  end if;
  -- §84 BEGIN (expiry): purge every announcement whose lifetime
  -- has ended BEFORE listing, so an expired announcement is
  -- never served and the table never accumulates dead rows.
  -- This list call is the ONLY cleanup trigger — it runs on
  -- every device, so expiry needs no scheduler.
  delete from public.tim_announcements
   where expires_at <= now();
  -- §84 END
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',              a.id,
               'title',           a.title,
               'body',            a.body,
               'created_by',      a.created_by,
               'created_by_role', a.created_by_role,
               'created_at',      a.created_at,
               'expires_at',      a.expires_at,
               'target_scope',    coalesce(a.target_scope, 'ALL')
             ) as row_json,
             a.created_at as created_at
        from public.tim_announcements a
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_announcements(text) to anon, authenticated;

-- ---- S3: batch-public read (NEW) — catalogs + report only ---------
-- The student/doctor portals fetch catalogs + report through this
-- RPC instead of tim_get_published_schedule, so the whole-schedule
-- payload never reaches a student device. The per-group schedule
-- keys (prac / theo / scopes) are never returned here.
create or replace function public.tim_get_published_batch(
  p_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_email text;
  v_active boolean;
  v_payload jsonb;
begin
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    -- A job-number doctor's session token is a valid gate too
    -- (same patch as the staff announcement list above).
    if v_role is null then
      begin
        if public.tim_code_role94(btrim(p_code)) is not null
          then v_role := 'Doctor';
        end if;
      exception when others then v_role := null;
      end;
    end if;
    if v_role is null then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
  else
    v_email := nullif(auth.jwt() ->> 'email', '');
    if v_email is null then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    select active into v_active from public.tim_google_users
     where lower(email) = lower(v_email) limit 1;
    if not found or v_active is false then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
  end if;
  select payload into v_payload
    from public.tim_published_schedule
   where id = 'official';
  if v_payload is null then return null; end if;
  return jsonb_build_object(
    'catalogs', v_payload -> 'catalogs',
    'catalogsUpdatedAt', v_payload ->> 'catalogsUpdatedAt',
    'report', v_payload -> 'report',
    'reportPublishedAt', v_payload ->> 'reportPublishedAt'
  );
end;
$$;

grant execute on function public.tim_get_published_batch(text) to anon, authenticated;

-- =====================================================================
-- VERIFY (after running, in the SQL Editor):
--   select proname from pg_proc where proname in
--     ('tim_rep_upload_lecture', 'tim_upload_lecture_file',
--      'tim_list_my_lecture_files', 'tim_get_my_lecture_file',
--      'tim_list_announcements', 'tim_get_published_batch')
--     order by proname;
-- Expect all six. Live probes (code-only student):
--   select public.tim_list_my_lecture_files('<reg_id>', '<code>');
--     must never return a target-less row (none exists live).
--   select public.tim_list_announcements('<student code>');
--     must return {"ok": false, "error": "student_use_scoped_list"}.
--   select public.tim_get_published_batch('<any valid code>');
--     must return catalogs/report keys only — no prac/theo keys.
-- =====================================================================
select proname from pg_proc
 where proname in ('tim_rep_upload_lecture', 'tim_upload_lecture_file',
                   'tim_list_my_lecture_files', 'tim_get_my_lecture_file',
                   'tim_list_announcements', 'tim_get_published_batch')
 order by proname;
