-- =====================================================================
-- TRUST IN MED — PHASE 2 FIX 9: exam dates (مواعيد الاختبارات)
-- Run in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- RUN ORDER: #19 in deploy.sql — AFTER #18 tim_rep_attendance_fix8.sql.
-- Idempotent: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE.
-- No dependency on any other Fix 9 file: this is the ONLY new SQL
-- in Fix 9 (A2, A3, B1, B3, C1, E1, E2, G1 are client-side over
-- RPCs that already exist).
--
-- Owner design (gap analysis 2026-12-10, A5):
--  * Exam dates are batch-wide PUBLIC academic info — no per-student
--    data, no leak surface. Any device may LIST them (no code).
--  * Only Admin / Super Admin may publish or delete a date, proved
--    by the session code through public.tim_validate_code()
--    (same gate as announcements, §84).
--  * The student home shows a countdown card ("الاختبار القادم:
--    <title> — بعد X يوم") computed from these cloud dates; past
--    dates drop off automatically on the client. If this file has
--    not run yet, the card says honestly "مواعيد الاختبارات غير
--    مفعّلة بعد على الخادم" — it never invents a date.
--  * A date may carry an optional subject: the doctor's countdown
--    card then shows only his own subject's exams.
--
-- Security posture — identical to tim_announcements84.sql:
--  * The table has RLS enabled and NO policies at all: nobody
--    (anon or authenticated) can read or write it directly.
--  * All access goes through the three narrow SECURITY DEFINER
--    functions below.
-- =====================================================================

-- NOTE: no extension is needed — gen_random_uuid() is built into
-- PostgreSQL 13+ (Supabase runs 15+), so this file runs clean in
-- pglite as well as in Supabase.

create table if not exists public.tim_exam_dates (
  id              uuid primary key default gen_random_uuid(),
  title           text not null,
  subject         text,
  exam_date       date not null,
  notes           text,
  created_by      text,
  created_by_role text,
  created_at      timestamptz not null default now()
);

alter table public.tim_exam_dates enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---------------------------------------------------------------------
-- tim_list_exam_dates — batch-public read, no code required.
-- Returns every published date, soonest first, as a bare jsonb
-- array (the tim_list_announcements shape). Past dates are kept
-- in the list (the Admin panel shows them for deletion); the
-- client drops them from the countdown automatically.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_exam_dates()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  select coalesce(jsonb_agg(row_json order by exam_date asc, created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',              d.id,
               'title',           d.title,
               'subject',         d.subject,
               'exam_date',       d.exam_date,
               'notes',           d.notes,
               'created_by',      d.created_by,
               'created_by_role', d.created_by_role,
               'created_at',      d.created_at
             ) as row_json,
             d.exam_date as exam_date,
             d.created_at as created_at
        from public.tim_exam_dates d
       order by d.exam_date asc, d.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_publish_exam_date — Admin / Super Admin only (code-proven).
-- ---------------------------------------------------------------------
create or replace function public.tim_publish_exam_date(
  p_code      text,
  p_title     text,
  p_exam_date date,
  p_subject   text,
  p_notes     text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_by   text;
  v_id   uuid;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to publish an exam date');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish exam dates');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_exam_date is null then
    return jsonb_build_object('ok', false, 'error', 'exam_date is required');
  end if;
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_exam_dates (title, subject, exam_date, notes, created_by, created_by_role)
  values (
    trim(p_title),
    nullif(trim(coalesce(p_subject, '')), ''),
    p_exam_date,
    nullif(trim(coalesce(p_notes, '')), ''),
    v_by,
    v_role
  )
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_delete_exam_date — Admin / Super Admin only (code-proven).
-- The client confirms first, naming the exam and its date.
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_exam_date(
  p_code text,
  p_id   uuid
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
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete an exam date');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete exam dates');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'exam date id is required');
  end if;
  delete from public.tim_exam_dates where id = p_id;
  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.tim_list_exam_dates()                                        to anon, authenticated;
grant execute on function public.tim_publish_exam_date(text, text, date, text, text)           to anon, authenticated;
grant execute on function public.tim_delete_exam_date(text, uuid)                              to anon, authenticated;

-- =====================================================================
-- VERIFY (Supabase SQL Editor, after running this file):
--   select public.tim_list_exam_dates();
--     -> [] (empty array, HTTP 200 — the table is live and public)
--   select public.tim_publish_exam_date('WRONG', 'اختبار', '2026-12-20', null, null);
--     -> {"ok": false, "error": "not authorized: ..."}
--   select public.tim_publish_exam_date('<ADMIN-CODE>', 'اختبار منتصف الفصل', '2026-12-20', 'Pathology', null);
--     -> {"ok": true, "id": "..."}  (then delete the test row with
--        tim_delete_exam_date('<ADMIN-CODE>', '<id>') and re-list.)
-- No bootstrap needed. From the moment this file runs, Admin /
-- Super Admin can publish from the app's exam-dates card and every
-- role's countdown reads the dates; before it runs, the app
-- feature-detects the missing RPCs and the countdown card simply
-- says the feature is not activated yet (no errors, no invented
-- dates).
-- =====================================================================
