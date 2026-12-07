-- =====================================================================
-- TRUST IN MED — Student personal codes (tim_validate_student_code)
-- Run ONCE in Supabase Dashboard > SQL Editor, AFTER tim_access_codes.sql
-- (it reuses public.tim_hash_code) and AFTER tim_google_users.sql
-- (it reads public.tim_google_users.personal_code_hash).
-- Safe to re-run.
--
-- Purpose: a student who signed in with Google can change his OWN
-- personal access code from his personal page ("تغيير رمز حسابي").
-- The app stores ONLY the SHA-256 hash ("tim::" + code) in
-- tim_google_users.personal_code_hash. This function lets the OLD
-- code-based gate accept that personal code: the student enters his
-- Google email + his personal code, and the function returns true
-- only when the hash matches AND the account is active.
-- The plaintext code is never stored and never returned by this
-- function. RLS is irrelevant here: SECURITY DEFINER + no direct
-- table access (tim_google_users has no public read policy for the
-- hash column — the function reads it server-side only).
-- =====================================================================

create or replace function public.tim_validate_student_code(p_email text, p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  h text;
  stored text;
  is_active boolean;
begin
  if p_email is null or p_code is null then return false; end if;
  if length(trim(p_email)) = 0 or length(trim(p_code)) = 0 then return false; end if;
  select personal_code_hash, active into stored, is_active
    from public.tim_google_users
   where lower(email) = lower(trim(p_email));
  if not found then return false; end if;
  if is_active is false then return false; end if;
  if stored is null then return false; end if;
  h := public.tim_hash_code(trim(p_code));
  return h = stored;
end;
$$;
