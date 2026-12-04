-- =====================================================================
-- TRUST IN MED — Doctor Accounts (§67): per-doctor PRIVATE codes +
-- practical / theoretical division binding.
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med),
-- AFTER tim_access_codes.sql (defines tim_validate_code /
-- tim_hash_code), tim_attendance.sql + tim_attendance_fix63.sql +
-- tim_attendance_control66.sql (this file REPLACES tim_save_attendance
-- one more time — see the warning at the bottom),
-- tim_doctor_plans.sql (this file REPLACES tim_publish_doctor_plans),
-- and tim_lecture_files.sql (this file REPLACES
-- tim_upload_lecture_file and tim_delete_lecture_file — the §67
-- follow-up at the bottom of this file).
--
-- Owner design (2026-12-05):
--  * Every doctor may have his OWN private access code (like an
--    employee number), set by the Admin / Super Admin from the
--    doctors management form. Codes are stored ONLY as SHA-256
--    hashes — the exact same hashing as tim_access_codes
--    (public.tim_hash_code: sha256 hex of 'tim::' || code).
--  * Each account binds the doctor to his SUBJECTS and his DIVISION
--    ('prac' | 'theo' | 'both'). Signing in with the private code
--    (tim_doctor_login) starts a Doctor session BOUND to that
--    identity: the app shows him only his subjects and his division.
--  * The binding is enforced HERE, on the server, in
--    tim_save_attendance: a bound doctor can save ONLY his own
--    subjects (else {ok:false, error:'doctor_subject_not_allowed'})
--    and ONLY in his own division (else {ok:false,
--    error:'doctor_division_not_allowed'}); the sheet's savedBy is
--    force-stamped with HIS account name (jsonb_set) so provenance
--    cannot be spoofed; the §66 revocation flag and the fix63
--    saved-sheet lock apply to him exactly as to a role-code Doctor.
--  * tim_publish_doctor_plans likewise accepts a private code and
--    forces the plans' owner key to the account name.
--  * tim_upload_lecture_file / tim_delete_lecture_file (follow-up,
--    same day) likewise accept a private code: a bound doctor may
--    upload lecture PDFs — the stored doctor_name is FORCED to his
--    account name, and NO subject/division refusal is added to
--    uploads — and may delete ONLY his own files (anything else →
--    {ok:false, error:'doctor_file_not_owned'}). Admin / Super
--    Admin and role-code behaviour are unchanged.
--    tim_get_lecture_file is NOT replaced: it takes no code at all
--    (anon on-demand fetch, by design).
--  * The shared Doctor role code keeps working exactly as before
--    (an unbound, generic Doctor) — role-code callers are untouched
--    by every §67 check (the additions only run when the code is NOT
--    a role code and matches a doctor account).
--
-- Security posture — identical to the earlier files:
--  * The table has RLS enabled and NO policies at all: nobody (anon
--    or authenticated) can read or write it directly. In particular
--    the code hashes are NEVER readable through the API — the admin
--    list function returns has_code booleans, never hashes.
--  * All access goes through the narrow SECURITY DEFINER functions
--    below. Writes demand a code whose role tim_validate_code()
--    proves server-side (Admin / Super Admin).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- One row per doctor account. name is the identity (the catalog's
-- doctor name); subjects is a jsonb array of subject names; division
-- is 'prac' | 'theo' | 'both'; code_hash is tim_hash_code(private
-- code) or NULL (account exists but no private code set yet);
-- active = false disables the account (login + saves refused).
-- ---------------------------------------------------------------------
create table if not exists public.tim_doctor_accounts (
  id         uuid primary key default gen_random_uuid(),
  name       text unique not null,
  subjects   jsonb not null default '[]'::jsonb,
  division   text not null default 'both' check (division in ('prac', 'theo', 'both')),
  code_hash  text,
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.tim_doctor_accounts enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---------------------------------------------------------------------
-- Doctor login by PRIVATE code. Returns {name, subjects, division}
-- for an ACTIVE account whose stored hash matches the hash of the
-- presented code (the same tim_hash_code as the role codes), or
-- NULL when nothing matches (wrong code, no code set, or account
-- deactivated). Granted to anon on purpose: this IS the gate.
-- ---------------------------------------------------------------------
create or replace function public.tim_doctor_login(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name     text;
  v_subjects jsonb;
  v_division text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  select a.name, a.subjects, a.division
    into v_name, v_subjects, v_division
    from public.tim_doctor_accounts a
   where a.active
     and a.code_hash is not null
     and a.code_hash = public.tim_hash_code(trim(p_code));
  if not found then return null; end if;
  return jsonb_build_object(
    'name',     v_name,
    'subjects', coalesce(v_subjects, '[]'::jsonb),
    'division', coalesce(v_division, 'both')
  );
end;
$$;

-- ---------------------------------------------------------------------
-- Admin list: every account WITHOUT hashes — name, subjects,
-- division, active, and has_code (whether a private code is set).
-- Admin / Super Admin codes ONLY.
-- ---------------------------------------------------------------------
create or replace function public.tim_admin_list_doctors(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list doctor accounts');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to list doctor accounts');
  end if;
  return jsonb_build_object(
    'ok', true,
    'doctors', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'name',     a.name,
                 'subjects', a.subjects,
                 'division', a.division,
                 'active',   a.active,
                 'has_code', a.code_hash is not null
               ) order by a.name)
        from public.tim_doctor_accounts a
    ), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------
