-- =====================================================================
-- TRUST IN MED — Fix 14 server patch: let a Representative row hold
-- a student link (tim_fix14_rep_link.sql)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained and
-- safe to re-run: it only redefines two functions (CREATE OR REPLACE)
-- and re-grants them; it changes nothing else. Do NOT run any other
-- file with it. Verify with the read-only query at the end.
--
-- WHY (proven live on the owner's phone 2026-12-10 21:20–21:41 +03):
-- The owner's cloud row is role = Representative (he is BOTH a
-- linked student, 27120034, AND the مندوب) and carries NO student
-- link. BOTH link RPCs refused non-Student roles:
--   tim_google_link_by_code  -> { ok:false, error:"forbidden" }
--   tim_google_link_self     -> { ok:false, error:"forbidden" }
-- so the code-proven self-heal could NEVER re-establish his link:
-- he entered his correct personal code TWICE in the re-link dialog
-- and both attempts failed — the client mislabelled "forbidden" as
-- «تعذّر إعادة الربط — تحقق من الإنترنت» while the browser was
-- online. The client fix (Fix 14, index.html) now routes saved
-- accounts to the code-only page, never to رقم القيد, and enters
-- the cloud-verified role — but the code-only heal still needs THIS
-- patch, or the owner's code-only entry fails honestly with
-- "no-link" (no loop, but no entry either).
--
-- WHAT CHANGES (and nothing else):
--   1. tim_google_link_by_code: the role guard now allows
--      'Student' AND 'Representative' (was Student only). A Rep
--      who is also a student may link his own رقم القيد.
--   2. tim_google_link_by_code: the admin-unlink check (unlinked_at)
--      now runs BEFORE the role guard, so an admin-unlinked Rep gets
--      the honest 'unlinked' error instead of 'forbidden'.
--   3. tim_google_link_self: the same role-guard relaxation
--      (Student + Representative). The JWT-bound path still clears
--      an admin unlink marker by design (a Google-proven re-link),
--      and the upsert still never changes the row's role.
-- WHAT DOES NOT CHANGE: bad_code / not_found / taken /
-- code_protected / auth_required / regid_required checks, the
-- code-proven authentication, the ownership guards, and
-- tim_google_note_unlink. Admin / Super Admin / Doctor rows are
-- still refused ('forbidden') — add 'Admin' to the IN list the
-- same way if an Admin who is also a student ever needs a link.
--
-- RUN ORDER: Fix 14 SQL #22 — after the Fix 14 client push lands.
-- The client fix alone stops the رقم القيد loop; this file makes
-- the code-only re-link actually succeed for the owner.
-- =====================================================================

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
  -- FIX14: a Representative who is also a student may link his own
  -- رقم القيد (was Student only — the owner's Rep row got
  -- 'forbidden' on every re-link attempt).
  if found and v_role not in ('Student', 'Representative') then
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
  -- FIX14: the admin-unlink check runs BEFORE the role guard, so an
  -- admin-unlinked Rep gets the honest 'unlinked' error instead of
  -- 'forbidden' — the code path must never silently undo an admin
  -- unlink, and the admin must be able to tell the two apart.
  if v_unlinked is not null then
    return jsonb_build_object('ok', false, 'error', 'unlinked');
  end if;
  -- FIX14: a Representative who is also a student may link his own
  -- رقم القيد (was Student only — the owner's Rep row got
  -- 'forbidden' on every re-link attempt, mislabelled by the client
  -- as an internet error).
  if v_role not in ('Student', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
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

-- ---- verification (read-only; Supabase shows only the last result) --
-- Expect both functions present. Behaviour check (do NOT run with a
-- real code): calling tim_google_link_by_code with a wrong code must
-- return bad_code (proves the function is the new one and the code
-- proof still runs first); a Representative row with a correct code
-- and a free رقم القيد must return ok:true (proves the guard change).
select proname from pg_proc
 where proname in ('tim_google_link_self', 'tim_google_link_by_code')
 order by proname;
