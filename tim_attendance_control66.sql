-- =====================================================================
-- TRUST IN MED — Attendance Control (§66): marking-permission
-- revocation + sheet deletion + the control singleton.
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med),
-- AFTER tim_attendance.sql AND tim_attendance_fix63.sql (this file
-- reuses public.tim_validate_code() and REPLACES
-- public.tim_save_attendance one more time — see the warning at the
-- bottom: if tim_attendance.sql or the fix63 migration is ever
-- re-run after this file, re-run THIS file last or the revocation
-- check is silently lost).
--
-- Owner design (2026-12-02):
--  * A new in-app panel «🎛️ التحكم بالتحضير» (Admin / Super Admin
--    only) manages the saved attendance sheets and the marking
--    permissions. The panel talks to the three narrow functions
--    below; the flags live in ONE singleton row.
--  * Revoking the DOCTOR's marking permission is enforced HERE, on
--    the server: tim_save_attendance refuses a Doctor save with
--    {ok:false, error:'doctor_marking_revoked'} while
--    doctor_can_mark is false. The Doctor code is a distinct code,
--    so the server can prove the caller's role and refuse for real.
--  * The REPRESENTATIVE works under the Admin code (as everywhere
--    in this app), so the server CANNOT distinguish a Representative
--    from an Admin: rep_can_mark is therefore enforced by the app
--    UI for the Representative persona only. This file stores the
--    flag; it cannot backstop it server-side. (Documented honestly
--    in FEATURE_ATTENDANCE_CONTROL66.md.)
--  * Deleting a saved sheet is Admin / Super Admin only, by the
--    sheet's natural key (subject, kind, grp, lecture_key,
--    session_date) — the same key the table's UNIQUE constraint
--    uses.
--
-- Security posture — identical to tim_attendance.sql:
--  * The table has RLS enabled and NO policies at all: nobody (anon
--    or authenticated) can read or write it directly.
--  * All access goes through the narrow SECURITY DEFINER functions
--    below. Writes demand a code whose role tim_validate_code()
--    proves server-side (Admin / Super Admin).
--  * The read function is granted to anon on purpose: every device
--    must know whether marking is currently revoked (the flags
--    contain no secrets — two booleans and a timestamp).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- The control singleton: exactly one row (id = 1), enforced by the
-- CHECK constraint. Both permissions default to ALLOWED, matching
-- the pre-§66 behaviour of the app.
-- ---------------------------------------------------------------------
create table if not exists public.tim_attendance_control (
  id              int primary key default 1 check (id = 1),
  doctor_can_mark boolean not null default true,
  rep_can_mark    boolean not null default true,
  updated_at      timestamptz,
  updated_by      text           -- role proven by the saving code: Admin | Super Admin
);

alter table public.tim_attendance_control enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark)
values (1, true, true)
on conflict (id) do nothing;

-- ---------------------------------------------------------------------
-- Read the control flags. Callable by anon on purpose (every device
-- enforces the same revocation state). Defensive by design: a
-- missing table or a missing row means "allowed" — the pre-§66
-- behaviour — never an error.
-- ---------------------------------------------------------------------
create or replace function public.tim_get_attendance_control()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_doc boolean := true;
  v_rep boolean := true;
  v_at  timestamptz := null;
