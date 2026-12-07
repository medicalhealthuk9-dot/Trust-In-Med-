-- ============================================================================
-- tim_student_results.sql — Trust in Med: exam results (2026-12-07)
-- ============================================================================
-- RUN THIS FILE in the Supabase SQL Editor (project jezkxfmrwfebevwrfnal),
-- in order, AFTER tim_students / tim_google_users / tim_student_codes.
-- The app writes here when the Super Admin uploads an exam-results PDF:
--   one row per student per exam — PRIMARY KEY (reg_id, exam_name),
--   so re-uploading the same exam updates the old rows instead of
--   duplicating them. The app also mirrors the same rows in
--   localStorage (trust_in_med_student_results_v1) on the Super Admin
--   device, so results stay visible locally even if this file has
--   not been run yet — but cross-device results NEED this table.
--
-- PRIVACY MODEL (read the comments — do not "fix" by widening):
--   * The app NEVER asks a student to type a رقم القيد to see a
--     result, and NEVER lists all results. "نتيجتي" on the personal
--     page queries ONLY  reg_id = the student's OWN linked رقم القيد
--     (extState.studentProfile.studentId, set at Google sign-in +
--     رقم القيد linking, and afterwards protected by the student's
--     personal code). That per-student filtering is enforced in the
--     app, because the app talks to Supabase with the ANON /
--     publishable key — the database cannot tell a Super Admin from
--     a student from that key alone.
--   * Writes are gated in the app behind ui.role === "Super Admin"
--     (the "رفع نتائج الاختبار (PDF)" card only renders for the
--     Super Admin), and the upsert uses onConflict reg_id+exam_name.
--
-- UID-TIGHTENING TEMPLATE (enable ONLY once Supabase Auth UIDs are
-- mapped to roles — do NOT invent a UID here):
--   1. Add a column that records who uploaded the row, e.g.
--        alter table public.tim_student_results
--          add column if not exists uploaded_by uuid;
--      and have the app send auth.uid() as uploaded_by.
--   2. Keep a table that maps a Supabase Auth UID to the Super Admin
--      role (for example a row in tim_google_users keyed by UID), then
--      replace the permissive write policy below with, e.g.:
--        drop policy if exists "tim_student_results_write_anon"
--          on public.tim_student_results;
--        create policy "tim_student_results_write_sa"
--          on public.tim_student_results
--          for all to authenticated
--          using (exists (select 1 from public.tim_google_users g
--                          where g.auth_uid = auth.uid()
--                            and g.role = 'Super Admin'))
--          with check (exists (select 1 from public.tim_google_users g
--                               where g.auth_uid = auth.uid()
--                                 and g.role = 'Super Admin'));
--      and the matching read policy for a student:
--        create policy "tim_student_results_read_own"
--          on public.tim_student_results
--          for select to authenticated
--          using (reg_id = (select g.linked_student_id
--                             from public.tim_google_users g
--                            where g.auth_uid = auth.uid()));
--      Those policies are COMMENTED OUT on purpose: the column
--      auth_uid and the UID values do not exist yet, and inventing
--      one would lock everyone (including the Super Admin) out.
-- ============================================================================

create table if not exists public.tim_student_results (
  reg_id     text not null,
  exam_name  text not null,
  result     text not null,
  score      numeric null,
  uploaded_at timestamptz not null default now(),
  primary key (reg_id, exam_name)
);

create index if not exists tim_student_results_reg_id_idx
  on public.tim_student_results (reg_id);

alter table public.tim_student_results enable row level security;

-- Read: the app always queries with .eq("reg_id", <own linked id>)
-- (see "نتيجتي" — timResultsLoadMine). The anon SELECT below only
-- lets the app run that filtered query; it does not list results in
-- the UI. Tighten with the UID template above once Auth UIDs exist.
-- SECURITY AUDIT 2026-12-07 (F1/E1): the permissive anon policies
-- (using(true)) were REMOVED — the anon key could read, overwrite
-- and delete EVERY student's results. Reads/writes now go through
-- the SECURITY DEFINER RPCs tim_get_my_results / tim_save_results
-- in tim_security_audit_fix.sql (run that file once). No direct
-- table access is granted to anon or authenticated any more.
drop policy if exists "tim_student_results_select_anon" on public.tim_student_results;
drop policy if exists "tim_student_results_write_anon" on public.tim_student_results;
revoke all on public.tim_student_results from anon, authenticated;
