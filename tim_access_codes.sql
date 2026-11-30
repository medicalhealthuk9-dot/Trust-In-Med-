-- =====================================================================
-- TRUST IN MED — Access Codes Cloud Store (fix for cross-device codes)
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- Design:
--  * Codes are stored ONLY as SHA-256 hashes. Plaintext codes never
--    leave the admin's device and are never readable by anyone.
--  * The table has RLS enabled and NO policies at all: nobody (anon or
--    authenticated) can read or write it directly. This does NOT
--    reintroduce the PR #1 public-write vulnerability.
--  * All access goes through three narrow SECURITY DEFINER functions:
--      - tim_validate_code(code)  -> returns the role for a code, or null
--      - tim_get_code_hashes()    -> returns {version, hashes} for the
--                                    offline cache on each device
--      - tim_set_codes(...)       -> changes codes, but ONLY if the
--                                    caller proves the CURRENT super
--                                    admin code. Returns new version.
--  * Changing a code bumps codes_version, so every device converges to
--    the new code on its next gate attempt / app load, and the old code
--    stops working immediately for online validation.
-- =====================================================================

create extension if not exists pgcrypto;

create table if not exists public.tim_access_codes (
  id           text primary key default 'official',
  student_hash text,
  doctor_hash  text,
  admin_hash   text,
  super_hash   text,
  codes_version int not null default 0,
  updated_at   timestamptz not null default now()
);

alter table public.tim_access_codes enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

create or replace function public.tim_hash_code(p_code text)
returns text
language sql
immutable
as $$ select encode(extensions.digest('tim::' || coalesce(p_code, ''), 'sha256'), 'hex') $$;

-- Validate one code. Returns 'Super Admin' | 'Admin' | 'Doctor' | 'Student' | null.
create or replace function public.tim_validate_code(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then return null; end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash   is not null and h = r.super_hash   then return 'Super Admin'; end if;
  if r.admin_hash   is not null and h = r.admin_hash   then return 'Admin';       end if;
  if r.doctor_hash  is not null and h = r.doctor_hash  then return 'Doctor';      end if;
  if r.student_hash is not null and h = r.student_hash then return 'Student';     end if;
  return null;
end;
$$;

-- Hashes + version for the on-device offline cache (hashes only, never plaintext).
create or replace function public.tim_get_code_hashes()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
begin
  select * into r from public.tim_access_codes where id = 'official';
  if not found then return jsonb_build_object('version', 0, 'hashes', null); end if;
  return jsonb_build_object(
    'version', r.codes_version,
    'hashes', jsonb_build_object(
      'student', r.student_hash,
      'doctor',  r.doctor_hash,
      'admin',   r.admin_hash,
      'super',   r.super_hash
    )
  );
end;
$$;

-- Change all codes. Caller must prove the CURRENT super admin code.
-- Empty string for a role keeps its current code; pass a value to change it.
create or replace function public.tim_set_codes(
  p_current_super text,
  p_student text,
  p_doctor  text,
  p_admin   text,
  p_new_super text
)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
begin
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    raise exception 'codes not bootstrapped: owner must insert the initial row from the SQL editor';
  end if;
  if r.super_hash is null or public.tim_hash_code(trim(p_current_super)) <> r.super_hash then
    raise exception 'current super admin code is incorrect';
  end if;
  update public.tim_access_codes set
    student_hash = case when coalesce(trim(p_student), '') = '' then student_hash else public.tim_hash_code(trim(p_student)) end,
    doctor_hash  = case when coalesce(trim(p_doctor),  '') = '' then doctor_hash  else public.tim_hash_code(trim(p_doctor))  end,
    admin_hash   = case when coalesce(trim(p_admin),   '') = '' then admin_hash   else public.tim_hash_code(trim(p_admin))   end,
    super_hash   = case when coalesce(trim(p_new_super), '') = '' then super_hash else public.tim_hash_code(trim(p_new_super)) end,
    codes_version = codes_version + 1,
    updated_at = now()
  where id = 'official'
  returning codes_version into r.codes_version;
  return r.codes_version;
end;
$$;

grant execute on function public.tim_validate_code(text)      to anon, authenticated;
grant execute on function public.tim_get_code_hashes()        to anon, authenticated;
grant execute on function public.tim_set_codes(text,text,text,text,text) to anon, authenticated;

-- =====================================================================
-- BOOTSTRAP (owner only, run once, from the SQL editor):
-- Replace the four example codes below with the real codes, then run.
-- After this, codes can be changed from inside the app (Super Admin
-- settings) and the change propagates to all devices immediately.
--
-- insert into public.tim_access_codes
--   (id, student_hash, doctor_hash, admin_hash, super_hash, codes_version)
-- values
--   ('official',
--    public.tim_hash_code('STUDENT-CODE'),
--    public.tim_hash_code('DOCTOR-CODE'),
--    public.tim_hash_code('ADMIN-CODE'),
--    public.tim_hash_code('SUPER-ADMIN-CODE'),
--    1)
-- on conflict (id) do nothing;
-- =====================================================================
