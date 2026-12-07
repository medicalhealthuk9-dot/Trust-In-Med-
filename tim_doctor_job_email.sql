-- =====================================================================
-- Trust in Med — Doctor job-number, FIRST SIGN-IN ONLY (2026-12-07)
-- =====================================================================
-- Owner's rule (corrected 2026-12-07 15:19, supersedes "every time"):
--   * the job number is required ONLY on the FIRST Google sign-in
--     of a doctor. After that first verified sign-in, later sign-ins
--     enter directly by email (auto-entry, no prompt).
--   * the verification is recorded in the cloud on
--     tim_google_users.job_verified_at so it survives device changes.
--   * if the owner CHANGES the doctor's job number, the app clears
--     job_verified_at (client-side, in timGoogleSaveUser) and the
--     doctor must verify the NEW number on his next sign-in.
--   * the doctor can change his own personal code from his portal
--     (same flow as students — tim_google_set_personal_code, hash
--     only, never shown; the panel shows only "غيّر رمزه + date" and
--     only to the Super Admin — client-side gate).
--
-- RUN: paste the whole file into the Supabase SQL Editor and Run.
-- It is idempotent (add column if not exists / create or replace).
-- =====================================================================

-- 1) The verification flag. NULL = never verified (or verification
--    voided by a job-number change); a timestamp = first verified
--    sign-in (also the moment of the last re-verification).
alter table public.tim_google_users
  add column if not exists job_verified_at timestamptz;

-- 2) Pair verification for a doctor's FIRST sign-in (and for the
--    no-session gate form): the Google email AND the exact job number
--    the owner added, checked server-side against the cloud row.
--    Returns the doctor's row ONLY when email + normalised job number
--    match a live Doctor row. Returns an EMPTY SET for a wrong number
--    AND for an unknown email (never reveals which one was wrong).
--    The client treats an empty set as "refused" and never enters.
create or replace function public.tim_doctor_verify_job_email(
  p_email text, p_job_number text)
returns table (
  email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_job   text := regexp_replace(btrim(coalesce(p_job_number, '')), '[\s-]', '', 'g');
begin
  if v_email = '' or v_job = '' then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.job_number, g.job_verified_at,
           g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = v_email
       and g.role = 'Doctor'
       and g.active is distinct from false
       and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job
     limit 1;
end;
$$;
grant execute on function public.tim_doctor_verify_job_email(text, text)
  to anon, authenticated;

-- 3) Own-row lookup: now also returns job_verified_at, so the app can
--    tell a verified doctor (skip the prompt) from one that has never
--    verified (show the prompt) — without trusting the device.
create or replace function public.tim_google_lookup_self()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text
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
           g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = lower(v_email)
     limit 1;
end;
$$;
grant execute on function public.tim_google_lookup_self() to anon, authenticated;

-- 4) Panel list: same column added to all three server-side paths
--    (Super Admin / Admin by code, by Google JWT, Representative
--    student-rows-only). No hashes are returned by this function.
create or replace function public.tim_google_list_users(p_code text default '')
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text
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
               g.doctor_type, g.prac_group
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
               g.doctor_type, g.prac_group
          from public.tim_google_users g
         order by g.email;
      return;
    elsif v_role = 'Representative' then
      -- مندوب sees student rows only.
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.job_verified_at,
               g.doctor_type, g.prac_group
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

-- 5) Proof the column landed (should return exactly one row).
select column_name, data_type
  from information_schema.columns
 where table_schema = 'public'
   and table_name = 'tim_google_users'
   and column_name = 'job_verified_at';
