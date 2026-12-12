-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 8 (cells 71-80) SQL #36
-- users / role templates / doctors consolidation.
-- Parent runs AFTER #32 (server scope) + NULL-gate patch + #33
-- (entry) + #34 (quiz/results) + #35 (messaging/users), in order.
-- Idempotent. No code/hash value is ever returned or audited.
-- NULL-gate rule throughout: validate/actor results are compared
-- with coalesce(...) / is distinct from, never bare <> / not in
-- (tim_validate_code returns NULL for a bogus code).
-- =====================================================================

-- ---- 0) Schema guards (additive only) --------------------------------
alter table public.tim_google_users
  add column if not exists subject text,
  add column if not exists name text,
  add column if not exists linked_student_id text,
  add column if not exists personal_code_hash text,
  add column if not exists code_changed_at timestamptz,
  add column if not exists job_number text,
  add column if not exists job_verified_at timestamptz,
  add column if not exists doctor_type text,
  add column if not exists prac_group text,
  add column if not exists theo_groups text,
  add column if not exists rep_scope text,
  add column if not exists unlinked_at timestamptz,
  add column if not exists first_seen timestamptz,
  add column if not exists last_seen timestamptz;
alter table public.tim_doctor_accounts
  add column if not exists code_changed_at timestamptz,
  add column if not exists prac_group text,
  add column if not exists theo_groups text,
  add column if not exists email text;
create table if not exists public.tim_role_permissions (
  role text primary key,
  perms jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.tim_role_permissions enable row level security;
create table if not exists public.tim_audit_log (
  id bigserial primary key,
  action text not null,
  details text,
  actor_role text,
  actor_name text,
  actor_email text,
  created_at timestamptz not null default now()
);
alter table public.tim_audit_log enable row level security;

-- Normalized job number: spaces/dashes folded (cell 77).
create or replace function public.tim_fix23_norm_job23(p_job text)
returns text language sql immutable as $$
  select nullif(regexp_replace(btrim(coalesce(p_job, '')), '[\s-]', '', 'g'), '')
$$;
revoke execute on function public.tim_fix23_norm_job23(text)
  from public, anon, authenticated;

-- ---- 1) Cell 72: template enforcement helper -------------------------
-- Cloud matrix is authoritative. canAccessSettings is system-fixed
-- (Super Admin only) whatever the matrix says. A missing matrix row
-- falls back to the canonical template (same values as the client).
create or replace function public.tim_fix23_template_allows23(
  p_role text, p_key text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := btrim(coalesce(p_role, ''));
  v_key text := btrim(coalesce(p_key, ''));
  v_perms jsonb;
  v_canonical jsonb := jsonb_build_object(
    'Super Admin',    '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":true,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":true}'::jsonb,
    'Admin',          '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":true,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb,
    'Doctor',         '{"canAdd":true,"canEdit":true,"canDelete":false,"canApprove":false,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb,
    'Representative', '{"canAdd":true,"canEdit":true,"canDelete":true,"canApprove":false,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb,
    'Student',        '{"canAdd":false,"canEdit":false,"canDelete":false,"canApprove":false,"canUploadFiles":false,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}'::jsonb);
begin
  if coalesce(v_role, '') not in
       ('Super Admin', 'Admin', 'Doctor', 'Representative', 'Student') then
    return false;
  end if;
  if v_key = 'canAccessSettings' then
    return v_role = 'Super Admin';
  end if;
  if coalesce(v_key, '') not in ('canAdd', 'canEdit', 'canDelete',
       'canApprove', 'canUploadFiles', 'canViewLibrary',
       'canDownloadFiles', 'canExportReports') then
    return false;
  end if;
  select perms into v_perms from public.tim_role_permissions
   where role = v_role;
  if v_perms is null or jsonb_typeof(v_perms -> v_key) is distinct from 'boolean' then
    v_perms := v_canonical -> v_role;
  end if;
  return coalesce((v_perms ->> v_key)::boolean, false);
end;
$$;
revoke execute on function public.tim_fix23_template_allows23(text, text)
  from public, anon, authenticated;

-- Template setter: NULL-safe role gate (p_role NULL used to pass
-- `p_role not in (...)` as NULL), settings forced, audited, verified.
create or replace function public.tim_set_role_permissions(
  p_code text, p_role text, p_perms jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_key text;
  v_keys text[] := array['canAdd','canEdit','canDelete','canApprove',
    'canUploadFiles','canViewLibrary','canDownloadFiles',
    'canExportReports','canAccessSettings'];
  v_perms jsonb;
  v_saved jsonb;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if coalesce(btrim(coalesce(p_role, '')), '') not in
       ('Super Admin', 'Admin', 'Doctor', 'Representative', 'Student') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if p_perms is null or jsonb_typeof(p_perms) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'perms_required');
  end if;
  foreach v_key in array v_keys loop
    if jsonb_typeof(p_perms -> v_key) is distinct from 'boolean' then
      return jsonb_build_object('ok', false, 'error', 'bad_perms');
    end if;
  end loop;
  v_perms := p_perms || jsonb_build_object(
    'canAccessSettings', btrim(p_role) = 'Super Admin');
  insert into public.tim_role_permissions (role, perms, updated_at)
  values (btrim(p_role), v_perms, now())
  on conflict (role) do update
    set perms = excluded.perms, updated_at = now();
  select perms into v_saved from public.tim_role_permissions
   where role = btrim(p_role);
  perform public.tim_fix23_audit23(v_actor, 'ROLE_TEMPLATE_SET', btrim(p_role));
  return jsonb_build_object('ok', true, 'role', btrim(p_role),
    'perms', v_saved, 'verified', v_saved = v_perms);
end;
$$;
grant execute on function public.tim_set_role_permissions(text, text, jsonb)
  to anon, authenticated;

-- ---- 2) Cell 73: duplicate reg_id fail-closed everywhere -------------
-- Announcements scope: duplicate roster row = no scope (was limit 1).
create or replace function public.tim_ann_my_scopes(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_norm text := btrim(coalesce(p_reg_id, ''));
  v_nozero text;
  v_n int;
  v_prac int;
  v_theo text;
begin
  if v_norm = '' then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_nozero := ltrim(v_norm, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  select count(*) into v_n from public.tim_students s
   where s.reg_id in (v_norm, v_nozero);
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select s.reg_id, s.prac_group, s.group_name, s.theo_group, s.gender
    into v_row
    from public.tim_students s
   where s.reg_id in (v_norm, v_nozero)
   limit 1;
  v_prac := coalesce(public.tim_fix23_prac_int(v_row.prac_group),
                     public.tim_fix23_prac_int(v_row.group_name));
  v_theo := public.tim_fix23_gender_theo(v_row.gender);
  if v_theo = '' then
    v_theo := case
      when coalesce(v_row.theo_group, '') ilike '%Group B%'
           or btrim(coalesce(v_row.theo_group, '')) = 'B'
           or coalesce(v_row.theo_group, '') ilike '%العيال%' then 'B'
      when coalesce(v_row.theo_group, '') ilike '%Group A%'
           or btrim(coalesce(v_row.theo_group, '')) = 'A'
           or coalesce(v_row.theo_group, '') ilike '%البنات%' then 'A'
      else '' end;
  end if;
  return jsonb_build_object('ok', true, 'prac', v_prac, 'theo', v_theo);
end;
$$;
grant execute on function public.tim_ann_my_scopes(text)
  to anon, authenticated;

-- Own results: roster-duplicate reg_id returns NOTHING on every
-- proof path (results key by reg_id and would alias both twins).
create or replace function public.tim_get_my_results(
  p_reg_id text, p_code text default null)
returns setof public.tim_student_results
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_email text;
  v_linked text;
  v_gu_count int;
  v_gu_email text;
begin
  if v_reg = '' then return; end if;
  if (select count(*) from public.tim_students s where s.reg_id = v_reg) <> 1 then
    return;
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email)
       and g.active is distinct from false
     limit 1;
    if v_linked is not null and btrim(v_linked) = v_reg then
      return query
        select r.* from public.tim_student_results r
         where r.reg_id = v_reg
         order by r.exam_name, r.subject;
      return;
    end if;
  end if;
  if p_code is not null and length(btrim(p_code)) > 0 then
    select count(*) into v_gu_count
      from public.tim_google_users g
     where g.linked_student_id = v_reg
       and g.active is distinct from false;
    if v_gu_count = 1 then
      select g.email into v_gu_email
        from public.tim_google_users g
       where g.linked_student_id = v_reg
         and g.active is distinct from false
       limit 1;
      if v_gu_email is not null
         and public.tim_validate_student_code(v_gu_email, p_code) then
        return query
          select r.* from public.tim_student_results r
           where r.reg_id = v_reg
           order by r.exam_name, r.subject;
        return;
      end if;
    end if;
  end if;
  return;
end;
$$;
grant execute on function public.tim_get_my_results(text, text)
  to anon, authenticated;

-- Entry linking: roster must hold EXACTLY ONE student with the
-- number (was: no roster check at all — any number linked).
create or replace function public.tim_google_link_self(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_other text;
  v_role text;
  v_n int;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_email := lower(btrim(v_email));
  if v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'regid_required');
  end if;
  select count(*) into v_n from public.tim_students s where s.reg_id = v_reg;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select role into v_role from public.tim_google_users
   where lower(email) = v_email;
  if found and coalesce(v_role, 'Student') <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if exists (select 1 from public.tim_google_users
              where linked_student_id = v_reg
                and lower(email) <> v_email
                and coalesce(btrim(personal_code_hash), '') <> '') then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  insert into public.tim_google_users
    (email, role, linked_student_id, active, first_seen, last_seen, updated_at)
  values (v_email, 'Student', v_reg, true, now(), now(), now())
  on conflict (email) do update set
    linked_student_id = excluded.linked_student_id,
    unlinked_at = null,
    last_seen = now(),
    updated_at = now();
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_self(text)
  to anon, authenticated;

create or replace function public.tim_google_link_by_code(
  p_email text, p_code text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_other text;
  v_unlinked timestamptz;
  v_role text;
  v_n int;
begin
  if v_email = '' or v_reg = '' or p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  select count(*) into v_n from public.tim_students s where s.reg_id = v_reg;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select unlinked_at, role into v_unlinked, v_role
    from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if coalesce(v_role, '') <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_unlinked is not null then
    return jsonb_build_object('ok', false, 'error', 'unlinked');
  end if;
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if exists (select 1 from public.tim_google_users
              where linked_student_id = v_reg
                and lower(email) <> v_email
                and coalesce(btrim(personal_code_hash), '') <> '') then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  update public.tim_google_users
     set linked_student_id = v_reg, unlinked_at = null,
         last_seen = now(), updated_at = now()
   where lower(email) = v_email;
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_by_code(text, text, text)
  to anon, authenticated;

-- Duplicate list for SA/Admin: exact numbers, names, groups, linked
-- emails. No merge is performed or implied.
create or replace function public.tim_duplicate_reg_ids23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_rows jsonb;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by reg_id), '[]'::jsonb)
    into v_rows
    from (
      select s.reg_id,
             jsonb_build_object(
               'reg_id', s.reg_id,
               'students', jsonb_agg(jsonb_build_object(
                 'name', s.name, 'gender', s.gender,
                 'theo_group', s.theo_group, 'prac_group', s.prac_group,
                 'group_name', s.group_name) order by s.name),
               'linked_emails', coalesce((
                 select jsonb_agg(lower(g.email) order by lower(g.email))
                   from public.tim_google_users g
                  where g.linked_student_id = s.reg_id), '[]'::jsonb)
             ) as row_json
        from public.tim_students s
       where nullif(btrim(coalesce(s.reg_id, '')), '') is not null
       group by s.reg_id
      having count(*) > 1
    ) t;
  return jsonb_build_object('ok', true, 'rows', v_rows,
    'count', jsonb_array_length(v_rows));
