-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 1 (مندوب / Representative), file 4 of 5.
-- RUN ORDER: 1) tim_rep_upload.sql  2) tim_rep_lecture_manage.sql
--            3) tim_rep_attendance.sql  4) tim_rep_delete_student.sql
--            5) tim_admin_can_manage_doctor.sql
-- Run in Supabase Dashboard > SQL Editor, in this order. Idempotent.
-- Do NOT run live from Muse — the owner runs these in the dashboard.
--
-- WHAT THIS FILE ADDS (all JWT-only — NO p_code anywhere):
--   tim_rep_save_student_jwt(p_row) — the Rep write path for student
--     accounts, replacing the old tim_rep_save_student(p_code,
--     p_actor_email, p_row), which (a) demanded the shared Admin
--     code a Google-only Rep does not hold, and (b) returned
--     not_found for a student who does not exist yet — "never a
--     create". This RPC CREATES the student row when there is none
--     (role 'Student', name + email + optional linked_student_id)
--     and updates ONLY the linked_student_id of an existing Student
--     row. It can never change a role, never touch a Doctor / Admin
--     / Representative row, and never write a personal-code hash.
--     The code-protected link rule is preserved: linking a رقم قيد
--     that belongs to a code-protected account is refused.
--   tim_rep_delete_student(p_email) — Rep delete of ONE student
--     account. Target must exist and be role 'Student'; anything
--     else (Doctor, Admin, Representative, Super Admin, missing) is
--     refused. The old path routed a Rep delete through
--     tim_google_admin_delete with the shared Admin code, so a Rep
--     delete executed as an unscoped Admin delete; that path is now
--     unused for Representatives (the app routes Rep deletes here).
--
-- DEPENDENCIES: tim_rep_upload.sql (file 1, for tim_rep_jwt_email —
--   redefined here too), tim_google_users.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- shared Rep-JWT helper (identical in files 1-4) -----------------
create or replace function public.tim_rep_jwt_email()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.role into v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if v_role = 'Representative' then return lower(v_email); end if;
  return null;
end;
$$;

-- ---- Rep save: CREATE a student, or re-link an existing one ---------
create or replace function public.tim_rep_save_student_jwt(p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_email text;
  v_email text;
  v_prev public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_link text;
  v_name text;
  v_saved public.tim_google_users%rowtype;
begin
  v_actor_email := public.tim_rep_jwt_email();
  if v_actor_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  v_email := lower(btrim(coalesce(p_row ->> 'email', '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  -- A Rep can never create or touch a non-student role. The requested
  -- role, when present, must be 'Student' (or absent = Student).
  if coalesce(nullif(btrim(coalesce(p_row ->> 'role', '')), ''), 'Student') <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  if v_has_prev and v_prev.role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- linked_student_id: an OMITTED key preserves the previous link;
  -- an explicitly-sent empty value clears it.
  if (p_row ? 'linked_student_id') then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  -- Linking a code-protected رقم القيد is refused outright.
  if v_link is not null and v_link is distinct from v_prev.linked_student_id then
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link
                  and g.personal_code_hash is not null
                  and btrim(g.personal_code_hash) <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_has_prev then
    update public.tim_google_users
       set linked_student_id = v_link,
           last_seen = now(),
           updated_at = now()
     where lower(email) = v_email
     returning * into v_saved;
  else
    insert into public.tim_google_users
      (email, role, subject, name, active, linked_student_id,
       first_seen, last_seen, updated_at)
    values
      (v_email, 'Student', '', v_name, true, v_link, now(), now(), now())
    returning * into v_saved;
  end if;
  -- personal_code_hash is NEVER written by this RPC.
  return jsonb_build_object('ok', true, 'email', v_email,
    'created', not v_has_prev,
    'row', jsonb_build_object(
      'email', v_saved.email,
      'role', 'Student',
      'subject', coalesce(v_saved.subject, ''),
      'name', coalesce(v_saved.name, ''),
      'active', v_saved.active,
      'linked_student_id', v_saved.linked_student_id,
      'job_number', coalesce(v_saved.job_number, ''),
      'job_verified_at', v_saved.job_verified_at,
      'doctor_type', coalesce(v_saved.doctor_type, ''),
      'prac_group', coalesce(v_saved.prac_group, ''),
      'theo_groups', coalesce(v_saved.theo_groups, '')));
end;
$$;

-- ---- Rep delete: Student rows only -----------------------------------
create or replace function public.tim_rep_delete_student(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor_email text;
  v_target text;
  v_role text;
begin
  v_actor_email := public.tim_rep_jwt_email();
  if v_actor_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to delete a student');
  end if;
  v_target := lower(btrim(coalesce(p_email, '')));
  if v_target = '' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  select role into v_role from public.tim_google_users where lower(email) = v_target;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  -- Student rows only. A Rep can never delete a Doctor, Admin,
  -- Representative or Super Admin row — those are Super Admin /
  -- Admin work through tim_google_admin_delete.
  if v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- A Rep never deletes himself (defence in depth: his own row is
  -- a Representative row, already refused above — this guards the
  -- case where his row was demoted to Student mid-session).
  if v_target = v_actor_email then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_google_users where lower(email) = v_target;
  return jsonb_build_object('ok', true, 'email', v_target,
    'deleted_by', 'Representative', 'deleted_by_email', v_actor_email);
end;
$$;

grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_save_student_jwt(jsonb) to anon, authenticated;
grant execute on function public.tim_rep_delete_student(text) to anon, authenticated;

-- =====================================================================
-- VERIFY: signed in as a Representative, creating a new student email
-- must return {ok:true, created:true}; editing an existing student's
-- linked_student_id must return {ok:true, created:false}; deleting
-- that student must return {ok:true}; deleting a Doctor/Admin row
-- must return {ok:false, error:'forbidden'}.
-- =====================================================================
