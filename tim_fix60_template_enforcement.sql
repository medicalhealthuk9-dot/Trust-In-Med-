-- SQL #53 — Bundle 60: role-template server enforcement extended.
-- Parent runs after #52. Safe to re-run.
-- Gates: lecture upload insert (canUploadFiles by uploaded_by_role),
-- quiz publish insert (canAdd by created_by_role), quiz delete
-- (canDelete by proven actor role). Fixes canonical Student
-- canExportReports=false to match client template.
-- NULL-gate rule: coalesce(...) checks only.

create or replace function public.tim_fix60_template_gate60()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_role text; v_key text;
begin
  if tg_table_name = 'tim_lecture_files' then
    v_role := btrim(coalesce(new.uploaded_by_role, ''));
    if v_role = 'Rep' then v_role := 'Representative'; end if;
    v_key := 'canUploadFiles';
  elsif tg_table_name = 'tim_quizzes' then
    v_role := btrim(coalesce(new.created_by_role, ''));
    if v_role = 'Rep' then v_role := 'Representative'; end if;
    v_key := 'canAdd';
  else
    return new;
  end if;
  if coalesce(v_role, '') <> '' and not public.tim_fix23_template_allows23(v_role, v_key) then
    raise exception 'template_forbidden: % %', v_role, v_key;
  end if;
  return new;
end;
$$;
revoke all on function public.tim_fix60_template_gate60() from public, anon, authenticated;

drop trigger if exists tim_fix60_lecture_upload_gate on public.tim_lecture_files;
create trigger tim_fix60_lecture_upload_gate
  before insert on public.tim_lecture_files
  for each row execute function public.tim_fix60_template_gate60();

drop trigger if exists tim_fix60_quiz_publish_gate on public.tim_quizzes;
create trigger tim_fix60_quiz_publish_gate
  before insert on public.tim_quizzes
  for each row execute function public.tim_fix60_template_gate60();

-- Quiz delete: template canDelete for the proven actor.
create or replace function public.tim_delete_quiz(p_code text, p_quiz_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb; q record; v_attempts int; v_remaining int; v_role text;
begin
  select * into q from public.tim_quizzes where id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if not public.tim_fix23_quiz_manage_ok23(v_actor, q, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_role := coalesce(v_actor ->> 'role', '');
  if coalesce(v_role, '') <> '' and not public.tim_fix23_template_allows23(v_role, 'canDelete') then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  select count(*) into v_attempts from public.tim_quiz_attempts a where a.quiz_id = p_quiz_id;
  delete from public.tim_quizzes where id = p_quiz_id;
  select count(*) into v_remaining from public.tim_quizzes where id = p_quiz_id;
  return jsonb_build_object('ok', v_remaining = 0, 'verified_gone', v_remaining = 0, 'attempts_deleted', v_attempts);
end;
$$;
grant execute on function public.tim_delete_quiz(text, uuid) to anon, authenticated;

-- Canonical alignment: Student canExportReports false (client template).
update public.tim_role_permissions
   set perms = jsonb_set(perms, '{canExportReports}', 'false'::jsonb)
 where role = 'Student';

-- Verification: triggers present, bogus refusals, template values.
select tgname from pg_trigger
 where tgname in ('tim_fix60_lecture_upload_gate','tim_fix60_quiz_publish_gate')
 order by tgname;
select public.tim_fix23_template_allows23('Bogus','canUploadFiles') as bogus_upload_must_false,
       public.tim_fix23_template_allows23('Student','canUploadFiles') as student_upload_must_false,
       public.tim_fix23_template_allows23('Student','canExportReports') as student_export_must_false,
       public.tim_fix23_template_allows23('Super Admin','canDelete') as super_delete_must_true;
select public.tim_delete_quiz('bogus-probe-60', gen_random_uuid()) as quiz_delete_bogus_must_refuse;