end;
$$;
grant execute on function public.tim_duplicate_reg_ids23(text)
  to anon, authenticated;

-- ---- 3) Cells 74-78: ONE authoritative doctor write ------------------
-- Writes Google row + section-67 account in ONE transaction and
-- returns both read back. Catalog is mirrored client-side from the
-- verified row. Every surface (SA card, users manage, Add Hub,
-- legacy add/edit) routes here; other surfaces are read-only.
create or replace function public.tim_doctor_save_all23(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_name text := btrim(coalesce(p_row ->> 'name', ''));
  v_old_name text := btrim(coalesce(p_row ->> 'old_name', ''));
  v_subjects text[];
  v_job text := public.tim_fix23_norm_job23(p_row ->> 'job_number');
  v_type text := lower(btrim(coalesce(p_row ->> 'doctor_type', '')));
  v_prac text;
  v_theo text;
  v_prev public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_active boolean;
  v_google jsonb;
  v_account jsonb;
  v_division text;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Cell 72: template permission enforced server-side.
  select * into v_prev from public.tim_google_users
   where lower(email) = v_email;
  v_has_prev := found;
  if not public.tim_fix23_template_allows23(
       v_actor ->> 'role', case when v_has_prev then 'canEdit' else 'canAdd' end) then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'doctor_email_required');
  end if;
  if (select count(*) from public.tim_google_users g
       where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  if v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_required');
  end if;
  select coalesce(array_agg(distinct btrim(x)), '{}') into v_subjects
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_row -> 'subjects') = 'array'
           then p_row -> 'subjects'
           else jsonb_build_array(coalesce(p_row ->> 'subject', '')) end) x
   where btrim(x) <> '';
  if coalesce(array_length(v_subjects, 1), 0) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
  end if;
  if v_job is null then
    return jsonb_build_object('ok', false, 'error', 'job_number_required');
  end if;
  if coalesce(v_type, '') not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
  end if;
  if v_type in ('prac', 'both') then
    v_prac := public.tim_fix23_canon_groups23('prac', p_row ->> 'prac_group');
    if v_prac is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_prac := '';
  end if;
  if v_type in ('theo', 'both') then
    v_theo := public.tim_fix23_canon_groups23('theo', p_row ->> 'theo_groups');
    if v_theo is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_theo := '';
  end if;
  -- Role conversion needs explicit confirmation (cell 76).
  if v_has_prev and coalesce(v_prev.role, '') <> 'Doctor'
     and coalesce((p_row ->> 'confirm_conversion')::boolean, false) is not true then
    return jsonb_build_object('ok', false,
      'error', 'role_conversion_requires_confirm');
  end if;
  if v_has_prev and coalesce(v_prev.role, '') = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Job uniqueness, normalized, whole refusal (cell 77). An inactive
  -- doctor's number still blocks reuse — named, never silent.
  if exists (select 1 from public.tim_google_users g
              where lower(g.email) <> v_email
                and public.tim_fix23_norm_job23(g.job_number) = v_job) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  -- Same-name section-67 ambiguity: an account with this name bound
  -- to a DIFFERENT email is never merged into this doctor.
  if exists (select 1 from public.tim_doctor_accounts a
              where lower(btrim(a.name)) = lower(v_name)
                and coalesce(lower(btrim(a.email)), '') <> ''
                and lower(btrim(a.email)) <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name)
     and exists (select 1 from public.tim_doctor_accounts a
                  where lower(btrim(a.name)) = lower(v_name)
                    and coalesce(lower(btrim(a.email)), '') <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  -- Active: omitted preserves; explicit boolean only (cell 78).
  if p_row ? 'active' and jsonb_typeof(p_row -> 'active') = 'boolean' then
    v_active := (p_row ->> 'active')::boolean;
  elsif p_row ? 'active' then
    return jsonb_build_object('ok', false, 'error', 'bad_active');
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_division := v_type;
  -- Google row (subject = first subject; full list lives in §67 +
  -- catalog, both written below/from the verified row).
  insert into public.tim_google_users
    (email, role, subject, name, linked_student_id, active,
     job_number, doctor_type, prac_group, theo_groups, rep_scope,
     first_seen, last_seen, updated_at)
  values (v_email, 'Doctor', v_subjects[1], v_name, null, v_active,
          v_job, case when v_type = 'both' then coalesce(nullif(v_prev.doctor_type, ''), 'prac') else v_type end,
          v_prac, v_theo, null, now(), now(), now())
  on conflict (email) do update set
    role = 'Doctor',
    subject = excluded.subject,
    name = excluded.name,
    linked_student_id = null,
    active = excluded.active,
    job_number = excluded.job_number,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = null,
    updated_at = now();
  -- Section-67 account: rename migrates the name-keyed row.
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name) then
    update public.tim_doctor_accounts a
       set name = v_name, updated_at = now()
     where lower(btrim(a.name)) = lower(v_old_name)
       and (coalesce(lower(btrim(a.email)), '') = ''
            or lower(btrim(a.email)) = v_email);
  end if;
  insert into public.tim_doctor_accounts
    (name, subjects, division, active, prac_group, theo_groups, email,
     created_at, updated_at)
  values (v_name, to_jsonb(v_subjects), v_division, v_active,
          nullif(v_prac, ''), nullif(v_theo, ''), v_email, now(), now())
  on conflict (name) do update set
    subjects = excluded.subjects,
    division = excluded.division,
    active = excluded.active,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    email = excluded.email,
    updated_at = now();
  -- Disable revokes sessions immediately (cell 78); the trigger in
  -- section 5 covers every other write path too.
  if v_active is false then
    delete from public.tim_doctor_sessions where lower(email) = v_email;
    delete from public.tim_device_sessions where lower(email) = v_email;
  end if;
  select jsonb_build_object(
           'email', lower(g.email), 'name', g.name, 'role', g.role,
           'subject', g.subject, 'job_number', g.job_number,
           'doctor_type', g.doctor_type, 'prac_group', g.prac_group,
           'theo_groups', g.theo_groups, 'active', g.active,
           'code_changed_at', g.code_changed_at)
    into v_google
    from public.tim_google_users g where lower(g.email) = v_email;
  select jsonb_build_object(
           'name', a.name, 'subjects', a.subjects,
           'division', a.division, 'active', a.active,
           'prac_group', coalesce(a.prac_group, ''),
           'theo_groups', coalesce(a.theo_groups, ''),
           'email', coalesce(a.email, ''),
           'has_code', a.code_hash is not null,
           'code_changed_at', a.code_changed_at)
    into v_account
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_SAVE_ALL',
    v_email || ' subjects=' || array_to_string(v_subjects, ','));
  return jsonb_build_object('ok', true, 'google', v_google,
    'account', v_account,
    'verified', v_google is not null and v_account is not null
      and coalesce(v_google ->> 'job_number', '') = v_job
      and coalesce(v_account ->> 'email', '') = v_email);