-- Admin upsert: create or update one doctor account (by name).
-- p_new_code empty/NULL keeps the existing hash; a non-empty value
-- sets/resets the private code (stored ONLY as its hash).
-- Admin / Super Admin codes ONLY.
-- ---------------------------------------------------------------------
create or replace function public.tim_admin_set_doctor(
  p_code     text,
  p_name     text,
  p_subjects jsonb,
  p_division text,
  p_new_code text,
  p_active   boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to save a doctor account');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to save a doctor account');
  end if;
  if p_name is null or length(trim(p_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor name is required');
  end if;
  if p_division is null or p_division not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'division must be prac, theo or both');
  end if;
  if p_subjects is not null and jsonb_typeof(p_subjects) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'subjects must be an array of subject names');
  end if;
  insert into public.tim_doctor_accounts (name, subjects, division, code_hash, active, updated_at)
  values (
    trim(p_name),
    coalesce(p_subjects, '[]'::jsonb),
    p_division,
    case when coalesce(trim(p_new_code), '') = '' then null
         else public.tim_hash_code(trim(p_new_code)) end,
    coalesce(p_active, true),
    now()
  )
  on conflict (name) do update set
    subjects   = excluded.subjects,
    division   = excluded.division,
    active     = excluded.active,
    code_hash  = case when coalesce(trim(p_new_code), '') = ''
                      then public.tim_doctor_accounts.code_hash
                      else excluded.code_hash end,
    updated_at = now();
  return jsonb_build_object('ok', true, 'name', trim(p_name));
end;
$$;

