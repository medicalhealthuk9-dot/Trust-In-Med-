-- =====================================================================
-- TRUST IN MED — SECURITY AUDIT FIX, STAGE 1 (2026-12-07)
-- Run ONCE in Supabase Dashboard > SQL Editor (project
-- jezkxfmrwfebevwrfnal), AFTER the client deploy that carries the
-- audit patch (commit with "SECURITY AUDIT 2026-12-07" in the
-- message). Safe to re-run (IF EXISTS / CREATE OR REPLACE).
--
-- What this file does (each item maps to a finding in
-- SECURITY_AUDIT_2026-12-07.md):
--   F1/E1  — results table: drop the anon read/write policies
--            (using(true)) and revoke table grants, so the anon key
--            can no longer read, overwrite or delete ANY student's
--            results. Reads/writes go through the RPCs below.
--   H3/E4  — drop the tim_get_code_hashes oracle for good, and
--            revoke EXECUTE on tim_hash_code from anon/authenticated
--            (the hashing algorithm stays public in the client, but
--            the server helper is no longer a free oracle).
--   F7     — tim_get_my_attendance is now BOUND to the caller:
--            Google JWT (linked email) or the student's personal
--            code. A bare reg_id returns auth_required.
--   F5     — tim_student_has_personal_code: boolean-only check, so
--            the client never SELECTs personal_code_hash again.
--   C2     — tim_doctor_verify_job: one-row-or-nothing job-number
--            check; job numbers are never listed from the client.
--   C1/F2  — tim_google_lookup_self (own row only) and
--            tim_google_list_users (server-side role check, never
--            returns personal_code_hash).
--   F4     — tim_google_set_personal_code: JWT- or current-code-bound
--            change of ONE's OWN personal code hash.
--   F7     — tim_get_my_results / tim_save_results: results read
--            (own rows only) and write (SA/Admin code, checked
--            server-side) behind RPCs.
--
-- PREREQUISITES (already run earlier — do not re-run blindly):
--   tim_student_results.sql + tim_student_results_subjects.sql
--   (the results table must have the `subject` column and the
--   (reg_id, exam_name, subject) primary key).
--   tim_google_users.sql, tim_students_cloud.sql,
--   tim_student_codes.sql (tim_validate_student_code),
--   tim_access_codes.sql (tim_validate_code), tim_my_attendance.sql.
--
-- After running: verify with the checks at the bottom of this file.
-- DO NOT run tim_security_audit_stage2.sql yet — it needs the
-- follow-up client RPC migration for admin writes (see the report).
-- =====================================================================

-- ---- F1/E1: close the results table to direct anon access ----------
drop policy if exists "tim_student_results_select_anon" on public.tim_student_results;
drop policy if exists "tim_student_results_write_anon" on public.tim_student_results;
revoke all on public.tim_student_results from anon, authenticated;

-- ---- H3/E4: kill the code-hash oracle for good ----------------------
drop function if exists public.tim_get_code_hashes();
revoke execute on function public.tim_hash_code(text) from anon, authenticated;