begin
  begin
    select c.doctor_can_mark, c.rep_can_mark, c.updated_at
      into v_doc, v_rep, v_at
      from public.tim_attendance_control c
     where c.id = 1;
  exception when others then
    v_doc := true; v_rep := true; v_at := null;
  end;
  if v_doc is null then v_doc := true; end if;
  if v_rep is null then v_rep := true; end if;
  return jsonb_build_object(
    'doctor_can_mark', v_doc,
    'rep_can_mark',    v_rep,
    'updated_at',      case when v_at is null then null
                            else to_char(v_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') end
  );
end;
$$;

-- ---------------------------------------------------------------------
-- Set the control flags. Admin / Super Admin codes ONLY (validated
-- server-side via tim_validate_code). Upserts the singleton row and
-- stamps updated_at / updated_by (the PROVEN role).
-- ---------------------------------------------------------------------
create or replace function public.tim_set_attendance_control(
  p_code            text,
  p_doctor_can_mark boolean,
  p_rep_can_mark    boolean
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
    return jsonb_build_object('ok', false, 'error', 'an access code is required to change attendance permissions');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to change attendance permissions');
  end if;
  if p_doctor_can_mark is null or p_rep_can_mark is null then
    return jsonb_build_object('ok', false, 'error', 'both permission flags are required');
  end if;
  insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark, updated_at, updated_by)
  values (1, p_doctor_can_mark, p_rep_can_mark, now(), v_role)
  on conflict (id)
  do update set doctor_can_mark = excluded.doctor_can_mark,
                rep_can_mark    = excluded.rep_can_mark,
                updated_at      = excluded.updated_at,
                updated_by      = excluded.updated_by;
  return jsonb_build_object(
    'ok', true,
    'doctor_can_mark', p_doctor_can_mark,
    'rep_can_mark',    p_rep_can_mark,
    'updated_at',      to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'updated_by',      v_role
  );
end;
$$;

-- ---------------------------------------------------------------------
-- Delete ONE saved attendance sheet by its natural key (the table's
-- UNIQUE columns). Admin / Super Admin codes ONLY. Returns how many
-- rows were deleted (0 or 1 — the key is unique).
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_attendance_sheet(
  p_code        text,
  p_subject     text,
  p_kind        text,
  p_grp         text,
  p_lecture_key text,
  p_session_date date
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
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete an attendance sheet');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete an attendance sheet');
  end if;
  if p_subject is null or length(trim(p_subject)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'subject is required');
  end if;
  if p_kind is null or p_kind not in ('prac', 'theo') then
    return jsonb_build_object('ok', false, 'error', 'kind must be prac or theo');
  end if;
  if p_grp is null or length(trim(p_grp)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'group is required');
  end if;
  if p_lecture_key is null or length(trim(p_lecture_key)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'lecture_key is required');
  end if;
  if p_session_date is null then
    return jsonb_build_object('ok', false, 'error', 'session_date is required');
  end if;
  delete from public.tim_attendance_sheets s
   where s.subject = trim(p_subject)
     and s.kind = p_kind
     and s.grp = trim(p_grp)
     and s.lecture_key = trim(p_lecture_key)
     and s.session_date = p_session_date;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'deleted', v_n);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_save_attendance — REPLACED (this is the fix63 definition,
-- verbatim, plus the §66 revocation check marked inline).
--
-- Everything from fix63 is preserved exactly: the role validation,
-- all input validation, the correction-rights rule (a Doctor may
-- insert a NEW sheet but never overwrite an existing natural key),
-- the server-stamped provenance, and the upsert.
--
-- The ONLY addition: right after the role validation, if the
-- proven role is 'Doctor' and the control singleton says
-- doctor_can_mark = false, the save is refused with
-- {ok:false, error:'doctor_marking_revoked'} and NOTHING is
-- written. The flag read is defensive: a missing table/row (or any
-- error reading it) means "allowed", so this check can never break
-- marking by accident.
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
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to save attendance');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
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

grant execute on function public.tim_get_attendance_control()                                     to anon, authenticated;
grant execute on function public.tim_set_attendance_control(text, boolean, boolean)                to anon, authenticated;
grant execute on function public.tim_delete_attendance_sheet(text, text, text, text, text, date)   to anon, authenticated;
grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb)          to anon, authenticated;

-- =====================================================================
-- WARNING — RUN ORDER: this file REPLACES tim_save_attendance. If
-- tim_attendance.sql or tim_attendance_fix63.sql is re-run later
-- (e.g. on a fresh project), run THIS file again afterwards, or
-- doctor-marking revocation silently stops being enforced
-- server-side (the app UI would still show the revocation state,
-- but a hand-crafted RPC call could save). Fresh-project order:
-- tim_access_codes.sql → tim_attendance.sql →
-- tim_attendance_fix63.sql → tim_attendance_control66.sql.
--
-- No other bootstrap needed: until this file is run, the app
-- feature-detects the missing control RPCs (PGRST202) and treats
-- both permissions as allowed — exactly the pre-§66 behaviour.
-- =====================================================================
