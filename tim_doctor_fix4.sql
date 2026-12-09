-- =====================================================================
-- Trust in Med — Phase 2 Fix 4: doctor portal
-- File: tim_doctor_fix4.sql — RUN ORDER: RUN THIS FILE LAST.
--   Run after (in order): tim_access_codes.sql, tim_privacy94.sql,
--   tim_doctor_job_session.sql, tim_doctor_job_session_fix.sql,
--   tim_doctor_accounts67.sql, tim_doctor_cards69.sql,
--   tim_accounts_fix2.sql (and any earlier file that redefines
--   tim_delete_lecture_file / tim_doctor_login /
--   tim_doctor_change_own_code / tim_admin_list_doctors /
--   tim_admin_set_doctor / tim_list_doctor_cards /
--   tim_admin_delete_doctor_all).
--   Re-running ANY of those files afterwards silently drops the
--   Fix 4 branches below — re-run THIS file again after them.
--   (Same run-order fragility as the §67/§69 files; the in-app
--   C7-style check is the verification query at the end.)
--
-- What this file does (doctor portal only, no role-gate weakening):
--  §1  tim_doctor_accounts gains code_changed_at / prac_group /
--      theo_groups / email columns (+ one-time backfill of the
--      group columns from tim_google_users by doctor NAME, so
--      §67 / §69 doctors keep the groups the Super Admin already
--      assigned them there).
--  §2  tim_doctor_login returns prac_group / theo_groups, so a
--      §67 private-code login carries his assigned groups on the
--      bound identity itself (no local-users-row dependency).
--  §3  tim_doctor_change_own_code stamps code_changed_at, so the
--      Super Admin sees WHEN a §67 doctor changed his code.
--  §4  tim_admin_list_doctors returns code_changed_at / updated_at
--      / prac_group / theo_groups (SA sees the change date; the
--      card picker can carry the groups).
--  §5  tim_admin_set_doctor (6-arg, unchanged signature) preserves
--      the group columns on upsert; NEW tim_admin_set_doctor_groups
--      lets Admin/Super Admin assign prac/theo groups to a §67
--      account by name.
--  §6  tim_list_doctor_cards returns prac_group / theo_groups.
--  §7  NEW tim_doctor_validate_personal_code: a Google/job-number
--      doctor's personal code (stored as tim_hash_code on his
--      tim_google_users row) is a real entry credential — it
--      returns his name / subject / job number / groups.
--  §8  NEW tim_doctor_set_personal_code: a Google/job-number
--      doctor sets/changes his personal code. Proof: his live
--      job-number session token (p_session) for the SAME job
--      number — that token is exactly the proof job-number entry
--      already accepts — PLUS, when a code already exists, proof
--      of the CURRENT code. First-time set (no code yet) needs
--      only the session token. The code value is never stored or
--      returned; only its hash + code_changed_at.
--  §9  tim_delete_lecture_file: the §67 own-delete rule is kept
--      verbatim, and extended to the two credentials a bound
--      doctor actually holds — a live job-number session token
--      (resolved to the session row's doctor_name) and a Google
--      doctor's personal code (resolved to his google-row name).
--      Ownership is still checked server-side against the stored
--      doctor_name; anything else is refused before any delete.
--  §10 tim_admin_delete_doctor_all also deletes the doctor's live
--      tim_doctor_sessions rows (job number captured before the
--      google row is deleted), so a deleted doctor's minted token
--      dies immediately instead of living up to 12 hours.
--  §11 NEW tim_get_roster_for_doctor: the roster scoped to the
--      calling doctor's OWN groups only (practical group numbers
--      from his row/account; theory A = girls in groups 1-9,
--      B = boys in groups 10-19, the same convention as the
--      client timTheoLetter). A shared Doctor role code with no
--      bound identity gets 'unbound' and NO rows — the client
--      must bind (job number / card) first. This replaces the
--      whole-batch tim_get_roster94 read for doctors.
--  §12 tim_code_role94 / tim_fx1_any_code_role accept a doctor's
--      personal code as a code holder (read paths).
--  §13 tim_fx1_resolve_actor is redefined WITH the session-token
--      branch (which tim_upload_identity.sql drops when it runs
--      after tim_doctor_job_session.sql) + a personal-code branch,
--      so session-token / personal-code uploads and saves resolve
--      no matter what ran before — this file runs LAST.
--  No access codes are changed, no role gates are widened, no
--  code/hash value is ever returned by any function here.
-- =====================================================================

