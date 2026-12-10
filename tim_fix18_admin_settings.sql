-- =====================================================================
-- TRUST IN MED — Fix 18: Admin must never hold canAccessSettings
-- (tim_fix18_admin_settings.sql)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained and
-- safe to re-run: UPDATEs are idempotent (they only change rows
-- whose value is wrong) + CREATE OR REPLACE only; it changes
-- nothing else. Do NOT run any other file with it.
--
-- WHY (proven by code trace on head a8b3b8f6):
-- The settled rule is «Settings visible ONLY to Super Admin», yet
-- the canonical template grants Admin canAccessSettings=true in
-- THREE places: createDefaultRolePermissions() and the
-- timFix16CanonicalPerms16() fallback in index.html, and the live
-- seed row in tim_role_permissions (SQL #23, line 54). The settings
-- router branch denies non-SA regardless, so today the harm is
-- latent — but hasPerm("canAccessSettings") resolves TRUE for Admin,
-- the templates page shows Admin's «دخول الإعدادات» as granted, and
-- the Super Admin can persist Admin=true to the cloud from the
-- templates page. The Fix 18 client corrects the two JS templates
-- and locks the column in the templates UI; this file corrects the
-- live cloud row and makes the server enforce the rule, so no
-- client — present or future — can store canAccessSettings=true
-- for any role except Super Admin.
--
-- WHAT IT DOES:
--   * UPDATEs public.tim_role_permissions: every non-Super-Admin
--     row gets canAccessSettings=false; the Super Admin row gets
--     canAccessSettings=true (a Super Admin with false would lock
--     himself out of the control center).
--   * Hardens tim_set_role_permissions (CREATE OR REPLACE, same
--     signature, same SA-code-only rule, same nine-key validation):
--     refuses canAccessSettings=true for any role except Super
--     Admin, and refuses canAccessSettings=false for Super Admin,
--     with error 'settings_system'. The client maps that error to
--     «صلاحية الإعدادات للنظام — للسوبر أدمن وحده، ولا تُغيَّر من
--     القوالب.»
--
-- RUN ORDER: Fix 18 SQL #26 — after the Fix 18 client push lands.
-- Until it runs, the client templates are corrected but the live
-- cloud row still says Admin=true; the router still blocks Admin
-- from Settings, so there is no live hole — only the latent
-- contradiction this file removes.
-- =====================================================================

-- ---- Correct the live rows (idempotent) ---------------------------
update public.tim_role_permissions
   set perms = perms || '{"canAccessSettings":false}'::jsonb,
       updated_at = now()
 where role <> 'Super Admin'
   and (perms ->> 'canAccessSettings') = 'true';

update public.tim_role_permissions
   set perms = perms || '{"canAccessSettings":true}'::jsonb,
       updated_at = now()
 where role = 'Super Admin'
   and (perms ->> 'canAccessSettings') = 'false';

-- ---- Harden the setter (Super Admin code only, as before) ---------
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
  -- FIX 18 (GAP-18-1/2): «دخول الإعدادات» is a SYSTEM permission —
  -- Super Admin only, by the settled rule. It is true for Super
  -- Admin and false for every other role, and no save may change
  -- that (the templates UI locks the column; the server refuses
  -- a value that contradicts the rule).
  if p_role = 'Super Admin' and (p_perms ->> 'canAccessSettings') <> 'true' then
    return jsonb_build_object('ok', false, 'error', 'settings_system');
  end if;
  if p_role <> 'Super Admin' and (p_perms ->> 'canAccessSettings') <> 'false' then
    return jsonb_build_object('ok', false, 'error', 'settings_system');
  end if;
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
-- Expected: Super Admin true; Admin, Doctor, Representative, Student
-- all false.
select role, perms ->> 'canAccessSettings' as can_access_settings
  from public.tim_role_permissions order by role;
