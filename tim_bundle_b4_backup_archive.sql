-- =====================================================================
-- TRUST IN MED — Bundle B4 (SQL #48): SA cloud backup + restore
-- dry-run + staff-only report archive.
-- Parent runs AFTER #47. This worker did NOT run it.
--
-- Backup export (SA only): one JSON envelope with counts +
-- checksum + table data WITHOUT secrets or file bytes (no code
-- hashes, no lecture data; lecture rows are metadata only — the
-- 48h files themselves are not archived, said honestly in UI).
-- Restore dry-run (SA only): validates the envelope and returns
-- a preview (in-file vs current counts per table, checksum
-- check) with writes = 0 — it NEVER writes app tables; a real
-- restore remains a deliberate manual operation. Both log to
-- tim_b4_backup_log; status returns the last export/dry-run.
--
-- Staff report archive: tim_b4_report_archive (RLS on, no
-- policies — RPC only, NEVER student-visible; not the Vault).
-- SA/Admin: all scopes. Rep: own gender scope only (save/list/
-- get/delete-own); 'all' scope is SA/Admin only. Doctor/
-- Student/scopeless/bogus/empty/null refused (NULL-gate safe).
-- =====================================================================

create table if not exists public.tim_b4_backup_log (
  id         bigserial primary key,
  kind       text not null check (kind in ('export', 'dry_run')),
  counts     jsonb not null default '{}'::jsonb,
  checksum   text,
  created_by text,
  created_at timestamptz not null default now()
);
alter table public.tim_b4_backup_log enable row level security;

create table if not exists public.tim_b4_report_archive (
  id              uuid primary key default gen_random_uuid(),
  title           text not null,
  scope           text not null check (scope in ('boys', 'girls', 'all')),
  body            text not null,
  created_by_role text,
  created_by_name text,
  created_by_email text,
  created_at      timestamptz not null default now()
);
alter table public.tim_b4_report_archive enable row level security;

create or replace function public.tim_b4_counts()
returns jsonb
language sql
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'students', (select count(*) from public.tim_students),
    'google_users', (select count(*) from public.tim_google_users),
    'doctor_accounts', (select count(*) from public.tim_doctor_accounts),
    'published_schedule', (select count(*) from public.tim_published_schedule),
    'announcements', (select count(*) from public.tim_announcements),
    'attendance_sheets', (select count(*) from public.tim_attendance_sheets),
    'lecture_files', (select count(*) from public.tim_lecture_files),
    'student_results', (select count(*) from public.tim_student_results),
    'exam_dates', (select count(*) from public.tim_exam_dates))
$$;
revoke execute on function public.tim_b4_counts() from public, anon, authenticated;

create or replace function public.tim_b4_backup_export(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_data jsonb;
  v_counts jsonb := public.tim_b4_counts();
  v_checksum text;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_data := jsonb_build_object(
    'students', (select coalesce(jsonb_agg(to_jsonb(s) order by s.reg_id), '[]'::jsonb)
                   from public.tim_students s),
    'google_users', (select coalesce(jsonb_agg(jsonb_build_object(
        'email', u.email, 'role', u.role, 'name', u.name, 'subject', u.subject,
        'linked_student_id', u.linked_student_id, 'active', u.active,
        'job_number', u.job_number, 'doctor_type', u.doctor_type,
        'prac_group', u.prac_group, 'theo_groups', u.theo_groups,
        'rep_scope', u.rep_scope) order by u.email), '[]'::jsonb)
      from public.tim_google_users u),
    'doctor_accounts', (select coalesce(jsonb_agg(jsonb_build_object(
        'name', d.name, 'subjects', d.subjects, 'division', d.division,
        'active', d.active, 'email', d.email, 'prac_group', d.prac_group,
        'theo_groups', d.theo_groups) order by d.name), '[]'::jsonb)
      from public.tim_doctor_accounts d),
    'published_schedule', (select coalesce(jsonb_agg(to_jsonb(p) order by p.id), '[]'::jsonb)
                             from public.tim_published_schedule p),
    'announcements', (select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at), '[]'::jsonb)
                        from public.tim_announcements a),
    'attendance_sheets', (select coalesce(jsonb_agg(to_jsonb(sh) order by sh.session_date), '[]'::jsonb)
                            from public.tim_attendance_sheets sh),
    'lecture_files', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', f.id, 'subject', f.subject, 'title', f.title,
        'doctor_name', f.doctor_name, 'target_group', f.target_group,
        'target_date', f.target_date, 'file_name', f.file_name,
        'size_bytes', f.size_bytes, 'created_at', f.created_at)
        order by f.created_at), '[]'::jsonb)
      from public.tim_lecture_files f),
    'student_results', (select coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb)
                          from public.tim_student_results r),
    'exam_dates', (select coalesce(jsonb_agg(to_jsonb(e) order by e.exam_date), '[]'::jsonb)
                     from public.tim_exam_dates e));
  v_checksum := md5(v_data::text);
  insert into public.tim_b4_backup_log (kind, counts, checksum, created_by)
  values ('export', v_counts, v_checksum, coalesce(v_actor ->> 'name', 'Super Admin'));
  return jsonb_build_object(
    'ok', true, 'app', 'trust-in-med', 'kind', 'cloud-backup', 'version', 1,
    'exported_at', now(), 'counts', v_counts, 'checksum', v_checksum,
    'note', 'metadata backup: no code hashes, no lecture file bytes',
    'data', v_data);
