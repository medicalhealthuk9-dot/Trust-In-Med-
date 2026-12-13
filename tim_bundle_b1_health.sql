-- =====================================================================
-- TRUST IN MED — Bundle B1 (SQL #45): Super Admin health dashboard.
-- Parent runs AFTER #44. This worker did NOT run it.
--
-- tim_b1_health(p_code): READ-ONLY, Super Admin ONLY (actor kind
-- 'super' via tim_fix23_actor23 — shared SA code or SA device
-- token). Admin/Rep/Doctor/Student/bogus/empty/null are refused
-- (NULL-gate safe: coalesce on the actor kind). Returns cloud
-- counts only — never a code, hash, email list, or student name:
-- roster size, consistency-closed rows (#41 scope = ''), duplicate
-- reg ids in the source roster, duplicate doctor job numbers,
-- Google users, doctors (and doctors with no assigned groups),
-- lecture files (active window vs expired, stored bytes),
-- attendance sheets, active announcements, published schedule
-- scopes + which scopes are missing, last publish/lecture/sheet
-- times, results rows, audit volume + failure-like actions (7d),
-- codes version + all-four-rotated proof when #44 state exists.
-- Idempotent: create-or-replace only, no writes.
-- =====================================================================

create or replace function public.tim_b1_health(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_missing text[];
  v_all_rotated boolean := null;
  v_codes_version int := null;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;

  select coalesce(array_agg(s order by s), '{}') into v_missing
    from unnest(array['sched-theo-A', 'sched-theo-B'] ||
      (select array_agg('sched-prac-' || g) from generate_series(1, 19) g)) s
   where not exists (select 1 from public.tim_published_schedule p
                      where p.id = s);

  if to_regclass('public.tim_codes_rotation_state') is not null then
    execute 'select array[''super'', ''admin'', ''doctor'', ''student'']
                    <@ coalesce(rotated_roles, ''{}'')
               from public.tim_codes_rotation_state where id = ''official'''
      into v_all_rotated;
  end if;
  select codes_version into v_codes_version
    from public.tim_access_codes where id = 'official';

  return jsonb_build_object(
    'ok', true,
    'server_time', now(),
    'students', (select count(*) from public.tim_students),
    'closed_rows', (select count(*) from public.tim_students s
                     where public.tim_fix23_student_gender_scope(s.reg_id) = ''),
    'duplicate_reg_ids', (select count(*) from (
        select university_id from public.tim_roster94
         where btrim(coalesce(university_id, '')) <> ''
         group by university_id having count(*) > 1) d),
    'duplicate_job_numbers', (select count(*) from (
        select job_number from public.tim_google_users
         where btrim(coalesce(job_number, '')) <> ''
         group by job_number having count(*) > 1) d),
    'google_users', (select count(*) from public.tim_google_users),
    'google_by_role', (select coalesce(jsonb_object_agg(role, n), '{}'::jsonb)
        from (select role, count(*) n from public.tim_google_users
               group by role) r),
    'doctors', (select count(*) from public.tim_doctor_accounts
                 where coalesce(active, true)),
    'doctors_no_groups', (select count(*) from public.tim_doctor_accounts
        where coalesce(active, true)
          and btrim(coalesce(prac_group, '')) = ''
          and btrim(coalesce(theo_groups, '')) = ''),
    'lecture_files', (select count(*) from public.tim_lecture_files),
    'lecture_expired', (select count(*) from public.tim_lecture_files
                         where created_at < now() - interval '48 hours'),
    'lecture_bytes', (select coalesce(sum(size_bytes), 0)
                        from public.tim_lecture_files),
    'last_lecture_at', (select max(created_at) from public.tim_lecture_files),
    'attendance_sheets', (select count(*) from public.tim_attendance_sheets),
    'last_sheet_at', (select max(updated_at) from public.tim_attendance_sheets),
    'announcements_active', (select count(*) from public.tim_announcements
                              where expires_at > now()),
    'published_scopes', (select count(*) from public.tim_published_schedule
                          where id like 'sched-%'),
    'missing_scopes', to_jsonb(coalesce(v_missing, '{}')),
    'last_publish_at', (select max(updated_at) from public.tim_published_schedule),
    'results_rows', (select count(*) from public.tim_student_results),
    'audit_7d', (select count(*) from public.tim_audit_log
                  where created_at > now() - interval '7 days'),
    'failed_7d', (select count(*) from public.tim_audit_log
                   where created_at > now() - interval '7 days'
                     and action ilike '%fail%'),
    'codes_version', v_codes_version,
    'all_rotated', v_all_rotated);
end;
$$;
grant execute on function public.tim_b1_health(text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only):
-- bogus / empty / null must all answer forbidden, never counts.
-- =====================================================================
select 'b1 bogus refused' as check_name,
       public.tim_b1_health('bogus-dummy-code') ->> 'error' as result
union all
select 'b1 empty refused', public.tim_b1_health('') ->> 'error'
union all
select 'b1 null refused', public.tim_b1_health(null) ->> 'error';
