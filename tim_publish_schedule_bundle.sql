-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 3 (propagation), file 3 of 3:
-- tim_publish_schedule_bundle.sql
--
-- RUN ORDER (owner runs in Supabase Dashboard > SQL Editor):
--   1) tim_published_schedule.sql         (table, already live)
--   2) tim_published_schedule_scoped.sql  (scope publish/read/delete,
--                                          already live)
--   3) tim_privacy94.sql                  (tim_code_role94, already
--                                          live — prerequisite of (2))
--   4) tim_rep_lecture_manage.sql         (Rep RPCs, already live —
--                                          only needed for the Rep
--                                          bundle variant below)
--   5) THIS FILE
-- Idempotent; safe to re-run. Do NOT run from any agent session.
--
-- WHY (audit S1/P1 — PARTIAL): a whole-bundle publish was NOT
-- atomic. timPublishAllToCloud looped 21 scope RPCs and then the
-- report row; if scope N failed it threw AFTER scopes 1..N-1 had
-- already landed, so a "failed" publish left a half-published
-- schedule live for students. The same non-atomicity applied to
-- delete-all (S4): it deleted scopes one RPC at a time and aborted
-- on the first failure, leaving survivors.
--
-- WHAT THIS FILE ADDS (no role-gate change, no code change):
--   * tim_publish_schedule_bundle(p_code, p_scopes, p_report
--     default null) — ONE RPC, ONE Postgres transaction:
--     validates the Admin / Super Admin code, then validates
--     EVERY scope fragment (same rules as
--     tim_publish_schedule_scope: valid scope id, payload.scope
--     matches, prac fragment carries exactly ONE group matching
--     the scope and no theo data, theo fragment carries exactly
--     ONE key matching the scope and no prac data). NOTHING is
--     written until every fragment validates; a failure during
--     the writes rolls the whole bundle back. The report row
--     ('official') is written in the same transaction when
--     p_report is supplied. Returns {ok, version, scopes:[ids],
--     count, published_at, verified} — version is the single
--     transaction timestamp stamped on every row, and 'verified'
--     is a re-read inside the same call confirming every scope
--     row is present. A publish is now all-or-nothing, and
--     readers never see a half-published schedule.
--   * tim_rep_publish_schedule_bundle(p_scopes, p_report
--     default null) — the same atomic bundle for a Representative,
--     proven by Google JWT (tim_rep_jwt_email, redefined here so
--     this file is self-contained), publisher stamped
--     'Representative'.
--   * tim_delete_all_schedule_scopes(p_code) — atomic delete-all:
--     ONE DELETE removes every 'sched-%' row in a single
--     statement; returns {ok, deleted, remaining, verified_gone}.
--     Replaces the 21-RPC loop (which could leave survivors).
--     The report row ('official') is deliberately NOT deleted —
--     delete-all is about the schedule, as before.
--   * tim_verify_published_scopes(p_code) — the "verify from
--     cloud" read-back for the publish screen: Admin / Super
--     Admin only; returns {ok, scopes: {id: {published_at,
--     published_by}}, count, version} where version is the
--     newest updated_at. The client compares this with what it
--     published and shows, per scope, whether students really
--     see it.
--
-- CLIENT (index.html, Fix 3): timPublishAllToCloud tries the
-- bundle RPC first (Rep variant for a Rep) and falls back to
-- the old per-scope loop ONLY when the bundle RPC is missing
-- (this file not run yet) — and says so honestly. The publish
-- modal gains a "تحقق من السحابة" action that re-reads what
-- students actually see, and the unpublish / delete-all paths
-- clear the publisher's local cache and verify gone from the
-- cloud before claiming success.
--
-- OWNER QUESTIONS (answered in code):
--   * How does anyone EDIT the schedule? Edit the LOCAL grid
--     cell (tap a lecture in the schedule editor — same as
--     always), then re-publish THAT scope from the publish
--     window. A re-publish replaces the scope row wholesale, so
--     the correction reaches students on their next portal
--     refresh. Nothing else is needed — there is no separate
--     "edit published" action, by design.
--   * How is a WRONG schedule deleted from the students? Unpublish
--     its scope (publish window, "إلغاء نشر النطاق") or delete
--     the whole schedule ("حذف الجدول"). Both delete the cloud
--     scope rows; the local draft is untouched.
--   * How does the publisher VERIFY it is really gone? The
--     publish window's "🔍 تحقق من السحابة" button re-reads
--     tim_verify_published_scopes / tim_rep_get_published_scopes
--     and shows, per scope, "منشور ✓" or "غير منشور — تأكدنا
--     من السحابة أنه لا يظهر للطلاب". Unpublish and delete-all
--     toasts are only shown as "verified gone" after that same
--     re-read confirms the scope is absent.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- Rep JWT helper (identical to tim_rep_lecture_manage.sql) ---------
create or replace function public.tim_rep_jwt_email()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.role into v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if v_role = 'Representative' then return lower(v_email); end if;
  return null;
end;
$$;

