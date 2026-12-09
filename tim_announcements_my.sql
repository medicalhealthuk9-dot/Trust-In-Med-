-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 3 (propagation), file 2 of 3:
-- tim_announcements_my.sql
--
-- RUN ORDER (owner runs in Supabase Dashboard > SQL Editor):
--   1) tim_announcements84.sql               (table + post/list/delete)
--   2) tim_my_schedule_lecture_files.sql     (roster + student proof
--                                             helpers; already live)
--   3) THIS FILE                             (my-announcements +
--                                             my-plans readers)
-- Idempotent; safe to re-run. Do NOT run from any agent session.
--
-- WHY (audit A3 — BROKEN, and D1 — PARTIAL): announcements never
-- reached Google-only / code-only students. timAnnFetch84 returned
-- early without a retained access code, while the sender was told
-- "سيصل إلى جميع الطلاب". The same code-only gap locked doctor
-- tomorrow-plans (tim_get_doctor_plans needs a shared code).
--
-- WHAT THIS FILE ADDS (no role-gate change, no code change):
--   * target_scope column on tim_announcements (NULL / 'ALL' = every
--     group, as before; 'theo-A' / 'theo-B' / 'prac-1'..'prac-19' =
--     that group only). Old announcements keep NULL = everyone.
--   * tim_post_announcement(p_code, p_title, p_body, p_hours,
--     p_target_scope default null) — a 5-argument overload of the
--     §84 poster (the 4-arg function stays, so old clients keep
--     working). Admin / Super Admin only, same as before. The
--     scope is validated server-side; an invalid scope is refused
--     and NOTHING is written. Returns {ok, id, expires_at,
--     target_scope}.
--   * tim_list_my_announcements(p_reg_id, p_code default null)
--     — the student-scoped list, proven exactly like
--     tim_get_my_results: (a) Google JWT whose linked_student_id
--     equals p_reg_id, or (b) the personal code belonging to the
--     Google email linked to p_reg_id (fail closed on duplicate
--     رقم القيد, like tim_get_my_results), or (c) a Super Admin /
--     Admin access code reading any student. A bare reg_id gets
--     nothing. The student's own prac/theo groups come from the
--     CLOUD roster (never from the caller's claim); an announcement
--     is returned only when its target_scope is NULL/'ALL' or
--     matches one of his groups. Expired rows are purged first,
--     as in tim_list_announcements. Returns a jsonb ARRAY of the
--     same item shape as tim_list_announcements, plus
--     target_scope — or {ok:false, error} when unproven.
--   * tim_list_my_doctor_plans(p_reg_id, p_code default null)
--     — the same proof, for tomorrow-plans (audit D1): a
--     code-only / Google-only student can now READ the doctors'
--     plans without holding a shared access code. Returns the
--     same {doctor: [plans]} object as tim_get_doctor_plans.
--     Plans carry no group field, so no group filtering is
--     applied here — the read itself was the gap.
--
-- CLIENT (index.html, Fix 3): timAnnFetch84 no longer returns
-- early without a code — it falls back to
-- tim_list_my_announcements (personal code / JWT). The compose
-- modal gains a scope picker, and the post toast only claims
-- delivery after the RPC confirms, naming the groups reached.
-- timDpFetchCloudPlans falls back to tim_list_my_doctor_plans
-- the same way.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- audience column (NULL = everyone, as before) ---------------------
alter table public.tim_announcements
  add column if not exists target_scope text;

-- ---- scope validation (same ids as tim_schedule_scope_valid) ---------
create or replace function public.tim_announcement_scope_valid(p_scope text)
returns boolean
language sql immutable
as $$
  select p_scope is null or p_scope = '' or p_scope = 'ALL'
      or p_scope ~ '^theo-[AB]$'
      or p_scope ~ '^prac-([1-9]|1[0-9])$';
$$;

-- ---- shared student proof (JWT / personal code / staff code) ---------
-- Returns 'STAFF' for a Super Admin / Admin code, 'STUDENT' when the
-- caller proves p_reg_id is his own (JWT link or personal code),
-- else NULL. Mirrors tim_get_my_results (incl. the duplicate-reg_id
-- fail-closed rule) and tim_my_student_allowed.
create or replace function public.tim_ann_my_proof(
  p_reg_id text,
  p_code text default null
)
returns text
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
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then return null; end if;
  if p_code is not null and length(btrim(p_code)) > 0 then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin') then
      return 'STAFF';
    end if;
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is not null then
    select g.linked_student_id into v_linked
      from public.tim_google_users g
     where lower(g.email) = lower(v_email) limit 1;
    if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
      return 'STUDENT';
    end if;
  end if;
  if p_code is not null and length(btrim(p_code)) > 0 then
    select count(*) into v_gu_count
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id);
    if v_gu_count = 1 then
      select g.email into v_gu_email
        from public.tim_google_users g
       where g.linked_student_id = btrim(p_reg_id) limit 1;
      if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
        return 'STUDENT';
      end if;
    end if;
  end if;
  return null;
