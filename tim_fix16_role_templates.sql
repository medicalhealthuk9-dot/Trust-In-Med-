-- =====================================================================
-- TRUST IN MED — Fix 16: cloud role-permission templates
-- (tim_fix16_role_templates.sql)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained and
-- safe to re-run: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE
-- only; it changes nothing else. Do NOT run any other file with it.
--
-- WHY (proven by code trace on head 400ac69):
-- The role-permission matrix lives ONLY in per-device localStorage
-- (extState.rolePermissions). The Accounts page itself says so:
-- «الصلاحيات هنا محلية على هذا الجهاز فقط — لا تنتقل للأجهزة
-- الأخرى». So a NEW Rep on her own phone gets the DEFAULTS, not
-- the Super Admin's edited matrix, and a stale device can keep a
-- matrix the template no longer grants. This file stores the
-- matrix in the cloud: the Super Admin edits it from the
-- «قوالب الصلاحيات» page, every device reads it on boot, and a
-- new holder of a role gets that role's permissions automatically
-- — no per-account setup step anywhere.
--
-- WHAT IT CREATES:
--   * public.tim_role_permissions (role text PK, perms jsonb) —
--     seeded with the canonical template (identical to
--     createDefaultRolePermissions() in index.html). RLS enabled,
--     NO policies: nobody reads/writes it directly.
--   * tim_get_role_permissions() — public read, returns
--     {ok:true, matrix:{role: perms}}. No code needed (the matrix
--     is UI gating; the server still enforces every action by role
--     in its own RPCs).
--   * tim_set_role_permissions(p_code, p_role, p_perms) — Super
--     Admin code ONLY (proved against the tim_access_codes hashes).
--     Validates the role (one of the five) and that perms carries
--     exactly the nine permission keys as booleans; upserts the row.
--
-- RUN ORDER: Fix 16 SQL #23 — after the Fix 16 client push lands.
-- Until it runs, the client uses the canonical template and says so
-- honestly on the templates page.
-- =====================================================================

create table if not exists public.tim_role_permissions (
  role       text primary key,
  perms      jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.tim_role_permissions enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- Seed with the canonical template (identical to
-- createDefaultRolePermissions() in index.html). Existing rows are
-- never overwritten by a re-run.
insert into public.tim_role_permissions (role, perms) values
  ('Super Admin',    '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":true,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":true}'::jsonb),
  ('Admin',          '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":true,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb),
  ('Doctor',         '{"canAdd":true,"canEdit":true,"canDelete":false,"canApprove":false,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb),
  ('Representative', '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":false,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb),
  ('Student',        '{"canAdd":false,"canEdit":false,"canDelete":false,"canApprove":false,"canUploadFiles":false,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb)
on conflict (role) do nothing;

-- ---- Read the matrix (public; UI gating only) ----------------------
create or replace function public.tim_get_role_permissions()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_matrix jsonb;
begin
  select coalesce(jsonb_object_agg(role, perms), '{}'::jsonb)
    into v_matrix
    from public.tim_role_permissions;
  return jsonb_build_object('ok', true, 'matrix', v_matrix);
end;
$$;
grant execute on function public.tim_get_role_permissions() to anon, authenticated;

-- ---- Set one role's permissions (Super Admin code only) ------------
create or replace function public.tim_set_role_permissions(
  p_code text, p_role text, p_perms jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_key text;
  v_keys text[] := array['canAdd','canEdit','canDelete','canApprove','canUploadFiles','canViewLibrary','canDownloadFiles','canExportReports','canAccessSettings'];
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role <> 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_role not in ('Super Admin', 'Admin', 'Doctor', 'Representative', 'Student') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if p_perms is null or jsonb_typeof(p_perms) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'perms_required');
  end if;
  -- Every one of the nine keys must be present and boolean; a
  -- partial matrix must never silently grant or drop a permission.
  foreach v_key in array v_keys loop
    if (p_perms ->> v_key) is null or (p_perms ->> v_key) not in ('true', 'false') then
      return jsonb_build_object('ok', false, 'error', 'bad_perms');
    end if;
  end loop;
  insert into public.tim_role_permissions (role, perms, updated_at)
  values (p_role, p_perms, now())
  on conflict (role) do update set
    perms = excluded.perms,
    updated_at = now();
  return jsonb_build_object('ok', true, 'role', p_role);
end;
$$;
grant execute on function public.tim_set_role_permissions(text, text, jsonb) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select role from public.tim_role_permissions order by role;
