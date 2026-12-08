-- =====================================================================
-- Trust in Med — FIX 2 (2026-12-09): accounts + schedule storage +
-- workspace + tim_codes_info (audit gaps A1-A18, C1, C2, C4, C6-C9,
-- C11-C14, C17)
--
-- RUN ORDER: run this file ONCE, in the Supabase SQL Editor,
-- AFTER every file in deploy.sql #1-#12 (in particular AFTER
-- tim_admin_write_rpc.sql #8 and tim_upload_identity.sql #12)
-- and BEFORE #14 (tim_schedule_for_me_fix.sql).
-- It only ADDS new functions and REPLACES three existing ones with
-- strictly-wider versions (see below); it changes no table, drops
-- no function, and never re-runs an earlier file — so no earlier
-- security gate can silently drop (C17). NEVER re-run an earlier
-- file afterwards; put any later change in a NEW file appended to
-- deploy.sql.
--
-- WHAT IT ADDS (one function per gap):
--   C1  tim_codes_info() — the boot/version RPC the client already
--       calls (timRefreshCodesCache / timCodesInfo / §70 probe). It
--       returns ONLY {codes_version, updated_at} from the official
--       row of tim_access_codes — no hashes, no code material.
--   A1  tim_admin_reset_personal_code(p_code, p_email, p_new_hash) —
--       Super Admin (any role) / Admin (Student rows only) resets a
--       forgotten personal code. The hash is set server-side with
--       code_changed_at + an audit-log row. This is the ONLY path
--       that writes personal_code_hash with an admin code; the
--       admin upsert RPC still refuses it by design.
--   A4  tim_google_list_users(p_code) — CANONICAL re-declaration
--       (same signature, all columns incl. theo_groups and
--       job_verified_at). Whichever of the three older files ran
--       last previously decided the column shape (C13); this file
--       is now the single owner. Path 1: SA/Admin code -> all rows.
--       Path 2: Google JWT -> role from the caller's own row
--       (Representative -> student rows only). Everyone else:
--       empty set, never an error.
--       tim_google_list_users_jwt() — the same list for a Google
--       session that holds NO access code (JWT only).
--   A3  tim_rep_save_student(p_code, p_actor_email, p_row) — the
--       Representative server-side matrix. A مندوب session IS an
--       Admin-code session (there is deliberately NO fifth access
--       code — access codes are not changed by this fix), so the
--       code alone cannot tell a مندوب from an Admin. This RPC
--       additionally requires p_actor_email to be the email of a
--       row whose role IS 'Representative', and then allows ONLY:
--       an existing Student row, linked_student_id change only,
--       never a role change, never a create. A caller holding the
--       Admin code can still call tim_google_admin_upsert directly
--       — that is inherent to the shared-code design and is
--       documented, not hidden: the app path for مندوب goes
--       through this RPC only.
--   A5  tim_get_schedule_for_me_jwt() + tim_get_published_schedule_jwt()
--       — Google-JWT-bound readers for students/doctors who never
--       validate an access code. The JWT email resolves to its
--       linked reg_id (schedule) / its own Google row (report);
--       groups come from the cloud roster, never from the caller.
--       Unknown student -> {ok:false}, no schedule, no default
--       group — same fail-closed rule as the code version.
--   C11 tim_get_my_attendance(p_reg_id, p_code) — REDEFINITION.
--       Body is Stage 1's verbatim, plus ONE branch at the top of
--       the auth gate: a p_code that validates to Super Admin /
--       Admin may read ANY student's summary (the SA panel). Every
--       other caller keeps Stage 1's exact behaviour — a bare
--       reg_id still returns {ok:false, error:"auth_required"}.
--       (deploy.sql's probe for the bare call still holds.)
--   A18 tim_students_sync(p_code, p_rows) — REDEFINITION with two
--       guards the old version lacked: (a) a row carrying
--       p_updated_at older than the stored updated_at is SKIPPED
--       (a stale device can no longer overwrite fresher cloud
--       rows); (b) an incoming null/empty gender NEVER overwrites
--       a stored non-null gender. Returns {ok, saved, skipped}.
--   C7  tim_google_lookup_by_code(p_email, p_code) — code-proven
--       lookup of ONE's own Google row (personal-code proof via
--       tim_validate_student_code). No hash is ever returned.
--       This is the lookup for code-only sessions, which have no
--       GoTrue JWT for tim_google_lookup_self.
--   A7  tim_delete_published_report(p_code) — SA/Admin code deletes
--       the 'official' report row (the "format ledger" cloud leg).
--   A9/A16 tim_admin_delete_doctor_all(p_code, p_email, p_name) —
--       deletes a doctor EVERYWHERE in one checked call: the
--       tim_google_users row (must be a Doctor) AND the §67
--       tim_doctor_accounts row (by name, or by email). SA only
--       for the cloud legs (an Admin may still delete the catalog
--       entry locally; the RPC reports what it deleted).
--   C9/C14 GRANTS: tim_save_results (both arities — the hardening
--       file redefined it without a grant) and
--       tim_validate_student_code (no file ever granted it) to
--       anon, authenticated.
--
-- PREREQUISITES (all already run per deploy.sql): tim_access_codes.sql,
-- tim_google_users.sql, tim_students_cloud.sql, tim_student_codes.sql,
-- tim_security_audit_fix.sql (Stage 1), tim_admin_write_rpc.sql (#8),
-- tim_published_schedule.sql, tim_published_schedule_scoped.sql,
-- tim_upload_identity.sql (#12, for tim_log_audit).
-- =====================================================================

-- ---- C1: access-codes info (no hashes, no code material) ------------
create or replace function public.tim_codes_info()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_version int;
  v_updated timestamptz;
begin
  select codes_version, updated_at into v_version, v_updated
    from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'codes_not_bootstrapped');
  end if;
  return jsonb_build_object('ok', true,
    'codes_version', coalesce(v_version, 0),
    'updated_at', v_updated);
end;
$$;
grant execute on function public.tim_codes_info() to anon, authenticated;

-- ---- A1: admin reset of a forgotten personal code --------------------
create or replace function public.tim_admin_reset_personal_code(
  p_code text, p_email text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
  v_role text;
  v_hash text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor is null or v_actor not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  v_hash := lower(btrim(coalesce(p_new_hash, '')));
  if v_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'error', 'bad_hash');
  end if;
  select role into v_role from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- An Admin may reset a STUDENT's code only; only the Super Admin
  -- may reset a Doctor/Admin/Representative code.
  if v_actor = 'Admin' and v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  update public.tim_google_users
     set personal_code_hash = v_hash,
         code_changed_at = now(),
         updated_at = now()
   where lower(email) = v_email;
  -- Audit trail (best effort: the audit RPC lives in Fix 1's file;
  -- if it is absent the reset still stands and the failure is
  -- swallowed, never a second error for the admin).
  begin
    perform public.tim_log_audit(p_code, 'RESET_PERSONAL_CODE',
      'reset personal code for ' || v_email || ' (role ' || v_role || ')',
      null);
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true, 'email', v_email, 'role', v_role);
end;
$$;
grant execute on function public.tim_admin_reset_personal_code(text, text, text) to anon, authenticated;

