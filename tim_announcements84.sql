-- =====================================================================
-- TRUST IN MED — §84 ANNOUNCEMENTS84: cloud announcements (التعاميم)
-- Run in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- RUN AFTER: tim_access_codes.sql (this file reuses its
-- public.tim_validate_code() to prove the caller's role).
-- Idempotent: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE.
--
-- Owner design (2026-12-05):
--  * Announcements are posted ONLY by staff: the Admin and the
--    Super Admin (the Representative works under the Admin code,
--    as everywhere else in this app — the server sees the Admin
--    role, and that is the gate, exactly like attendance writes).
--    Doctor and Student codes are rejected by tim_post_announcement
--    and tim_delete_announcement.
--  * Every announcement carries an EXPIRY chosen by the sender
--    (the app offers 24h / 3 days / 1 week / 1 month; the RPC
--    clamps any value into 1..720 hours). Expired announcements
--    are PURGED by tim_list_announcements before it lists —
--    because the function is SECURITY DEFINER, the table cleans
--    itself on every list call from any device: no cron.
--  * Students and doctors only READ (any valid role code may
--    list). The "unread" bookkeeping is per-device and lives in
--    the app (extState.annSeen84) — the server stores no reads.
--
-- Security posture — identical to tim_attendance.sql:
--  * The table has RLS enabled and NO policies at all: nobody
--    (anon or authenticated) can read or write it directly.
--  * All access goes through the three narrow SECURITY DEFINER
--    functions below, each proving the caller's role through
--    public.tim_validate_code().
-- =====================================================================

create extension if not exists pgcrypto;

create table if not exists public.tim_announcements (
  id              uuid primary key default gen_random_uuid(),
  title           text not null,
  body            text not null,
  created_by      text,
  created_by_role text,
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null
);

alter table public.tim_announcements enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---------------------------------------------------------------------
-- tim_post_announcement — staff only (Admin / Super Admin; the
-- Representative posts under the Admin code). p_hours is clamped
-- into 1..720 (the app's presets are 24 / 72 / 168 / 720).
-- created_by is a human sender label derived from the proven
-- role; created_by_role keeps the raw role for the record.
-- ---------------------------------------------------------------------
create or replace function public.tim_post_announcement(
  p_code  text,
  p_title text,
  p_body  text,
  p_hours int
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role    text;
  v_hours   int;
  v_by      text;
  v_id      uuid;
  v_expires timestamptz;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to post an announcement');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    -- Doctor / Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to post announcements');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_announcements (title, body, created_by, created_by_role, expires_at)
  values (
    trim(p_title),
    trim(p_body),
    v_by,
    v_role,
    now() + make_interval(hours => v_hours)
  )
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_list_announcements — any valid role (Student / Doctor /
-- Admin / Super Admin). PURGES expired rows first (the §83
-- self-cleaning pattern), then returns the active announcements
-- newest first with all display fields, as a bare jsonb array
-- (the tim_list_lecture_files shape). An invalid code returns
-- the usual {ok:false, error} object instead.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_announcements(
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role  text;
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list announcements');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  -- §84 BEGIN (expiry): purge every announcement whose lifetime
  -- has ended BEFORE listing, so an expired announcement is
  -- never served and the table never accumulates dead rows.
  -- This list call is the ONLY cleanup trigger — it runs on
  -- every device, so expiry needs no scheduler.
  delete from public.tim_announcements
   where expires_at <= now();
  -- §84 END
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',              a.id,
               'title',           a.title,
               'body',            a.body,
               'created_by',      a.created_by,
               'created_by_role', a.created_by_role,
               'created_at',      a.created_at,
               'expires_at',      a.expires_at
             ) as row_json,
             a.created_at as created_at
        from public.tim_announcements a
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_delete_announcement — staff only (Admin / Super Admin;
-- the Representative deletes under the Admin code). Manual
-- delete for announcements that must come down before their
-- chosen expiry.
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_announcement(
  p_code text,
  p_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete an announcement');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null or v_role not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete announcements');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'announcement id is required');
  end if;
  delete from public.tim_announcements where id = p_id;
  return jsonb_build_object('ok', true);
end;
$$;

grant execute on function public.tim_post_announcement(text, text, text, int) to anon, authenticated;
grant execute on function public.tim_list_announcements(text)                to anon, authenticated;
grant execute on function public.tim_delete_announcement(text, uuid)        to anon, authenticated;

-- =====================================================================
-- No bootstrap needed. From the moment this file runs, staff can
-- post from the app's «📢 التعاميم» view and every role can read;
-- before it runs, the app feature-detects the missing RPCs and
-- the announcements view simply stays empty (no errors).
-- =====================================================================
