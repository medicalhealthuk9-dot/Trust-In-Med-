-- SQL #58 Bundle 65 results+quiz+dean. Parent runs after #57 (Bundle64).
-- Idempotent/additive. NULL-gate rule: coalesce only.
alter table public.tim_quiz_attempts add column if not exists answers jsonb;

-- Delete ALL results: Super Admin/Admin only (Rep/student/doctor/bogus refused).
create or replace function public.tim_bundle65_delete_all_results65(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code); v_deleted int; v_remaining int;
begin
  if v_actor is null or coalesce(v_actor->>'kind','') not in ('super','admin') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  delete from public.tim_student_results;
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_student_results;
  perform public.tim_fix23_audit23(v_actor,'RESULTS_DELETE_ALL','rows '||v_deleted::text);
  return jsonb_build_object('ok', v_remaining=0, 'deleted', v_deleted,
    'remaining', v_remaining, 'verified_gone', v_remaining=0);
end; $$;
grant execute on function public.tim_bundle65_delete_all_results65(text) to anon, authenticated;

-- Submit stores per-question answers (for mistakes analysis); grading unchanged.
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
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select q.* into v_quiz from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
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
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;

-- Dean report: aggregates only. SA/Admin all; Rep own gender; others refused.
-- Per-question wrong counts from OFFICIAL attempts with saved answers.
create or replace function public.tim_bundle65_dean_report65(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor->>'kind','');
  v_scope text := coalesce(v_actor->>'scope','');
begin
  if v_kind not in ('super','admin','rep') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_kind='rep' and v_scope not in ('boys','girls') then
    return jsonb_build_object('ok',false,'error','rep_scope_required'); end if;
  return jsonb_build_object('ok',true,'scope',case when v_kind='rep' then v_scope else 'all' end,
    'students_with_results',(select count(distinct r.reg_id) from public.tim_student_results r
      where v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope),
    'result_rows',(select count(*) from public.tim_student_results r
      where v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope),
    'official_attempts',(select count(*) from public.tim_quiz_attempts a where a.official
      and (v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(a.reg_id)=v_scope)),
    'attempts_with_answers',(select count(*) from public.tim_quiz_attempts a
      where a.official and a.answers is not null
      and (v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(a.reg_id)=v_scope)),
    'subjects',coalesce((select jsonb_agg(row_json order by avg_score asc nulls last) from (
      select jsonb_build_object('subject',r.subject,'exam_name',r.exam_name,'n',count(*),
        'avg',round(avg(r.score),2)) as row_json, round(avg(r.score),2) as avg_score
      from public.tim_student_results r
      where r.score is not null
        and (v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope)
      group by r.subject, r.exam_name) s),'[]'::jsonb),
    'questions',coalesce((select jsonb_agg(row_json order by wrong_pct desc) from (
      select jsonb_build_object('quiz',q.title,'subject',q.subject,
        'q',qq.q->>'q','wrong',count(*) filter (where not ok),'total',count(*)) as row_json,
        case when count(*)>0 then count(*) filter (where not ok)::numeric/count(*) else 0 end as wrong_pct
      from public.tim_quiz_attempts a
      join public.tim_quizzes q on q.id=a.quiz_id
      cross join lateral jsonb_array_elements(q.questions) with ordinality as qq(q,ord)
      cross join lateral (select case
        when coalesce(qq.q->>'type','mcq')='multi' then
          (select array_agg(x order by x) from (select distinct (e#>>'{}')::int x
             from jsonb_array_elements(coalesce(a.answers->((qq.ord-1)::int),'[]'::jsonb)) e) s)
          = (select array_agg(x order by x) from (select distinct (e#>>'{}')::int x
             from jsonb_array_elements(coalesce(qq.q->'answers','[]'::jsonb)) e) s)
        else coalesce((a.answers->>((qq.ord-1)::int))::int,-1) = (qq.q->>'answer')::int end as ok) judged
      where a.official and a.answers is not null
        and jsonb_typeof(a.answers)='array'
        and (v_kind in ('super','admin') or public.tim_fix23_student_gender_scope(a.reg_id)=v_scope)
      group by q.title, q.subject, qq.q->>'q') s),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle65_dean_report65(text) to anon, authenticated;

-- Verification bogus refusals (read-only)
select 'delete-all bogus refused' as check_name, public.tim_bundle65_delete_all_results65('bogus-dummy-code') ->> 'error' as result
union all select 'delete-all null refused', public.tim_bundle65_delete_all_results65(null) ->> 'error'
union all select 'dean bogus refused', public.tim_bundle65_dean_report65('bogus-dummy-code') ->> 'error'
union all select 'dean null refused', public.tim_bundle65_dean_report65(null) ->> 'error'
union all select 'answers column', (select count(*)::text from information_schema.columns
  where table_schema='public' and table_name='tim_quiz_attempts' and column_name='answers');