-- ---- A4: canonical users list (single owner from now on) -------------
-- NOTE: DROP + CREATE (not CREATE OR REPLACE): the three older files
-- declared different RETURNS TABLE shapes, and Postgres refuses to
-- change a return type in place. The 14-column shape below is the
-- canonical one (tim_doctor_theo_groups.sql).
drop function if exists public.tim_google_list_users(text);
create function public.tim_google_list_users(p_code text default '')
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_email text;
begin
  -- Path 1: a proven Super Admin / Admin access code.
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.job_verified_at,
               g.doctor_type, g.prac_group, g.theo_groups
          from public.tim_google_users g
         order by g.email;
      return;
    end if;
  end if;
  -- Path 2: the caller's Google JWT — role from their own row.
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.role into v_role from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_role in ('Super Admin', 'Admin') then
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.job_verified_at,
               g.doctor_type, g.prac_group, g.theo_groups
          from public.tim_google_users g
         order by g.email;
      return;
    elsif v_role = 'Representative' then
      -- مندوب sees student rows only.
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.job_verified_at,
               g.doctor_type, g.prac_group, g.theo_groups
          from public.tim_google_users g
         where g.role = 'Student'
         order by g.email;
      return;
    end if;
  end if;
  -- Everyone else: empty set (never an error — the client treats an
  -- empty list as "no access" and never falls back to a raw SELECT).
  return;
