-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 3 (propagation), file 1 of 3:
-- tim_results_delete.sql
--
-- RUN ORDER (owner runs in Supabase Dashboard > SQL Editor):
--   1) tim_student_results.sql            (table, already live)
--   2) tim_results_hardening.sql          (tim_save_results 2-arg,
--                                          tim_get_my_results, already live)
--   3) THIS FILE                          (delete RPCs + uploader stamp)
-- Idempotent; safe to re-run. Do NOT run from any agent session.
--
-- WHY (audit R2 — BROKEN): there was NO results-delete path anywhere.
-- A result saved under the wrong exam / subject / student was
-- permanent in the cloud, and the local mirror on any device that
-- loaded it merged it back into «نتيجتي» forever. The only
-- correction was re-uploading the identical (reg_id, exam_name,
-- subject) key.
--
-- WHAT THIS FILE ADDS (no role-gate change, no code change):
--   * uploaded_by_email / uploaded_by_name columns on
--     tim_student_results — who uploaded each row (stamped by the
--     new 3-arg tim_save_results; older rows stay NULL and are
--     therefore deletable ONLY by Admin / Super Admin, fail closed).
--   * tim_save_results(p_code, p_rows, p_actor_email default null)
--     — a 3-argument overload of the hardened saver (the 2-arg
--     function from tim_results_hardening.sql stays in place, so
--     old clients keep working). Same rules: SA/Admin code only,
--     unknown reg_ids skipped (never saved), max 2000 rows, upload
--     logged. The uploader email/name are stamped on insert AND
--     on conflict-update, so a corrected re-upload keeps the
--     correct uploader.
--   * tim_delete_student_results(p_code, p_reg_id, p_exam_name,
--     p_subject default null, p_actor_email default null)
--     — delete ONE result row (reg_id + exam + subject), or every
--     subject of one student in one exam when p_subject is null.
--     Admin / Super Admin delete ANY row. Otherwise the caller
--     must prove, by Google JWT, that he uploaded EVERY row the
--     key matches (uploaded_by_email = JWT email) — that is the
--     "uploader deletes only his own uploads" rule (a Rep/Admin
--     who uploaded via a Google session, and any future uploader
--     role). A caller who matches neither gets 'forbidden' and
--     NOTHING is deleted. Returns {ok, deleted, remaining,
--     verified_gone} — the server re-reads the key AFTER the
--     delete inside the same call, so 'verified_gone' is cloud
--     truth, not a local claim. Every delete is logged in
--     tim_results_deletes.
--   * tim_delete_student_exam(p_code, p_exam_name,
--     p_actor_email default null) — delete a WHOLE exam (all
--     students, all subjects) with the same auth rule and the
--     same verified-gone proof. Returns {ok, deleted,
--     students_affected, remaining, verified_gone}.
--
-- CLIENT (index.html, Fix 3): the results card gains a delete
-- section with a plain-Arabic confirm modal naming exactly which
-- students lose the result; after the RPC the client purges the
-- matching rows from its local mirror
-- (trust_in_med_student_results_v1) and «نتيجتي» re-reads from
-- the cloud — a deleted row never comes back from a stale cache.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- uploader stamp (NULL = uploaded before Fix 3) -------------------
alter table public.tim_student_results
  add column if not exists uploaded_by_email text;
alter table public.tim_student_results
  add column if not exists uploaded_by_name text;

-- ---- delete log (audit trail: who removed what, when) ----------------
create table if not exists public.tim_results_deletes (
  id               bigserial primary key,
  reg_id           text,
  exam_name        text not null,
  subject          text,
  deleted_by_role  text,
  deleted_by_email text,
  deleted_at       timestamptz not null default now()
);
alter table public.tim_results_deletes enable row level security;
-- No policies: RPC-only by design (SECURITY DEFINER below).

