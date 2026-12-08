-- =====================================================================
-- Trust in Med — FIX 1 (2026-12-08): uploads + uploader linkage +
-- cloud honesty. NEW FILE — run ONCE, in the Supabase SQL Editor.
--
-- WHAT THIS FILE DOES (audit gaps U1–U15, C2, C4):
--   * Records WHO uploaded what, server-side, on every upload path:
--     lectures (tim_lecture_files), attendance sheets
--     (tim_attendance_sheets), exam results (tim_student_results +
--     tim_results_uploads), schedules (tim_published_schedule),
--     doctor plans (tim_doctor_plans) and vault files
--     (tim_vault_files): uploaded_by_*/saved_by_*/published_by_*
--     (role + name + email + job number).
--   * The identity is NEVER a client-sent name. The server resolves
--     it from (in order): a bound §67 doctor account (private code),
--     a §69 card claim, an active tim_google_users row matched by
--     the session's Google email hint (p_actor_email — a HINT only;
--     the name/role/job come from the DB row, never the client), or
--     the role label the code proved. A Representative holding the
--     Admin code is therefore recorded as 'Representative' (with his
--     Google-row name/email when resolvable) instead of 'Admin'.
--     When nothing resolves, the name stays NULL — never a generic
--     label such as 'المندوب' posed as a name.
--   * Server-side scope: a bound doctor's lecture upload now checks
--     SUBJECT (doctor_subject_not_allowed) and TARGET GROUP
--     (doctor_group_not_allowed) against his account, like
--     attendance already did for subjects; attendance save checks
--     the specific group too. A generic Doctor ROLE code may no
--     longer upload lectures at all once any active doctor account
--     exists (doctor_card_required — the §70 attendance/plans rule,
--     extended to uploads); he must use his private account code
--     or a card.
--   * Vault uploads move behind a code-gated SECURITY DEFINER RPC
--     (tim_upload_vault_file, Super Admin code only); direct
--     Storage/table writes are no longer the path.
--   * The audit log gets a cloud home (tim_audit_log +
--     tim_log_audit); workspace sync gets a code-gated read RPC
--     (tim_workspace_load) to pair with tim_workspace_save.
--
-- RESIDUAL RISK, STATED HONESTLY: p_actor_email is a client-sent
-- hint. The server only ever trusts it to LOOK UP an existing
-- active tim_google_users row — the stored name/role/job come from
-- that row. A holder of a shared role code could still present
-- ANOTHER registered email and be recorded under that registered
-- identity. That is strictly more honest than today's 'Admin' for
-- everyone, and the code used is itself recorded in the audit log,
-- but it is not cryptographic proof of personhood. Full proof
-- needs per-person codes or a JWT-bound identity — out of scope
-- for this fix, which must not change role gates or access codes.
--
-- RUN ORDER — run this file LAST, after ALL of:
--   tim_lecture_files.sql, tim_doctor_accounts67.sql,
--   tim_lecture_division90.sql, tim_library83.sql,
--   tim_privacy94.sql, tim_published_schedule.sql,
--   tim_published_schedule_scoped.sql, tim_attendance.sql,
--   tim_attendance_control66.sql, tim_card_rule_fix75.sql,
--   tim_doctor_cards69.sql, tim_doctor_plans.sql,
--   tim_results_hardening.sql, tim_admin_write_rpc.sql
-- (per the task's verified live record, tim_admin_write_rpc.sql
-- ran 2026-12-08 23:31, tim_published_schedule_scoped.sql ran
-- 2026-12-08 01:14, tim_grants_rerun.sql /
-- tim_doctor_jobnum_only.sql / tim_code_login_link.sql also ran).
-- This file REDEFINES tim_upload_lecture_file, tim_save_attendance,
-- tim_save_results, tim_publish_schedule, tim_publish_schedule_scope,
-- tim_publish_doctor_plans, tim_workspace_save, tim_list_lecture_files
-- (code-gated §94 form), tim_get_lecture_file (code-gated §94 form)
-- and tim_get_published_scopes — so NEVER re-run any of the files
-- above afterwards, or the FIX-1 gates silently drop (same hazard
-- as deploy.sql C17). Put later changes in a NEW file.
-- Idempotent: CREATE OR REPLACE + ADD COLUMN IF NOT EXISTS +
-- DROP FUNCTION IF EXISTS (exact signatures only) throughout.
-- FIX 2026-12-09: §1 no longer assumes tim_results_uploads (or
-- any other table) exists — the first live run failed with
-- 42P01 because tim_results_hardening.sql never ran, so that
-- table was absent. §1 now creates tim_results_uploads when
-- absent (hardening definition) and guards every other ALTER
-- with an existence check; re-running this file is safe.
-- No data is deleted; pre-existing rows keep NULL uploader fields.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) Shared helpers (FIX1 namespace: tim_fx1_*)
-- ---------------------------------------------------------------------

-- Split a stored group list ("5,6" / "A,B" / "5") into a text array.
create or replace function public.tim_fx1_parse_list(p_val text)
returns text[]
language sql immutable
as $$
  select coalesce(
    (select array_agg(btrim(x)) from unnest(string_to_array(coalesce(p_val, ''), ',')) as x
      where btrim(x) <> ''),
    '{}'::text[]);
$$;

-- Normalise one group key for comparison: digits lose leading zeros
-- ('05' -> '5'), 'A'/'B' stay. Returns null for anything else.
create or replace function public.tim_fx1_norm_group(p_val text)
returns text
language sql immutable
as $$
  select case
    when p_val is null then null
    when btrim(p_val) ~ '^[0-9]+$' then ltrim(btrim(p_val), '0')
    when upper(btrim(p_val)) in ('A', 'B') then upper(btrim(p_val))
    else null
  end;