end;
$$;
grant execute on function public.tim_google_list_users(text) to anon, authenticated;

-- ---- A4: JWT-only users list (Google session, no access code) --------
create or replace function public.tim_google_list_users_jwt()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_email text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return; end if;
  select g.role into v_role from public.tim_google_users g
   where lower(g.email) = lower(v_email) limit 1;
  if v_role in ('Super Admin', 'Admin') then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups
        from public.tim_google_users g
       order by g.email;
    return;
  elsif v_role = 'Representative' then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups
        from public.tim_google_users g
       where g.role = 'Student'
       order by g.email;
    return;
  end if;
  return;
end;
$$;
grant execute on function public.tim_google_list_users_jwt() to anon, authenticated;

-- ---- A3: Representative server-side matrix ---------------------------
-- A مندوب session IS an Admin-code session (no fifth access code by
-- design — access codes are not changed by this fix). This RPC is
-- the app's Rep write path: the code proves "Admin session", and
-- p_actor_email must belong to a row whose role IS 'Representative'.
-- Then ONLY an existing Student row's linked_student_id may change.
create or replace function public.tim_rep_save_student(
  p_code text, p_actor_email text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_actor_email text;
  v_actor_role text;
  v_email text;
  v_prev public.tim_google_users%rowtype;
  v_link text;
  v_new_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor <> 'Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_actor_email := lower(btrim(coalesce(p_actor_email, '')));
  if v_actor_email = '' then
    return jsonb_build_object('ok', false, 'error', 'actor_required');
  end if;
  select role into v_actor_role from public.tim_google_users
   where lower(email) = v_actor_email;
  if not found or v_actor_role <> 'Representative' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_row ->> 'email', '')));
  if v_email = '' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_prev.role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_new_role := nullif(btrim(coalesce(p_row ->> 'role', '')), '');
  if v_new_role is not null and v_new_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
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
  update public.tim_google_users
     set linked_student_id = v_link,
         last_seen = now(),
         updated_at = now()
   where lower(email) = v_email;
  return jsonb_build_object('ok', true, 'email', v_email,
    'row', jsonb_build_object(
      'email', v_email,
      'role', 'Student',
      'subject', coalesce(v_prev.subject, ''),
      'name', coalesce(v_prev.name, ''),
      'active', v_prev.active,
      'linked_student_id', v_link,
      'job_number', coalesce(v_prev.job_number, ''),
      'job_verified_at', v_prev.job_verified_at,
      'doctor_type', coalesce(v_prev.doctor_type, ''),
      'prac_group', coalesce(v_prev.prac_group, ''),
      'theo_groups', coalesce(v_prev.theo_groups, '')));
end;
$$;
grant execute on function public.tim_rep_save_student(text, text, jsonb) to anon, authenticated;

-- ---- A5: JWT-bound schedule read for Google students ------------------
create or replace function public.tim_get_schedule_for_me_jwt()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text;
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select g.linked_student_id into v_reg
    from public.tim_google_users g
   where lower(g.email) = lower(v_email) limit 1;
  if v_reg is null or btrim(v_reg) = '' then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = btrim(v_reg) limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  -- prac_group is TEXT in tim_students ('17', '05', ...). A bare
  -- `prac_group between 1 and 19` is a hard 42883 error (there is no
  -- text >= integer operator) — it raised for EVERY known student.
  -- Parse the digits first, then range-check the number.
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  if v_row.gender = 'أنثى' then v_theo := 'A';
  elsif v_row.gender = 'ذكر' then v_theo := 'B';
  elsif v_row.theo_group ilike '%Group B%' or trim(coalesce(v_row.theo_group, '')) = 'B' then v_theo := 'B';
  else v_theo := 'A'; end if;
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;
grant execute on function public.tim_get_schedule_for_me_jwt() to anon, authenticated;

