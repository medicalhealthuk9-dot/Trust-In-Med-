-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (F-07): drop the orphan job RPC
-- =====================================================================
-- tim_doctor_verify_job(p_job_number) was created by Stage 1
-- (tim_security_audit_fix.sql) but NO client code ever calls it — the
-- app only calls tim_doctor_verify_job_email(p_email, p_job_number).
-- The orphan is the WEAKER variant: a job number ALONE returns the
-- doctor's email + job number, i.e. an enumerable oracle for short
-- numeric job numbers, with no server-side throttle.
-- Run: paste into the Supabase SQL Editor and Run. Idempotent.
-- Proof query at the end must return zero rows.
-- =====================================================================

drop function if exists public.tim_doctor_verify_job(text);

select proname
  from pg_proc
 where pronamespace = 'public'::regnamespace
   and proname = 'tim_doctor_verify_job';
