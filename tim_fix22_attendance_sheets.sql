-- =====================================================================
-- TRUST IN MED — FIX 22 (SQL #31): attendance sheets
-- Parent runs via browser, fetch fresh, run once.
-- Safe to re-run (idempotent): every function is CREATE OR REPLACE,
-- columns/index/singleton are IF NOT EXISTS / ON CONFLICT DO NOTHING,
-- and no table or data is dropped. The only drops are the two known
-- unsafe overloads tim_get_my_attendance(text) and
-- tim_get_attendance_control() (exact signatures, IF EXISTS).
--
-- WHAT THIS PINS (merging the best current definitions):
--   tim_save_attendance            (PHASE2-C1 session/private-code
--                                   binding + any-date doctor lock)
--   tim_get_attendance             (Fix 6 doctor-scoped register)
--   tim_rep_list_attendance_sheets (Fix 19 rep_scope)
--   tim_rep_save_attendance        (Fix 19 rep_scope)
--   tim_delete_attendance_sheet    (§66 Admin/SA delete)
--   tim_rep_delete_attendance_sheet(NEW — Rep delete parity)
--   tim_get_my_attendance          (Fix 8 theo derivation + held_by_date)
--   tim_get_attendance_control     (§94 code-gated flags)
--   tim_set_attendance_control     (§66 Admin/SA)
--   tim_rep_get_attendance_control (Rep JWT flags)
--
-- WHAT IT FIXES:
--   * Canonical keys everywhere: prac grp = int 1-19 stored unpadded,
--     theo grp = A/B, lecture_key = L<n> (upper, unpadded), subject
--     trimmed with collapsed spaces. Out-of-range values are rejected.
--     Existing rows are canonicalised first, then a one-lecture unique
--     index on (lower(subject), kind, grp, upper(lecture_key)) is
--     created — a lecture can never have two sheets again, whatever
--     the date. Admin/Rep corrections overwrite the same lecture and
--     update its date; a Doctor is locked on ANY date.
--   * Proven caller only: payload.doctorClaim (name-binding) and
--     payload.actorEmail (hint borrowing) are IGNORED and stripped.
--     The shared Doctor code alone never saves and never reads the
--     register. A bound doctor proves himself by §67 private code,
--     live job-number session, or personal code; his subjects/groups
--     come only from that proven account/session/Google row.
--   * Marks are validated against the roster (tim_students union
--     tim_roster94 union roster-override adds): string keys
--     g<grp>|<name>, no duplicates, no present/absent overlap, each
--     student in the sheet scope (prac = that group; theo A = girls,
--     B = boys, gender folded أإآ->ا ى->ي ة->ه, prac fallback
--     1-9 -> A / 10-19 -> B, unknown -> rejected). Unknown keys are
--     refused with a clear error; nothing is written. Payload keys
--     other than the known sheet keys are stripped; savedBy /
--     savedByName / savedByEmail / savedAt are stamped server-side
--     and saved_by_name / saved_by_email / saved_by_role columns are
--     written on every save (doctor, Rep and Admin alike).
--   * tim_get_my_attendance: Fix 8 theo derivation restored with the
--     gender fold (unknown -> '' — never a guessed 'A'), active
--     Google-row check, duplicate link fails closed, entries scoped
--     exactly like held, held / held_by_date count DISTINCT lectures.
--   * Control flags fail CLOSED: a missing singleton row means
--     "cannot mark" inside the save RPCs. This file creates the
--     singleton if missing with doctor_can_mark=true,
--     rep_can_mark=true (preserving current live behaviour); an
--     existing row is never overwritten here.
--   * Save / delete / control changes are audit-logged into
--     tim_audit_log when that table exists (guarded; a missing or
--     differently-shaped audit table never breaks a save).
--
-- NOTE on tim_get_attendance_control: the client fetches the flags
-- on gate sign-in for ANY role (timAttCtlOnGateSuccess), including a
-- student session, so valid codes of every role (student included)
-- still receive the two flags — restricting it would break that
-- fetch. The flags contain no secrets; marking itself stays gated
-- server-side in the save RPCs.
--
-- No secrets or codes appear in this file.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- 0) Defensive schema: tables/columns the RPCs below rely on.
--    Everything is guarded so a missing optional table never aborts
--    the file; live tables keep their data untouched.
-- ---------------------------------------------------------------------
create table if not exists public.tim_attendance_sheets (
  id            uuid primary key default gen_random_uuid(),
  subject       text not null,
  kind          text not null check (kind in ('prac', 'theo')),
  grp           text not null,
  lecture_key   text not null,
  session_date  date not null,
  payload       jsonb not null default '{}'::jsonb,
  saved_by_role text,
  saved_by_name text,
  saved_by_email text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (subject, kind, grp, lecture_key, session_date)
);
alter table public.tim_attendance_sheets enable row level security;
-- Intentionally NO policies: RPC-only, as before.

create table if not exists public.tim_attendance_control (
  id              int primary key default 1 check (id = 1),
  doctor_can_mark boolean not null default true,
  rep_can_mark    boolean not null default true,
  updated_at      timestamptz,
  updated_by      text
);
alter table public.tim_attendance_control enable row level security;

-- Singleton: created with the current intended defaults only when
-- missing; an existing row (whatever the owner set) is preserved.
insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark)
values (1, true, true)
on conflict (id) do nothing;

do $$
begin
  -- tim_fix22: provenance columns on sheets (Fix 1 added them; be safe)
  if to_regclass('public.tim_attendance_sheets') is not null then
    alter table public.tim_attendance_sheets
      add column if not exists saved_by_role  text,
      add column if not exists saved_by_name  text,
      add column if not exists saved_by_email text;
  end if;
  -- Google-row columns the proven-caller resolver reads
  if to_regclass('public.tim_google_users') is not null then
    alter table public.tim_google_users
      add column if not exists linked_student_id  text,
      add column if not exists personal_code_hash text,
      add column if not exists doctor_type        text,
      add column if not exists prac_group         text,
      add column if not exists theo_groups        text,
      add column if not exists rep_scope          text;
  end if;
  -- §67 account group/email columns (Fix 4 added them; be safe)
  if to_regclass('public.tim_doctor_accounts') is not null then
    alter table public.tim_doctor_accounts
      add column if not exists prac_group  text,
      add column if not exists theo_groups text,
      add column if not exists email       text;
  end if;
  -- roster active flag (Fix 6 added it; be safe)
  if to_regclass('public.tim_students') is not null then
    alter table public.tim_students
      add column if not exists active boolean not null default true;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 1) Canonicalisation + fold helpers (internal; execute revoked below)
-- ---------------------------------------------------------------------
create or replace function public.tim_fix22_canon_subject(p_subject text)
returns text language sql immutable as $$
  -- tim_fix22
  select nullif(regexp_replace(btrim(coalesce(p_subject, '')), '\s+', ' ', 'g'), '');
$$;

create or replace function public.tim_fix22_canon_grp(p_kind text, p_grp text)
returns text language sql immutable as $$
  -- tim_fix22: prac -> '1'..'19' unpadded; theo -> 'A'/'B'; else null
  select case
    when p_kind = 'prac' and btrim(coalesce(p_grp, '')) ~ '^[0-9]{1,3}$'
         and btrim(p_grp)::int between 1 and 19
      then btrim(p_grp)::int::text
    when p_kind = 'theo' and upper(btrim(coalesce(p_grp, ''))) in ('A', 'B')
      then upper(btrim(p_grp))
    else null
  end;
$$;

create or replace function public.tim_fix22_canon_lecture(p_lecture_key text)
returns text language plpgsql immutable as $$
declare
  v text := upper(regexp_replace(btrim(coalesce(p_lecture_key, '')), '\s+', '', 'g'));
  m text[];
begin
  -- tim_fix22: 'l01' / 'L 1' -> 'L1'; anything not L<n> (n>=1) -> null
  m := regexp_match(v, '^L0*([0-9]{1,3})$');
  if m is null or m[1]::int < 1 then return null; end if;
  return 'L' || m[1]::int::text;
end;
$$;

create or replace function public.tim_fix22_fold(p_text text)
returns text language sql immutable as $$
  -- tim_fix22: gender/name fold أإآ->ا, ى->ي, ة->ه, ؤ->و, ئ->ي
  select lower(regexp_replace(
           translate(btrim(coalesce(p_text, '')), 'أإآىةؤئ', 'ااايهوي'),
           '\s+', ' ', 'g'));
$$;

create or replace function public.tim_fix22_fold_nospace(p_text text)
returns text language sql immutable as $$
  -- tim_fix22: fold + drop spaces (roster94 has some fused names,
  -- tim_students has them spaced; both must match the same key)
  select replace(public.tim_fix22_fold(p_text), ' ', '');
$$;

create or replace function public.tim_fix22_theo_letter(
  p_theo_group text, p_prac_group int, p_gender text)
