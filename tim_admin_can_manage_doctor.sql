-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 1 (مندوب / Representative), file 5 of 5.
-- RUN ORDER: 1) tim_rep_upload.sql  2) tim_rep_lecture_manage.sql
--            3) tim_rep_attendance.sql  4) tim_rep_delete_student.sql
--            5) tim_admin_can_manage_doctor.sql
-- Run in Supabase Dashboard > SQL Editor, in this order. Idempotent.
-- Do NOT run live from Muse — the owner runs these in the dashboard.
--
-- WHAT THIS FILE FIXES (audit flow 9 — client/server disagreement):
--   The app UI already lets an Admin add a Doctor (Add Hub / Doctors
--   view: timCanManageCatalog allows Admin, and the doctor form syncs
--   through timGoogleAdminSaveUser with role 'Doctor'). But the
--   server matrix tim_admin_can_manage('Admin', …, 'Doctor') returned
--   false, so tim_google_admin_upsert answered 'forbidden' and the
--   Admin discovered it only after filling the whole form.
--
--   DECISION (Fix 1, recommended option): allow Admin to add Doctors
--   server-side, so the server agrees with the UI. The boundary does
--   NOT move anywhere else:
--     * An Admin still cannot touch an EXISTING Doctor / Admin /
--       Super Admin row (target-role check unchanged) — so he cannot
--       edit a Doctor's job number, demote a Doctor, or touch an
--       Admin. He can only create a Doctor row (new email) or turn
--       an existing Student row into a Doctor row, which is exactly
--       "adding a Doctor" through the panel / Add Hub forms.
--     * An Admin still cannot delete a Doctor (delete uses the same
--       matrix with p_new_role = null, and a Doctor target is
--       refused before the new-role check).
--     * An Admin still cannot grant the Admin role itself, and
--       Super Admin / Representative rules are byte-identical to
--       tim_admin_write_rpc.sql.
--   The alternative (gating the UI instead) was rejected: the owner
--   wants Admins to add Doctors, and the UI already promises it.
--
-- DEPENDENCIES: none beyond tim_admin_can_manage itself
--   (tim_admin_write_rpc.sql). This file ONLY redefines that one
--   helper; tim_google_admin_upsert / tim_google_admin_delete pick
--   the new rule up automatically (they call it, they do not copy
--   it). No other function is touched.
-- =====================================================================

create or replace function public.tim_admin_can_manage(
  p_actor_role text, p_target_role text, p_new_role text)
returns boolean
language plpgsql immutable
as $$
begin
  if p_actor_role = 'Super Admin' then
    return p_new_role is null or p_new_role <> 'Super Admin';
  end if;
  if p_actor_role = 'Admin' then
    if p_target_role in ('Super Admin', 'Doctor', 'Admin') then return false; end if;
    if p_new_role is null then return true; end if;
    -- FIX 1: an Admin may now assign the Doctor role (add a Doctor),
    -- matching the UI promise (Add Hub / Doctors view). Representative
    -- and Student assignment are unchanged.
    return p_new_role in ('Representative', 'Student', 'Doctor');
  end if;
  if p_actor_role = 'Representative' then
    if p_target_role <> 'Student' then return false; end if;
    return p_new_role is null or p_new_role = 'Student';
  end if;
  return false;
end;
$$;

-- =====================================================================
-- VERIFY: after running, an Admin adding a Doctor (new email + job
-- number + subject) through the Add Hub must succeed in the cloud
-- and the Doctor must then enter by job number; an Admin attempting
-- to edit or delete an EXISTING Doctor row must still be refused
-- with 'forbidden' (client and server agree on both).
-- =====================================================================