$$;

-- Turn a stored target-group LABEL into a comparable key:
--   'Practical Group 05' -> '5' | 'Group A – البنات' -> 'A' |
--   'Group B – العيال' -> 'B' | 'All' -> 'ALL' |
--   '5' -> '5' | 'A'/'B' -> itself | anything else -> null.
create or replace function public.tim_fx1_target_key(p_target text)
returns text
-- FIX1-HARNESS: was `language sql` but the body is PL/pgSQL (DECLARE/
-- BEGIN/IF). As `language sql` the file fails to run at all
-- ("syntax error at or near text") and every function after it is
-- never created. Changed to plpgsql; still immutable/deterministic.
language plpgsql immutable
as $$
declare
  v text := btrim(coalesce(p_target, ''));
  m text[];
begin
  if v = '' then return null; end if;
  if lower(v) = 'all' then return 'ALL'; end if;
  m := regexp_match(v, '(?i)practical group\s*0*([0-9]+)');
  if m is not null then return public.tim_fx1_norm_group(m[1]); end if;
  if v ilike 'group a%' then return 'A'; end if;
  if v ilike 'group b%' then return 'B'; end if;
  return public.tim_fx1_norm_group(v);
end;
$$;

-- Any valid code -> its proven role, or null. Role codes via
-- tim_validate_code; a bound doctor's private account code via its
-- hash (same lookup as §67/§70). Student codes are roles too.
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
  return null;
end;
$$;

-- Resolve the ACTOR behind a call, server-side.
--   p_code: the proven access code (role code or bound doctor code).
--   p_actor_email: a client-sent HINT (the session's Google email).
-- Returns jsonb:
--   {ok, role, record_role, name, email, job_number,
--    bound, bound_name, bound_subjects, bound_division,
--    prac_groups [text array as jsonb], theo_groups [jsonb]}
--   role: the role the CODE proved ('Doctor'|'Admin'|'Super Admin').
--   record_role: the role to STORE — the Google row's role when a
--     row matched (so a Representative on the Admin code is stored
--     as 'Representative'), else the code's role. A Google row is
--     NEVER allowed to upgrade the stored role to 'Super Admin'
--     unless the code itself proved Super Admin.
--   name/email/job_number: from the bound account / Google row, or
--     null when nothing resolved. NEVER a client-sent string.
--   prac_groups/theo_groups: the actor's assigned groups when a
--     Google row matched (by email first, else by bound-account
--     name for a bound doctor); empty arrays when unknown.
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

-- Is the actor's specific group inside his assigned set?
-- p_groups: jsonb array of normalised keys. Empty/unknown set ->
-- legacy behaviour (allowed) — the owner has not recorded an
-- assignment for this doctor yet; that is called out in the
-- report, not silently refused. 'ALL' is never inside a set.
create or replace function public.tim_fx1_group_allowed(
  p_groups jsonb,
  p_target_key text
)
returns boolean
language sql immutable
as $$
  select case
    when p_target_key is null then true
    when p_target_key = 'ALL' then false
    when p_groups is null or jsonb_typeof(p_groups) <> 'array'
         or jsonb_array_length(p_groups) = 0 then true
    else (p_groups @> to_jsonb(p_target_key))
  end;
$$;

-- ---------------------------------------------------------------------
-- 1) Uploader-identity columns (ADD COLUMN IF NOT EXISTS throughout)
-- ---------------------------------------------------------------------
-- FIX 2026-12-09: the owner's first run of this file FAILED here
-- with "ERROR: 42P01: relation public.tim_results_uploads does not
-- exist". ADD COLUMN IF NOT EXISTS does NOT guard a MISSING TABLE
-- — ALTER TABLE on an absent table is a hard error that aborts the
-- whole file. Every ALTER below is therefore existence-guarded
-- (to_regclass), and tim_results_uploads — the audit table this
-- file's tim_save_results inserts into (§5) — is CREATED first
-- with tim_results_hardening.sql's exact definition when absent
-- (that file never ran live, so the table does not exist there).
-- If the hardening file ran, CREATE TABLE IF NOT EXISTS is a
-- no-op and only the two new columns are added; if it runs later,
-- it is a no-op too. The other five tables are owned by earlier
-- files (deploy.sql #1–#11); a missing one is skipped with a
-- NOTICE instead of aborting the file — the RPCs that need it
-- fail closed at call time, as before.
do $$
begin
  if to_regclass('public.tim_lecture_files') is not null then
    alter table public.tim_lecture_files
      add column if not exists uploaded_by_name text,
      add column if not exists uploaded_by_email text,
      add column if not exists uploaded_by_job_number text;
  else
    raise notice 'tim_upload_identity: tim_lecture_files absent — uploader columns skipped';
  end if;

  if to_regclass('public.tim_student_results') is not null then
    alter table public.tim_student_results
      add column if not exists uploaded_by_role text,
      add column if not exists uploaded_by_name text,
      add column if not exists uploaded_by_email text;
  else
    raise notice 'tim_upload_identity: tim_student_results absent — uploader columns skipped';
  end if;

  -- Audit table for results uploads: create when absent (exact
  -- tim_results_hardening.sql definition), then add the identity
  -- columns. RPC-only by design: RLS on, no policies.
  create table if not exists public.tim_results_uploads (
    id bigserial primary key,
    uploaded_by_role text not null,
    exam_name text,
    rows_saved int not null default 0,
    rows_skipped int not null default 0,
    uploaded_at timestamptz not null default now()
  );
  alter table public.tim_results_uploads enable row level security;
  alter table public.tim_results_uploads
    add column if not exists uploaded_by_name text,
    add column if not exists uploaded_by_email text;

  if to_regclass('public.tim_attendance_sheets') is not null then
    alter table public.tim_attendance_sheets
      add column if not exists saved_by_name text,
      add column if not exists saved_by_email text;
  else
    raise notice 'tim_upload_identity: tim_attendance_sheets absent — saver columns skipped';
  end if;

  if to_regclass('public.tim_published_schedule') is not null then
    alter table public.tim_published_schedule
      add column if not exists published_by_name text,
      add column if not exists published_by_email text;
  else
    raise notice 'tim_upload_identity: tim_published_schedule absent — publisher columns skipped';
  end if;

  if to_regclass('public.tim_doctor_plans') is not null then
    alter table public.tim_doctor_plans
      add column if not exists published_by_role text,
      add column if not exists published_by_name text,
      add column if not exists published_by_email text;
  else
    raise notice 'tim_upload_identity: tim_doctor_plans absent — publisher columns skipped';
  end if;
end $$;

-- Vault table: create it here (with the identity columns) if the
-- §16-era creation never ran; otherwise just add the columns.
do $$
begin
  create table if not exists public.tim_vault_files (
    id text primary key,
    title text not null,
    file_name text not null,
    subject text not null,
    category text not null,
    lec_num text,
    doctor text,
    author text,
    batch text not null,
    description text,
    high_yield boolean default false,
    size_bytes bigint default 0,
    version int default 1,
    storage_path text,
    public_url text,
    uploaded_at timestamptz default now()
  );
  alter table public.tim_vault_files
    add column if not exists uploaded_by_role text,
    add column if not exists uploaded_by_name text,
    add column if not exists uploaded_by_email text,
    add column if not exists uploaded_by_job_number text,
    add column if not exists data_base64 text;
  alter table public.tim_vault_files enable row level security;
  -- Intentionally NO policies: RPC-only by design (SECURITY
  -- DEFINER functions below), like tim_student_results.
exception when others then
  raise notice 'tim_vault_files setup skipped: %', sqlerrm;
end $$;

-- ---------------------------------------------------------------------
-- 2) Audit log cloud home (U15): tim_audit_log + tim_log_audit
-- ---------------------------------------------------------------------
create table if not exists public.tim_audit_log (
  id bigserial primary key,
  action text not null,
  details text,
  actor_role text,
  actor_name text,
  actor_email text,
  created_at timestamptz not null default now()
);
alter table public.tim_audit_log enable row level security;
-- No policies: RPC-only by design.