-- ---------------------------------------------------------------------
-- Admin delete: remove one doctor account (by name). The doctor
-- keeps working with the shared Doctor role code afterwards (as an
-- unbound generic Doctor); only his private code stops working.
-- Admin / Super Admin codes ONLY.
-- ---------------------------------------------------------------------
create or replace function public.tim_admin_delete_doctor(
  p_code text,
  p_name text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_n    int;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete a doctor account');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete a doctor account');
  end if;
  if p_name is null or length(trim(p_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor name is required');
  end if;
  delete from public.tim_doctor_accounts a where a.name = trim(p_name);
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'deleted', v_n);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_save_attendance — REPLACED (this is the §66 definition,
-- verbatim, plus the §67 doctor-account binding marked inline with
-- «-- §67 BEGIN» / «-- §67 END». Deleting every marked block
-- reproduces the §66 function byte-for-byte — mechanically verified
-- by smoke_doctor_accounts67.js.)
--
-- What the §67 blocks add, in order:
--  1) declarations for the bound-account identity;
--  2) account resolution: when the code is NOT a role code, an
--     ACTIVE doctor account whose hash matches turns the caller
--     into a Doctor BOUND to that account (v_bound). The existing
--     §66 revocation block then applies to him unchanged, and the
--     existing fix63 saved-sheet lock too (his proven role IS
--     'Doctor');
--  3) scope: a bound doctor may save only his own subjects and
--     only in his own division;
--  4) provenance: payload.savedBy is force-stamped with the
--     account name AFTER the §66 stamping, so it cannot be spoofed.
-- Role-code callers (Doctor / Admin / Super Admin) skip every §67
-- block: their behaviour is byte-for-byte the §66 behaviour.
-- ---------------------------------------------------------------------
create or replace function public.tim_save_attendance(
  p_code       text,
  p_subject    text,
  p_kind       text,
  p_grp        text,
  p_lecture_key text,
  p_payload    jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role  text;
  v_date  date;
  v_payload jsonb;
  v_doc_ok boolean;  -- §66: the doctor-marking flag (defensive read)
  -- §67 BEGIN (doctor-account declarations)
  v_acct_name     text;             -- §67: bound doctor account name
  v_acct_subjects jsonb;            -- §67: bound doctor account subjects
  v_acct_division text;             -- §67: bound doctor account division
  v_bound         boolean := false; -- §67: true when p_code is a doctor-account code
  -- §67 END
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to save attendance');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  -- §67 BEGIN (doctor-account resolution): the code is not a shared
  -- role code — it may be a doctor's PRIVATE account code. An active
  -- account match turns the caller into a Doctor BOUND to that
  -- account for every check below. The lookup fails CLOSED: any
  -- anomaly leaves v_role null and the ordinary refusal follows.
  if v_role is null then
    begin
      select a.name, a.subjects, a.division
        into v_acct_name, v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active
         and a.code_hash is not null
         and a.code_hash = public.tim_hash_code(trim(p_code));
      if found then
        v_role := 'Doctor';
        v_bound := true;
      end if;
    exception when others then
      v_acct_name := null;
      v_bound := false;
    end;
  end if;
  -- §67 END
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    -- Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to save attendance');
  end if;
  -- §66 — REVOCATION: an Admin / Super Admin may switch OFF the
  -- Doctor's marking permission (tim_attendance_control). While it
  -- is off, a Doctor save is refused here, server-side, before any
  -- validation or write. Admin / Super Admin saves are never
  -- affected. The read fails OPEN (allowed) on any anomaly.
  if v_role = 'Doctor' then
    v_doc_ok := true;
    begin
      select c.doctor_can_mark into v_doc_ok
        from public.tim_attendance_control c
       where c.id = 1;
      if v_doc_ok is null then v_doc_ok := true; end if;
    exception when others then
      v_doc_ok := true;
    end;
    if not v_doc_ok then
      return jsonb_build_object('ok', false, 'error', 'doctor_marking_revoked');
    end if;
  end if;
  if p_subject is null or length(trim(p_subject)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  if p_grp is null or length(trim(p_grp)) = 0 or length(p_grp) > 3 then
    return jsonb_build_object('ok', false, 'error', 'group is required');
  end if;
  if p_kind = 'theo' and p_grp not in ('A', 'B') then
    return jsonb_build_object('ok', false, 'error', 'theoretical group must be A or B');
  end if;
  if p_kind = 'prac' and p_grp !~ '^[0-9]{1,3}$' then
    return jsonb_build_object('ok', false, 'error', 'practical group must be a number');
  end if;
  if p_lecture_key is null or length(trim(p_lecture_key)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'lecture_key is required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be an object');
  end if;
  begin
    v_date := (p_payload ->> 'sessionDate')::date;
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'payload.sessionDate must be a valid YYYY-MM-DD date');
  end;
  if v_date is null then
    return jsonb_build_object('ok', false, 'error', 'payload.sessionDate is required');
  end if;
  if p_payload -> 'present' is not null and jsonb_typeof(p_payload -> 'present') <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.present must be an array');
  end if;
  if p_payload -> 'absent' is not null and jsonb_typeof(p_payload -> 'absent') <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.absent must be an array');
  end if;
  -- §67 BEGIN (bound-doctor scope): a doctor signed in with a
  -- private account code may save ONLY his own subjects, and only
  -- in his own division ('both' allows either kind). Role-code
  -- callers skip this block entirely (v_bound is false for them).
  if v_bound then
    if v_acct_subjects is null
       or jsonb_typeof(v_acct_subjects) <> 'array'
       or not (v_acct_subjects @> jsonb_build_array(trim(p_subject))) then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
    if (v_acct_division = 'prac' and p_kind <> 'prac')
       or (v_acct_division = 'theo' and p_kind <> 'theo') then
      return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
    end if;
  end if;
  -- §67 END
  -- FIX63 — CORRECTION RIGHTS: a Doctor may insert a NEW sheet, but
  -- overwriting an EXISTING row (same natural key) is a correction,
  -- and corrections belong to Admin / Super Admin only.
  if v_role = 'Doctor' and exists (
    select 1
      from public.tim_attendance_sheets s
     where s.subject = trim(p_subject)
       and s.kind = p_kind
       and s.grp = trim(p_grp)
       and s.lecture_key = trim(p_lecture_key)
       and s.session_date = v_date
  ) then
    return jsonb_build_object('ok', false, 'error', 'correction requires Admin/Super Admin — هذا الكشف محفوظ مسبقاً، وتصحيحه للمندوب أو الإدارة فقط');
  end if;
  -- Server-stamped provenance: the role the CODE proved, and now().
  v_payload := p_payload
    || jsonb_build_object('savedBy', v_role, 'savedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  -- §67 BEGIN (provenance cannot be spoofed): a bound doctor's
  -- sheet is stamped with HIS account name, whatever the client
  -- claimed in the payload.
  if v_bound then
    v_payload := jsonb_set(v_payload, '{savedBy}', to_jsonb(v_acct_name));
  end if;
  -- §67 END
  insert into public.tim_attendance_sheets
    (subject, kind, grp, lecture_key, session_date, payload, saved_by_role, updated_at)
  values
    (trim(p_subject), p_kind, trim(p_grp), trim(p_lecture_key), v_date, v_payload, v_role, now())
  on conflict (subject, kind, grp, lecture_key, session_date)
  do update set payload = excluded.payload,
                saved_by_role = excluded.saved_by_role,
                updated_at = now();
  return jsonb_build_object('ok', true, 'saved_by_role', v_role, 'session_date', v_date);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_publish_doctor_plans — REPLACED (this is the §65 definition
-- from tim_doctor_plans.sql, verbatim, plus the §67 block marked
-- inline: a doctor's PRIVATE account code is accepted as a Doctor
-- code, and the plans' owner key is then FORCED to his account
-- name — a bound doctor can only ever publish his own plans.
-- Deleting the marked blocks reproduces the §65 function
-- byte-for-byte — mechanically verified by
-- smoke_doctor_accounts67.js.)
-- ---------------------------------------------------------------------
create or replace function public.tim_publish_doctor_plans(
  p_code   text,
  p_doctor text,
  p_plans  jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  -- §67 BEGIN (doctor-account declaration)
  v_acct_name text;  -- §67: bound doctor account name
  -- §67 END
  v_now  timestamptz := now();
begin
  v_role := public.tim_validate_code(p_code);
  -- §67 BEGIN (doctor-account publisher): the code is not a shared
  -- role code — an ACTIVE doctor account match makes the caller a
  -- Doctor, and the owner key is forced to HIS account name.
  if v_role is null then
    begin
      select a.name into v_acct_name
        from public.tim_doctor_accounts a
       where a.active
         and a.code_hash is not null
         and a.code_hash = public.tim_hash_code(trim(p_code));
      if found then
        v_role := 'Doctor';
        p_doctor := v_acct_name;
      end if;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  -- §67 END
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  if p_doctor is null or length(btrim(p_doctor)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;

  if p_plans is null or jsonb_typeof(p_plans) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'plans_must_be_array');
  end if;

  insert into public.tim_doctor_plans (doctor_name, plans, updated_at)
  values (btrim(p_doctor), p_plans, v_now)
  on conflict (doctor_name) do update
    set plans = excluded.plans, updated_at = excluded.updated_at;

  return jsonb_build_object(
    'ok', true,
    'doctor', btrim(p_doctor),
    'count', jsonb_array_length(p_plans),
    'updated_at', v_now
  );
end;
$$;

-- ---------------------------------------------------------------------
-- tim_upload_lecture_file — REPLACED (this is the definition from
-- tim_lecture_files.sql, verbatim, plus the §67 doctor-account
-- blocks marked inline with «-- §67 BEGIN» / «-- §67 END».
-- Deleting every marked block reproduces the tim_lecture_files.sql
-- function byte-for-byte — mechanically verified by
-- smoke_doctor_accounts67.js.)
--
-- What the §67 blocks add:
--  1) declarations + account resolution by code hash (the same
--     hash the role chain already computed);
--  2) an account branch in the role chain: an ACTIVE doctor
--     account whose hash matched — and no role hash did — makes
--     the caller a Doctor BOUND to that account, so his uploads
--     are accepted (until this replacement, a bound doctor's PDF
--     upload was refused server-side: the function resolved role
--     codes only);
--  3) provenance: p_doctor is overwritten with the account name
--     before the insert, so the stored doctor_name cannot be
--     spoofed by a bound caller.
-- NO subject/division refusal is added to uploads (owner design:
-- the binding restricts attendance and plans; a doctor's lecture
-- files simply carry his name). Role-code callers (Doctor /
-- Admin / Super Admin) skip every §67 block: byte-for-byte the
-- old behaviour.
-- ---------------------------------------------------------------------
create or replace function public.tim_upload_lecture_file(
  p_code        text,
  p_subject     text,
  p_title       text,
  p_doctor      text,
  p_batch       text,
  p_target_date text,
  p_start_time  text,
  p_file_name   text,
  p_mime        text,
  p_data_base64 text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_bytes bytea;
  v_size int;
  v_id uuid;
  -- §67 BEGIN (doctor-account declarations)
  v_acct_name text;             -- §67: bound doctor account name
  v_bound     boolean := false; -- §67: true when p_code is a doctor-account code
  -- §67 END
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to upload');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  -- Cheap pre-check before decoding: base64 is 4 chars per 3 bytes,
  -- so anything longer than ~8.4M chars is certainly over 6 MB.
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 BEGIN (doctor-account resolution): the code may not be a
  -- shared role code at all — resolve a doctor's PRIVATE account
  -- here. Only the NAME is resolved at this point; the caller
  -- becomes a bound Doctor in the chain below, and ONLY when no
  -- role hash matched before it. The lookup fails CLOSED: any
  -- anomaly leaves v_acct_name null and the ordinary refusal
  -- follows.
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = h;
  exception when others then
    v_acct_name := null;
  end;
  -- §67 END
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  elsif r.doctor_hash is not null and h = r.doctor_hash then
    v_role := 'Doctor';
  -- §67 BEGIN (doctor-account branch): an ACTIVE doctor account
  -- whose hash matched makes the caller a Doctor BOUND to that
  -- account. Deliberately NO subject/division refusal on uploads
  -- (the owner binds those in attendance only); provenance is
  -- forced below instead.
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  -- §67 END
  else
    -- Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;
  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then  -- 6 MB decoded, hard cap
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  -- §67 BEGIN (provenance cannot be spoofed): a bound doctor's
  -- file is stored under HIS account name, whatever p_doctor the
  -- client claimed.
  if v_bound then
    p_doctor := v_acct_name;
  end if;
  -- §67 END
  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role)
  values
    (nullif(trim(coalesce(p_subject, '')), ''),
     nullif(trim(coalesce(p_title, '')), ''),
     nullif(trim(coalesce(p_doctor, '')), ''),
     nullif(trim(coalesce(p_batch, '')), ''),
     nullif(trim(coalesce(p_target_date, '')), ''),
     nullif(trim(coalesce(p_start_time, '')), ''),
     coalesce(nullif(trim(coalesce(p_file_name, '')), ''), 'lecture.pdf'),
     coalesce(nullif(trim(coalesce(p_mime, '')), ''), 'application/pdf'),
     v_size,
     p_data_base64,
     v_role)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size, 'uploaded_by_role', v_role);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_delete_lecture_file — REPLACED (the tim_lecture_files.sql
-- definition, verbatim, plus the §67 blocks marked inline;
-- deleting them reproduces the original byte-for-byte — same
-- mechanical proof). Admin / Super Admin keep deleting ANY file,
-- exactly as before; a doctor-ACCOUNT code may delete ONLY files
-- whose stored doctor_name equals his account name — anything
-- else is refused with {ok:false, error:'doctor_file_not_owned'}
-- before the delete runs. The shared Doctor ROLE code still
-- cannot delete at all (pre-§67 semantics, unchanged).
-- tim_get_lecture_file is NOT replaced: it takes no code at all
-- (anon on-demand fetch of one file's bytes, by design), so there
-- is nothing to bind.
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_lecture_file(
  p_code text,
  p_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  -- §67 BEGIN (doctor-account declarations)
  v_acct_name text;             -- §67: bound doctor account name
  v_bound     boolean := false; -- §67: true when p_code is a doctor-account code
  -- §67 END
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 BEGIN (doctor-account resolution): the code may not be a
  -- shared role code at all — resolve a doctor's PRIVATE account
  -- here. Only the NAME is resolved at this point; the caller
  -- becomes a bound Doctor in the chain below, and ONLY when no
  -- role hash matched before it. The lookup fails CLOSED: any
  -- anomaly leaves v_acct_name null and the ordinary refusal
  -- follows.
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = h;
  exception when others then
    v_acct_name := null;
  end;
  -- §67 END
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  -- §67 BEGIN (doctor-account branch): an ACTIVE doctor account
  -- whose hash matched makes the caller a Doctor BOUND to that
  -- account; the ownership check below then limits him to his
  -- OWN files. The Admin / Super Admin branches above are
  -- unchanged.
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  -- §67 END
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  -- §67 BEGIN (bound doctors delete only their own files): the
  -- stored doctor_name must equal the account name — anything
  -- else (another doctor's file, or no such file) is refused
  -- before the delete runs, and nothing is removed.
  if v_bound then
    if not exists (
      select 1 from public.tim_lecture_files f
       where f.id = p_id and f.doctor_name = v_acct_name
    ) then
      return jsonb_build_object('ok', false, 'error', 'doctor_file_not_owned');
    end if;
  end if;
  -- §67 END
  delete from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object('ok', true, 'id', p_id, 'deleted_by', v_role);
end;
$$;

grant execute on function public.tim_doctor_login(text)                                              to anon, authenticated;
grant execute on function public.tim_admin_list_doctors(text)                                        to anon, authenticated;
grant execute on function public.tim_admin_set_doctor(text, text, jsonb, text, text, boolean)        to anon, authenticated;
grant execute on function public.tim_admin_delete_doctor(text, text)                                 to anon, authenticated;
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb)            to anon, authenticated;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb)                         to anon, authenticated;
grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_delete_lecture_file(text, uuid)                         to anon, authenticated;

-- =====================================================================
-- WARNING — RUN ORDER: this file REPLACES tim_save_attendance,
-- tim_publish_doctor_plans, tim_upload_lecture_file and
-- tim_delete_lecture_file. If tim_attendance_control66.sql,
-- tim_doctor_plans.sql or tim_lecture_files.sql is re-run later,
-- run THIS file again afterwards, or the doctor-account binding
-- silently stops being enforced server-side (the app UI would
-- still scope the bound doctor, but a hand-crafted RPC call with
-- his code could save outside his subjects/division, and his
-- lecture uploads would be refused again). Fresh-project order:
-- tim_access_codes.sql → tim_attendance.sql →
-- tim_attendance_fix63.sql → tim_attendance_control66.sql →
-- tim_doctor_plans.sql → tim_lecture_files.sql →
-- tim_doctor_accounts67.sql.
--
-- No other bootstrap needed: until this file is run, the app
-- feature-detects the missing RPCs (PGRST202) and behaves exactly
-- as §66 — role codes only, no bound sessions.
-- =====================================================================
