-- =====================================================================
-- TRUST IN MED — Phase 2 Fix C1+C3+C5+C7+C8: doctor job-number session
-- accepted by the attendance RPCs (doctor audit §3, 2026-12-09)
-- File: tim_doctor_job_session_fix.sql — RUN LAST, after
-- tim_privacy94.sql / tim_upload_identity.sql / tim_security70.sql /
-- tim_attendance_register_scope.sql / tim_doctor_job_session.sql, and
-- re-run LAST whenever any of those files is re-run (order-fragility
-- guard C7: this file redefines the three attendance RPCs, the
-- group rule and the mint function, so the LAST run wins).
--
-- WHAT IT FIXES (audit root cause F1): tim_doctor_job_session.sql
-- redefined only tim_code_role94 / tim_fx1_any_code_role /
-- tim_fx1_resolve_actor, but tim_save_attendance, tim_get_attendance
-- and tim_get_roster_overrides gate INLINE on tim_validate_code or a
-- §67 code hash and never call those helpers — so a session token
-- was refused (save) or returned [] (reads). This file adds the
-- session branch to the three RPCs themselves (verbatim copies of
-- the canonical definitions + ONE branch each, marked PHASE2-C1).
--
-- ALSO IN THIS FILE:
--   C3 — minting a session stamps job_verified_at on the doctor's
--        cloud row, and a narrow RPC tim_google_mark_job_verified
--        lets an already-minted session stamp it too.
--   C5 — tim_fx1_group_allowed: a bound doctor with NO groups
--        recorded no longer passes a specific-group target
--        (fail-closed, same rule as plan-publish / attendance save).
--        Only a NULL target still passes; Admin/SA never reach it
--        (bound-doctor blocks only).
--   C8 — the Doctor save lock is per lecture on ANY date (was:
--        same session_date only), matching the client lock.
--   C7 — the verification query at the end asserts the session
--        branch is present in every helper + RPC it touches.
--
-- NO role gates or access codes change. No student/admin path is
-- widened: a session token proves ONLY a bound Doctor, and only
-- for his own subject/division/groups (the existing bound checks
-- apply unchanged). A random 64-hex string still gets [] /
-- 'not authorized'. Safe to re-run.
--
-- RUN ORDER: run this file AFTER the five Fix B-D files and AFTER
-- tim_doctor_job_session.sql. It is the LAST SQL file in the
-- Phase 2 batch.
-- =====================================================================

create extension if not exists pgcrypto;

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
  -- AUDIT2: the caller must prove a STAFF role — Super Admin, Admin or
  -- Doctor — or a doctor account code (§67). The shared Student code
  -- (and Representative) no longer opens the full register.
  if p_code is not null and length(trim(p_code)) > 0 then
    v_role := public.tim_validate_code(trim(p_code));
    if v_role in ('Super Admin', 'Admin', 'Doctor') then
      v_ok := true;
    elsif v_role is null then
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
    -- PHASE2-C1: a live job-number session token proves a Doctor
    -- (staff). The token is bound to one doctor server-side, so
    -- the register is returned exactly as for a Doctor code; the
    -- client already filters by its own subject.
    if not v_ok then
      v_ok := public.tim_doctor_session_valid(trim(p_code));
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
    -- PHASE2-C1: session token proves a Doctor.
    if not v_ok then
      v_ok := public.tim_doctor_session_valid(trim(p_code));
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
         or jsonb_array_length(p_groups) = 0 then false
    -- PHASE2-C5: a bound doctor with NO groups recorded may not
    -- file/save to a specific group (was: legacy allow). Only a
    -- NULL target (no specific group) still passes.
    else (p_groups @> to_jsonb(p_target_key))
  end;
$$;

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
  -- PHASE2-C3: minting proves the job number server-side, so the
  -- cloud row is stamped verified at the same moment. A later
  -- sign-in on another device then skips the job-number prompt
  -- (timGoogleDoctorVerifiedFor reads the cloud flag).
  begin
    update public.tim_google_users
       set job_verified_at = now()
     where lower(btrim(email)) = lower(btrim(v_email))
       and role = 'Doctor'
       and active is distinct from false;
  exception when others then
    null;
  end;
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