returns text language sql immutable as $$
  -- tim_fix22: Fix 8 derivation with the fold. Gender first, then the
  -- explicit theo group, then the prac convention; unknown -> ''
  -- (NEVER a guessed 'A').
  select case
    when public.tim_fix22_fold(p_gender) in ('انثي', 'f', 'female') then 'A'
    when public.tim_fix22_fold(p_gender) in ('ذكر', 'm', 'male') then 'B'
    when public.tim_fix22_fold(p_theo_group) like '%group b%'
         or public.tim_fix22_fold(p_theo_group) = 'b'
         or coalesce(p_theo_group, '') like '%العيال%' then 'B'
    when public.tim_fix22_fold(p_theo_group) like '%group a%'
         or public.tim_fix22_fold(p_theo_group) = 'a'
         or coalesce(p_theo_group, '') like '%البنات%' then 'A'
    when p_prac_group between 1 and 9 then 'A'
    when p_prac_group between 10 and 19 then 'B'
    else ''
  end;
$$;

create or replace function public.tim_fix22_parse_prac_groups(p_val text)
returns jsonb language sql immutable as $$
  -- tim_fix22: '5,17' / 'Practical Group 05' -> ["5","17"] (1-19 only)
  select coalesce(jsonb_agg(distinct n::text), '[]'::jsonb)
    from (select (regexp_matches(coalesce(p_val, ''), '[0-9]{1,3}', 'g'))[1]::int as n) q
   where n between 1 and 19;
$$;

create or replace function public.tim_fix22_parse_theo_groups(p_val text)
returns jsonb language sql immutable as $$
  -- tim_fix22: 'A' / 'A,B' / 'Group B' -> ["A"] / ["A","B"] / ["B"]
  select coalesce(jsonb_agg(x), '[]'::jsonb)
    from (select 'A' as x where coalesce(p_val, '') ~* '(^|[^a-z])a([^a-z]|$)'
          union all
          select 'B' where coalesce(p_val, '') ~* '(^|[^a-z])b([^a-z]|$)') q;
$$;

-- ---------------------------------------------------------------------
-- 2) Audit (guarded) + control-flag read (fail closed)
-- ---------------------------------------------------------------------
create or replace function public.tim_fix22_audit(
  p_action text, p_details text, p_role text, p_name text, p_email text)
returns void language plpgsql security definer set search_path = public as $$
begin
  -- tim_fix22: best-effort; missing/odd audit table never breaks a save
  if to_regclass('public.tim_audit_log') is null then return; end if;
  begin
    execute 'insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
             values ($1, $2, $3, $4, $5)'
      using p_action, nullif(btrim(coalesce(p_details, '')), ''),
            p_role, p_name, p_email;
  exception when others then
    null;
  end;
end;
$$;

create or replace function public.tim_fix22_control_flag(p_which text)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v boolean;
begin
  -- tim_fix22: FAIL CLOSED — missing row/table/error means cannot mark
  begin
    if p_which = 'doctor' then
      select c.doctor_can_mark into v from public.tim_attendance_control c where c.id = 1;
    else
      select c.rep_can_mark into v from public.tim_attendance_control c where c.id = 1;
    end if;
  exception when others then
    return false;
  end;
  return coalesce(v, false);
end;
$$;

-- ---------------------------------------------------------------------
-- 3) Proven-caller resolver. NO client hint is ever consulted:
--    shared role code -> that role, unbound; §67 private code /
--    job-number session / doctor personal code -> bound Doctor with
--    subjects/groups from the proven account/session/Google row only.
--    Ambiguous matches (same credential on 2+ rows) fail closed.
-- ---------------------------------------------------------------------
create or replace function public.tim_fix22_resolve_code(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_code text := btrim(coalesce(p_code, ''));
  v_role text;
  v_n int;
  v_name text; v_email text; v_subjects jsonb := '[]'::jsonb;
  v_division text := 'both';
  v_prac jsonb := '[]'::jsonb; v_theo jsonb := '[]'::jsonb;
  v_g_name text; v_g_subject text; v_g_prac text; v_g_theo text;
  v_g_type text; v_g_active boolean;
  v_a_prac text; v_a_theo text; v_a_email text;
begin
  -- tim_fix22
  if v_code = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  begin
    v_role := public.tim_validate_code(v_code);
  exception when others then
    v_role := null;
  end;
  if v_role is not null then
    -- Shared role code: proves the role only, never a person.
    return jsonb_build_object('ok', true, 'role', v_role, 'bound', false,
      'name', null, 'email', null, 'subjects', '[]'::jsonb,
      'division', 'both', 'prac_groups', '[]'::jsonb,
      'theo_groups', '[]'::jsonb, 'via', 'shared_code');
  end if;

  -- (a) §67 doctor private code -> the doctor account itself.
  begin
    select count(*) into v_n from public.tim_doctor_accounts a
     where a.active and a.code_hash is not null
       and a.code_hash = public.tim_hash_code(v_code);
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_code');
    end if;
    if v_n = 1 then
      select a.name, a.subjects, a.division, a.prac_group, a.theo_groups,
             nullif(lower(btrim(coalesce(a.email, ''))), '')
        into v_name, v_subjects, v_division, v_a_prac, v_a_theo, v_a_email
        from public.tim_doctor_accounts a
       where a.active and a.code_hash = public.tim_hash_code(v_code);
      v_email := v_a_email;  -- recorded on the proven account itself
      v_prac := public.tim_fix22_parse_prac_groups(v_a_prac);
      v_theo := public.tim_fix22_parse_theo_groups(v_a_theo);
      if jsonb_array_length(v_prac) = 0 and jsonb_array_length(v_theo) = 0 then
        -- Groups not on the account: take them from the Google row of
        -- the SAME proven identity — by the account's recorded email,
        -- else by an unambiguous exact-name Doctor row. The email is
        -- never stamped from a name match.
        begin
          if v_a_email is not null then
            select g.subject, g.prac_group, g.theo_groups, g.doctor_type
              into v_g_subject, v_g_prac, v_g_theo, v_g_type
              from public.tim_google_users g
             where g.active is distinct from false and g.role = 'Doctor'
               and lower(btrim(g.email)) = v_a_email;
          else
            select count(*) into v_n from public.tim_google_users g
             where g.active is distinct from false and g.role = 'Doctor'
               and public.tim_fix22_fold(g.name) = public.tim_fix22_fold(v_name);
            if v_n = 1 then
              select g.subject, g.prac_group, g.theo_groups, g.doctor_type
                into v_g_subject, v_g_prac, v_g_theo, v_g_type
                from public.tim_google_users g
               where g.active is distinct from false and g.role = 'Doctor'
                 and public.tim_fix22_fold(g.name) = public.tim_fix22_fold(v_name);
            end if;
          end if;
        exception when others then
          v_g_subject := null; v_g_prac := null; v_g_theo := null;
        end;
        v_prac := public.tim_fix22_parse_prac_groups(v_g_prac);
        v_theo := public.tim_fix22_parse_theo_groups(v_g_theo);
        if (v_subjects is null or jsonb_typeof(v_subjects) <> 'array'
            or jsonb_array_length(v_subjects) = 0)
           and nullif(btrim(coalesce(v_g_subject, '')), '') is not null then
          v_subjects := jsonb_build_array(btrim(v_g_subject));
        end if;
      end if;
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', v_name, 'email', v_email,
        'subjects', coalesce(v_subjects, '[]'::jsonb),
        'division', coalesce(v_division, 'both'),
        'prac_groups', v_prac, 'theo_groups', v_theo, 'via', 'private_code');
    end if;
  exception when others then
    null;  -- fall through to the next credential type
  end;

  -- (b) Live job-number session token -> session row + its Google row.
  begin
    select count(*) into v_n from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(v_code)
       and s.expires_at > now();
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_session');
    end if;
    if v_n = 1 then
      select s.doctor_name, s.subjects, s.division, lower(btrim(s.email))
        into v_name, v_subjects, v_division, v_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(v_code)
         and s.expires_at > now();
      begin
        select g.name, g.subject, g.prac_group, g.theo_groups,
               g.doctor_type, g.active
          into v_g_name, v_g_subject, v_g_prac, v_g_theo, v_g_type, v_g_active
          from public.tim_google_users g
         where lower(btrim(g.email)) = v_email and g.role = 'Doctor';
        if found and v_g_active is false then
          return jsonb_build_object('ok', false, 'error', 'doctor_inactive');
        end if;
      exception when others then
        v_g_subject := null; v_g_prac := null; v_g_theo := null;
      end;
      v_prac := public.tim_fix22_parse_prac_groups(v_g_prac);
      v_theo := public.tim_fix22_parse_theo_groups(v_g_theo);
      if (v_subjects is null or jsonb_typeof(v_subjects) <> 'array'
          or jsonb_array_length(v_subjects) = 0)
         and nullif(btrim(coalesce(v_g_subject, '')), '') is not null then
        v_subjects := jsonb_build_array(btrim(v_g_subject));
      end if;
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', coalesce(nullif(btrim(coalesce(v_name, '')), ''), v_g_name),
        'email', v_email,
        'subjects', coalesce(v_subjects, '[]'::jsonb),
        'division', coalesce(v_division, 'both'),
        'prac_groups', v_prac, 'theo_groups', v_theo, 'via', 'job_session');
    end if;
  exception when others then
    null;
  end;

  -- (c) Doctor personal code -> his own Google row.
  begin
    select count(*) into v_n from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and g.personal_code_hash is not null
       and g.personal_code_hash = public.tim_hash_code(v_code);
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_code');
    end if;
    if v_n = 1 then
      select g.name, lower(btrim(g.email)), g.subject,
             g.prac_group, g.theo_groups, g.doctor_type
        into v_name, v_email, v_g_subject, v_g_prac, v_g_theo, v_g_type
        from public.tim_google_users g
       where g.role = 'Doctor' and g.active is distinct from false
         and g.personal_code_hash = public.tim_hash_code(v_code);
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', v_name, 'email', v_email,
        'subjects', case when nullif(btrim(coalesce(v_g_subject, '')), '') is not null
                         then jsonb_build_array(btrim(v_g_subject))
                         else '[]'::jsonb end,
        'division', case when v_g_type in ('prac', 'theo') then v_g_type
                         else 'both' end,
        'prac_groups', public.tim_fix22_parse_prac_groups(v_g_prac),
        'theo_groups', public.tim_fix22_parse_theo_groups(v_g_theo),
        'via', 'personal_code');
    end if;
  exception when others then
    null;
  end;

  return jsonb_build_object('ok', false, 'error', 'invalid_code');
