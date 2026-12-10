-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 19: gender-scoped Representatives
-- SQL #27 — NOT RUN YET. Parent runs it via the cloud browser, ONE
-- file, stop on first failure, after the Fix 19 client is ready to
-- deploy. ORDERING MATTERS (see §7): tim_rep_upload_lecture changes
-- signature (12 args -> 13), so run this SQL BEFORE deploying the new
-- client. Between the SQL run and the client deploy, Rep uploads fail
-- with an honest "not enabled" (PGRST202) error — nothing is written
-- wrongly in either direction.
--
-- WHAT IT DOES
--   1. Adds tim_google_users.rep_scope ('boys' = مندوب العيال,
--      'girls' = مندوبة البنات, NULL = unscoped -> fail closed).
--   2. Backfills the single existing Representative row to 'boys'
--      ONLY when exactly one Representative row exists (the owner,
--      the boys' Rep). Idempotent; does nothing once two Reps exist.
--   3. tim_google_lookup_self returns rep_scope (DROP + CREATE: the
--      RETURNS TABLE changes, so CREATE OR REPLACE cannot do it).
--   4. tim_google_admin_upsert accepts/validates/writes/returns
--      rep_scope (one seat per gender, enforced server-side).
--   5. tim_rep_list_attendance_sheets filters sheets by the caller's
--      scope; NULL scope -> empty list.
--   6. tim_rep_save_attendance refuses out-of-scope sheets.
--   7. tim_rep_upload_lecture: new p_kind param (default 'lecture');
--      'All' only for a handout (malzama); each target group must be
--      inside the caller's gender scope.
--   8. tim_rep_publish_schedule_scope refuses out-of-scope fragments.
--
-- WHAT IT DOES NOT DO: no other tables, no RLS changes (all writes
-- stay behind the SECURITY DEFINER RPCs), no codes, no secrets.
-- tim_rep_save_student_jwt / delete RPCs (link-time gender check) and
-- tim_get_my_attendance held-with-dates are NOT in this file — see
-- FIX19-NOTES.md H-19-2 / H-19-4 (SQL #28 if needed).
-- =====================================================================

-- ---- 1) Column -------------------------------------------------------
alter table public.tim_google_users
  add column if not exists rep_scope text
  check (rep_scope is null or rep_scope in ('boys', 'girls'));

-- ---- 2) Guarded backfill ---------------------------------------------
-- The single existing Representative is the owner (boys' Rep). Only
-- when EXACTLY ONE Representative row exists; once two Reps exist the
-- SA sets each scope in the Users panel instead.
update public.tim_google_users set rep_scope = 'boys'
 where role = 'Representative' and rep_scope is null
   and (select count(*) from public.tim_google_users
         where role = 'Representative') = 1;

-- ---- 3) tim_google_lookup_self: return rep_scope ----------------------
-- DROP + CREATE is required: CREATE OR REPLACE cannot change a
-- RETURNS TABLE. The gap is covered by the client's direct-SELECT
-- fallback (existing behaviour while the RPC is missing).
drop function if exists public.tim_google_lookup_self();

create or replace function public.tim_google_lookup_self()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text, rep_scope text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.linked_student_id, g.first_seen, g.last_seen,
           g.code_changed_at, g.job_number, g.job_verified_at,
           g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
      from public.tim_google_users g
     where lower(g.email) = lower(v_email)
     limit 1;
end;
$$;
grant execute on function public.tim_google_lookup_self() to anon, authenticated;

