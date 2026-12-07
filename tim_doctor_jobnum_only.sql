-- =====================================================================
-- Trust in Med — Doctor job-number-ONLY login (2026-12-08, owner)
-- =====================================================================
-- Owner's rule (2026-12-08, supersedes the 2026-12-07 rule that a job
-- number alone never opens a portal):
--   * the doctor writes ONLY his job number — no email — and goes
--     DIRECTLY to his own subject page, because job numbers are
--     never duplicated (one number = exactly one doctor).
--   * the lookup is cloud-authoritative and server-side (RPC below);
--     a wrong number is refused, 5 wrong tries in 10 minutes are
--     throttled on the device, and a job number alone NEVER opens a
--     student/admin page — only that doctor's own page.
--   * the email + job-number first-time path (Google sign-in) stays
--     working as an alternative.
--
-- OWNER-ONLY — DO NOT RUN BY Muse. Paste the whole file into the
-- Supabase SQL Editor and Run. It is idempotent (index if not
-- exists / create or replace).
--
-- IMPORTANT — until this file is run, the job-number-only login
-- FAILS CLOSED: the RPC does not exist yet (PGRST202) and the
-- table's SELECT policy is `authenticated` only, so the anon gate
-- client cannot read the table directly either. The doctor then
-- sees "تعذّر التحقق — تحقق من الإنترنت وحاول مرة أخرى." and
-- nothing opens. The email + job-number path keeps working
-- meanwhile (its RPC tim_doctor_verify_job_email is already live).
-- =====================================================================

-- 0) FIRST — check for duplicate job numbers already in the table.
--    If this returns any row, fix those rows first (give each doctor
--    his own number in the app's "إدارة حسابات Google" panel), then
--    run the rest of this file. Step 1 below refuses to build while
--    duplicates exist.
select regexp_replace(coalesce(job_number, ''), '[\s-]', '', 'g') as job_number_norm,
       count(*) as doctors_with_this_number,
       string_agg(email, ', ') as emails
  from public.tim_google_users
 where role = 'Doctor'
   and nullif(regexp_replace(coalesce(job_number, ''), '[\s-]', '', 'g'), '') is not null
 group by 1
having count(*) > 1;

-- 1) One number, one doctor — enforced in the database, on the
--    NORMALISED number (spaces/dashes ignored, same as the app's
--    timGoogleNormJobNum). Empty numbers are excluded, so doctors
--    without a number yet are unaffected.
create unique index if not exists tim_google_users_job_number_unique
  on public.tim_google_users
  ((regexp_replace(coalesce(job_number, ''), '[\s-]', '', 'g')))
 where nullif(regexp_replace(coalesce(job_number, ''), '[\s-]', '', 'g'), '') is not null;

-- 2) Job-number-only lookup for the gate: the exact job number the
--    owner added, checked server-side against the cloud row.
--    Returns the doctor's row ONLY when the normalised job number
--    matches a live Doctor row. Returns an EMPTY SET for a wrong
--    number (the client treats it as "refused" and never enters).
--    Never returns personal_code_hash or a student's رقم القيد link.
--    If two rows ever matched (impossible once the index in step 1
--    exists), the client refuses the login — fail closed.
create or replace function public.tim_doctor_lookup_by_job_number(
  p_job_number text)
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
  v_job text := regexp_replace(btrim(coalesce(p_job_number, '')), '[\s-]', '', 'g');
begin
  if v_job = '' then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.job_number, g.job_verified_at,
           g.doctor_type, g.prac_group, g.theo_groups
      from public.tim_google_users g
     where g.role = 'Doctor'
       and g.active is distinct from false
       and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job
     limit 1;
end;
$$;
grant execute on function public.tim_doctor_lookup_by_job_number(text)
  to anon, authenticated;

-- 3) Proof the index and the function landed (should return 2 rows).
select indexname
  from pg_indexes
 where schemaname = 'public'
   and tablename = 'tim_google_users'
   and indexname = 'tim_google_users_job_number_unique';
select routine_name
  from information_schema.routines
 where routine_schema = 'public'
   and routine_name = 'tim_doctor_lookup_by_job_number';