end;
$$;

-- Rep actor from the Google JWT only (active Representative row).
create or replace function public.tim_fix22_rep_actor()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_email text;
  v_name text; v_scope text; v_role text; v_active boolean;
begin
  -- tim_fix22
  begin
    v_email := nullif(lower(btrim(coalesce(auth.jwt() ->> 'email', ''))), '');
  exception when others then
    v_email := null;
  end;
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'rep_jwt_required');
  end if;
  begin
    select g.name, g.rep_scope, g.role, g.active
      into v_name, v_scope, v_role, v_active
      from public.tim_google_users g
     where lower(btrim(g.email)) = v_email;
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'rep_jwt_required');
  end;
  if not found or v_role <> 'Representative' or v_active is false then
    return jsonb_build_object('ok', false, 'error', 'rep_jwt_required');
  end if;
  return jsonb_build_object('ok', true, 'email', v_email, 'name', v_name,
    'scope', case when v_scope in ('boys', 'girls') then v_scope else null end);
end;
$$;

-- ---------------------------------------------------------------------
-- 4) Roster for marks validation: tim_students (active) UNION
--    tim_roster94 (the names client keys are built from) UNION
--    roster-override adds whose latest action is add_student.
--    Optional tables are read dynamically and guarded.
-- ---------------------------------------------------------------------
create or replace function public.tim_fix22_roster()
returns table (prac int, full_name text, reg_id text,
               gender text, theo_group text)
