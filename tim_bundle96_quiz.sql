-- =====================================================================
-- TRUST IN MED — Bundle 96 cells 25-27. SQL #80 (quiz part; parent
-- runs with the other Bundle 96 sections). Idempotent/additive.
-- Cell 25 Users delete Admin + cell 26 CSV export Rep are client
-- guards over existing server ceilings (tim_delete_user_atomic23
-- Admin/Rep = Student+Representative only; list RPCs scope the Rep)
-- — no server widening here. Cell 27 quiz list/take Student:
--   * #41 consistency in tim_fix12_student_scope: a contradictory
--     or group-less roster row (boy in prac 1, no prac, theo/gender
--     disagreeing) is closed for scoped quizzes — batch-wide only,
--     exactly as Rep messaging/users already treat that row.
--   * Batch filter: list/submit/scores only see quizzes of the
--     student's own batch (tim_students.batch_id72 vs
--     tim_quizzes.batch_id73); NULL on either side = seeded
--     Batch 11 default, so legacy rows keep working and a second
--     batch/college never leaks into Batch 11 (or vice versa).
-- Answers stay withheld in list; submit grading/official/practice
-- and stored answers are the Bundle 62/65 bodies unchanged.
-- =====================================================================
alter table public.tim_quizzes add column if not exists batch_id73 uuid;
alter table public.tim_students add column if not exists batch_id72 uuid;
alter table public.tim_quiz_attempts add column if not exists answers jsonb;
create index if not exists tim_quiz_batch73_idx on public.tim_quizzes(batch_id73);

-- Seeded default batch (Batch 11): NULL batch means this batch.
create or replace function public.tim_bundle96_default_batch96()
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select b.id into v_id from public.tim_batches72 b
    join public.tim_colleges72 c on c.id = b.college_id
   where c.name = 'كلية الطب البشري' and b.name = 'الدفعة 11' limit 1;
  if v_id is null then
    select b.id into v_id from public.tim_batches72 b order by b.created_at limit 1;
  end if;
  return v_id;
end; $$;
revoke execute on function public.tim_bundle96_default_batch96()
  from public, anon, authenticated;

-- Student scope with #41 consistency (cell 27). Duplicate/unknown
-- reg_id returns no row (callers: student_not_found, fail closed);
-- a known but contradictory/group-less row returns (null, '') so
-- only scope_kind='all' quizzes match in list/submit.
create or replace function public.tim_fix12_student_scope(p_reg_id text)
returns table (prac text, theo text)
language plpgsql security definer set search_path = public as $$
declare
  v_count int;
  v_gender_scope text;
  v_prac int;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_count <> 1 then return; end if;
  v_gender_scope := public.tim_fix23_student_gender_scope(btrim(p_reg_id));
  if coalesce(v_gender_scope, '') = '' then
    return query select null::text, ''::text;
    return;
  end if;
  select coalesce(public.tim_fix23_prac_int(s.prac_group),
                  public.tim_fix23_prac_int(s.group_name))
    into v_prac
    from public.tim_students s where s.reg_id = btrim(p_reg_id) limit 1;
  return query select v_prac::text,
                      case when v_gender_scope = 'girls' then 'A' else 'B' end;
end; $$;
revoke execute on function public.tim_fix12_student_scope(text)
  from public, anon, authenticated;

