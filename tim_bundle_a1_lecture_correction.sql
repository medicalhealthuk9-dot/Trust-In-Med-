-- =====================================================================
-- TRUST IN MED — Bundle A1 (SQL #42): lecture correction centre +
-- publish preview. Parent runs AFTER #41, in order. Idempotent.
-- Client ships first and degrades honestly until this runs (clear
-- "SQL #42 not run" error, no fake success, no local-only claim).
--
-- What this adds:
--  1. Soft state on tim_lecture_files: deleted_at / undo_until
--     (15-minute undo window after publish or delete), lec_num,
--     corrected_at/by. Every reader below excludes soft-deleted
--     rows; expired soft-deleted rows are purged by staff/Rep list.
--  2. tim_a1_correct_lecture: edit title/subject/lec_num and move
--     target groups WITHOUT re-upload, same row identity. Scope is
--     enforced server-side from the proven actor (tim_fix23_actor23):
--     Rep = own gender (+ ملزمة All), doctor = assigned groups and
--     assigned subject only, Admin/SA = all, scopeless/unassigned/
--     student/shared-doctor-code = refused (fail closed). Rep/doctor
--     correct only their OWN uploads; Admin/SA any.
--  3. tim_a1_soft_delete_lecture (delete | undo_publish within
--     15 min of created_at) + tim_a1_undo_lecture (restore within
--     undo_until). Existing delete RPCs become soft deletes with
--     the same auth rules, so every delete path gains undo.
--  4. Correction notice: announcement rows scoped to old ∪ new
--     groups (ALL / theo-A / theo-B / prac-N), system-inserted.
--  5. Audit: tim_lecture_corrections (who/when/old/new) +
--     tim_a1_list_corrections / tim_a1_list_deleted (scoped).
--  6. tim_a1_preview_counts: exact groups + student counts per
--     group from the cloud roster, consistency-closed (#41 scope:
--     contradictory/no-group rows count for nobody except ملزمة).
-- NULL-gate safe throughout: actor results checked with is null /
-- coalesce / is distinct from, never bare <> or not-in on a value
-- that can be NULL (tim_validate_code returns NULL for bogus).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- 0) Schema (additive only) ---------------------------------------
alter table public.tim_lecture_files
  add column if not exists lec_num text,
  add column if not exists deleted_at timestamptz,
  add column if not exists undo_until timestamptz,
  add column if not exists deleted_by_role text,
  add column if not exists deleted_by_name text,
  add column if not exists deleted_by_email text,
  add column if not exists corrected_at timestamptz,
  add column if not exists corrected_by_role text,
  add column if not exists corrected_by_name text,
  add column if not exists corrected_by_email text;

create table if not exists public.tim_lecture_corrections (
  id bigserial primary key,
  lecture_id uuid not null,
  action text not null,
  actor_role text,
  actor_name text,
  actor_email text,
  old_value jsonb,
  new_value jsonb,
  created_at timestamptz not null default now());
alter table public.tim_lecture_corrections enable row level security;
-- No policies: direct access denied; RPCs below are the only door.
create index if not exists tim_lecture_corrections_lecture_idx
  on public.tim_lecture_corrections (lecture_id, created_at desc);

-- ---- 1) Helpers -------------------------------------------------------
-- Encoded target -> validated key set {ALL|A|B|1..19}, or NULL when
-- empty/unknown/out-of-range/mixed-All (fail closed, never guessed).
create or replace function public.tim_a1_keys(p_target text)
returns text[]
language plpgsql immutable
as $$
declare
  v text := btrim(coalesce(p_target, ''));
  parts text[];
  out text[] := '{}';
  lbl text;
  k text;
  i int;
begin
  if v = '' then return null; end if;
  parts := string_to_array(v, '|');
  for i in 1 .. coalesce(array_length(parts, 1), 0) loop
    lbl := btrim(parts[i]);
    if lbl = '' then return null; end if;
    k := public.tim_fx1_target_key(lbl);
    if k is null then return null; end if;
    if k ~ '^[0-9]+$' and (k::int < 1 or k::int > 19) then return null; end if;
    if not (k = any (out)) then out := out || k; end if;
  end loop;
  if array_length(out, 1) is null then return null; end if;
  if 'ALL' = any (out) and array_length(out, 1) > 1 then return null; end if;
  return out;
end;
$$;

