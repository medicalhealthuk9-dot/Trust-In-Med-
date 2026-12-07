-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (F-01/C1): admin-write RPCs
-- =====================================================================
-- WHY: tim_google_users still has `authenticated using (true)` policies
-- and the client writes it directly (upsert/delete). ANY Gmail holder
-- can upsert his own role to Admin/Doctor, overwrite anyone's
-- personal_code_hash, or delete rows. The same holds for the roster
-- (tim_students, authenticated write) and the workspace
-- (tim_workspace_state, any signed-in user). The client clamp only
-- protects the APP's own path, never a direct API call.
--
-- WHAT: five SECURITY DEFINER RPCs. Every one proves the caller's role
-- SERVER-SIDE with tim_validate_code(p_code) — the Super Admin / Admin
-- access code — and enforces the SAME permission matrix the panel
-- handlers enforce in the client (see timGoogleManagePermission /
-- timGoogleRoleChangeAllowed in index.html):
--   * Super Admin: everything, except a Google email can NEVER be made
--     Super Admin, and personal_code_hash can NEVER be set here.
--   * Admin: student + مندوب rows only; never Super Admin / Doctor /
--     Admin rows; may promote to مندوب or demote مندوب to student only.
--   * مندوب: student rows only, linked رقم القيد only, never a role
--     change, never creates an account from the manage path.
--   * Linking a رقم القيد that carries a personal code is REFUSED
--     (error 'code_protected') — re-linking a protected student needs
--     that student's own code proof, never an admin override.
--   * Changing a doctor's job number clears job_verified_at, so the
--     doctor must verify the NEW number on his next sign-in.
--   * A job number must be unique across doctors (duplicate refused).
--
-- RUN ORDER: after Stage 1 (tim_security_audit_fix.sql) and after
-- tim_doctor_job_email.sql. Idempotent (CREATE OR REPLACE).
-- AFTER RUNNING: migrate the client off direct upserts (timGoogleSaveUser
-- cloud upsert, panel delete, roster sync, workspace push, vault sync)
-- and THEN run the rewritten Stage 2, which revokes the direct policies.
-- Until that migration lands, these RPCs exist but the direct paths do
-- not disappear — C1 stays open. Do NOT run Stage 2 before migrating.
-- =====================================================================

-- ---- helper: role matrix for one target row --------------------------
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
    return p_new_role in ('Representative', 'Student');
  end if;
  if p_actor_role = 'Representative' then
    if p_target_role <> 'Student' then return false; end if;
    return p_new_role is null or p_new_role = 'Student';
  end if;
  return false;
end;
$$;

