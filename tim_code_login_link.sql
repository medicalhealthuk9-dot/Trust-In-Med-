-- =====================================================================
-- TRUST IN MED — Code-only login: resolve the link from the cloud
-- (SCREENSHOT-FIX 2026-12-08)
-- Run ONCE in Supabase Dashboard > SQL Editor. Independent: safe to
-- run any time, before or after the other pending SQL files. It only
-- ADDS one function; it changes nothing that already exists.
--
-- WHY: after sign-out (no GoTrue session) a code-only login cannot
-- read its own link any other way — tim_google_lookup_self() answers
-- only the Google JWT (auth.jwt() is null), and the table SELECT
-- policy on tim_google_users is `authenticated` only, so the anon
-- code client sees nothing. The app therefore told a student whose
-- code had JUST been proven "your رقم القيد is not saved on this
-- device — sign in with Google once to re-link", even though the
-- server already knew the link. This RPC lets the client ask the
-- server for the link, using the proven personal code itself as the
-- authentication — no Google re-sign-in for a link the server has.
--
-- SECURITY: the row is returned ONLY when tim_validate_student_code
-- proves the code for that email. No personal_code_hash is ever
-- returned. Same established pattern as tim_doctor_verify_job
-- (proven job number -> doctor row) and tim_google_set_personal_code
-- (p_email + p_code path). Rate limiting comes from
-- tim_validate_student_code when tim_rate_limit.sql has run.
-- Until this file runs, the app falls back to the device cache
-- (PostgREST 404 PGRST202 -> null), so nothing breaks.
-- Safe to re-run.
-- =====================================================================

create or replace function public.tim_google_link_for_code(p_email text, p_code text)
returns table (
  linked_student_id text, name text, role text, active boolean
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_email is null or p_code is null then return; end if;
  if length(trim(p_email)) = 0 or length(trim(p_code)) = 0 then return; end if;
  -- The proven personal code IS the authentication: no JWT needed.
  if not public.tim_validate_student_code(trim(p_email), trim(p_code)) then return; end if;
  return query
    select g.linked_student_id, g.name, g.role, g.active
      from public.tim_google_users g
     where lower(g.email) = lower(trim(p_email))
     limit 1;
end;
$$;
grant execute on function public.tim_google_link_for_code(text, text) to anon, authenticated;