-- ---- §1: columns on tim_doctor_accounts ------------------------------
alter table public.tim_doctor_accounts
  add column if not exists code_changed_at timestamptz;
alter table public.tim_doctor_accounts
  add column if not exists prac_group text;
alter table public.tim_doctor_accounts
  add column if not exists theo_groups text;
alter table public.tim_doctor_accounts
  add column if not exists email text;

-- One-time backfill of the group columns from the Google users rows
-- the Super Admin already maintains (matched by doctor NAME; a
-- §67 account with no Google row keeps NULL = "no groups yet",
-- which the client reports honestly instead of guessing).
update public.tim_doctor_accounts a
   set prac_group = g.prac_group,
       theo_groups = g.theo_groups,
       email = lower(btrim(g.email))
  from public.tim_google_users g
 where g.role = 'Doctor'
   and lower(btrim(coalesce(g.name, ''))) = lower(btrim(a.name))
   and (a.prac_group is null or btrim(a.prac_group) = '')
   and (a.theo_groups is null or btrim(a.theo_groups) = '');

-- ---- §2: tim_doctor_login returns the assigned groups ---------------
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
  v_prac     text;
  v_theo     text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  select a.name, a.subjects, a.division, a.prac_group, a.theo_groups
    into v_name, v_subjects, v_division, v_prac, v_theo
    from public.tim_doctor_accounts a
   where a.active
     and a.code_hash is not null
     and a.code_hash = public.tim_hash_code(trim(p_code));
  if not found then return null; end if;
  return jsonb_build_object(
    'name',        v_name,
    'subjects',    coalesce(v_subjects, '[]'::jsonb),
    'division',    coalesce(v_division, 'both'),
    'prac_group',  coalesce(v_prac, ''),
    'theo_groups', coalesce(v_theo, '')
  );
end;
$$;
grant execute on function public.tim_doctor_login(text) to anon, authenticated;

-- ---- §3: tim_doctor_change_own_code stamps code_changed_at ----------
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
  if v_hash is not null and public.tim_hash_code(coalesce(p_current, '')) <> v_hash then
    return jsonb_build_object('ok', false, 'error', 'wrong_current');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = btrim(p_new_hash),
         code_changed_at = now(),
         updated_at = now()
   where lower(btrim(a.name)) = lower(btrim(p_name));
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text) to anon, authenticated;

-- ---- §4: tim_admin_list_doctors returns change date + groups --------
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
                 'name',           a.name,
                 'subjects',       a.subjects,
                 'division',       a.division,
                 'active',         a.active,
                 'has_code',       a.code_hash is not null,
                 'code_changed_at', a.code_changed_at,
                 'updated_at',     a.updated_at,
                 'prac_group',     a.prac_group,
                 'theo_groups',    a.theo_groups
               ) order by a.name)
        from public.tim_doctor_accounts a
    ), '[]'::jsonb)
  );
end;
$$;
grant execute on function public.tim_admin_list_doctors(text) to anon, authenticated;

-- ---- §5a: tim_admin_set_doctor (6-arg, unchanged) preserves groups --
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
    -- FIX4: a code reset also stamps the change date (the SA view
    -- in §4 reads it); the group columns are PRESERVED here —
    -- they are assigned only by §5b, never wiped by a re-save.
    code_changed_at = case when coalesce(trim(p_new_code), '') = ''
                           then public.tim_doctor_accounts.code_changed_at
                           else now() end,
    updated_at = now();
  return jsonb_build_object('ok', true, 'name', trim(p_name));
end;
$$;
grant execute on function public.tim_admin_set_doctor(text, text, jsonb, text, text, boolean) to anon, authenticated;