end;
$$;
grant execute on function public.tim_doctor_save_all23(text, jsonb)
  to anon, authenticated;

-- Divergence detector (cell 74): every doctor across Google / §67,
-- issues named. Catalog divergence is checked client-side against
-- these rows (catalog lives in the published workspace).
create or replace function public.tim_doctor_divergence23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_rows jsonb;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by name), '[]'::jsonb)
    into v_rows
    from (
      select coalesce(g.name, a.name) as name,
             jsonb_build_object(
               'email', coalesce(lower(g.email), lower(a.email), ''),
               'name', coalesce(g.name, a.name),
               'subject', coalesce(g.subject, ''),
               'subjects', coalesce(a.subjects, '[]'::jsonb),
               'job_number', coalesce(g.job_number, ''),
               'doctor_type', coalesce(g.doctor_type, a.division, ''),
               'prac_group', coalesce(g.prac_group, a.prac_group, ''),
               'theo_groups', coalesce(g.theo_groups, a.theo_groups, ''),
               'active', coalesce(g.active, a.active, true),
               'issues', to_jsonb(array_remove(array[
                 case when g.email is null then 'no_google_row' end,
                 case when a.name is null then 'no_account67' end,
                 case when g.email is not null and a.name is not null
                           and lower(btrim(coalesce(g.name, '')))
                               <> lower(btrim(a.name))
                      then 'name_mismatch' end,
                 case when g.email is not null and a.name is not null
                           and (g.active is false) <> (a.active is false)
                      then 'active_mismatch' end,
                 case when g.email is not null
                           and public.tim_fix23_norm_job23(g.job_number) is null
                      then 'no_job_number' end,
                 case when g.email is not null and exists (
                        select 1 from public.tim_google_users g2
                         where lower(g2.email) <> lower(g.email)
                           and public.tim_fix23_norm_job23(g2.job_number)
                               = public.tim_fix23_norm_job23(g.job_number)
                           and public.tim_fix23_norm_job23(g.job_number)
                               is not null)
                      then 'duplicate_job_number' end
               ], null))
             ) as row_json
        from public.tim_google_users g
        left join lateral (
          select a.* from public.tim_doctor_accounts a
           where lower(btrim(coalesce(a.email, ''))) = lower(g.email)
              or (coalesce(btrim(a.email), '') = ''
                  and lower(btrim(a.name)) = lower(btrim(coalesce(g.name, ''))))
           limit 1) a on true
       where g.role = 'Doctor'
      union all
      select a.name,
             jsonb_build_object(
               'email', coalesce(lower(a.email), ''), 'name', a.name,
               'subject', '', 'subjects', coalesce(a.subjects, '[]'::jsonb),
               'job_number', '', 'doctor_type', coalesce(a.division, ''),
               'prac_group', coalesce(a.prac_group, ''),
               'theo_groups', coalesce(a.theo_groups, ''),
               'active', coalesce(a.active, true),
               'issues', to_jsonb(array['no_google_row']))
        from public.tim_doctor_accounts a
       where not exists (select 1 from public.tim_google_users g
                          where g.role = 'Doctor'
                            and (lower(btrim(coalesce(a.email, ''))) = lower(g.email)
                                 or (coalesce(btrim(a.email), '') = ''
                                     and lower(btrim(a.name))
                                         = lower(btrim(coalesce(g.name, ''))))))
    ) t;
  return jsonb_build_object('ok', true, 'rows', v_rows,
    'count', jsonb_array_length(v_rows));
