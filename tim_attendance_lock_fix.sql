-- =====================================================================
-- TRUST IN MED — Attendance SHEET-LOCK migration (2026-12-07).
-- Run ONCE in Supabase Dashboard > SQL Editor, AFTER
-- tim_attendance.sql and tim_attendance_fix63.sql (both already live).
--
-- Owner's rule (2026-12-07): after a doctor finishes taking
-- attendance and uploads the sheet, he can NO LONGER edit that
-- sheet and he can NOT upload the same attendance twice. Only a NEW
-- lecture gets a NEW attendance sheet.
--
-- This file contains ONLY the CREATE OR REPLACE of
-- public.tim_save_attendance — nothing else changes: no tables, no
-- other functions, no grants revoked (the re-grant at the bottom is
-- the same grant the earlier files made; CREATE OR REPLACE keeps
-- existing privileges anyway).
--
-- What changes vs fix63: fix63 blocked a Doctor from overwriting an
-- existing row for the SAME natural key (subject, kind, grp,
-- lecture_key, session_date). That still left a hole: the same
-- lecture saved under a DIFFERENT date created a second row — the
-- same attendance uploaded twice. This version blocks a Doctor from
-- saving ANY sheet for a lecture key that already has a saved sheet
-- (same subject + kind + grp + lecture_key, ANY date). Admin /
-- Super Admin keep full correction rights (they may overwrite any
-- row, as before). The app enforces the same rule in the UI; this
-- function is the server-side backstop, so the rule holds even
-- against a hand-crafted RPC call.
-- =====================================================================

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
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to save attendance');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    -- Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to save attendance');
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
  -- SHEET-LOCK 2026-12-07: a Doctor uploads a lecture's attendance
  -- ONCE. If ANY sheet already exists for this lecture (same
  -- subject + kind + grp + lecture_key, ANY session_date), the save
  -- is refused — the doctor must create a NEW lecture for a new
  -- sheet. This subsumes the fix63 same-key correction block for
  -- Doctors (kept below for clarity); Admin / Super Admin are
  -- unaffected and may still correct any saved sheet.
  if v_role = 'Doctor' and exists (
    select 1
      from public.tim_attendance_sheets s
     where s.subject = trim(p_subject)
       and s.kind = p_kind
       and s.grp = trim(p_grp)
       and s.lecture_key = trim(p_lecture_key)
  ) then
    return jsonb_build_object('ok', false, 'error', 'duplicate: this lecture sheet was already uploaded — تم رفع هذا الكشف من قبل');
  end if;
  -- FIX63 — CORRECTION RIGHTS (kept): a Doctor may insert a NEW
  -- sheet, but overwriting an EXISTING row (same natural key) is a
  -- correction, and corrections belong to Admin / Super Admin only.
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

grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;

-- =====================================================================
-- NOTE: the base file tim_attendance.sql was intentionally NOT
-- modified (the live database already has it). If it is ever re-run
-- on a fresh project, run fix63 AND this migration right after it,
-- or fresh installs will silently lose the lock rule.
-- =====================================================================