-- ---- §5b: NEW — assign prac/theo groups to a §67 account by name ----
create or replace function public.tim_admin_set_doctor_groups(
  p_code       text,
  p_name       text,
  p_prac_group text,
  p_theo_groups text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_n int;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required');
  end if;
  if p_name is null or length(btrim(p_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'name_required');
  end if;
  update public.tim_doctor_accounts a
     set prac_group = nullif(btrim(coalesce(p_prac_group, '')), ''),
         theo_groups = nullif(btrim(coalesce(p_theo_groups, '')), ''),
         updated_at = now()
   where lower(btrim(a.name)) = lower(btrim(p_name));
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'name', trim(p_name));
end;
$$;
grant execute on function public.tim_admin_set_doctor_groups(text, text, text, text) to anon, authenticated;

-- ---- §6: tim_list_doctor_cards returns the assigned groups ----------
create or replace function public.tim_list_doctor_cards(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_ok   boolean := false;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list doctor cards');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role in ('Doctor', 'Admin', 'Super Admin') then
    v_ok := true;
  else
    begin
      select true into v_ok
        from public.tim_doctor_accounts a
       where a.active
         and a.code_hash is not null
         and a.code_hash = public.tim_hash_code(trim(p_code));
      if v_ok is null then v_ok := false; end if;
    exception when others then
      v_ok := false;
    end;
  end if;
  if not v_ok then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code (or a doctor account code) is required to list doctor cards');
  end if;
  return jsonb_build_object(
    'ok', true,
    'cards', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'name',        a.name,
                 'subjects',    a.subjects,
                 'division',    a.division,
                 'prac_group',  a.prac_group,
                 'theo_groups', a.theo_groups
               ) order by a.name)
        from public.tim_doctor_accounts a
       where a.active
    ), '[]'::jsonb)
  );
end;
$$;
grant execute on function public.tim_list_doctor_cards(text) to anon, authenticated;

