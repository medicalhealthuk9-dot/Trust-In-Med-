-- =====================================================================
-- TRUST IN MED — Security (§70): the deep-audit fix build (2026-12-05).
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med),
-- AFTER tim_doctor_cards69.sql (this file supersedes that file's
-- tim_save_attendance / tim_publish_doctor_plans and the base
-- tim_attendance.sql read functions — see the warning at the bottom).
--
-- What this file does (audit references:
-- ~/workspace/reports/SECURITY-STATIC-AUDIT-2026-12-05.md and
-- AUDIT-FINDINGS-LIVE.md):
--
--  F-01 (CRITICAL) — tim_get_code_hashes is DROPPED. It returned all
--    four role-code hashes to anyone holding the app's public key,
--    and the codes are weak enough to recover offline in seconds.
--    The §70 client never calls it: gate validation is server-only
--    via tim_validate_code, and the boot check uses tim_codes_info
--    (version + timestamp only, no code material).
--
--  F-04 — tim_get_attendance now REQUIRES a valid role code
--    (tim_get_attendance(p_code, p_subject)): any role proven by
--    tim_validate_code, or a doctor account code. An invalid or
--    missing code returns an EMPTY array '[]' — the register is no
--    longer downloadable with the bare public key. The old
--    one-argument signature is DROPPED in this file (deploy order:
--    publish the §70 client first, then run this file; in the
--    window between, old clients' attendance reads fail closed).
--    tim_get_roster_overrides gets the same treatment (roster names
--    ride the same channel): tim_get_roster_overrides(p_code),
--    old zero-argument signature dropped, invalid code → '[]'.
--
--  F-06 + F-13 — tim_save_attendance and tim_publish_doctor_plans
--    are REPLACED with the §69 definitions plus marked §70 blocks:
--    a Doctor ROLE-code caller with NO valid binding (no §67
--    account code, no valid §69 doctorClaim / account-named plan
--    publish) is refused with {ok:false,
--    error:'doctor_card_required'} once at least one ACTIVE doctor
--    account exists. While zero active accounts exist, the legacy
--    generic-Doctor behaviour is preserved (bootstrap). Deleting
--    every marked §70 block reproduces the §69 definitions
--    byte-for-byte — mechanically verified by smoke_security70.js.
--
-- Security posture — identical to the earlier files: SECURITY
-- DEFINER everywhere, search_path pinned, tables keep RLS with NO
-- policies.
-- =====================================================================

-- ---------------------------------------------------------------------
-- F-01: the hash oracle is gone. (No replacement: the client uses
-- tim_codes_info for its boot check and tim_validate_code for the
-- gate — neither exposes code material.)
-- ---------------------------------------------------------------------
drop function if exists public.tim_get_code_hashes();

-- ---------------------------------------------------------------------
-- F-04: attendance reads require a valid role code.
-- The old tim_get_attendance(text) signature is dropped first so
-- PostgREST can never resolve an ambiguous overload.
-- ---------------------------------------------------------------------
drop function if exists public.tim_get_attendance(text);

create or replace function public.tim_get_attendance(
  p_code    text,
  p_subject text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
  v_role  text;
  v_ok    boolean := false;
begin
  -- §70 (F-04): the caller must prove SOME role — a role code via
  -- tim_validate_code, or a doctor account code (§67). Anything
  -- else (including the bare public key with no code) gets an
  -- empty array, indistinguishable from "no sheets yet".
  if p_code is not null and length(trim(p_code)) > 0 then
    v_role := public.tim_validate_code(trim(p_code));
    if v_role is not null then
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
  end if;
  if not v_ok then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by session_date, subject, kind, grp, lecture_key), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'subject',      s.subject,
               'kind',         s.kind,
               'grp',          s.grp,
               'lecture_key',  s.lecture_key,
               'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
               'payload',      s.payload
             ) as row_json,
             s.session_date as session_date,
             s.subject as subject, s.kind as kind, s.grp as grp, s.lecture_key as lecture_key
        from public.tim_attendance_sheets s
       where p_subject is null or s.subject = p_subject
       order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
       limit 5000
    ) q;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- F-04 (same treatment): roster-override reads require a code.
-- ---------------------------------------------------------------------
drop function if exists public.tim_get_roster_overrides();

