-- ============================================================================
-- REGID-BINDING 2026-12-07 — OWNER-ONLY SQL. DO NOT RUN until the owner
-- runs it in the Supabase SQL Editor (Dashboard > SQL Editor).
--
-- Server-side backstop for the client rule "one رقم القيد = one Google
-- account, forever". The client already enforces this
-- (timGoogleClaimRegId + the timGoogleSaveUser backstop), so the app is
-- protected even BEFORE this file is run. Run this file to enforce the
-- same rule inside the database, so no client — not even a tampered one —
-- can ever link one رقم القيد to two Google emails.
--
-- RUN ORDER: after tim_doctor_job_email.sql (it also refreshes the
-- tim_google_* lookup RPCs). No other file is required first.
-- ============================================================================

-- 0) DIAGNOSTIC — run this FIRST, before step 1:
--    Any رقم القيد already linked to more than one email?
--    If it returns rows, the owner must decide which email keeps each
--    number (this includes the 4 duplicate registration numbers in the
--    college roster) and unlink the others BEFORE step 1, or step 1
--    will fail on those rows.
--
--    select linked_student_id, count(*) as emails,
--           string_agg(email, ', ') as owners
--      from public.tim_google_users
--     where linked_student_id is not null
--       and linked_student_id <> ''
--     group by linked_student_id
--    having count(*) > 1;

-- 1) One رقم القيد per Google account, enforced by the database.
--    A second link attempt fails with a unique-violation instead of
--    silently overwriting the first owner's link. Unlinked rows
--    (NULL / '') are not affected.
create unique index if not exists tim_google_users_linked_student_id_unique
  on public.tim_google_users (linked_student_id)
  where linked_student_id is not null
    and linked_student_id <> '';

-- 2) Atomic claim RPC: links a رقم القيد to one email, and refuses
--    when another email already owns it. The check and the write
--    happen in one transaction, so two simultaneous claims cannot
--    both succeed.
create or replace function public.tim_google_link_regid(p_email text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner text;
  v_email text := lower(trim(p_email));
  v_reg   text := trim(p_reg_id);
begin
  if v_email = '' or v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'empty');
  end if;
  select email into v_owner
    from public.tim_google_users
   where linked_student_id = v_reg
     and lower(email) <> v_email
   limit 1;
  if v_owner is not null then
    return jsonb_build_object('ok', false, 'error', 'taken', 'owner', v_owner);
  end if;
  update public.tim_google_users
     set linked_student_id = v_reg,
         last_seen = now()
   where lower(email) = v_email;
  if not found then
    insert into public.tim_google_users
      (email, role, linked_student_id, active, first_seen, last_seen)
    values (v_email, 'Student', v_reg, true, now(), now());
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

-- 3) Let the app call the RPC (same roles as the other tim_google_* RPCs).
grant execute on function public.tim_google_link_regid(text, text)
  to anon, authenticated;

-- 4) PROOF QUERY (run after steps 1–3):
--    select public.tim_google_link_regid('student-a@example.com', '27120034');
--      -> {"ok": true}
--    select public.tim_google_link_regid('student-b@example.com', '27120034');
--      -> {"ok": false, "error": "taken", "owner": "student-a@example.com"}
--    (Use two real test emails, then delete the test rows afterwards.)