-- Proven staff actor for correction/preview, or NULL. Wraps
-- tim_fix23_actor23 (#34): SA/Admin code or device token, Rep/Admin/
-- Doctor Google JWT or device token, doctor private code / job
-- session. The shared Doctor code (doctor-shared, no identity) and
-- any student/bogus/empty/missing credential resolve to NULL.
create or replace function public.tim_a1_actor(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null then return null; end if;
  if coalesce(v_actor ->> 'kind', '') not in ('super', 'admin', 'rep', 'doctor') then
    return null;
  end if;
  return v_actor;
end;
$$;

-- A bound doctor's assignment from the cloud (never client groups):
-- google row by proven email, else by name only when exactly one
-- active Doctor row carries it; subjects also from §67 account.
create or replace function public.tim_a1_doctor_assignment(p_actor jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(coalesce(p_actor ->> 'email', ''));
  v_name text := btrim(coalesce(p_actor ->> 'name', ''));
  g record;
  v_count int;
  v_subjects text[] := '{}';
  v_prac text[] := '{}';
  v_theo text[] := '{}';
begin
  if v_email <> '' then
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where lower(u.email) = v_email and u.role = 'Doctor'
       and u.active is distinct from false
     limit 1;
  end if;
  if not found then
    if v_name = '' then
      return jsonb_build_object('found', false, 'subjects', '[]'::jsonb,
        'prac', '[]'::jsonb, 'theo', '[]'::jsonb, 'doctor_type', '');
    end if;
    select count(*) into v_count from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name);
    if v_count <> 1 then
      return jsonb_build_object('found', false, 'subjects', '[]'::jsonb,
        'prac', '[]'::jsonb, 'theo', '[]'::jsonb, 'doctor_type', '');
    end if;
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name)
     limit 1;
  end if;
  if btrim(coalesce(g.subject, '')) <> '' then
    v_subjects := v_subjects || btrim(g.subject);
  end if;
  select v_subjects || coalesce(array(
           select btrim(t.x) from public.tim_doctor_accounts a,
                  jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) t(x)
            where lower(btrim(a.name)) = lower(v_name)
              and a.active is distinct from false
              and btrim(t.x) <> ''), '{}')
    into v_subjects;
  select coalesce(array_agg(distinct public.tim_fix23_prac_int(t.x)::text), '{}')
    into v_prac
    from unnest(string_to_array(coalesce(g.prac_group, ''), ',')) t(x)
   where public.tim_fix23_prac_int(t.x) between 1 and 19;
  select coalesce(array_agg(distinct upper(btrim(t.x))), '{}')
    into v_theo
    from unnest(string_to_array(coalesce(g.theo_groups, ''), ',')) t(x)
   where upper(btrim(t.x)) in ('A', 'B');
  return jsonb_build_object('found', true,
    'subjects', to_jsonb(v_subjects), 'prac', to_jsonb(v_prac),
    'theo', to_jsonb(v_theo),
    'doctor_type', coalesce(g.doctor_type, ''));
end;
$$;