create or replace function public.tim_list_quizzes(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_items jsonb;
  v_batch uuid;
  v_def uuid := public.tim_bundle96_default_batch96();
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select s.batch_id72 into v_batch from public.tim_students s where s.reg_id = btrim(p_reg_id) limit 1;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', q.id, 'title', q.title, 'subject', q.subject,
               'lecture_title', q.lecture_title,
               'scope_kind', q.scope_kind,
               'scope_value', public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value),
               'created_by', q.created_by, 'created_at', q.created_at,
               'version', coalesce(q.version, 1),
               'questions', (
                 select coalesce(jsonb_agg(jsonb_build_object('type', coalesce(qq ->> 'type', 'mcq'), 'q', qq ->> 'q', 'choices', qq -> 'choices') order by ord), '[]'::jsonb)
                   from jsonb_array_elements(q.questions) with ordinality as t(qq, ord)
               )
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where coalesce(q.batch_id73, v_def) = coalesce(v_batch, v_def)
         and (q.scope_kind = 'all'
          or (q.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (
                    string_to_array(public.tim_fix23_canon_scope23('prac', q.scope_value), ',')))
          or (q.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('theo', q.scope_value), ',')))
          or (q.scope_kind = 'mixed'
              and (('p' || coalesce(v_scope.prac, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('mixed', q.scope_value), ','))
                or ('t' || upper(coalesce(v_scope.theo, ''))) = any (
                    string_to_array(public.tim_fix23_canon_scope23('mixed', q.scope_value), ',')))))
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;

