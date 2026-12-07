-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (R-2/R-5): results hardening
-- =====================================================================
-- WHY (audit §3): tim_save_results accepted ANY reg_id (even students
-- who do not exist) with no row cap and no record of who uploaded;
-- and tim_get_my_results picked an ARBITRARY linked email when two
-- students share one duplicate رقم القيد, so the wrong twin's personal
-- code could validate.
--
-- WHAT: redefines both RPCs (same signatures, same return contract,
-- plus two new error codes). Idempotent; safe to re-run. Run after
-- Stage 1 (tim_security_audit_fix.sql).
--   * tim_save_results: SA/Admin code only (unchanged); skips rows
--     whose reg_id is not in tim_students (counted as skipped, never
--     saved); refuses more than 2000 rows per call; logs every upload
--     (role, rows saved/skipped, time) in tim_results_uploads.
--   * tim_get_my_results: the personal-code path now fails closed when
--     MORE THAN ONE Google account links to the same reg_id (the
--     duplicate-رقم-القيد case) instead of picking one arbitrarily.
--     The JWT path is exact (the caller's own link) and unchanged.
-- The four duplicate registration numbers (27121194, 27121023, 27123008,
-- 27123015) still need the OWNER to say which student owns each number
-- — this file only stops the code from silently choosing for him.
-- =====================================================================

create table if not exists public.tim_results_uploads (
  id bigserial primary key,
  uploaded_by_role text not null,
  exam_name text,
  rows_saved int not null default 0,
  rows_skipped int not null default 0,
  uploaded_at timestamptz not null default now()
);
alter table public.tim_results_uploads enable row level security;
-- No policies: RPC-only by design (SECURITY DEFINER function below).

create or replace function public.tim_save_results(p_code text, p_rows jsonb)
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
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    v_exam := btrim(coalesce(v_row ->> 'exam_name', ''));
    -- Only real roster students receive results. Unknown reg_ids are
    -- counted as skipped and NEVER saved.
    if v_reg = '' or not exists (select 1 from public.tim_students s where s.reg_id = v_reg) then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    insert into public.tim_student_results (reg_id, exam_name, subject, result, score, uploaded_at)
    values (
      v_reg, v_exam,
      coalesce(btrim(v_row ->> 'subject'), ''),
      btrim(v_row ->> 'result'),
      case when (v_row ->> 'score') is null or btrim(v_row ->> 'score') = '' then null
           else (v_row ->> 'score')::numeric end,
      now()
    )
    on conflict (reg_id, exam_name, subject) do update
      set result = excluded.result,
          score = excluded.score,
          uploaded_at = now();
    v_saved := v_saved + 1;
  end loop;
  insert into public.tim_results_uploads (uploaded_by_role, exam_name, rows_saved, rows_skipped)
  values (v_role, nullif(v_exam, ''), v_saved, v_skipped);
  return jsonb_build_object('ok', true, 'saved', v_saved, 'skipped', v_skipped);
end;
$$;

create or replace function public.tim_get_my_results(p_reg_id text, p_code text default null)
returns setof public.tim_student_results
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_linked text;
  v_gu_count int;
  v_gu_email text;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then return; end if;
  -- Path 1: Google JWT — the caller's linked رقم القيد must match.
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
      return query
        select r.* from public.tim_student_results r
         where r.reg_id = btrim(p_reg_id)
         order by r.exam_name, r.subject;
      return;
    end if;
  end if;
  -- Path 2: personal code proof for this رقم القيد. FAIL CLOSED when
  -- more than one account links to the same reg_id (duplicate رقم قيد):
  -- never pick one twin's email arbitrarily.
  if p_code is not null and length(btrim(p_code)) > 0 then
    select count(*) into v_gu_count
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id);
    if v_gu_count = 1 then
      select g.email into v_gu_email
        from public.tim_google_users g
       where g.linked_student_id = btrim(p_reg_id) limit 1;
      if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
        return query
          select r.* from public.tim_student_results r
           where r.reg_id = btrim(p_reg_id)
           order by r.exam_name, r.subject;
        return;
      end if;
    end if;
  end if;
  return; -- no proof: empty set, never another student's rows
end;
$$;
grant execute on function public.tim_get_my_results(text, text) to anon, authenticated;