-- ---- F5: boolean-only "does this student have a personal code?" ----
create or replace function public.tim_student_has_personal_code(p_email text, p_reg_id text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  return exists (
    select 1 from public.tim_google_users g
     where g.personal_code_hash is not null
       and btrim(g.personal_code_hash) <> ''
       and ( (p_email is not null and btrim(p_email) <> '' and lower(g.email) = lower(btrim(p_email)))
          or (p_reg_id is not null and btrim(p_reg_id) <> '' and g.linked_student_id = btrim(p_reg_id)) )
  );
end;
$$;
grant execute on function public.tim_student_has_personal_code(text, text) to anon, authenticated;

-- ---- C2: verify ONE doctor job number (never list them) ------------
create or replace function public.tim_doctor_verify_job(p_job_number text)
returns table (
  email text, role text, subject text, name text, active boolean,
  job_number text, doctor_type text, prac_group text, linked_student_id text
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_job_number is null or length(btrim(p_job_number)) = 0 then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.job_number, g.doctor_type, g.prac_group, g.linked_student_id
      from public.tim_google_users g
     where g.role = 'Doctor'
       and g.active is distinct from false
       and g.job_number = btrim(p_job_number)
     limit 1;
end;
$$;
grant execute on function public.tim_doctor_verify_job(text) to anon, authenticated;

-- ---- C1/F2: read ONLY the caller's own Google-users row ------------
create or replace function public.tim_google_lookup_self()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, doctor_type text, prac_group text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active,
           g.linked_student_id, g.first_seen, g.last_seen,
           g.code_changed_at, g.job_number, g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = lower(v_email)
     limit 1;
end;
$$;
grant execute on function public.tim_google_lookup_self() to anon, authenticated;

-- ---- C1/F2: panel list — server-side role check, no hashes ---------
create or replace function public.tim_google_list_users(p_code text default '')
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, doctor_type text, prac_group text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_email text;
begin
  -- Path 1: a proven Super Admin / Admin access code.
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.doctor_type, g.prac_group
          from public.tim_google_users g
         order by g.email;
      return;
    end if;
  end if;
  -- Path 2: the caller's Google JWT — role from their own row.
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.role into v_role from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_role in ('Super Admin', 'Admin') then
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.doctor_type, g.prac_group
          from public.tim_google_users g
         order by g.email;
      return;
    elsif v_role = 'Representative' then
      -- مندوب sees student rows only.
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.doctor_type, g.prac_group
          from public.tim_google_users g
         where g.role = 'Student'
         order by g.email;
      return;
    end if;
  end if;
  -- Everyone else: empty set (never an error — the client treats an
  -- empty list as "no access" and never falls back to a raw SELECT).
  return;
end;
$$;
grant execute on function public.tim_google_list_users(text) to anon, authenticated;

-- ---- F4: change ONE's OWN personal code (JWT or current code) ------
create or replace function public.tim_google_set_personal_code(
  p_new_hash text, p_email text default null, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_updated int := 0;
begin
  if p_new_hash is null or length(btrim(p_new_hash)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'hash_required');
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null
     and p_email is not null and p_code is not null
     and public.tim_validate_student_code(p_email, p_code) then
    v_email := lower(btrim(p_email));
  end if;
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  update public.tim_google_users g
     set personal_code_hash = btrim(p_new_hash),
         code_changed_at = now(),
         updated_at = now()
   where lower(g.email) = lower(v_email);
  get diagnostics v_updated = row_count;
  if v_updated = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_google_set_personal_code(text, text, text) to anon, authenticated;

-- ---- F7: read ONLY the caller's own results -------------------------
create or replace function public.tim_get_my_results(p_reg_id text, p_code text default null)
returns setof public.tim_student_results
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_linked text;
  v_gu_email text;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then return; end if;
  -- Path 1: Google JWT — the caller's linked رقم القيد must match.
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
      return query
        select r.* from public.tim_student_results r
         where r.reg_id = btrim(p_reg_id)
         order by r.exam_name, r.subject;
      return;
    end if;
  end if;
  -- Path 2: personal code proof for this رقم القيد.
  if p_code is not null and length(btrim(p_code)) > 0 then
    select g.email into v_gu_email
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id) limit 1;
    if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
      return query
        select r.* from public.tim_student_results r
         where r.reg_id = btrim(p_reg_id)
         order by r.exam_name, r.subject;
      return;
    end if;
  end if;
  return; -- no proof: empty set, never another student's rows
end;
$$;
grant execute on function public.tim_get_my_results(text, text) to anon, authenticated;

-- ---- F1/E1: save results — SA/Admin code, checked server-side ------
create or replace function public.tim_save_results(p_code text, p_rows jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_saved int := 0;
  v_row jsonb;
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
  for v_row in select * from jsonb_array_elements(p_rows) loop
    insert into public.tim_student_results (reg_id, exam_name, subject, result, score, uploaded_at)
    values (
      btrim(v_row ->> 'reg_id'),
      btrim(v_row ->> 'exam_name'),
      coalesce(btrim(v_row ->> 'subject'), ''),
      btrim(v_row ->> 'result'),
      case when (v_row ->> 'score') is null or btrim(v_row ->> 'score') = '' then null
           else (v_row ->> 'score')::numeric end,
      now()
    )
    on conflict (reg_id, exam_name, subject) do update
      set result = excluded.result,
          score = excluded.score,
          uploaded_at = now();
    v_saved := v_saved + 1;
  end loop;
  return jsonb_build_object('ok', true, 'saved', v_saved);
end;
$$;
grant execute on function public.tim_save_results(text, jsonb) to anon, authenticated;

-- ---- F7: tim_get_my_attendance — now BOUND to the caller -----------
-- The old one-argument function is dropped first (a signature change
-- creates a second function otherwise). The body is unchanged from
-- tim_my_attendance.sql except for the auth gate at the top.
drop function if exists public.tim_get_my_attendance(text);

create or replace function public.tim_get_my_attendance(p_reg_id text, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student record;
  v_prac text;
  v_theo text;
  v_key text;
  v_today date;
  v_entries jsonb;
  v_held jsonb;
  v_today_subjects jsonb;
  v_email text;
  v_linked text;
  v_gu_email text;
  v_allowed boolean := false;
begin
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
  end if;

  -- AUTH GATE (SECURITY AUDIT 2026-12-07, F7): a bare reg_id is NOT
  -- proof any more. The caller must prove the reg_id is theirs:
  -- (a) Google JWT whose linked_student_id equals p_reg_id, or
  -- (b) the personal code that belongs to the Google email linked
  --     to p_reg_id. Anything else -> auth_required (and nothing
  --     about whether the student exists is revealed).
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
      v_allowed := true;
    end if;
  end if;
  if not v_allowed and p_code is not null and length(btrim(p_code)) > 0 then
    select g.email into v_gu_email
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id) limit 1;
    if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
      v_allowed := true;
    end if;
  end if;
  if not v_allowed then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;

  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group, s.batch, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = trim(p_reg_id)
   limit 1;

  if v_student is null then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;

  v_prac := coalesce(nullif(trim(v_student.prac_group), ''), nullif(trim(v_student.group_name), ''));

  if v_student.gender = 'أنثى' then v_theo := 'A';
  elsif v_student.gender = 'ذكر' then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group B%' or trim(coalesce(v_student.theo_group, '')) = 'B' then v_theo := 'B';
  else v_theo := 'A';
  end if;

  v_key := 'g' || coalesce(v_prac, '') || '|' || regexp_replace(btrim(v_student.name), '\s+', ' ', 'g');
  v_today := (now() at time zone 'Asia/Aden')::date;

  select coalesce(jsonb_agg(e order by e.session_date desc, e.subject, e.lecture_key), '[]'::jsonb)
    into v_entries
    from (
      select sh.subject as subject, sh.kind as kind, sh.grp as grp,
             sh.lecture_key as lecture_key,
             coalesce(sh.payload ->> 'lectureTitle', '') as lecture_title,
             to_char(sh.session_date, 'YYYY-MM-DD') as session_date,
             case when exists (select 1
                                 from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                                where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
                  then 'P' else 'A' end as status
        from public.tim_attendance_sheets sh
       where exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
          or exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'absent', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
    ) e;

  select coalesce(jsonb_object_agg(h.subject, h.n), '{}'::jsonb)
    into v_held
    from (
      select sh.subject as subject, count(*)::int as n
        from public.tim_attendance_sheets sh
       where (sh.kind = 'prac' and sh.grp = v_prac)
          or (sh.kind = 'theo' and sh.grp = v_theo)
       group by sh.subject
    ) h;

  select coalesce(jsonb_agg(distinct sh.subject order by sh.subject), '[]'::jsonb)
    into v_today_subjects
    from public.tim_attendance_sheets sh
   where sh.session_date = v_today
     and ((sh.kind = 'prac' and sh.grp = v_prac)
       or (sh.kind = 'theo' and sh.grp = v_theo));

  return jsonb_build_object(
    'ok', true,
    'student', jsonb_build_object(
      'name', v_student.name,
      'reg_id', v_student.reg_id,
      'prac_group', coalesce(v_prac, ''),
      'theo_group', v_theo,
      'theo_label', case when v_theo = 'B' then 'Group B – العيال' else 'Group A – البنات' end,
      'batch', coalesce(v_student.batch, ''),
      'gender', coalesce(v_student.gender, '')
    ),
    'today_date', to_char(v_today, 'YYYY-MM-DD'),
    'entries', v_entries,
    'held', v_held,
    'today_subjects', v_today_subjects
  );
end;
$$;

grant execute on function public.tim_get_my_attendance(text, text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (run in the SQL Editor after this file):
--   select public.tim_student_has_personal_code(null, '27120034');  -- false/true (boolean only)
--   select * from public.tim_doctor_verify_job('0000');            -- empty (no row leaked)
--   select public.tim_get_my_attendance('27120034');               -- {ok:false, error:"auth_required"}
--   -- anon direct access must now fail:
--   -- (run these from the Data API with the publishable key)
--   --   GET /rest/v1/tim_student_results  -> 42501
--   --   POST /rpc/tim_get_code_hashes     -> PGRST202 (not found)
-- =====================================================================