-- '' when the actor may target every key (and subject, when given),
-- else an error code. Admin/SA: all. Rep: own gender + All (ملزمة);
-- scopeless Rep: rep_scope_required. Doctor: assigned groups +
-- assigned subject only, never All; unassigned: scope_not_assigned.
create or replace function public.tim_a1_scope_error(
  p_actor jsonb, p_keys text[], p_subject text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_kind text := coalesce(p_actor ->> 'kind', '');
  v_scope text := coalesce(p_actor ->> 'scope', '');
  v_assign jsonb;
  k text;
begin
  if p_actor is null or p_keys is null
     or array_length(p_keys, 1) is null then
    return 'target_group_invalid';
  end if;
  if v_kind in ('super', 'admin') then return ''; end if;
  if v_kind = 'rep' then
    if v_scope not in ('boys', 'girls') then return 'rep_scope_required'; end if;
    foreach k in array p_keys loop
      if k = 'ALL' then continue; end if;
      if v_scope = 'girls' and not (k = 'A' or (k ~ '^[0-9]+$' and k::int between 1 and 9)) then
        return 'rep_scope_mismatch';
      end if;
      if v_scope = 'boys' and not (k = 'B' or (k ~ '^[0-9]+$' and k::int between 10 and 19)) then
        return 'rep_scope_mismatch';
      end if;
    end loop;
    return '';
  end if;
  if v_kind = 'doctor' then
    if 'ALL' = any (p_keys) then return 'scope_not_assigned'; end if;
    v_assign := public.tim_a1_doctor_assignment(p_actor);
    if not coalesce((v_assign ->> 'found')::boolean, false) then
      return 'doctor_assignment_required';
    end if;
    if nullif(btrim(coalesce(p_subject, '')), '') is not null then
      if jsonb_array_length(coalesce(v_assign -> 'subjects', '[]'::jsonb)) = 0 then
        return 'doctor_subject_not_assigned';
      end if;
      if not (coalesce(v_assign -> 'subjects', '[]'::jsonb)
              @> jsonb_build_array(btrim(p_subject))) then
        return 'doctor_subject_not_allowed';
      end if;
    end if;
    foreach k in array p_keys loop
      if k in ('A', 'B') then
        if coalesce(v_assign ->> 'doctor_type', '') = 'prac' then
          return 'scope_not_assigned';
        end if;
        if not (coalesce(v_assign -> 'theo', '[]'::jsonb) @> jsonb_build_array(k)) then
          return 'scope_not_assigned';
        end if;
      else
        if coalesce(v_assign ->> 'doctor_type', '') = 'theo' then
          return 'scope_not_assigned';
        end if;
        if not (coalesce(v_assign -> 'prac', '[]'::jsonb) @> jsonb_build_array(k)) then
          return 'scope_not_assigned';
        end if;
      end if;
    end loop;
    return '';
  end if;
  return 'auth_required';
end;
$$;

-- May this actor manage this row? Admin/SA any; Rep own uploads
-- (stamped email + Representative role); doctor own (stamped email,
-- else exact doctor_name when the row carries no email).
create or replace function public.tim_a1_can_manage(
  p_actor jsonb, p_row public.tim_lecture_files)
returns boolean
language plpgsql immutable
as $$
declare
  v_kind text := coalesce(p_actor ->> 'kind', '');
  v_email text := lower(coalesce(p_actor ->> 'email', ''));
  v_name text := btrim(coalesce(p_actor ->> 'name', ''));
begin
  if p_actor is null then return false; end if;
  if v_kind in ('super', 'admin') then return true; end if;
  if v_kind = 'rep' then
    return v_email <> ''
       and coalesce(p_row.uploaded_by_role, '') = 'Representative'
       and lower(btrim(coalesce(p_row.uploaded_by_email, ''))) = v_email;
  end if;
  if v_kind = 'doctor' then
    if v_email <> '' and lower(btrim(coalesce(p_row.uploaded_by_email, ''))) = v_email then
      return true;
    end if;
    return coalesce(p_row.uploaded_by_email, '') = ''
       and v_name <> ''
       and lower(btrim(coalesce(p_row.doctor_name, ''))) = lower(v_name);
  end if;
  return false;
end;
$$;

create or replace function public.tim_a1_row_json(p_row public.tim_lecture_files)
returns jsonb
language sql immutable
as $$
  select jsonb_build_object(
    'id', p_row.id, 'subject', p_row.subject, 'title', p_row.title,
    'lec_num', p_row.lec_num, 'doctor_name', p_row.doctor_name,
    'target_group', p_row.target_group, 'division', p_row.division,
    'file_name', p_row.file_name, 'created_at', p_row.created_at,
    'deleted_at', p_row.deleted_at, 'undo_until', p_row.undo_until,
    'corrected_at', p_row.corrected_at,
    'corrected_by_name', p_row.corrected_by_name,
    'corrected_by_role', p_row.corrected_by_role,
    'uploaded_by_role', p_row.uploaded_by_role,
    'uploaded_by_name', p_row.uploaded_by_name,
    'uploaded_by_email', p_row.uploaded_by_email);
$$;

create or replace function public.tim_a1_audit(
  p_actor jsonb, p_id uuid, p_action text, p_old jsonb, p_new jsonb)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare v_id bigint;
begin
  insert into public.tim_lecture_corrections
    (lecture_id, action, actor_role, actor_name, actor_email,
     old_value, new_value)
  values (p_id, p_action, p_actor ->> 'role', p_actor ->> 'name',
          nullif(coalesce(p_actor ->> 'email', ''), ''), p_old, p_new)
  returning id into v_id;
  return v_id;
end;
$$;

-- Correction notice to affected students: one announcement row per
-- scope in old ∪ new keys. System-inserted (a doctor cannot post
-- announcements himself); scopes come only from validated keys.
-- Same title+body+scope inside 2 minutes is not duplicated (retry).
create or replace function public.tim_a1_notice(
  p_actor jsonb, p_title text, p_body text, p_keys text[])
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  k text;
  v_scope text;
  v_scopes text[] := '{}';
begin
  if p_keys is null then return v_scopes; end if;
  foreach k in array p_keys loop
    v_scope := case when k = 'ALL' then 'ALL'
                    when k in ('A', 'B') then 'theo-' || k
                    else 'prac-' || k end;
    if v_scope = any (v_scopes) then continue; end if;
    v_scopes := v_scopes || v_scope;
    if exists (select 1 from public.tim_announcements a
                where a.title = p_title and a.body = p_body
                  and coalesce(a.target_scope, 'ALL') = v_scope
                  and a.created_at > now() - interval '2 minutes') then
      continue;
    end if;
    insert into public.tim_announcements
      (title, body, created_by, created_by_role, created_by_email,
       expires_at, target_scope)
    values (p_title, p_body,
            coalesce(nullif(btrim(coalesce(p_actor ->> 'name', '')), ''), 'الإدارة'),
            p_actor ->> 'role',
            nullif(coalesce(p_actor ->> 'email', ''), ''),
            now() + interval '72 hours', v_scope);
  end loop;
  return v_scopes;
end;
$$;

revoke execute on function public.tim_a1_keys(text) from public, anon, authenticated;
revoke execute on function public.tim_a1_actor(text) from public, anon, authenticated;
revoke execute on function public.tim_a1_doctor_assignment(jsonb) from public, anon, authenticated;
revoke execute on function public.tim_a1_scope_error(jsonb, text[], text) from public, anon, authenticated;
revoke execute on function public.tim_a1_audit(jsonb, uuid, text, jsonb, jsonb) from public, anon, authenticated;
revoke execute on function public.tim_a1_notice(jsonb, text, text, text[]) from public, anon, authenticated;

-- ---- 2) Correct metadata / move groups (no re-upload) -----------------
create or replace function public.tim_a1_correct_lecture(
  p_code text, p_id uuid, p_title text, p_subject text,
  p_lec_num text, p_target_group text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_old_keys text[];
  v_new_keys text[];
  v_err text;
  v_title text := btrim(coalesce(p_title, ''));
  v_subject text := btrim(coalesce(p_subject, ''));
  v_lec text := nullif(btrim(coalesce(p_lec_num, '')), '');
  v_target text := btrim(coalesce(p_target_group, ''));
  v_div text;
  v_notice_keys text[] := '{}';
  v_scopes text[];
  v_audit bigint;
  v_old_json jsonb;
  k text;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  if v_title = '' or v_subject = '' then
    return jsonb_build_object('ok', false, 'error', 'title_subject_required');
  end if;
  if length(v_title) > 500 or length(v_subject) > 200
     or length(coalesce(v_lec, '')) > 50 then
    return jsonb_build_object('ok', false, 'error', 'title_subject_required');
  end if;
  v_new_keys := public.tim_a1_keys(v_target);
  if v_new_keys is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', false, 'error', 'lecture_deleted');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'lecture_expired');
  end if;
  if not public.tim_a1_can_manage(v_actor, f) then
    return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
  end if;
  -- New target (and subject, for a doctor) inside the actor's scope;
  -- the CURRENT target too, when it parses — a Rep/doctor whose
  -- assignment moved away hands the row to Admin instead of moving
  -- students he no longer owns. Legacy untargeted rows (keys NULL)
  -- may be given a target by their owner.
  v_err := public.tim_a1_scope_error(v_actor, v_new_keys, v_subject);
  if v_err <> '' then
    return jsonb_build_object('ok', false, 'error', v_err);
  end if;
  v_old_keys := public.tim_a1_keys(coalesce(f.target_group, ''));
  if v_old_keys is not null then
    v_err := public.tim_a1_scope_error(v_actor, v_old_keys, null);
    if v_err <> '' then
      return jsonb_build_object('ok', false, 'error', v_err);
    end if;
  end if;
  -- Duplicate / no-change: idempotent success, no notice, no audit.
  if coalesce(f.title, '') = v_title
     and coalesce(f.subject, '') = v_subject
     and coalesce(f.lec_num, '') = coalesce(v_lec, '')
     and coalesce(v_old_keys, '{}') = v_new_keys then
    return jsonb_build_object('ok', true, 'duplicate', true,
      'lecture', public.tim_a1_row_json(f));
  end if;
  v_old_json := public.tim_a1_row_json(f);
  v_div := case
    when v_new_keys <@ array['A', 'B'] then 'theo'
    when not (v_new_keys && array['ALL', 'A', 'B']) then 'prac'
    else null end;
  update public.tim_lecture_files
     set title = v_title, subject = v_subject, lec_num = v_lec,
         target_group = v_target, division = v_div,
         corrected_at = now(),
         corrected_by_role = v_actor ->> 'role',
         corrected_by_name = v_actor ->> 'name',
         corrected_by_email = nullif(coalesce(v_actor ->> 'email', ''), '')
   where id = p_id
   returning * into f;
  v_audit := public.tim_a1_audit(v_actor, p_id, 'correct',
    v_old_json, public.tim_a1_row_json(f));
  -- Notice scopes: old ∪ new.
  if v_old_keys is not null then
    foreach k in array v_old_keys loop
      if not (k = any (v_notice_keys)) then v_notice_keys := v_notice_keys || k; end if;
    end loop;
  end if;
  foreach k in array v_new_keys loop
    if not (k = any (v_notice_keys)) then v_notice_keys := v_notice_keys || k; end if;
  end loop;
  v_scopes := public.tim_a1_notice(v_actor, 'تم تصحيح محاضرة',
    'تم تصحيح محاضرة «' || v_title || '» (' || v_subject ||
    coalesce(' — ' || v_lec, '') ||
    ') — افتح المكتبة لعرض النسخة الصحيحة ومجموعتها.',
    v_notice_keys);
  return jsonb_build_object('ok', true, 'duplicate', false,
    'lecture', public.tim_a1_row_json(f),
    'notice_scopes', to_jsonb(v_scopes), 'audit_id', v_audit);
end;
$$;
grant execute on function public.tim_a1_correct_lecture(text, uuid, text, text, text, text)
  to anon, authenticated;

-- ---- 3) Soft delete / undo publish / undo delete ----------------------
drop function if exists public.tim_a1_soft_delete_lecture(text, uuid, text);
create or replace function public.tim_a1_soft_delete_lecture(
  p_code text, p_id uuid, p_reason text default 'delete',
  p_new_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_reason text := case when coalesce(p_reason, '') in ('undo_publish', 'replace')
                        then coalesce(p_reason, '') else 'delete' end;
  v_new_keys text[];
  v_notice_keys text[] := '{}';
  v_keys text[];
  v_err text;
  v_scopes text[];
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if not public.tim_a1_can_manage(v_actor, f) then
    return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'duplicate', true,
      'lecture', public.tim_a1_row_json(f));
  end if;
  if v_reason = 'undo_publish'
     and f.created_at < now() - interval '15 minutes' then
    return jsonb_build_object('ok', false, 'error', 'undo_window_expired');
  end if;
  v_keys := public.tim_a1_keys(coalesce(f.target_group, ''));
  if v_keys is not null then
    v_err := public.tim_a1_scope_error(v_actor, v_keys, null);
    if v_err <> '' then
      return jsonb_build_object('ok', false, 'error', v_err);
    end if;
  end if;
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = v_actor ->> 'role',
         deleted_by_name = v_actor ->> 'name',
         deleted_by_email = nullif(coalesce(v_actor ->> 'email', ''), '')
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id,
    case when v_reason = 'replace' then 'replace_delete' else v_reason end,
    null, public.tim_a1_row_json(f));
  if v_reason = 'replace' then
    -- Replace flow: the new row is already live; students get ONE
    -- correction notice scoped old ∪ new, never a delete alarm.
    if v_keys is not null then v_notice_keys := v_keys; end if;
    if p_new_id is not null then
      select public.tim_a1_keys(coalesce(n.target_group, ''))
        into v_new_keys
        from public.tim_lecture_files n
       where n.id = p_new_id and n.deleted_at is null;
      if v_new_keys is not null then
        select coalesce(array_agg(distinct x), '{}') into v_notice_keys
          from unnest(v_notice_keys || v_new_keys) x;
      end if;
    end if;
    v_scopes := public.tim_a1_notice(v_actor, 'تم تصحيح محاضرة',
      'تم استبدال ملف محاضرة «' || coalesce(f.title, f.file_name, '') ||
      '» (' || coalesce(f.subject, '') ||
      ') بالنسخة الصحيحة — افتح المكتبة لعرضها.',
      v_notice_keys);
  else
    v_scopes := public.tim_a1_notice(v_actor,
      case when v_reason = 'undo_publish' then 'تم سحب محاضرة'
           else 'تم حذف محاضرة' end,
      'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
      coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.' ||
      ' إن نُشرت بالخطأ فالنسخة الصحيحة تصل من صاحبها.',
      coalesce(v_keys, '{}'));
  end if;
  return jsonb_build_object('ok', true, 'duplicate', false,
    'lecture', public.tim_a1_row_json(f),
    'notice_scopes', to_jsonb(v_scopes));
