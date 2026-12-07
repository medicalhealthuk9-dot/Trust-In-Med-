-- =====================================================================
-- TRUST IN MED — Group-scoped schedule publish (2026-12-08)
-- File: tim_published_schedule_scoped.sql
-- OWNER-ONLY: run ONCE in Supabase Dashboard > SQL Editor.
-- DO NOT run from any agent session; the owner runs this by hand.
--
-- PREREQUISITES (already live, do not re-run):
--   * tim_published_schedule.sql  (table public.tim_published_schedule,
--     id text PRIMARY KEY, RLS enabled, NO policies)
--   * tim_privacy94.sql          (public.tim_code_role94(p_code) and the
--     code-gated tim_get_published_schedule(p_code))
--
-- WHAT CHANGES — and what does NOT:
--   * The SAME table gains one row per schedule scope:
--       'sched-theo-A', 'sched-theo-B',
--       'sched-prac-1' ... 'sched-prac-19'
--     The existing 'official' row is UNTOUCHED: it keeps holding the
--     published report + catalogs. After the client migrates, the
--     'official' row no longer carries prac/theo at all, so the legacy
--     tim_get_published_schedule(p_code) can only ever return report
--     data — the whole-schedule payload stops existing anywhere.
--   * NO change to tim_access_codes, NO role-gate change, NO change to
--     any other table. RLS stays policy-less: all access is through
--     the SECURITY DEFINER functions below.
--
-- THE THREE NEW FUNCTIONS (the "middle cross", server-side):
--   1. tim_publish_schedule_scope(p_code, p_scope, p_payload)
--      Admin / Super Admin code only (same hash check as
--      tim_publish_schedule). The scope id is validated server-side
--      (^sched-(theo-[AB]|prac-([1-9]|1[0-9]))$) AND the payload must
--      carry exactly its own group: a prac fragment holds exactly ONE
--      prac entry whose id matches the scope; a theo fragment holds
--      exactly ONE theo key (its own letter). A smuggled second group
--      is rejected and NOTHING is written. One publish touches one
--      scope row — publishing A can never overwrite B, publishing
--      practical 5 can never touch practical 6.
--   2. tim_get_schedule_for_me(p_code, p_reg_id)
--      Any valid code may call it. The server resolves the student's
--      OWN groups from the cloud roster (public.tim_students by
--      reg_id, leading-zero tolerant) and returns ONLY those scopes:
--      { ok, reg_id, prac: [own group or empty], theo: {own letter
--      or empty}, publishedAt }. Unknown reg_id -> ok:false and NO
--      schedule at all (fail closed — never another group's schedule,
--      never group 1 / A as a default).
--   3. tim_get_published_scopes(p_code)
--      Admin / Super Admin only. Returns every scope row (for the
--      admin's merge/preview and for the publish flow's read-back).
--   + tim_delete_schedule_scope(p_code, p_scope): Admin / Super Admin
--     only. Unpublishes ONE scope without touching the others.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- shared helpers ---------------------------------------------------
-- Scope id validation: 'sched-theo-A' | 'sched-theo-B' |
-- 'sched-prac-1' .. 'sched-prac-19'. Anything else is not a scope.
create or replace function public.tim_schedule_scope_valid(p_scope text)
returns boolean
language sql immutable
as $$
  select p_scope ~ '^sched-(theo-[AB]|prac-([1-9]|1[0-9]))$';
$$;

-- Theory letter for one roster row: explicit theo_group wins, then
-- gender, then practical-group number (girls 1-9 -> A, boys 10-19
-- -> B). Returns '' when nothing determines it — never guessed.
create or replace function public.tim_roster_theo_letter(
  p_theo_group text, p_prac_group int, p_gender text
)
returns text
language sql immutable
as $$
  select case
    when coalesce(p_theo_group, '') ilike '%Group B%' or coalesce(p_theo_group, '') = 'B'
         or coalesce(p_theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(p_theo_group, '') ilike '%Group A%' or coalesce(p_theo_group, '') = 'A'
         or coalesce(p_theo_group, '') ilike '%البنات%' then 'A'
    when p_gender = 'ذكر' then 'B'
    when p_gender = 'أنثى' then 'A'
    when p_prac_group between 1 and 9 then 'A'
    when p_prac_group between 10 and 19 then 'B'
    else ''
  end;
$$;

-- ---- 1) publish exactly one scope -------------------------------------
create or replace function public.tim_publish_schedule_scope(
  p_code    text,
  p_scope   text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_now timestamptz := now();
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  -- The payload must name its own scope, nothing else.
  if (p_payload ->> 'scope') <> p_scope then
    return jsonb_build_object('ok', false, 'error', 'payload scope does not match the requested scope');
  end if;
  -- Split the scope id: 'sched-theo-A' -> kind 'theo', group 'A';
  -- 'sched-prac-5' -> kind 'prac', group '5'.
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
  -- The fragment must carry EXACTLY its own group — no smuggling.
  if v_kind = 'prac' then
    v_prac := p_payload -> 'prac';
    if v_prac is null or jsonb_typeof(v_prac) <> 'array' or jsonb_array_length(v_prac) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must carry exactly one group');
    end if;
    if (v_prac -> 0 ->> 'id') <> v_group then
      return jsonb_build_object('ok', false, 'error', 'prac group does not match the scope');
    end if;
    if p_payload -> 'theo' is not null and p_payload -> 'theo' <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must not carry theo data');
    end if;
  else
    v_theo := p_payload -> 'theo';
    if v_theo is null or jsonb_typeof(v_theo) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry its group');
    end if;
    if (select count(*) from jsonb_object_keys(v_theo)) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry exactly one group');
    end if;
    if not (v_theo ? v_group) then
      return jsonb_build_object('ok', false, 'error', 'theo group does not match the scope');
    end if;
    if p_payload -> 'prac' is not null and p_payload -> 'prac' <> '[]'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must not carry prac data');
    end if;
  end if;
  -- Publisher authorisation: Admin / Super Admin code only, exactly
  -- like tim_publish_schedule (same tim_hash_code scheme).
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and h = r.super_hash then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and h = r.admin_hash then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  -- Upsert ONLY this scope row. Every other scope row is untouched.
  insert into public.tim_published_schedule (id, payload, published_by, updated_at)
  values (p_scope, p_payload, v_role, v_now)
  on conflict (id) do update
    set payload      = excluded.payload,
        published_by = excluded.published_by,
        updated_at   = excluded.updated_at;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'updated_at', v_now, 'published_by', v_role);
