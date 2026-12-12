-- =====================================================================
-- Trust in Med — Fix 23 Batch 5, SQL #33 (cells 41-50 server half)
-- Entry / back-button / sessions. PARENT RUNS THIS (never Muse).
-- Run AFTER SQL #32 (tim_fix23_server_scope.sql). Idempotent.
--
-- WHAT:
--  1) Device sessions (cells 43-45): after a PROVEN entry the server
--     issues a random device token; only its SHA-256 hash is stored.
--     Reopen verifies the token against the CURRENT cloud identity
--     (role/link/scope/job/active/code fingerprint) and rotates it.
--     Demotion lands at the new lower role (Fix 18), deactivation /
--     unlink / code rotation revoke. Sign-out revokes. A new device
--     has no token and follows the unchanged first-entry paths.
--     tim_validate_code also accepts a device token AS its own role
--     only, so code-gated RPCs keep working after silent SA/Admin
--     restore without ever storing the shared code on the device.
--  2) Rate limiting that binds (cell 46): buckets are keyed by
--     CALLER (IP hash from PostgREST headers when present) + a global
--     bucket — never by the guessed code, so distinct guesses
--     accumulate. Correct proof always bypasses (lockout cannot be
--     weaponised against the owner/real student); once a bucket is
--     over threshold, further attempts are slowed (pg_sleep), which
--     caps brute-force speed without locking anyone out.
-- Degradation before this runs: client issuance/verify fail closed,
-- entry falls back to existing code/Google paths; nothing silent.
-- =====================================================================

create extension if not exists pgcrypto;

alter table public.tim_google_users add column if not exists personal_code_hash text;
alter table public.tim_google_users add column if not exists code_changed_at timestamptz;
alter table public.tim_google_users add column if not exists job_number text;
alter table public.tim_google_users add column if not exists job_verified_at timestamptz;
alter table public.tim_google_users add column if not exists doctor_type text;
alter table public.tim_google_users add column if not exists prac_group text;
alter table public.tim_google_users add column if not exists theo_groups text;
alter table public.tim_google_users add column if not exists rep_scope text;

-- ---- rate limiting (cell 46) ---------------------------------------
create table if not exists public.tim_rate_attempts (
  key text not null,
  window_start timestamptz not null,
  fails int not null default 0,
  primary key (key, window_start)
);
alter table public.tim_rate_attempts enable row level security;

create or replace function public.tim_rate_count23(p_key text)
returns int language sql security definer set search_path = public as $$
  select coalesce(sum(fails), 0)::int from public.tim_rate_attempts
   where key = p_key and window_start >= date_trunc('minute', now() - interval '10 minutes')
$$;

create or replace function public.tim_rate_note_fail(p_key text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  delete from public.tim_rate_attempts
   where window_start < date_trunc('minute', now() - interval '10 minutes');
  insert into public.tim_rate_attempts (key, window_start, fails)
  values (p_key, date_trunc('minute', now()), 1)
  on conflict (key, window_start)
    do update set fails = public.tim_rate_attempts.fails + 1;
  return public.tim_rate_count23(p_key) >= 5;
end $$;

create or replace function public.tim_rate_locked(p_key text)
returns boolean language sql security definer set search_path = public as $$
  select public.tim_rate_count23(p_key) >= 5
$$;

create or replace function public.tim_rate_clear(p_key text)
returns void language sql security definer set search_path = public as $$
  delete from public.tim_rate_attempts where key = p_key
$$;

-- Caller bucket: IP hash when PostgREST forwards it, else global only.
create or replace function public.tim_rate_caller23()
returns text language plpgsql security definer set search_path = public as $$
declare v_headers text; v_ip text;
begin
  begin
    v_headers := current_setting('request.headers', true);
    if v_headers is not null and v_headers <> '' then
      v_ip := split_part(coalesce(v_headers::jsonb ->> 'x-forwarded-for', ''), ',', 1);
    end if;
  exception when others then v_ip := null;
  end;
  if v_ip is null or btrim(v_ip) = '' then return null; end if;
  return left(public.tim_hash_code(btrim(v_ip)), 16);
end $$;

-- Note a failure in caller + global buckets; return true when either
-- is over threshold (caller >= 5, global >= 30 in 10 minutes).
create or replace function public.tim_rate_note23(p_kind text, p_email text default '')
returns boolean language plpgsql security definer set search_path = public as $$
declare v_caller text := public.tim_rate_caller23(); v_locked boolean := false;
begin
  if p_kind = 'personal' then
    perform public.tim_rate_note_fail('student:' || lower(btrim(coalesce(p_email, ''))));
    return public.tim_rate_count23('student:' || lower(btrim(coalesce(p_email, '')))) >= 5;
  end if;
  if v_caller is not null then
    perform public.tim_rate_note_fail(p_kind || ':ip:' || v_caller);
    if public.tim_rate_count23(p_kind || ':ip:' || v_caller) >= 5 then v_locked := true; end if;
  end if;
  perform public.tim_rate_note_fail(p_kind || ':global');
  if public.tim_rate_count23(p_kind || ':global') >= 30 then v_locked := true; end if;
  return v_locked;
end $$;

revoke execute on function public.tim_rate_count23(text) from public, anon, authenticated;
revoke execute on function public.tim_rate_caller23() from public, anon, authenticated;
revoke execute on function public.tim_rate_note23(text, text) from public, anon, authenticated;
revoke execute on function public.tim_rate_note_fail(text) from public, anon, authenticated;
revoke execute on function public.tim_rate_locked(text) from public, anon, authenticated;
revoke execute on function public.tim_rate_clear(text) from public, anon, authenticated;

-- ---- device sessions (cells 43-45) ---------------------------------
create table if not exists public.tim_device_sessions (
  token_hash text primary key,
  email text,
  role text not null,
  proof_kind text not null,
  fingerprint text not null default '',
  created_at timestamptz not null default now(),
  last_used_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '180 days'),
  revoked_at timestamptz
);
alter table public.tim_device_sessions enable row level security;
-- No policies: RPC-only.