end;
$$;
grant execute on function public.tim_a1_soft_delete_lecture(text, uuid, text, uuid)
  to anon, authenticated;

create or replace function public.tim_a1_undo_lecture(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_keys text[];
  v_err text;
  v_scopes text[];
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if not public.tim_a1_can_manage(v_actor, f) then
    return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
  end if;
  if f.deleted_at is null then
    return jsonb_build_object('ok', true, 'duplicate', true,
      'lecture', public.tim_a1_row_json(f));
  end if;
  if f.undo_until is null or f.undo_until < now() then
    return jsonb_build_object('ok', false, 'error', 'undo_window_expired');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'lecture_expired');
  end if;
  v_keys := public.tim_a1_keys(coalesce(f.target_group, ''));
  if v_keys is not null then
    v_err := public.tim_a1_scope_error(v_actor, v_keys, null);
    if v_err <> '' then
      return jsonb_build_object('ok', false, 'error', v_err);
    end if;
  end if;
  update public.tim_lecture_files
     set deleted_at = null, undo_until = null,
         deleted_by_role = null, deleted_by_name = null,
         deleted_by_email = null
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id, 'undo_delete', null,
    public.tim_a1_row_json(f));
  v_scopes := public.tim_a1_notice(v_actor, 'تمت استعادة محاضرة',
    'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
    coalesce(f.subject, '') || ') عادت إلى المكتبة.',
    coalesce(v_keys, '{}'));
  return jsonb_build_object('ok', true, 'duplicate', false,
    'lecture', public.tim_a1_row_json(f),
    'notice_scopes', to_jsonb(v_scopes));
