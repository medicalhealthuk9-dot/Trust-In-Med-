-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (H1/F-08): server-side rate limiting
-- =====================================================================
-- WHY: tim_validate_code, tim_validate_student_code and the doctor
-- job-number verifiers are all callable by ANYONE holding the public
-- anon key, with NO server-side limit. The client throttles (5 fails /
-- 10 min in sessionStorage) never apply to a direct API call, so the
-- four shared access codes — still the weak test codes — can be
-- brute-forced online, as can student personal codes and job numbers.
--
-- WHAT: an attempts table + a helper, then rate-limited REDEFINITIONS
-- of the three validators below. Behaviour is otherwise IDENTICAL to
-- the originals (same signatures, same return contract):
--   * 5 failed attempts for the same key inside 10 minutes -> the
--     function refuses (NULL / false / empty set) until the window
--     passes. A correct code still works after the window.
--   * Keys are hashes/identifiers, never plaintext codes: the code key
--     is the SHA-256 of the attempted code (tim_hash_code), the
--     student key is the email, the job key is email+job-number.
--   * Successful attempts clear the bucket for that key.
--
-- RUN ORDER: after tim_access_codes.sql, tim_student_codes.sql and
-- tim_doctor_job_email.sql (the last one redefines
-- tim_doctor_verify_job_email — this file redefines it AGAIN with the
-- limit, so THIS file must run AFTER it). Idempotent; safe to re-run.
-- NOTE: per-key limiting stops hammering ONE code/email. It does not
-- stop spraying many different codes — that is why rotating the four
-- weak test codes (owner step, in-app, Super Admin first) is still
-- required. A slow per-user-salted hash migration (H2) is separate
-- follow-up work and is NOT in this file.
-- =====================================================================

create table if not exists public.tim_rate_attempts (
  key text not null,
  window_start timestamptz not null,
  fails int not null default 0,
  primary key (key, window_start)
);
alter table public.tim_rate_attempts enable row level security;
-- No policies: RPC-only by design (SECURITY DEFINER functions below).

-- Record a failed attempt; return TRUE when the key is now locked out
-- (5+ fails inside a rolling 10-minute window).
create or replace function public.tim_rate_note_fail(p_key text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_win timestamptz := date_trunc('minute', now() - interval '10 minutes');
  v_fails int := 0;
begin
  delete from public.tim_rate_attempts where window_start < v_win;
  insert into public.tim_rate_attempts (key, window_start, fails)
  values (p_key, date_trunc('minute', now()), 1)
  on conflict (key, window_start) do update set fails = tim_rate_attempts.fails + 1
  returning fails into v_fails;
  return coalesce(v_fails, 0) >= 5;
end;
$$;

create or replace function public.tim_rate_locked(p_key text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_win timestamptz := date_trunc('minute', now() - interval '10 minutes');
  v_fails int := 0;
begin
  select coalesce(sum(fails), 0) into v_fails
    from public.tim_rate_attempts
   where key = p_key and window_start >= v_win;
  return v_fails >= 5;
end;
$$;

create or replace function public.tim_rate_clear(p_key text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.tim_rate_attempts where key = p_key;
end;
$$;

-- ---- tim_validate_code, rate-limited (same contract as tim_access_codes.sql)
create or replace function public.tim_validate_code(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_key text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  h := public.tim_hash_code(trim(p_code));
  v_key := 'code:' || h;
  if public.tim_rate_locked(v_key) then return null; end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then return null; end if;
  if r.super_hash   is not null and h = r.super_hash   then perform public.tim_rate_clear(v_key); return 'Super Admin'; end if;
  if r.admin_hash   is not null and h = r.admin_hash   then perform public.tim_rate_clear(v_key); return 'Admin';       end if;
  if r.doctor_hash  is not null and h = r.doctor_hash  then perform public.tim_rate_clear(v_key); return 'Doctor';      end if;
  if r.student_hash is not null and h = r.student_hash then perform public.tim_rate_clear(v_key); return 'Student';     end if;
  perform public.tim_rate_note_fail(v_key);
  return null;
end;
$$;

-- ---- tim_validate_student_code, rate-limited (same contract as tim_student_codes.sql)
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
  v_key text;
begin
  if p_email is null or p_code is null then return false; end if;
  if length(trim(p_email)) = 0 or length(trim(p_code)) = 0 then return false; end if;
  v_key := 'student:' || lower(trim(p_email));
  if public.tim_rate_locked(v_key) then return false; end if;
  select personal_code_hash, active into stored, is_active
    from public.tim_google_users
   where lower(email) = lower(trim(p_email));
  if not found then perform public.tim_rate_note_fail(v_key); return false; end if;
  if is_active is false then return false; end if;
  if stored is null then return false; end if;
  h := public.tim_hash_code(trim(p_code));
  if h = stored then perform public.tim_rate_clear(v_key); return true; end if;
  perform public.tim_rate_note_fail(v_key);
  return false;
end;
$$;

-- ---- tim_doctor_verify_job_email, rate-limited (same contract as tim_doctor_job_email.sql)
-- Run AFTER tim_doctor_job_email.sql. A wrong pair counts toward the
-- per-email bucket; 5 wrong pairs in 10 minutes -> empty set (same as
-- "wrong number", indistinguishable from "unknown email").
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
  v_key   text := 'job:' || v_email;
  v_found boolean := false;
begin
  if v_email = '' or v_job = '' then return; end if;
  if public.tim_rate_locked(v_key) then return; end if;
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
  -- Did the pair match? If not, note the failure (locked-out callers
  -- get an empty set either way — no oracle).
  select exists (
    select 1 from public.tim_google_users g
     where lower(g.email) = v_email and g.role = 'Doctor'
       and g.active is distinct from false
       and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job
  ) into v_found;
  if v_found then perform public.tim_rate_clear(v_key);
  else perform public.tim_rate_note_fail(v_key); end if;
end;
$$;
grant execute on function public.tim_doctor_verify_job_email(text, text) to anon, authenticated;
