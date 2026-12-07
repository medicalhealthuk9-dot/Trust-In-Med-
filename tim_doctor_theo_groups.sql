-- =====================================================================
-- TRUST IN MED — Doctor theory groups (2026-12-07).
-- Owner's rule: in the Users (Google) list, under each doctor, the
-- owner presses عملي or نظري. عملي shows all practical groups
-- 1-19 (multi-select: whole groups or specific ones). نظري shows
-- the theory choice: A (بنات) or B (عيال), or both. The assignment
-- is saved on the doctor's row and his portal then shows ONLY what
-- was assigned.
--
-- RUN: paste the whole file into the Supabase SQL Editor and Run.
-- It is idempotent (add column if not exists / create or replace).
--
-- 1) The new column: "A" / "B" / "A,B". NULL/empty = no assignment
--    yet = both groups (the app's legacy behaviour for existing
--    theory doctors until the owner narrows them).
-- 2) The three doctor lookup RPCs (from tim_doctor_job_email.sql)
--    are refreshed to return theo_groups as well, so the app can
--    read the assignment from the cloud on any device.
-- The app also keeps the assignment locally and falls back to it,
-- so the feature keeps working on the owner device even before this
-- file is run; the cloud sync of the assignment needs this file.
-- =====================================================================

alter table public.tim_google_users
  add column if not exists theo_groups text;

create or replace function public.tim_doctor_verify_job_email(
  p_email text, p_job_number text)
returns table (
  email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text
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
           g.doctor_type, g.prac_group, g.theo_groups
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

create or replace function public.tim_google_lookup_self()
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
  v_email text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.linked_student_id, g.first_seen, g.last_seen,
           g.code_changed_at, g.job_number, g.job_verified_at,
           g.doctor_type, g.prac_group, g.theo_groups
      from public.tim_google_users g
     where lower(g.email) = lower(v_email)
     limit 1;
end;
$$;
grant execute on function public.tim_google_lookup_self() to anon, authenticated;

create or replace function public.tim_google_list_users(p_code text default '')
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

-- Proof the column landed (should return exactly one row).
select column_name, data_type
  from information_schema.columns
 where table_schema = 'public'
   and table_name = 'tim_google_users'
   and column_name = 'theo_groups';