end;
$$;
grant execute on function public.tim_a1_undo_lecture(text, uuid)
  to anon, authenticated;

-- Soft-deleted rows still inside the undo window, scoped to actor.
create or replace function public.tim_a1_list_deleted(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  v_items jsonb;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select coalesce(jsonb_agg(public.tim_a1_row_json(f)
                            order by f.deleted_at desc), '[]'::jsonb)
    into v_items
    from public.tim_lecture_files f
   where f.deleted_at is not null
     and f.undo_until > now()
     and public.tim_a1_can_manage(v_actor, f);
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;
grant execute on function public.tim_a1_list_deleted(text) to anon, authenticated;

-- Audit who/when for one lecture, scoped like manage rights
-- (Admin/SA keep audit access after the row itself is purged).
create or replace function public.tim_a1_list_corrections(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  f public.tim_lecture_files%rowtype;
  v_items jsonb;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if found then
    if not public.tim_a1_can_manage(v_actor, f) then
      return jsonb_build_object('ok', false, 'error', 'not_your_lecture');
    end if;
  elsif coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'action', c.action,
           'actor_role', c.actor_role, 'actor_name', c.actor_name,
           'created_at', c.created_at) order by c.created_at desc),
         '[]'::jsonb)
    into v_items
    from public.tim_lecture_corrections c
   where c.lecture_id = p_id;
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;
grant execute on function public.tim_a1_list_corrections(text, uuid)
  to anon, authenticated;

