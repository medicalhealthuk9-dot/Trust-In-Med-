-- =====================================================================
-- TRUST IN MED — Doctor Cards (§69): the owner's chosen entry model
-- (2026-12-05, correcting §67's gate model).
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med),
-- AFTER tim_doctor_accounts67.sql (this file supersedes that file's
-- replacements of tim_save_attendance and tim_publish_doctor_plans —
-- see the warning at the bottom).
--
-- Owner design (2026-12-05):
--  * Doctors enter at the gate with the SHARED Doctor role code, as
--    before §67 — NOT with private codes. Inside, the doctor picks
--    his CARD (one card per doctor account: name + subjects +
--    division, managed by the owner / Admin / Super Admin AND by
--    the Representative) and the session binds to that card with the
--    full §67 binding (his subjects and division only).
--  * The binding is enforced HERE, on the server: a Doctor role-code
--    save whose payload names a card in payload.doctorClaim is
--    treated EXACTLY like a §67 private-code login — the §66
--    revocation flag, the subject scope (else
--    doctor_subject_not_allowed), the division scope (else
--    doctor_division_not_allowed), the fix63 saved-sheet lock, and
--    savedBy force-stamped with the account name. A claim naming no
--    ACTIVE account is refused (doctor_card_not_found) and never
--    degrades into a generic save; the claim field itself is
--    stripped from the stored payload for every caller.
--  * Plan publishing works the same way: a Doctor role-code publish
--    whose p_doctor names an active account may only carry plans
--    whose subjects belong to that account.
--  * tim_list_doctor_cards feeds the in-app card picker: it returns
--    the ACTIVE accounts' {name, subjects, division} — never codes
--    or hashes — to Doctor / Admin / Super Admin role codes and to
--    doctor account codes.
--  * §67's private-code gate entry is UNCHANGED and keeps working
--    as an additional path (tim_doctor_login and every §67 account
--    resolution below are preserved verbatim).
--
-- Security posture — identical to the earlier files: every function
-- is SECURITY DEFINER with search_path pinned; the accounts table
-- keeps RLS with NO policies (see tim_doctor_accounts67.sql).
-- =====================================================================

-- ---------------------------------------------------------------------
-- Doctor cards for the in-app picker. The caller must prove a
-- Doctor / Admin / Super Admin ROLE code, or a doctor ACCOUNT code
-- (§67). Returns {ok:true, cards:[{name, subjects, division}]} for
-- ACTIVE accounts only — codes and hashes NEVER leave the server.
-- ---------------------------------------------------------------------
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
                 'name',     a.name,
                 'subjects', a.subjects,
                 'division', a.division
               ) order by a.name)
        from public.tim_doctor_accounts a
       where a.active
    ), '[]'::jsonb)
  );
end;
$$;

-- ---------------------------------------------------------------------
-- tim_save_attendance — REPLACED (this is the §67 definition,
-- verbatim, plus the §69 card-claim blocks marked inline. Deleting
-- every marked §69 block reproduces the §67 function byte-for-byte
-- — mechanically verified by smoke_doctor_cards69.js.)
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
-- tim_publish_doctor_plans — REPLACED (this is the §67 definition,
-- verbatim, plus the §69 card-claim blocks marked inline. Deleting
-- every marked §69 block reproduces the §67 function byte-for-byte
-- — mechanically verified by smoke_doctor_cards69.js.)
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

grant execute on function public.tim_list_doctor_cards(text)                                          to anon, authenticated;
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb)             to anon, authenticated;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb)                          to anon, authenticated;

-- =====================================================================
-- WARNING — RUN ORDER: this file REPLACES tim_save_attendance and
-- tim_publish_doctor_plans (the §67 versions). If
-- tim_doctor_accounts67.sql (or anything it supersedes) is re-run
-- later, run THIS file again afterwards, or the card-claim binding
-- silently stops being enforced server-side (the picker would
-- still scope the doctor in the UI, but a Doctor role-code save
-- naming another doctor's card — or a subject outside the claimed
-- card — would land as a generic save). Fresh-project order:
-- tim_access_codes.sql → tim_attendance.sql →
-- tim_attendance_fix63.sql → tim_attendance_control66.sql →
-- tim_doctor_plans.sql → tim_lecture_files.sql →
-- tim_doctor_accounts67.sql → tim_doctor_cards69.sql (THIS FILE,
-- LAST).
--
-- No other bootstrap needed: until this file is run, the app
-- feature-detects the missing tim_list_doctor_cards (PGRST202) and
-- the portal behaves exactly as §68 — no picker, generic Doctor
-- portal, and attendance saves carry no claim.
-- =====================================================================
