-- =====================================================================
-- TRUST IN MED — Cloud student roster (tim_students)
-- Run ONCE in Supabase Dashboard > SQL Editor.
-- Safe to re-run (CREATE TABLE IF NOT EXISTS / ADD COLUMN IF NOT EXISTS).
--
-- Purpose: رقم القيد (student registration number) verification MUST
-- come from the cloud, NOT from the device's local student list.
-- The local list is empty on a fresh device, which is why valid
-- numbers used to say "رقم القيد غير موجود". The app now queries
-- this table FIRST (6s timeout) and only falls back to the local
-- list when Supabase is unreachable.
--
-- How the table is filled:
--   1. From the app: Super Admin panel "المستخدمون (Google)" >
--      "استيراد / مزامنة قائمة الطلاب إلى السحابة" upserts the
--      student list already on the admin's device into this table,
--      and "إضافة طالب إلى السحابة" adds one student directly.
--   2. Manually: INSERT rows in the SQL Editor if needed.
--
-- SECURITY NOTE — read this before relying on the policies below:
-- * SELECT is granted to `anon` AND `authenticated`. This is
--   deliberate and different from tim_google_users: a student
--   verifies his رقم القيد BEFORE any GoTrue session exists (the
--   app enters directly from the Google OAuth token), so the
--   lookup runs with the anon/public key. The table holds only
--   non-sensitive roster data (registration number, name, group)
--   — no codes, no hashes, no emails.
-- * INSERT / UPDATE / DELETE are granted to `authenticated`, because
--   Supabase has no way to know who "the Super Admin" is from the
--   anon/public key alone. The app itself only shows the sync/add
--   buttons to a Super-Admin session, but that is a UI rule, not
--   a database rule.
-- * To make writes truly Super-Admin-only at the database level,
--   the owner must do ONE of these (no UID is invented here):
--   1. Replace the write policy with a check on the Super Admin's
--      Supabase Auth UID, e.g.
--        CREATE POLICY "tim_students_sa_write" ON public.tim_students
--          FOR ALL TO authenticated
--          USING (auth.uid() = '<SUPER_ADMIN_AUTH_UID>')
--          WITH CHECK (auth.uid() = '<SUPER_ADMIN_AUTH_UID>');
--      (Find the UID in Supabase Dashboard > Authentication > Users,
--       after the Super Admin signs in with Google once.)
--   2. Or keep writes behind the service_role key / an Edge Function.
--   Until then, treat this table as "admin-managed, app-enforced".
-- =====================================================================

create table if not exists public.tim_students (
  reg_id     text primary key,          -- رقم القيد (registration number)
  name       text not null default '',  -- student name
  group_name text,                      -- practical group (e.g. "01") or group label
  theo_group text,                      -- theoretical group (e.g. "Group A – البنات")
  prac_group text,                      -- practical group number as text
  batch      text,                      -- batch (e.g. "Batch 11")
  gender     text,                      -- "أنثى" / "ذكر" (nullable)
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.tim_students enable row level security;

drop policy if exists "tim_students_select_all" on public.tim_students;
create policy "tim_students_select_all" on public.tim_students
  for select to anon, authenticated using (true);

drop policy if exists "tim_students_write_auth" on public.tim_students;
create policy "tim_students_write_auth" on public.tim_students
  for all to authenticated using (true) with check (true);
-- NOTE: tighten the write policy to the Super Admin UID as described
-- above (section "SECURITY NOTE") before sharing the app widely.

-- Keep updated_at fresh on every write.
create or replace function public.tim_students_touch()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists tim_students_touch_trg on public.tim_students;
create trigger tim_students_touch_trg
  before update on public.tim_students
  for each row execute function public.tim_students_touch();