create or replace function public.tim_device_fingerprint23(p_role text, p_email text, p_kind text)
returns text language plpgsql security definer set search_path = public as $$
declare r public.tim_access_codes%rowtype; g public.tim_google_users%rowtype;
begin
  if p_kind = 'shared' then
    select * into r from public.tim_access_codes where id = 'official';
    if not found then return ''; end if;
    return case p_role
      when 'Super Admin' then coalesce(r.super_hash, '')
      when 'Admin' then coalesce(r.admin_hash, '')
      when 'Doctor' then coalesce(r.doctor_hash, '')
      when 'Student' then coalesce(r.student_hash, '')
      else '' end;
  end if;
  select * into g from public.tim_google_users where lower(email) = lower(btrim(coalesce(p_email, '')));
  if not found then return ''; end if;
  if p_kind = 'personal' then return coalesce(g.personal_code_hash, ''); end if;
  if p_kind = 'job' then return regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g'); end if;
  return ''; -- google: identity re-read live on every verify
end $$;
revoke execute on function public.tim_device_fingerprint23(text, text, text) from public, anon, authenticated;

create or replace function public.tim_device_session_issue(
  p_role text, p_email text, p_proof_kind text, p_proof text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_role text := btrim(coalesce(p_role, ''));
  v_kind text := btrim(coalesce(p_proof_kind, ''));
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  g public.tim_google_users%rowtype;
  v_effective text; v_token text; v_fp text;
begin
  if v_role not in ('Student','Doctor','Admin','Representative','Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if v_kind = 'google' then
    if v_jwt is null then return jsonb_build_object('ok', false, 'error', 'no_jwt'); end if;
    v_email := v_jwt;
    select * into g from public.tim_google_users where lower(email) = v_email;
    if not found or g.active is false then return jsonb_build_object('ok', false, 'error', 'no_account'); end if;
    v_effective := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if v_role <> v_effective then return jsonb_build_object('ok', false, 'error', 'role_mismatch'); end if;
    if v_effective = 'Doctor' and nullif(regexp_replace(coalesce(g.job_number,''),'[\s-]','','g'),'') is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_no_job');
    end if;
  elsif v_kind = 'personal' then
    if v_email = '' or not public.tim_validate_student_code(v_email, btrim(coalesce(p_proof,''))) then
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    select * into g from public.tim_google_users where lower(email) = v_email;
    if not found or g.active is false then return jsonb_build_object('ok', false, 'error', 'no_account'); end if;
    v_effective := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if v_role <> v_effective and v_role <> 'Student' then
      return jsonb_build_object('ok', false, 'error', 'role_mismatch');
    end if;
    v_role := v_effective;
  elsif v_kind = 'job' then
    select * into g from public.tim_google_users
     where role = 'Doctor' and active is distinct from false
       and regexp_replace(coalesce(job_number,''),'[\s-]','','g')
           = regexp_replace(btrim(coalesce(p_proof,'')),'[\s-]','','g')
       and nullif(regexp_replace(coalesce(job_number,''),'[\s-]','','g'),'') is not null
     limit 1;
    if not found or v_role <> 'Doctor' then
      if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if;
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    v_email := lower(g.email); v_effective := 'Doctor';
  elsif v_kind = 'shared' then
    if public.tim_validate_code(btrim(coalesce(p_proof,''))) is distinct from v_role then
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    v_effective := v_role;
    if v_role in ('Super Admin','Student') then v_email := nullif(v_email, ''); end if;
  else
    return jsonb_build_object('ok', false, 'error', 'bad_kind');
  end if;
  v_fp := public.tim_device_fingerprint23(v_role, coalesce(v_email,''), v_kind);
  if v_kind in ('shared','personal','job') and v_fp = '' then
    return jsonb_build_object('ok', false, 'error', 'no_fingerprint');
  end if;
  v_token := 'timdev_' || encode(extensions.gen_random_bytes(32), 'hex');
  insert into public.tim_device_sessions (token_hash, email, role, proof_kind, fingerprint)
  values (public.tim_hash_code(v_token), nullif(v_email,''), v_role, v_kind, v_fp);
  return jsonb_build_object('ok', true, 'token', v_token, 'role', v_role, 'email', coalesce(v_email,''));
end $$;
grant execute on function public.tim_device_session_issue(text, text, text, text) to anon, authenticated;

create or replace function public.tim_device_session_verify(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.tim_device_sessions%rowtype;
  g public.tim_google_users%rowtype;
  v_role text; v_token text; v_fp text;
begin
  if p_token is null or btrim(p_token) not like 'timdev_%' then
    return jsonb_build_object('ok', false, 'error', 'bad_token');
  end if;
  select * into s from public.tim_device_sessions
   where token_hash = public.tim_hash_code(btrim(p_token));
  if not found or s.revoked_at is not null or s.expires_at <= now() then
    if public.tim_rate_note23('device-token') then perform pg_sleep(1.5); end if;
    return jsonb_build_object('ok', false, 'error', 'revoked');
  end if;
  v_role := s.role;
  -- Fingerprint: code rotation / personal-code change / job change revoke.
  v_fp := public.tim_device_fingerprint23(s.role, coalesce(s.email,''), s.proof_kind);
  if s.proof_kind in ('shared','personal','job') and v_fp is distinct from s.fingerprint then
    update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
    return jsonb_build_object('ok', false, 'error', 'rotated');
  end if;
  if s.email is not null and s.email <> '' then
    select * into g from public.tim_google_users where lower(email) = lower(s.email);
    if not found or g.active is false then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'revoked');
    end if;
    -- Fix 18 downgrade: effective role is the CURRENT cloud role.
    v_role := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if s.proof_kind = 'shared' and s.role in ('Super Admin','Admin') then v_role := s.role; end if;
    if v_role = 'Student' and s.role <> 'Student'
       and nullif(btrim(coalesce(g.linked_student_id,'')),'') is null
       and s.proof_kind <> 'shared' then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'demoted');
    end if;
    if v_role = 'Doctor' and nullif(regexp_replace(coalesce(g.job_number,''),'[\s-]','','g'),'') is null then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'revoked');
    end if;
  end if;
  -- Rotate on every use; slide expiry.
  v_token := 'timdev_' || encode(extensions.gen_random_bytes(32), 'hex');
  update public.tim_device_sessions
     set token_hash = public.tim_hash_code(v_token), role = v_role,
         last_used_at = now(), expires_at = now() + interval '180 days'
   where token_hash = s.token_hash;
  return jsonb_build_object(
    'ok', true, 'token', v_token, 'role', v_role,
    'email', coalesce(s.email, ''),
    'name', coalesce(g.name, ''), 'subject', coalesce(g.subject, ''),
    'linked_student_id', coalesce(g.linked_student_id, ''),
    'job_number', coalesce(g.job_number, ''),
    'doctor_type', coalesce(g.doctor_type, ''),
    'prac_group', coalesce(g.prac_group, ''),
    'theo_groups', coalesce(g.theo_groups, ''),
    'rep_scope', coalesce(g.rep_scope, ''));
