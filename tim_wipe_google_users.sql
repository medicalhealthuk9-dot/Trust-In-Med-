-- TRUST IN MED — WIPE all Google accounts, start fresh (2026-12-07)
--
-- WHAT THIS DOES
--   Deletes EVERY row from public.tim_google_users. Every Google
--   account must then register / link رقم القيد again from scratch
--   on its next Google sign-in: the app treats a returning Google
--   account as brand-new (رقم القيد prompt first, personal page only
--   after linking) — no stale local profile or local list can restore
--   the old link.
--
-- WHAT IT DOES NOT TOUCH
--   Nothing else. tim_students, tim_student_results,
--   tim_attendance_sheets and every other table are left exactly as
--   they are. Only the Google-account rows (email / role / linked
--   رقم القيد / sign-in dates) are removed.
--
-- HOW TO RUN IT (the owner runs this — it is NOT run by the app)
--   Supabase Dashboard > SQL Editor > paste this file > Run.
--   Then check the count below: it must be 0.
--   Safe to re-run: deleting from an already-empty table is a no-op.

delete from public.tim_google_users;

-- Verification (must return 0):
select count(*) as google_users_remaining from public.tim_google_users;