-- ---- 4) Publish preview counts (cloud roster, consistency-closed) -----
create or replace function public.tim_a1_preview_counts(
  p_code text, p_target_group text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_a1_actor(p_code);
  v_keys text[] := public.tim_a1_keys(coalesce(p_target_group, ''));
  v_err text;
  v_groups jsonb := '[]'::jsonb;
  v_total int;
  k text;
  v_count int;
  v_label text;
begin
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if v_keys is null then
    return jsonb_build_object('ok', false, 'error', 'target_group_invalid');
  end if;
  v_err := public.tim_a1_scope_error(v_actor, v_keys, null);
  if v_err <> '' then
    return jsonb_build_object('ok', false, 'error', v_err);
  end if;
  foreach k in array v_keys loop
    if k = 'ALL' then
      v_label := 'All';
      select count(distinct s.reg_id) into v_count from public.tim_students s;
    elsif k = 'A' then
      v_label := 'Group A – البنات';
      select count(distinct s.reg_id) into v_count from public.tim_students s
       where public.tim_fix23_student_gender_scope(s.reg_id) = 'girls';
    elsif k = 'B' then
      v_label := 'Group B – العيال';
      select count(distinct s.reg_id) into v_count from public.tim_students s
       where public.tim_fix23_student_gender_scope(s.reg_id) = 'boys';
    else
      v_label := 'Practical Group ' || lpad(k, 2, '0');
      select count(distinct s.reg_id) into v_count from public.tim_students s
       where coalesce(public.tim_fix23_prac_int(s.prac_group),
                      public.tim_fix23_prac_int(s.group_name)) = k::int
         and public.tim_fix23_student_gender_scope(s.reg_id) <> '';
    end if;
    v_groups := v_groups || jsonb_build_object(
      'label', v_label, 'key', k, 'count', coalesce(v_count, 0));
  end loop;
  select count(distinct s.reg_id) into v_total
    from public.tim_students s
   where 'ALL' = any (v_keys)
      or ('A' = any (v_keys)
          and public.tim_fix23_student_gender_scope(s.reg_id) = 'girls')
      or ('B' = any (v_keys)
          and public.tim_fix23_student_gender_scope(s.reg_id) = 'boys')
      or (coalesce(public.tim_fix23_prac_int(s.prac_group),
                   public.tim_fix23_prac_int(s.group_name))::text
            = any (v_keys)
          and public.tim_fix23_student_gender_scope(s.reg_id) <> '');
  return jsonb_build_object('ok', true, 'groups', v_groups,
    'total', coalesce(v_total, 0),
    'malzama', 'ALL' = any (v_keys), 'source', 'cloud');
end;
$$;
grant execute on function public.tim_a1_preview_counts(text, text)
  to anon, authenticated;

-- ---- 5) Readers exclude soft-deleted (+ lec_num) ----------------------
-- Bodies are Fix 21 verbatim plus: deleted_at is null everywhere,
-- lec_num in list payloads, expired soft-deleted purge in staff/Rep
-- list (48-hour purge unchanged). This file is the LAST word on
-- these functions; re-running Fix 21 would revert soft-delete.
create or replace function public.tim_list_my_lecture_files(
  p_reg_id text,
  p_code   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_items jsonb;
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number,
               'lec_num',     f.lec_num
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
         and f.created_at >= now() - interval '48 hours'
         and (
           -- FIX 21: ANY key of the (possibly multi-group) target.
           -- 'All' (ملزمة) reaches everyone by design; a محاضرة
           -- reaches each of its groups; empty/unknown target has
           -- an empty key set and reaches nobody.
           'ALL' = any (public.tim_fx1_target_keys(f.target_group))
           or (v_prac is not null
               and v_prac::text = any (public.tim_fx1_target_keys(f.target_group)))
           or (v_theo in ('A', 'B')
               and v_theo = any (public.tim_fx1_target_keys(f.target_group)))
         )
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_my_lecture_files(text, text) to anon, authenticated;

create or replace function public.tim_get_my_lecture_file(
  p_reg_id text,
  p_code   text default null,
  p_id     uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  f public.tim_lecture_files%rowtype;
  v_keys text[];
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  select * into f from public.tim_lecture_files where id = p_id and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- FIX 21: ANY key. Empty/unknown target -> {} -> refused (the
  -- old single-key NULL comparison fell through and served the
  -- bytes). Outside the caller's scopes: "not found" — existence
  -- is not revealed to a student from another group.
  v_keys := public.tim_fx1_target_keys(f.target_group);
  if not ('ALL' = any (v_keys)
          or (v_prac is not null and v_prac::text = any (v_keys))
          or (v_theo in ('A', 'B') and v_theo = any (v_keys))) then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64,
    'division',    f.division,
    'target_group', f.target_group,
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email,
    'uploaded_by_job_number', f.uploaded_by_job_number
  );
end;
$$;
grant execute on function public.tim_get_my_lecture_file(text, text, uuid) to anon, authenticated;

create or replace function public.tim_list_lecture_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_items jsonb;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or v_role = 'student' then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours'
      or (deleted_at is not null and undo_until < now());
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number,
               'lec_num',     f.lec_num
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_lecture_files(text) to anon, authenticated;

create or replace function public.tim_get_lecture_file(
  p_code text,
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  f public.tim_lecture_files%rowtype;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or v_role = 'student' then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id and deleted_at is null;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64,
    'division',    f.division,
    'target_group', f.target_group,
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email,
    'uploaded_by_job_number', f.uploaded_by_job_number
  );
end;
$$;
grant execute on function public.tim_get_lecture_file(text, uuid) to anon, authenticated;

create or replace function public.tim_rep_list_lecture_files()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_scope text;
  v_allowed text[];
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  select g.rep_scope into v_scope
    from public.tim_google_users g
   where lower(g.email) = v_email
   limit 1;
  if v_scope = 'boys' then
    v_allowed := array['ALL', 'B', '10', '11', '12', '13', '14',
                       '15', '16', '17', '18', '19'];
  elsif v_scope = 'girls' then
    v_allowed := array['ALL', 'A', '1', '2', '3', '4', '5', '6',
                       '7', '8', '9'];
  else
    return '[]'::jsonb;
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours'
      or (deleted_at is not null and undo_until < now());
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number,
               'lec_num',     f.lec_num
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.deleted_at is null
         and public.tim_fx1_target_keys(f.target_group) && v_allowed
       order by f.created_at desc
       limit 500
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_rep_list_lecture_files() to anon, authenticated;

-- ---- 6) Existing delete RPCs become soft deletes (same auth) ----------
-- Auth rules verbatim (doctor_fix4 §9 / rep_lecture_manage); only the
-- hard DELETE becomes deleted_at/undo_until + audit + scoped notice,
-- so replace/delete/plan-delete all gain the 15-minute undo. A row
-- already soft-deleted answers ok duplicate (verify-gone still true:
-- readers exclude it).
create or replace function public.tim_delete_lecture_file(
  p_code text,
  p_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_acct_name text;
  v_bound     boolean := false;
  f public.tim_lecture_files%rowtype;
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 account code (unchanged).
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and a.code_hash = h;
  exception when others then
    v_acct_name := null;
  end;
  -- FIX4: a live job-number session token proves the doctor named
  -- on the session row (minted only after the job number itself
  -- was proven). Only when no §67 account matched.
  if v_acct_name is null then
    begin
      select s.doctor_name into v_acct_name
        from public.tim_doctor_sessions s
       where s.token_hash = h
         and s.expires_at > now()
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code proves the
  -- doctor named on his google row. Only when nothing matched yet.
  if v_acct_name is null then
    begin
      select g.name into v_acct_name
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and g.personal_code_hash = h
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if v_bound and coalesce(f.doctor_name, '') is distinct from v_acct_name then
    return jsonb_build_object('ok', false, 'error', 'doctor_file_not_owned');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'id', p_id,
      'deleted_by', v_role, 'duplicate', true,
      'undo_until', f.undo_until);
  end if;
  v_actor := jsonb_build_object('kind',
      case when v_role = 'Super Admin' then 'super'
           when v_role = 'Admin' then 'admin' else 'doctor' end,
    'role', v_role,
    'name', coalesce(v_acct_name,
      case when v_role = 'Super Admin' then 'المشرف العام' else 'الإدارة' end),
    'email', '', 'scope', '');
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = v_role,
         deleted_by_name = v_actor ->> 'name',
         deleted_by_email = null
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id, 'delete', null,
    public.tim_a1_row_json(f));
  perform public.tim_a1_notice(v_actor, 'تم حذف محاضرة',
    'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
    coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.',
    coalesce(public.tim_a1_keys(coalesce(f.target_group, '')), '{}'));
  return jsonb_build_object('ok', true, 'id', p_id,
    'deleted_by', v_role, 'undo_until', f.undo_until);