create or replace function public.tim_get_roster_overrides(
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
  v_role  text;
  v_ok    boolean := false;
begin
  if p_code is not null and length(trim(p_code)) > 0 then
    v_role := public.tim_validate_code(trim(p_code));
    if v_role is not null then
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
  end if;
  if not v_ok then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by created_at, id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'action',     o.action,
               'data',       o.data,
               'created_at', o.created_at
             ) as row_json,
             o.created_at as created_at,
             o.id as id
        from public.tim_roster_overrides o
       order by o.created_at, o.id
       limit 5000
    ) q;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_save_attendance — REPLACED (the §69 definition, verbatim,
-- plus the §70 card-required block marked inline. Deleting every
-- marked §70 block reproduces the §69 function byte-for-byte
-- — mechanically verified by smoke_security70.js.)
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
  -- §69 BEGIN (card-claim declarations)
  v_claim_name text;              -- §69: payload.doctorClaim (Doctor role-code saves only)
  v_claim      boolean := false;  -- §69: true once a claim resolved to an active account
  -- §69 END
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
  -- §69 BEGIN (card claim resolution): the caller proved the shared
  -- Doctor ROLE code (v_bound is false — a private account code would
  -- have set it in the §67 block above) and the payload names a CARD
  -- in payload.doctorClaim. An ACTIVE account with that name turns
  -- this save into a claim-bound one: the account identity is loaded
  -- into the §67 variables and v_bound is set, so the §66 revocation
  -- check below (it keys on v_role = 'Doctor'), the §67 subject /
  -- division scope block, the fix63 saved-sheet lock and the §67
  -- savedBy force-stamp all apply to the claim EXACTLY as they do to
  -- a private-code login. A claim naming NO active account is
  -- refused outright (doctor_card_not_found) — it never degrades
  -- into a generic save. An absent or empty claim changes nothing:
  -- the legacy generic-Doctor behaviour is untouched.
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
  -- §69 END
  -- §70 BEGIN (card required — F-13/F-06): a Doctor ROLE-code
  -- caller who is NOT bound (no §67 account code resolved above,
  -- no valid §69 card claim) may no longer save as a generic
  -- doctor once at least one ACTIVE doctor account exists: he
  -- must pick his card (which binds the save to the card's scope)
  -- or enter with his private account code. While ZERO active
  -- accounts exist, the legacy generic-Doctor bootstrap behaviour
  -- is preserved. Admin / Super Admin callers never reach this
  -- block (v_role is not 'Doctor' for them). The existence probe
  -- fails OPEN to legacy behaviour if the accounts table is
  -- somehow unavailable.
  if v_role = 'Doctor' and not v_bound then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
  end if;
  -- §70 END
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
  -- §69 BEGIN (the claim is a credential, never data): doctorClaim is
  -- removed from the payload that is about to be stored — for the
  -- claim-bound saves resolved above, and for Admin / Super Admin
  -- saves that happen to carry one (for them the field is ignored,
  -- but it is never persisted either).
  v_payload := v_payload - 'doctorClaim';
  -- §69 END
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
-- tim_publish_doctor_plans — REPLACED (the §69 definition,
-- verbatim, plus the §70 card-required block marked inline.
-- Deleting the marked §70 block reproduces the §69 function
-- byte-for-byte — mechanically verified by smoke_security70.js.)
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
  -- §69 BEGIN (card-claim declarations)
  v_claim_subjects jsonb;          -- §69: subjects of the account p_doctor names (role-code claim path)
  v_claim_found    boolean := false; -- §69: an active account with that name exists
  v_plan           jsonb;          -- §69: one plan being checked
  v_plan_subject   text;           -- §69: that plan's subject (null / '' = unscoped, allowed)
  -- §69 END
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
  -- §69 BEGIN (card-claim plan subjects): the caller proved the
  -- shared Doctor ROLE code (the §67 block above did not run —
  -- v_acct_name is null) and p_doctor names an ACTIVE doctor
  -- account: this publish is a CARD claim, so every plan carrying
  -- a subject must carry one of the account's subjects. A plan
  -- with no subject is unscoped and allowed. When p_doctor names
  -- no active account, nothing changes (legacy generic publish).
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
  -- §69 END
  -- §70 BEGIN (card required — F-13/F-06): a Doctor ROLE-code
  -- publish whose p_doctor names NO active account (the §69 block
  -- above left v_claim_found false — so this is neither a §67
  -- account-code publish nor a §69 card claim) is refused once at
  -- least one ACTIVE doctor account exists: plans must be
  -- published under a real card, never under a free-text name.
  -- Zero active accounts → legacy bootstrap behaviour. The probe
  -- fails OPEN to legacy behaviour if the table is unavailable.
  if v_role = 'Doctor' and v_acct_name is null and not v_claim_found then
    begin
      if exists (select 1 from public.tim_doctor_accounts a where a.active) then
        return jsonb_build_object('ok', false, 'error', 'doctor_card_required');
      end if;
    exception when others then
      null;
    end;
  end if;
  -- §70 END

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

grant execute on function public.tim_get_attendance(text, text)        to anon, authenticated;
grant execute on function public.tim_get_roster_overrides(text)         to anon, authenticated;
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb)              to anon, authenticated;

-- =====================================================================
-- WARNING — RUN ORDER: this file DROPS tim_get_code_hashes and the
-- old read signatures, and REPLACES tim_save_attendance /
-- tim_publish_doctor_plans (the §69 versions). Deploy order:
--   1) publish the §70 client build FIRST (it validates codes
--      server-only, sends p_code on attendance/roster reads, and
--      hard-gates the Doctor portal behind the card picker);
--   2) then run THIS file.
-- In the window between the two, attendance reads from the new
-- client fail closed (the old-signature call does not resolve) and
-- the sections show their calm "not activated" note — no data is
-- exposed or lost. If tim_doctor_cards69.sql (or anything it
-- supersedes) is ever re-run later, re-run THIS file after it, or
-- the §70 card-required rule silently stops being enforced.
-- Fresh-project order: tim_access_codes.sql → tim_codes_info.sql →
-- tim_attendance.sql → tim_attendance_fix63.sql →
-- tim_attendance_control66.sql → tim_doctor_plans.sql →
-- tim_lecture_files.sql → tim_doctor_accounts67.sql →
-- tim_doctor_cards69.sql → tim_security70.sql (THIS FILE, LAST).
-- =====================================================================