end;
$$;
grant execute on function public.tim_doctor_divergence23(text)
  to anon, authenticated;

-- Authoritative doctor delete (cell 75): Google + §67 + sessions in
-- one transaction, verified_gone. Messages/quizzes by proven email
-- are deleted; student results kept with uploader anonymised.
create or replace function public.tim_doctor_delete_all23(
  p_code text, p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_name text := btrim(coalesce(p_name, ''));
  v_target public.tim_google_users%rowtype;
  v_counts jsonb := '{}'::jsonb;
  v_n int;
  v_name_unique boolean;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if not public.tim_fix23_template_allows23(v_actor ->> 'role', 'canDelete') then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  if v_email = '' and v_name <> '' then
    select lower(g.email) into v_email
      from public.tim_google_users g
     where g.role = 'Doctor'
       and lower(btrim(coalesce(g.name, ''))) = lower(v_name)
     limit 2;
    if (select count(*) from public.tim_google_users g
         where g.role = 'Doctor'
           and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) <> 1 then
      v_email := '';
    end if;
  end if;
  if v_email <> '' then
    select * into v_target from public.tim_google_users
     where lower(email) = v_email;
    if found and coalesce(v_target.role, '') <> 'Doctor' then
      return jsonb_build_object('ok', false, 'error', 'not_a_doctor');
    end if;
    if v_name = '' then v_name := coalesce(v_target.name, ''); end if;
  end if;
  if v_email = '' and v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;
  select count(*) = 1 into v_name_unique
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_email <> '' then
    delete from public.tim_messages m
     where lower(coalesce(m.sender_email, '')) = v_email
        or lower(coalesce(m.recipient_email, '')) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n);
    delete from public.tim_quizzes q
     where lower(coalesce(q.created_by_email, '')) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('quizzes', v_n);
    update public.tim_student_results
       set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;
    delete from public.tim_doctor_sessions where lower(email) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('job_sessions', v_n);
    delete from public.tim_device_sessions where lower(email) = v_email;
    delete from public.tim_google_users where lower(email) = v_email;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('google_rows', v_n);
  end if;
  if v_name <> '' and (v_email = '' or v_name_unique) then
    delete from public.tim_doctor_accounts a
     where lower(btrim(a.name)) = lower(v_name)
       and (v_email = ''
            or coalesce(lower(btrim(a.email)), '') in ('', v_email));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('accounts67', v_n);
  end if;
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_DELETE_ALL',
    coalesce(nullif(v_email, ''), v_name));
  return jsonb_build_object('ok', true, 'counts', v_counts,
    'verified_gone',
      (v_email = '' or not exists (
         select 1 from public.tim_google_users g
          where lower(g.email) = v_email))
      and (v_name = '' or not exists (
         select 1 from public.tim_doctor_accounts a
          where lower(btrim(a.name)) = lower(v_name)
            and (v_email = ''
                 or coalesce(lower(btrim(a.email)), '') in ('', v_email)))));
end;
$$;
grant execute on function public.tim_doctor_delete_all23(text, text, text)
  to anon, authenticated;

-- Doctor renames his OWN subject (cell 75): proven identity only,
-- Google subject + §67 subjects together, verified read-back.
create or replace function public.tim_doctor_rename_my_subject23(
  p_code text, p_old_subject text, p_new_subject text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_old text := btrim(coalesce(p_old_subject, ''));
  v_new text := regexp_replace(btrim(coalesce(p_new_subject, '')), '\s+', ' ', 'g');
  v_email text;
  v_name text;
  v_subject text;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') <> 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
  end if;
  if v_old = '' or v_new = '' then
    return jsonb_build_object('ok', false, 'error', 'subject_required');
  end if;
  v_email := lower(coalesce(v_actor ->> 'email', ''));
  v_name := btrim(coalesce(v_actor ->> 'name', ''));
  if v_email = '' and v_name <> '' then
    select lower(g.email) into v_email
      from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and lower(btrim(coalesce(g.name, ''))) = lower(v_name)
     limit 2;
    if (select count(*) from public.tim_google_users g
         where g.role = 'Doctor' and g.active is distinct from false
           and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
    end if;
  end if;
  select g.subject into v_subject from public.tim_google_users g
   where lower(g.email) = v_email and g.role = 'Doctor'
     and g.active is distinct from false;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if btrim(coalesce(v_subject, '')) <> v_old
     and not exists (select 1 from public.tim_doctor_accounts a,
                            jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) x
                      where lower(btrim(a.name)) = lower(v_name)
                        and btrim(x) = v_old) then
    return jsonb_build_object('ok', false, 'error', 'subject_not_yours');
  end if;
  update public.tim_google_users g
     set subject = case when btrim(coalesce(g.subject, '')) = v_old
                        then v_new else g.subject end,
         updated_at = now()
   where lower(g.email) = v_email;
  update public.tim_doctor_accounts a
     set subjects = coalesce((
           select jsonb_agg(case when btrim(x) = v_old then v_new else x end)
             from jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) x),
           '[]'::jsonb),
         updated_at = now()
   where lower(btrim(a.name)) = lower(v_name)
     and (coalesce(lower(btrim(a.email)), '') in ('', v_email));
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_RENAME_SUBJECT',
    v_old || ' -> ' || v_new);
  select g.subject into v_subject from public.tim_google_users g
   where lower(g.email) = v_email;
  return jsonb_build_object('ok', true, 'subject', v_subject,
    'verified', btrim(coalesce(v_subject, '')) = v_new
      or exists (select 1 from public.tim_doctor_accounts a,
                        jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) x
                  where lower(btrim(a.name)) = lower(v_name)
                    and btrim(x) = v_new));