end $$;
grant execute on function public.tim_device_session_verify(text) to anon, authenticated;

create or replace function public.tim_device_session_revoke(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update public.tim_device_sessions set revoked_at = now()
   where token_hash = public.tim_hash_code(btrim(coalesce(p_token,'')))
     and revoked_at is null;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.tim_device_session_revoke(text) to anon, authenticated;

-- ---- validators: binding buckets + device-token proof ---------------
create or replace function public.tim_validate_code(p_code text)
returns text language plpgsql security definer set search_path = public as $$
declare
  r public.tim_access_codes%rowtype; h text; v_code text := btrim(coalesce(p_code,''));
  s public.tim_device_sessions%rowtype; g public.tim_google_users%rowtype;
begin
  if v_code = '' then return null; end if;
  -- Device token: proof for ITS role only (silent SA/Admin restore).
  if v_code like 'timdev_%' then
    select * into s from public.tim_device_sessions
     where token_hash = public.tim_hash_code(v_code);
    if not found or s.revoked_at is not null or s.expires_at <= now()
       or s.role not in ('Super Admin','Admin','Doctor','Student') then
      if public.tim_rate_note23('device-token') then perform pg_sleep(1.5); end if;
      return null;
    end if;
    if s.proof_kind in ('shared','personal','job')
       and public.tim_device_fingerprint23(s.role, coalesce(s.email,''), s.proof_kind)
           is distinct from s.fingerprint then
      return null;
    end if;
    if s.proof_kind = 'google' and s.email is not null then
      select * into g from public.tim_google_users where lower(email) = lower(s.email);
      if not found or g.active is false or g.role <> s.role then return null; end if;
    end if;
    return s.role;
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then return null; end if;
  h := public.tim_hash_code(v_code);
  -- Correct code always works (no weaponisable lockout).
  if r.super_hash   is not null and h = r.super_hash   then return 'Super Admin'; end if;
  if r.admin_hash   is not null and h = r.admin_hash   then return 'Admin';       end if;
  if r.doctor_hash  is not null and h = r.doctor_hash  then return 'Doctor';      end if;
  if r.student_hash is not null and h = r.student_hash then return 'Student';     end if;
  if public.tim_rate_note23('shared-code') then perform pg_sleep(1.5); end if;
  return null;
end $$;
grant execute on function public.tim_validate_code(text) to anon, authenticated;

create or replace function public.tim_validate_student_code(p_email text, p_code text)
returns boolean language plpgsql security definer set search_path = public as $$
declare stored text; is_active boolean; v_email text := lower(btrim(coalesce(p_email,'')));
begin
  if v_email = '' or btrim(coalesce(p_code,'')) = '' then return false; end if;
  select personal_code_hash, active into stored, is_active
    from public.tim_google_users where lower(email) = v_email;
  if not found then
    if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
    return false;
  end if;
  if is_active is false or stored is null then return false; end if;
  -- Correct code always works: failing attempts by a stranger can
  -- never lock the real student out (cell 46 mitigation).
  if public.tim_hash_code(btrim(p_code)) = stored then
    perform public.tim_rate_clear('student:' || v_email);
    return true;
  end if;
  if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
  return false;
end $$;
grant execute on function public.tim_validate_student_code(text, text) to anon, authenticated;

create or replace function public.tim_doctor_lookup_by_job_number(p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text,
  prac_group text, theo_groups text)
language plpgsql security definer set search_path = public as $$
declare v_job text := regexp_replace(btrim(coalesce(p_job_number,'')), '[\s-]', '', 'g');
  v_found boolean := false;
begin
  if v_job = '' then return; end if;
  select exists (select 1 from public.tim_google_users g
    where g.role = 'Doctor' and g.active is distinct from false
      and regexp_replace(coalesce(g.job_number,''),'[\s-]','','g') = v_job) into v_found;
  if not v_found then
    if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if;
    return;
  end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group, g.theo_groups
      from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and regexp_replace(coalesce(g.job_number,''),'[\s-]','','g') = v_job
     limit 1;
end $$;
grant execute on function public.tim_doctor_lookup_by_job_number(text) to anon, authenticated;

create or replace function public.tim_doctor_verify_job_email(p_email text, p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text, prac_group text)
language plpgsql security definer set search_path = public as $$
declare v_email text := lower(btrim(coalesce(p_email,'')));
  v_job text := regexp_replace(btrim(coalesce(p_job_number,'')), '[\s-]', '', 'g');
  v_found boolean := false;
begin
  if v_email = '' or v_job = '' then return; end if;
  select exists (select 1 from public.tim_google_users g
    where lower(g.email) = v_email and g.role = 'Doctor'
      and g.active is distinct from false
      and regexp_replace(coalesce(g.job_number,''),'[\s-]','','g') = v_job) into v_found;
  if not v_found then
    if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if;
    return;
  end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = v_email and g.role = 'Doctor'
       and g.active is distinct from false
       and regexp_replace(coalesce(g.job_number,''),'[\s-]','','g') = v_job
     limit 1;
end $$;
grant execute on function public.tim_doctor_verify_job_email(text, text) to anon, authenticated;

-- Proof the objects landed.
select routine_name from information_schema.routines
 where routine_schema = 'public'
   and routine_name in ('tim_device_session_issue','tim_device_session_verify',
     'tim_device_session_revoke','tim_validate_code','tim_validate_student_code',
     'tim_doctor_lookup_by_job_number')
 order by routine_name;
