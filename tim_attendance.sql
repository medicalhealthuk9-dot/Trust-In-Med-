-- =====================================================================
-- TRUST IN MED — Attendance Cloud Store (تحضير الطلاب السحابي)
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med),
-- AFTER tim_access_codes.sql (this file reuses its
-- public.tim_validate_code() to prove the marker's role).
--
-- Owner design (2026-12-01):
--  * Attendance is marked ONLY by staff in the room — Doctor, Admin,
--    Super Admin (the Representative works under the Admin code, as
--    everywhere else in this app). Students NEVER mark anything;
--    they only LOOK UP their own record by typing their full name.
--  * One attendance sheet per (subject, kind, group, lecture, date):
--    kind 'prac' with grp '1'..'19', or kind 'theo' with grp 'A'
--    (البنات) / 'B' (العيال). Each sheet is date-stamped.
--  * NOTHING exists server-side until the marker presses «حفظ ورفع»
--    in the app — the save IS the publish: the moment a sheet lands
--    here, every student can see it via tim_get_attendance().
--  * A saved sheet can be re-saved (corrections): the same natural
--    key upserts, so there is exactly one current truth per sheet.
--  * The student roster itself is embedded in the app (the official
--    batch-11 roster). Roster CHANGES (a student joins/leaves, a
--    group is added/removed for year 2 / repeats) are recorded as
--    OVERRIDE rows here and merged over the embedded roster by every
--    client — the app file never needs republishing for a roster fix.
--
-- Security posture — identical to tim_lecture_files.sql:
--  * Both tables have RLS enabled and NO policies at all: nobody
--    (anon or authenticated) can read or write them directly.
--  * All access goes through the narrow SECURITY DEFINER functions
--    below. Writes demand a code whose role tim_validate_code()
--    proves server-side; a Student code (or a wrong code) writes
--    nothing and gets {ok:false, error:...}.
--  * Reads are granted to anon on purpose: attendance sheets and
--    roster overrides are batch-public information inside the app
--    (every student looks up his own record by name), and they
--    contain no secrets — only names already printed in the
--    college's own roster and present/absent marks.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- Attendance sheets: one row per (subject, kind, grp, lecture, date).
-- payload = { present: [studentKey...], absent: [studentKey...],
--             lectureTitle, sessionDate, savedBy, savedAt }
-- studentKey = 'g<group>|<full name>' — students are keyed by
-- (group + name), NEVER by university ID alone (the college roster
-- itself contains duplicate IDs and one student with no ID).
-- ---------------------------------------------------------------------
create table if not exists public.tim_attendance_sheets (
  id            uuid primary key default gen_random_uuid(),
  subject       text not null,
  kind          text not null check (kind in ('prac', 'theo')),
  grp           text not null,  -- '1'..'19' (prac) | 'A' | 'B' (theo)
  lecture_key   text not null,  -- 'L<n>' — the subject's lecture number
  session_date  date not null,  -- the day the lecture was held (auto-stamped by the app, editable for back-filling)
  payload       jsonb not null default '{}'::jsonb,
  saved_by_role text,           -- role proven by the save code: Doctor | Admin | Super Admin
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (subject, kind, grp, lecture_key, session_date)
);

alter table public.tim_attendance_sheets enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---------------------------------------------------------------------
-- Roster overrides: append-only log of roster changes, merged by
-- every client over the roster embedded in the app.
--   action 'add_student' — data {name, group, gender, id}
--   action 'del_student' — data {name, group}
--   action 'add_group'   — data {group}
--   action 'del_group'   — data {group}
-- ---------------------------------------------------------------------
create table if not exists public.tim_roster_overrides (
  id              uuid primary key default gen_random_uuid(),
  action          text not null check (action in ('add_student', 'del_student', 'add_group', 'del_group')),
  data            jsonb not null default '{}'::jsonb,
  created_by_role text,           -- role proven by the code: Admin | Super Admin
  created_at      timestamptz not null default now()
);

alter table public.tim_roster_overrides enable row level security;
-- Intentionally NO policies — same posture as above.

-- ---------------------------------------------------------------------
-- Save (upsert) one attendance sheet. The caller must prove a
-- Doctor, Admin or Super Admin code (validated server-side via
-- tim_validate_code). The sheet's date travels inside p_payload
-- ('sessionDate', YYYY-MM-DD) and is lifted into the session_date
-- column here, so the RPC signature stays exactly the narrow one
-- the app calls. The server stamps savedBy (the PROVEN role, not
-- whatever the client claims) and savedAt into the stored payload.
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

-- ---------------------------------------------------------------------
-- Read attendance sheets. Callable by anon on purpose (students look
-- up their own record by name; the whole batch shares one login).
-- p_subject optionally narrows to one subject; NULL returns all.
-- Returns a lean array: identity columns + the payload (present /
-- absent key lists, lecture title, stamped date).
-- ---------------------------------------------------------------------
create or replace function public.tim_get_attendance(
  p_subject text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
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
-- Record one roster override. Admin / Super Admin codes ONLY (a
-- Doctor code is NOT enough to change the roster; the Representative
-- saves under the Admin code, as everywhere else in this app).
-- ---------------------------------------------------------------------
create or replace function public.tim_set_roster_override(
  p_code   text,
  p_action text,
  p_data   jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_id   uuid;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to change the roster');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to change the roster');
  end if;
  if p_action is null or p_action not in ('add_student', 'del_student', 'add_group', 'del_group') then
    return jsonb_build_object('ok', false, 'error', 'unknown roster action');
  end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'data must be an object');
  end if;
  if p_action in ('add_student', 'del_student')
     and (p_data ->> 'name' is null or length(trim(p_data ->> 'name')) = 0
          or p_data ->> 'group' is null or length(trim(p_data ->> 'group')) = 0) then
    return jsonb_build_object('ok', false, 'error', 'student name and group are required');
  end if;
  if p_action in ('add_group', 'del_group')
     and (p_data ->> 'group' is null or length(trim(p_data ->> 'group')) = 0) then
    return jsonb_build_object('ok', false, 'error', 'group is required');
  end if;
  if p_action = 'add_student'
     and p_data ->> 'gender' is not null
     and p_data ->> 'gender' not in ('أنثى', 'ذكر') then
    return jsonb_build_object('ok', false, 'error', 'gender must be أنثى or ذكر');
  end if;
  insert into public.tim_roster_overrides (action, data, created_by_role)
  values (p_action, p_data, v_role)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'created_by_role', v_role);
end;
$$;

-- ---------------------------------------------------------------------
-- Read all roster overrides in application order (oldest first — the
-- client folds them over the embedded roster sequentially, so a
-- later override wins over an earlier one). Callable by anon: every
-- device must merge the same roster.
-- ---------------------------------------------------------------------
create or replace function public.tim_get_roster_overrides()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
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

grant execute on function public.tim_save_attendance(text, text, text, text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_get_attendance(text)                                  to anon, authenticated;
grant execute on function public.tim_set_roster_override(text, text, jsonb)                to anon, authenticated;
grant execute on function public.tim_get_roster_overrides()                                to anon, authenticated;

-- =====================================================================
-- No bootstrap needed: the first saved sheet / override creates its
-- row. Until this file is run, the app feature-detects the missing
-- RPCs (PGRST202) and the attendance sections show a calm
-- «غير مفعّلة بعد» note — nothing else in the app is affected.
-- =====================================================================
