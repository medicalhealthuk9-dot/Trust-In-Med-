-- =====================================================================
-- TRUST IN MED — Bundle 62 learning (SQL #55). Parent runs AFTER #54.
-- Idempotent/additive. Mixed prac+theo quiz scope ('mixed', tokens
-- p5,tB), mixed question types (mcq/tf/multi exact-set grading),
-- question bank reuse (staff-scoped). NULL-gate rule: coalesce only.
-- =====================================================================
alter table public.tim_quizzes drop constraint if exists tim_quizzes_scope_kind_check;
alter table public.tim_quizzes add constraint tim_quizzes_scope_kind_check
  check (scope_kind in ('prac', 'theo', 'all', 'mixed'));
create table if not exists public.tim_question_bank (
  id uuid primary key default gen_random_uuid(),
  subject text not null,
  question jsonb not null,
  created_by text not null default '',
  created_by_role text not null default '',
  created_by_email text,
  created_at timestamptz not null default now()
);
alter table public.tim_question_bank enable row level security;
-- No policies: RPC-only.

create or replace function public.tim_fix23_canon_scope23(
  p_kind text, p_value text)
returns text
language plpgsql immutable
as $$
declare
  v_kind text := lower(btrim(coalesce(p_kind, '')));
  v_tok text;
  v_n int;
  v_out text[] := '{}';
begin
  if v_kind = 'all' then return ''; end if;
  if v_kind = 'mixed' then
    if btrim(coalesce(p_value, '')) = '' then return null; end if;
    declare v_prac int[] := '{}'; v_theo text[] := '{}';
    begin
      foreach v_tok in array string_to_array(p_value, ',') loop
        v_tok := lower(btrim(v_tok));
        if v_tok ~ '^p[0-9]{1,2}$' then
          v_n := substring(v_tok from 2)::int;
          if v_n < 1 or v_n > 19 then return null; end if;
          if not (v_prac @> array[v_n]) then v_prac := v_prac || v_n; end if;
        elsif v_tok ~ '^t[ab]$' then
          if not (v_theo @> array[upper(substring(v_tok from 2))]) then
            v_theo := v_theo || upper(substring(v_tok from 2)); end if;
        else return null; end if;
      end loop;
      select coalesce(array_agg('p' || x order by x), '{}') into v_out from unnest(v_prac) x;
      select v_out || coalesce(array_agg('t' || x order by x), '{}') into v_out from unnest(v_theo) x;
      if array_length(v_out, 1) is null then return null; end if;
      return array_to_string(v_out, ',');
    end;
  end if;
  if v_kind not in ('prac', 'theo') then return null; end if;
  if btrim(coalesce(p_value, '')) = '' then return null; end if;
  foreach v_tok in array string_to_array(p_value, ',') loop
    v_tok := btrim(v_tok);
    if v_kind = 'prac' then
      if v_tok !~ '^[0-9]{1,2}$' then return null; end if;
      v_n := v_tok::int;
      if v_n < 1 or v_n > 19 then return null; end if;
      if not (v_out @> array[v_n::text]) then v_out := v_out || v_n::text; end if;
    else
      v_tok := upper(v_tok);
      if v_tok not in ('A', 'B') then return null; end if;
      if not (v_out @> array[v_tok]) then v_out := v_out || v_tok; end if;
    end if;
  end loop;
  if array_length(v_out, 1) is null then return null; end if;
  return array_to_string(v_out, ',');
end;
$$;

create or replace function public.tim_fix23_quiz_scope_in_rep23(
  p_kind text, p_value text, p_rep_scope text)
returns boolean
language plpgsql immutable
as $$
declare
  v_canon text := public.tim_fix23_canon_scope23(p_kind, p_value);
  v_tok text;
begin
  if p_rep_scope not in ('boys', 'girls') then return false; end if;
  if lower(btrim(coalesce(p_kind, ''))) = 'all' then return false; end if;
  if v_canon is null then return false; end if;
  foreach v_tok in array string_to_array(v_canon, ',') loop
    if lower(btrim(p_kind)) = 'mixed' then
      if left(v_tok, 1) = 't' then
        if p_rep_scope = 'girls' and v_tok <> 'tA' then return false; end if;
        if p_rep_scope = 'boys' and v_tok <> 'tB' then return false; end if;
      else
        if p_rep_scope = 'girls' and substring(v_tok from 2)::int not between 1 and 9 then return false; end if;
        if p_rep_scope = 'boys' and substring(v_tok from 2)::int not between 10 and 19 then return false; end if;
      end if;
    elsif lower(btrim(p_kind)) = 'theo' then
      if p_rep_scope = 'girls' and v_tok <> 'A' then return false; end if;
      if p_rep_scope = 'boys' and v_tok <> 'B' then return false; end if;
    else
      if p_rep_scope = 'girls' and v_tok::int not between 1 and 9 then return false; end if;
      if p_rep_scope = 'boys' and v_tok::int not between 10 and 19 then return false; end if;
    end if;
  end loop;
  return true;
end;
$$;

create or replace function public.tim_fix23_doctor_quiz_error23(
  p_actor jsonb, p_subject text, p_kind text, p_canon_value text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(coalesce(p_actor ->> 'email', ''));
  v_name text := btrim(coalesce(p_actor ->> 'name', ''));
  g record;
  v_count int;
  v_subjects text[] := '{}';
  v_tok text;
  v_assigned text[];
begin
  if p_kind = 'all' then return 'scope_not_assigned'; end if;
  -- Resolve the doctor's cloud row: by proven email, else by name
  -- ONLY when exactly one active Doctor row carries that name.
  if v_email <> '' then
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where lower(u.email) = v_email and u.role = 'Doctor'
       and u.active is distinct from false
     limit 1;
  end if;
  if not found then
    select count(*) into v_count from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name);
    if v_count <> 1 then return 'doctor_assignment_required'; end if;
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name)
     limit 1;
  end if;
  -- Assigned subjects: google row subject + §67 account subjects.
  if btrim(coalesce(g.subject, '')) <> '' then
    v_subjects := v_subjects || btrim(g.subject);
  end if;
  select v_subjects || coalesce(array(
           select btrim(t.x) from public.tim_doctor_accounts a,
                  jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) t(x)
            where lower(btrim(a.name)) = lower(v_name)
              and a.active is distinct from false
              and btrim(t.x) <> ''), '{}')
    into v_subjects;
  if array_length(v_subjects, 1) is null then
    return 'doctor_subject_not_assigned';
  end if;
  if not (v_subjects @> array[btrim(p_subject)]) then
    return 'doctor_subject_not_allowed';
  end if;
  -- Assigned groups for THIS kind; doctor_type restricts the kind.
  if p_kind = 'mixed' then
    -- Every mixed token must be assigned; a prac doctor cannot add
    -- theo tokens and vice versa (fail closed).
    declare v_prac_a text[]; v_theo_a text[];
    begin
      select coalesce(array_agg(distinct public.tim_fix23_prac_int(t.x)::text), '{}')
        into v_prac_a
        from unnest(string_to_array(coalesce(g.prac_group, ''), ',')) t(x)
       where public.tim_fix23_prac_int(t.x) is not null;
      select coalesce(array_agg(distinct upper(btrim(t.x))), '{}')
        into v_theo_a
        from unnest(string_to_array(coalesce(g.theo_groups, ''), ',')) t(x)
       where upper(btrim(t.x)) in ('A', 'B');
      foreach v_tok in array string_to_array(p_canon_value, ',') loop
        if left(v_tok, 1) = 'p' then
          if coalesce(g.doctor_type, '') = 'theo' then return 'scope_not_assigned'; end if;
          if not (v_prac_a @> array[substring(v_tok from 2)]) then return 'scope_not_assigned'; end if;
        else
          if coalesce(g.doctor_type, '') = 'prac' then return 'scope_not_assigned'; end if;
          if not (v_theo_a @> array[substring(v_tok from 2)]) then return 'scope_not_assigned'; end if;
        end if;
      end loop;
      return '';
    end;
  elsif p_kind = 'prac' then
    if coalesce(g.doctor_type, '') = 'theo' then return 'scope_not_assigned'; end if;
    select coalesce(array_agg(distinct public.tim_fix23_prac_int(t.x)::text), '{}')
      into v_assigned
      from unnest(string_to_array(coalesce(g.prac_group, ''), ',')) t(x)
     where public.tim_fix23_prac_int(t.x) is not null;
  else
    if coalesce(g.doctor_type, '') = 'prac' then return 'scope_not_assigned'; end if;
    select coalesce(array_agg(distinct upper(btrim(t.x))), '{}')
      into v_assigned
      from unnest(string_to_array(coalesce(g.theo_groups, ''), ',')) t(x)
     where upper(btrim(t.x)) in ('A', 'B');
  end if;
  if array_length(v_assigned, 1) is null then
    return 'scope_not_assigned';
  end if;
  foreach v_tok in array string_to_array(p_canon_value, ',') loop
    if not (v_assigned @> array[v_tok]) then
      return 'scope_not_assigned';
    end if;
  end loop;
  return '';