end;
$$;

-- ---- resolve a student's own groups from the cloud roster ------------
create or replace function public.tim_ann_my_scopes(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_norm text;
  v_norm_nozero text;
  v_prac int;
  v_theo text;
begin
  v_norm := trim(p_reg_id);
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students where reg_id = v_norm limit 1;
  if not found then
    select reg_id, prac_group, theo_group, gender into v_row
      from public.tim_students where reg_id = v_norm_nozero limit 1;
  end if;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := null;
  if v_row.prac_group is not null and v_row.prac_group between 1 and 19 then
    v_prac := v_row.prac_group;
  end if;
  -- Theory letter: explicit group wins, then gender, then the
  -- roster convention (girls 1-9 -> A, boys 10-19 -> B). Same rule
  -- as tim_roster_theo_letter; inlined so this file does not
  -- depend on the scoped-schedule file having run.
  v_theo := case
    when coalesce(v_row.theo_group, '') ilike '%Group B%' or coalesce(v_row.theo_group, '') = 'B'
         or coalesce(v_row.theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(v_row.theo_group, '') ilike '%Group A%' or coalesce(v_row.theo_group, '') = 'A'
         or coalesce(v_row.theo_group, '') ilike '%البنات%' then 'A'
    when v_row.gender = 'ذكر' then 'B'
    when v_row.gender = 'أنثى' then 'A'
    when v_row.prac_group between 1 and 9 then 'A'
    when v_row.prac_group between 10 and 19 then 'B'
    else ''
  end;
  return jsonb_build_object('ok', true, 'prac', v_prac, 'theo', v_theo);
end;
$$;

-- ---- 5-arg poster (overload): same gate, plus a validated scope -----
create or replace function public.tim_post_announcement(
  p_code text,
  p_title text,
  p_body text,
  p_hours int,
  p_target_scope text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_hours int;
  v_by text;
  v_id uuid;
  v_expires timestamptz;
  v_scope text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to post an announcement');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to post announcements');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is not null and not public.tim_announcement_scope_valid(v_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid target scope');
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_announcements (title, body, created_by, created_by_role, expires_at, target_scope)
  values (trim(p_title), trim(p_body), v_by, v_role, now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', coalesce(v_scope, 'ALL'));
end;
$$;

-- ---- student-scoped list (JWT / personal-code proven) -----------------
create or replace function public.tim_list_my_announcements(
  p_reg_id text,
  p_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_proof text;
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_items jsonb;
begin
  v_proof := public.tim_ann_my_proof(p_reg_id, p_code);
  if v_proof is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_ann_my_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  delete from public.tim_announcements where expires_at <= now();
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by, 'created_by_role', a.created_by_role,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json,
             a.created_at as created_at
        from public.tim_announcements a
       where a.target_scope is null or a.target_scope = '' or a.target_scope = 'ALL'
          or (a.target_scope = 'theo-' || v_theo and v_theo in ('A', 'B'))
          or (a.target_scope = 'prac-' || v_prac and v_prac is not null)
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---- student-scoped tomorrow-plans read (audit D1) --------------------
-- Same proof as above; returns the tim_get_doctor_plans shape
-- ({doctor: [plans]}) so a code-only / Google-only student can
-- read plans without holding a shared access code. Plans carry
-- no group field, so no group filtering is applied — the read
-- itself was the gap, and plans are student-facing by design.
create or replace function public.tim_list_my_doctor_plans(
  p_reg_id text,
  p_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_proof text;
  v jsonb;
begin
  v_proof := public.tim_ann_my_proof(p_reg_id, p_code);
  if v_proof is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select coalesce(jsonb_object_agg(doctor_name, plans), '{}'::jsonb)
    into v from public.tim_doctor_plans;
  return v;
end;
$$;

grant execute on function public.tim_announcement_scope_valid(text) to anon, authenticated;
grant execute on function public.tim_ann_my_proof(text, text) to anon, authenticated;
grant execute on function public.tim_ann_my_scopes(text) to anon, authenticated;
grant execute on function public.tim_post_announcement(text, text, text, int, text) to anon, authenticated;
grant execute on function public.tim_list_my_announcements(text, text) to anon, authenticated;
grant execute on function public.tim_list_my_doctor_plans(text, text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; runs last, safe in the SQL Editor).
-- Expect the target_scope column plus the functions below.
-- =====================================================================
select column_name from information_schema.columns
 where table_schema = 'public' and table_name = 'tim_announcements'
   and column_name = 'target_scope';
select proname from pg_proc
 where proname in ('tim_list_my_announcements', 'tim_list_my_doctor_plans',
                   'tim_ann_my_proof', 'tim_ann_my_scopes')
 order by proname;
