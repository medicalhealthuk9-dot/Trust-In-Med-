-- =====================================================================
-- Trust in Med — Fix 19, SQL #28: gender-scope checks (server side)
-- File: tim_fix19_rep_scope_checks.sql
-- RUN ORDER: run tim_fix19_rep_scope.sql (#27) FIRST, then this file.
--   The functions below read tim_google_users.rep_scope (added by
--   #27); without it they fail at runtime. #27 also changes the Rep
--   upload RPC to 13 args (p_kind) — the client deploys with it.
--
-- What this file does (five CREATE OR REPLACE, same signatures as
-- the live versions — copied verbatim from their source files, with
-- ONLY the Fix 19 check blocks added):
--   1. tim_rep_save_student_jwt(p_row jsonb) — B-9: when a Rep SETS
--      or CHANGES a student's رقم القيد link, the linked student
--      must be of the Rep's own gender. Same trigger as the existing
--      code_protected check. Fail closed: no scope ->
--      rep_scope_required; roster row missing / gender
--      unresolvable -> student_not_found; mismatch ->
--      rep_scope_mismatch.
--   2. tim_rep_delete_student(p_email text) — B-9: a Rep deletes
--      only Student rows of his own gender (linked رقم القيد ->
--      roster gender). An unlinked target is refused (fail closed).
--   3. tim_rep_publish_schedule_bundle(p_scopes, p_report) — B-4:
--      every fragment's scope must be inside the Rep's gender
--      scope, checked in the validation loop BEFORE any write, so
--      a refused publish writes nothing (atomicity kept).
--   4. tim_rep_publish_schedule(p_payload jsonb) — B-4: the report
--      payload is batch-wide aggregates; the per-fragment writes
--      are gated in #27's scope RPC and in (3) above. This function
--      only requires the actor to HAVE a scope — a scopeless Rep
--      publishes nothing.
--   5. tim_get_my_attendance(p_reg_id text, p_code text default
--      null) — the 2-arg CALLER-BOUND version (copied from
--      tim_accounts_fix2.sql, NOT the 1-arg un-gated overload in
--      tim_my_attendance.sql — that overload is NOT touched):
--      adds held_by_date — per-subject per-session_date held counts
--      in the student's scope, so the student period % (Fix 19 D8)
--      and the university report can use real denominators.
--      Dateless sheets are excluded (they have no period) — they
--      are already counted in all-time `held`.
--
-- Gender fold in SQL (mirrors the app's timGenderNorm): أ/إ/آ -> ا,
-- ى -> ي, ة -> ه, then compare to 'انثي' (girl) / 'ذكر' (boy). The
-- cloud spells a girl 'انثى' with a bare alif — a strict 'أنثى'
-- test would misgender every girl, so the fold runs first here.
--
-- Deliberately NOT changed: tim_google_link_for_code (its 4-column
-- RETURNS TABLE would need DROP+CREATE on a critical login
-- function); the 1-arg tim_get_my_attendance overload.
-- =====================================================================

-- ---- 1. Rep save student (JWT) + link-time gender check (B-9) -------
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
  v_actor_scope text;
  v_gender_raw text;
  v_gender_norm text;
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
    -- FIX 19 (B-9): a Rep links a رقم القيد only to a student of
    -- his own gender. Same trigger as the code_protected check
    -- (link being SET or CHANGED). Fail closed: no scope, missing
    -- roster row, unresolvable gender, or mismatch all refuse.
    select rep_scope into v_actor_scope
      from public.tim_google_users where lower(email) = v_actor_email limit 1;
    if v_actor_scope is null or btrim(v_actor_scope) = '' then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
    select gender into v_gender_raw
      from public.tim_students where reg_id = btrim(v_link) limit 1;
    if not found or v_gender_raw is null or btrim(v_gender_raw) = '' then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    v_gender_norm := lower(btrim(v_gender_raw));
    v_gender_norm := translate(v_gender_norm, 'أإآ', 'ااا');
    v_gender_norm := translate(v_gender_norm, 'ى', 'ي');
    v_gender_norm := translate(v_gender_norm, 'ة', 'ه');
    if (v_actor_scope = 'girls' and v_gender_norm <> 'انثي')
       or (v_actor_scope = 'boys' and v_gender_norm <> 'ذكر') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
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

-- ---- 2. Rep delete student + gender-scope check (B-9) ----------------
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
  v_link text;
  v_actor_scope text;
  v_gender_raw text;
  v_gender_norm text;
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
  -- FIX 19 (B-9): a Rep deletes only Student rows of his own
  -- gender (linked رقم القيد -> roster gender). An unlinked
  -- target, a missing roster row, or an unresolvable gender is
  -- refused (fail closed).
  select linked_student_id into v_link
    from public.tim_google_users where lower(email) = v_target;
  if v_link is null or btrim(v_link) = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  select rep_scope into v_actor_scope
    from public.tim_google_users where lower(email) = v_actor_email limit 1;
  if v_actor_scope is null or btrim(v_actor_scope) = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select gender into v_gender_raw
    from public.tim_students where reg_id = btrim(v_link) limit 1;
  if not found or v_gender_raw is null or btrim(v_gender_raw) = '' then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  v_gender_norm := lower(btrim(v_gender_raw));
  v_gender_norm := translate(v_gender_norm, 'أإآ', 'ااا');
  v_gender_norm := translate(v_gender_norm, 'ى', 'ي');
  v_gender_norm := translate(v_gender_norm, 'ة', 'ه');
  if (v_actor_scope = 'girls' and v_gender_norm <> 'انثي')
     or (v_actor_scope = 'boys' and v_gender_norm <> 'ذكر') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  delete from public.tim_google_users where lower(email) = v_target;
  return jsonb_build_object('ok', true, 'email', v_target,
    'deleted_by', 'Representative', 'deleted_by_email', v_actor_email);
end;
$$;

-- ---- 3. Rep publish bundle + per-fragment gender check (B-4) ----------
create or replace function public.tim_rep_publish_schedule_bundle(
  p_scopes jsonb,
  p_report jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_now timestamptz := now();
  v_frag jsonb;
  v_scope text;
  v_err text;
  v_ids text[] := '{}';
  v_verified int := 0;
  v_actor_scope text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  -- FIX 19 (B-4): the actor must HAVE a scope before any fragment
  -- is even validated.
  select rep_scope into v_actor_scope
    from public.tim_google_users where lower(email) = v_email limit 1;
  if v_actor_scope is null or btrim(v_actor_scope) = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_scopes is null or jsonb_typeof(p_scopes) <> 'array' or jsonb_array_length(p_scopes) = 0 then
    return jsonb_build_object('ok', false, 'error', 'scopes_required');
  end if;
  for v_frag in select * from jsonb_array_elements(p_scopes) loop
    v_scope := v_frag ->> 'scope';
    v_err := public.tim_bundle_fragment_error(v_scope, v_frag);
    if v_err is not null then
      return jsonb_build_object('ok', false, 'error', v_err, 'scope', v_scope);
    end if;
    -- FIX 19 (B-4): each fragment's scope must be inside the Rep's
    -- gender scope — checked here, in the validation loop, before
    -- any write, so a refused publish writes nothing (atomicity).
    -- sched-theo-A = girls, sched-theo-B = boys, sched-prac-1..9 =
    -- girls, sched-prac-10..19 = boys. Any other scope id is
    -- refused (fail closed).
    if v_scope = 'sched-theo-A' then
      if v_actor_scope <> 'girls' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch', 'scope', v_scope);
      end if;
    elsif v_scope = 'sched-theo-B' then
      if v_actor_scope <> 'boys' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch', 'scope', v_scope);
      end if;
    elsif v_scope ~ '^sched-prac-[0-9]{1,2}$' then
      if (substring(v_scope from '[0-9]+$'))::int between 1 and 9 then
        if v_actor_scope <> 'girls' then
          return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch', 'scope', v_scope);
        end if;
      else
        if v_actor_scope <> 'boys' then
          return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch', 'scope', v_scope);
        end if;
      end if;
    else
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch', 'scope', v_scope);
    end if;
    v_ids := array_append(v_ids, v_scope);
  end loop;
  for v_frag in select * from jsonb_array_elements(p_scopes) loop
    insert into public.tim_published_schedule (id, payload, published_by, updated_at)
    values (v_frag ->> 'scope', v_frag, 'Representative', v_now)
    on conflict (id) do update
      set payload = excluded.payload,
          published_by = excluded.published_by,
          updated_at = excluded.updated_at;
  end loop;
  if p_report is not null and jsonb_typeof(p_report) = 'object' then
    insert into public.tim_published_schedule (id, payload, published_by, updated_at)
    values ('official', p_report, 'Representative', v_now)
    on conflict (id) do update
      set payload = excluded.payload,
          published_by = excluded.published_by,
          updated_at = excluded.updated_at;
  end if;
  select count(*) into v_verified from public.tim_published_schedule
   where id = any (v_ids);
  return jsonb_build_object(
    'ok', true, 'version', v_now, 'published_at', v_now,
    'scopes', to_jsonb(v_ids), 'count', array_length(v_ids, 1),
    'published_by', 'Representative', 'verified', (v_verified = array_length(v_ids, 1))
  );
end;
$$;

-- ---- 4. Rep publish report row + scope-presence check (B-4) -----------
create or replace function public.tim_rep_publish_schedule(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_now timestamptz := now();
  v_scope19 text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to publish');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  -- FIX 19 (B-4): the report payload is batch-wide aggregates —
  -- the per-fragment writes are gated in tim_rep_publish_schedule_scope
  -- (#27) and in the bundle (3) above. This function only requires
  -- the actor to HAVE a scope; a scopeless Rep publishes nothing.
  select rep_scope into v_scope19
    from public.tim_google_users where lower(email) = v_email limit 1;
  if v_scope19 is null or btrim(v_scope19) = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values ('official', p_payload, 'Representative', v_now,
    nullif(btrim(coalesce(v_name, '')), ''), v_email)
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'updated_at', v_now,
    'published_by', 'Representative',
    'published_by_name', v_name, 'published_by_email', v_email);
end;
$$;

-- ---- 5. My attendance (2-arg caller-bound) + held_by_date (H-19-4) ---
-- Copied from tim_accounts_fix2.sql (the 2-arg gated version). The
-- 1-arg un-gated overload in tim_my_attendance.sql is NOT touched.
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
  v_held_by_date jsonb;
  v_today_subjects jsonb;
  v_email text;
  v_linked text;
  v_gu_email text;
  v_allowed boolean := false;
begin
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
  end if;

  -- FIX 2 (C11): an SA/Admin access code may read any student's
  -- summary — this is the Super Admin panel's path. It is checked
  -- FIRST so the SA panel no longer gets auth_required; it changes
  -- nothing for students (their code is not SA/Admin, so they fall
  -- through to the caller binding below, exactly as Stage 1).
  if p_code is not null and length(btrim(p_code)) > 0 then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin') then
      v_allowed := true;
    end if;
  end if;

  -- AUTH GATE (SECURITY AUDIT 2026-12-07, F7): a bare reg_id is NOT
  -- proof any more. The caller must prove the reg_id is theirs:
  -- (a) Google JWT whose linked_student_id equals p_reg_id, or
  -- (b) the personal code that belongs to the Google email linked
  --     to p_reg_id. Anything else -> auth_required (and nothing
  --     about whether the student exists is revealed).
  if not v_allowed then
    v_email := nullif(auth.jwt() ->> 'email', '');
    if v_email is not null then
      select g.linked_student_id into v_linked
        from public.tim_google_users g
       where lower(g.email) = lower(v_email) limit 1;
      if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
        v_allowed := true;
      end if;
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
  else v_theo := 'A'; end if;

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

  -- FIX 19 (H-19-4): held_by_date — per-subject per-session_date held
  -- counts in the student's scope, so the student period % (D8) can
  -- use real denominators. Dateless sheets are excluded (they have
  -- no period); they stay counted in all-time `held` above.
  select coalesce(jsonb_object_agg(s.subject, s.by_date), '{}'::jsonb)
    into v_held_by_date
    from (
      select sh.subject as subject,
             jsonb_object_agg(to_char(sh.session_date, 'YYYY-MM-DD'), sh.n) as by_date
        from (
          select subject, session_date, count(*)::int as n
            from public.tim_attendance_sheets
           where session_date is not null
             and ((kind = 'prac' and grp = v_prac)
               or (kind = 'theo' and grp = v_theo))
           group by subject, session_date
        ) sh
       group by sh.subject
    ) s;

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
    'held_by_date', v_held_by_date,
    'today_subjects', v_today_subjects
  );
end;
$$;
grant execute on function public.tim_get_my_attendance(text, text) to anon, authenticated;
grant execute on function public.tim_rep_save_student_jwt(jsonb) to anon, authenticated;
grant execute on function public.tim_rep_delete_student(text) to anon, authenticated;
grant execute on function public.tim_rep_publish_schedule_bundle(jsonb, jsonb) to anon, authenticated;
grant execute on function public.tim_rep_publish_schedule(jsonb) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (run after the file succeeds — expected results in
-- comments; stop and report if anything differs)
--   1. rep_scope column exists (proves #27 ran first).
--   2. All five functions present in pg_proc. (tim_get_my_attendance
--      appears twice — the 1-arg un-gated overload is deliberately
--      untouched, plus this 2-arg caller-bound version.)
-- =====================================================================
select column_name
  from information_schema.columns
 where table_schema = 'public'
   and table_name = 'tim_google_users'
   and column_name = 'rep_scope';

select proname, pg_get_function_identity_arguments(oid) as args
  from pg_proc
 where proname in ('tim_rep_save_student_jwt', 'tim_rep_delete_student',
                   'tim_rep_publish_schedule_bundle', 'tim_rep_publish_schedule',
                   'tim_get_my_attendance')
 order by proname, args;
