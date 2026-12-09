-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 6 (Admin / Super Admin tools):
-- tim_admin_tools_fix6.sql
--
-- RUN ORDER (owner runs in Supabase Dashboard > SQL Editor):
--   17) THIS FILE — run once, AFTER #16 tim_student_plans_fix5.sql.
--   Idempotent; safe to re-run. Do NOT run from any agent session.
--   NEVER re-run tim_attendance_register_scope.sql (#6) afterwards:
--   it would redefine tim_get_attendance to the UNSCOPED form and
--   silently reopen the doctor attendance leak (audit §3 #47).
--   NEVER re-run tim_accounts_fix2.sql (#13) afterwards: it would
--   redefine tim_students_sync to the upsert-only form and silently
--   drop the active/delete propagation below.
--
-- WHY (admin-tools audit — 11 BROKEN + 13 PARTIAL, 50 flows):
--   * Deleted/disabled students stayed in the cloud roster:
--     tim_students_sync was upsert-only (no DELETE branch) and the
--     client skipped active===false rows, so a "deleted" student
--     could still verify by رقم القيد on any device (§1 #8/#9).
--   * The AI handed ANY doctor ANY student's attendance: the server
--     tim_get_attendance returned the whole register (limit 5000)
--     to any Doctor code with no subject/group scoping, bypassing
--     the attendance-sheets portal gate that blocks doctors (§3 #47).
--   * The audit log had no cloud read-back (local list only), and a
--     Google-only admin (no session code) could not mirror entries
--     at all (§1 #30).
--   * Doctor lecture confirmations existed only on one device
--     (localStorage), so no doctor or admin ever saw them (§1 #27).
--
-- WHAT THIS FILE ADDS (no role-gate change, no code change):
--   * tim_students.active boolean (default true) + a REDEFINED
--     tim_students_sync(p_code, p_rows) that honours it: a row
--     carrying 'active': false is stored deactivated (and a row
--     carrying 'active': true reactivates); a row WITHOUT the key
--     preserves the stored value, so old clients can never
--     resurrect a disabled student by syncing. Same stale-guard,
--     same shape, same grants as the Fix 2 (A18) version.
--   * tim_admin_delete_student(p_code, p_reg_id, p_actor_email)
--     — SA/Admin code, or a Representative Google JWT. Deletes the
--     tim_students row AND revokes the student's entry: every
--     tim_google_users row linked to that رقم القيد is deactivated
--     (active=false) with its link and personal-code hash cleared,
--     so code entry and Google entry both stop. Returns
--     {ok, deleted_roster, links_revoked, verified_gone} — the
--     server re-reads the roster AND the links after the delete,
--     so 'verified_gone' is cloud truth. Every delete is written
--     to tim_audit_log. Results and attendance history are NOT
--     deleted (audit trail); the student simply cannot enter.
--   * tim_admin_set_student_active(p_code, p_reg_id, p_active,
--     p_actor_email) — same auth; flips the active flag with a
--     verified re-read. This is the disable/enable path.
--   * tim_get_attendance(p_code, p_subject) REDEFINED with doctor
--     scoping (same signature, same return shape). Super Admin /
--     Admin codes still receive the full register. A Doctor now
--     receives ONLY his own sheets: his subjects and groups come
--     from the server-proven bound identity (job-number session
--     token or §67 private code, resolved by
--     tim_fx1_resolve_actor — subjects + prac/theo groups), with a
--     Google-row subject fallback. A Doctor holding ONLY the
--     shared Doctor code proves "a doctor" but not WHICH doctor,
--     so he receives an EMPTY register (fail closed) — exactly like
--     a Student or Representative code. The client AI refuses
--     named-student attendance for such a doctor with an honest
--     message; a bound doctor (job number / §67 / Google) gets his
--     scoped register. p_subject still filters when given.
--   * tim_list_audit(p_code, p_limit) — SA/Admin code only;
--     recent tim_audit_log rows (newest first, max 100) for the
--     Coordination Center audit tab's cloud read-back.
--   * tim_log_audit_jwt(p_action, p_details) — JWT-only mirror
--     for a Google-signed-in staff member with no session code:
--     the actor (role/name/email) is stamped server-side from the
--     JWT + tim_google_users row; an unknown email is refused.
--   * tim_lecture_confirmations + tim_confirm_lecture /
--     tim_list_confirmations — doctor confirmations in the cloud.
--     A lecture is keyed by its NATURAL key
--     (subject|day|start_time|target_group), which is stable across
--     devices (local activity ids are not). A doctor confirms only
--     AS HIMSELF (name proven by his session/JWT); an Admin/Super
--     Admin may record a confirmation ON BEHALF of a named doctor,
--     and the row says so (recorded_by) — never "the doctor
--     confirmed" when he did not. tim_list_confirmations returns
--     all rows to SA/Admin/Rep, and only his own rows to a doctor.
--
-- CLIENT (index.html, Fix 6): the Students view delete/toggle/edit
--   call these RPCs and toast cloud-verified success only after the
--   server's verified re-read; رقم القيد verification refuses a
--   disabled student by name; the Coordination Center publishes
--   through the real publish/announcement/confirmation paths with
--   cloud-verified proof; the AI answers a doctor only about his
--   own groups' attendance; the audit tab reads the cloud log.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- 1) tim_students.active ------------------------------------------
alter table public.tim_students
  add column if not exists active boolean not null default true;

-- ---- 2) tim_students_sync — A18 + active ------------------------------
-- Same contract as tim_accounts_fix2.sql A18 (stale-guard,
-- preserve-on-null gender, saved/skipped counts), plus: a row that
-- carries 'active' applies it; a row without the key preserves the
-- stored value (old clients can never resurrect a disabled student).
create or replace function public.tim_students_sync(
  p_code text, p_rows jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_row jsonb;
  v_saved int := 0;
  v_skipped int := 0;
  v_reg text;
  v_incoming_ts timestamptz;
  v_stored_ts timestamptz;
  v_stored_gender text;
  v_active boolean;
  v_has_active boolean;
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
    if v_reg = '' then continue; end if;
    v_has_active := (v_row ? 'active');
    v_active := true;
    if v_has_active then
      begin
        v_active := (v_row ->> 'active')::boolean;
      exception when others then
        v_has_active := false; -- unparseable: preserve stored value
        v_active := true;
      end;
    end if;
    v_incoming_ts := null;
    begin
      v_incoming_ts := nullif(btrim(coalesce(v_row ->> 'updated_at', '')), '')::timestamptz;
    exception when others then
      v_incoming_ts := null;
    end;
    if v_incoming_ts is not null then
      select updated_at, gender into v_stored_ts, v_stored_gender
        from public.tim_students where reg_id = v_reg;
      if found and v_stored_ts is not null and v_incoming_ts < v_stored_ts then
        v_skipped := v_skipped + 1;
        continue;
      end if;
    end if;
    insert into public.tim_students (reg_id, name, group_name, theo_group, prac_group, batch, gender, active, updated_at)
    values (v_reg,
            btrim(coalesce(v_row ->> 'name', '')),
            nullif(btrim(coalesce(v_row ->> 'group_name', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'theo_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'prac_group', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'batch', '')), ''),
            nullif(btrim(coalesce(v_row ->> 'gender', '')), ''),
            coalesce(v_active, true),
            coalesce(v_incoming_ts, now()))
    on conflict (reg_id) do update set
      name = excluded.name, group_name = excluded.group_name,
      theo_group = excluded.theo_group, prac_group = excluded.prac_group,
      batch = excluded.batch,
      gender = coalesce(excluded.gender, public.tim_students.gender),
      -- FIX6: an explicit active flag applies; an absent key keeps
      -- the stored value (a stale full-roster sync from an old
      -- client must never re-activate a disabled student).
      active = case when v_has_active then excluded.active else public.tim_students.active end,
      updated_at = excluded.updated_at;
    v_saved := v_saved + 1;
  end loop;
  return jsonb_build_object('ok', true, 'saved', v_saved, 'skipped', v_skipped);
end;
$$;
grant execute on function public.tim_students_sync(text, jsonb) to anon, authenticated;

-- ---- shared staff auth for the student admin RPCs --------------------
-- Returns 'Super Admin' / 'Admin' for a valid staff code, or
-- 'Representative' for a Representative Google JWT, else NULL.
create or replace function public.tim_fix6_student_admin_auth(
  p_code text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_jwt_email text;
  v_g_role text;
begin
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then return v_role; end if;
  end if;
  v_jwt_email := nullif(auth.jwt() ->> 'email', '');
  if v_jwt_email is not null then
    select g.role into v_g_role from public.tim_google_users g
     where g.active and lower(g.email) = lower(v_jwt_email)
     limit 1;
    if v_g_role = 'Representative' then return 'Representative'; end if;
  end if;
  return null;
end;
$$;
grant execute on function public.tim_fix6_student_admin_auth(text) to anon, authenticated;

-- ---- 3) delete a student from the cloud roster + revoke entry --------
create or replace function public.tim_admin_delete_student(
  p_code text,
  p_reg_id text,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth text;
  v_reg text;
  v_nozero text;
  v_deleted int := 0;
  v_links int := 0;
  v_gone boolean := false;
  v_actor_email text;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  v_auth := public.tim_fix6_student_admin_auth(p_code);
  if v_auth is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_reg := btrim(p_reg_id);
  v_nozero := ltrim(v_reg, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  -- The roster row itself.
  delete from public.tim_students
   where reg_id = v_reg or reg_id = v_nozero;
  get diagnostics v_deleted = row_count;
  -- Revoke entry: every Google account linked to this رقم القيد is
  -- deactivated, unlinked, and its personal-code hash cleared, so
  -- neither code entry nor Google entry can open the page again.
  -- (tim_validate_student_code already refuses inactive accounts.)
  update public.tim_google_users
     set active = false,
         linked_student_id = null,
         personal_code_hash = null,
         updated_at = now()
   where linked_student_id = v_reg or linked_student_id = v_nozero;
  get diagnostics v_links = row_count;
  -- Verified-gone proof: re-read the roster AND the links.
  select (not exists (select 1 from public.tim_students s
                       where s.reg_id = v_reg or s.reg_id = v_nozero))
     and (not exists (select 1 from public.tim_google_users g
                       where (g.linked_student_id = v_reg or g.linked_student_id = v_nozero)
                         and g.personal_code_hash is not null))
    into v_gone;
  v_actor_email := nullif(auth.jwt() ->> 'email', '');
  if v_actor_email is null then v_actor_email := nullif(btrim(coalesce(p_actor_email, '')), ''); end if;
  begin
    insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
    values ('DELETE_STUDENT',
            'حذف الطالب رقم القيد ' || v_reg || ' من السجل السحابي وإلغاء ربطه/رمزه (' || v_deleted || ' سجل، ' || v_links || ' حساب)',
            v_auth, null, v_actor_email);
  exception when others then
    null; -- the audit mirror must never fail the delete
  end;
  return jsonb_build_object(
    'ok', true, 'deleted_roster', v_deleted, 'links_revoked', v_links,
    'verified_gone', v_gone
  );
end;
$$;
grant execute on function public.tim_admin_delete_student(text, text, text) to anon, authenticated;

-- ---- 4) disable / enable a student (active flag, verified) -----------
create or replace function public.tim_admin_set_student_active(
  p_code text,
  p_reg_id text,
  p_active boolean,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth text;
  v_reg text;
  v_nozero text;
  v_found boolean := false;
  v_now boolean;
  v_actor_email text;
begin
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  if p_active is null then
    return jsonb_build_object('ok', false, 'error', 'active_required');
  end if;
  v_auth := public.tim_fix6_student_admin_auth(p_code);
  if v_auth is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_reg := btrim(p_reg_id);
  v_nozero := ltrim(v_reg, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  update public.tim_students
     set active = p_active, updated_at = now()
   where reg_id = v_reg or reg_id = v_nozero;
  v_found := found;
  if not v_found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select active into v_now from public.tim_students
   where reg_id = v_reg or reg_id = v_nozero limit 1;
  v_actor_email := nullif(auth.jwt() ->> 'email', '');
  if v_actor_email is null then v_actor_email := nullif(btrim(coalesce(p_actor_email, '')), ''); end if;
  begin
    insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
    values (case when p_active then 'ENABLE_STUDENT' else 'DISABLE_STUDENT' end,
            'رقم القيد ' || v_reg || ' -> ' || case when p_active then 'مفعّل' else 'معطّل' end,
            v_auth, null, v_actor_email);
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true, 'active', v_now, 'verified', (v_now = p_active));
end;
$$;
grant execute on function public.tim_admin_set_student_active(text, text, boolean, text) to anon, authenticated;

-- ---- 5) tim_get_attendance — doctor-scoped (FIX6) ---------------------
-- Same signature and return shape as tim_attendance_register_scope.sql
-- (#6): [{subject, kind, grp, lecture_key, session_date, payload}].
-- Super Admin / Admin: the full register (subject filter applies).
-- Doctor: ONLY his own sheets — subjects + groups from the
-- server-proven bound identity (job-number session token or §67
-- private code, via tim_fx1_resolve_actor), with a Google-row
-- subject fallback. A Doctor holding only the shared Doctor code
-- proves "a doctor" but not WHICH doctor: he gets an EMPTY register
-- (fail closed), exactly like Student / Representative / invalid.
-- If the resolver itself is unavailable, fail closed to empty —
-- never leak the register on an error path.
create or replace function public.tim_get_attendance(
  p_code    text,
  p_subject text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_role  text;
  v_bound boolean := false;
  v_subjects text[] := '{}'::text[];
  v_prac text[] := '{}'::text[];
  v_theo text[] := '{}'::text[];
  v_name text;
  v_email text;
  v_g_subject text;
  v_items jsonb;
begin
  begin
    v_actor := public.tim_fx1_resolve_actor(btrim(coalesce(p_code, '')), null);
  exception when others then
    return '[]'::jsonb;
  end;
  if not coalesce((v_actor ->> 'ok')::boolean, false) then
    return '[]'::jsonb;
  end if;
  v_role := v_actor ->> 'record_role';
  if v_role in ('Super Admin', 'Admin') then
    select coalesce(jsonb_agg(row_json order by session_date, subject, kind, grp, lecture_key), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'subject',      s.subject,
                 'kind',         s.kind,
                 'grp',          s.grp,
                 'lecture_key',  s.lecture_key,
                 'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
                 'payload',      s.payload
               ) as row_json,
               s.session_date as session_date,
               s.subject as subject, s.kind as kind, s.grp as grp, s.lecture_key as lecture_key
          from public.tim_attendance_sheets s
         where p_subject is null or s.subject = p_subject
         order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
         limit 5000
      ) q;
    return v_items;
  end if;
  if v_role <> 'Doctor' then
    return '[]'::jsonb;
  end if;
  -- Doctor: a bound identity is REQUIRED. The shared Doctor code
  -- alone cannot say which doctor is asking, so it opens nothing.
  v_bound := coalesce((v_actor ->> 'bound')::boolean, false);
  if not v_bound then
    return '[]'::jsonb;
  end if;
  -- Subjects: the bound session/account subjects first.
  begin
    select coalesce(array_agg(x), '{}'::text[]) into v_subjects
      from jsonb_array_elements_text(coalesce(v_actor -> 'bound_subjects', '[]'::jsonb)) as x;
  exception when others then
    v_subjects := '{}'::text[];
  end;
  -- Groups: already normalised ('05' -> '5') by the resolver.
  begin
    select coalesce(array_agg(x), '{}'::text[]) into v_prac
      from jsonb_array_elements_text(coalesce(v_actor -> 'prac_groups', '[]'::jsonb)) as x;
  exception when others then
    v_prac := '{}'::text[];
  end;
  begin
    select coalesce(array_agg(x), '{}'::text[]) into v_theo
      from jsonb_array_elements_text(coalesce(v_actor -> 'theo_groups', '[]'::jsonb)) as x;
  exception when others then
    v_theo := '{}'::text[];
  end;
  -- Fallback subject: the doctor's Google row (by proven email,
  -- else by bound name). Never a client string.
  if coalesce(array_length(v_subjects, 1), 0) = 0 then
    v_name := v_actor ->> 'name';
    v_email := v_actor ->> 'email';
    begin
      if v_email is not null and v_email <> '' then
        select g.subject into v_g_subject from public.tim_google_users g
         where g.active and g.role = 'Doctor' and lower(g.email) = lower(v_email) limit 1;
      end if;
      if v_g_subject is null and v_name is not null and v_name <> '' then
        select g.subject into v_g_subject from public.tim_google_users g
         where g.active and g.role = 'Doctor'
           and lower(btrim(coalesce(g.name, ''))) = lower(btrim(v_name)) limit 1;
      end if;
    exception when others then
      v_g_subject := null;
    end;
    if v_g_subject is not null and btrim(v_g_subject) <> '' then
      v_subjects := array[btrim(v_g_subject)];
    end if;
  end if;
  if coalesce(array_length(v_subjects, 1), 0) = 0
     or (coalesce(array_length(v_prac, 1), 0) = 0
         and coalesce(array_length(v_theo, 1), 0) = 0) then
    -- No provable subjects, or no provable groups: fail closed.
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by session_date, subject, kind, grp, lecture_key), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'subject',      s.subject,
               'kind',         s.kind,
               'grp',          s.grp,
               'lecture_key',  s.lecture_key,
               'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
               'payload',      s.payload
             ) as row_json,
             s.session_date as session_date,
             s.subject as subject, s.kind as kind, s.grp as grp, s.lecture_key as lecture_key
        from public.tim_attendance_sheets s
       where (p_subject is null or s.subject = p_subject)
         and s.subject = any (v_subjects)
         and ((s.kind = 'prac' and public.tim_fx1_norm_group(s.grp) = any (v_prac))
           or (s.kind = 'theo' and public.tim_fx1_norm_group(s.grp) = any (v_theo)))
       order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
       limit 5000
    ) q;
  return v_items;
end;
$$;
grant execute on function public.tim_get_attendance(text, text) to anon, authenticated;

-- ---- 6) cloud audit read-back -----------------------------------------
create or replace function public.tim_list_audit(
  p_code text,
  p_limit int default 100
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_lim int;
  v_items jsonb;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_lim := least(greatest(coalesce(p_limit, 100), 1), 100);
  select coalesce(jsonb_agg(row_json order by created_at desc, id desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'action', a.action, 'details', coalesce(a.details, ''),
               'actor_role', coalesce(a.actor_role, ''), 'actor_name', coalesce(a.actor_name, ''),
               'actor_email', coalesce(a.actor_email, ''),
               'created_at', to_char(a.created_at, 'YYYY-MM-DD"T"HH24:MI:SS')
             ) as row_json,
             a.created_at as created_at, a.id as id
        from public.tim_audit_log a
       order by a.created_at desc, a.id desc
       limit v_lim
    ) q;
  return jsonb_build_object('ok', true, 'entries', v_items);
end;
$$;
grant execute on function public.tim_list_audit(text, int) to anon, authenticated;

-- ---- 7) JWT audit mirror (Google-only staff, no session code) ---------
create or replace function public.tim_log_audit_jwt(
  p_action text,
  p_details text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_role text;
begin
  if p_action is null or length(btrim(p_action)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'action_required');
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select g.name, g.role into v_name, v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values (btrim(p_action), nullif(btrim(coalesce(p_details, '')), ''),
          v_role, v_name, lower(v_email));
  begin
    delete from public.tim_audit_log
     where created_at < now() - interval '180 days';
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_log_audit_jwt(text, text) to anon, authenticated;

-- ---- 8) doctor lecture confirmations in the cloud ---------------------
create table if not exists public.tim_lecture_confirmations (
  id             bigserial primary key,
  lecture_key    text not null,  -- natural key: subject|day|start_time|target_group
  subject        text not null default '',
  day            text not null default '',
  start_time     text not null default '',
  target_group   text not null default '',
  doctor_name    text not null,  -- server-proven for doctors; named by admin on-behalf
  doctor_email   text,
  status         text not null check (status in ('Confirmed', 'ChangeRequested')),
  note           text,
  recorded_by    text not null default '', -- 'Doctor' | 'Super Admin' | 'Admin' (+ ' (نيابة)' for on-behalf)
  recorded_by_email text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (lecture_key, doctor_name)
);
alter table public.tim_lecture_confirmations enable row level security;
-- No policies: RPC-only by design (SECURITY DEFINER below).
create index if not exists tim_lecture_confirmations_key_idx
  on public.tim_lecture_confirmations (lecture_key);
create index if not exists tim_lecture_confirmations_doctor_idx
  on public.tim_lecture_confirmations (lower(doctor_name));

-- Confirm (or re-confirm) one lecture. A doctor confirms only AS
-- HIMSELF — his name comes from his session/JWT, never the client.
-- An Admin/Super Admin records ON BEHALF of a named doctor, and the
-- row says so. Returns the stored row + a verified re-read.
create or replace function public.tim_confirm_lecture(
  p_code text,
  p_lecture_key text,
  p_subject text,
  p_day text,
  p_start_time text,
  p_target_group text,
  p_status text,
  p_note text default null,
  p_doctor_name text default null,
  p_actor_email text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_role text;
  v_bound boolean := false;
  v_jwt_email text;
  v_g_name text;
  v_g_role text;
  v_doctor_name text;
  v_doctor_email text;
  v_recorded_by text;
  v_recorded_email text;
  v_key text;
  v_row public.tim_lecture_confirmations%rowtype;
begin
  if p_lecture_key is null or length(btrim(p_lecture_key)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'lecture_required');
  end if;
  if p_status is null or p_status not in ('Confirmed', 'ChangeRequested') then
    return jsonb_build_object('ok', false, 'error', 'status_required');
  end if;
  v_key := btrim(p_lecture_key);
  v_recorded_email := nullif(auth.jwt() ->> 'email', '');
  if v_recorded_email is null then v_recorded_email := nullif(btrim(coalesce(p_actor_email, '')), ''); end if;
  -- Path 1: a staff code. SA/Admin record ON BEHALF of a named
  -- doctor (the name is required); a Doctor code alone cannot
  -- prove which doctor, so it opens nothing here.
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      if p_doctor_name is null or length(btrim(p_doctor_name)) = 0 then
        return jsonb_build_object('ok', false, 'error', 'doctor_required');
      end if;
      v_doctor_name := btrim(p_doctor_name);
      v_doctor_email := null;
      v_recorded_by := v_role || ' (نيابة)';
    else
      -- A doctor code / session token / §67 code: resolve the
      -- bound identity; the name is server-proven.
      begin
        v_actor := public.tim_fx1_resolve_actor(btrim(p_code), p_actor_email);
      exception when others then
        v_actor := null;
      end;
      if v_actor is not null and coalesce((v_actor ->> 'ok')::boolean, false)
         and (v_actor ->> 'record_role') = 'Doctor'
         and coalesce((v_actor ->> 'bound')::boolean, false)
         and v_actor ->> 'name' is not null and length(btrim(v_actor ->> 'name')) > 0 then
        v_doctor_name := btrim(v_actor ->> 'name');
        v_doctor_email := nullif(v_actor ->> 'email', '');
        v_recorded_by := 'Doctor';
      else
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
    end if;
  end if;
  -- Path 2: no usable code — a Google JWT doctor confirms himself.
  if v_doctor_name is null then
    v_jwt_email := nullif(auth.jwt() ->> 'email', '');
    if v_jwt_email is null then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    select g.name, g.role into v_g_name, v_g_role from public.tim_google_users g
     where g.active and lower(g.email) = lower(v_jwt_email)
     limit 1;
    if not found or v_g_role <> 'Doctor' or v_g_name is null or length(btrim(v_g_name)) = 0 then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_doctor_name := btrim(v_g_name);
    v_doctor_email := lower(v_jwt_email);
    v_recorded_by := 'Doctor';
  end if;
  insert into public.tim_lecture_confirmations
    (lecture_key, subject, day, start_time, target_group,
     doctor_name, doctor_email, status, note, recorded_by, recorded_by_email, updated_at)
  values (v_key,
          btrim(coalesce(p_subject, '')), btrim(coalesce(p_day, '')),
          btrim(coalesce(p_start_time, '')), btrim(coalesce(p_target_group, '')),
          v_doctor_name, v_doctor_email, p_status,
          nullif(btrim(coalesce(p_note, '')), ''),
          v_recorded_by, v_recorded_email, now())
  on conflict (lecture_key, doctor_name) do update set
    subject = excluded.subject, day = excluded.day,
    start_time = excluded.start_time, target_group = excluded.target_group,
    doctor_email = coalesce(excluded.doctor_email, public.tim_lecture_confirmations.doctor_email),
    status = excluded.status, note = excluded.note,
    recorded_by = excluded.recorded_by,
    recorded_by_email = excluded.recorded_by_email,
    updated_at = now()
  returning * into v_row;
  -- Verified re-read: the stored row must match what was sent.
  select * into v_row from public.tim_lecture_confirmations
   where lecture_key = v_key and doctor_name = v_doctor_name;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'verify_failed');
  end if;
  return jsonb_build_object(
    'ok', true, 'status', v_row.status, 'doctor_name', v_row.doctor_name,
    'recorded_by', v_row.recorded_by, 'updated_at', to_char(v_row.updated_at, 'YYYY-MM-DD"T"HH24:MI:SS'),
    'verified', (v_row.status = p_status)
  );
end;
$$;
grant execute on function public.tim_confirm_lecture(text, text, text, text, text, text, text, text, text, text) to anon, authenticated;

-- List confirmations. SA/Admin/Rep see all; a doctor sees only
-- his own rows (name proven by session/JWT).
create or replace function public.tim_list_confirmations(
  p_code text,
  p_limit int default 200
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_role text;
  v_name text;
  v_jwt_email text;
  v_g_name text;
  v_g_role text;
  v_lim int;
  v_items jsonb;
begin
  v_role := null;
  v_name := null;
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      v_name := null; -- all rows
    else
      begin
        v_actor := public.tim_fx1_resolve_actor(btrim(p_code), null);
      exception when others then
        v_actor := null;
      end;
      if v_actor is not null and coalesce((v_actor ->> 'ok')::boolean, false)
         and (v_actor ->> 'record_role') = 'Doctor'
         and coalesce((v_actor ->> 'bound')::boolean, false) then
        v_role := 'Doctor';
        v_name := btrim(v_actor ->> 'name');
      else
        v_role := null;
      end if;
    end if;
  end if;
  if v_role is null then
    v_jwt_email := nullif(auth.jwt() ->> 'email', '');
    if v_jwt_email is not null then
      select g.name, g.role into v_g_name, v_g_role from public.tim_google_users g
       where g.active and lower(g.email) = lower(v_jwt_email)
       limit 1;
      if found and v_g_role = 'Representative' then
        v_role := 'Representative'; v_name := null;
      elsif found and v_g_role = 'Doctor' then
        v_role := 'Doctor'; v_name := btrim(v_g_name);
      end if;
    end if;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_lim := least(greatest(coalesce(p_limit, 200), 1), 200);
  select coalesce(jsonb_agg(row_json order by updated_at desc, id desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'lecture_key', c.lecture_key, 'subject', c.subject, 'day', c.day,
               'start_time', c.start_time, 'target_group', c.target_group,
               'doctor_name', c.doctor_name, 'status', c.status,
               'note', coalesce(c.note, ''), 'recorded_by', c.recorded_by,
               'updated_at', to_char(c.updated_at, 'YYYY-MM-DD"T"HH24:MI:SS')
             ) as row_json,
             c.updated_at as updated_at, c.id as id
        from public.tim_lecture_confirmations c
       where v_name is null or c.doctor_name = v_name
       order by c.updated_at desc, c.id desc
       limit v_lim
    ) q;
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;
grant execute on function public.tim_list_confirmations(text, int) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; runs last, safe in the SQL Editor).
-- Expect: active column on tim_students; the eight functions below;
-- the tim_lecture_confirmations table.
-- =====================================================================
select column_name from information_schema.columns
 where table_schema = 'public' and table_name = 'tim_students'
   and column_name = 'active';
select proname from pg_proc
 where proname in ('tim_students_sync', 'tim_admin_delete_student',
                   'tim_admin_set_student_active', 'tim_get_attendance',
                   'tim_list_audit', 'tim_log_audit_jwt',
                   'tim_confirm_lecture', 'tim_list_confirmations',
                   'tim_fix6_student_admin_auth')
 order by proname;
select table_name from information_schema.tables
 where table_schema = 'public' and table_name = 'tim_lecture_confirmations';
