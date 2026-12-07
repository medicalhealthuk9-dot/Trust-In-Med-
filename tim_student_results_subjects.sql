-- ============================================================================
-- tim_student_results_subjects.sql — Trust in Med: per-subject results
-- (2026-12-07, v2 — run AFTER tim_student_results.sql)
-- ============================================================================
-- RUN THIS FILE in the Supabase SQL Editor (project jezkxfmrwfebevwrfnal),
-- AFTER tim_student_results.sql has been run.
--
-- WHAT CHANGES: results are now PER SUBJECT, not one result per exam.
-- One saved row = (reg_id, exam_name, subject, result, score), so a
-- student can have a different result for every subject in the same
-- exam (e.g. "اختبار منتصف الفصل": الكيمياء 85, الفيزياء 90).
--   * Adds the subject column (default '' = the old single-result
--     layout, so rows saved by the previous version keep working).
--   * Replaces the old PRIMARY KEY (reg_id, exam_name) with
--     (reg_id, exam_name, subject) — the app upserts with
--     onConflict "reg_id,exam_name,subject", so re-uploading the
--     same exam+subject updates the old row instead of duplicating.
--
-- PRIVACY MODEL: unchanged from tim_student_results.sql — the app
-- NEVER asks a student to type a رقم القيد to see a result and NEVER
-- lists all results. "نتيجتي" queries ONLY reg_id = the student's
-- OWN linked رقم القيد. Writes are gated in the app to the Super
-- Admin only. See tim_student_results.sql for the UID-tightening
-- template (do NOT invent a UID here).
-- ============================================================================

alter table public.tim_student_results
  add column if not exists subject text not null default '';

-- Replace the old PK (reg_id, exam_name) with the per-subject PK.
alter table public.tim_student_results
  drop constraint if exists tim_student_results_pkey;
alter table public.tim_student_results
  add primary key (reg_id, exam_name, subject);

create index if not exists tim_student_results_reg_id_idx
  on public.tim_student_results (reg_id);

-- Sanity check after running: expect the rows saved so far, each
-- with its subject ('', for rows saved by the previous version).
--   select exam_name, subject, count(*) from public.tim_student_results
--   group by exam_name, subject order by exam_name, subject;