end;
$$;

-- ---- 2) one student, only his own scopes ------------------------------
-- Any valid code may call it (same gate as the legacy getter). The
-- student's groups come from the CLOUD roster (tim_students), never
-- from anything the caller claims. Unknown reg_id -> ok:false, NO
-- schedule. There is no default group anywhere in this function.
create or replace function public.tim_get_schedule_for_me(
  p_code   text,
  p_reg_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
  v_norm text;
  v_norm_nozero text;
begin
  if public.tim_code_role94(p_code) is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a registration number is required', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_norm := trim(p_reg_id);
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  -- Cloud roster lookup (exact, then leading-zero tolerant).
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = v_norm
   limit 1;
  if not found then
    select reg_id, prac_group, theo_group, gender into v_row
      from public.tim_students
     where reg_id = v_norm_nozero
     limit 1;
  end if;
  if not found then
    -- FAIL CLOSED: unknown student gets an explicit refusal and no
    -- schedule — never group 1, never group A, never any group.
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_prac := null;
  if v_row.prac_group is not null and v_row.prac_group between 1 and 19 then
    v_prac := v_row.prac_group;
  end if;
  v_theo := public.tim_roster_theo_letter(v_row.theo_group, v_row.prac_group, v_row.gender);
  -- Fetch ONLY the student's own scope rows.
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;

-- ---- 3) admin read-back of all scopes ---------------------------------
create or replace function public.tim_get_published_scopes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_out jsonb;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  select coalesce(jsonb_object_agg(id, payload), '{}'::jsonb)
    into v_out
    from public.tim_published_schedule
   where id like 'sched-%';
  return jsonb_build_object('ok', true, 'scopes', v_out);
end;
$$;

-- ---- 4) unpublish exactly one scope -----------------------------------
create or replace function public.tim_delete_schedule_scope(
  p_code  text,
  p_scope text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  delete from public.tim_published_schedule where id = p_scope;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'deleted', found);
end;
$$;

grant execute on function public.tim_schedule_scope_valid(text)                 to anon, authenticated;
grant execute on function public.tim_roster_theo_letter(text, int, text)        to anon, authenticated;
grant execute on function public.tim_publish_schedule_scope(text, text, jsonb)  to anon, authenticated;
grant execute on function public.tim_get_schedule_for_me(text, text)           to anon, authenticated;
grant execute on function public.tim_get_published_scopes(text)                to anon, authenticated;
grant execute on function public.tim_delete_schedule_scope(text, text)         to anon, authenticated;

-- =====================================================================
-- MIGRATION NOTE (owner): the first scoped publish creates its scope
-- row. The legacy 'official' row keeps the report + catalogs. If an
-- 'official' row published by an older build still carries prac/theo,
-- it is harmless: the new client never reads prac/theo from it, and
-- the next whole-bundle publish (report) writes only report keys.
-- To clean it fully, the owner may delete prac/theo keys from the
-- 'official' payload in the dashboard — optional, not required.
-- =====================================================================

-- =====================================================================
-- RE-RUN NOTE (2026-12-08): an earlier run in the SQL Editor failed
-- with ERROR 42703 (column "job_number" does not exist) because the
-- pasted content was NOT this file — it contained a diagnostic
-- SELECT on job_number / topic_set, columns this table never had.
-- This file was verified byte-identical to the repo copy at main
-- (SHA-256 b2f33ef7...) and contains NO such SELECT. The verification
-- queries at the end use only the real columns of
-- public.tim_published_schedule: id, payload, published_by,
-- updated_at. Paste THIS file from its GitHub raw URL and run it.
-- =====================================================================

-- ---- verification (read-only; runs last, safe in the SQL Editor) -----
-- Expect: one row per existing scope (initially none besides
-- 'official' if present), then one row per new function.
select id, published_by, updated_at
  from public.tim_published_schedule
 order by id;
select proname
  from pg_proc
 where proname in ('tim_publish_schedule_scope', 'tim_get_schedule_for_me',
                   'tim_get_published_scopes', 'tim_delete_schedule_scope',
                   'tim_schedule_scope_valid', 'tim_roster_theo_letter')
 order by proname;
