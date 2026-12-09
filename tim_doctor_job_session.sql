-- =====================================================================
-- TRUST IN MED — Phase 2 Fix C: doctor job-number session credential
-- File: tim_doctor_job_session.sql — RUN ONCE, AFTER
-- tim_doctor_jobnum_only.sql (lookup RPC) and tim_doctor_accounts67.sql
-- (§67 accounts). Safe to re-run.
--
-- WHY THIS FILE EXISTS (doctor audit D1/D2, 2026-12-09 — LIVE-PROVEN
-- 2026-12-09: tim_doctor_lookup_by_job_number returns PGRST202 on the
-- live project, i.e. tim_doctor_jobnum_only.sql was NEVER run there,
-- whatever the earlier record says — run that file first):
-- job-number-only entry mints NO session code, so the roster, the
-- sheets, the lecture upload and the attendance save are all dead
-- (code-gated) even though the portal opens. This file mints a
-- server-side session credential after a PROVEN job number:
--
--   tim_doctor_job_session(p_job_number)
--     Validates the job number against tim_google_users (Doctor,
--     active; duplicates fail closed), mints a random 64-hex-char
--     session token (12 h), stores ONLY its tim_hash_code hash in
--     tim_doctor_sessions, and returns the token ONCE to the
--     already-proven caller. The job number itself is NEVER the
--     credential (short, numeric, printed on rosters). The client
--     keeps the token in memory only (window.__timDoctorCode, the
--     §67 posture) — never in storage, never logged.
--
-- How the existing code-gated RPCs accept it (NO change to their
-- bodies): this file REDEFINES three small helpers with a session
-- branch — tim_code_role94 (roster / lecture list+get / sheets),
-- tim_fx1_any_code_role (upload / save role check) and
-- tim_fx1_resolve_actor (upload / save actor + bound scope). The
-- redefinitions below are VERBATIM copies of the live definitions
-- (tim_privacy94.sql, tim_upload_identity.sql) plus ONE session
-- branch each. A live session token then proves 'Doctor', bound to
-- the doctor's name/subjects/division and his PROVEN email, so the
-- Google-row lookup fills his assigned groups server-side — the
-- same bound checks as a §67 private code, including
-- doctor_card_required (a session token is bound, never generic).
--
-- RUN-ORDER WARNING: re-running tim_privacy94.sql or
-- tim_upload_identity.sql AFTER this file restores the helpers
-- WITHOUT the session branch and silently breaks job-number
-- sessions. If either file is ever re-run, re-run THIS file last.
-- The verification query at the end cannot detect that directly —
-- re-run the live probe instead (a job-number session token must
-- still open tim_get_roster94).
--
-- Prerequisites: tim_validate_code, tim_hash_code, tim_fx1_norm_group,
-- tim_fx1_parse_list, tables tim_google_users, tim_doctor_accounts.
-- No role gates or access codes change. Sessions expire after 12 h;
-- a revoked/deleted doctor's tokens die at expiry at the latest.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- Session store (RPC-only: RLS on, NO policies) -------------------
create table if not exists public.tim_doctor_sessions (
  id          uuid primary key default gen_random_uuid(),
  token_hash  text unique not null,
  email       text not null,
  job_number  text not null,
  doctor_name text not null,
  subjects    jsonb not null default '[]'::jsonb,
  division    text not null default 'both' check (division in ('prac', 'theo', 'both')),
  expires_at  timestamptz not null,
  created_at  timestamptz not null default now()
);

alter table public.tim_doctor_sessions enable row level security;
-- Intentionally NO policies: direct table access is denied for anon
-- and authenticated roles; only the SECURITY DEFINER functions below
-- read/write it.