end;
$$;
grant execute on function public.tim_delete_lecture_file(text, uuid) to anon, authenticated;

create or replace function public.tim_rep_delete_lecture_file(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  f public.tim_lecture_files%rowtype;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- Ownership, proven server-side: the row must carry THIS Rep's
  -- email AND the Representative role. A row uploaded by anyone
  -- else — or a legacy row with no uploader email — can never be
  -- deleted by a Rep (fail closed; Admin/Super Admin keep the
  -- unscoped delete through tim_delete_lecture_file).
  if coalesce(f.uploaded_by_role, '') <> 'Representative'
     or f.uploaded_by_email is null
     or lower(btrim(f.uploaded_by_email)) <> v_email then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative can delete only his own uploads');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'id', p_id,
      'deleted_by', 'Representative', 'deleted_by_email', v_email,
      'duplicate', true, 'undo_until', f.undo_until);
  end if;
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = 'Representative',
         deleted_by_name = coalesce(f.uploaded_by_name, 'المندوب'),
         deleted_by_email = v_email
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(
    jsonb_build_object('kind', 'rep', 'role', 'Representative',
      'name', coalesce(f.uploaded_by_name, 'المندوب'),
      'email', v_email, 'scope', ''),
    p_id, 'delete', null, public.tim_a1_row_json(f));
  perform public.tim_a1_notice(
    jsonb_build_object('kind', 'rep', 'role', 'Representative',
      'name', coalesce(f.uploaded_by_name, 'المندوب'),
      'email', v_email, 'scope', ''),
    'تم حذف محاضرة',
    'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
    coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.',
    coalesce(public.tim_a1_keys(coalesce(f.target_group, '')), '{}'));
  return jsonb_build_object('ok', true, 'id', p_id,
    'deleted_by', 'Representative', 'deleted_by_email', v_email,
    'undo_until', f.undo_until);