language plpgsql security definer set search_path = public as $$
begin
  -- tim_fix22
  if to_regclass('public.tim_students') is not null then
    return query
      select public.tim_fix22_canon_grp('prac',
               coalesce(nullif(btrim(coalesce(s.prac_group, '')), ''),
                        nullif(btrim(coalesce(s.group_name, '')), '')))::int,
             s.name, s.reg_id, s.gender, s.theo_group
        from public.tim_students s
       where s.active is distinct from false
         and nullif(btrim(coalesce(s.name, '')), '') is not null
         and public.tim_fix22_canon_grp('prac',
               coalesce(nullif(btrim(coalesce(s.prac_group, '')), ''),
                        nullif(btrim(coalesce(s.group_name, '')), ''))) is not null;
  end if;
  if to_regclass('public.tim_roster94') is not null then
    begin
      return query execute
        'select r.group_no, r.full_name, r.university_id, r.gender, null::text
           from public.tim_roster94 r
          where r.group_no between 1 and 19
            and nullif(btrim(coalesce(r.full_name, '''')), '''') is not null';
    exception when others then
      null;  -- shape uncertain: tim_students above still governs
    end;
  end if;
  if to_regclass('public.tim_roster_overrides') is not null then
    begin
      return query execute
        'select public.tim_fix22_canon_grp(''prac'', o.data ->> ''group'')::int,
                o.data ->> ''name'', o.data ->> ''id'', o.data ->> ''gender'',
                null::text
           from (select distinct on (o2.data ->> ''group'',
                      public.tim_fix22_fold_nospace(o2.data ->> ''name''))
                        o2.action, o2.data
                   from public.tim_roster_overrides o2
                  where o2.action in (''add_student'', ''del_student'')
                  order by o2.data ->> ''group'',
                           public.tim_fix22_fold_nospace(o2.data ->> ''name''),
                           o2.created_at desc, o2.id desc) o
          where o.action = ''add_student''
            and public.tim_fix22_canon_grp(''prac'', o.data ->> ''group'') is not null
            and nullif(btrim(coalesce(o.data ->> ''name'', '''')), '''') is not null';
    exception when others then
      null;
    end;
  end if;
  return;
end;
$$;

-- Validate present/absent marks against the roster + sheet scope.
-- Returns {ok, present, absent, regIds, rows} or {ok:false, error, key}.
create or replace function public.tim_fix22_validate_marks(
  p_payload jsonb, p_kind text, p_grp text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_present jsonb := coalesce(p_payload -> 'present', '[]'::jsonb);
  v_absent  jsonb := coalesce(p_payload -> 'absent',  '[]'::jsonb);
  v_out_present jsonb := '[]'::jsonb;
  v_out_absent  jsonb := '[]'::jsonb;
  v_reg_ids jsonb := '{}'::jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_seen text[] := '{}'::text[];
  v_list text;
  v_elem jsonb;
  v_key text; v_fold_key text; v_m text[];
  v_key_grp text; v_key_name text; v_canon_key text;
  v_match_n int; v_scope_n int; v_reg text; v_reg_n int;
begin
  -- tim_fix22
  if jsonb_typeof(v_present) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.present must be an array');
  end if;
  if jsonb_typeof(v_absent) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'payload.absent must be an array');
  end if;
  if jsonb_array_length(v_present) > 600 or jsonb_array_length(v_absent) > 600
     or jsonb_array_length(v_present) + jsonb_array_length(v_absent) > 700 then
    return jsonb_build_object('ok', false, 'error', 'too_many_marks');
  end if;
  if to_regclass('public.tim_students') is null
     and to_regclass('public.tim_roster94') is null then
    return jsonb_build_object('ok', false, 'error', 'roster_unavailable');
  end if;

  foreach v_list in array array['present', 'absent'] loop
    for v_elem in
      select e from jsonb_array_elements(
        case when v_list = 'present' then v_present else v_absent end) e
    loop
      if jsonb_typeof(v_elem) <> 'string' then
        return jsonb_build_object('ok', false, 'error', 'mark_key_not_a_string');
      end if;
      v_key := btrim(v_elem #>> '{}');
      if length(v_key) = 0 or length(v_key) > 200 then
        return jsonb_build_object('ok', false, 'error', 'bad_mark_key', 'key', v_key);
      end if;
      v_m := regexp_match(v_key, '^g([0-9]{1,2})\|(.+)$');
      if v_m is null then
        return jsonb_build_object('ok', false, 'error', 'bad_mark_key', 'key', v_key);
      end if;
      v_key_grp := public.tim_fix22_canon_grp('prac', v_m[1]);
      v_key_name := regexp_replace(btrim(v_m[2]), '\s+', ' ', 'g');
      if v_key_grp is null or v_key_name = '' then
        return jsonb_build_object('ok', false, 'error', 'bad_mark_key', 'key', v_key);
      end if;
      v_canon_key := 'g' || v_key_grp || '|' || v_key_name;
      v_fold_key := v_key_grp || '|' || public.tim_fix22_fold_nospace(v_key_name);
      if v_fold_key = any (v_seen) then
        return jsonb_build_object('ok', false,
          'error', 'duplicate_or_overlapping_mark', 'key', v_canon_key);
      end if;
      v_seen := v_seen || v_fold_key;

      -- Roster match: same prac group + same folded name (space-free,
      -- so fused roster94 names and spaced tim_students names agree).
      select count(*),
             count(*) filter (where
               (p_kind = 'prac' and v_key_grp = p_grp)
               or (p_kind = 'theo' and public.tim_fix22_theo_letter(
                     r.theo_group, r.prac, r.gender) = p_grp)),
             count(distinct nullif(btrim(coalesce(r.reg_id, '')), '')) filter (where
               (p_kind = 'prac' and v_key_grp = p_grp)
               or (p_kind = 'theo' and public.tim_fix22_theo_letter(
                     r.theo_group, r.prac, r.gender) = p_grp)),
             min(nullif(btrim(coalesce(r.reg_id, '')), '')) filter (where
               (p_kind = 'prac' and v_key_grp = p_grp)
               or (p_kind = 'theo' and public.tim_fix22_theo_letter(
                     r.theo_group, r.prac, r.gender) = p_grp))
        into v_match_n, v_scope_n, v_reg_n, v_reg
        from public.tim_fix22_roster() r
       where r.prac = v_key_grp::int
         and public.tim_fix22_fold_nospace(r.full_name)
             = public.tim_fix22_fold_nospace(v_key_name);
      if coalesce(v_match_n, 0) = 0 then
        return jsonb_build_object('ok', false,
          'error', 'unknown_student_key', 'key', v_canon_key);
      end if;
      if coalesce(v_scope_n, 0) = 0 then
        return jsonb_build_object('ok', false,
          'error', 'student_out_of_sheet_scope', 'key', v_canon_key);
      end if;
      if coalesce(v_reg_n, 0) <> 1 then v_reg := ''; end if;

      if v_list = 'present' then
        v_out_present := v_out_present || to_jsonb(v_canon_key);
      else
        v_out_absent := v_out_absent || to_jsonb(v_canon_key);
      end if;
      if v_reg <> '' then
        v_reg_ids := jsonb_set(v_reg_ids, array[v_canon_key], to_jsonb(v_reg));
      end if;
      v_rows := v_rows || jsonb_build_object(
        'key', v_canon_key, 'reg_id', v_reg, 'name', v_key_name,
        'group', v_key_grp, 'present', v_list = 'present');
    end loop;
  end loop;

  return jsonb_build_object('ok', true, 'present', v_out_present,
    'absent', v_out_absent, 'regIds', v_reg_ids, 'rows', v_rows);
end;
$$;

-- Canonicalise + validate one sheet's identity fields and marks.
create or replace function public.tim_fix22_prepare_sheet(
  p_subject text, p_kind text, p_grp text, p_lecture_key text,
  p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_subject text := public.tim_fix22_canon_subject(p_subject);
  v_grp text;
  v_lecture text := public.tim_fix22_canon_lecture(p_lecture_key);
  v_date date;
  v_marks jsonb;
begin
  -- tim_fix22
  if v_subject is null or length(v_subject) > 120 then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  v_grp := public.tim_fix22_canon_grp(p_kind, p_grp);
  if v_grp is null then
    return jsonb_build_object('ok', false, 'error',
      case when p_kind = 'theo' then 'theoretical group must be A or B'
           else 'practical group must be 1-19' end);
  end if;
  if v_lecture is null then
    return jsonb_build_object('ok', false,
      'error', 'lecture_key must be L<n> (e.g. L1)');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be an object');
  end if;
  begin
    v_date := (p_payload ->> 'sessionDate')::date;
  exception when others then
    return jsonb_build_object('ok', false,
      'error', 'payload.sessionDate must be a valid YYYY-MM-DD date');
  end;
  if v_date is null then
    return jsonb_build_object('ok', false,
      'error', 'payload.sessionDate is required');
  end if;
  v_marks := public.tim_fix22_validate_marks(p_payload, p_kind, v_grp);
  if not coalesce((v_marks ->> 'ok')::boolean, false) then
    return v_marks;
  end if;
  return jsonb_build_object('ok', true, 'subject', v_subject,
    'kind', p_kind, 'grp', v_grp, 'lecture_key', v_lecture,
    'session_date', v_date,
    'lectureTitle', left(btrim(coalesce(p_payload ->> 'lectureTitle', '')), 300),
    'present', v_marks -> 'present', 'absent', v_marks -> 'absent',
    'regIds', v_marks -> 'regIds', 'rows', v_marks -> 'rows');
end;
$$;

-- Store one prepared sheet: advisory-locked, one row per lecture.
-- Doctor (p_allow_overwrite=false) is locked on ANY date; Admin/Rep
-- overwrite the same lecture regardless of date (date is updated).
create or replace function public.tim_fix22_store_sheet(
  p_prep jsonb, p_role text, p_name text, p_email text,
  p_allow_overwrite boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_subject text := p_prep ->> 'subject';
  v_kind text := p_prep ->> 'kind';
  v_grp text := p_prep ->> 'grp';
  v_lecture text := p_prep ->> 'lecture_key';
  v_date date := (p_prep ->> 'session_date')::date;
  v_payload jsonb;
  v_n int;
  v_id uuid;
  v_existing_subject text;
begin
  -- tim_fix22
  perform pg_advisory_xact_lock(hashtext(
    lower(v_subject) || '|' || v_kind || '|' || v_grp || '|' || v_lecture));
  select count(*), min(s.id::text)::uuid,
         min(public.tim_fix22_canon_subject(s.subject))
    into v_n, v_id, v_existing_subject
    from public.tim_attendance_sheets s
   where lower(public.tim_fix22_canon_subject(s.subject)) = lower(v_subject)
     and s.kind = v_kind
     and public.tim_fix22_canon_grp(s.kind, s.grp) = v_grp
     and public.tim_fix22_canon_lecture(s.lecture_key) = v_lecture;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_lecture_rows');
  end if;
  if v_n = 1 and not p_allow_overwrite then
    return jsonb_build_object('ok', false, 'error',
      'correction requires Admin/Super Admin — هذا الكشف محفوظ مسبقاً، وتصحيحه للمندوب أو الإدارة فقط');
  end if;

  -- Clean payload: known keys only, identity stamped server-side.
  -- doctorClaim / actorEmail / any unknown key never reach storage.
  v_payload := jsonb_build_object(
    'present', p_prep -> 'present',
    'absent', p_prep -> 'absent',
    'regIds', p_prep -> 'regIds',
    'rows', p_prep -> 'rows',
    'lectureTitle', p_prep ->> 'lectureTitle',
    'sessionDate', to_char(v_date, 'YYYY-MM-DD'),
    'savedBy', case when p_role = 'Doctor' and p_name is not null
                    then p_name else p_role end,
    'savedByName', coalesce(p_name, p_role),
    'savedByEmail', coalesce(p_email, ''),
    'savedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));

  if v_n = 1 then
    -- Keep the stored subject spelling (case) on correction: the
    -- incoming subject matched case-insensitively, and rewriting its
    -- case would orphan the sheet from the client's subject list.
    update public.tim_attendance_sheets s
       set subject = coalesce(v_existing_subject, v_subject),
           grp = v_grp, lecture_key = v_lecture,
           session_date = v_date, payload = v_payload,
           saved_by_role = p_role,
           saved_by_name = coalesce(p_name, p_role),
           saved_by_email = p_email,
           updated_at = now()
     where s.id = v_id;
    return jsonb_build_object('ok', true, 'overwritten', true);
  end if;
  begin
    insert into public.tim_attendance_sheets
      (subject, kind, grp, lecture_key, session_date, payload,
       saved_by_role, saved_by_name, saved_by_email, updated_at)
    values (v_subject, v_kind, v_grp, v_lecture, v_date, v_payload,
       p_role, coalesce(p_name, p_role), p_email, now());
  exception when unique_violation then
    -- A writer outside this RPC raced us: doctor stays locked,
    -- Admin/Rep correction lands on the row that appeared.
    if not p_allow_overwrite then
      return jsonb_build_object('ok', false, 'error',
        'correction requires Admin/Super Admin — هذا الكشف محفوظ مسبقاً، وتصحيحه للمندوب أو الإدارة فقط');
    end if;
    update public.tim_attendance_sheets s
       set subject = coalesce(public.tim_fix22_canon_subject(s.subject),
                              v_subject),
           grp = v_grp, lecture_key = v_lecture,
           session_date = v_date, payload = v_payload,
           saved_by_role = p_role,
           saved_by_name = coalesce(p_name, p_role),
           saved_by_email = p_email,
           updated_at = now()
     where lower(public.tim_fix22_canon_subject(s.subject)) = lower(v_subject)
       and s.kind = v_kind
       and public.tim_fix22_canon_grp(s.kind, s.grp) = v_grp
       and public.tim_fix22_canon_lecture(s.lecture_key) = v_lecture;
    return jsonb_build_object('ok', true, 'overwritten', true);
  end;
  return jsonb_build_object('ok', true, 'overwritten', false);
end;
$$;

-- ---------------------------------------------------------------------
-- 5) Canonicalise existing rows, then the one-lecture unique index.
--    Guarded: if legacy duplicates ever exist, the index step is
--    skipped with a notice instead of aborting the whole file (the
--    RPCs still canonical-match and lock correctly; verification at
--    the end reports the index state honestly).
-- ---------------------------------------------------------------------
do $$
declare
  v_dup int;
begin
  begin
    update public.tim_attendance_sheets s
       set subject = coalesce(public.tim_fix22_canon_subject(s.subject), s.subject),
           grp = coalesce(public.tim_fix22_canon_grp(s.kind, s.grp), s.grp),
           lecture_key = coalesce(public.tim_fix22_canon_lecture(s.lecture_key),
                                  s.lecture_key)
     where s.subject is distinct from
             coalesce(public.tim_fix22_canon_subject(s.subject), s.subject)
        or s.grp is distinct from
             coalesce(public.tim_fix22_canon_grp(s.kind, s.grp), s.grp)
        or s.lecture_key is distinct from
             coalesce(public.tim_fix22_canon_lecture(s.lecture_key), s.lecture_key);
  exception when others then
    raise notice 'tim_fix22: canonicalise existing sheets skipped: %', sqlerrm;
  end;

  select count(*) into v_dup from (
    select 1 from public.tim_attendance_sheets s
     group by lower(s.subject), s.kind, s.grp, upper(s.lecture_key)
    having count(*) > 1) d;
  if v_dup = 0 then
    execute 'create unique index if not exists tim_attendance_sheets_one_lecture_idx
               on public.tim_attendance_sheets
                  (lower(subject), kind, grp, upper(lecture_key))';
  else
    raise notice 'tim_fix22: % duplicate lecture key(s) exist; one-lecture index NOT created — resolve duplicates, then re-run this file', v_dup;
  end if;
end $$;

-- Drop the known unsafe overloads (exact signatures only).
drop function if exists public.tim_get_my_attendance(text);
drop function if exists public.tim_get_attendance_control();

-- ---------------------------------------------------------------------
-- 6) tim_save_attendance — proven caller only, doctor any-date lock
-- ---------------------------------------------------------------------
create or replace function public.tim_save_attendance(
  p_code text, p_subject text, p_kind text, p_grp text,
  p_lecture_key text, p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_role text;
  v_bound boolean;
  v_prep jsonb;
  v_store jsonb;
  v_subjects text[];
begin
  -- tim_fix22 (PHASE2-C1 binding kept; doctorClaim/actorEmail ignored)
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false,
      'error', 'an access code is required to save attendance');
  end if;
  v_actor := public.tim_fix22_resolve_code(p_code);
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Doctor, Admin or Super Admin code is required to save attendance');
  end if;
  v_role := v_actor ->> 'role';
  v_bound := coalesce((v_actor ->> 'bound')::boolean, false);
  if v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Doctor, Admin or Super Admin code is required to save attendance');
  end if;
  if v_role = 'Doctor' and not v_bound then
    -- The shared Doctor code proves "a doctor", never WHICH doctor:
    -- it cannot save (no name-claim binding any more).
    return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
  end if;
  if v_role = 'Doctor' and not public.tim_fix22_control_flag('doctor') then
    return jsonb_build_object('ok', false, 'error', 'doctor_marking_revoked');
  end if;

  v_prep := public.tim_fix22_prepare_sheet(
    p_subject, p_kind, p_grp, p_lecture_key, p_payload);
  if not coalesce((v_prep ->> 'ok')::boolean, false) then
    return v_prep;
  end if;

  if v_role = 'Doctor' then
    select coalesce(array_agg(lower(public.tim_fix22_canon_subject(x))),
                    '{}'::text[])
      into v_subjects
      from jsonb_array_elements_text(
             coalesce(v_actor -> 'subjects', '[]'::jsonb)) x
     where public.tim_fix22_canon_subject(x) is not null;
    if not (lower(v_prep ->> 'subject') = any (v_subjects)) then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
    if (v_actor ->> 'division' = 'prac' and p_kind <> 'prac')
       or (v_actor ->> 'division' = 'theo' and p_kind <> 'theo') then
      return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
    end if;
    if p_kind = 'prac' and not coalesce(
         (v_actor -> 'prac_groups') @> to_jsonb(v_prep ->> 'grp'), false) then
      return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
    end if;
    if p_kind = 'theo' and not coalesce(
         (v_actor -> 'theo_groups') @> to_jsonb(v_prep ->> 'grp'), false) then
      return jsonb_build_object('ok', false, 'error', 'doctor_group_not_allowed');
    end if;
  end if;

  v_store := public.tim_fix22_store_sheet(v_prep, v_role,
    v_actor ->> 'name', v_actor ->> 'email', v_role <> 'Doctor');
  if not coalesce((v_store ->> 'ok')::boolean, false) then
    return v_store;
  end if;
  perform public.tim_fix22_audit('attendance_save',
    (v_prep ->> 'subject') || ' ' || (v_prep ->> 'kind') || ' '
      || (v_prep ->> 'grp') || ' ' || (v_prep ->> 'lecture_key') || ' '
      || (v_prep ->> 'session_date')
      || ' present=' || jsonb_array_length(v_prep -> 'present')
      || ' absent=' || jsonb_array_length(v_prep -> 'absent')
      || case when (v_store ->> 'overwritten')::boolean
              then ' (correction)' else '' end,
    v_role, coalesce(v_actor ->> 'name', v_role), v_actor ->> 'email');
  return jsonb_build_object('ok', true, 'saved_by_role', v_role,
    'saved_by_name', coalesce(v_actor ->> 'name', v_role),
    'saved_by_email', v_actor ->> 'email',
    'session_date', v_prep ->> 'session_date',
    'subject', v_prep ->> 'subject', 'kind', v_prep ->> 'kind',
    'grp', v_prep ->> 'grp', 'lecture_key', v_prep ->> 'lecture_key',
    'overwritten', (v_store ->> 'overwritten')::boolean);
end;
$$;

-- ---------------------------------------------------------------------
-- 7) tim_get_attendance — Fix 6 doctor-scoped register, pinned
-- ---------------------------------------------------------------------
create or replace function public.tim_get_attendance(
  p_code text, p_subject text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_role text;
  v_subject text := public.tim_fix22_canon_subject(p_subject);
  v_subjects text[];
  v_items jsonb;
begin
  -- tim_fix22 (Fix 6 scoping; shared Doctor/Student/invalid -> [])
  begin
    v_actor := public.tim_fix22_resolve_code(coalesce(p_code, ''));
  exception when others then
    return '[]'::jsonb;
  end;
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return '[]'::jsonb;
  end if;
  v_role := v_actor ->> 'role';

  if v_role in ('Super Admin', 'Admin') then
    select coalesce(jsonb_agg(row_json
             order by session_date, subject, kind, grp, lecture_key),
             '[]'::jsonb)
      into v_items
      from (select jsonb_build_object(
                     'subject', s.subject, 'kind', s.kind, 'grp', s.grp,
                     'lecture_key', s.lecture_key,
                     'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
                     'payload', s.payload) as row_json,
                   s.session_date, s.subject, s.kind, s.grp, s.lecture_key
              from public.tim_attendance_sheets s
             where v_subject is null
                or lower(public.tim_fix22_canon_subject(s.subject))
                   = lower(v_subject)
             order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
             limit 5000) q;
    return v_items;
  end if;

  if v_role <> 'Doctor'
     or not coalesce((v_actor ->> 'bound')::boolean, false) then
    return '[]'::jsonb;
  end if;
  select coalesce(array_agg(lower(public.tim_fix22_canon_subject(x))),
                  '{}'::text[])
    into v_subjects
    from jsonb_array_elements_text(
           coalesce(v_actor -> 'subjects', '[]'::jsonb)) x
   where public.tim_fix22_canon_subject(x) is not null;
  if coalesce(array_length(v_subjects, 1), 0) = 0
     or (jsonb_array_length(coalesce(v_actor -> 'prac_groups', '[]'::jsonb)) = 0
         and jsonb_array_length(coalesce(v_actor -> 'theo_groups', '[]'::jsonb)) = 0) then
    return '[]'::jsonb;  -- no provable subjects/groups: fail closed
  end if;
  select coalesce(jsonb_agg(row_json
           order by session_date, subject, kind, grp, lecture_key),
           '[]'::jsonb)
    into v_items
    from (select jsonb_build_object(
                   'subject', s.subject, 'kind', s.kind, 'grp', s.grp,
                   'lecture_key', s.lecture_key,
                   'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
                   'payload', s.payload) as row_json,
                 s.session_date, s.subject, s.kind, s.grp, s.lecture_key
            from public.tim_attendance_sheets s
           where (v_subject is null
                  or lower(public.tim_fix22_canon_subject(s.subject))
                     = lower(v_subject))
             and lower(public.tim_fix22_canon_subject(s.subject))
                 = any (v_subjects)
             and ((s.kind = 'prac' and coalesce(
                     (v_actor -> 'prac_groups') @>
                       to_jsonb(public.tim_fix22_canon_grp(s.kind, s.grp)),
                     false))
               or (s.kind = 'theo' and coalesce(
                     (v_actor -> 'theo_groups') @>
                       to_jsonb(public.tim_fix22_canon_grp(s.kind, s.grp)),
                     false)))
           order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
           limit 5000) q;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- 8) Rep list / save / delete — JWT + rep_scope, correction parity
-- ---------------------------------------------------------------------
create or replace function public.tim_rep_list_attendance_sheets()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix22_rep_actor();
  v_scope text;
  v_items jsonb;
begin
  -- tim_fix22 (Fix 19 rep_scope; scopeless Rep sees nothing)
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  v_scope := v_actor ->> 'scope';
  if v_scope is null then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json
           order by session_date, subject, kind, grp, lecture_key),
           '[]'::jsonb)
    into v_items
    from (select jsonb_build_object(
                   'subject', s.subject, 'kind', s.kind, 'grp', s.grp,
                   'lecture_key', s.lecture_key,
                   'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
                   'payload', s.payload) as row_json,
                 s.session_date, s.subject, s.kind, s.grp, s.lecture_key
            from public.tim_attendance_sheets s
           where (v_scope = 'boys' and (
                    (s.kind = 'theo'
                     and public.tim_fix22_canon_grp(s.kind, s.grp) = 'B')
                    or (s.kind = 'prac'
                        and public.tim_fix22_canon_grp(s.kind, s.grp)::int
                            between 10 and 19)))
              or (v_scope = 'girls' and (
                    (s.kind = 'theo'
                     and public.tim_fix22_canon_grp(s.kind, s.grp) = 'A')
                    or (s.kind = 'prac'
                        and public.tim_fix22_canon_grp(s.kind, s.grp)::int
                            between 1 and 9)))
           order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
           limit 5000) q;
  return v_items;
end;
$$;

create or replace function public.tim_rep_save_attendance(
  p_subject text, p_kind text, p_grp text, p_lecture_key text,
  p_payload jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix22_rep_actor();
  v_scope text;
  v_grp text;
  v_prep jsonb;
  v_store jsonb;
begin
  -- tim_fix22 (Fix 19 rep_scope; Rep corrects like Admin, any date)
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Representative Google sign-in is required to save attendance');
  end if;
  if not public.tim_fix22_control_flag('rep') then
    return jsonb_build_object('ok', false, 'error', 'rep_marking_revoked');
  end if;
  v_scope := v_actor ->> 'scope';
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  v_grp := public.tim_fix22_canon_grp(p_kind, p_grp);
  if v_grp is null then
    return jsonb_build_object('ok', false, 'error',
      case when p_kind = 'theo' then 'theoretical group must be A or B'
           else 'practical group must be 1-19' end);
  end if;
  if (p_kind = 'theo' and ((v_scope = 'boys' and v_grp <> 'B')
                           or (v_scope = 'girls' and v_grp <> 'A')))
     or (p_kind = 'prac' and ((v_scope = 'boys' and v_grp::int not between 10 and 19)
                              or (v_scope = 'girls' and v_grp::int not between 1 and 9))) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;

  v_prep := public.tim_fix22_prepare_sheet(
    p_subject, p_kind, p_grp, p_lecture_key, p_payload);
  if not coalesce((v_prep ->> 'ok')::boolean, false) then
    return v_prep;
  end if;
  v_store := public.tim_fix22_store_sheet(v_prep, 'Representative',
    v_actor ->> 'name', v_actor ->> 'email', true);
  if not coalesce((v_store ->> 'ok')::boolean, false) then
    return v_store;
  end if;
  perform public.tim_fix22_audit('attendance_save',
    (v_prep ->> 'subject') || ' ' || (v_prep ->> 'kind') || ' '
      || (v_prep ->> 'grp') || ' ' || (v_prep ->> 'lecture_key') || ' '
      || (v_prep ->> 'session_date')
      || ' present=' || jsonb_array_length(v_prep -> 'present')
      || ' absent=' || jsonb_array_length(v_prep -> 'absent')
      || case when (v_store ->> 'overwritten')::boolean
              then ' (correction)' else '' end,
    'Representative', coalesce(v_actor ->> 'name', 'Representative'),
    v_actor ->> 'email');
  return jsonb_build_object('ok', true, 'saved_by_role', 'Representative',
    'saved_by_name', v_actor ->> 'name',
    'saved_by_email', v_actor ->> 'email',
    'session_date', v_prep ->> 'session_date',
    'subject', v_prep ->> 'subject', 'kind', v_prep ->> 'kind',
    'grp', v_prep ->> 'grp', 'lecture_key', v_prep ->> 'lecture_key',
    'overwritten', (v_store ->> 'overwritten')::boolean);
end;
$$;

create or replace function public.tim_rep_delete_attendance_sheet(
  p_subject text, p_kind text, p_grp text, p_lecture_key text,
  p_session_date date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix22_rep_actor();
  v_scope text;
  v_subject text := public.tim_fix22_canon_subject(p_subject);
  v_grp text;
  v_lecture text := public.tim_fix22_canon_lecture(p_lecture_key);
  v_n int;
begin
  -- tim_fix22 (NEW: Rep delete parity, JWT + rep_scope + audit)
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Representative Google sign-in is required to delete an attendance sheet');
  end if;
  v_scope := v_actor ->> 'scope';
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if v_subject is null then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  v_grp := public.tim_fix22_canon_grp(p_kind, p_grp);
  if v_grp is null then
    return jsonb_build_object('ok', false, 'error',
      case when p_kind = 'theo' then 'theoretical group must be A or B'
           else 'practical group must be 1-19' end);
  end if;
  if (p_kind = 'theo' and ((v_scope = 'boys' and v_grp <> 'B')
                           or (v_scope = 'girls' and v_grp <> 'A')))
     or (p_kind = 'prac' and ((v_scope = 'boys' and v_grp::int not between 10 and 19)
                              or (v_scope = 'girls' and v_grp::int not between 1 and 9))) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if v_lecture is null then
    return jsonb_build_object('ok', false,
      'error', 'lecture_key must be L<n> (e.g. L1)');
  end if;
  if p_session_date is null then
    return jsonb_build_object('ok', false, 'error', 'session_date is required');
  end if;
  delete from public.tim_attendance_sheets s
   where lower(public.tim_fix22_canon_subject(s.subject)) = lower(v_subject)
     and s.kind = p_kind
     and public.tim_fix22_canon_grp(s.kind, s.grp) = v_grp
     and public.tim_fix22_canon_lecture(s.lecture_key) = v_lecture
     and s.session_date = p_session_date;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    perform public.tim_fix22_audit('attendance_delete',
      v_subject || ' ' || p_kind || ' ' || v_grp || ' ' || v_lecture
        || ' ' || to_char(p_session_date, 'YYYY-MM-DD'),
      'Representative', coalesce(v_actor ->> 'name', 'Representative'),
      v_actor ->> 'email');
  end if;
  return jsonb_build_object('ok', true, 'deleted', v_n);
end;
$$;

-- ---------------------------------------------------------------------
-- 9) Admin/SA delete (§66, canonical match + audit)
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_attendance_sheet(
  p_code text, p_subject text, p_kind text, p_grp text,
  p_lecture_key text, p_session_date date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_subject text := public.tim_fix22_canon_subject(p_subject);
  v_grp text;
  v_lecture text := public.tim_fix22_canon_lecture(p_lecture_key);
  v_n int;
begin
  -- tim_fix22 (§66 Admin/SA delete; canonical key match)
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false,
      'error', 'an access code is required to delete an attendance sheet');
  end if;
  v_actor := public.tim_fix22_resolve_code(p_code);
  if not coalesce((v_actor ->> 'ok')::boolean, false)
     or (v_actor ->> 'role') not in ('Admin', 'Super Admin')
     or coalesce((v_actor ->> 'bound')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: an Admin or Super Admin code is required to delete an attendance sheet');
  end if;
  if v_subject is null then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  if p_session_date is null then
    return jsonb_build_object('ok', false, 'error', 'session_date is required');
  end if;
  v_grp := public.tim_fix22_canon_grp(p_kind, p_grp);
  if v_grp is not null and v_lecture is not null then
    delete from public.tim_attendance_sheets s
     where lower(public.tim_fix22_canon_subject(s.subject)) = lower(v_subject)
       and s.kind = p_kind
       and public.tim_fix22_canon_grp(s.kind, s.grp) = v_grp
       and public.tim_fix22_canon_lecture(s.lecture_key) = v_lecture
       and s.session_date = p_session_date;
  else
    -- Legacy junk key (out-of-range grp / non-L lecture): exact match
    -- so an Admin can still remove the row.
    delete from public.tim_attendance_sheets s
     where s.subject = btrim(coalesce(p_subject, ''))
       and s.kind = p_kind
       and s.grp = btrim(coalesce(p_grp, ''))
       and s.lecture_key = btrim(coalesce(p_lecture_key, ''))
       and s.session_date = p_session_date;
  end if;
  get diagnostics v_n = row_count;
  if v_n > 0 then
    perform public.tim_fix22_audit('attendance_delete',
      v_subject || ' ' || p_kind || ' ' || coalesce(v_grp, btrim(p_grp))
        || ' ' || coalesce(v_lecture, btrim(p_lecture_key))
        || ' ' || to_char(p_session_date, 'YYYY-MM-DD'),
      v_actor ->> 'role', coalesce(v_actor ->> 'name', v_actor ->> 'role'),
      v_actor ->> 'email');
  end if;
  return jsonb_build_object('ok', true, 'deleted', v_n);
end;
$$;

-- ---------------------------------------------------------------------
-- 10) tim_get_my_attendance — caller-bound, Fix 8 derivation restored
-- ---------------------------------------------------------------------
create or replace function public.tim_get_my_attendance(
  p_reg_id text, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_student record;
  v_n int;
  v_prac text;
  v_theo text;
  v_today date;
  v_entries jsonb;
  v_held jsonb;
  v_held_by_date jsonb;
  v_today_subjects jsonb;
  v_email text;
  v_linked text;
  v_active boolean;
  v_allowed boolean := false;
begin
  -- tim_fix22 (Fix 8 theo derivation + held_by_date; unknown -> '')
  if v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
  end if;

  -- SA/Admin code may read any student's summary (panel path).
  if p_code is not null and length(btrim(p_code)) > 0 then
    begin
      if public.tim_validate_code(btrim(p_code))
           in ('Super Admin', 'Admin') then
        v_allowed := true;
      end if;
    exception when others then
      v_allowed := false;
    end;
  end if;

  -- Google JWT whose ACTIVE row is linked to this reg_id.
  if not v_allowed then
    begin
      v_email := nullif(lower(btrim(coalesce(auth.jwt() ->> 'email', ''))), '');
    exception when others then
      v_email := null;
    end;
    if v_email is not null then
      begin
        select g.linked_student_id, g.active into v_linked, v_active
          from public.tim_google_users g
         where lower(btrim(g.email)) = v_email;
        if found and v_active is distinct from false
           and btrim(coalesce(v_linked, '')) = v_reg then
          v_allowed := true;
        end if;
      exception when others then
        v_allowed := false;
      end;
    end if;
  end if;

  -- Personal code of the ONE active Google row linked to this reg_id.
  -- Duplicate links fail closed (never an arbitrary limit-1 row).
  if not v_allowed and p_code is not null and length(btrim(p_code)) > 0 then
    begin
      select count(*) into v_n from public.tim_google_users g
       where btrim(coalesce(g.linked_student_id, '')) = v_reg
         and g.active is distinct from false;
      if v_n = 1 then
        select g.email into v_email from public.tim_google_users g
         where btrim(coalesce(g.linked_student_id, '')) = v_reg
           and g.active is distinct from false;
        if v_email is not null
           and public.tim_validate_student_code(v_email, p_code) then
          v_allowed := true;
        end if;
      end if;
    exception when others then
      v_allowed := false;
    end;
  end if;
  if not v_allowed then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;

  select count(*) into v_n from public.tim_students s
   where btrim(s.reg_id) = v_reg;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group,
         s.batch, s.gender
    into v_student
    from public.tim_students s
   where btrim(s.reg_id) = v_reg;

  v_prac := public.tim_fix22_canon_grp('prac',
    coalesce(nullif(btrim(coalesce(v_student.prac_group, '')), ''),
             nullif(btrim(coalesce(v_student.group_name, '')), '')));
  v_theo := public.tim_fix22_theo_letter(v_student.theo_group,
              v_prac::int, v_student.gender);
  v_today := (now() at time zone 'Asia/Aden')::date;

  -- Entries: scoped exactly like held (own prac grp / own theo
  -- letter), own mark only, one row per distinct lecture.
  select coalesce(jsonb_agg(e order by e.session_date desc, e.subject,
                                     e.lecture_key), '[]'::jsonb)
    into v_entries
    from (select distinct on (lower(public.tim_fix22_canon_subject(sh.subject)),
                              sh.kind,
                              coalesce(public.tim_fix22_canon_grp(sh.kind, sh.grp), sh.grp),
                              coalesce(public.tim_fix22_canon_lecture(sh.lecture_key),
                                       upper(sh.lecture_key)))
                 sh.subject as subject, sh.kind as kind, sh.grp as grp,
                 sh.lecture_key as lecture_key,
                 coalesce(sh.payload ->> 'lectureTitle', '') as lecture_title,
                 to_char(sh.session_date, 'YYYY-MM-DD') as session_date,
                 case when exists (
                        select 1
                          from jsonb_array_elements(
                                 case when jsonb_typeof(sh.payload -> 'present') = 'array'
                                      then sh.payload -> 'present'
                                      else '[]'::jsonb end) t(k)
                         where jsonb_typeof(t.k) = 'string'
                           and public.tim_fix22_fold_nospace(
                                 split_part(t.k #>> '{}', '|', 2))
                               = public.tim_fix22_fold_nospace(v_student.name)
                           and (sh.kind = 'theo'
                                or public.tim_fix22_canon_grp(
                                     'prac', substring(split_part(t.k #>> '{}', '|', 1) from 2))
                                   = v_prac))
                      then 'P' else 'A' end as status
            from public.tim_attendance_sheets sh
           where ((sh.kind = 'prac' and v_prac is not null
                   and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_prac)
               or (sh.kind = 'theo' and v_theo <> ''
                   and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_theo))
             and (exists (
                    select 1
                      from jsonb_array_elements(
                             case when jsonb_typeof(sh.payload -> 'present') = 'array'
                                  then sh.payload -> 'present'
                                  else '[]'::jsonb end) t(k)
                     where jsonb_typeof(t.k) = 'string'
                       and public.tim_fix22_fold_nospace(
                             split_part(t.k #>> '{}', '|', 2))
                           = public.tim_fix22_fold_nospace(v_student.name)
                       and (sh.kind = 'theo'
                            or public.tim_fix22_canon_grp(
                                 'prac', substring(split_part(t.k #>> '{}', '|', 1) from 2))
                               = v_prac))
               or exists (
                    select 1
                      from jsonb_array_elements(
                             case when jsonb_typeof(sh.payload -> 'absent') = 'array'
                                  then sh.payload -> 'absent'
                                  else '[]'::jsonb end) t(k)
                     where jsonb_typeof(t.k) = 'string'
                       and public.tim_fix22_fold_nospace(
                             split_part(t.k #>> '{}', '|', 2))
                           = public.tim_fix22_fold_nospace(v_student.name)
                       and (sh.kind = 'theo'
                            or public.tim_fix22_canon_grp(
                                 'prac', substring(split_part(t.k #>> '{}', '|', 1) from 2))
                               = v_prac)))
           order by lower(public.tim_fix22_canon_subject(sh.subject)),
                    sh.kind,
                    coalesce(public.tim_fix22_canon_grp(sh.kind, sh.grp), sh.grp),
                    coalesce(public.tim_fix22_canon_lecture(sh.lecture_key),
                             upper(sh.lecture_key)),
                    sh.session_date desc, sh.updated_at desc) e;

  -- Held: DISTINCT lectures per subject in the student's scope.
  select coalesce(jsonb_object_agg(h.subject, h.n), '{}'::jsonb)
    into v_held
    from (select min(d.subject) as subject, count(*)::int as n
            from (select distinct
                         lower(public.tim_fix22_canon_subject(sh.subject)) as skey,
                         sh.subject, sh.kind,
                         coalesce(public.tim_fix22_canon_grp(sh.kind, sh.grp),
                                  sh.grp) as grp,
                         coalesce(public.tim_fix22_canon_lecture(sh.lecture_key),
                                  upper(sh.lecture_key)) as lecture
                    from public.tim_attendance_sheets sh
                   where (sh.kind = 'prac' and v_prac is not null
                          and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_prac)
                      or (sh.kind = 'theo' and v_theo <> ''
                          and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_theo)) d
           group by d.skey) h;

  -- Held by date: distinct lectures per subject per session_date.
  select coalesce(jsonb_object_agg(s.subject, s.by_date), '{}'::jsonb)
    into v_held_by_date
    from (select min(d.subject) as subject,
                 jsonb_object_agg(to_char(d.session_date, 'YYYY-MM-DD'),
                                  d.n) as by_date
            from (select d2.skey, min(d2.subject) as subject,
                         d2.session_date, count(*)::int as n
                    from (select distinct
                                 lower(public.tim_fix22_canon_subject(sh.subject)) as skey,
                                 sh.subject, sh.session_date, sh.kind,
                                 coalesce(public.tim_fix22_canon_grp(sh.kind, sh.grp),
                                          sh.grp) as grp,
                                 coalesce(public.tim_fix22_canon_lecture(sh.lecture_key),
                                          upper(sh.lecture_key)) as lecture
                            from public.tim_attendance_sheets sh
                           where sh.session_date is not null
                             and ((sh.kind = 'prac' and v_prac is not null
                                   and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_prac)
                               or (sh.kind = 'theo' and v_theo <> ''
                                   and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_theo))) d2
                   group by d2.skey, d2.session_date) d
           group by d.skey) s;

  select coalesce(jsonb_agg(distinct sh.subject order by sh.subject),
                  '[]'::jsonb)
    into v_today_subjects
    from public.tim_attendance_sheets sh
   where sh.session_date = v_today
     and ((sh.kind = 'prac' and v_prac is not null
           and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_prac)
       or (sh.kind = 'theo' and v_theo <> ''
           and public.tim_fix22_canon_grp(sh.kind, sh.grp) = v_theo));

  return jsonb_build_object(
    'ok', true,
    'student', jsonb_build_object(
      'name', v_student.name,
      'reg_id', v_student.reg_id,
      'prac_group', coalesce(v_prac, ''),
      'theo_group', v_theo,
      'theo_label', case when v_theo = 'B' then 'Group B – العيال'
                         when v_theo = 'A' then 'Group A – البنات'
                         else '' end,
      'batch', coalesce(v_student.batch, ''),
      'gender', coalesce(v_student.gender, '')),
    'today_date', to_char(v_today, 'YYYY-MM-DD'),
    'entries', v_entries,
    'held', v_held,
    'held_by_date', v_held_by_date,
    'today_subjects', v_today_subjects);
end;
$$;

-- ---------------------------------------------------------------------
-- 11) Control RPCs — flags fail closed; set is Admin/SA only
-- ---------------------------------------------------------------------
create or replace function public.tim_get_attendance_control(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_doc boolean := false;
  v_rep boolean := false;
  v_at timestamptz;
begin
  -- tim_fix22 (any valid code incl. student: the client fetches the
  -- flags on gate sign-in for every role — see header note)
  v_actor := public.tim_fix22_resolve_code(coalesce(p_code, ''));
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  begin
    select c.doctor_can_mark, c.rep_can_mark, c.updated_at
      into v_doc, v_rep, v_at
      from public.tim_attendance_control c
     where c.id = 1;
    if not found then v_doc := false; v_rep := false; v_at := null; end if;
  exception when others then
    v_doc := false; v_rep := false; v_at := null;
  end;
  return jsonb_build_object(
    'doctor_can_mark', coalesce(v_doc, false),
    'rep_can_mark', coalesce(v_rep, false),
    'updated_at', case when v_at is null then null
                       else to_char(v_at at time zone 'UTC',
                                    'YYYY-MM-DD"T"HH24:MI:SS"Z"') end);
end;
$$;

create or replace function public.tim_set_attendance_control(
  p_code text, p_doctor_can_mark boolean, p_rep_can_mark boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_role text;
begin
  -- tim_fix22 (§66 Admin/SA only + audit)
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false,
      'error', 'an access code is required to change attendance permissions');
  end if;
  v_actor := public.tim_fix22_resolve_code(p_code);
  v_role := v_actor ->> 'role';
  if not coalesce((v_actor ->> 'ok')::boolean, false)
     or v_role not in ('Admin', 'Super Admin')
     or coalesce((v_actor ->> 'bound')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: an Admin or Super Admin code is required to change attendance permissions');
  end if;
  if p_doctor_can_mark is null or p_rep_can_mark is null then
    return jsonb_build_object('ok', false,
      'error', 'both permission flags are required');
  end if;
  insert into public.tim_attendance_control
    (id, doctor_can_mark, rep_can_mark, updated_at, updated_by)
  values (1, p_doctor_can_mark, p_rep_can_mark, now(), v_role)
  on conflict (id) do update
    set doctor_can_mark = excluded.doctor_can_mark,
        rep_can_mark = excluded.rep_can_mark,
        updated_at = excluded.updated_at,
        updated_by = excluded.updated_by;
  perform public.tim_fix22_audit('attendance_control',
    'doctor_can_mark=' || p_doctor_can_mark
      || ' rep_can_mark=' || p_rep_can_mark,
    v_role, coalesce(v_actor ->> 'name', v_role), v_actor ->> 'email');
  return jsonb_build_object('ok', true,
    'doctor_can_mark', p_doctor_can_mark,
    'rep_can_mark', p_rep_can_mark,
    'updated_at', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'updated_by', v_role);
end;
$$;

create or replace function public.tim_rep_get_attendance_control()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix22_rep_actor();
  v_doc boolean := false;
  v_rep boolean := false;
  v_at timestamptz;
begin
  -- tim_fix22 (Rep JWT flags; missing singleton -> false/false)
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false,
      'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  begin
    select c.doctor_can_mark, c.rep_can_mark, c.updated_at
      into v_doc, v_rep, v_at
      from public.tim_attendance_control c
     where c.id = 1;
    if not found then v_doc := false; v_rep := false; v_at := null; end if;
  exception when others then
    v_doc := false; v_rep := false; v_at := null;
  end;
  return jsonb_build_object(
    'doctor_can_mark', coalesce(v_doc, false),
    'rep_can_mark', coalesce(v_rep, false),
    'updated_at', case when v_at is null then null
                       else to_char(v_at at time zone 'UTC',
                                    'YYYY-MM-DD"T"HH24:MI:SS"Z"') end);
end;
$$;

-- ---------------------------------------------------------------------
-- 12) Grants: the 10 RPCs to anon/authenticated (the code/JWT inside
--     is the authorization, as before). Internal helpers are revoked
--     from public/anon/authenticated — only the SECURITY DEFINER
--     RPCs above (running as owner) may call them.
-- ---------------------------------------------------------------------
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_get_attendance(text, text) to anon, authenticated;
grant execute on function public.tim_rep_list_attendance_sheets() to anon, authenticated;
grant execute on function public.tim_rep_save_attendance(text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_delete_attendance_sheet(text, text, text, text, text, date) to anon, authenticated;
grant execute on function public.tim_rep_delete_attendance_sheet(text, text, text, text, date) to anon, authenticated;
grant execute on function public.tim_get_my_attendance(text, text) to anon, authenticated;
grant execute on function public.tim_get_attendance_control(text) to anon, authenticated;
grant execute on function public.tim_set_attendance_control(text, boolean, boolean) to anon, authenticated;
grant execute on function public.tim_rep_get_attendance_control() to anon, authenticated;

revoke execute on function public.tim_fix22_canon_subject(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_canon_grp(text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_canon_lecture(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_fold(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_fold_nospace(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_theo_letter(text, int, text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_parse_prac_groups(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_parse_theo_groups(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_audit(text, text, text, text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_control_flag(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_resolve_code(text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_rep_actor() from public, anon, authenticated;
revoke execute on function public.tim_fix22_roster() from public, anon, authenticated;
revoke execute on function public.tim_fix22_validate_marks(jsonb, text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix22_prepare_sheet(text, text, text, text, jsonb) from public, anon, authenticated;
revoke execute on function public.tim_fix22_store_sheet(jsonb, text, text, text, boolean) from public, anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; every row must read pass = true).
-- Expected: 10 attendance functions (9 pinned + Rep delete), each
-- carrying the tim_fix22 marker; no unsafe overloads; canonical
-- helpers behave; 0 duplicate lectures; grp values canonical;
-- control singleton = 1 row; one-lecture index present; bogus code
-- reads [] and cannot save (the bogus save writes nothing).
-- =====================================================================
select check_name, expected, actual, pass from (
  select 'function_inventory' as check_name, '10' as expected,
         count(*)::text as actual, count(*) = 10 as pass
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('tim_save_attendance', 'tim_get_attendance',
       'tim_rep_list_attendance_sheets', 'tim_rep_save_attendance',
       'tim_delete_attendance_sheet', 'tim_rep_delete_attendance_sheet',
       'tim_get_my_attendance', 'tim_get_attendance_control',
       'tim_set_attendance_control', 'tim_rep_get_attendance_control')
  union all
  select 'fix22_markers', '10', count(*)::text, count(*) = 10
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('tim_save_attendance', 'tim_get_attendance',
       'tim_rep_list_attendance_sheets', 'tim_rep_save_attendance',
       'tim_delete_attendance_sheet', 'tim_rep_delete_attendance_sheet',
       'tim_get_my_attendance', 'tim_get_attendance_control',
       'tim_set_attendance_control', 'tim_rep_get_attendance_control')
     and position('tim_fix22' in pg_get_functiondef(p.oid)) > 0
  union all
  select 'unsafe_overloads_absent', '0', count(*)::text, count(*) = 0
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and ((p.proname = 'tim_get_my_attendance' and p.pronargs = 1)
       or (p.proname = 'tim_get_attendance_control' and p.pronargs = 0))
  union all
  select 'canon_grp_prac_05', '5',
         public.tim_fix22_canon_grp('prac', '05'),
         public.tim_fix22_canon_grp('prac', '05') = '5'
  union all
  select 'canon_grp_theo_a', 'A',
         public.tim_fix22_canon_grp('theo', ' a '),
         public.tim_fix22_canon_grp('theo', ' a ') = 'A'
  union all
  select 'canon_grp_out_of_range', 'null',
         coalesce(public.tim_fix22_canon_grp('prac', '20'), 'null'),
         public.tim_fix22_canon_grp('prac', '20') is null
  union all
  select 'canon_lecture_l01', 'L1',
         public.tim_fix22_canon_lecture('l01'),
         public.tim_fix22_canon_lecture('l01') = 'L1'
  union all
  select 'theo_letter_fold_girl', 'A',
         public.tim_fix22_theo_letter(null, null, 'انثى'),
         public.tim_fix22_theo_letter(null, null, 'انثى') = 'A'
  union all
  select 'theo_letter_unknown', '(empty)',
         coalesce(nullif(public.tim_fix22_theo_letter(null, null, null), ''),
                  '(empty)'),
         public.tim_fix22_theo_letter(null, null, null) = ''
  union all
  select 'duplicate_lectures', '0', count(*)::text, count(*) = 0
    from (select 1 from public.tim_attendance_sheets s
           group by lower(s.subject), s.kind, s.grp, upper(s.lecture_key)
          having count(*) > 1) d
  union all
  select 'grp_values_canonical', 'all canonical',
         coalesce((select string_agg(distinct kind || ':' || grp, ', '
                                      order by kind || ':' || grp)
                     from public.tim_attendance_sheets), '(no sheets)'),
         not exists (select 1 from public.tim_attendance_sheets s
                      where public.tim_fix22_canon_grp(s.kind, s.grp)
                            is distinct from s.grp)
  union all
  select 'control_singleton', '1', count(*)::text, count(*) = 1
    from public.tim_attendance_control where id = 1
  union all
  select 'one_lecture_index', 'present',
         case when exists (select 1 from pg_indexes
                            where schemaname = 'public'
                              and indexname =
                                'tim_attendance_sheets_one_lecture_idx')
              then 'present' else 'MISSING' end,
         exists (select 1 from pg_indexes
                  where schemaname = 'public'
                    and indexname = 'tim_attendance_sheets_one_lecture_idx')
  union all
  select 'saved_by_columns', '3', count(*)::text, count(*) = 3
    from information_schema.columns
   where table_schema = 'public' and table_name = 'tim_attendance_sheets'
     and column_name in ('saved_by_role', 'saved_by_name', 'saved_by_email')
  union all
  select 'bogus_code_get_attendance', '[]',
         public.tim_get_attendance('fix22-bogus-code', null)::text,
         public.tim_get_attendance('fix22-bogus-code', null) = '[]'::jsonb
  union all
  select 'bogus_code_save_refused', 'ok=false',
         coalesce((public.tim_save_attendance('fix22-bogus-code',
             'Pathology', 'theo', 'B', 'L1',
             '{"present":[],"absent":[],"sessionDate":"2026-12-01"}'::jsonb)
           ->> 'ok'), 'null'),
         coalesce((public.tim_save_attendance('fix22-bogus-code',
             'Pathology', 'theo', 'B', 'L1',
             '{"present":[],"absent":[],"sessionDate":"2026-12-01"}'::jsonb)
           ->> 'ok')::boolean, true) = false
) checks;
