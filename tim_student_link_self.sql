-- =====================================================================
-- TRUST IN MED — Student self-link RPCs (SECOND-ENTRY-FIX3 2026-12-09)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained: safe to
-- run any time, before or after the other pending SQL files. It only
-- ADDS one column + three functions; it changes nothing that already
-- exists. Safe to re-run.
--
-- WHY: a student's رقم القيد link was NEVER persisted server-side at
-- link time. timGoogleLinkStudent saved the link only locally (its
-- cloud leg, tim_google_record_signin, touches last_seen only), and
-- the link reached the cloud ONLY as a side effect of the hash-mirror
-- direct upsert — which needs a live GoTrue JWT and failed silently
-- (42501) whenever the session was dead at code-setup time. The cloud
-- row then kept linked_student_id = NULL while the personal-code hash
-- WAS in the cloud — so every later code-only entry proved the code
-- and then failed with "no-link", and the Google re-link the error
-- demanded looped straight back to code login.
--
-- WHAT:
--   * tim_google_link_self(p_reg_id) — JWT-bound: writes ONLY the
--     caller's own link (email from auth.jwt()), after ownership +
--     code-protection checks. Used at first link + code setup.
--   * tim_google_link_by_code(p_email, p_code, p_reg_id) — SECURITY
--     DEFINER, code-proven: self-heals a never-persisted link on a
--     later code-only entry. REFUSES when an admin unlinked the
--     account (unlinked_at set) — that student re-links via Google.
--   * tim_google_note_unlink(p_code, p_email) — admin-code proved:
--     marks an admin unlink (unlinked_at = now()) so the self-heal
--     can never silently undo it.
-- SECURITY: no hash is ever returned; the code is the authentication
-- for link_by_code, exactly like the existing tim_google_link_for_code
-- read RPC. Role gates and access codes are unchanged.
--
-- RUN ORDER: deploy.sql #15 — after tim_upload_identity.sql (#12),
-- tim_accounts_fix2.sql (#13), tim_schedule_for_me_fix.sql (#14).
-- Until this file runs, the client uses its legacy JWT-bound upsert
-- fallback (link persists whenever a GoTrue session is alive at link
-- time); the self-heal cannot run until this file runs.
-- Do NOT run tim_security_audit_stage2.sql; do NOT re-run
-- tim_my_attendance.sql alone.
-- =====================================================================

-- ---- 0) Column guard --------------------------------------------------
-- FIX 2026-12-09: same failure class as tim_upload_identity.sql
-- (#12, 42P01 on a missing table): ADD COLUMN IF NOT EXISTS does
-- NOT guard a missing table. Guard the ALTER so the file runs
-- even if tim_google_users was never created — the RPCs below
-- then fail closed at call time instead of aborting the run.
do $$
begin
  if to_regclass('public.tim_google_users') is not null then
    alter table public.tim_google_users add column if not exists unlinked_at timestamptz;
  else
    raise notice 'tim_student_link_self: tim_google_users absent — unlinked_at skipped';
  end if;
end $$;

-- ---- 1) JWT-bound self-link (first entry / code setup) ----------------
create or replace function public.tim_google_link_self(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text;
  v_other text;
  v_code text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_email := lower(btrim(v_email));
  v_reg := btrim(coalesce(p_reg_id, ''));
  if v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'regid_required');
  end if;
  select role into v_role from public.tim_google_users where lower(email) = v_email;
  if found and v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- another email already owns this number
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  -- the number carries a personal code on another email's row
  select personal_code_hash into v_code from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email
     and personal_code_hash is not null and btrim(personal_code_hash) <> ''
   limit 1;
  if v_code is not null then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  insert into public.tim_google_users
    (email, role, linked_student_id, active, first_seen, last_seen, updated_at)
  values (v_email, 'Student', v_reg, true, now(), now(), now())
  on conflict (email) do update set
    linked_student_id = excluded.linked_student_id,
    unlinked_at = null,
    last_seen = now(),
    updated_at = now();
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_self(text) to anon, authenticated;

-- ---- 2) Code-proven self-heal (later code-only entry) -----------------
create or replace function public.tim_google_link_by_code(p_email text, p_code text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text;
  v_other text;
  v_code text;
  v_unlinked timestamptz;
  v_role text;
begin
  v_email := lower(btrim(coalesce(p_email, '')));
  v_reg := btrim(coalesce(p_reg_id, ''));
  if v_email = '' or v_reg = '' or p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  -- The proven personal code IS the authentication: no JWT needed.
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  select unlinked_at, role into v_unlinked, v_role
    from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- An admin unlinked this account: the student must re-link via
  -- Google — the code path must never silently undo an admin unlink.
  if v_unlinked is not null then
    return jsonb_build_object('ok', false, 'error', 'unlinked');
  end if;
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  select personal_code_hash into v_code from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email
     and personal_code_hash is not null and btrim(personal_code_hash) <> ''
   limit 1;
  if v_code is not null then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  update public.tim_google_users
     set linked_student_id = v_reg,
         unlinked_at = null,
         last_seen = now(),
         updated_at = now()
   where lower(email) = v_email;
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_by_code(text, text, text) to anon, authenticated;

-- ---- 3) Admin unlink marker -------------------------------------------
create or replace function public.tim_google_note_unlink(p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
begin
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  update public.tim_google_users
     set unlinked_at = now(), updated_at = now()
   where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_google_note_unlink(text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_google_link_self', 'tim_google_link_by_code',
                   'tim_google_note_unlink')
 order by proname;