-- Any proven session may append one audit entry; the server stamps
-- role + name/email from the resolved actor. Best-effort by design:
-- callers must never block on this call.
create or replace function public.tim_log_audit(
  p_code text,
  p_action text,
  p_details text,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
begin
  if p_action is null or length(btrim(p_action)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'action_required');
  end if;
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values (btrim(p_action), nullif(btrim(coalesce(p_details, '')), ''),
          v_actor ->> 'record_role', v_actor ->> 'name', v_actor ->> 'email');
  -- Retention: keep 180 days; failure here must never fail the log.
  begin
    delete from public.tim_audit_log
     where created_at < now() - interval '180 days';
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_log_audit(text, text, text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) Lectures (U1/U3/U4/U5/U8): upload + code-gated list/get
--    The canonical upload gains p_actor_email as a 13th parameter
--    WITH a default (null), so existing 12-key callers keep working
--    and 13-key callers carry the actor hint. The old 12-parameter
--    canonical MUST be dropped first — otherwise a 12-argument call
--    would match two functions and fail as ambiguous (§90 pattern).
--    The 10-parameter wrapper is dropped and recreated the same way.
--    The §94 list/get are redefined in their CODE-GATED forms only
--    (never the no-code forms — re-running the §83/§90 files after
--    this one would silently drop the §94 gate; see deploy.sql).
-- ---------------------------------------------------------------------
drop function if exists public.tim_upload_lecture_file(
  text, text, text, text, text, text, text, text, text, text, text, text);
drop function if exists public.tim_upload_lecture_file(
  text, text, text, text, text, text, text, text, text, text);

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
  p_data_base64 text,
  p_division    text,
  p_target_group text,
  p_actor_email text default null  -- FIX1: Google-email HINT only; identity is resolved server-side
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_role text;
  v_bound boolean := false;
  v_acct_name text;
  v_acct_subjects jsonb := '[]'::jsonb;
  v_acct_division text := 'both';
  v_bytes bytea;
  v_size int;
  v_id uuid;
  v_div text;
  v_target_group text;
  v_target_key text;
  v_record_role text;
  v_up_name text;
  v_up_email text;
  v_up_job text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to upload');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  -- §90 division normalisation (unchanged).
  v_div := case
    when lower(trim(coalesce(p_division, ''))) in
      ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
    when lower(trim(coalesce(p_division, ''))) in
      ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
    else null
  end;
  v_target_group := nullif(trim(coalesce(p_target_group, '')), '');
  v_target_key := public.tim_fx1_target_key(v_target_group);

  -- FIX1 actor resolution (role + bound account + Google row).
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;
  v_role := v_actor ->> 'role';
  v_bound := coalesce((v_actor ->> 'bound')::boolean, false);
  v_acct_name := v_actor ->> 'bound_name';
  v_acct_subjects := coalesce(v_actor -> 'bound_subjects', '[]'::jsonb);
  v_acct_division := coalesce(v_actor ->> 'bound_division', 'both');
  v_record_role := v_actor ->> 'record_role';
  v_up_name := v_actor ->> 'name';
  v_up_email := v_actor ->> 'email';
  v_up_job := v_actor ->> 'job_number';
  if v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;

  -- FIX1 (U1/U5 — the §70 card rule, extended to uploads): a
  -- generic Doctor ROLE code may no longer upload once any active
  -- doctor account exists. He must use his private account code
  -- (bound) or a card — an unbound doctor can no longer publish
  -- as any doctor/subject/group. Zero active accounts preserves
  -- the legacy bootstrap behaviour.
  if v_role = 'Doctor' and not v_bound then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
  end if;

  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;

  -- §67 provenance (unchanged): a bound doctor's file is stored
  -- under HIS account name, whatever p_doctor the client claimed.
  if v_bound then
    p_doctor := v_acct_name;
  end if;

  -- FIX1 (U1/U8 — bound-doctor scope, now subject + group):
  -- §90 kept §67's "no subject refusal on uploads"; this file
  -- supersedes that decision at the owner's FIX-1 instruction —
  -- a bound doctor may only file his own subjects, his own
  -- division, and his own assigned groups. (Admin / Super Admin
  -- callers skip every bound check, as before.)
  if v_bound then
    if nullif(trim(coalesce(p_subject, '')), '') is not null then
      if v_acct_subjects is null
         or jsonb_typeof(v_acct_subjects) <> 'array'
         or not (v_acct_subjects @> jsonb_build_array(trim(p_subject))) then
        return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
      end if;
    end if;
    if v_div is not null
       and v_acct_division in ('prac', 'theo')
       and v_acct_division <> v_div then
      return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
    end if;
    -- Group: 'All' is never an assigned group; an unparseable
    -- target cannot be proven inside the assignment; a specific
    -- group outside the recorded set is refused. When the
    -- account has NO groups recorded at all, the check passes
    -- (legacy) — see tim_fx1_group_allowed.
    if v_target_group is not null then
      -- An unparseable target label cannot be proven inside the
      -- assignment, so a bound doctor's upload with one is refused.
      if v_target_key is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
      if not public.tim_fx1_group_allowed(
          case when v_div = 'prac' then v_actor -> 'prac_groups'
               when v_div = 'theo' then v_actor -> 'theo_groups'
               else coalesce(v_actor -> 'prac_groups', '[]'::jsonb)
                    || coalesce(v_actor -> 'theo_groups', '[]'::jsonb)
          end,
          v_target_key) then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
    end if;
  end if;

  -- NOTE on p_doctor for Admin / Super Admin / Representative
  -- callers: doctor_name stays the AUTHOR the admin filed (an
  -- admin legitimately files another doctor's lecture). The
  -- UPLOADER is recorded separately in uploaded_by_* below and
  -- is never a client-sent doctor name.
  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role,
     division, target_group,
     uploaded_by_name, uploaded_by_email, uploaded_by_job_number)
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
     v_record_role,
     v_div,
     v_target_group,
     v_up_name, v_up_email, v_up_job)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size,
    'uploaded_by_role', v_record_role, 'uploaded_by_name', v_up_name,
    'uploaded_by_email', v_up_email, 'uploaded_by_job_number', v_up_job,
    'division', v_div, 'target_group', v_target_group);