-- ---- 4) tim_google_admin_upsert: accept rep_scope --------------------
-- Full current body (tim_admin_write_rpc.sql) + rep_scope handling.
-- Signature unchanged: rep_scope rides inside p_row jsonb.
create or replace function public.tim_google_admin_upsert(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
  v_prev  public.tim_google_users%rowtype;
  v_saved public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_role text;
  v_new_role text;
  v_link text;
  v_job  text;
  v_theo text;
  v_dup  text;
  v_scope text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor not in ('Super Admin', 'Admin', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_row ->> 'email', '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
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
  if not public.tim_admin_can_manage(v_actor, v_role, v_new_role) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- A مندوب may not CREATE accounts from the manage path.
  if not v_has_prev and v_actor = 'Representative' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- FIX 19: rep_scope — 'boys' (مندوب العيال) / 'girls' (مندوبة البنات).
  -- An OMITTED key preserves the previous scope (like linked_student_id);
  -- an explicitly-sent empty value clears it. Only a Representative row
  -- may carry a scope; any other final role clears it. Two ACTIVE
  -- Representatives may never hold the same scope (one seat per gender).
  if (p_row ? 'rep_scope') then
    v_scope := nullif(btrim(coalesce(p_row ->> 'rep_scope', '')), '');
  else
    v_scope := v_prev.rep_scope;
  end if;
  if v_scope is not null and v_scope not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'bad_rep_scope');
  end if;
  if coalesce(v_new_role, v_role) <> 'Representative' then
    v_scope := null;
  end if;
  if v_scope is not null then
    if exists (select 1 from public.tim_google_users
                where role = 'Representative' and rep_scope = v_scope
                  and active and lower(email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_taken');
    end if;
  end if;
  -- linked_student_id: an OMITTED key preserves the previous link
  -- (a partial update must never unlink a student by accident); an
  -- explicitly-sent empty value clears it.
  if (p_row ? 'linked_student_id') then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  -- Linking a code-protected رقم القيد is refused outright.
  if v_link is not null and v_link is distinct from v_prev.linked_student_id then
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link
                  and g.personal_code_hash is not null
                  and btrim(g.personal_code_hash) <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
  end if;
  -- job_number: same preservation rule as the link above.
  if (p_row ? 'job_number') then
    v_job := nullif(regexp_replace(btrim(coalesce(p_row ->> 'job_number', '')), '[\s-]', '', 'g'), '');
  else
    v_job := v_prev.job_number;
  end if;
  -- theo_groups: theory-doctor assignment (A / B / A,B); null otherwise.
  v_theo := nullif(btrim(coalesce(p_row ->> 'theo_groups', '')), '');
  if v_job is not null and coalesce(v_new_role, v_role) = 'Doctor' then
    select email into v_dup from public.tim_google_users
     where job_number is not null
       and regexp_replace(job_number, '[\s-]', '', 'g') = v_job
       and lower(email) <> v_email limit 1;
    if v_dup is not null then
      return jsonb_build_object('ok', false, 'error', 'job_number_taken');
    end if;
  end if;
  insert into public.tim_google_users
    (email, role, subject, name, active, linked_student_id,
     first_seen, last_seen, code_changed_at, job_number,
     job_verified_at, doctor_type, prac_group, theo_groups, rep_scope, updated_at)
  values
    (v_email,
     coalesce(v_new_role, v_role),
     nullif(btrim(coalesce(p_row ->> 'subject', '')), ''),
     nullif(btrim(coalesce(p_row ->> 'name', '')), ''),
     coalesce((p_row ->> 'active')::boolean, true),
     v_link,
     coalesce(nullif(btrim(coalesce(p_row ->> 'first_seen', '')), '')::timestamptz, now()),
     now(),
     nullif(btrim(coalesce(p_row ->> 'code_changed_at', '')), '')::timestamptz,
     case when coalesce(v_new_role, v_role) = 'Doctor' then v_job else null end,
     -- a changed job number voids the old verification
     case when v_job is distinct from v_prev.job_number then null
          else v_prev.job_verified_at end,
     nullif(btrim(coalesce(p_row ->> 'doctor_type', '')), ''),
     nullif(btrim(coalesce(p_row ->> 'prac_group', '')), ''),
     case when coalesce(v_new_role, v_role) = 'Doctor'
               and coalesce(nullif(btrim(coalesce(p_row ->> 'doctor_type', '')), ''), v_prev.doctor_type) = 'theo'
          then v_theo else null end,
     v_scope,
     now())
  on conflict (email) do update set
    role = excluded.role,
    subject = excluded.subject,
    name = excluded.name,
    active = excluded.active,
    linked_student_id = excluded.linked_student_id,
    last_seen = now(),
    job_number = excluded.job_number,
    job_verified_at = excluded.job_verified_at,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = excluded.rep_scope,
    updated_at = now()
  returning * into v_saved;
  -- personal_code_hash is NEVER written by this RPC (codes only move
  -- through tim_google_set_personal_code, with current-code proof).
  -- The saved row is returned so the client can VERIFY the write
  -- server-side (an anon re-read could never see the row).
  return jsonb_build_object('ok', true, 'email', v_email,
    'row', jsonb_build_object(
      'email', v_saved.email,
      'role', v_saved.role,
      'subject', v_saved.subject,
      'name', v_saved.name,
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
grant execute on function public.tim_google_admin_upsert(text, jsonb) to anon, authenticated;

-- ---- 5) tim_rep_list_attendance_sheets: scope filter -----------------
-- Full current body (tim_rep_attendance.sql) + the gender filter.
-- A Rep with no scope sees NOTHING (empty list, fail closed).
create or replace function public.tim_rep_list_attendance_sheets()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_scope text;
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  -- FIX 19: resolve the caller's Rep seat. No scope -> no sheets.
  select g.rep_scope into v_scope from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if v_scope is null then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by session_date, subject, kind, grp, lecture_key), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'subject',      s.subject,
               'kind',         s.kind,
               'grp',          s.grp,
               'lecture_key',  s.lecture_key,
               'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
               'payload',      s.payload
             ) as row_json,
             s.session_date as session_date,
             s.subject as subject, s.kind as kind, s.grp as grp, s.lecture_key as lecture_key
        from public.tim_attendance_sheets s
       where (v_scope = 'boys' and ((s.kind = 'theo' and s.grp = 'B') or (s.kind = 'prac' and s.grp ~ '^[0-9]+$' and s.grp::int between 10 and 19)))
          or (v_scope = 'girls' and ((s.kind = 'theo' and s.grp = 'A') or (s.kind = 'prac' and s.grp ~ '^[0-9]+$' and s.grp::int between 1 and 9)))
       order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
       limit 5000
    ) q;
  return v_items;
end;
$$;
grant execute on function public.tim_rep_list_attendance_sheets() to anon, authenticated;

-- ---- 6) tim_rep_save_attendance: scope check -------------------------
-- Full current body (tim_rep_attendance.sql) + the gender check, placed
-- after the kind/grp format validation (so p_grp is already proven
-- well-formed when it is range-checked here).
create or replace function public.tim_rep_save_attendance(
  p_subject     text,
  p_kind        text,
  p_grp         text,
  p_lecture_key text,
  p_payload     jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_date date;
  v_payload jsonb;
  v_rep_ok boolean := true;
  v_scope text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to save attendance');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;

  -- §66 — REVOCATION (server-side at last): while rep_can_mark is
  -- false, a Rep save is refused before any validation or write.
  -- The read fails OPEN only when the singleton was never created
  -- (pre-§66 database); once this file has run, the flag governs.
  begin
    select c.rep_can_mark into v_rep_ok
      from public.tim_attendance_control c
     where c.id = 1;
    if v_rep_ok is null then v_rep_ok := true; end if;
  exception when others then
    v_rep_ok := true;
  end;
  if not v_rep_ok then
    return jsonb_build_object('ok', false, 'error', 'rep_marking_revoked');
  end if;

  if p_subject is null or length(trim(p_subject)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  if p_grp is null or length(trim(p_grp)) = 0 or length(p_grp) > 3 then
    return jsonb_build_object('ok', false, 'error', 'group is required');
  end if;
  if p_kind = 'theo' and p_grp not in ('A', 'B') then
    return jsonb_build_object('ok', false, 'error', 'theoretical group must be A or B');
  end if;
  if p_kind = 'prac' and p_grp !~ '^[0-9]{1,3}$' then
    return jsonb_build_object('ok', false, 'error', 'practical group must be a number');
  end if;
  -- FIX 19: gender scope — a Rep saves only his/her gender's sheets.
  select g.rep_scope into v_scope from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if (p_kind = 'theo' and ((v_scope = 'boys' and trim(p_grp) <> 'B') or (v_scope = 'girls' and trim(p_grp) <> 'A')))
     or (p_kind = 'prac' and ((v_scope = 'boys' and trim(p_grp)::int not between 10 and 19) or (v_scope = 'girls' and trim(p_grp)::int not between 1 and 9))) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if p_lecture_key is null or length(trim(p_lecture_key)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'lecture_key is required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be an object');
  end if;
  begin
    v_date := (p_payload ->> 'sessionDate')::date;
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'payload.sessionDate must be a valid YYYY-MM-DD date');
  end;
  if v_date is null then
    return jsonb_build_object('ok', false, 'error', 'payload.sessionDate is required');
  end if;
  if p_payload -> 'present' is not null and jsonb_typeof(p_payload -> 'present') <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.present must be an array');
  end if;
  if p_payload -> 'absent' is not null and jsonb_typeof(p_payload -> 'absent') <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.absent must be an array');
  end if;
  -- A Rep corrects like an Admin (upsert): only a Doctor is barred
  -- from overwriting an already-saved sheet (fix63 rule, unchanged).
  v_payload := p_payload
    || jsonb_build_object('savedBy', 'Representative',
        'savedByName', coalesce(v_name, ''),
        'savedByEmail', v_email,
        'savedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  insert into public.tim_attendance_sheets
    (subject, kind, grp, lecture_key, session_date, payload, saved_by_role, updated_at)
  values
    (trim(p_subject), p_kind, trim(p_grp), trim(p_lecture_key), v_date, v_payload, 'Representative', now())
  on conflict (subject, kind, grp, lecture_key, session_date)
  do update set payload = excluded.payload,
                saved_by_role = excluded.saved_by_role,
                updated_at = now();
  return jsonb_build_object('ok', true, 'saved_by_role', 'Representative',
    'saved_by_name', v_name, 'saved_by_email', v_email, 'session_date', v_date);
end;
$$;
grant execute on function public.tim_rep_save_attendance(text, text, text, text, jsonb) to anon, authenticated;

-- ---- 7) tim_rep_upload_lecture: p_kind + scope checks -----------------
-- DROP + CREATE is required: the new p_kind parameter changes the
-- signature (12 args -> 13), and CREATE OR REPLACE would leave the old
-- 12-arg function live with NO scope check. Deploy order: run this
-- SQL FIRST, then the new client (which passes p_kind). Between the
-- two, Rep uploads fail with an honest "function not found" error.
drop function if exists public.tim_rep_upload_lecture(text, text, text, text, text, text, text, text, text, text, text, text);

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
  p_target_groups text default null,
  p_kind          text default 'lecture'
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
  v_scope text;
  v_kind text;
  v_n int;
  v_l text;
begin
  -- 1) Representative identity — JWT only, no code of any kind.
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to upload');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  -- FIX 19: resolve the caller's Rep seat. No scope -> no upload.
  select g.rep_scope into v_scope from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  -- p_kind: 'lecture' (default) or 'malzama' (handout). Anything else
  -- is refused with an honest error — a kind must never be guessed.
  v_kind := coalesce(nullif(btrim(p_kind), ''), 'lecture');
  if v_kind not in ('lecture', 'malzama') then
    return jsonb_build_object('ok', false, 'error', 'bad_kind');
  end if;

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
  -- single target. Every label must be a known group label AND inside
  -- the caller's gender scope, else the whole upload is refused
  -- (nothing is written).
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
    if v_t = 'All' then
      -- FIX 19: 'All' is a HANDOUT (ملزمة) target only — the settled
      -- rule sends a ملزمة to everyone. A lecture to 'All' from a
      -- gender-scoped Rep is a leak and is refused.
      if v_kind <> 'malzama' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
      end if;
      v_all := true; continue;
    end if;
    if v_t ~ '^Practical Group [0-9]{2}$'
       or v_t ~ '^Group [AB]( .*)?$'
       or v_t in ('A', 'B') then
      -- FIX 19: the target group must be inside the caller's gender scope.
      if v_t ~ '^Practical Group [0-9]{2}$' then
        v_n := (regexp_match(v_t, '[0-9]{2}$'))[1]::int;
        if (v_scope = 'boys' and (v_n < 10 or v_n > 19)) or (v_scope = 'girls' and (v_n < 1 or v_n > 9)) then
          return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
        end if;
      else
        v_l := case when v_t in ('A', 'B') then v_t else split_part(v_t, ' ', 2) end;
        if (v_scope = 'boys' and v_l <> 'B') or (v_scope = 'girls' and v_l <> 'A') then
          return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
        end if;
      end if;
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
    'uploaded_by_name', v_name, 'uploaded_by_email', v_email);
