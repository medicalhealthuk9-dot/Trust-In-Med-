-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 2: multi-group lecture targeting (server)
-- File: tim_fx1_target_multi.sql
--
-- RUN ORDER: run this file ONCE in Supabase AFTER
--   tim_upload_identity.sql and tim_my_schedule_lecture_files.sql
-- (it depends on tim_fx1_target_key, tim_my_student_allowed and
-- tim_my_student_scopes from those files). It is idempotent — safe to
-- re-run. It redefines ONLY the two student-scoped lecture RPCs below
-- plus one new helper; every other function is untouched.
--
-- PROBLEM (audit row 3 / conflict C12): a doctor may now target several
-- groups at once, and the client stores them encoded in the single
-- tim_lecture_files.target_group column joined by " | " (e.g.
-- "Practical Group 05 | Practical Group 17"). But
-- tim_fx1_target_key() uses regexp_match and returns only the FIRST
-- group's key, so tim_list_my_lecture_files / tim_get_my_lecture_file
-- (the code-only / Google student path) honoured only the first group:
-- a group-17 student never saw a "05 | 17" file, while a shared-code
-- student did (client filter) — an inconsistent, silent failure.
--
-- FIX: tim_fx1_target_keys() returns ALL keys of an encoded value, and
-- the two student-scoped RPCs match on ANY key. Single labels, "All"
-- and legacy untargeted rows behave exactly as before (their key list
-- has exactly one element, or is empty).
--
-- KNOWN LIMIT (documented, not hidden): the UPLOAD check in
-- tim_upload_lecture_file still validates only the FIRST label of an
-- encoded target (v_target_key). The app itself enforces EVERY label
-- client-side (timDoctorPublishTargetAllowedMulti), so a normal upload
-- can never smuggle an unassigned group — only a tampered client
-- bypassing the app could. Closing that last server-side gap needs a
-- one-block edit inside tim_upload_lecture_file (loop the group check
-- over tim_fx1_target_keys instead of the single v_target_key); it is
-- deliberately NOT done here, because redefining that whole function
-- in this file could silently revert other fixes if files are ever
-- re-run out of order. File it as the follow-up; readers are fully
-- protected by this file either way (a smuggled label still has to
-- pass the ANY-key reader check, which is per-student).
-- =====================================================================

-- ---- 1) All keys of a (possibly encoded) target-group value ----------
--   'Practical Group 05 | Practical Group 17' -> ARRAY['5','17']
--   'Group A – البنات | Group B – العيال'     -> ARRAY['A','B']
--   'All'                                        -> ARRAY['ALL']
--   'Practical Group 05'                         -> ARRAY['5']
--   '' / null                                    -> ARRAY[] (empty)
-- Reuses tim_fx1_target_key per label, so the label->key rules stay in
-- exactly one place. Immutable/deterministic like the single-key form.
create or replace function public.tim_fx1_target_keys(p_target text)
returns text[]
language plpgsql immutable
as $$
declare
  v text := btrim(coalesce(p_target, ''));
  parts text[];
  out text[] := '{}';
  k text;
  i int;
begin
  if v = '' then return '{}'; end if;
  if lower(v) = 'all' then return array['ALL']; end if;
  parts := string_to_array(v, '|');
  for i in 1 .. coalesce(array_length(parts, 1), 0) loop
    k := public.tim_fx1_target_key(btrim(parts[i]));
    if k is not null and not (k = any (out)) then out := out || k; end if;
  end loop;
  return out;
end;
$$;

-- ---- 2) Student-scoped lecture list (server-side group filter) -------
-- Verbatim copy of tim_my_schedule_lecture_files.sql's definition
-- EXCEPT the WHERE clause: every single-key comparison is now an
-- ANY-key comparison over tim_fx1_target_keys(f.target_group).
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
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       where f.created_at >= now() - interval '48 hours'
         and (
           -- legacy rows with no target are visible to all (portal rule)
           coalesce(btrim(f.target_group), '') = ''
           -- "All" reaches everyone by design (portal rule)
           or 'ALL' = any (public.tim_fx1_target_keys(f.target_group))
           -- the caller's own practical group (ANY label of an
           -- encoded multi-group target, e.g. '17' in '05 | 17')
           or (v_prac is not null and v_prac::text = any (public.tim_fx1_target_keys(f.target_group)))
           -- the caller's own theory group
           or (v_theo in ('A', 'B') and v_theo = any (public.tim_fx1_target_keys(f.target_group)))
         )
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---- 3) Student-scoped single file (scope checked, else not found) ---
-- Verbatim copy of tim_my_schedule_lecture_files.sql's definition
-- EXCEPT the scope check: it now uses the ANY-key list instead of the
-- single first key.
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
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  v_keys := public.tim_fx1_target_keys(f.target_group);
  if coalesce(btrim(f.target_group), '') <> ''
     and not ('ALL' = any (v_keys))
     and not (v_prac is not null and v_prac::text = any (v_keys))
     and not (v_theo in ('A', 'B') and v_theo = any (v_keys)) then
    -- Outside the caller's scopes: report "not found" — existence is
    -- not revealed to a student from another group.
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

grant execute on function public.tim_fx1_target_keys(text) to anon, authenticated;
grant execute on function public.tim_list_my_lecture_files(text, text) to anon, authenticated;
grant execute on function public.tim_get_my_lecture_file(text, text, uuid) to anon, authenticated;

-- ---- Verify (run these three SELECTs after the file, expect 3 rows) ---
-- select public.tim_fx1_target_keys('Practical Group 05 | Practical Group 17');
--   -> {5,17}
-- select public.tim_fx1_target_keys('Group A – البنات');
--   -> {A}
-- select proname, pg_get_function_arguments(oid) from pg_proc
--  where proname in ('tim_fx1_target_keys', 'tim_list_my_lecture_files',
--                    'tim_get_my_lecture_file')
--  order by proname;
