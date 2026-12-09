-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 1 (مندوب / Representative), file 2 of 5.
-- RUN ORDER: 1) tim_rep_upload.sql  2) tim_rep_lecture_manage.sql
--            3) tim_rep_attendance.sql  4) tim_rep_delete_student.sql
--            5) tim_admin_can_manage_doctor.sql
-- Run in Supabase Dashboard > SQL Editor, in this order. Idempotent.
-- Do NOT run live from Muse — the owner runs these in the dashboard.
--
-- WHAT THIS FILE ADDS (all JWT-only — NO p_code anywhere, so a Rep
-- action can never be confused with an Admin action):
--   tim_rep_list_lecture_files() — the cloud lecture list for a Rep
--     (same row shape as tim_list_lecture_files, so the app renders
--     the same cards; same 48-hour purge, so the Rep sees exactly
--     what students see).
--   tim_rep_delete_lecture_file(p_id) — delete ONE lecture, ONLY
--     when the row was uploaded by THIS Representative
--     (uploaded_by_email = the JWT email AND uploaded_by_role =
--     'Representative'). Any other row — a Doctor's, an Admin's, a
--     legacy row with no uploader email — is refused. This is the
--     "delete my own wrong upload" power, scoped server-side.
--   tim_rep_publish_schedule_scope(p_scope, p_payload) — publish ONE
--     schedule scope, with the same scope/fragment validation as
--     tim_publish_schedule_scope. Publisher is stamped
--     'Representative' + the Rep's name/email from his Google row.
--   tim_rep_publish_schedule(p_payload) — publish the report row
--     ('official'), same contract as tim_publish_schedule.
--   tim_rep_delete_schedule_scope(p_scope) — unpublish ONE scope.
--   tim_rep_get_published_scopes() — read-back of published scopes
--     + publishers, so the app can VERIFY a publish/unpublish
--     against the cloud before claiming success.
--
-- DEPENDENCIES: tim_rep_upload.sql (file 1, for tim_rep_jwt_email —
--   redefined here too, so this file is self-contained), the
--   tim_published_schedule + tim_lecture_files tables, and
--   tim_schedule_scope_valid() (tim_published_schedule_scoped.sql).
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- shared Rep-JWT helper (identical in files 1-4) -----------------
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

-- ---- Rep lecture list (same shape + same 48h purge as the staff list)
create or replace function public.tim_rep_list_lecture_files()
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
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at,
               'division',    f.division,
               'target_group', f.target_group,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---- Rep delete: OWN uploads only ------------------------------------
create or replace function public.tim_rep_delete_lecture_file(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  f public.tim_lecture_files%rowtype;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- Ownership, proven server-side: the row must carry THIS Rep's
  -- email AND the Representative role. A row uploaded by anyone
  -- else — or a legacy row with no uploader email — can never be
  -- deleted by a Rep (fail closed; Admin/Super Admin keep the
  -- unscoped delete through tim_delete_lecture_file).
  if f.uploaded_by_role <> 'Representative'
     or f.uploaded_by_email is null
     or lower(btrim(f.uploaded_by_email)) <> v_email then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative can delete only his own uploads');
  end if;
  delete from public.tim_lecture_files where id = p_id;
  return jsonb_build_object('ok', true, 'id', p_id,
    'deleted_by', 'Representative', 'deleted_by_email', v_email);
end;
$$;

-- ---- Rep publish: ONE schedule scope (same validation as the staff RPC)
create or replace function public.tim_rep_publish_schedule_scope(
  p_scope   text,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_now timestamptz := now();
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to publish');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  if (p_payload ->> 'scope') <> p_scope then
    return jsonb_build_object('ok', false, 'error', 'payload scope does not match the requested scope');
  end if;
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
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
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values (p_scope, p_payload, 'Representative', v_now,
    nullif(btrim(coalesce(v_name, '')), ''), v_email)
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'updated_at', v_now,
    'published_by', 'Representative',
    'published_by_name', v_name, 'published_by_email', v_email);
end;
$$;

-- ---- Rep publish: the report row ('official') -------------------------
create or replace function public.tim_rep_publish_schedule(p_payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_name text;
  v_now timestamptz := now();
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to publish');
  end if;
  select g.name into v_name from public.tim_google_users g
   where lower(g.email) = v_email limit 1;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values ('official', p_payload, 'Representative', v_now,
    nullif(btrim(coalesce(v_name, '')), ''), v_email)
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'updated_at', v_now,
    'published_by', 'Representative',
    'published_by_name', v_name, 'published_by_email', v_email);
end;
$$;

-- ---- Rep unpublish: ONE scope -----------------------------------------
create or replace function public.tim_rep_delete_schedule_scope(p_scope text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to unpublish');
  end if;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  delete from public.tim_published_schedule where id = p_scope;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'deleted', found,
    'deleted_by', 'Representative', 'deleted_by_email', v_email);
end;
$$;

-- ---- Rep read-back of published scopes (publish/unpublish proof) -----
create or replace function public.tim_rep_get_published_scopes()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_out jsonb;
  v_pub jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  select coalesce(jsonb_object_agg(id, payload), '{}'::jsonb)
    into v_out
    from public.tim_published_schedule
   where id like 'sched-%';
  select coalesce(jsonb_object_agg(id, jsonb_build_object(
      'published_by', published_by,
      'published_by_name', published_by_name,
      'published_by_email', published_by_email,
      'updated_at', updated_at)), '{}'::jsonb)
    into v_pub
    from public.tim_published_schedule;
  return jsonb_build_object('ok', true, 'scopes', v_out, 'publishers', v_pub);
end;
$$;

grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_list_lecture_files() to anon, authenticated;
grant execute on function public.tim_rep_delete_lecture_file(uuid) to anon, authenticated;
grant execute on function public.tim_rep_publish_schedule_scope(text, jsonb) to anon, authenticated;
grant execute on function public.tim_rep_publish_schedule(jsonb) to anon, authenticated;
grant execute on function public.tim_rep_delete_schedule_scope(text) to anon, authenticated;
grant execute on function public.tim_rep_get_published_scopes() to anon, authenticated;

-- =====================================================================
-- VERIFY: after a Rep upload (file 1), tim_rep_list_lecture_files
-- must show it, and tim_rep_delete_lecture_file must remove it —
-- the app re-reads the cloud after every delete and only then
-- reports "deleted from the cloud — verified".
-- =====================================================================