end;
$$;

create or replace function public.tim_fix12_quiz_error(p_quiz jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_q jsonb;
  v_c jsonb;
  v_choices text[];
begin
  if p_quiz is null or jsonb_typeof(p_quiz) <> 'object' then return 'quiz_required'; end if;
  if p_quiz ->> 'title' is null or btrim(p_quiz ->> 'title') = '' or length(btrim(p_quiz ->> 'title')) > 120 then return 'title_required'; end if;
  if p_quiz ->> 'subject' is null or btrim(p_quiz ->> 'subject') = '' or length(btrim(p_quiz ->> 'subject')) > 80 then return 'subject_required'; end if;
  if p_quiz ->> 'scope_kind' is null or (p_quiz ->> 'scope_kind') not in ('prac', 'theo', 'all', 'mixed') then return 'scope_required'; end if;
  if public.tim_fix23_canon_scope23(p_quiz ->> 'scope_kind', p_quiz ->> 'scope_value') is null then
    return 'scope_value_required';
  end if;
  if p_quiz -> 'questions' is null or jsonb_typeof(p_quiz -> 'questions') <> 'array' then return 'questions_required'; end if;
  if jsonb_array_length(p_quiz -> 'questions') < 1 or jsonb_array_length(p_quiz -> 'questions') > 10 then return 'questions_1_to_10'; end if;
  for v_q in select * from jsonb_array_elements(p_quiz -> 'questions') loop
    if v_q ->> 'q' is null or btrim(v_q ->> 'q') = '' or length(btrim(v_q ->> 'q')) > 500 then return 'question_text_required'; end if;
    if coalesce(v_q ->> 'type', 'mcq') not in ('mcq', 'tf', 'multi') then return 'question_type_invalid'; end if;
    if v_q -> 'choices' is null or jsonb_typeof(v_q -> 'choices') <> 'array'
       or jsonb_array_length(v_q -> 'choices') <> (case when coalesce(v_q ->> 'type', 'mcq') = 'tf' then 2 else 4 end)
    then return 'choices_4_required'; end if;
    v_choices := '{}';
    for v_c in select * from jsonb_array_elements(v_q -> 'choices') loop
      if jsonb_typeof(v_c) <> 'string' or btrim(v_c #>> '{}') = '' or length(btrim(v_c #>> '{}')) > 200 then return 'choice_text_required'; end if;
      if v_choices @> array[lower(btrim(v_c #>> '{}'))] then return 'choices_duplicate'; end if;
      v_choices := v_choices || lower(btrim(v_c #>> '{}'));
    end loop;
    if coalesce(v_q ->> 'type', 'mcq') = 'multi' then
      if v_q -> 'answers' is null or jsonb_typeof(v_q -> 'answers') <> 'array'
         or jsonb_array_length(v_q -> 'answers') < 1
         or jsonb_array_length(v_q -> 'answers') > 3 then return 'answers_invalid'; end if;
      if exists (select 1 from jsonb_array_elements(v_q -> 'answers') a
                  where (a #>> '{}') !~ '^[0-3]$') then return 'answers_invalid'; end if;
      if (select count(distinct a #>> '{}') from jsonb_array_elements(v_q -> 'answers') a)
         <> jsonb_array_length(v_q -> 'answers') then return 'answers_invalid'; end if;
    elsif coalesce(v_q ->> 'type', 'mcq') = 'tf' then
      if v_q ->> 'answer' is null or (v_q ->> 'answer') !~ '^[0-1]$' then return 'answer_0_to_3'; end if;
    else
      if v_q ->> 'answer' is null or (v_q ->> 'answer') !~ '^[0-3]$' then return 'answer_0_to_3'; end if;
    end if;
    if v_q ->> 'explain' is not null and length(v_q ->> 'explain') > 500 then return 'explain_too_long'; end if;
  end loop;
  return '';
end;
$$;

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
       where q.scope_kind = 'all'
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
                    string_to_array(public.tim_fix23_canon_scope23('mixed', q.scope_value), ','))))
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
    (reg_id, quiz_id, score, total, official, quiz_version)
  values (btrim(p_reg_id), p_quiz_id, v_score, v_total, v_official,
          coalesce(v_quiz.version, 1));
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

-- Question bank RPCs: Admin/SA all; Rep own; Doctor own subject only.
create or replace function public.tim_bundle62_bank_save62(
  p_code text, p_subject text, p_question jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code); v_id uuid; v_err text;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep','doctor') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if coalesce(v_actor ->> 'kind', '') = 'rep'
     and coalesce(v_actor ->> 'scope', '') not in ('boys','girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if btrim(coalesce(p_subject, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'subject_required');
  end if;
  v_err := public.tim_fix12_quiz_error(jsonb_build_object(
    'title', 'bank', 'subject', p_subject, 'scope_kind', 'all',
    'scope_value', '', 'questions', jsonb_build_array(p_question)));
  if coalesce(v_err, '') <> '' then
    return jsonb_build_object('ok', false, 'error', v_err);
  end if;
  if coalesce(v_actor ->> 'kind', '') = 'doctor' then
    v_err := public.tim_fix23_doctor_quiz_error23(v_actor, btrim(p_subject), 'prac',
      coalesce((select string_agg(tok, ',') from (
        select distinct public.tim_fix23_prac_int(t.x)::text tok
          from public.tim_google_users u,
               unnest(string_to_array(coalesce(u.prac_group, ''), ',')) t(x)
         where lower(u.email) = lower(coalesce(v_actor ->> 'email', ''))
           and u.role = 'Doctor' and public.tim_fix23_prac_int(t.x) is not null) s), ''));
    if coalesce(v_err, '') = 'doctor_subject_not_allowed'
       or coalesce(v_err, '') = 'doctor_subject_not_assigned'
       or coalesce(v_err, '') = 'doctor_assignment_required' then
      return jsonb_build_object('ok', false, 'error', v_err);
    end if;
  end if;
  insert into public.tim_question_bank
    (subject, question, created_by, created_by_role, created_by_email)
  values (btrim(p_subject), p_question,
          coalesce(nullif(btrim(coalesce(v_actor ->> 'name', '')), ''), v_actor ->> 'role'),
          v_actor ->> 'role',
          nullif(lower(coalesce(v_actor ->> 'email', '')), ''))
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'verified',
    exists (select 1 from public.tim_question_bank b where b.id = v_id));
end;
$$;
grant execute on function public.tim_bundle62_bank_save62(text, text, jsonb) to anon, authenticated;
create or replace function public.tim_bundle62_bank_list62(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code); v_items jsonb;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep','doctor') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb) into v_items from (
    select jsonb_build_object('id', b.id, 'subject', b.subject,
             'question', b.question, 'created_by', b.created_by,
             'created_at', b.created_at,
             'mine', coalesce(v_actor ->> 'kind', '') in ('super','admin')
               or (coalesce(v_actor ->> 'email', '') <> ''
                   and lower(coalesce(b.created_by_email, '')) = lower(v_actor ->> 'email')))
           as row_json, b.created_at
      from public.tim_question_bank b
     where coalesce(v_actor ->> 'kind', '') in ('super','admin')
        or (coalesce(v_actor ->> 'email', '') <> ''
            and lower(coalesce(b.created_by_email, '')) = lower(v_actor ->> 'email'))
     order by b.created_at desc limit 200) s;
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;
grant execute on function public.tim_bundle62_bank_list62(text) to anon, authenticated;
create or replace function public.tim_bundle62_bank_delete62(p_code text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code); v_n int;
begin
  if v_actor is null or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep','doctor') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  delete from public.tim_question_bank b
   where b.id = p_id
     and (coalesce(v_actor ->> 'kind', '') in ('super','admin')
       or (coalesce(v_actor ->> 'email', '') <> ''
           and lower(coalesce(b.created_by_email, '')) = lower(v_actor ->> 'email')));
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok', false, 'error', 'not_found_or_not_yours'); end if;
  return jsonb_build_object('ok', true, 'deleted', v_n, 'verified_gone',
    not exists (select 1 from public.tim_question_bank b where b.id = p_id));
end;
$$;
grant execute on function public.tim_bundle62_bank_delete62(text, uuid) to anon, authenticated;
grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;
revoke execute on function public.tim_fix23_canon_scope23(text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix23_quiz_scope_in_rep23(text, text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_quiz_error23(jsonb, text, text, text) from public, anon, authenticated;
revoke execute on function public.tim_fix12_quiz_error(jsonb) from public, anon, authenticated;

-- Verification: bogus refusals + canon values (read-only).
select 'canon mixed' as check_name,
       public.tim_fix23_canon_scope23('mixed', 'tB,p09,p5') as result
union all select 'canon mixed bogus refused',
       coalesce(public.tim_fix23_canon_scope23('mixed', 'x1'), 'null-refused')
union all select 'rep mixed boys ok',
       public.tim_fix23_quiz_scope_in_rep23('mixed', 'p10,tB', 'boys')::text
union all select 'rep mixed cross-gender refused',
       public.tim_fix23_quiz_scope_in_rep23('mixed', 'p10,tA', 'boys')::text
union all select 'bank save bogus refused',
       public.tim_bundle62_bank_save62('bogus-dummy-code', 'Pathology',
         '{"type":"tf","q":"x","choices":["صح","خطأ"],"answer":0}'::jsonb) ->> 'error'
union all select 'bank list bogus refused',
       public.tim_bundle62_bank_list62('bogus-dummy-code') ->> 'error'
union all select 'bank list null refused',
       public.tim_bundle62_bank_list62(null) ->> 'error'
union all select 'bank delete bogus refused',
       public.tim_bundle62_bank_delete62('bogus-dummy-code',
         '00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'multi invalid refused',
       public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"mixed","scope_value":"p5,tB","questions":[{"type":"multi","q":"x","choices":["a","b","c","d"],"answers":[]}]}'::jsonb)
union all select 'bank table present',
       (select count(*)::text from information_schema.tables
         where table_schema = 'public' and table_name = 'tim_question_bank');
