-- =====================================================================
-- TRUST IN MED — Fix 24 Batch 1 residual repairs. SQL #39.
-- Parent runs AFTER #34-#38 in order. Idempotent.
--  4) Quiz answer key: read-scope Rep gets stripped questions.
--  5) Anon scope oracle revoked again (net ACL); reg-id owner status
--     RPC (free|taken|unknown, never owner email, normalized).
--  8) Doctor roster scoped to assigned groups; subject-only = none.
-- =====================================================================

-- 4) Created-quiz list: full questions (answer+explain) ONLY for
--    manage-ok (creator/Admin/SA); read-scope Rep gets {q,choices}.
create or replace function public.tim_list_created_quizzes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_items jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' = 'doctor-shared' then
    return jsonb_build_object('ok', false, 'error',
      case when v_actor is not null then 'doctor_identity_required'
           else 'forbidden' end);
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', q.id, 'title', q.title, 'subject', q.subject,
               'lecture_title', q.lecture_title,
               'scope_kind', q.scope_kind, 'scope_value', q.scope_value,
               'created_by', q.created_by, 'created_by_role', q.created_by_role,
               'created_at', q.created_at, 'version', coalesce(q.version, 1),
               'questions', case
                 when public.tim_fix23_quiz_manage_ok23(v_actor, q, false)
                   then q.questions
                 else coalesce((
                   select jsonb_agg(jsonb_build_object(
                            'q', qq ->> 'q', 'choices', qq -> 'choices')
                            order by ord)
                     from jsonb_array_elements(q.questions)
                          with ordinality as t(qq, ord)), '[]'::jsonb)
               end,
               'attempts', (select count(*) from public.tim_quiz_attempts a where a.quiz_id = q.id),
               'students', (select count(distinct a.reg_id) from public.tim_quiz_attempts a where a.quiz_id = q.id),
               'mine', public.tim_fix23_quiz_manage_ok23(v_actor, q, false)
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where v_actor ->> 'kind' in ('super', 'admin')
          or public.tim_fix23_quiz_manage_ok23(v_actor, q, true)
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_created_quizzes(text) to anon, authenticated;

-- 5a) Oracle helpers: net ACL closed (SQL #36 re-granted one).
revoke execute on function public.tim_ann_my_scopes(text)
  from public, anon, authenticated;
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'tim_fix23_quiz_manage_ok23'
  loop
    execute 'revoke execute on function ' || r.sig || ' from public, anon, authenticated';
  end loop;
end $$;

-- 5b) Reg-id owner status: only free|taken|unknown, normalized
--     (spaces/dashes stripped, leading zeros folded), no email leak.
create or replace function public.tim_reg_id_owner_status(
  p_reg_id text, p_email text default '')
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_norm text := regexp_replace(coalesce(p_reg_id, ''), '[\s\-]', '', 'g');
  v_nozero text;
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_taken boolean;
begin
  if v_norm = '' then
    return jsonb_build_object('status', 'unknown');
  end if;
  v_nozero := ltrim(v_norm, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  select exists (
    select 1 from public.tim_google_users g
     where regexp_replace(coalesce(g.linked_student_id, ''), '[\s\-]', '', 'g')
             in (v_norm, v_nozero)
       and lower(btrim(coalesce(g.email, ''))) <> v_email
  ) into v_taken;
  if v_taken then
    return jsonb_build_object('status', 'taken');
  end if;
  return jsonb_build_object('status', 'free');
end;
$$;
grant execute on function public.tim_reg_id_owner_status(text, text)
  to anon, authenticated;

-- 8) Roster: bound doctor gets assigned groups only (prac list or
--    theo list); no assigned groups = forbidden, never 'all'.
create or replace function public.tim_list_students_roster(
  p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_rep jsonb;
  v_scope text;
  v_doc jsonb;
  v_rows jsonb;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is not null then
    v_scope := coalesce(v_rep ->> 'scope', '');
    if v_scope = '' then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
  else
    if p_code is not null and btrim(p_code) <> '' then
      v_role := public.tim_validate_code(btrim(p_code));
    end if;
    if coalesce(v_role, '') in ('Super Admin', 'Admin') then
      v_scope := 'all';
    elsif p_code is not null
          and public.tim_fix23_doctor_identity(btrim(p_code)) is not null then
      v_doc := public.tim_fix23_doctor_ann_scopes(btrim(p_code));
      if coalesce(jsonb_array_length(v_doc -> 'prac'), 0) = 0
         and coalesce(jsonb_array_length(v_doc -> 'theo'), 0) = 0 then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_not_assigned');
      end if;
      v_scope := 'doctor';
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  select coalesce(jsonb_agg(row_json order by reg_id), '[]'::jsonb)
    into v_rows
    from (
      select jsonb_build_object(
               'reg_id', s.reg_id, 'name', s.name,
               'group_name', s.group_name, 'theo_group', s.theo_group,
               'prac_group', s.prac_group, 'batch', s.batch,
               'gender', s.gender, 'active', s.active
             ) as row_json, s.reg_id as reg_id
        from public.tim_students s
       where v_scope = 'all'
          or (v_scope in ('boys', 'girls')
              and public.tim_fix23_student_gender_scope(s.reg_id) = v_scope)
          or (v_scope = 'doctor' and (
               coalesce(public.tim_fix23_prac_int(s.prac_group),
                        public.tim_fix23_prac_int(s.group_name))
                 in (select (x)::int from jsonb_array_elements_text(v_doc -> 'prac') x)
               or public.tim_fix23_gender_theo(s.gender)
                 in (select x from jsonb_array_elements_text(v_doc -> 'theo') x)
             ))
       order by s.reg_id
       limit 5000
    ) t;
  return jsonb_build_object('ok', true, 'scope', v_scope,
                            'count', jsonb_array_length(v_rows),
                            'rows', v_rows);
end;
$$;
grant execute on function public.tim_list_students_roster(text)
  to anon, authenticated;

-- Verification (parent reads results):
select public.tim_reg_id_owner_status('', '') as empty_expect_unknown,
       public.tim_list_students_roster('bogus-code-fix24') as roster_bogus_expect_forbidden;
select proname, has_function_privilege('anon', oid, 'execute') as anon_can_execute
  from pg_proc
 where pronamespace = 'public'::regnamespace
   and proname in ('tim_ann_my_scopes', 'tim_fix23_quiz_manage_ok23');