create or replace function public.tim_submit_quiz(
  p_reg_id text, p_code text, p_quiz_id uuid, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_quiz record;
  v_total int := 0;
  v_score int := 0;
  v_fb jsonb := '[]'::jsonb;
  v_i int := 0;
  v_q jsonb;
  v_given int;
  v_correct int;
  v_official boolean;
  v_off_score int;
  v_off_total int;
  v_attempts int;
  v_batch uuid;
  v_def uuid := public.tim_bundle96_default_batch96();
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select q.* into v_quiz from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  select s.batch_id72 into v_batch from public.tim_students s where s.reg_id = btrim(p_reg_id) limit 1;
  if coalesce(v_quiz.batch_id73, v_def) is distinct from coalesce(v_batch, v_def) then
    return jsonb_build_object('ok', false, 'error', 'quiz_not_in_scope');
  end if;
  if not (v_quiz.scope_kind = 'all'
          or (v_quiz.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (
                    string_to_array(public.tim_fix23_canon_scope23('prac', v_quiz.scope_value), ',')))
          or (v_quiz.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('theo', v_quiz.scope_value), ',')))
          or (v_quiz.scope_kind = 'mixed'
              and (('p' || coalesce(v_scope.prac, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('mixed', v_quiz.scope_value), ','))
                or ('t' || upper(coalesce(v_scope.theo, ''))) = any (
                    string_to_array(public.tim_fix23_canon_scope23('mixed', v_quiz.scope_value), ','))))) then
    return jsonb_build_object('ok', false, 'error', 'quiz_not_in_scope');
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'answers_required');
  end if;
  v_total := jsonb_array_length(v_quiz.questions);
  if jsonb_array_length(p_answers) <> v_total then
    return jsonb_build_object('ok', false, 'error', 'answers_incomplete');
  end if;
  for v_q in select * from jsonb_array_elements(v_quiz.questions) loop
    if coalesce(v_q ->> 'type', 'mcq') = 'multi' then
      if jsonb_typeof(p_answers -> v_i) <> 'array'
         or jsonb_array_length(p_answers -> v_i) < 1
         or exists (select 1 from jsonb_array_elements(p_answers -> v_i) a
                     where (a #>> '{}') !~ '^[0-3]$') then
        return jsonb_build_object('ok', false, 'error', 'answers_incomplete');
      end if;
      declare v_ok boolean;
      begin
        select (select array_agg(x order by x) from (
                  select distinct (a #>> '{}')::int x
                    from jsonb_array_elements(p_answers -> v_i) a) s)
             = (select array_agg(x order by x) from (
                  select distinct (a #>> '{}')::int x
                    from jsonb_array_elements(v_q -> 'answers') a) s)
          into v_ok;
        if coalesce(v_ok, false) then v_score := v_score + 1; end if;
        v_fb := v_fb || jsonb_build_object('correct', coalesce(v_ok, false),
          'explain', coalesce(v_q ->> 'explain', ''), 'answer', v_q -> 'answers');
      end;
    else
      begin v_given := (p_answers ->> v_i)::int;
      exception when others then v_given := -1; end;
      if v_given < 0 or v_given > 3 then
        return jsonb_build_object('ok', false, 'error', 'answers_incomplete');
      end if;
      v_correct := (v_q ->> 'answer')::int;
      if v_given = v_correct then v_score := v_score + 1; end if;
      v_fb := v_fb || jsonb_build_object('correct', v_given = v_correct,
        'explain', coalesce(v_q ->> 'explain', ''), 'answer', v_correct);
    end if;
    v_i := v_i + 1;
  end loop;
  -- Official = first scored attempt only (cell 56), serialised so
  -- two simultaneous submits cannot both become official.
  perform pg_advisory_xact_lock(hashtext(btrim(p_reg_id) || ':' || p_quiz_id::text));
  v_official := not exists (select 1 from public.tim_quiz_attempts a
                             where a.reg_id = btrim(p_reg_id)
                               and a.quiz_id = p_quiz_id and a.official);
  insert into public.tim_quiz_attempts
    (reg_id, quiz_id, score, total, official, quiz_version, answers)
  values (btrim(p_reg_id), p_quiz_id, v_score, v_total, v_official,
          coalesce(v_quiz.version, 1), p_answers);
  select a.score, a.total into v_off_score, v_off_total
    from public.tim_quiz_attempts a
   where a.reg_id = btrim(p_reg_id) and a.quiz_id = p_quiz_id and a.official
   limit 1;
  select count(*) into v_attempts from public.tim_quiz_attempts a
   where a.reg_id = btrim(p_reg_id) and a.quiz_id = p_quiz_id;
  return jsonb_build_object('ok', true, 'score', v_score, 'total', v_total,
    'official', v_official, 'practice', not v_official,
    'official_score', v_off_score, 'official_total', v_off_total,
    'attempts', v_attempts, 'feedback', v_fb);
end;
$$;

-- Own scores, same batch filter (other-batch quiz titles/scores
-- never surface; attempts of a since-deleted quiz are preserved).
create or replace function public.tim_my_quiz_scores(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_items jsonb;
  v_batch uuid;
  v_def uuid := public.tim_bundle96_default_batch96();
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.batch_id72 into v_batch from public.tim_students s
   where s.reg_id = btrim(p_reg_id) limit 1;
  select coalesce(jsonb_agg(row_json order by quiz_id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'quiz_id', a.quiz_id,
               'best', max(a.score) filter (where a.official),
               'official_score', max(a.score) filter (where a.official),
               'official_total', max(a.total) filter (where a.official),
               'practice_best', max(a.score) filter (where not a.official),
               'total', max(a.total) filter (where a.official),
               'attempts', count(*)) as row_json,
             a.quiz_id as quiz_id
        from public.tim_quiz_attempts a
        left join public.tim_quizzes q on q.id = a.quiz_id
       where a.reg_id = btrim(p_reg_id)
         and (q.id is null
              or coalesce(q.batch_id73, v_def) = coalesce(v_batch, v_def))
       group by a.quiz_id
    ) s;
  return v_items;
end; $$;
grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;
grant execute on function public.tim_my_quiz_scores(text, text) to anon, authenticated;

-- Verification (read-only): bogus proof fails closed everywhere;
-- consistency-closed row count is a data finding for SA, not a fail.
select 'list bogus' as check_name,
       public.tim_list_quizzes('00000000', 'bogus-dummy') ->> 'error' as result
union all select 'submit bogus',
       public.tim_submit_quiz('00000000', 'bogus-dummy',
         '00000000-0000-0000-0000-000000000000'::uuid, '[]'::jsonb) ->> 'error'
union all select 'scores bogus',
       public.tim_my_quiz_scores('00000000', 'bogus-dummy') ->> 'error'
union all select 'scope empty closed',
       (select count(*)::text from public.tim_fix12_student_scope(''))
union all select 'rows closed by consistency',
       (select count(*)::text from public.tim_students s
         where public.tim_fix23_student_gender_scope(s.reg_id) = '')
union all select 'quiz batch col',
       (select count(*)::text from information_schema.columns
         where table_schema = 'public' and table_name = 'tim_quizzes'
           and column_name = 'batch_id73');