end;
$$;
grant execute on function public.tim_doctor_rename_my_subject23(text, text, text)
  to anon, authenticated;

-- ---- 4) Cell 77: job uniqueness on EVERY write path ------------------
-- Trigger backstop: any insert/update/import that would duplicate a
-- normalized job number is refused whole.
create or replace function public.tim_fix23_job_unique_guard23()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.tim_fix23_norm_job23(new.job_number) is not null
     and exists (select 1 from public.tim_google_users g
                  where lower(g.email) <> lower(new.email)
                    and public.tim_fix23_norm_job23(g.job_number)
                        = public.tim_fix23_norm_job23(new.job_number)) then
    raise exception 'duplicate_job_number'
      using errcode = 'unique_violation';
  end if;
  return new;
end;
$$;
drop trigger if exists tim_fix23_job_unique23 on public.tim_google_users;
create trigger tim_fix23_job_unique23
  before insert or update of job_number, email
  on public.tim_google_users
  for each row execute function public.tim_fix23_job_unique_guard23();
-- Unique index when existing data allows it; existing duplicates do
-- NOT abort this file — they are surfaced by the verification query
-- and the divergence panel, and entry refuses them (below).
do $$
begin
  begin
    create unique index if not exists tim_google_users_job_norm_uidx23
      on public.tim_google_users (public.tim_fix23_norm_job23(job_number))
      where public.tim_fix23_norm_job23(job_number) is not null;
  exception when unique_violation or others then
    raise notice 'job unique index skipped: existing duplicate job numbers must be resolved first';
  end;
end $$;

-- Ambiguous doctor entry refused: duplicate active job = no rows.
create or replace function public.tim_doctor_lookup_by_job_number(
  p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text,
  prac_group text, theo_groups text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_n int;
begin
  if v_job is null then return; end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group, g.theo_groups
      from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and public.tim_fix23_norm_job23(g.job_number) = v_job;
end;
$$;
grant execute on function public.tim_doctor_lookup_by_job_number(text)
  to anon, authenticated;

create or replace function public.tim_doctor_verify_job_email(
  p_email text, p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text, prac_group text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_n int;
begin
  if v_job is null or btrim(coalesce(p_email, '')) = '' then
    return;
  end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = lower(btrim(p_email))
       and g.role = 'Doctor' and g.active is distinct from false
       and public.tim_fix23_norm_job23(g.job_number) = v_job;
end;
$$;
grant execute on function public.tim_doctor_verify_job_email(text, text)
  to anon, authenticated;

-- ---- 5) Cell 78: disable revokes sessions on every path --------------
create or replace function public.tim_doctor_session_valid(p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s record;
begin
  if btrim(coalesce(p_code, '')) = '' then return false; end if;
  select ds.email, ds.doctor_name into v_s
    from public.tim_doctor_sessions ds
   where ds.token_hash = public.tim_hash_code(btrim(p_code))
     and ds.expires_at > now()
   limit 1;
  if not found then return false; end if;
  -- Disabled / deleted Google doctor: session dead immediately.
  if coalesce(btrim(v_s.email), '') <> ''
     and not exists (select 1 from public.tim_google_users g
                      where lower(g.email) = lower(v_s.email)
                        and g.role = 'Doctor'
                        and g.active is distinct from false) then
    return false;
  end if;
  -- Disabled section-67 account: session dead immediately.
  if exists (select 1 from public.tim_doctor_accounts a
              where a.active is false
                and (lower(btrim(coalesce(a.email, '')))
                       = lower(coalesce(v_s.email, ''))
                     or lower(btrim(a.name))
                       = lower(btrim(coalesce(v_s.doctor_name, ''))))) then
    return false;
  end if;
  return true;
end;
$$;
grant execute on function public.tim_doctor_session_valid(text)
  to anon, authenticated;

create or replace function public.tim_fix23_doctor_disable_guard23()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.role = 'Doctor' and new.active is false then
    delete from public.tim_doctor_sessions
     where lower(email) = lower(new.email);
    delete from public.tim_device_sessions
     where lower(email) = lower(new.email);
    update public.tim_doctor_accounts a set active = false, updated_at = now()
     where lower(btrim(coalesce(a.email, ''))) = lower(new.email)
        or (coalesce(btrim(a.email), '') = ''
            and lower(btrim(a.name)) = lower(btrim(coalesce(new.name, ''))));
  end if;
  return new;
end;
$$;
drop trigger if exists tim_fix23_doctor_disable23 on public.tim_google_users;
create trigger tim_fix23_doctor_disable23
  after insert or update of active, role
  on public.tim_google_users
  for each row execute function public.tim_fix23_doctor_disable_guard23();

create or replace function public.tim_fix23_acct67_disable_guard23()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.active is false then
    delete from public.tim_doctor_sessions ds
     where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(btrim(new.name))
        or (coalesce(btrim(new.email), '') <> ''
            and lower(ds.email) = lower(new.email));
    if coalesce(btrim(new.email), '') <> '' then
      delete from public.tim_device_sessions
       where lower(email) = lower(new.email);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists tim_fix23_acct67_disable23 on public.tim_doctor_accounts;
create trigger tim_fix23_acct67_disable23
  after insert or update of active
  on public.tim_doctor_accounts
  for each row execute function public.tim_fix23_acct67_disable_guard23();

-- ---- 6) Cell 79: doctor code change, proven + hash-only + audited ----
-- Server weak-code refusal: hashes of known-weak codes are refused
-- even though only the hash reaches the server. Client list matches.
create or replace function public.tim_fix23_weak_hash23(p_hash text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_h text := lower(btrim(coalesce(p_hash, '')));
  v_weak text[] := array['password','password1','password123',
    'qwerty123','12345678','123456789','87654321','00000000',
    '11111111','doctor123','trust123','student123'];
  v_w text;
begin
  if v_h !~ '^[0-9a-f]{64}$' then return true; end if;
  foreach v_w in array v_weak loop
    if v_h = public.tim_hash_code(v_w) then return true; end if;
  end loop;
  return false;
end;
$$;
revoke execute on function public.tim_fix23_weak_hash23(text)
  from public, anon, authenticated;

create or replace function public.tim_doctor_login(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hash text := public.tim_hash_code(btrim(coalesce(p_code, '')));
  v_n int;
  v_a record;
begin
  if btrim(coalesce(p_code, '')) = '' then return null; end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where a.active is distinct from false and a.code_hash = v_hash;
  if v_n <> 1 then return null; end if;
  select a.name, a.subjects, a.division, a.email into v_a
    from public.tim_doctor_accounts a
   where a.active is distinct from false and a.code_hash = v_hash;
  if coalesce(btrim(v_a.email), '') <> ''
     and not exists (select 1 from public.tim_google_users g
                      where lower(g.email) = lower(v_a.email)
                        and g.role = 'Doctor'
                        and g.active is distinct from false) then
    return null;
  end if;
  return jsonb_build_object('name', v_a.name,
    'subjects', coalesce(v_a.subjects, '[]'::jsonb),
    'division', v_a.division, 'email', coalesce(v_a.email, ''));
end;
$$;
grant execute on function public.tim_doctor_login(text)
  to anon, authenticated;

create or replace function public.tim_doctor_change_own_code(
  p_name text, p_current text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_hash text := lower(btrim(coalesce(p_new_hash, '')));
  v_a record;
  v_n int;
begin
  if public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  select a.name, a.code_hash, a.active, a.email into v_a
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_a.active is false then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_a.code_hash is not null
     and public.tim_hash_code(btrim(coalesce(p_current, '')))
         is distinct from v_a.code_hash then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if exists (select 1 from public.tim_doctor_accounts a
              where lower(btrim(a.name)) <> lower(v_name)
                and a.code_hash = v_hash)
     or exists (select 1 from public.tim_google_users g
                 where g.personal_code_hash = v_hash) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = v_hash, code_changed_at = now(), updated_at = now()
   where lower(btrim(a.name)) = lower(v_name);
  -- Sessions policy: every job/device session for this doctor dies;
  -- he re-enters once with the new code (code-once rule preserved
  -- from then on).
  delete from public.tim_doctor_sessions ds
   where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(v_name)
      or (coalesce(btrim(v_a.email), '') <> ''
          and lower(ds.email) = lower(v_a.email));
  if coalesce(btrim(v_a.email), '') <> '' then
    delete from public.tim_device_sessions where lower(email) = lower(v_a.email);
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'section67', 'Doctor', v_name,
          nullif(lower(coalesce(v_a.email, '')), ''));
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_doctor_accounts a
     where lower(btrim(a.name)) = lower(v_name)
       and a.code_changed_at is not null));
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text)
  to anon, authenticated;