end;
$$;

-- Legacy 10-parameter wrapper (unchanged contract: unstated
-- division/target, no actor hint — identity falls back to the
-- code's role label).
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
begin
  return public.tim_upload_lecture_file(
    p_code, p_subject, p_title, p_doctor, p_batch, p_target_date,
    p_start_time, p_file_name, p_mime, p_data_base64, null, null, null);
end;
$$;

-- §94 code-gated list/get, byte-identical to tim_privacy94.sql
-- except the uploader fields are APPENDED (U4). The no-code
-- signatures are NOT recreated here.
create or replace function public.tim_list_lecture_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  if public.tim_code_role94(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               -- FIX1 (U4): uploader identity rides the list.
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

create or replace function public.tim_get_lecture_file(
  p_code text,
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  f public.tim_lecture_files%rowtype;
begin
  if public.tim_code_role94(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64,
    'division',    f.division,
    'target_group', f.target_group,
    -- FIX1 (U4): uploader identity rides the single-file fetch.
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email,
    'uploaded_by_job_number', f.uploaded_by_job_number
  );
end;
$$;

grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_lecture_files(text) to anon, authenticated;
grant execute on function public.tim_get_lecture_file(text, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) Attendance (U7/U8): tim_save_attendance — the §70/§75 canonical
--    definition, verbatim, plus FIX1 blocks marked inline. Same
--    6-argument signature (CREATE OR REPLACE, no drop): the actor
--    email rides inside p_payload as 'actorEmail' (a HINT, stripped
--    before storage — the doctorClaim pattern), so no overload is
--    created and old clients keep working.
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
  v_doc_ok boolean;
  v_acct_name     text;
  v_acct_subjects jsonb;
  v_acct_division text;
  v_bound         boolean := false;
  v_claim_name text;
  v_claim      boolean := false;
  -- FIX1 BEGIN (identity declarations)
  v_actor jsonb;
  v_actor_email text;
  v_up_name text;
  v_up_email text;
  v_grp_key text;
  -- FIX1 END
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to save attendance');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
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
  if v_role = 'Doctor' and not v_bound then
    v_claim_name := nullif(trim(coalesce(p_payload ->> 'doctorClaim', '')), '');
    if v_claim_name is not null then
      begin
        select a.name, a.subjects, a.division
          into v_acct_name, v_acct_subjects, v_acct_division
          from public.tim_doctor_accounts a
         where a.active and a.name = v_claim_name;
      exception when others then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_not_found');
      end;
      if not found then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_not_found');
      end if;
      v_claim := true;
      v_bound := true;
    end if;
  end if;
  if v_role = 'Doctor' and not v_bound then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
  end if;
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to save attendance');
  end if;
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
    -- FIX1 BEGIN (U8 — specific-group check): the account's
    -- assigned practical groups / theo letters come from the
    -- actor resolution below (Google row by email hint, else by
    -- account name). No groups recorded = legacy behaviour.
    v_actor_email := nullif(trim(coalesce(p_payload ->> 'actorEmail', '')), '');
    v_actor := public.tim_fx1_resolve_actor(p_code, v_actor_email);
    v_grp_key := public.tim_fx1_norm_group(trim(p_grp));
    if p_kind = 'prac' then
      if not public.tim_fx1_group_allowed(v_actor -> 'prac_groups', v_grp_key) then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
    else
      if not public.tim_fx1_group_allowed(v_actor -> 'theo_groups', v_grp_key) then
        return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
      end if;
    end if;
    -- FIX1 END
  end if;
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
  -- FIX1 BEGIN (U7 — server-stamped identity): resolve the actor
  -- for every caller, not only bound doctors. For a bound doctor
  -- v_actor was already resolved in the scope block above; for a
  -- role-code caller resolve it here. The name/email come from
  -- the DB row, never from the payload.
  if v_actor is null then
    v_actor_email := nullif(trim(coalesce(p_payload ->> 'actorEmail', '')), '');
    v_actor := public.tim_fx1_resolve_actor(p_code, v_actor_email);
  end if;
  v_up_name := v_actor ->> 'name';
  v_up_email := v_actor ->> 'email';
  -- FIX1 END
  v_payload := p_payload
    || jsonb_build_object('savedBy', v_role, 'savedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  if v_bound then
    v_payload := jsonb_set(v_payload, '{savedBy}', to_jsonb(v_acct_name));
  end if;
  -- FIX1 BEGIN (U7): stamp name/email into the payload too, so
  -- every existing reader (which returns the payload) surfaces
  -- them with no read-path change.
  if v_up_name is not null then
    v_payload := jsonb_set(v_payload, '{savedByName}', to_jsonb(v_up_name));
  end if;
  if v_up_email is not null then
    v_payload := jsonb_set(v_payload, '{savedByEmail}', to_jsonb(v_up_email));
  end if;
  -- FIX1 END
  v_payload := v_payload - 'doctorClaim';
  v_payload := v_payload - 'actorEmail';  -- FIX1: the hint is a credential, never data
  insert into public.tim_attendance_sheets
    (subject, kind, grp, lecture_key, session_date, payload, saved_by_role, updated_at,
     saved_by_name, saved_by_email)
  values
    (trim(p_subject), p_kind, trim(p_grp), trim(p_lecture_key), v_date, v_payload, v_role, now(),
     case when v_bound then v_acct_name else v_up_name end, v_up_email)
  on conflict (subject, kind, grp, lecture_key, session_date)
  do update set payload = excluded.payload,
                saved_by_role = excluded.saved_by_role,
                saved_by_name = excluded.saved_by_name,
                saved_by_email = excluded.saved_by_email,
                updated_at = now();
  return jsonb_build_object('ok', true, 'saved_by_role', v_role,
    'saved_by_name', case when v_bound then v_acct_name else v_up_name end,
    'saved_by_email', v_up_email, 'session_date', v_date);
end;
$$;

grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) Exam results (U10): tim_save_results — the hardening version,
--    verbatim, plus FIX1 identity. The old 2-argument signature is
--    dropped first and recreated with a defaulted p_actor_email, so
--    existing 2-key callers keep working. Includes the explicit
--    GRANT for tim_save_results that the hardening file lacks (C9).
--    tim_get_my_results is untouched: it returns setof
--    tim_student_results, so the new columns flow automatically.
-- ---------------------------------------------------------------------
drop function if exists public.tim_save_results(text, jsonb);

create or replace function public.tim_save_results(
  p_code text,
  p_rows jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_saved int := 0;
  v_skipped int := 0;
  v_row jsonb;
  v_reg text;
  v_exam text;
  -- FIX1 BEGIN (identity declarations)
  v_actor jsonb;
  v_up_name text;
  v_up_email text;
  -- FIX1 END
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'rows_required');
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows');
  end if;
  -- FIX1 BEGIN (U10): resolve the uploader once per call. A
  -- Representative holding the Admin code is recorded as
  -- 'Representative' with his Google-row name/email.
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_up_name := v_actor ->> 'name';
  v_up_email := v_actor ->> 'email';
  -- FIX1 END
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    v_exam := btrim(coalesce(v_row ->> 'exam_name', ''));
    if v_reg = '' or not exists (select 1 from public.tim_students s where s.reg_id = v_reg) then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.tim_student_results
      (reg_id, exam_name, subject, result, score, uploaded_at,
       uploaded_by_role, uploaded_by_name, uploaded_by_email)
    values (
      v_reg, v_exam,
      coalesce(btrim(v_row ->> 'subject'), ''),
      btrim(v_row ->> 'result'),
      case when (v_row ->> 'score') is null or btrim(v_row ->> 'score') = '' then null
           else (v_row ->> 'score')::numeric end,
      now(),
      v_actor ->> 'record_role', v_up_name, v_up_email
    )
    on conflict (reg_id, exam_name, subject) do update
      set result = excluded.result,
          score = excluded.score,
          uploaded_at = now(),
          uploaded_by_role = excluded.uploaded_by_role,
          uploaded_by_name = excluded.uploaded_by_name,
          uploaded_by_email = excluded.uploaded_by_email;
    v_saved := v_saved + 1;
  end loop;
  insert into public.tim_results_uploads
    (uploaded_by_role, uploaded_by_name, uploaded_by_email, exam_name, rows_saved, rows_skipped)
  values (v_actor ->> 'record_role', v_up_name, v_up_email, nullif(v_exam, ''), v_saved, v_skipped);
  return jsonb_build_object('ok', true, 'saved', v_saved, 'skipped', v_skipped,
    'uploaded_by_role', v_actor ->> 'record_role',
    'uploaded_by_name', v_up_name, 'uploaded_by_email', v_up_email);
end;
$$;
-- C9: the hardening file grants only tim_get_my_results; the save
-- grant lives in Stage 1 alone. Grant it here too so a later
-- re-run of this file never silently drops the save path.
grant execute on function public.tim_save_results(text, jsonb, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 6) Schedules (U11/C4): publish RPCs record the publisher; the
--    scopes read-back returns publisher info per scope.
--    tim_get_published_schedule(p_code) is DELIBERATELY untouched:
--    its contract is "return the raw payload", and wrapping it
--    would break every merge caller. Publisher info for the
--    'official' row rides tim_get_published_scopes (id 'official'
--    is included in its publishers map).
-- ---------------------------------------------------------------------
drop function if exists public.tim_publish_schedule(text, jsonb);

create or replace function public.tim_publish_schedule(
  p_code    text,
  p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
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
  v_now timestamptz := now();
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  -- FIX1 (U11): resolve the publisher (Representative on the Admin
  -- code is stored as 'Representative' + name/email).
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values ('official', p_payload, v_actor ->> 'record_role', v_now,
    v_actor ->> 'name', v_actor ->> 'email')
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'updated_at', v_now,
    'published_by', v_actor ->> 'record_role',
    'published_by_name', v_actor ->> 'name',
    'published_by_email', v_actor ->> 'email');
end;
$$;
grant execute on function public.tim_publish_schedule(text, jsonb, text) to anon, authenticated;

drop function if exists public.tim_publish_schedule_scope(text, text, jsonb);

create or replace function public.tim_publish_schedule_scope(
  p_code    text,
  p_scope   text,
  p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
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
  v_now timestamptz := now();
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  if (p_payload ->> 'scope') <> p_scope then
    return jsonb_build_object('ok', false, 'error', 'payload scope does not match the requested scope');
  end if;
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
  if v_kind = 'prac' then
    v_prac := p_payload -> 'prac';
    if v_prac is null or jsonb_typeof(v_prac) <> 'array' or jsonb_array_length(v_prac) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must carry exactly one group');
    end if;
    if (v_prac -> 0 ->> 'id') <> v_group then
      return jsonb_build_object('ok', false, 'error', 'prac group does not match the scope');
    end if;
    if p_payload -> 'theo' is not null and p_payload -> 'theo' <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must not carry theo data');
    end if;
  else
    v_theo := p_payload -> 'theo';
    if v_theo is null or jsonb_typeof(v_theo) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry its group');
    end if;
    if (select count(*) from jsonb_object_keys(v_theo)) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry exactly one group');
    end if;
    if not (v_theo ? v_group) then
      return jsonb_build_object('ok', false, 'error', 'theo group does not match the scope');
    end if;
    if p_payload -> 'prac' is not null and p_payload -> 'prac' <> '[]'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must not carry prac data');
    end if;
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  -- FIX1 (U11): resolve the publisher.
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values (p_scope, p_payload, v_actor ->> 'record_role', v_now,
    v_actor ->> 'name', v_actor ->> 'email')
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'updated_at', v_now,
    'published_by', v_actor ->> 'record_role',
    'published_by_name', v_actor ->> 'name',
    'published_by_email', v_actor ->> 'email');
end;
$$;
grant execute on function public.tim_publish_schedule_scope(text, text, jsonb, text) to anon, authenticated;

-- Scopes read-back (U11/C4 verification): 'scopes' is byte-identical
-- to the scoped file; 'publishers' is new — one entry per row
-- (including the 'official' report row) with role + name + email.
create or replace function public.tim_get_published_scopes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_out jsonb;
  v_pub jsonb;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  select coalesce(jsonb_object_agg(id, payload), '{}'::jsonb)
    into v_out
    from public.tim_published_schedule
   where id like 'sched-%';
  select coalesce(jsonb_object_agg(id, jsonb_build_object(
      'published_by', published_by,
      'published_by_name', published_by_name,
      'published_by_email', published_by_email,
      'updated_at', updated_at)), '{}'::jsonb)
    into v_pub
    from public.tim_published_schedule;
  return jsonb_build_object('ok', true, 'scopes', v_out, 'publishers', v_pub);
end;
$$;
grant execute on function public.tim_get_published_scopes(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 7) Doctor plans (U12): tim_publish_doctor_plans — the §70/§75
--    canonical definition, verbatim, plus FIX1 identity. The old
--    3-argument signature is dropped first and recreated with a
--    defaulted p_actor_email. For a bound doctor (private code) the
--    owner key is ALREADY forced to his account name (§67 block);
--    for a role-code Doctor the §69/§70 blocks already refuse any
--    publish whose p_doctor names no active account — so plans can
--    no longer be published under a free-text name once accounts
--    exist. tim_get_doctor_plans(p_code) (§94) is untouched (its
--    {doctor_name: plans} map is consumed by the merge); publisher
--    info rides the new tim_get_doctor_plans_meta below.
-- ---------------------------------------------------------------------
drop function if exists public.tim_publish_doctor_plans(text, text, jsonb);

create or replace function public.tim_publish_doctor_plans(
  p_code   text,
  p_doctor text,
  p_plans  jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_acct_name text;
  v_claim_subjects jsonb;
  v_claim_found    boolean := false;
  v_plan           jsonb;
  v_plan_subject   text;
  v_now  timestamptz := now();
  -- FIX1 BEGIN (identity declarations)
  v_actor jsonb;
  -- FIX1 END
begin
  v_role := public.tim_validate_code(p_code);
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
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  if p_doctor is null or length(btrim(p_doctor)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;
  if p_plans is null or jsonb_typeof(p_plans) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'plans_must_be_array');
  end if;
  if v_role = 'Doctor' and v_acct_name is null then
    begin
      select a.subjects into v_claim_subjects
        from public.tim_doctor_accounts a
       where a.active and a.name = btrim(p_doctor);
      v_claim_found := found;
    exception when others then
      v_claim_subjects := null;
    end;
    if v_claim_found and v_claim_subjects is not null
       and jsonb_typeof(v_claim_subjects) = 'array' then
      for v_plan in select value from jsonb_array_elements(p_plans)
      loop
        v_plan_subject := nullif(trim(coalesce(v_plan ->> 'subject', '')), '');
        if v_plan_subject is not null
           and not (v_claim_subjects @> jsonb_build_array(v_plan_subject)) then
          return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
        end if;
      end loop;
    end if;
  end if;
  if v_role = 'Doctor' and v_acct_name is null and not v_claim_found then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
  end if;
  -- FIX1 BEGIN (U12): resolve the publisher (bound -> account name;
  -- Representative on the Admin code -> 'Representative' + name).
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  -- FIX1 END
  insert into public.tim_doctor_plans
    (doctor_name, plans, updated_at, published_by_role, published_by_name, published_by_email)
  values (btrim(p_doctor), p_plans, v_now,
    v_actor ->> 'record_role', v_actor ->> 'name', v_actor ->> 'email')
  on conflict (doctor_name) do update
    set plans = excluded.plans,
        updated_at = excluded.updated_at,
        published_by_role = excluded.published_by_role,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email;
  return jsonb_build_object(
    'ok', true,
    'doctor', btrim(p_doctor),
    'count', jsonb_array_length(p_plans),
    'updated_at', v_now,
    'published_by', v_actor ->> 'record_role',
    'published_by_name', v_actor ->> 'name',
    'published_by_email', v_actor ->> 'email'
  );
end;
$$;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb, text) to anon, authenticated;

-- Publisher metadata per doctor (any valid code may read).
create or replace function public.tim_get_doctor_plans_meta(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  if public.tim_fx1_any_code_role(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  select coalesce(jsonb_object_agg(doctor_name, jsonb_build_object(
      'published_by_role', published_by_role,
      'published_by_name', published_by_name,
      'published_by_email', published_by_email,
      'updated_at', updated_at)), '{}'::jsonb)
    into v
    from public.tim_doctor_plans;
  return jsonb_build_object('ok', true, 'meta', v);
end;
$$;
grant execute on function public.tim_get_doctor_plans_meta(text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 8) Vault (U13): code-gated RPCs replace the direct Storage upload
--    + direct tim_vault_files upsert. Upload is SUPER ADMIN code
--    only (the UI gate, now enforced server-side). The file bytes
--    ride inside the RPC (base64, 6 MB cap — same as lectures);
--    Storage-bucket policies are no longer part of the trust path.
--    List/get accept any valid code (students read the vault).
-- ---------------------------------------------------------------------
create or replace function public.tim_upload_vault_file(
  p_code text,
  p_meta jsonb,
  p_data_base64 text,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor jsonb;
  v_bytes bytea;
  v_size int;
  v_id text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role <> 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden: Super Admin code required');
  end if;
  if p_meta is null or jsonb_typeof(p_meta) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'meta_required');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  v_id := coalesce(nullif(btrim(coalesce(p_meta ->> 'id', '')), ''),
                   'vf_' || to_char(now(), 'YYYYMMDDHH24MISSMS') || '_' || floor(random() * 10000)::text);
  insert into public.tim_vault_files
    (id, title, file_name, subject, category, lec_num, doctor, author,
     batch, description, high_yield, size_bytes, version, storage_path,
     public_url, uploaded_at, uploaded_by_role, uploaded_by_name,
     uploaded_by_email, uploaded_by_job_number, data_base64)
  values
    (v_id,
     coalesce(nullif(btrim(coalesce(p_meta ->> 'title', '')), ''), 'ملف'),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'fileName', '')), ''), 'file.pdf'),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'subject', '')), ''), ''),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'category', '')), ''), ''),
     nullif(btrim(coalesce(p_meta ->> 'lecNum', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'doctor', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'author', '')), ''),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'batch', '')), ''), ''),
     nullif(btrim(coalesce(p_meta ->> 'description', '')), ''),
     coalesce((p_meta ->> 'highYield')::boolean, false),
     v_size, 1,
     nullif(btrim(coalesce(p_meta ->> 'storagePath', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'publicUrl', '')), ''),
     now(),
     v_actor ->> 'record_role', v_actor ->> 'name', v_actor ->> 'email',
     v_actor ->> 'job_number', p_data_base64)
  on conflict (id) do update set
    title = excluded.title, file_name = excluded.file_name,
    subject = excluded.subject, category = excluded.category,
    lec_num = excluded.lec_num, doctor = excluded.doctor,
    author = excluded.author, batch = excluded.batch,
    description = excluded.description, high_yield = excluded.high_yield,
    size_bytes = excluded.size_bytes, version = excluded.version,
    storage_path = excluded.storage_path, public_url = excluded.public_url,
    uploaded_at = excluded.uploaded_at,
    uploaded_by_role = excluded.uploaded_by_role,
    uploaded_by_name = excluded.uploaded_by_name,
    uploaded_by_email = excluded.uploaded_by_email,
    uploaded_by_job_number = excluded.uploaded_by_job_number,
    data_base64 = excluded.data_base64;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size,
    'uploaded_by_role', v_actor ->> 'record_role',
    'uploaded_by_name', v_actor ->> 'name',
    'uploaded_by_email', v_actor ->> 'email');