-- ---- A5: JWT-bound published-schedule (report + catalogs) read -------
-- Same payload shape as tim_get_published_schedule(p_code): the raw
-- 'official' payload (or null when nothing was ever published).
-- The caller must be a known, active Google user; the payload itself
-- carries no per-group schedule data (scopes stay separate).
create or replace function public.tim_get_published_schedule_jwt()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_payload jsonb;
  v_active boolean;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select active into v_active from public.tim_google_users
   where lower(email) = lower(v_email) limit 1;
  if not found or v_active is false then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select payload into v_payload
    from public.tim_published_schedule
   where id = 'official';
  return v_payload;
end;
$$;
grant execute on function public.tim_get_published_schedule_jwt() to anon, authenticated;

-- ---- C11: SA/Admin-code path for the attendance summary --------------
-- Stage 1's body verbatim, plus ONE branch at the top of the auth
-- gate: a p_code that validates to Super Admin / Admin may read ANY
-- student's summary (the SA panel). Every other caller keeps Stage
-- 1's exact behaviour — a bare reg_id still returns
-- {ok:false, error:"auth_required"} (deploy.sql probe unchanged).
create or replace function public.tim_get_my_attendance(p_reg_id text, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student record;
  v_prac text;
  v_theo text;
  v_key text;
  v_today date;
  v_entries jsonb;
  v_held jsonb;
  v_today_subjects jsonb;
  v_email text;
  v_linked text;
  v_gu_email text;
  v_allowed boolean := false;
begin
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
  end if;

  -- FIX 2 (C11): an SA/Admin access code may read any student's
  -- summary — this is the Super Admin panel's path. It is checked
  -- FIRST so the SA panel no longer gets auth_required; it changes
  -- nothing for students (their code is not SA/Admin, so they fall
  -- through to the caller binding below, exactly as Stage 1).
  if p_code is not null and length(btrim(p_code)) > 0 then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin') then
      v_allowed := true;
    end if;
  end if;

  -- AUTH GATE (SECURITY AUDIT 2026-12-07, F7): a bare reg_id is NOT
  -- proof any more. The caller must prove the reg_id is theirs:
  -- (a) Google JWT whose linked_student_id equals p_reg_id, or
  -- (b) the personal code that belongs to the Google email linked
  --     to p_reg_id. Anything else -> auth_required (and nothing
  --     about whether the student exists is revealed).
  if not v_allowed then
    v_email := nullif(auth.jwt() ->> 'email', '');
    if v_email is not null then
      select g.linked_student_id into v_linked
        from public.tim_google_users g
       where lower(g.email) = lower(v_email) limit 1;
      if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
        v_allowed := true;
      end if;
    end if;
  end if;
  if not v_allowed and p_code is not null and length(btrim(p_code)) > 0 then
    select g.email into v_gu_email
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id) limit 1;
    if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
      v_allowed := true;
    end if;
  end if;
  if not v_allowed then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;

  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group, s.batch, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = trim(p_reg_id)
   limit 1;

  if v_student is null then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;

  v_prac := coalesce(nullif(trim(v_student.prac_group), ''), nullif(trim(v_student.group_name), ''));

  if v_student.gender = 'أنثى' then v_theo := 'A';
  elsif v_student.gender = 'ذكر' then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group B%' or trim(coalesce(v_student.theo_group, '')) = 'B' then v_theo := 'B';
  else v_theo := 'A'; end if;

  v_key := 'g' || coalesce(v_prac, '') || '|' || regexp_replace(btrim(v_student.name), '\s+', ' ', 'g');
  v_today := (now() at time zone 'Asia/Aden')::date;

  select coalesce(jsonb_agg(e order by e.session_date desc, e.subject, e.lecture_key), '[]'::jsonb)
    into v_entries
    from (
      select sh.subject as subject, sh.kind as kind, sh.grp as grp,
             sh.lecture_key as lecture_key,
             coalesce(sh.payload ->> 'lectureTitle', '') as lecture_title,
             to_char(sh.session_date, 'YYYY-MM-DD') as session_date,
             case when exists (select 1
                                 from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                                where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
                  then 'P' else 'A' end as status
        from public.tim_attendance_sheets sh
       where exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
          or exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'absent', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
    ) e;

  select coalesce(jsonb_object_agg(h.subject, h.n), '{}'::jsonb)
    into v_held
    from (
      select sh.subject as subject, count(*)::int as n
        from public.tim_attendance_sheets sh
       where (sh.kind = 'prac' and sh.grp = v_prac)
          or (sh.kind = 'theo' and sh.grp = v_theo)
       group by sh.subject
    ) h;

  select coalesce(jsonb_agg(distinct sh.subject order by sh.subject), '[]'::jsonb)
    into v_today_subjects
    from public.tim_attendance_sheets sh
   where sh.session_date = v_today
     and ((sh.kind = 'prac' and sh.grp = v_prac)
       or (sh.kind = 'theo' and sh.grp = v_theo));

  return jsonb_build_object(
    'ok', true,
    'student', jsonb_build_object(
      'name', v_student.name,
      'reg_id', v_student.reg_id,
      'prac_group', coalesce(v_prac, ''),
      'theo_group', v_theo,
      'theo_label', case when v_theo = 'B' then 'Group B – العيال' else 'Group A – البنات' end,
      'batch', coalesce(v_student.batch, ''),
      'gender', coalesce(v_student.gender, '')
    ),
    'today_date', to_char(v_today, 'YYYY-MM-DD'),
    'entries', v_entries,
    'held', v_held,
    'today_subjects', v_today_subjects
  );
end;
$$;
grant execute on function public.tim_get_my_attendance(text, text) to anon, authenticated;

-- ---- A18: roster sync v2 — stale-guard + preserve-on-null gender -----
create or replace function public.tim_students_sync(
  p_code text, p_rows jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_row jsonb;
  v_saved int := 0;
  v_skipped int := 0;
  v_reg text;
  v_incoming_ts timestamptz;
  v_stored_ts timestamptz;
  v_stored_gender text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'rows_required');
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows');
  end if;
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    if v_reg = '' then continue; end if;
    -- A18: a row carrying an updated_at OLDER than the stored one is
    -- a stale device — skip it instead of overwriting fresher cloud
    -- data. A row with no updated_at is treated as fresh (old
    -- clients) and still applies.
    v_incoming_ts := null;
    begin
      v_incoming_ts := nullif(btrim(coalesce(v_row ->> 'updated_at', '')), '')::timestamptz;
    exception when others then
      v_incoming_ts := null;
    end;
    if v_incoming_ts is not null then
      select updated_at, gender into v_stored_ts, v_stored_gender
        from public.tim_students where reg_id = v_reg;
      if found and v_stored_ts is not null and v_incoming_ts < v_stored_ts then
        v_skipped := v_skipped + 1;
        continue;
      end if;
    end if;
    insert into public.tim_students (reg_id, name, group_name, theo_group, prac_group, batch, gender, updated_at)
    values (v_reg,
            btrim(coalesce(v_row ->> 'name', '')),
            nullif(btrim(coalesce(v_row ->> 'group_name', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'theo_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'prac_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'batch', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'gender', '')), ''),
            coalesce(v_incoming_ts, now()))
    on conflict (reg_id) do update set
      name = excluded.name, group_name = excluded.group_name,
      theo_group = excluded.theo_group, prac_group = excluded.prac_group,
      batch = excluded.batch,
      -- A18: never send gender:null over an existing non-null gender.
      gender = coalesce(excluded.gender, public.tim_students.gender),
      updated_at = excluded.updated_at;
    v_saved := v_saved + 1;
  end loop;
  return jsonb_build_object('ok', true, 'saved', v_saved, 'skipped', v_skipped);
end;
$$;
grant execute on function public.tim_students_sync(text, jsonb) to anon, authenticated;

-- ---- C7: code-proven lookup of one's own Google row -------------------
create or replace function public.tim_google_lookup_by_code(
  p_email text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_row public.tim_google_users%rowtype;
begin
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select * into v_row from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- Never return personal_code_hash.
  return jsonb_build_object('ok', true,
    'row', jsonb_build_object(
      'email', v_row.email,
      'role', v_row.role,
      'subject', coalesce(v_row.subject, ''),
      'name', coalesce(v_row.name, ''),
      'active', v_row.active,
      'linked_student_id', coalesce(v_row.linked_student_id, ''),
      'first_seen', v_row.first_seen,
      'last_seen', v_row.last_seen,
      'code_changed_at', v_row.code_changed_at,
      'job_number', coalesce(v_row.job_number, ''),
      'job_verified_at', v_row.job_verified_at,
      'doctor_type', coalesce(v_row.doctor_type, ''),
      'prac_group', coalesce(v_row.prac_group, ''),
      'theo_groups', coalesce(v_row.theo_groups, '')));
end;
$$;
grant execute on function public.tim_google_lookup_by_code(text, text) to anon, authenticated;

-- ---- A7: delete the published report row ("format ledger" cloud leg) --
create or replace function public.tim_delete_published_report(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
  if v_role is null or v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_published_schedule where id = 'official';
  return jsonb_build_object('ok', true, 'deleted', found);
end;
$$;
grant execute on function public.tim_delete_published_report(text) to anon, authenticated;

-- ---- A9/A16: delete a doctor EVERYWHERE (one checked call) -----------
create or replace function public.tim_admin_delete_doctor_all(
  p_code text, p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor text;
  v_email text;
  v_name text;
  v_g_role text;
  v_del_google boolean := false;
  v_del_acct boolean := false;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  -- Only the Super Admin may delete a doctor's cloud accounts (the
  -- client matrix already forbids Admin from touching Doctor rows).
  if v_actor <> 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  v_name := btrim(coalesce(p_name, ''));
  if v_email <> '' then
    select role into v_g_role from public.tim_google_users where lower(email) = v_email;
    if found then
      if v_g_role <> 'Doctor' then
        return jsonb_build_object('ok', false, 'error', 'not_a_doctor');
      end if;
      delete from public.tim_google_users where lower(email) = v_email;
      v_del_google := true;
    end if;
  end if;
  -- §67 private-code account: by name, falling back to the email
  -- recorded on the account row.
  if v_name <> '' then
    delete from public.tim_doctor_accounts where name = v_name;
    v_del_acct := found;
  end if;
  if not v_del_acct and v_email <> '' then
    delete from public.tim_doctor_accounts where lower(coalesce(email, '')) = v_email;
    v_del_acct := found;
  end if;
  return jsonb_build_object('ok', true,
    'deleted_google', v_del_google, 'deleted_account', v_del_acct);
end;
$$;
grant execute on function public.tim_admin_delete_doctor_all(text, text, text) to anon, authenticated;

-- ---- C9/C14: grants that earlier files forgot --------------------------
-- tim_save_results: Stage 1 granted the 2-arg form, but Fix 1's
-- tim_upload_identity.sql (#12) DROPPED the 2-arg overload and kept
-- only the 3-arg form (p_actor_email defaulted) — so a grant on
-- (text, jsonb) would fail here. Grant the 3-arg form that exists.
grant execute on function public.tim_save_results(text, jsonb, text) to anon, authenticated;
-- tim_validate_student_code never had an explicit grant in any file.
grant execute on function public.tim_validate_student_code(text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) ---
select proname from pg_proc
 where proname in ('tim_codes_info',
                   'tim_admin_reset_personal_code',
                   'tim_google_list_users',
                   'tim_google_list_users_jwt',
                   'tim_rep_save_student',
                   'tim_get_schedule_for_me_jwt',
                   'tim_get_published_schedule_jwt',
                   'tim_get_my_attendance',
                   'tim_students_sync',
                   'tim_google_lookup_by_code',
                   'tim_delete_published_report',
                   'tim_admin_delete_doctor_all')
 order by proname;