create or replace function public.tim_doctor_validate_personal_code(
  p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hash text := public.tim_hash_code(btrim(coalesce(p_code, '')));
  v_n int;
  v_g record;
begin
  if btrim(coalesce(p_code, '')) = '' then return null; end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and g.personal_code_hash = v_hash;
  if v_n <> 1 then return null; end if;
  if exists (select 1 from public.tim_doctor_accounts a
              where a.code_hash = v_hash) then
    return null;
  end if;
  select lower(g.email) as email, g.name, g.subject, g.job_number,
         g.doctor_type, g.prac_group, g.theo_groups into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and g.personal_code_hash = v_hash;
  return jsonb_build_object('name', v_g.name,
    'subject', coalesce(v_g.subject, ''), 'email', coalesce(v_g.email, ''),
    'job_number', coalesce(v_g.job_number, ''),
    'doctor_type', coalesce(v_g.doctor_type, ''),
    'prac_group', coalesce(v_g.prac_group, ''),
    'theo_groups', coalesce(v_g.theo_groups, ''));
end;
$$;
grant execute on function public.tim_doctor_validate_personal_code(text)
  to anon, authenticated;

create or replace function public.tim_doctor_set_personal_code(
  p_job_number text, p_session text, p_current text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_hash text := lower(btrim(coalesce(p_new_hash, '')));
  v_g record;
  v_n int;
begin
  if not public.tim_doctor_session_valid(p_session) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  select lower(g.email) as email, g.name, g.personal_code_hash into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if not exists (select 1 from public.tim_doctor_sessions ds
                  where ds.token_hash = public.tim_hash_code(btrim(p_session))
                    and lower(ds.email) = v_g.email) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if v_g.personal_code_hash is not null
     and public.tim_hash_code(btrim(coalesce(p_current, '')))
         is distinct from v_g.personal_code_hash then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if exists (select 1 from public.tim_google_users g
              where lower(g.email) <> v_g.email
                and g.personal_code_hash = v_hash)
     or exists (select 1 from public.tim_doctor_accounts a
                 where a.code_hash = v_hash) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_google_users g
     set personal_code_hash = v_hash, code_changed_at = now(),
         updated_at = now()
   where lower(g.email) = v_g.email;
  -- Sessions policy: all OTHER job/device sessions die; the current
  -- proven session stays (no code re-entry demanded).
  delete from public.tim_doctor_sessions ds
   where lower(ds.email) = v_g.email
     and ds.token_hash is distinct from public.tim_hash_code(btrim(p_session));
  delete from public.tim_device_sessions where lower(email) = v_g.email;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'personal', 'Doctor',
          coalesce(v_g.name, ''), v_g.email);
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_google_users g
     where lower(g.email) = v_g.email and g.code_changed_at is not null));
end;
$$;
grant execute on function public.tim_doctor_set_personal_code(text, text, text, text)
  to anon, authenticated;

-- ---- 7) Cell 80: Rep doctor-assignment, own gender only --------------
create or replace function public.tim_rep_doctor_assignments23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_scope text;
  v_rows jsonb;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') <> 'rep' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_scope := lower(btrim(coalesce(v_actor ->> 'scope', '')));
  if coalesce(v_scope, '') not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'email', lower(g.email), 'name', g.name, 'subject', g.subject,
           'doctor_type', g.doctor_type, 'prac_group', coalesce(g.prac_group, ''),
           'theo_groups', coalesce(g.theo_groups, ''), 'active', g.active)
           order by g.name), '[]'::jsonb)
    into v_rows
    from public.tim_google_users g where g.role = 'Doctor';
  return jsonb_build_object('ok', true, 'scope', v_scope, 'rows', v_rows);
end;
$$;
grant execute on function public.tim_rep_doctor_assignments23(text)
  to anon, authenticated;