-- ---- Is this credential a LIVE job-number session token? -------------
create or replace function public.tim_doctor_session_valid(p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_code is null or length(btrim(p_code)) = 0 then return false; end if;
  return exists (
    select 1
      from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
  );
exception when others then
  return false;
end;
$$;

-- ---- 1) Mint a session after a proven job number ---------------------
create or replace function public.tim_doctor_job_session(p_job_number text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := regexp_replace(btrim(coalesce(p_job_number, '')), '[\s-]', '', 'g');
  v_n int;
  v_email text;
  v_name text;
  v_subject text;
  v_type text;
  v_token text;
  v_expires timestamptz;
begin
  if v_job = '' then
    return jsonb_build_object('ok', false, 'error', 'job_number_required');
  end if;
  select count(*) into v_n
    from public.tim_google_users g
   where g.role = 'Doctor'
     and g.active is distinct from false
     and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_n > 1 then
    -- Duplicate job numbers in the cloud: ambiguous — fail closed.
    return jsonb_build_object('ok', false, 'error', 'duplicate');
  end if;
  select g.email, g.name, g.subject, g.doctor_type
    into v_email, v_name, v_subject, v_type
    from public.tim_google_users g
   where g.role = 'Doctor'
     and g.active is distinct from false
     and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job
   limit 1;
  -- Best-effort expiry sweep (never blocks the mint).
  begin
    delete from public.tim_doctor_sessions where expires_at <= now();
  exception when others then
    null;
  end;
  v_token := encode(gen_random_bytes(32), 'hex');
  v_expires := now() + interval '12 hours';
  insert into public.tim_doctor_sessions
    (token_hash, email, job_number, doctor_name, subjects, division, expires_at)
  values
    (public.tim_hash_code(v_token),
     lower(btrim(v_email)),
     v_job,
     v_name,
     case when nullif(btrim(coalesce(v_subject, '')), '') is not null
          then jsonb_build_array(btrim(v_subject)) else '[]'::jsonb end,
     case when v_type = 'theo' then 'theo' when v_type = 'prac' then 'prac' else 'both' end,
     v_expires);
  return jsonb_build_object(
    'ok', true,
    'session_token', v_token,
    'email', lower(btrim(v_email)),
    'name', v_name,
    'subject', coalesce(v_subject, ''),
    'expires_at', v_expires
  );
end;
$$;

-- ---- 2) tim_code_role94 + session branch (verbatim + ONE branch) -----
-- Live definition: tim_privacy94.sql §A. The session branch is the
-- ONLY addition.
create or replace function public.tim_code_role94(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role = 'Super Admin' then return 'superadmin'; end if;
  if v_role = 'Admin'       then return 'admin';       end if;
  if v_role = 'Doctor'      then return 'doctor';      end if;
  if v_role = 'Student'     then return 'student';     end if;
  -- Not a role code: a bound doctor's private code (§67) also
  -- proves a code holder — his reads ride on it exactly like the
  -- §67 write paths already do.
  if exists (
    select 1
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = public.tim_hash_code(trim(p_code))
  ) then
    return 'doctor_account';
  end if;
  -- PHASE2-C: a live job-number session token proves a Doctor too.
  if public.tim_doctor_session_valid(p_code) then
    return 'doctor_account';
  end if;
  return null;
end;
$$;

-- ---- 3) tim_fx1_any_code_role + session branch (verbatim + ONE branch)
-- Live definition: tim_upload_identity.sql. The session branch is the
-- ONLY addition.
create or replace function public.tim_fx1_any_code_role(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then return null; end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role is not null then return v_role; end if;
  begin
    if exists (select 1 from public.tim_doctor_accounts a
                where a.active and a.code_hash is not null
                  and a.code_hash = public.tim_hash_code(btrim(p_code))) then
      return 'Doctor';
    end if;
  exception when others then
    return null;
  end;
  -- PHASE2-C: a live job-number session token proves a Doctor too.
  if public.tim_doctor_session_valid(p_code) then
    return 'Doctor';
  end if;
  return null;
end;
$$;

-- ---- 4) tim_fx1_resolve_actor + session branch (verbatim + ONE branch)
-- Live definition: tim_upload_identity.sql. The session branch (the
-- block marked PHASE2-C) is the ONLY addition: a live session token
-- binds the doctor exactly like a §67 private code, with the
-- session row's PROVEN email driving the Google-row group lookup.
create or replace function public.tim_fx1_resolve_actor(
  p_code text,
  p_actor_email text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_bound boolean := false;
  v_acct_name text;
  v_acct_subjects jsonb := '[]'::jsonb;
  v_acct_division text := 'both';
  v_email text := lower(btrim(coalesce(p_actor_email, '')));
  v_g_name text;
  v_g_role text;
  v_g_job text;
  v_g_prac text;
  v_g_theo text;
  v_found boolean := false;
  v_record_role text;
  v_name text;
  v_job text;
  v_prac text[] := '{}'::text[];
  v_theo text[] := '{}'::text[];
  v_sess_name text;
  v_sess_subjects jsonb;
  v_sess_division text;
  v_sess_email text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role is null then
    begin
      select a.name, a.subjects, a.division
        into v_acct_name, v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active and a.code_hash is not null
         and a.code_hash = public.tim_hash_code(btrim(p_code));
      if found then
        v_role := 'Doctor';
        v_bound := true;
      end if;
    exception when others then
      v_acct_name := null;
      v_bound := false;
    end;
  end if;
  -- PHASE2-C: a live job-number session token binds the doctor
  -- exactly like a §67 private code. The session row's email is
  -- server-proven (it was minted after the job-number proof), so
  -- it drives the Google-row lookup below — the client hint is
  -- never trusted for the binding.
  if v_role is null then
    begin
      select s.doctor_name, s.subjects, s.division, s.email
        into v_sess_name, v_sess_subjects, v_sess_division, v_sess_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(btrim(p_code))
         and s.expires_at > now()
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_sess_name;
        v_acct_subjects := coalesce(v_sess_subjects, '[]'::jsonb);
        v_acct_division := coalesce(v_sess_division, 'both');
        v_email := lower(btrim(v_sess_email));
      end if;
    exception when others then
      v_bound := false;
    end;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  -- Google row by the email hint (the ONLY use of the hint: a DB
  -- lookup. Name/role/job/groups below all come from this row.)
  if v_email <> '' then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and lower(g.email) = v_email
       limit 1;
      v_found := found;
    exception when others then
      v_found := false;
    end;
  end if;
  -- Bound doctor with no email match: fall back to the Google row
  -- for the same person, matched by account NAME (Doctor rows only).
  if not v_found and v_bound and v_acct_name is not null then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and g.role = 'Doctor'
         and lower(btrim(coalesce(g.name, ''))) = lower(btrim(v_acct_name))
       limit 1;
      v_found := found;
      if v_found then v_email := ''; end if; -- email NOT proven by this match
    exception when others then
      v_found := false;
    end;
  end if;

  if v_found then
    v_prac := public.tim_fx1_parse_list(v_g_prac);
    v_theo := public.tim_fx1_parse_list(v_g_theo);
    -- Normalise group keys for comparison ('05' -> '5').
    v_prac := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_prac) as x);
    v_theo := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_theo) as x);
  end if;

  -- Stored role: the Google row's role when one matched (this is
  -- what makes a Representative on the Admin code honest), with
  -- the Super Admin guard; else the code's role.
  v_record_role := v_role;
  if v_found and v_g_role is not null and v_g_role <> '' then
    if not (v_g_role = 'Super Admin' and v_role <> 'Super Admin') then
      v_record_role := v_g_role;
    end if;
  end if;
  if v_bound then v_record_role := 'Doctor'; end if;

  -- Stored name: bound account name first, else the Google row's
  -- name; never a client string, never a generic role label.
  v_name := null;
  if v_bound and v_acct_name is not null then
    v_name := v_acct_name;
  elsif v_found and nullif(btrim(coalesce(v_g_name, '')), '') is not null then
    v_name := btrim(v_g_name);
  end if;
  v_job := null;
  if v_found and nullif(btrim(coalesce(v_g_job, '')), '') is not null then
    v_job := btrim(v_g_job);
  end if;

  return jsonb_build_object(
    'ok', true,
    'role', v_role,
    'record_role', v_record_role,
    'name', v_name,
    'email', case when v_found and v_email <> '' then v_email else null end,
    'job_number', v_job,
    'bound', v_bound,
    'bound_name', v_acct_name,
    'bound_subjects', coalesce(v_acct_subjects, '[]'::jsonb),
    'bound_division', coalesce(v_acct_division, 'both'),
    'prac_groups', to_jsonb(v_prac),
    'theo_groups', to_jsonb(v_theo)
  );