end;
$$;
grant execute on function public.tim_rep_upload_lecture(text, text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;

-- ---- 8) tim_rep_publish_schedule_scope: scope check ------------------
-- Full current body (tim_rep_lecture_manage.sql) + the gender check,
-- placed right after the scope is split into kind/group (so the check
-- reads the same values the payload validation below uses).
create or replace function public.tim_rep_publish_schedule_scope(
  p_scope   text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_now timestamptz := now();
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
  v_scope text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to publish');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  if (p_payload ->> 'scope') <> p_scope then
    return jsonb_build_object('ok', false, 'error', 'payload scope does not match the requested scope');
  end if;
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
  -- FIX 19: gender scope — a Rep publishes only his/her gender's
  -- fragments (theo A / prac 1–9 = girls; theo B / prac 10–19 = boys).
  select g.rep_scope into v_scope from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if (v_kind = 'theo' and ((v_scope = 'boys' and v_group <> 'B') or (v_scope = 'girls' and v_group <> 'A')))
     or (v_kind = 'prac' and v_group ~ '^[0-9]+$' and ((v_scope = 'boys' and v_group::int not between 10 and 19) or (v_scope = 'girls' and v_group::int not between 1 and 9))) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if v_kind = 'prac' then
    v_prac := p_payload -> 'prac';
    if v_prac is null or jsonb_typeof(v_prac) <> 'array' or jsonb_array_length(v_prac) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must carry exactly one group');
    end if;
    if (v_prac -> 0 ->> 'id') <> v_group then
      return jsonb_build_object('ok', false, 'error', 'prac group does not match the scope');
    end if;
    if p_payload -> 'theo' is not null and p_payload -> 'theo' <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must not carry theo data');
    end if;
  else
    v_theo := p_payload -> 'theo';
    if v_theo is null or jsonb_typeof(v_theo) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry its group');
    end if;
    if (select count(*) from jsonb_object_keys(v_theo)) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry exactly one group');
    end if;
    if not (v_theo ? v_group) then
      return jsonb_build_object('ok', false, 'error', 'theo group does not match the scope');
    end if;
    if p_payload -> 'prac' is not null and p_payload -> 'prac' <> '[]'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must not carry prac data');
    end if;
  end if;
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values (p_scope, p_payload, 'Representative', v_now,
    nullif(btrim(coalesce(v_name, '')), ''), v_email)
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'updated_at', v_now,
    'published_by', 'Representative',
    'published_by_name', v_name, 'published_by_email', v_email);
end;
$$;
grant execute on function public.tim_rep_publish_schedule_scope(text, jsonb) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (run after the file succeeds — expected results in
-- comments; stop and report if anything differs)
--   1. Representative rows with their scopes: the single existing
--      Representative must show rep_scope = 'boys'.
--   2. All six functions present in pg_proc.
-- =====================================================================
select email, role, rep_scope
  from public.tim_google_users
 where role = 'Representative'
 order by email;

select proname
  from pg_proc
 where proname in ('tim_google_admin_upsert', 'tim_google_lookup_self',
                   'tim_rep_list_attendance_sheets', 'tim_rep_save_attendance',
                   'tim_rep_upload_lecture', 'tim_rep_publish_schedule_scope')
 order by proname;