create or replace function public.tim_rep_set_doctor_assignment23(
  p_code text, p_email text, p_prac_group text, p_theo_groups text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_scope text;
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_g record;
  v_chosen_prac text[];
  v_kept_prac text[];
  v_final_prac text;
  v_final_theo text;
  v_x text;
  v_n int;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') <> 'rep' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_scope := lower(btrim(coalesce(v_actor ->> 'scope', '')));
  if coalesce(v_scope, '') not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if not public.tim_fix23_template_allows23('Representative', 'canEdit') then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  select g.name, g.doctor_type, g.prac_group, g.theo_groups into v_g
    from public.tim_google_users g
   where lower(g.email) = v_email and g.role = 'Doctor';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- Server-side merge: chosen own-gender groups replace that half;
  -- the other gender's half is preserved whatever the client sent.
  v_chosen_prac := '{}';
  foreach v_x in array string_to_array(coalesce(p_prac_group, ''), ',') loop
    v_n := public.tim_fix23_prac_int(v_x);
    if btrim(v_x) <> '' then
      if v_n is null
         or (v_scope = 'boys' and v_n not between 10 and 19)
         or (v_scope = 'girls' and v_n not between 1 and 9) then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_violation');
      end if;
      if not (v_chosen_prac @> array[v_n::text]) then
        v_chosen_prac := v_chosen_prac || v_n::text;
      end if;
    end if;
  end loop;
  v_kept_prac := '{}';
  foreach v_x in array string_to_array(coalesce(v_g.prac_group, ''), ',') loop
    v_n := public.tim_fix23_prac_int(v_x);
    if v_n is not null
       and ((v_scope = 'boys' and v_n between 1 and 9)
            or (v_scope = 'girls' and v_n between 10 and 19)) then
      v_kept_prac := v_kept_prac || v_n::text;
    end if;
  end loop;
  select coalesce(array_to_string(array_agg(x order by x::int), ','), '')
    into v_final_prac
    from unnest(v_kept_prac || v_chosen_prac) as x;
  v_final_theo := case
    when v_scope = 'boys' then
      coalesce(nullif(array_to_string(array_remove(array[
        case when coalesce(v_g.theo_groups, '') like '%A%' then 'A' end,
        case when upper(coalesce(p_theo_groups, '')) like '%B%' then 'B' end
      ], null), ','), ''), '')
    else
      coalesce(nullif(array_to_string(array_remove(array[
        case when upper(coalesce(p_theo_groups, '')) like '%A%' then 'A' end,
        case when coalesce(v_g.theo_groups, '') like '%B%' then 'B' end
      ], null), ','), ''), '')
  end;
  if upper(coalesce(p_theo_groups, '')) like '%A%' and v_scope = 'boys' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_violation');
  end if;
  if upper(coalesce(p_theo_groups, '')) like '%B%' and v_scope = 'girls' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_violation');
  end if;
  update public.tim_google_users g
     set prac_group = v_final_prac, theo_groups = v_final_theo,
         updated_at = now()
   where lower(g.email) = v_email;
  update public.tim_doctor_accounts a
     set prac_group = nullif(v_final_prac, ''),
         theo_groups = nullif(v_final_theo, ''), updated_at = now()
   where lower(btrim(coalesce(a.email, ''))) = v_email
      or (coalesce(btrim(a.email), '') = ''
          and lower(btrim(a.name)) = lower(btrim(coalesce(v_g.name, ''))));
  perform public.tim_fix23_audit23(v_actor, 'REP_DOCTOR_ASSIGNMENT',
    v_email || ' prac=' || v_final_prac || ' theo=' || v_final_theo);
  return jsonb_build_object('ok', true, 'email', v_email,
    'prac_group', v_final_prac, 'theo_groups', v_final_theo,
    'verified', exists (select 1 from public.tim_google_users g
                         where lower(g.email) = v_email
                           and coalesce(g.prac_group, '') = v_final_prac
                           and coalesce(g.theo_groups, '') = v_final_theo));
end;
$$;
grant execute on function public.tim_rep_set_doctor_assignment23(text, text, text, text)
  to anon, authenticated;

-- ---- 8) NULL-gate addendum: remaining live fail-open gates -----------
-- tim_google_note_unlink: validate_code NULL passed `not in`.
create or replace function public.tim_google_note_unlink(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.tim_validate_code(p_code);
begin
  if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  update public.tim_google_users
     set unlinked_at = now(), updated_at = now()
   where lower(email) = lower(btrim(coalesce(p_email, '')));
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_google_note_unlink(text, text)
  to anon, authenticated;

-- Legacy delete-all: NULL-safe gate, then the authoritative delete.
create or replace function public.tim_admin_delete_doctor_all(
  p_code text, p_email text, p_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.tim_validate_code(p_code);
begin
  if coalesce(v_role, '') is distinct from 'Super Admin'
     and coalesce(v_role, '') is distinct from 'Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return public.tim_doctor_delete_all23(p_code, p_email, p_name);
end;
$$;
grant execute on function public.tim_admin_delete_doctor_all(text, text, text)
  to anon, authenticated;


-- Still-live NULL gates found by the whole-codebase grep (bodies
-- copied verbatim from their latest definitions; ONLY the gate
-- comparison changed to coalesce/is-distinct-from):
--   tim_students_sync   (tim_admin_write_rpc.sql:335)
--   tim_list_audit      (tim_admin_tools_fix6.sql:514)
--   tim_upload_vault_file (tim_upload_identity.sql:1526)
--   tim_workspace_save  (tim_upload_identity.sql:1693)
--   tim_workspace_load  (tim_upload_identity.sql:1728)
-- A bogus code previously passed all five (validate_code NULL).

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
  if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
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

create or replace function public.tim_list_audit(
  p_code text,
  p_limit int default 100
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_lim int;
  v_items jsonb;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_lim := least(greatest(coalesce(p_limit, 100), 1), 100);
  select coalesce(jsonb_agg(row_json order by created_at desc, id desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'action', a.action, 'details', coalesce(a.details, ''),
               'actor_role', coalesce(a.actor_role, ''), 'actor_name', coalesce(a.actor_name, ''),
               'actor_email', coalesce(a.actor_email, ''),
               'created_at', to_char(a.created_at, 'YYYY-MM-DD"T"HH24:MI:SS')
             ) as row_json,
             a.created_at as created_at, a.id as id
        from public.tim_audit_log a
       order by a.created_at desc, a.id desc
       limit v_lim
    ) q;
  return jsonb_build_object('ok', true, 'entries', v_items);
end;
$$;
grant execute on function public.tim_list_audit(text, int) to anon, authenticated;

create or replace function public.tim_upload_vault_file(
  p_code text,
  p_meta jsonb,
  p_data_base64 text,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor jsonb;
  v_bytes bytea;
  v_size int;
  v_id text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if coalesce(v_role, '') is distinct from 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden: Super Admin code required');
  end if;
  if p_meta is null or jsonb_typeof(p_meta) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'meta_required');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  v_id := coalesce(nullif(btrim(coalesce(p_meta ->> 'id', '')), ''),
                   'vf_' || to_char(now(), 'YYYYMMDDHH24MISSMS') || '_' || floor(random() * 10000)::text);
  insert into public.tim_vault_files
    (id, title, file_name, subject, category, lec_num, doctor, author,
     batch, description, high_yield, size_bytes, version, storage_path,
     public_url, uploaded_at, uploaded_by_role, uploaded_by_name,
     uploaded_by_email, uploaded_by_job_number, data_base64)
  values
    (v_id,
     coalesce(nullif(btrim(coalesce(p_meta ->> 'title', '')), ''), 'ملف'),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'fileName', '')), ''), 'file.pdf'),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'subject', '')), ''), ''),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'category', '')), ''), ''),
     nullif(btrim(coalesce(p_meta ->> 'lecNum', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'doctor', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'author', '')), ''),
     coalesce(nullif(btrim(coalesce(p_meta ->> 'batch', '')), ''), ''),
     nullif(btrim(coalesce(p_meta ->> 'description', '')), ''),
     coalesce((p_meta ->> 'highYield')::boolean, false),
     v_size, 1,
     nullif(btrim(coalesce(p_meta ->> 'storagePath', '')), ''),
     nullif(btrim(coalesce(p_meta ->> 'publicUrl', '')), ''),
     now(),
     v_actor ->> 'record_role', v_actor ->> 'name', v_actor ->> 'email',
     v_actor ->> 'job_number', p_data_base64)
  on conflict (id) do update set
    title = excluded.title, file_name = excluded.file_name,
    subject = excluded.subject, category = excluded.category,
    lec_num = excluded.lec_num, doctor = excluded.doctor,
    author = excluded.author, batch = excluded.batch,
    description = excluded.description, high_yield = excluded.high_yield,
    size_bytes = excluded.size_bytes, version = excluded.version,
    storage_path = excluded.storage_path, public_url = excluded.public_url,
    uploaded_at = excluded.uploaded_at,
    uploaded_by_role = excluded.uploaded_by_role,
    uploaded_by_name = excluded.uploaded_by_name,
    uploaded_by_email = excluded.uploaded_by_email,
    uploaded_by_job_number = excluded.uploaded_by_job_number,
    data_base64 = excluded.data_base64;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size,
    'uploaded_by_role', v_actor ->> 'record_role',
    'uploaded_by_name', v_actor ->> 'name',
    'uploaded_by_email', v_actor ->> 'email');