-- ---- shared fragment validation (same rules as the scoped file) -------
-- Returns NULL when the fragment is valid, else an error string.
create or replace function public.tim_bundle_fragment_error(
  p_scope text,
  p_payload jsonb
)
returns text
language plpgsql
immutable
as $$
declare
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
begin
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return 'invalid schedule scope';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return 'payload must be a JSON object';
  end if;
  if (p_payload ->> 'scope') <> p_scope then
    return 'payload scope does not match the requested scope';
  end if;
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
  if v_kind = 'prac' then
    v_prac := p_payload -> 'prac';
    if v_prac is null or jsonb_typeof(v_prac) <> 'array' or jsonb_array_length(v_prac) <> 1 then
      return 'prac scope payload must carry exactly one group';
    end if;
    if (v_prac -> 0 ->> 'id') <> v_group then
      return 'prac group does not match the scope';
    end if;
    if p_payload -> 'theo' is not null and p_payload -> 'theo' <> '{}'::jsonb then
      return 'prac scope payload must not carry theo data';
    end if;
  else
    v_theo := p_payload -> 'theo';
    if v_theo is null or jsonb_typeof(v_theo) <> 'object' then
      return 'theo scope payload must carry its group';
    end if;
    if (select count(*) from jsonb_object_keys(v_theo)) <> 1 then
      return 'theo scope payload must carry exactly one group';
    end if;
    if not (v_theo ? v_group) then
      return 'theo group does not match the scope';
    end if;
    if p_payload -> 'prac' is not null and p_payload -> 'prac' <> '[]'::jsonb then
      return 'theo scope payload must not carry prac data';
    end if;
  end if;
  return null;
end;
$$;

-- ---- atomic bundle publish (staff code) -------------------------------
create or replace function public.tim_publish_schedule_bundle(
  p_code text,
  p_scopes jsonb,
  p_report jsonb default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_now timestamptz := now();
  v_frag jsonb;
  v_scope text;
  v_err text;
  v_ids text[] := '{}';
  v_verified int := 0;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  if p_scopes is null or jsonb_typeof(p_scopes) <> 'array' or jsonb_array_length(p_scopes) = 0 then
    return jsonb_build_object('ok', false, 'error', 'scopes_required');
  end if;
  -- Validate EVERYTHING first. Nothing is written in this loop,
  -- so a bad fragment aborts the whole bundle with zero rows
  -- touched — that is the atomicity.
  for v_frag in select * from jsonb_array_elements(p_scopes) loop
    v_scope := v_frag ->> 'scope';
    v_err := public.tim_bundle_fragment_error(v_scope, v_frag);
    if v_err is not null then
      return jsonb_build_object('ok', false, 'error', v_err, 'scope', v_scope);
    end if;
    v_ids := array_append(v_ids, v_scope);
  end loop;
  -- All valid: write every scope row + the report row in this
  -- single transaction. Any error here rolls everything back.
  for v_frag in select * from jsonb_array_elements(p_scopes) loop
    insert into public.tim_published_schedule (id, payload, published_by, updated_at)
    values (v_frag ->> 'scope', v_frag, v_role, v_now)
    on conflict (id) do update
      set payload = excluded.payload,
          published_by = excluded.published_by,
          updated_at = excluded.updated_at;
  end loop;
  if p_report is not null and jsonb_typeof(p_report) = 'object' then
    insert into public.tim_published_schedule (id, payload, published_by, updated_at)
    values ('official', p_report, v_role, v_now)
    on conflict (id) do update
      set payload = excluded.payload,
          published_by = excluded.published_by,
          updated_at = excluded.updated_at;
  end if;
  -- Verified inside the same call: re-read the scope rows.
  select count(*) into v_verified from public.tim_published_schedule
   where id = any (v_ids);
  return jsonb_build_object(
    'ok', true, 'version', v_now, 'published_at', v_now,
    'scopes', to_jsonb(v_ids), 'count', array_length(v_ids, 1),
    'published_by', v_role, 'verified', (v_verified = array_length(v_ids, 1))
  );
end;
$$;

-- ---- atomic bundle publish (Representative, JWT) ----------------------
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
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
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

-- ---- atomic delete-all scopes (staff code) ----------------------------
create or replace function public.tim_delete_all_schedule_scopes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_deleted int := 0;
  v_remaining int := 0;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  delete from public.tim_published_schedule where id like 'sched-%';
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_published_schedule
   where id like 'sched-%';
  return jsonb_build_object(
    'ok', true, 'deleted', v_deleted, 'remaining', v_remaining,
    'verified_gone', (v_remaining = 0)
  );
end;
$$;

-- ---- "verify from cloud" read-back (staff code) -----------------------
create or replace function public.tim_verify_published_scopes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_out jsonb;
  v_count int := 0;
  v_version timestamptz;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null or (v_role <> 'Admin' and v_role <> 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required');
  end if;
  select coalesce(jsonb_object_agg(id, jsonb_build_object(
             'published_at', updated_at, 'published_by', published_by)), '{}'::jsonb),
         count(*), max(updated_at)
    into v_out, v_count, v_version
    from public.tim_published_schedule
   where id like 'sched-%';
  return jsonb_build_object('ok', true, 'scopes', v_out, 'count', v_count, 'version', v_version);
end;
$$;

grant execute on function public.tim_bundle_fragment_error(text, jsonb) to anon, authenticated;
grant execute on function public.tim_publish_schedule_bundle(text, jsonb, jsonb) to anon, authenticated;
grant execute on function public.tim_rep_publish_schedule_bundle(jsonb, jsonb) to anon, authenticated;
grant execute on function public.tim_delete_all_schedule_scopes(text) to anon, authenticated;
grant execute on function public.tim_verify_published_scopes(text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; runs last, safe in the SQL Editor).
-- Expect the four functions below.
-- =====================================================================
select proname from pg_proc
 where proname in ('tim_publish_schedule_bundle', 'tim_rep_publish_schedule_bundle',
                   'tim_delete_all_schedule_scopes', 'tim_verify_published_scopes',
                   'tim_bundle_fragment_error')
 order by proname;
