-- =====================================================================
-- TRUST IN MED — Phase 2 Fix B: code-only student data
-- File: tim_my_schedule_lecture_files.sql — RUN ONCE, AFTER
-- tim_accounts_fix2.sql (#13) and tim_schedule_for_me_fix.sql (#14).
-- Safe to re-run.
--
-- WHY THIS FILE EXISTS (student audit rows 17-18, 2026-12-09):
-- a code-only student (personal code, no shared access code, no
-- Google JWT) gets NO published schedule — tim_get_schedule_for_me
-- needs a shared code — and cloud lecture files are locked for ALL
-- students without a shared code. This file adds three code-proven
-- RPCs mirroring tim_get_my_attendance (same auth gate: Google JWT
-- whose linked_student_id equals p_reg_id, OR the personal code
-- that belongs to the Google email linked to p_reg_id; Super
-- Admin / Admin access codes may read any student, as in
-- tim_get_my_attendance). A bare reg_id still gets nothing.
--
--   tim_get_my_schedule(p_reg_id, p_code)
--     Same return shape as tim_get_schedule_for_me:
--     {ok, reg_id, prac, theo, publishedAt} — only the caller's own
--     prac/theo scopes, never another student's.
--   tim_list_my_lecture_files(p_reg_id, p_code)
--     Same row shape as tim_list_lecture_files, but filtered
--     SERVER-SIDE to the caller's own groups: target_group key in
--     (prac, theo, 'ALL') or a legacy empty target (visible to all,
--     as the student portal does). Files younger than 48 h only.
--   tim_get_my_lecture_file(p_reg_id, p_code, p_id)
--     Same return shape as tim_get_lecture_file, but only when the
--     file's target is inside the caller's scopes; anything else is
--     reported as "file not found" (existence is not revealed).
--
-- Prerequisites (already live): tim_validate_student_code,
-- tim_validate_code, tim_roster_theo_letter, tim_fx1_target_key,
-- tables tim_students, tim_google_users, tim_published_schedule,
-- tim_lecture_files. No role gates or access codes change.
-- =====================================================================

-- ---- Shared auth gate (same proof as tim_get_my_attendance) --------
create or replace function public.tim_my_student_allowed(
  p_reg_id text,
  p_code   text default null
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_linked text;
  v_gu_email text;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then
    return false;
  end if;
  -- Super Admin / Admin access code may read any student (panel parity
  -- with tim_get_my_attendance).
  if p_code is not null and length(btrim(p_code)) > 0 then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin') then
      return true;
    end if;
  end if;
  -- (a) Google JWT whose linked_student_id equals p_reg_id.
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
      return true;
    end if;
  end if;
  -- (b) The personal code belonging to the Google email linked to
  -- p_reg_id. A shared Student access code never validates here:
  -- tim_validate_student_code compares the PERSONAL code hash only.
  if p_code is not null and length(btrim(p_code)) > 0 then
    select g.email into v_gu_email
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id) limit 1;
    if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
      return true;
    end if;
  end if;
  return false;
end;
$$;

-- ---- Resolve a student's own prac (int) + theo (A/B) from the roster --
create or replace function public.tim_my_student_scopes(
  p_reg_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_prac int;
  v_theo text;
  v_norm text;
  v_norm_nozero text;
begin
  v_norm := trim(p_reg_id);
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = v_norm
   limit 1;
  if not found then
    select reg_id, prac_group, theo_group, gender into v_row
      from public.tim_students
     where reg_id = v_norm_nozero
     limit 1;
  end if;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  v_theo := public.tim_roster_theo_letter(v_row.theo_group, v_prac, v_row.gender);
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac,
    'theo', v_theo
  );
end;
$$;

-- ---- 1) Code-proven schedule (mirrors tim_get_schedule_for_me) ------
create or replace function public.tim_get_my_schedule(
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
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_scopes ->> 'reg_id',
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;

-- ---- 2) Student-scoped lecture list (server-side group filter) -----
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
           or public.tim_fx1_target_key(f.target_group) = 'ALL'
           -- the caller's own practical group
           or (v_prac is not null and public.tim_fx1_target_key(f.target_group) = v_prac::text)
           -- the caller's own theory group
           or (v_theo in ('A', 'B') and public.tim_fx1_target_key(f.target_group) = v_theo)
         )
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---- 3) Student-scoped single file (scope checked, else not found) --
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
  v_key text;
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
  v_key := public.tim_fx1_target_key(f.target_group);
  if coalesce(btrim(f.target_group), '') <> ''
     and v_key <> 'ALL'
     and not (v_prac is not null and v_key = v_prac::text)
     and not (v_theo in ('A', 'B') and v_key = v_theo) then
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

grant execute on function public.tim_my_student_allowed(text, text) to anon, authenticated;
grant execute on function public.tim_my_student_scopes(text) to anon, authenticated;
grant execute on function public.tim_get_my_schedule(text, text) to anon, authenticated;
grant execute on function public.tim_list_my_lecture_files(text, text) to anon, authenticated;
grant execute on function public.tim_get_my_lecture_file(text, text, uuid) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_my_student_allowed',
                   'tim_my_student_scopes',
                   'tim_get_my_schedule',
                   'tim_list_my_lecture_files',
                   'tim_get_my_lecture_file')
 order by proname;
