-- ============================================================
-- SQL #52 — Rep attendance control ON (owner mandate
-- 2026-12-13 16:00 +03): attendance control/editing belongs to
-- Super Admin, Admin, and the gender-scoped Rep only. They open
-- a student's attendance properties, edit attendance + student
-- data, upload to cloud, and the student sees the update.
-- This file ONLY flips rep_can_mark on (fail-closed flag was
-- blocking every Rep save) and verifies the gates. It does not
-- redefine any save/read function: tim_rep_save_attendance
-- (JWT, gender scope server-enforced), tim_save_attendance
-- (code: SA/Admin/Doctor-card), tim_get_my_attendance (student
-- own summary) already enforce scope server-side.
-- Safe to re-run. NULL-gate rule respected (no new gates).
-- ============================================================

insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark, updated_at, updated_by)
values (1, true, true, now(), 'Super Admin (SQL #52 owner mandate)')
on conflict (id) do update
  set rep_can_mark = true,
      updated_at = now(),
      updated_by = 'Super Admin (SQL #52 owner mandate)';

-- Verification (read-only): flag on, functions present.
select id, doctor_can_mark, rep_can_mark, updated_by
from public.tim_attendance_control where id = 1;

select proname from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('tim_rep_save_attendance','tim_save_attendance',
                  'tim_rep_list_attendance_sheets','tim_get_attendance',
                  'tim_get_my_attendance','tim_rep_save_student23',
                  'tim_sa_save_student23')
order by proname;

-- Bogus-actor refusals: no JWT Rep, bogus code, bogus student.
select public.tim_rep_save_attendance('Pathology','theo','B','probe52',
  '{"session_date":"2026-12-13","present":[],"absent":[]}'::jsonb)
  as rep_save_no_jwt_must_refuse;

select public.tim_save_attendance('bogus-probe-52','Pathology','theo','B',
  'probe52','{"session_date":"2026-12-13","present":[],"absent":[]}'::jsonb)
  as code_save_bogus_must_refuse;

select public.tim_get_my_attendance('00000000')
  as my_attendance_bogus_must_refuse;

-- Rep roster-data edit (JWT, gender-scoped): the code RPC
-- tim_set_roster_override is Admin/SA only, so a Rep's student-data
-- edit was a dead button. This variant: Representative JWT +
-- stored scope required (fail closed), add/del student only,
-- group must sit inside the Rep's gender range.
create or replace function public.tim_rep_set_roster_override(
  p_action text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix22_rep_actor();
  v_scope text;
  v_grp int;
  v_id uuid;
begin
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  v_scope := v_actor ->> 'scope';
  if v_scope is null then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_action is null or p_action not in ('add_student', 'del_student') then
    return jsonb_build_object('ok', false, 'error', 'unknown roster action');
  end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object'
     or length(btrim(coalesce(p_data ->> 'name', ''))) = 0 then
    return jsonb_build_object('ok', false, 'error', 'student name and group are required');
  end if;
  begin
    v_grp := (p_data ->> 'group')::int;
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'student name and group are required');
  end;
  if (v_scope = 'boys' and v_grp not between 10 and 19)
     or (v_scope = 'girls' and v_grp not between 1 and 9) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if p_action = 'add_student'
     and p_data ->> 'gender' is not null
     and p_data ->> 'gender' not in ('أنثى', 'ذكر') then
    return jsonb_build_object('ok', false, 'error', 'gender must be أنثى or ذكر');
  end if;
  insert into public.tim_roster_overrides (action, data, created_by_role)
  values (p_action, p_data, 'Representative')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'created_by_role', 'Representative');
end;
$$;
revoke all on function public.tim_rep_set_roster_override(text, jsonb) from public;
grant execute on function public.tim_rep_set_roster_override(text, jsonb) to anon, authenticated;

select public.tim_rep_set_roster_override('del_student',
  '{"name":"probe52","group":17}'::jsonb) as rep_roster_no_jwt_must_refuse;
