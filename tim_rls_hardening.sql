-- =====================================================================
-- TRUST IN MED — Phase 2 Fix D: RLS hardening (B2 / B3 / P5)
-- File: tim_rls_hardening.sql — RUN ONCE, AFTER tim_upload_identity.sql (#12)
-- Safe to re-run (every drop is IF EXISTS; every create is preceded
-- by its drop).
--
-- WHAT IT FIXES (permissions audit 2026-12-09):
--  B2: any Google-signed-in user could rewrite ANY row of
--      tim_google_users — including role and personal_code_hash —
--      through the permissive "tim_google_users_write_auth" policy
--      (authenticated using(true)). After this file: a signed-in user
--      may SELECT only their OWN row (matched on the JWT email);
--      there is NO direct-write policy at all — all writes go through
--      the SECURITY DEFINER RPCs (admin upsert, link self/by-code,
--      record sign-in, reset code).
--  B3: any signed-in user could overwrite the roster (tim_students)
--      through "tim_students_write_auth" (authenticated using(true)).
--      After this file: the roster stays publicly READABLE (anon +
--      authenticated using(true) — names, reg_ids and groups are
--      public by design), but there is NO direct-write policy —
--      writes only via tim_students_sync (SA/Admin code).
--  P5: the vault + workspace tables kept the permissive policies from
--      supabase_schema.sql ("Authenticated write vault", "Public read
--      vault", "Authenticated write workspace", "Public read
--      workspace"), so any signed-in user could read/write all rows
--      directly, bypassing the SA-only vault RPC. After this file:
--      RLS stays ON with NO policies at all (RPC-only, as #12
--      intends) — vault reads go through tim_list_vault_files,
--      workspace through tim_workspace_save / tim_workspace_load.
--      ("Vault read" / "Vault write" are the same permissive pair
--      from the app's embedded vault copy-SQL — dropped too if a
--      Super Admin ever ran that text.)
-- RUN ORDER: after #12 (tim_upload_identity.sql) and after
--      supabase_schema.sql. Re-running supabase_schema.sql afterwards
--      REINSTALLS the permissive vault/workspace policies — do not
--      re-run it; the app's embedded copy-SQL was corrected in the
--      same release (Phase 2 Fix D) so the SA can never reinstall
--      them from the app.
-- NOTE: the legacy direct-table link fallback in the app relied on
--      the tim_google_users write policy — it was deleted in the same
--      release (Phase 2 Fix D, C20), so nothing in the app needs a
--      direct write any more.
-- =====================================================================

-- ---- B2: tim_google_users -------------------------------------------
alter table public.tim_google_users enable row level security;
drop policy if exists "tim_google_users_select_auth" on public.tim_google_users;
drop policy if exists "tim_google_users_write_auth" on public.tim_google_users;
drop policy if exists "tim_google_users_select_own" on public.tim_google_users;
-- Least privilege: a signed-in user reads ONLY their own row.
create policy "tim_google_users_select_own" on public.tim_google_users
  for select to authenticated
  using (lower(email) = lower(auth.jwt()->>'email'));
-- NO write policy: writes only via SECURITY DEFINER RPCs.

-- ---- B3: tim_students (roster) --------------------------------------
alter table public.tim_students enable row level security;
drop policy if exists "tim_students_select_all" on public.tim_students;
drop policy if exists "tim_students_write_auth" on public.tim_students;
-- The roster stays publicly readable (by design — names, reg_ids and
-- groups are already visible to every student in the app).
create policy "tim_students_select_all" on public.tim_students
  for select to anon, authenticated using (true);
-- NO write policy: writes only via tim_students_sync (SA/Admin code).

-- ---- P5: vault + workspace (RPC-only) -------------------------------
alter table public.tim_vault_files enable row level security;
alter table public.tim_workspace_state enable row level security;
drop policy if exists "Authenticated write vault" on public.tim_vault_files;
drop policy if exists "Public read vault" on public.tim_vault_files;
drop policy if exists "Public write vault" on public.tim_vault_files;
drop policy if exists "Vault read" on public.tim_vault_files;
drop policy if exists "Vault write" on public.tim_vault_files;
drop policy if exists "Authenticated write workspace" on public.tim_workspace_state;
drop policy if exists "Public read workspace" on public.tim_workspace_state;
drop policy if exists "Public write workspace" on public.tim_workspace_state;
-- NO policies on either table: RPC-only by design (#12).

-- ---- verification (run the selects to confirm) ----------------------
select schemaname, tablename, policyname, permissive, roles, cmd
  from pg_policies
 where tablename in ('tim_google_users','tim_students','tim_vault_files','tim_workspace_state')
 order by tablename, policyname;
