-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 12: role publish-path audit.
-- File: tim_role_publish_fix12.sql — RUN ONCE, AFTER all of:
--   tim_upload_identity.sql (Fix 1 — tim_fx1_any_code_role,
--     tim_fx1_resolve_actor), tim_doctor_job_session.sql (Fix C —
--     tim_code_role94, tim_doctor_session_valid),
--     tim_announcements84.sql (§84), tim_announcements_my.sql
--     (Fix 3 — student-scoped announcement list),
--     tim_rep_lecture_manage.sql (Fix 1 — Rep JWT pattern),
--     tim_doctor_plans.sql (§65 — the plans table + read RPC).
-- Idempotent (CREATE OR REPLACE + IF NOT EXISTS throughout).
-- Do NOT run live from Muse — the owner runs this in the dashboard.
-- NEVER re-run an earlier file afterwards: tim_doctor_plans.sql
-- would reinstall the shared-code-only plans gate (FIX A below).
-- Put later changes in a NEW file.
--
-- WHAT THIS FILE FIXES (role publish-path audit 2026-12-10):
--
--   FIX A — Doctor plans publish was BROKEN for every current
--   doctor sign-in. tim_publish_doctor_plans gated on
--   tim_validate_code only, which accepts just the four shared
--   codes. A doctor signs in by job number (session token) or by
--   §67 private code — both were refused with 'invalid_code', so
--   his «خطط محاضرات الغد» stayed local-only with a warning
--   toast and students never saw them. The gate now uses
--   tim_fx1_any_code_role (shared code, §67 code, live session
--   token), and a Doctor caller is BOUND: his plans are forced
--   under his own resolved account name — a Doctor can no longer
--   publish plans under another doctor's name (the old function
--   took p_doctor as free text). Admin / Super Admin still publish
--   for any doctor (they file the profile doctor). A 4-argument
--   overload (p_actor_email) is added so the client's first call
--   stops missing with PGRST202.
--
--   FIX B — Representative announcement publish did not exist.
--   The UI gate (Admin / Super Admin only) and the SQL gate both
--   refused the مندوب, and no Rep RPC existed at all — the Rep
--   could not even READ announcements (no access code, no
--   رقم القيد), so his التعاميم view was always empty. New JWT
--   RPCs (same pattern as tim_rep_upload_lecture): the Rep posts
--   with his Google JWT, the scope is validated server-side
--   (ALL / theo-A / theo-B / prac-1..19 — the same ids as the
--   Admin poster), the sender is stamped from his cloud row, and
--   he lists + deletes ONLY his own announcements (delete checks
--   created_by_role + created_by_email against the JWT email).
--   A created_by_email column is added to tim_announcements for
--   the own-delete check (staff posts leave it NULL).
--
--   FIX C — Doctor announcement READ (NOT fixed here — Fix 11
--   owns it). A doctor signed in by job number holds a session
--   token, and tim_list_announcements gates on tim_validate_code
--   only, so the call answers 'invalid access code' and the
--   Doctor's التعاميم view stays empty even though the sidebar
--   shows it to him. Fix 11 redefines that same function for its
--   A2 leak fix (shared-code students must not read the unscoped
--   list), so this file deliberately does NOT redefine it — the
--   last run would silently drop the other's fix. MERGE this gate
--   patch into Fix 11's version of tim_list_announcements (right
--   after its tim_validate_code check, before the role test):
--     v_role := public.tim_validate_code(trim(p_code));
--     if v_role is null then
--       begin
--         if public.tim_code_role94(trim(p_code)) is not null
--           then v_role := 'Doctor';
--         end if;
--       exception when others then v_role := null;
--       end;
--     end if;
--   Until that merge lands, a job-number Doctor's التعاميم view
--   lists through the old shared-code-only gate. The client
--   already sends the session token; no client change is needed.
--
-- VERIFY (after running, in the SQL Editor):
--   * as a Representative (Google JWT): tim_rep_post_announcement
--     returns {ok:true} and the row appears in
--     tim_rep_list_announcements; a prac-17 announcement is
--     invisible to a prac-3 student via tim_list_my_announcements.
--   * as a job-number Doctor: tim_publish_doctor_plans with the
--     live session token returns {ok:true}; publishing under
--     another doctor's name returns {ok:false,
--     error:'doctor_mismatch'}.
--   * tim_rep_delete_announcement deletes only the caller's own
--     row (another Rep's row → {ok:false,
--     error:'not_found_or_not_yours'}).
-- =====================================================================

-- (No extensions needed: this file calls no pgcrypto function.)

-- ---- shared Rep-JWT helper (identical copy of the definition in
-- tim_rep_upload.sql / tim_rep_lecture_manage.sql, so this file is
-- self-contained; CREATE OR REPLACE keeps them in sync). Returns
-- the caller's verified Representative email (lowercase), or NULL
-- when there is no Google JWT, no row, an inactive row, or a row
-- whose role is anything but 'Representative'.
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

-- ---- FIX B: sender email column (own-delete check) ------------------
-- target_scope is added by tim_announcements_my.sql (Fix 3), but
-- guard it too: this file inserts it, so it must exist even if
-- that file ever runs after this one.
alter table public.tim_announcements
  add column if not exists created_by_email text;
alter table public.tim_announcements
  add column if not exists target_scope text;