-- ---- 1) upsert one Google user (panel add / manage / record-signin) --
create or replace function public.tim_google_admin_upsert(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
  v_prev  public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_role text;
  v_new_role text;
  v_link text;
  v_job  text;
  v_dup  text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor not in ('Super Admin', 'Admin', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_row ->> 'email', '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  v_role := coalesce(v_prev.role, 'Student');
  v_new_role := nullif(btrim(coalesce(p_row ->> 'role', '')), '');
  if v_new_role = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'no_google_super_admin');
  end if;
  if v_new_role is not null and v_new_role not in ('Student', 'Representative', 'Doctor', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if not public.tim_admin_can_manage(v_actor, v_role, v_new_role) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- A مندوب may not CREATE accounts from the manage path.
  if not v_has_prev and v_actor = 'Representative' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  -- Linking a code-protected رقم القيد is refused outright.
  if v_link is not null and v_link is distinct from v_prev.linked_student_id then
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link
                  and g.personal_code_hash is not null
                  and btrim(g.personal_code_hash) <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
  end if;
  v_job := nullif(regexp_replace(btrim(coalesce(p_row ->> 'job_number', '')), '[\s-]', '', 'g'), '');
  if v_job is not null and coalesce(v_new_role, v_role) = 'Doctor' then
    select email into v_dup from public.tim_google_users
     where job_number is not null
       and regexp_replace(job_number, '[\s-]', '', 'g') = v_job
       and lower(email) <> v_email limit 1;
    if v_dup is not null then
      return jsonb_build_object('ok', false, 'error', 'job_number_taken');
    end if;
  end if;
  insert into public.tim_google_users
    (email, role, subject, name, active, linked_student_id,
     first_seen, last_seen, code_changed_at, job_number,
     job_verified_at, doctor_type, prac_group, updated_at)
  values
    (v_email,
     coalesce(v_new_role, v_role),
     nullif(btrim(coalesce(p_row ->> 'subject', '')), ''),
     nullif(btrim(coalesce(p_row ->> 'name', '')), ''),
     coalesce((p_row ->> 'active')::boolean, true),
     v_link,
     coalesce(nullif(btrim(coalesce(p_row ->> 'first_seen', '')), '')::timestamptz, now()),
     now(),
     nullif(btrim(coalesce(p_row ->> 'code_changed_at', '')), '')::timestamptz,
     case when coalesce(v_new_role, v_role) = 'Doctor' then v_job else null end,
     -- a changed job number voids the old verification
     case when v_job is distinct from v_prev.job_number then null
          else v_prev.job_verified_at end,
     nullif(btrim(coalesce(p_row ->> 'doctor_type', '')), ''),
     nullif(btrim(coalesce(p_row ->> 'prac_group', '')), ''),
     now())
  on conflict (email) do update set
    role = excluded.role,
    subject = excluded.subject,
    name = excluded.name,
    active = excluded.active,
    linked_student_id = excluded.linked_student_id,
    last_seen = now(),
    job_number = excluded.job_number,
    job_verified_at = excluded.job_verified_at,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    updated_at = now();
  -- personal_code_hash is NEVER written by this RPC (codes only move
  -- through tim_google_set_personal_code, with current-code proof).
  return jsonb_build_object('ok', true, 'email', v_email);
end;
$$;
grant execute on function public.tim_google_admin_upsert(text, jsonb) to anon, authenticated;

-- ---- 2) delete one Google user ---------------------------------------
create or replace function public.tim_google_admin_delete(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_target text;
  v_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor not in ('Super Admin', 'Admin', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_target := lower(btrim(coalesce(p_email, '')));
  select role into v_role from public.tim_google_users where lower(email) = v_target;
  if not found then return jsonb_build_object('ok', false, 'error', 'not_found'); end if;
  if not public.tim_admin_can_manage(v_actor, v_role, null) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor = 'Representative' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_google_users where lower(email) = v_target;
  return jsonb_build_object('ok', true, 'email', v_target);
end;
$$;
grant execute on function public.tim_google_admin_delete(text, text) to anon, authenticated;

-- ---- 3) record a Google sign-in (no role/link changes) ---------------
-- Only touches last_seen (and name on first sight). If a Google JWT is
-- present it must belong to the same email; without a JWT only an
-- EXISTING row's last_seen is updated — never an insert, never a role.
create or replace function public.tim_google_record_signin(
  p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_jwt_email text;
  v_email text;
  v_exists boolean;
begin
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' then return jsonb_build_object('ok', false, 'error', 'email_required'); end if;
  v_jwt_email := nullif(auth.jwt() ->> 'email', '');
  if v_jwt_email is not null and lower(v_jwt_email) <> v_email then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select exists(select 1 from public.tim_google_users where lower(email) = v_email) into v_exists;
  if v_exists then
    update public.tim_google_users
       set last_seen = now(),
           name = coalesce(nullif(btrim(coalesce(p_name, '')), ''), name),
           updated_at = now()
     where lower(email) = v_email;
    return jsonb_build_object('ok', true, 'known', true);
  end if;
  if v_jwt_email is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  insert into public.tim_google_users (email, role, name, active, first_seen, last_seen, updated_at)
  values (v_email, 'Student', nullif(btrim(coalesce(p_name, '')), ''), true, now(), now(), now());
  return jsonb_build_object('ok', true, 'known', false);
end;
$$;
grant execute on function public.tim_google_record_signin(text, text) to anon, authenticated;

-- ---- 4) roster sync (replaces direct tim_students upserts) -----------
create or replace function public.tim_students_sync(
  p_code text, p_rows jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_row jsonb;
  v_saved int := 0;
  v_reg text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'rows_required');
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows');
  end if;
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    if v_reg = '' then continue; end if;
    insert into public.tim_students (reg_id, name, group_name, theo_group, prac_group, batch, gender, updated_at)
    values (v_reg,
            btrim(coalesce(v_row ->> 'name', '')),
            nullif(btrim(coalesce(v_row ->> 'group_name', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'theo_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'prac_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'batch', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'gender', '')), ''),
            now())
    on conflict (reg_id) do update set
      name = excluded.name, group_name = excluded.group_name,
      theo_group = excluded.theo_group, prac_group = excluded.prac_group,
      batch = excluded.batch, gender = excluded.gender, updated_at = now();
    v_saved := v_saved + 1;
  end loop;
  return jsonb_build_object('ok', true, 'saved', v_saved);
end;
$$;
grant execute on function public.tim_students_sync(text, jsonb) to anon, authenticated;

-- ---- 5) workspace save (replaces direct tim_workspace_state upsert) --
create or replace function public.tim_workspace_save(
  p_code text, p_id text, p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload_required');
  end if;
  insert into public.tim_workspace_state (id, payload, updated_by, updated_at)
  values (coalesce(nullif(btrim(p_id), ''), 'batch_11_official'), p_payload, v_role, now())
  on conflict (id) do update set
    payload = excluded.payload, updated_by = excluded.updated_by, updated_at = now();
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_workspace_save(text, text, jsonb) to anon, authenticated;