-- ---- §7: NEW — validate a Google/job-number doctor's personal code --
-- The personal code lives as tim_hash_code on the doctor's
-- tim_google_users row (written by tim_google_set_personal_code
-- or by §8 below). A match returns his identity (never the hash);
-- anything else returns NULL — the client falls through to its
-- ordinary wrong-code error. §67 account codes are NOT accepted
-- here (tim_doctor_login owns them).
create or replace function public.tim_doctor_validate_personal_code(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  select g.name, g.subject, g.email, g.job_number, g.doctor_type,
         g.prac_group, g.theo_groups
    into v_row
    from public.tim_google_users g
   where g.role = 'Doctor'
     and g.active is distinct from false
     and g.personal_code_hash is not null
     and g.personal_code_hash = public.tim_hash_code(trim(p_code))
   limit 1;
  if not found then return null; end if;
  return jsonb_build_object(
    'name',        v_row.name,
    'subject',     coalesce(v_row.subject, ''),
    'email',       coalesce(v_row.email, ''),
    'job_number',  coalesce(v_row.job_number, ''),
    'doctor_type', coalesce(v_row.doctor_type, ''),
    'prac_group',  coalesce(v_row.prac_group, ''),
    'theo_groups', coalesce(v_row.theo_groups, '')
  );
end;
$$;
grant execute on function public.tim_doctor_validate_personal_code(text) to anon, authenticated;

-- ---- §8: NEW — a Google/job-number doctor sets/changes his code -----
-- Proof, in order: (1) p_session must be a LIVE job-number session
-- token for the SAME job number (that token is exactly the proof
-- job-number entry already accepts — a job-number-only doctor has
-- no Google JWT and no current code on first set, and this is the
-- proof that was missing); (2) when a personal code already exists
-- on the row, p_current must prove it. The new code is stored ONLY
-- as the hash the client computed (sha256('tim::'+code), the same
-- tim_hash_code the server uses for role codes), plus
-- code_changed_at so the Super Admin sees when it changed.
create or replace function public.tim_doctor_set_personal_code(
  p_job_number text,
  p_session    text,
  p_current    text,
  p_new_hash   text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := regexp_replace(btrim(coalesce(p_job_number, '')), '[\s-]', '', 'g');
  v_sess_job text;
  v_stored text;
  v_n int;
begin
  if v_job = '' then
    return jsonb_build_object('ok', false, 'error', 'job_number_required');
  end if;
  if p_new_hash is null or length(btrim(p_new_hash)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'new_hash_required');
  end if;
  if p_session is null or length(btrim(p_session)) = 0
     or not public.tim_doctor_session_valid(btrim(p_session)) then
    return jsonb_build_object('ok', false, 'error', 'session_invalid');
  end if;
  select s.job_number into v_sess_job
    from public.tim_doctor_sessions s
   where s.token_hash = public.tim_hash_code(btrim(p_session))
     and s.expires_at > now()
   limit 1;
  if not found or regexp_replace(coalesce(v_sess_job, ''), '[\s-]', '', 'g') <> v_job then
    return jsonb_build_object('ok', false, 'error', 'session_invalid');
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
    return jsonb_build_object('ok', false, 'error', 'duplicate');
  end if;
  select g.personal_code_hash into v_stored
    from public.tim_google_users g
   where g.role = 'Doctor'
     and g.active is distinct from false
     and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job
   limit 1;
  if v_stored is not null
     and public.tim_hash_code(coalesce(p_current, '')) <> v_stored then
    return jsonb_build_object('ok', false, 'error', 'wrong_current');
  end if;
  update public.tim_google_users g
     set personal_code_hash = btrim(p_new_hash),
         code_changed_at = now()
   where g.role = 'Doctor'
     and g.active is distinct from false
     and regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g') = v_job;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_doctor_set_personal_code(text, text, text, text) to anon, authenticated;

-- ---- §9: tim_delete_lecture_file — §67 rule kept, session-token and
-- personal-code credentials added. A bound doctor deletes ONLY
-- files whose stored doctor_name equals his proven name.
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
  v_acct_name text;
  v_bound     boolean := false;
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
  -- §67 account code (unchanged).
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = h;
  exception when others then
    v_acct_name := null;
  end;
  -- FIX4: a live job-number session token proves the doctor named
  -- on the session row (minted only after the job number itself
  -- was proven). Only when no §67 account matched.
  if v_acct_name is null then
    begin
      select s.doctor_name into v_acct_name
        from public.tim_doctor_sessions s
       where s.token_hash = h
         and s.expires_at > now()
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code proves the
  -- doctor named on his google row. Only when nothing matched yet.
  if v_acct_name is null then
    begin
      select g.name into v_acct_name
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and g.personal_code_hash = h
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  if v_bound then
    if not exists (
      select 1 from public.tim_lecture_files f
       where f.id = p_id and f.doctor_name = v_acct_name
    ) then
      return jsonb_build_object('ok', false, 'error', 'doctor_file_not_owned');
    end if;
  end if;
  delete from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object('ok', true, 'id', p_id, 'deleted_by', v_role);
end;
$$;
grant execute on function public.tim_delete_lecture_file(text, uuid) to anon, authenticated;

-- ---- §10: tim_admin_delete_doctor_all also kills live sessions ------
create or replace function public.tim_admin_delete_doctor_all(
  p_code text, p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor text;
  v_email text;
  v_name text;
  v_g_role text;
  v_g_job text;
  v_del_google boolean := false;
  v_del_acct boolean := false;
  v_killed_sessions int := 0;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor <> 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  v_name := btrim(coalesce(p_name, ''));
  if v_email <> '' then
    select role, job_number into v_g_role, v_g_job
      from public.tim_google_users where lower(email) = v_email;
    if found then
      if v_g_role <> 'Doctor' then
        return jsonb_build_object('ok', false, 'error', 'not_a_doctor');
      end if;
      delete from public.tim_google_users where lower(email) = v_email;
      v_del_google := true;
    end if;
  end if;
  if v_name <> '' then
    delete from public.tim_doctor_accounts where name = v_name;
    v_del_acct := found;
  end if;
  if not v_del_acct and v_email <> '' then
    delete from public.tim_doctor_accounts where lower(coalesce(email, '')) = v_email;
    v_del_acct := found;
  end if;
  -- FIX4: a deleted doctor's minted session tokens die NOW, not at
  -- their 12-hour expiry. Sessions are keyed by job number, so the
  -- google row's job number (captured before its delete) is the key;
  -- a §67-only doctor holds no session token, so nothing to kill.
  if v_g_job is not null and btrim(coalesce(v_g_job, '')) <> '' then
    delete from public.tim_doctor_sessions s
     where regexp_replace(coalesce(s.job_number, ''), '[\s-]', '', 'g')
         = regexp_replace(btrim(v_g_job), '[\s-]', '', 'g');
    get diagnostics v_killed_sessions = row_count;
  end if;
  return jsonb_build_object('ok', true,
    'deleted_google', v_del_google, 'deleted_account', v_del_acct,
    'killed_sessions', v_killed_sessions);
end;
$$;
grant execute on function public.tim_admin_delete_doctor_all(text, text, text) to anon, authenticated;

-- ---- §11: NEW — roster scoped to the calling doctor's own groups ----
-- Resolves the doctor from (in order) a live session token, a §67
-- account code, or a Google personal code; groups come from his
-- google row (prac_group / theo_groups) or, for §67, his account
-- row. Practical groups filter group_no directly; theory A returns
-- girls (gender 'F') in groups 1-9, B returns boys ('M') in 10-19.
-- A shared Doctor role code with no bound identity returns
-- 'unbound' and NO rows. Returns the same [group, name, id,
-- gender] tuples as tim_get_roster94, ordered by group/name.
create or replace function public.tim_get_roster_for_doctor(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_h text;
  v_prac text := '';
  v_theo text := '';
  v_found boolean := false;
  v_prac_list int[];
  v_theo_list text[];
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_h := public.tim_hash_code(trim(p_code));
  -- (1) live session token -> google row by job number.
  begin
    select g.prac_group, g.theo_groups into v_prac, v_theo
      from public.tim_doctor_sessions s
      join public.tim_google_users g
        on regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g')
         = regexp_replace(coalesce(s.job_number, ''), '[\s-]', '', 'g')
       and g.role = 'Doctor'
       and g.active is distinct from false
     where s.token_hash = v_h and s.expires_at > now()
     limit 1;
    if found then v_found := true; end if;
  exception when others then v_found := false; end;
  -- (2) §67 account code -> account groups, else google row by name.
  if not v_found then
    begin
      select a.prac_group, a.theo_groups into v_prac, v_theo
        from public.tim_doctor_accounts a
       where a.active and a.code_hash is not null and a.code_hash = v_h
       limit 1;
      if found then
        v_found := true;
        if (v_prac is null or btrim(v_prac) = '') and (v_theo is null or btrim(v_theo) = '') then
          select g.prac_group, g.theo_groups into v_prac, v_theo
            from public.tim_google_users g
           where g.role = 'Doctor'
             and lower(btrim(coalesce(g.name, ''))) = (
               select lower(btrim(a2.name)) from public.tim_doctor_accounts a2
                where a2.active and a2.code_hash is not null and a2.code_hash = v_h limit 1)
           limit 1;
        end if;
      end if;
    exception when others then v_found := false; end;
  end if;
  -- (3) Google personal code -> google row.
  if not v_found then
    begin
      select g.prac_group, g.theo_groups into v_prac, v_theo
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and g.personal_code_hash = v_h
       limit 1;
      if found then v_found := true; end if;
    exception when others then v_found := false; end;
  end if;
  if not v_found then
    return jsonb_build_object('ok', false, 'error', 'unbound');
  end if;
  select array_agg(x::int) into v_prac_list
    from (select distinct trim(v) as v from unnest(string_to_array(coalesce(v_prac, ''), ',')) as v
           where trim(v) ~ '^[0-9]+$') s(x);
  select array_agg(upper(trim(v))) into v_theo_list
    from (select distinct trim(v) as v from unnest(string_to_array(coalesce(v_theo, ''), ',')) as v
           where upper(trim(v)) in ('A', 'B')) s(v);
  if (v_prac_list is null or coalesce(array_length(v_prac_list, 1), 0) = 0)
     and (v_theo_list is null or coalesce(array_length(v_theo_list, 1), 0) = 0) then
    return jsonb_build_object('ok', false, 'error', 'no_groups');
  end if;
  select coalesce(
           jsonb_agg(jsonb_build_array(r.group_no, r.full_name, r.university_id, r.gender)
                     order by r.group_no, r.full_name),
           '[]'::jsonb)
    into v_items
    from public.tim_roster94 r
   where (v_prac_list is not null and r.group_no = any (v_prac_list))
      or (v_theo_list is not null and 'A' = any (v_theo_list)
          and r.group_no between 1 and 9 and r.gender = 'F')
      or (v_theo_list is not null and 'B' = any (v_theo_list)
          and r.group_no between 10 and 19 and r.gender = 'M');
  return v_items;
end;
$$;
grant execute on function public.tim_get_roster_for_doctor(text) to anon, authenticated;

-- ---- §12: code-role resolvers accept a doctor's personal code -----
-- tim_code_role94 / tim_fx1_any_code_role gate the read paths
-- (roster, schedule, lecture list). A Google doctor's personal
-- code must prove a code holder there too — otherwise a code-only
-- doctor login could bind but not read. Verbatim copies of the
-- live definitions (tim_doctor_job_session.sql §2/§3) plus ONE
-- branch each; the session-token branch is preserved.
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
  if exists (
    select 1
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = public.tim_hash_code(trim(p_code))
  ) then
    return 'doctor_account';
  end if;
  if public.tim_doctor_session_valid(p_code) then
    return 'doctor_account';
  end if;
  -- FIX4: a Google/job-number doctor's personal code.
  if exists (
    select 1
      from public.tim_google_users g
     where g.role = 'Doctor'
       and g.active is distinct from false
       and g.personal_code_hash is not null
       and g.personal_code_hash = public.tim_hash_code(trim(p_code))
  ) then
    return 'doctor_account';
  end if;
  return null;
end;
$$;
grant execute on function public.tim_code_role94(text) to anon, authenticated;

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
  if public.tim_doctor_session_valid(p_code) then
    return 'Doctor';
  end if;
  -- FIX4: a Google/job-number doctor's personal code.
  begin
    if exists (select 1 from public.tim_google_users g
                where g.role = 'Doctor'
                  and g.active is distinct from false
                  and g.personal_code_hash is not null
                  and g.personal_code_hash = public.tim_hash_code(btrim(p_code))) then
      return 'Doctor';
    end if;
  exception when others then
    return null;
  end;
  return null;
end;
$$;
grant execute on function public.tim_fx1_any_code_role(text) to anon, authenticated;

-- ---- §13: tim_fx1_resolve_actor — session branch restored + personal code
-- WHY THIS EXISTS: tim_upload_identity.sql redefines this function
-- WITHOUT the session-token branch that tim_doctor_job_session.sql
-- added, so whichever of the two files ran last decides whether a
-- session-token upload/save works at all — the run-order fragility
-- the doctor audit warned about. This definition is the
-- job-session version VERBATIM, plus ONE personal-code branch, and
-- this file runs LAST, so after Fix 4 the session-token and
-- personal-code credentials resolve here no matter what ran before.
-- (Uploads/saves themselves are unchanged; only the credential
-- resolution is completed.)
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
  v_pc_name text;
  v_pc_subject text;
  v_pc_email text;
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
  -- FIX4: a Google/job-number doctor's personal code binds him
  -- the same way (his google row proves name/subject/email, which
  -- drive the group lookup below).
  if v_role is null then
    begin
      select g.name, g.subject, g.email
        into v_pc_name, v_pc_subject, v_pc_email
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and g.personal_code_hash = public.tim_hash_code(btrim(p_code))
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_pc_name;
        v_acct_subjects := case when nullif(btrim(coalesce(v_pc_subject, '')), '') is not null
                                then jsonb_build_array(btrim(v_pc_subject)) else '[]'::jsonb end;
        v_email := lower(btrim(v_pc_email));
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
grant execute on function public.tim_fx1_resolve_actor(text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_doctor_login',
                   'tim_doctor_change_own_code',
                   'tim_admin_list_doctors',
                   'tim_admin_set_doctor',
                   'tim_admin_set_doctor_groups',
                   'tim_list_doctor_cards',
                   'tim_doctor_validate_personal_code',
                   'tim_doctor_set_personal_code',
                   'tim_delete_lecture_file',
                   'tim_admin_delete_doctor_all',
                   'tim_get_roster_for_doctor',
                   'tim_code_role94',
                   'tim_fx1_any_code_role',
                   'tim_fx1_resolve_actor')
 order by proname;
