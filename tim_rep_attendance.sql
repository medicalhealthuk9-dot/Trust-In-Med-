-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 1 (مندوب / Representative), file 3 of 5.
-- RUN ORDER: 1) tim_rep_upload.sql  2) tim_rep_lecture_manage.sql
--            3) tim_rep_attendance.sql  4) tim_rep_delete_student.sql
--            5) tim_admin_can_manage_doctor.sql
-- Run in Supabase Dashboard > SQL Editor, in this order. Idempotent.
-- Do NOT run live from Muse — the owner runs these in the dashboard.
--
-- WHAT THIS FILE ADDS (all JWT-only — NO p_code anywhere):
--   tim_rep_list_attendance_sheets() — the full saved-sheet register
--     for a Rep (same row shape as tim_get_attendance: subject, kind,
--     grp, lecture_key, session_date, payload). Until now a Rep got
--     an EMPTY register from tim_get_attendance (it refuses the
--     Representative), so his "print" button printed nothing.
--   tim_rep_save_attendance(p_subject, p_kind, p_grp, p_lecture_key,
--     p_payload) — Rep marking, with the SAME validation as
--     tim_save_attendance and the SAME correction rule as Admin /
--     Super Admin (a Rep may correct an already-saved sheet; only a
--     Doctor is barred from overwriting one). Provenance is stamped
--     saved_by_role = 'Representative' + the Rep's name/email.
--   tim_rep_get_attendance_control() — the §66 flags for a Rep (the
--     code-gated tim_get_attendance_control(p_code) can never be
--     called by a Google-only Rep, who holds no code).
--
-- THE §66 DECISION, NOW ENFORCED SERVER-SIDE (this is the fix):
--   Until Fix 1, rep_can_mark was UI-only: the server could not tell
--   a Representative from an Admin (shared Admin code), so the flag
--   was cosmetic. Now the Rep is proven by JWT, so the server
--   enforces the flag for real: tim_rep_save_attendance refuses
--   with {ok:false, error:'rep_marking_revoked'} while rep_can_mark
--   is false, and NOTHING is written.
--
--   STARTING STATE (owner decision 2026-12-07, restated in Fix 1):
--   print-only unless the owner toggles it. This file therefore sets
--   rep_can_mark = false in the control singleton (doctor_can_mark
--   is left exactly as it is). The owner enables Rep marking at any
--   time from the in-app panel «🎛️ التحكم بالتحضير»
--   (tim_set_attendance_control, Admin / Super Admin only) — no SQL
--   needed, and the change applies on the next Rep save attempt.
--   The flag read inside the save is defensive: a missing table or
--   row means "allowed" ONLY when the singleton was never created;
--   once this file has run, the row exists and the flag governs.
--
-- DEPENDENCIES: tim_rep_upload.sql (file 1, for tim_rep_jwt_email —
--   redefined here too), tim_attendance_sheets,
--   tim_attendance_control (created by tim_attendance_control66.sql;
--   if it does not exist yet, this file creates it with the Fix 1
--   starting state).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- shared Rep-JWT helper (identical in files 1-4) -----------------
create or replace function public.tim_rep_jwt_email()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.role into v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if v_role = 'Representative' then return lower(v_email); end if;
  return null;
end;
$$;

-- ---- Fix 1 starting state: Rep marking OFF (print-only) --------------
-- The singleton row is created if missing; an existing row keeps its
-- doctor_can_mark and has ONLY rep_can_mark set to false, stamped as
-- a Fix 1 decision. The owner re-enables it from the control panel.
create table if not exists public.tim_attendance_control (
  id              int primary key default 1 check (id = 1),
  doctor_can_mark boolean not null default true,
  rep_can_mark    boolean not null default true,
  updated_at      timestamptz,
  updated_by      text
);
alter table public.tim_attendance_control enable row level security;

insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark, updated_at, updated_by)
values (1, true, false, now(), 'Fix 1 (Representative role) — print-only starting state')
on conflict (id) do update
  set rep_can_mark = false,
      updated_at = now(),
      updated_by = 'Fix 1 (Representative role) — print-only starting state';

-- ---- Rep read: the full saved-sheet register -------------------------
create or replace function public.tim_rep_list_attendance_sheets()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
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
       order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
       limit 5000
    ) q;
  return v_items;
end;
$$;

-- ---- Rep flags read (JWT; the code-gated reader cannot serve a Rep) --
create or replace function public.tim_rep_get_attendance_control()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_doc boolean := true;
  v_rep boolean := true;
  v_at  timestamptz := null;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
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

-- ---- Rep save: same validation as tim_save_attendance, gated on the
-- §66 rep_can_mark flag — enforced HERE, server-side, for the first
-- time (the Rep is proven by JWT, not by the shared Admin code).
create or replace function public.tim_rep_save_attendance(
  p_subject     text,
  p_kind        text,
  p_grp         text,
  p_lecture_key text,
  p_payload     jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_date date;
  v_payload jsonb;
  v_rep_ok boolean := true;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to save attendance');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;

  -- §66 — REVOCATION (server-side at last): while rep_can_mark is
  -- false, a Rep save is refused before any validation or write.
  -- The read fails OPEN only when the singleton was never created
  -- (pre-§66 database); once this file has run, the flag governs.
  begin
    select c.rep_can_mark into v_rep_ok
      from public.tim_attendance_control c
     where c.id = 1;
    if v_rep_ok is null then v_rep_ok := true; end if;
  exception when others then
    v_rep_ok := true;
  end;
  if not v_rep_ok then
    return jsonb_build_object('ok', false, 'error', 'rep_marking_revoked');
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
  -- A Rep corrects like an Admin (upsert): only a Doctor is barred
  -- from overwriting an already-saved sheet (fix63 rule, unchanged).
  v_payload := p_payload
    || jsonb_build_object('savedBy', 'Representative',
        'savedByName', coalesce(v_name, ''),
        'savedByEmail', v_email,
        'savedAt', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
  insert into public.tim_attendance_sheets
    (subject, kind, grp, lecture_key, session_date, payload, saved_by_role, updated_at)
  values
    (trim(p_subject), p_kind, trim(p_grp), trim(p_lecture_key), v_date, v_payload, 'Representative', now())
  on conflict (subject, kind, grp, lecture_key, session_date)
  do update set payload = excluded.payload,
                saved_by_role = excluded.saved_by_role,
                updated_at = now();
  return jsonb_build_object('ok', true, 'saved_by_role', 'Representative',
    'saved_by_name', v_name, 'saved_by_email', v_email, 'session_date', v_date);
end;
$$;

grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_list_attendance_sheets() to anon, authenticated;
grant execute on function public.tim_rep_get_attendance_control() to anon, authenticated;
grant execute on function public.tim_rep_save_attendance(text, text, text, text, jsonb) to anon, authenticated;

-- =====================================================================
-- VERIFY: with rep_can_mark = false (this file's starting state), a
-- Rep save must return {ok:false, error:'rep_marking_revoked'} and
-- write nothing. After the owner enables it in the control panel,
-- the same call must save with saved_by_role 'Representative'.
-- =====================================================================