end;
$$;
grant execute on function public.tim_rep_delete_lecture_file(uuid) to anon, authenticated;

-- Lecture opens: a soft-deleted/expired file gains no opens.
create or replace function public.tim_record_lecture_open(
  p_file_id text, p_device_hash text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_file text; v_hash text;
begin
  v_file := btrim(coalesce(p_file_id, ''));
  if v_file = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if not exists (select 1 from public.tim_lecture_files
                  where id::text = v_file and deleted_at is null
                    and created_at >= now() - interval '48 hours') then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_hash := lower(btrim(coalesce(p_device_hash, '')));
  if v_hash !~ '^[0-9a-f]{64}$' then v_hash := null; end if;
  insert into public.tim_lecture_opens (file_id, device_hash)
  values (v_file, v_hash);
  return jsonb_build_object('ok', true, 'recorded', true);
end;
$$;
grant execute on function public.tim_record_lecture_open(text, text)
  to anon, authenticated;

-- ---- 7) Verification (read-only; bogus/empty/missing must refuse) -----
select public.tim_a1_correct_lecture('bogus-code-a1', null, 'x', 'y', '', 'All')
         as correct_bogus_expect_auth,
       public.tim_a1_correct_lecture('', null, 'x', 'y', '', 'All')
         as correct_empty_expect_auth,
       public.tim_a1_correct_lecture(null, null, 'x', 'y', '', 'All')
         as correct_missing_expect_auth,
       public.tim_a1_soft_delete_lecture('bogus-code-a1', null, 'delete')
         as delete_bogus_expect_auth,
       public.tim_a1_undo_lecture('bogus-code-a1', null)
         as undo_bogus_expect_auth,
       public.tim_a1_preview_counts('bogus-code-a1', 'All')
         as preview_bogus_expect_auth,
       public.tim_a1_preview_counts('', 'Practical Group 17')
         as preview_empty_expect_auth,
       public.tim_a1_list_deleted('bogus-code-a1')
         as deleted_bogus_expect_auth;
select count(*) as a1_columns_expect_10
  from information_schema.columns
 where table_schema = 'public' and table_name = 'tim_lecture_files'
   and column_name in ('lec_num', 'deleted_at', 'undo_until',
     'deleted_by_role', 'deleted_by_name', 'deleted_by_email',
     'corrected_at', 'corrected_by_role', 'corrected_by_name',
     'corrected_by_email');