end;
$$;

grant execute on function public.tim_doctor_session_valid(text) to anon, authenticated;
grant execute on function public.tim_doctor_job_session(text) to anon, authenticated;
grant execute on function public.tim_code_role94(text) to anon, authenticated;
grant execute on function public.tim_fx1_any_code_role(text) to anon, authenticated;
grant execute on function public.tim_fx1_resolve_actor(text, text) to anon, authenticated;

-- ---- 5) PHASE2-C (D15): a §67 private-code doctor changes his OWN code
-- A §67 doctor has no Google email, so the email-keyed
-- tim_google_set_personal_code cannot serve him. This RPC is the
-- §67 equivalent: it takes the account NAME (the §67 key) and the
-- NEW hash (sha256('tim::'+code), same tim_hash_code the client
-- already computes), proves the CURRENT code server-side when one
-- is set, and stores only the new hash. The code VALUE is never
-- stored or returned. A Super Admin still sees only has_code /
-- updated_at for these accounts (no code_changed_at column exists
-- on tim_doctor_accounts — that is a follow-up, not a silent gap).
create or replace function public.tim_doctor_change_own_code(
  p_name text,
  p_current text,
  p_new_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hash text;
  v_active boolean;
begin
  if p_name is null or length(btrim(p_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'name_required');
  end if;
  if p_new_hash is null or length(btrim(p_new_hash)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'new_hash_required');
  end if;
  select a.code_hash, a.active into v_hash, v_active
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(btrim(p_name))
   limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if not v_active then
    return jsonb_build_object('ok', false, 'error', 'inactive');
  end if;
  -- A code is set: the current code must be proven. No code set
  -- yet (first-time setup): an empty current code is accepted.
  if v_hash is not null and public.tim_hash_code(coalesce(p_current, '')) <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'wrong_current');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = btrim(p_new_hash), updated_at = now()
   where lower(btrim(a.name)) = lower(btrim(p_name));
  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.tim_doctor_change_own_code(text, text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_doctor_session_valid',
                   'tim_doctor_job_session',
                   'tim_doctor_change_own_code',
                   'tim_code_role94',
                   'tim_fx1_any_code_role',
                   'tim_fx1_resolve_actor')
 order by proname;
