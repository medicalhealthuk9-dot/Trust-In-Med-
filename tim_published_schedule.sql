-- =====================================================================
-- TRUST IN MED — Published Schedule Cloud Store (instant publish)
-- Run ONCE in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- PREREQUISITE: tim_access_codes.sql must have been run FIRST — this
-- file reuses its public.tim_hash_code() function and the
-- public.tim_access_codes table to validate the publisher's code.
--
-- Why RPCs and not the workspace table? Cross-device workspace-state
-- sync (tim_workspace_state) is unreliable for anon clients after the
-- PR #1 RLS fix, while the access-codes RPC path works everywhere.
-- Publishing therefore follows the exact same proven pattern:
--
-- Design:
--  * The published schedule is a single JSONB payload (practical grid
--    for groups 1-19 + theoretical grid for A/B + publishedAt). It is
--    NOT secret — it is meant to be read by every student — but it can
--    only be WRITTEN by proving an Admin or Super Admin access code.
--  * The table has RLS enabled and NO policies at all: nobody (anon or
--    authenticated) can read or write it directly. This does NOT
--    reintroduce the PR #1 public-write vulnerability.
--  * All access goes through two narrow SECURITY DEFINER functions:
--      - tim_publish_schedule(code, payload) -> validates the code
--        against the tim_access_codes SHA-256 hashes (same scheme as
--        tim_validate_code); ONLY 'Admin' and 'Super Admin' codes may
--        publish. Student/Doctor codes (or wrong codes) return
--        {ok:false, error:...} and write nothing. On success it
--        upserts the single 'official' row and returns
--        {ok:true, updated_at, published_by}.
--      - tim_get_published_schedule() -> returns the stored payload
--        (or null when nothing was ever published). Callable by anon:
--        published schedules are public to all students by design.
--  * Because every student device fetches the payload through the RPC
--    at portal render, a publish propagates to all devices instantly —
--    no reliance on the workspace-state sync channel.
-- =====================================================================

create extension if not exists pgcrypto;

create table if not exists public.tim_published_schedule (
  id           text primary key default 'official',
  payload      jsonb,
  published_by text,
  updated_at   timestamptz not null default now()
);

alter table public.tim_published_schedule enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- Publish a schedule. The caller must prove an Admin or Super Admin
-- code (validated server-side against the tim_access_codes hashes,
-- using the same SHA-256 scheme as tim_validate_code).
create or replace function public.tim_publish_schedule(
  p_code    text,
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
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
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
    -- Student / Doctor codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  insert into public.tim_published_schedule (id, payload, published_by, updated_at)
  values ('official', p_payload, v_role, v_now)
  on conflict (id) do update
    set payload      = excluded.payload,
        published_by = excluded.published_by,
        updated_at   = excluded.updated_at;
  return jsonb_build_object('ok', true, 'updated_at', v_now, 'published_by', v_role);
end;
$$;

-- Fetch the currently published schedule payload (null if none).
-- Granted to anon on purpose: the published schedule is public
-- information for all students; writes remain code-gated above.
create or replace function public.tim_get_published_schedule()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_payload jsonb;
begin
  select payload into v_payload
    from public.tim_published_schedule
   where id = 'official';
  return v_payload;
end;
$$;

grant execute on function public.tim_publish_schedule(text, jsonb) to anon, authenticated;
grant execute on function public.tim_get_published_schedule()      to anon, authenticated;

-- =====================================================================
-- No bootstrap needed: the first successful publish creates the row.
-- =====================================================================