end;
$$;
grant execute on function public.tim_b4_backup_export(text) to anon, authenticated;

create or replace function public.tim_b4_restore_dry_run(p_code text, p_backup jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_tables text[] := array['students', 'google_users', 'doctor_accounts',
    'published_schedule', 'announcements', 'attendance_sheets',
    'lecture_files', 'student_results', 'exam_dates'];
  v_current jsonb := public.tim_b4_counts();
  v_preview jsonb := '[]'::jsonb;
  v_t text;
  v_in_file int;
  v_checksum_ok boolean := null;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_backup is null or jsonb_typeof(p_backup) <> 'object'
     or coalesce(p_backup ->> 'app', '') <> 'trust-in-med'
     or coalesce(p_backup ->> 'kind', '') <> 'cloud-backup'
     or jsonb_typeof(coalesce(p_backup -> 'data', 'null'::jsonb)) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'bad_backup_envelope');
  end if;
  if (p_backup -> 'data')::text ~ ('personal_code' || '_hash|code' || '_hash|data' || '_base64') then
    return jsonb_build_object('ok', false, 'error', 'backup_contains_secrets_or_file_bytes');
  end if;
  foreach v_t in array v_tables loop
    if jsonb_typeof(coalesce(p_backup -> 'data' -> v_t, 'null'::jsonb)) <> 'array' then
      return jsonb_build_object('ok', false, 'error', 'missing_table_' || v_t);
    end if;
    v_in_file := jsonb_array_length(p_backup -> 'data' -> v_t);
    v_preview := v_preview || jsonb_build_object(
      'table', v_t, 'in_file', v_in_file,
      'current', coalesce((v_current ->> v_t)::int, 0));
  end loop;
  if coalesce(p_backup ->> 'checksum', '') <> '' then
    v_checksum_ok := md5((p_backup -> 'data')::text) = (p_backup ->> 'checksum');
  end if;
  insert into public.tim_b4_backup_log (kind, counts, checksum, created_by)
  values ('dry_run', coalesce(p_backup -> 'counts', '{}'::jsonb),
          p_backup ->> 'checksum', coalesce(v_actor ->> 'name', 'Super Admin'));
  return jsonb_build_object(
    'ok', true, 'dry_run', true, 'writes', 0,
    'exported_at', p_backup ->> 'exported_at',
    'checksum_ok', v_checksum_ok,
    'preview', v_preview,
    'note', 'preview only: nothing was written to app tables');
end;
$$;
grant execute on function public.tim_b4_restore_dry_run(text, jsonb) to anon, authenticated;