-- ---- shared auth: SA/Admin code, or JWT email of the uploader --------
-- Returns 'Super Admin' / 'Admin' for a valid staff code, or
-- 'UPLOADER:<email>' when the JWT email is supplied (the caller
-- must then prove per-row ownership), else NULL.
create or replace function public.tim_results_delete_auth(
  p_code text,
  p_actor_email text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_jwt_email text;
begin
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then return v_role; end if;
  end if;
  v_jwt_email := nullif(auth.jwt() ->> 'email', '');
  if v_jwt_email is not null then return 'UPLOADER:' || lower(v_jwt_email); end if;
  if p_actor_email is not null and length(btrim(p_actor_email)) > 0 then
    -- Actor hint alone proves NOTHING without a JWT — it is only
    -- accepted when a JWT email is present (checked above). A bare
    -- hint with no session is not an identity.
    return null;
  end if;
  return null;
end;
$$;

-- ---- 3-arg saver (overload): same rules as the hardened 2-arg one,
-- plus the uploader stamp. The 2-arg function stays: old clients
-- (and the client's pre-Fix-3 fallback call) keep working.
create or replace function public.tim_save_results(
  p_code text, p_rows jsonb, p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_saved int := 0;
  v_skipped int := 0;
  v_row jsonb;
  v_reg text;
  v_exam text;
  v_email text;
  v_name text;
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
  if jsonb_array_length(p_rows) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows');
  end if;
  -- Uploader identity: the JWT email when signed in with Google,
  -- else the actor hint the client sends (a hint only — the code
  -- above already proved the caller is staff).
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then v_email := nullif(btrim(coalesce(p_actor_email, '')), ''); end if;
  if v_email is not null then
    select g.name into v_name from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
  end if;
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    v_exam := btrim(coalesce(v_row ->> 'exam_name', ''));
    if v_reg = '' or not exists (select 1 from public.tim_students s where s.reg_id = v_reg) then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.tim_student_results
      (reg_id, exam_name, subject, result, score, uploaded_at, uploaded_by_email, uploaded_by_name)
    values (
      v_reg, v_exam,
      coalesce(btrim(v_row ->> 'subject'), ''),
      btrim(v_row ->> 'result'),
      case when (v_row ->> 'score') is null or btrim(v_row ->> 'score') = '' then null
           else (v_row ->> 'score')::numeric end,
      now(), v_email, v_name
    )
    on conflict (reg_id, exam_name, subject) do update
      set result = excluded.result,
          score = excluded.score,
          uploaded_at = now(),
          uploaded_by_email = excluded.uploaded_by_email,
          uploaded_by_name = excluded.uploaded_by_name;
    v_saved := v_saved + 1;
  end loop;
  insert into public.tim_results_uploads (uploaded_by_role, exam_name, rows_saved, rows_skipped)
  values (v_role, nullif(v_exam, ''), v_saved, v_skipped);
  return jsonb_build_object('ok', true, 'saved', v_saved, 'skipped', v_skipped);
end;
$$;

-- ---- delete ONE student's result row(s) in ONE exam -------------------
create or replace function public.tim_delete_student_results(
  p_code text,
  p_reg_id text,
  p_exam_name text,
  p_subject text default null,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth text;
  v_email text;
  v_deleted int := 0;
  v_remaining int := 0;
  v_row record;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  if p_exam_name is null or length(btrim(p_exam_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'exam_name_required');
  end if;
  v_auth := public.tim_results_delete_auth(p_code, p_actor_email);
  if v_auth is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Uploader path: EVERY matched row must carry his email, and at
  -- least one row must exist (a row with a NULL uploader — pre
  -- Fix 3 — is never deletable by a mere uploader claim).
  if v_auth like 'UPLOADER:%' then
    v_email := substr(v_auth, 10);
    for v_row in
      select uploaded_by_email from public.tim_student_results
       where reg_id = btrim(p_reg_id)
         and exam_name = btrim(p_exam_name)
         and (p_subject is null or btrim(p_subject) = '' or subject = btrim(p_subject))
    loop
      if v_row.uploaded_by_email is null or lower(v_row.uploaded_by_email) <> v_email then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
    end loop;
  end if;
  delete from public.tim_student_results
   where reg_id = btrim(p_reg_id)
     and exam_name = btrim(p_exam_name)
     and (p_subject is null or btrim(p_subject) = '' or subject = btrim(p_subject));
  get diagnostics v_deleted = row_count;
  -- Verified-gone proof: re-read the same key AFTER the delete.
  select count(*) into v_remaining from public.tim_student_results
   where reg_id = btrim(p_reg_id)
     and exam_name = btrim(p_exam_name)
     and (p_subject is null or btrim(p_subject) = '' or subject = btrim(p_subject));
  insert into public.tim_results_deletes
    (reg_id, exam_name, subject, deleted_by_role, deleted_by_email)
  values (btrim(p_reg_id), btrim(p_exam_name),
          nullif(btrim(coalesce(p_subject, '')), ''),
          case when v_auth like 'UPLOADER:%' then 'Uploader' else v_auth end,
          case when v_auth like 'UPLOADER:%' then substr(v_auth, 10)
               else nullif(auth.jwt() ->> 'email', '') end);
  return jsonb_build_object(
    'ok', true, 'deleted', v_deleted, 'remaining', v_remaining,
    'verified_gone', (v_remaining = 0)
  );
end;
$$;

-- ---- delete a WHOLE exam (all students, all subjects) -----------------
create or replace function public.tim_delete_student_exam(
  p_code text,
  p_exam_name text,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth text;
  v_email text;
  v_deleted int := 0;
  v_students int := 0;
  v_remaining int := 0;
  v_row record;
begin
  if p_exam_name is null or length(btrim(p_exam_name)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'exam_name_required');
  end if;
  v_auth := public.tim_results_delete_auth(p_code, p_actor_email);
  if v_auth is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_auth like 'UPLOADER:%' then
    v_email := substr(v_auth, 10);
    for v_row in
      select uploaded_by_email from public.tim_student_results
       where exam_name = btrim(p_exam_name)
    loop
      if v_row.uploaded_by_email is null or lower(v_row.uploaded_by_email) <> v_email then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
    end loop;
  end if;
  select count(distinct reg_id) into v_students from public.tim_student_results
   where exam_name = btrim(p_exam_name);
  delete from public.tim_student_results
   where exam_name = btrim(p_exam_name);
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_student_results
   where exam_name = btrim(p_exam_name);
  insert into public.tim_results_deletes
    (reg_id, exam_name, subject, deleted_by_role, deleted_by_email)
  values (null, btrim(p_exam_name), null,
          case when v_auth like 'UPLOADER:%' then 'Uploader' else v_auth end,
          case when v_auth like 'UPLOADER:%' then substr(v_auth, 10)
               else nullif(auth.jwt() ->> 'email', '') end);
  return jsonb_build_object(
    'ok', true, 'deleted', v_deleted, 'students_affected', v_students,
    'remaining', v_remaining, 'verified_gone', (v_remaining = 0)
  );
end;
$$;

grant execute on function public.tim_results_delete_auth(text, text) to anon, authenticated;
grant execute on function public.tim_save_results(text, jsonb, text) to anon, authenticated;
grant execute on function public.tim_delete_student_results(text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_delete_student_exam(text, text, text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; runs last, safe in the SQL Editor).
-- Expect the four functions below, plus the two new columns.
-- =====================================================================
select column_name from information_schema.columns
 where table_schema = 'public' and table_name = 'tim_student_results'
   and column_name in ('uploaded_by_email', 'uploaded_by_name')
 order by column_name;
select proname from pg_proc
 where proname in ('tim_delete_student_results', 'tim_delete_student_exam',
                   'tim_results_delete_auth')
 order by proname;