end;
$$;
grant execute on function public.tim_upload_vault_file(text, jsonb, text, text) to anon, authenticated;

create or replace function public.tim_list_vault_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  if public.tim_fx1_any_code_role(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  select coalesce(jsonb_agg(row_json order by uploaded_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', f.id, 'title', f.title, 'file_name', f.file_name,
               'subject', f.subject, 'category', f.category,
               'lec_num', f.lec_num, 'doctor', f.doctor,
               'author', f.author, 'batch', f.batch,
               'description', f.description, 'high_yield', f.high_yield,
               'size_bytes', f.size_bytes, 'version', f.version,
               'storage_path', f.storage_path, 'public_url', f.public_url,
               'uploaded_at', f.uploaded_at,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.uploaded_at as uploaded_at
        from public.tim_vault_files f
       order by f.uploaded_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_vault_files(text) to anon, authenticated;

create or replace function public.tim_get_vault_file(p_code text, p_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  f public.tim_vault_files%rowtype;
begin
  if public.tim_fx1_any_code_role(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null or length(btrim(p_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_vault_files where id = btrim(p_id);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok', true, 'id', f.id, 'file_name', f.file_name,
    'mime_type', 'application/pdf', 'data_base64', f.data_base64,
    'title', f.title, 'subject', f.subject,
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email);
end;
$$;
grant execute on function public.tim_get_vault_file(text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 9) Workspace sync (C2): code-gated READ to pair with
--    tim_workspace_save. The old 3-argument save is dropped first
--    and recreated with a defaulted p_actor_email; updated_by now
--    carries the resolved actor name (or the role label), never the
--    static repName string the client used to send.
-- ---------------------------------------------------------------------
drop function if exists public.tim_workspace_save(text, text, jsonb);

create or replace function public.tim_workspace_save(
  p_code text, p_id text, p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor jsonb;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload_required');
  end if;
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_workspace_state (id, payload, updated_by, updated_at)
  values (coalesce(nullif(btrim(p_id), ''), 'batch_11_official'), p_payload,
    coalesce(v_actor ->> 'name', v_actor ->> 'record_role', v_role), now())
  on conflict (id) do update set
    payload = excluded.payload, updated_by = excluded.updated_by, updated_at = now();
  return jsonb_build_object('ok', true,
    'updated_by', coalesce(v_actor ->> 'name', v_actor ->> 'record_role', v_role));
end;
$$;
grant execute on function public.tim_workspace_save(text, text, jsonb, text) to anon, authenticated;

create or replace function public.tim_workspace_load(
  p_code text,
  p_id text default 'batch_11_official'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  r record;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select id, payload, updated_by, updated_at into r
    from public.tim_workspace_state
   where id = coalesce(nullif(btrim(p_id), ''), 'batch_11_official');
  if not found then
    return jsonb_build_object('ok', true, 'found', false, 'payload', null);
  end if;
  return jsonb_build_object('ok', true, 'found', true, 'id', r.id,
    'payload', r.payload, 'updated_by', r.updated_by,
    'updated_at', r.updated_at);
end;
$$;
grant execute on function public.tim_workspace_load(text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 10) Grants for the shared helpers (defence in depth; the RPCs
--     above are SECURITY DEFINER, the helpers are only ever called
--     from inside them — but an explicit grant keeps the intent
--     auditable and matches the repo's grant-everything pattern).
-- ---------------------------------------------------------------------
grant execute on function public.tim_fx1_parse_list(text) to anon, authenticated;
grant execute on function public.tim_fx1_norm_group(text) to anon, authenticated;
grant execute on function public.tim_fx1_target_key(text) to anon, authenticated;
grant execute on function public.tim_fx1_any_code_role(text) to anon, authenticated;
grant execute on function public.tim_fx1_resolve_actor(text, text) to anon, authenticated;
grant execute on function public.tim_fx1_group_allowed(jsonb, text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (run after this file, with the ANON key only — these
-- are probes, not statements to paste blindly; each must hold):
--   * select proname, pg_get_function_identity_arguments(oid) from
--     pg_proc where proname like 'tim_fx1_%' or proname in
--     ('tim_upload_vault_file','tim_list_vault_files',
--     'tim_get_vault_file','tim_log_audit','tim_workspace_load',
--     'tim_get_doctor_plans_meta') order by 1;
--     -> all present; tim_upload_lecture_file shows the 13-arg
--        (…, text, text, text) AND the 10-arg forms; no 12-arg form.
--   * tim_upload_lecture_file with a generic Doctor code while an
--     active doctor account exists -> {ok:false,
--     error:'doctor_card_required'} (no row written).
--   * tim_upload_lecture_file with a bound doctor code + a subject
--     outside his account -> 'doctor_subject_not_allowed'.
--   * tim_upload_lecture_file with a bound doctor code + a target
--     group outside his recorded groups -> 'doctor_group_not_allowed'.
--   * tim_save_attendance with a bound doctor code + p_grp outside
--     his recorded groups -> 'doctor_group_not_allowed'.
--   * tim_list_lecture_files({p_code}) returns rows carrying
--     uploaded_by_role/name/email/job_number (nulls for old rows).
--   * anon SELECT on tim_lecture_files / tim_vault_files /
--     tim_audit_log -> 42501 permission denied (RPC-only by design).
--   * tim_log_audit with a valid Admin code -> {ok:true} and a row
--     appears in tim_audit_log with the actor's role/name.
--   * tim_workspace_load with a valid Admin code -> {ok:true}.
--   * tim_save_results with a valid SA code -> {ok:true, saved:N}
--     and tim_results_uploads carries uploaded_by_name/email.
-- =====================================================================
