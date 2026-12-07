-- TRUST IN MED — Google Sign-In users (tim_google_users)
-- Run ONCE in Supabase Dashboard > SQL Editor.
-- Safe to re-run (CREATE TABLE IF NOT EXISTS / DO blocks).
--
-- Purpose: the Super Admin adds a Google email + role (+ subject for
-- doctors) from the in-app panel "إدارة حسابات Google". When that
-- person signs in with Google, the app looks up this table and opens
-- the right portal (Student / Doctor filtered to his subject /
-- Admin / Super Admin). Anyone NOT in this table still signs in,
-- but only as a read-only Student.
--
-- A student who signs in with Google is asked ONCE for his رقم القيد
-- (registration number); the app verifies it against the existing
-- student records and stores the link in linked_student_id below,
-- so later Google sign-ins open his own personal student page
-- directly, without asking for the number again.
--
-- SECURITY NOTE — read this before relying on the policies below:
-- * SELECT is granted to `authenticated` (a signed-in Google user).
--   The app looks the role up AFTER Google sign-in, so this works.
-- * INSERT / UPDATE / DELETE are granted to `authenticated` too,
--   because Supabase has no way to know who "the Super Admin" is
--   from the anon/public key alone. The app itself only shows the
--   add/delete buttons to a Super-Admin session, but that is a UI
--   rule, not a database rule.
-- * To make writes truly Super-Admin-only at the database level,
--   the owner must do ONE of these (no UID is invented here):
--   1. Replace the write policies with a check on the Super Admin's
--      Supabase Auth UID, e.g.
--        CREATE POLICY "tim_google_users_sa_write" ON public.tim_google_users
--          FOR ALL TO authenticated
--          USING (auth.uid() = '<SUPER_ADMIN_AUTH_UID>')
--          WITH CHECK (auth.uid() = '<SUPER_ADMIN_AUTH_UID>');
--      (Find the UID in Supabase Dashboard > Authentication > Users,
--       after the Super Admin signs in with Google once.)
--   2. Or keep writes behind the service_role key / an Edge Function.
--   Until then, treat this table as "admin-managed, app-enforced".

create table if not exists public.tim_google_users (
  email      text primary key,          -- lowercased Google email
  role       text not null default 'Student'
             check (role in ('Student', 'Doctor', 'Admin', 'Representative', 'Super Admin')),
  subject    text,                      -- subject name for doctors (e.g. Pathology)
  name       text,                      -- display name (optional)
  linked_student_id text,           -- رقم القيد linked to this Google email (set at first Google sign-in)
  active     boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Safe upgrade for tables created before the student-ID link existed:
alter table public.tim_google_users add column if not exists linked_student_id text;

create index if not exists tim_google_users_email_idx
  on public.tim_google_users (lower(email));

alter table public.tim_google_users enable row level security;

drop policy if exists "tim_google_users_select_auth" on public.tim_google_users;
create policy "tim_google_users_select_auth" on public.tim_google_users
  for select to authenticated using (true);

drop policy if exists "tim_google_users_write_auth" on public.tim_google_users;
create policy "tim_google_users_write_auth" on public.tim_google_users
  for all to authenticated using (true) with check (true);
-- NOTE: tighten the write policy to the Super Admin UID as described
-- above (section "SECURITY NOTE") before sharing the app widely.

-- Keep updated_at fresh on every write.
create or replace function public.tim_google_users_touch()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists tim_google_users_touch_trg on public.tim_google_users;
create trigger tim_google_users_touch_trg
  before update on public.tim_google_users
  for each row execute function public.tim_google_users_touch();

-- ---- Upgrade 2026-12-07 (§Google-Users): sign-in tracking + personal codes ----
-- Safe to re-run. The app reads/writes these columns when present and
-- falls back gracefully when they are not added yet — but add them so
-- the Super Admin panel can show first/last sign-in and code changes
-- from the cloud, not only from this device.
alter table public.tim_google_users add column if not exists first_seen timestamptz;
alter table public.tim_google_users add column if not exists last_seen timestamptz;
-- Personal access code of a student (for the old code-based entry).
-- Stored ONLY as a SHA-256 hash ("tim::" + code), computed in the app
-- with the same function as tim_hash_code. The plaintext code and the
-- hash are NEVER shown in the app UI — the Super Admin sees only the
-- DATE the student changed his code (code_changed_at).
alter table public.tim_google_users add column if not exists personal_code_hash text;
alter table public.tim_google_users add column if not exists code_changed_at timestamptz;

-- ---- Upgrade 2026-12-07 (§Google-Doctor): doctor job numbers ----
-- The Super Admin adds a doctor with a job number (رقم الوظيفة,
-- required, unique) + a subject chosen by the admin + a type
-- (doctor_type: 'theo' = دكتور نظري, 'prac' = دكتور عملي) + an
-- optional practical group (prac_group). The doctor then signs in
-- with his Google email (confirming his job number once) or with
-- his job number alone, and lands in HIS SUBJECT ONLY.
alter table public.tim_google_users add column if not exists job_number text;
alter table public.tim_google_users add column if not exists doctor_type text
  check (doctor_type is null or doctor_type in ('theo', 'prac'));
alter table public.tim_google_users add column if not exists prac_group text;
create unique index if not exists tim_google_users_job_number_idx
  on public.tim_google_users (job_number) where job_number is not null;