-- ---- FIX B: Rep post (JWT, scope-validated) -------------------------
create or replace function public.tim_rep_post_announcement(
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
  v_email text;
  v_name text;
  v_hours int;
  v_id uuid;
  v_expires timestamptz;
  v_scope text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to post announcements');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  -- Same scope ids as the Admin poster (tim_announcement_scope_valid):
  -- inlined here so this file never depends on that helper existing.
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is not null
     and v_scope <> 'ALL'
     and v_scope !~ '^theo-[AB]$'
     and v_scope !~ '^prac-([1-9]|1[0-9])$' then
    return jsonb_build_object('ok', false, 'error', 'invalid target scope');
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email, expires_at, target_scope)
  values (
    trim(p_title),
    trim(p_body),
    coalesce(nullif(btrim(coalesce(v_name, '')), ''), 'المندوب'),
    'Representative',
    v_email,
    now() + make_interval(hours => v_hours),
    v_scope
  )
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', coalesce(v_scope, 'ALL'));
end;
$$;

-- ---- FIX B: Rep list (JWT — every active announcement) --------------
-- A Representative is staff: he sees every active announcement
-- (any scope) so he can manage his own. Expiry purge first, same
-- as the staff list. Returns a bare jsonb array (the
-- tim_list_announcements shape) plus target_scope and
-- created_by_email, which the client needs for the own-delete
-- button.
create or replace function public.tim_rep_list_announcements()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to list announcements');
  end if;
  delete from public.tim_announcements
   where expires_at <= now();
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',              a.id,
               'title',           a.title,
               'body',            a.body,
               'created_by',      a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at',      a.created_at,
               'expires_at',      a.expires_at,
               'target_scope',    coalesce(a.target_scope, 'ALL')
             ) as row_json,
             a.created_at as created_at
        from public.tim_announcements a
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---- FIX B: Rep delete (JWT — own announcements only) ---------------
create or replace function public.tim_rep_delete_announcement(
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_n int;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to delete announcements');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'announcement id is required');
  end if;
  delete from public.tim_announcements
   where id = p_id
     and created_by_role = 'Representative'
     and lower(coalesce(created_by_email, '')) = v_email;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found_or_not_yours');
  end if;
  return jsonb_build_object('ok', true, 'deleted', v_n);
end;
$$;

-- ---- FIX A: doctor plans publish — session/§67 proof + binding -----
-- Same table, same replace semantics, same read path as
-- tim_doctor_plans.sql. The ONLY changes are the gate and the
-- binding: the old tim_validate_code-only gate is replaced by
-- tim_fx1_any_code_role (shared code, §67 private code, live
-- job-number session token), and a Doctor caller publishes ONLY
-- under his own resolved account name (provenance forced, like
-- lecture uploads). Admin / Super Admin still publish for any
-- doctor. An unbound Doctor (shared code, no account) is refused
-- with 'doctor_not_bound' — fail closed, never silently local.
create or replace function public.tim_publish_doctor_plans(
  p_code   text,
  p_doctor text,
  p_plans  jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_actor jsonb;
  v_bound boolean := false;
  v_name text;
  v_now  timestamptz := now();
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_fx1_any_code_role(btrim(p_code));
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  if p_doctor is null or length(btrim(p_doctor)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;
  if p_plans is null or jsonb_typeof(p_plans) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'plans_must_be_array');
  end if;
  if v_role = 'Doctor' then
    v_actor := public.tim_fx1_resolve_actor(btrim(p_code), null);
    if v_actor is null or not coalesce((v_actor ->> 'ok')::boolean, false) then
      return jsonb_build_object('ok', false, 'error', 'invalid_code');
    end if;
    v_bound := coalesce((v_actor ->> 'bound')::boolean, false);
    v_name := nullif(btrim(coalesce(v_actor ->> 'name', '')), '');
    if not v_bound or v_name is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_not_bound');
    end if;
    if lower(btrim(p_doctor)) <> lower(v_name) then
      return jsonb_build_object('ok', false, 'error', 'doctor_mismatch');
    end if;
    -- Force the stored name to the resolved account name, whatever
    -- the client claimed (provenance cannot be spoofed).
    p_doctor := v_name;
  end if;
  insert into public.tim_doctor_plans (doctor_name, plans, updated_at)
  values (btrim(p_doctor), p_plans, v_now)
  on conflict (doctor_name) do update
    set plans = excluded.plans, updated_at = excluded.updated_at;
  return jsonb_build_object(
    'ok', true,
    'doctor', btrim(p_doctor),
    'count', jsonb_array_length(p_plans),
    'updated_at', v_now
  );
end;
$$;

-- 42P13 fix (2026-12-10): the live database's 4-argument overload of
-- tim_publish_doctor_plans carries a parameter default, and CREATE OR
-- REPLACE cannot remove a parameter default — drop it first, then
-- recreate it below without the default.
drop function if exists public.tim_publish_doctor_plans(text, text, jsonb, text);

-- 4-argument overload (actor email hint, like the upload RPC):
-- the client's first call sends 4 keys. No default on the 4th
-- parameter, so a 3-argument call still resolves to the canonical
-- function above without ambiguity.
create or replace function public.tim_publish_doctor_plans(
  p_code text,
  p_doctor text,
  p_plans jsonb,
  p_actor_email text
)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select public.tim_publish_doctor_plans(p_code, p_doctor, p_plans);
$$;

-- ---- NOT IN THIS FILE (Fix 11 merge — see header): the staff
-- announcement list (tim_list_announcements) is NOT redefined here.
-- Fix 11 owns that function (its A2 leak fix re-scopes it), and a
-- Doctor session token must be accepted by its gate too. The exact
-- gate patch to merge into Fix 11's version is in this file's
-- header; until it lands, a job-number Doctor's التعاميم view
-- lists through the old shared-code-only gate.
grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_post_announcement(text, text, int, text) to anon, authenticated;
grant execute on function public.tim_rep_list_announcements() to anon, authenticated;
grant execute on function public.tim_rep_delete_announcement(uuid) to anon, authenticated;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_publish_doctor_plans(text, text, jsonb, text) to anon, authenticated;