end;
$$;
grant execute on function public.tim_upload_vault_file(text, jsonb, text, text) to anon, authenticated;

create or replace function public.tim_workspace_save(
  p_code text, p_id text, p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor jsonb;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload_required');
  end if;
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_workspace_state (id, payload, updated_by, updated_at)
  values (coalesce(nullif(btrim(p_id), ''), 'batch_11_official'), p_payload,
    coalesce(v_actor ->> 'name', v_actor ->> 'record_role', v_role), now())
  on conflict (id) do update set
    payload = excluded.payload, updated_by = excluded.updated_by, updated_at = now();
  return jsonb_build_object('ok', true,
    'updated_by', coalesce(v_actor ->> 'name', v_actor ->> 'record_role', v_role));
end;
$$;
grant execute on function public.tim_workspace_save(text, text, jsonb, text) to anon, authenticated;

create or replace function public.tim_workspace_load(
  p_code text,
  p_id text default 'batch_11_official'
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  r record;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select id, payload, updated_by, updated_at into r
    from public.tim_workspace_state
   where id = coalesce(nullif(btrim(p_id), ''), 'batch_11_official');
  if not found then
    return jsonb_build_object('ok', true, 'found', false, 'payload', null);
  end if;
  return jsonb_build_object('ok', true, 'found', true, 'id', r.id,
    'payload', r.payload, 'updated_by', r.updated_by,
    'updated_at', r.updated_at);
end;
$$;
grant execute on function public.tim_workspace_load(text, text) to anon, authenticated;


-- Admin sets a doctor private code (cell 79): weak/duplicate
-- refused, audited, groups/email preserved. Gate was already
-- NULL-safe (is null or not in); kept explicit.
create or replace function public.tim_admin_set_doctor(
  p_code text, p_name text, p_subjects jsonb, p_division text,
  p_new_code text, p_active boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.tim_validate_code(btrim(coalesce(p_code, '')));
  v_hash text;
begin
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if btrim(coalesce(p_name, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor name is required');
  end if;
  if coalesce(p_division, '') not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'division must be prac, theo or both');
  end if;
  if p_subjects is not null and jsonb_typeof(p_subjects) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'subjects must be an array');
  end if;
  if btrim(coalesce(p_new_code, '')) <> '' then
    v_hash := public.tim_hash_code(btrim(p_new_code));
    if public.tim_fix23_weak_hash23(v_hash) then
      return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
    end if;
    if exists (select 1 from public.tim_doctor_accounts a
                where lower(btrim(a.name)) <> lower(btrim(p_name))
                  and a.code_hash = v_hash)
       or exists (select 1 from public.tim_google_users g
                   where g.personal_code_hash = v_hash) then
      return jsonb_build_object('ok', false, 'error', 'duplicate_code');
    end if;
  end if;
  insert into public.tim_doctor_accounts
    (name, subjects, division, code_hash, active, code_changed_at, updated_at)
  values (btrim(p_name), coalesce(p_subjects, '[]'::jsonb), p_division,
          v_hash, coalesce(p_active, true),
          case when v_hash is null then null else now() end, now())
  on conflict (name) do update set
    subjects = excluded.subjects, division = excluded.division,
    active = excluded.active,
    code_hash = coalesce(excluded.code_hash, public.tim_doctor_accounts.code_hash),
    code_changed_at = case when excluded.code_hash is null
                           then public.tim_doctor_accounts.code_changed_at
                           else now() end,
    updated_at = now();
  insert into public.tim_audit_log (action, details, actor_role, actor_name)
  values ('DOCTOR_ACCOUNT_SET', btrim(p_name), v_role, v_role);
  return jsonb_build_object('ok', true, 'name', btrim(p_name));
end;
$$;
grant execute on function public.tim_admin_set_doctor(text, text, jsonb, text, text, boolean)
  to anon, authenticated;

-- ---- Verification (read-only) -----------------------------------------
select 'functions' as check_name, count(*) as n
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and p.proname in (
   'tim_fix23_template_allows23', 'tim_set_role_permissions',
   'tim_ann_my_scopes', 'tim_get_my_results', 'tim_google_link_self',
   'tim_google_link_by_code', 'tim_duplicate_reg_ids23',
   'tim_doctor_save_all23', 'tim_doctor_divergence23',
   'tim_doctor_delete_all23', 'tim_doctor_rename_my_subject23',
   'tim_doctor_lookup_by_job_number', 'tim_doctor_verify_job_email',
   'tim_doctor_session_valid', 'tim_doctor_login',
   'tim_doctor_change_own_code', 'tim_doctor_validate_personal_code',
   'tim_doctor_set_personal_code', 'tim_rep_doctor_assignments23',
   'tim_rep_set_doctor_assignment23', 'tim_google_note_unlink',
   'tim_admin_delete_doctor_all');
select 'duplicate_reg_ids' as check_name, reg_id, count(*) as students
  from public.tim_students
 where nullif(btrim(coalesce(reg_id, '')), '') is not null
 group by reg_id having count(*) > 1 order by reg_id;
select 'duplicate_job_numbers' as check_name,
       public.tim_fix23_norm_job23(job_number) as job_number,
       count(*) as doctors
  from public.tim_google_users
 where public.tim_fix23_norm_job23(job_number) is not null
 group by 2 having count(*) > 1 order by 2;
select 'settings_sa_only' as check_name,
       public.tim_fix23_template_allows23('Super Admin', 'canAccessSettings') as super_ok,
       public.tim_fix23_template_allows23('Admin', 'canAccessSettings') as admin_ok,
       public.tim_fix23_template_allows23('Bogus', 'canAdd') as bogus_ok;