-- ---- C3 (narrow RPC): stamp job_verified_at for a proven session ----
create or replace function public.tim_google_mark_job_verified(
  p_code  text,
  p_email text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  -- Proven by a live session token: the stamp may only touch the
  -- session's own (server-proven) email.
  if public.tim_doctor_session_valid(btrim(p_code)) then
    select s.email into v_email
      from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
     limit 1;
    if v_email is null then
      return jsonb_build_object('ok', false, 'error', 'invalid_session');
    end if;
    if p_email is not null and length(btrim(p_email)) > 0
       and lower(btrim(p_email)) <> lower(btrim(v_email)) then
      return jsonb_build_object('ok', false, 'error', 'email_mismatch');
    end if;
    update public.tim_google_users
       set job_verified_at = now()
     where lower(btrim(email)) = lower(btrim(v_email))
       and role = 'Doctor' and active is distinct from false;
    return jsonb_build_object('ok', true, 'email', lower(btrim(v_email)));
  end if;
  -- Proven by an Admin / Super Admin code: stamp the named email.
  if public.tim_validate_code(btrim(p_code)) in ('Admin', 'Super Admin') then
    if p_email is null or length(btrim(p_email)) = 0 then
      return jsonb_build_object('ok', false, 'error', 'email_required');
    end if;
    update public.tim_google_users
       set job_verified_at = now()
     where lower(btrim(email)) = lower(btrim(p_email))
       and role = 'Doctor' and active is distinct from false;
    return jsonb_build_object('ok', true, 'email', lower(btrim(p_email)));
  end if;
  return jsonb_build_object('ok', false, 'error', 'not_authorized');
end;
$$;

grant execute on function public.tim_google_mark_job_verified(text, text) to anon, authenticated;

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
  v_sess_email text;  -- PHASE2-C1: session row email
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
  -- PHASE2-C1: a live job-number session token binds the doctor
  -- exactly like a §67 private code. Subjects/division come from
  -- the session row (minted after a proven job number); the
  -- Google-row group lookup below runs through
  -- tim_fx1_resolve_actor, which already has the session branch.
  -- A session token is NEVER an unbound Doctor: without a bound
  -- subject list the bound-scope block refuses the save.
  if v_role is null then
    begin
      select s.doctor_name, s.subjects, s.division, s.email
        into v_acct_name, v_acct_subjects, v_acct_division, v_sess_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(trim(p_code))
         and s.expires_at > now();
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
  ) then
    -- PHASE2-C8: lock is per lecture, ANY date (matches the client
    -- timAttLectureAlreadyUploaded). Admin / Super Admin keep the
    -- correction right (this block only fires for v_role='Doctor').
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

grant execute on function public.tim_get_attendance(text, text) to anon, authenticated;
grant execute on function public.tim_get_roster_overrides(text) to anon, authenticated;
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_fx1_group_allowed(jsonb, text) to anon, authenticated;
grant execute on function public.tim_doctor_job_session(text) to anon, authenticated;

-- ---- C7 verification (read-only; Supabase shows only the last result) --
-- Every row below must read 'session_branch_present'. If any reads
-- 'MISSING', re-run this file LAST.
select 'tim_get_attendance' as fn,
       case when pg_get_functiondef(oid) like '%PHASE2-C1%' then 'session_branch_present' else 'MISSING' end as status
  from pg_proc where proname = 'tim_get_attendance'
union all
select 'tim_get_roster_overrides',
       case when pg_get_functiondef(oid) like '%PHASE2-C1%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_get_roster_overrides'
union all
select 'tim_save_attendance',
       case when pg_get_functiondef(oid) like '%PHASE2-C1%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_save_attendance'
union all
select 'tim_fx1_group_allowed',
       case when pg_get_functiondef(oid) like '%PHASE2-C5%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_fx1_group_allowed'
union all
select 'tim_doctor_job_session',
       case when pg_get_functiondef(oid) like '%PHASE2-C3%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_doctor_job_session'
union all
select 'tim_code_role94',
       case when pg_get_functiondef(oid) like '%tim_doctor_session_valid%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_code_role94'
union all
select 'tim_fx1_resolve_actor',
       case when pg_get_functiondef(oid) like '%tim_doctor_sessions%' then 'session_branch_present' else 'MISSING' end
  from pg_proc where proname = 'tim_fx1_resolve_actor';
