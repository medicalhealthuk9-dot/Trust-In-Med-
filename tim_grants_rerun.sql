-- =====================================================================
-- TRUST IN MED — Re-run the table GRANTS (owner only, Supabase SQL Editor)
-- File: tim_grants_rerun.sql — 2026-12-08
-- DO NOT run from the app. Run once in:
--   Supabase Dashboard > SQL Editor > New query > paste > Run.
-- Safe to re-run (IF EXISTS guards + DROP POLICY IF EXISTS).
--
-- WHY THIS FILE EXISTS
-- On 2026-12-08 a live probe showed anon SELECT on public.tim_students
-- returning 42501 "permission denied for table tim_students" — the
-- GRANTs that were run on 2026-12-07 are missing again. While they are
-- missing, the app cannot read the cloud roster (no student names,
-- no رقم القيد verification from the cloud, no roster auto-download).
-- The app-side fix in the same commit makes the student's name resolve
-- from every other source too (Google row, local roster, returning
-- cache, Google display name), but the cloud roster is the
-- authoritative source and MUST be readable again.
--
-- WHAT IT GRANTS (same design as tim_students_cloud.sql):
-- * SELECT on tim_students to anon AND authenticated — deliberate:
--   a student verifies his رقم القيد BEFORE any GoTrue session
--   exists, so the lookup runs with the anon/public key. The table
--   holds only non-sensitive roster data (reg_id, name, group) —
--   no codes, no hashes, no emails.
-- * SELECT on tim_workspace_state / tim_attendance_sheets /
--   tim_student_results to anon AND authenticated (app reads).
-- * INSERT / UPDATE / DELETE on tim_google_users and tim_students to
--   authenticated (app sync writes; anon writes stay blocked by RLS).
-- * USAGE, SELECT on all sequences in public (serial ids).
-- * A permissive SELECT policy for tim_students only (anon +
--   authenticated, USING (true)) — the roster is public college data
--   by design. NO policy change for tim_google_users: it holds
--   personal-code hashes and must stay RPC-only for reads.
-- =====================================================================

-- ---- 1) Table-level privileges (only if the table exists) ----------
do $$
begin
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_students') then
    execute 'grant select on public.tim_students to anon, authenticated';
    execute 'grant insert, update, delete on public.tim_students to authenticated';
  end if;
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_google_users') then
    execute 'grant select, insert, update, delete on public.tim_google_users to authenticated';
  end if;
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_workspace_state') then
    execute 'grant select on public.tim_workspace_state to anon, authenticated';
  end if;
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_attendance_sheets') then
    execute 'grant select on public.tim_attendance_sheets to anon, authenticated';
  end if;
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_student_results') then
    execute 'grant select on public.tim_student_results to anon, authenticated';
  end if;
end $$;

-- ---- 2) RLS SELECT policy for the roster only -----------------------
-- (Other tables keep the policies from their own SQL files.)
do $$
begin
  if exists (select 1 from information_schema.tables where table_schema = 'public' and table_name = 'tim_students') then
    execute 'alter table public.tim_students enable row level security';
    execute 'drop policy if exists "tim_students_read_all" on public.tim_students';
    execute 'create policy "tim_students_read_all" on public.tim_students for select to anon, authenticated using (true)';
  end if;
end $$;

-- ---- 3) Sequences ----------------------------------------------------
grant usage, select on all sequences in schema public to anon, authenticated;

-- ---- 4) Diagnostics — run these and check the numbers ---------------
-- Expected: count = 445 (Batch 11 roster, 2026-12-07).
select count(*) as tim_students_rows from public.tim_students;
-- Expected: one row per linked Google account (0 right after a wipe).
select count(*) as tim_google_users_rows from public.tim_google_users;
-- Expected: the owner's row, WITH his name filled in.
select reg_id, name, group_name, theo_group, prac_group
from public.tim_students
where reg_id = '27120034';