create or replace function public.tim_b4_backup_status(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object(
    'ok', true,
    'last_export', (select jsonb_build_object('at', created_at, 'counts', counts)
                      from public.tim_b4_backup_log where kind = 'export'
                     order by created_at desc limit 1),
    'last_dry_run', (select jsonb_build_object('at', created_at, 'counts', counts)
                       from public.tim_b4_backup_log where kind = 'dry_run'
                      order by created_at desc limit 1),
    'archive_rows', (select count(*) from public.tim_b4_report_archive));
end;
$$;
grant execute on function public.tim_b4_backup_status(text) to anon, authenticated;

-- Archive scope gate: returns allowed scope or '' (fail closed).
create or replace function public.tim_b4_archive_actor(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
begin
  if v_kind in ('super', 'admin') then
    return jsonb_build_object('ok', true, 'kind', v_kind, 'scope', 'all',
      'name', coalesce(v_actor ->> 'name', ''), 'email', coalesce(v_actor ->> 'email', ''));
  end if;
  if v_kind = 'rep' and coalesce(v_actor ->> 'scope', '') in ('boys', 'girls') then
    return jsonb_build_object('ok', true, 'kind', 'rep',
      'scope', v_actor ->> 'scope',
      'name', coalesce(v_actor ->> 'name', ''), 'email', coalesce(v_actor ->> 'email', ''));
  end if;
  return jsonb_build_object('ok', false, 'error', 'forbidden');
end;
$$;
revoke execute on function public.tim_b4_archive_actor(text)
  from public, anon, authenticated;

create or replace function public.tim_b4_archive_save(
  p_code text, p_title text, p_scope text, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
  v_scope text := lower(btrim(coalesce(p_scope, '')));
  v_id uuid;
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_scope not in ('boys', 'girls', 'all') then
    return jsonb_build_object('ok', false, 'error', 'bad_scope');
  end if;
  if (v_a ->> 'kind') = 'rep' and v_scope <> (v_a ->> 'scope') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if btrim(coalesce(p_title, '')) = '' or btrim(coalesce(p_body, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'title_and_body_required');
  end if;
  if length(p_body) > 200000 then
    return jsonb_build_object('ok', false, 'error', 'body_too_large');
  end if;
  insert into public.tim_b4_report_archive
    (title, scope, body, created_by_role, created_by_name, created_by_email)
  values (left(btrim(p_title), 200), v_scope, p_body,
          v_a ->> 'kind', v_a ->> 'name', v_a ->> 'email')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'scope', v_scope);
end;
$$;
grant execute on function public.tim_b4_archive_save(text, text, text, text) to anon, authenticated;

create or replace function public.tim_b4_archive_list(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'items', (
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id, 'title', a.title, 'scope', a.scope,
      'created_by_name', a.created_by_name, 'created_by_role', a.created_by_role,
      'created_at', a.created_at, 'chars', length(a.body))
      order by a.created_at desc), '[]'::jsonb)
      from public.tim_b4_report_archive a
     where (v_a ->> 'kind') in ('super', 'admin')
        or a.scope = (v_a ->> 'scope')));
end;
$$;
grant execute on function public.tim_b4_archive_list(text) to anon, authenticated;

create or replace function public.tim_b4_archive_get(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
  a record;
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select * into a from public.tim_b4_report_archive where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if (v_a ->> 'kind') = 'rep' and a.scope <> (v_a ->> 'scope') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'id', a.id, 'title', a.title,
    'scope', a.scope, 'body', a.body, 'created_at', a.created_at,
    'created_by_name', a.created_by_name);
end;
$$;
grant execute on function public.tim_b4_archive_get(text, uuid) to anon, authenticated;

create or replace function public.tim_b4_archive_delete(p_code text, p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_a jsonb := public.tim_b4_archive_actor(p_code);
  a record;
begin
  if not coalesce((v_a ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select * into a from public.tim_b4_report_archive where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if (v_a ->> 'kind') = 'rep'
     and (a.scope <> (v_a ->> 'scope')
          or lower(coalesce(a.created_by_email, '')) <> lower(coalesce(v_a ->> 'email', ''))) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_b4_report_archive where id = p_id;
  return jsonb_build_object('ok', true, 'deleted', p_id);
end;
$$;
grant execute on function public.tim_b4_archive_delete(text, uuid) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only):
-- bogus / empty / null must answer forbidden everywhere.
-- =====================================================================
select 'b4 export bogus refused' as check_name,
       public.tim_b4_backup_export('bogus-dummy-code') ->> 'error' as result
union all
select 'b4 status null refused', public.tim_b4_backup_status(null) ->> 'error'
union all
select 'b4 dry-run bogus refused',
       public.tim_b4_restore_dry_run('bogus-dummy-code', '{}'::jsonb) ->> 'error'
union all
select 'b4 archive list empty refused', public.tim_b4_archive_list('') ->> 'error'
union all
select 'b4 archive save null refused',
       public.tim_b4_archive_save(null, 'x', 'all', 'y') ->> 'error';
