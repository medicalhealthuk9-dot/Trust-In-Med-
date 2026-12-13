-- SQL #80 Bundle96 cells28-30. Parent runs after #79 (Bundle95). Idempotent.
-- Cell28: quiz list/submit Student scope = #41 consistency (contradictory or
-- group-less roster row gets NO prac/theo/mixed scope, fail closed) + batch
-- filter (quiz batch_id73 vs student batch_id72; NULL = Batch 11 both sides).
-- Cells29-30: doctor job-number uniqueness for Admin/Super Admin saves:
-- advisory-lock race closure on EVERY write path, Arabic-Indic digit fold,
-- canonical storage, unique index when existing data is clean (honest notice
-- + verification count when duplicates must be resolved first), Admin/SA
-- pre-check RPC. Inactive doctor numbers still block reuse (unchanged rule).
alter table public.tim_quizzes add column if not exists batch_id73 uuid;
alter table public.tim_students add column if not exists batch_id72 uuid;
alter table public.tim_quiz_attempts add column if not exists answers jsonb;

-- ---- Cell 28: consistent student scope ---------------------------------
create or replace function public.tim_fix12_student_scope(p_reg_id text)
returns table (prac text, theo text)
language plpgsql security definer set search_path = public as $$
declare v_student record; v_prac int; v_count int; v_gender text;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_count <> 1 then return; end if; -- unknown/duplicate reg: no aliasing
  -- #41 consistency is the single source of truth: contradictory or
  -- group-less rows are closed (blank prac/theo = only same-batch
  -- 'all' quizzes, never another group's prac/theo/mixed quiz).
  v_gender := public.tim_fix23_student_gender_scope(btrim(p_reg_id));
  if coalesce(v_gender,'') not in ('boys','girls') then
    return query select null::text, ''::text; return;
  end if;
  select s.prac_group, s.group_name into v_student
    from public.tim_students s where s.reg_id = btrim(p_reg_id) limit 1;
  v_prac := coalesce(public.tim_fix23_prac_int(v_student.prac_group),
                     public.tim_fix23_prac_int(v_student.group_name));
  return query select v_prac::text,
                      case when v_gender = 'girls' then 'A' else 'B' end;
end; $$;
revoke execute on function public.tim_fix12_student_scope(text)
  from public, anon, authenticated;

create or replace function public.tim_bundle96_default_batch96()
returns uuid language sql security definer set search_path = public as $$
  select b.id from public.tim_batches72 b
    join public.tim_colleges72 c on c.id = b.college_id
   where c.name = 'كلية الطب البشري' and b.name = 'الدفعة 11' limit 1
$$;
revoke execute on function public.tim_bundle96_default_batch96()
  from public, anon, authenticated;

create or replace function public.tim_bundle96_student_batch96(p_reg_id text)
returns uuid language sql security definer set search_path = public as $$
  select coalesce(
    (select s.batch_id72 from public.tim_students s
      where s.reg_id = btrim(coalesce(p_reg_id,'')) limit 1),
    public.tim_bundle96_default_batch96())
$$;
revoke execute on function public.tim_bundle96_student_batch96(text)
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
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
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
       where coalesce(q.batch_id73, public.tim_bundle96_default_batch96())
             is not distinct from public.tim_bundle96_student_batch96(p_reg_id)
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


grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;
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
  if coalesce(v_quiz.batch_id73, public.tim_bundle96_default_batch96())
       is distinct from public.tim_bundle96_student_batch96(p_reg_id) then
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

grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;

-- Own scores, same batch boundary (other-batch quiz scores never surface).
create or replace function public.tim_my_quiz_scores(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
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
        join public.tim_quizzes q on q.id = a.quiz_id
       where a.reg_id = btrim(p_reg_id)
         and coalesce(q.batch_id73, public.tim_bundle96_default_batch96())
             is not distinct from public.tim_bundle96_student_batch96(p_reg_id)
       group by a.quiz_id
    ) s;
  return v_items;
end; $$;
grant execute on function public.tim_my_quiz_scores(text, text) to anon, authenticated;

-- ---- Cells 29-30: job-number uniqueness --------------------------------
create or replace function public.tim_bundle96_norm_job96(p_job text)
returns text language sql immutable as $$
  select nullif(regexp_replace(
    translate(btrim(coalesce(p_job,'')),
              '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'),
    '[\s-]', '', 'g'), '')
$$;
revoke execute on function public.tim_bundle96_norm_job96(text)
  from public, anon, authenticated;

-- Guard on every write path: canonicalise, serialise same-number writers
-- (closes the check-then-insert race even before the index exists), refuse
-- duplicates whole. Inactive rows included: their numbers stay reserved.
create or replace function public.tim_fix23_job_unique_guard23()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_norm text := public.tim_bundle96_norm_job96(new.job_number);
begin
  new.job_number := v_norm;
  if v_norm is not null then
    perform pg_advisory_xact_lock(hashtext('tim-job96:' || v_norm));
    if exists (select 1 from public.tim_google_users g
                where lower(g.email) <> lower(new.email)
                  and public.tim_bundle96_norm_job96(g.job_number) = v_norm) then
      raise exception 'duplicate_job_number' using errcode = 'unique_violation';
    end if;
  end if;
  return new;
end; $$;
drop trigger if exists tim_fix23_job_unique23 on public.tim_google_users;
create trigger tim_fix23_job_unique23
  before insert or update of job_number, email
  on public.tim_google_users
  for each row execute function public.tim_fix23_job_unique_guard23();

-- Unique index when data allows; duplicates are surfaced, never swallowed.
do $$
declare v_dup int;
begin
  select count(*) into v_dup from (
    select public.tim_bundle96_norm_job96(job_number) j
      from public.tim_google_users
     where public.tim_bundle96_norm_job96(job_number) is not null
     group by 1 having count(*) > 1) d;
  if v_dup = 0 then
    create unique index if not exists tim_bundle96_job_uidx96
      on public.tim_google_users (public.tim_bundle96_norm_job96(job_number))
      where public.tim_bundle96_norm_job96(job_number) is not null;
  else
    raise notice 'bundle96: % duplicate job-number group(s) must be resolved by Super Admin before tim_bundle96_job_uidx96 can be created; trigger guard + advisory lock still refuse new duplicates', v_dup;
  end if;
end $$;

-- Admin/Super Admin pre-check (cells 29/30): taken? + data health.
create or replace function public.tim_bundle96_job_check96(
  p_code text, p_job text, p_exclude_email text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
        v_norm text := public.tim_bundle96_norm_job96(p_job);
begin
  if v_actor is null or coalesce(v_actor->>'kind','') not in ('super','admin') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  return jsonb_build_object('ok',true,'normalized',coalesce(v_norm,''),
    'taken', v_norm is not null and exists (
      select 1 from public.tim_google_users g
       where public.tim_bundle96_norm_job96(g.job_number) = v_norm
         and lower(g.email) <> lower(btrim(coalesce(p_exclude_email,'')))),
    'duplicate_groups', (select count(*) from (
      select public.tim_bundle96_norm_job96(job_number) j
        from public.tim_google_users
       where public.tim_bundle96_norm_job96(job_number) is not null
       group by 1 having count(*) > 1) d),
    'index_present', exists (select 1 from pg_indexes
      where schemaname='public' and indexname='tim_bundle96_job_uidx96'));
end; $$;
grant execute on function public.tim_bundle96_job_check96(text,text,text)
  to anon, authenticated;

-- Verification (read-only): bogus refusals + honest data health.
select 'job-check bogus' as check_name,
       public.tim_bundle96_job_check96('bogus-dummy','1024','')->>'error' as result
union all select 'job-check null',
       public.tim_bundle96_job_check96(null,null,null)->>'error'
union all select 'quiz-list bogus',
       public.tim_list_quizzes('00000000','bogus-dummy')->>'error'
union all select 'quiz-submit bogus',
       public.tim_submit_quiz('00000000','bogus-dummy',
         '00000000-0000-0000-0000-000000000000','[]'::jsonb)->>'error'
union all select 'scores bogus',
       public.tim_my_quiz_scores('00000000','bogus-dummy')->>'error'
union all select 'duplicate job groups (expect 0)',
       (select count(*)::text from (
          select public.tim_bundle96_norm_job96(job_number) j
            from public.tim_google_users
           where public.tim_bundle96_norm_job96(job_number) is not null
           group by 1 having count(*) > 1) d)
union all select 'job unique index present (expect 1)',
       (select count(*)::text from pg_indexes
         where schemaname='public' and indexname='tim_bundle96_job_uidx96')
union all select 'scope closed rows (data finding for SA)',
       (select count(*)::text from public.tim_students s
         where public.tim_fix23_student_gender_scope(s.reg_id) = '');
