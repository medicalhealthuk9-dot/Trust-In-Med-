-- =====================================================================
-- TRUST IN MED — Bundle 61 communication (SQL #54). Parent runs AFTER
-- #53. This worker did NOT run it. Idempotent, additive, no data drop.
--
-- 1) Announcement scheduling: tim_announcements.publish_at (NULL =
--    immediate, legacy rows unchanged). Scheduled rows are hidden
--    SERVER-SIDE from every reader list until due
--    (coalesce(publish_at,'-infinity') <= now()) — no cron: the due
--    filter runs on each fetch, so a due announcement appears on the
--    next fetch by itself. expires_at = publish_at + chosen hours.
--    Author / Admin / Super Admin list + cancel scheduled rows;
--    Rep scope rules unchanged (own gender, never ALL, scopeless
--    refused). Dedupe in the immediate posters ignores not-yet-due
--    rows so scheduling never blocks an immediate post.
-- 2) Messaging block: tim_message_blocks + BEFORE INSERT trigger on
--    tim_messages — a block stops messages BOTH ways on every send
--    path (present and future), enforced server-side. Unblock only
--    by the blocker. Report queue already exists (#35:
--    tim_report_message23 / tim_list_message_reports23 /
--    tim_resolve_message_report23, SA/Admin + scoped Rep) — unchanged.
-- 3) Unread badges are client-side over existing cloud truth
--    (announcement lists, message read state) + per-identity
--    device-local lecture seen set — no schema needed here.
--
-- NULL-gate rule throughout: coalesce(...) / is distinct from /
-- is null, never bare <> against a possibly-NULL validator result.
-- No secret/code/hash/message body is returned or audited.
-- =====================================================================

alter table public.tim_announcements
  add column if not exists publish_at timestamptz,
  add column if not exists created_by_email text,
  add column if not exists target_scope text;

create table if not exists public.tim_message_blocks (
  blocker_key  text not null,
  blocked_key  text not null,
  blocker_kind text not null,
  blocked_kind text not null,
  blocked_name text not null default '',
  created_at   timestamptz not null default now(),
  primary key (blocker_key, blocked_key)
);
alter table public.tim_message_blocks enable row level security;
-- No policies: RPC-only, like tim_messages itself.

-- ---------------------------------------------------------------------
-- 1) Scheduling RPCs
-- ---------------------------------------------------------------------
create or replace function public.tim_bundle61_schedule_announcement61(
  p_code text, p_title text, p_body text, p_hours int,
  p_target_scope text, p_publish_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_role text; v_hours int; v_by text; v_id uuid; v_scope text;
  v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to schedule announcements');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  if p_publish_at is null or p_publish_at <= now() + interval '1 minute' then
    return jsonb_build_object('ok', false, 'error', 'publish_at_must_be_future');
  end if;
  if p_publish_at > now() + interval '30 days' then
    return jsonb_build_object('ok', false, 'error', 'publish_at_too_far');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is not null and not public.tim_announcement_scope_valid(v_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid target scope');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id into v_id from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL')
         = coalesce(v_scope, 'ALL')
     and a.publish_at is not distinct from p_publish_at
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'duplicate', true,
      'publish_at', p_publish_at, 'target_scope', coalesce(v_scope, 'ALL'));
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email,
     expires_at, target_scope, publish_at)
  values (trim(p_title), trim(p_body), v_by, v_role,
          nullif(lower(coalesce(v_actor ->> 'email', '')), ''),
          p_publish_at + make_interval(hours => v_hours), v_scope, p_publish_at)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'duplicate', false,
    'publish_at', p_publish_at, 'target_scope', coalesce(v_scope, 'ALL'),
    'verified', exists (select 1 from public.tim_announcements a
                         where a.id = v_id and a.publish_at = p_publish_at));
end;
$$;
grant execute on function public.tim_bundle61_schedule_announcement61(text, text, text, int, text, timestamptz) to anon, authenticated;

create or replace function public.tim_bundle61_rep_schedule_announcement61(
  p_title text, p_body text, p_hours int,
  p_target_scope text, p_publish_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_rep jsonb; v_hours int; v_id uuid; v_scope text;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to schedule announcements');
  end if;
  if coalesce(v_rep ->> 'scope', '') not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  if p_publish_at is null or p_publish_at <= now() + interval '1 minute' then
    return jsonb_build_object('ok', false, 'error', 'publish_at_must_be_future');
  end if;
  if p_publish_at > now() + interval '30 days' then
    return jsonb_build_object('ok', false, 'error', 'publish_at_too_far');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is null
     or not public.tim_fix23_ann_scope_in_rep(v_scope, v_rep ->> 'scope', false) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id into v_id from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL') = v_scope
     and a.publish_at is not distinct from p_publish_at
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'duplicate', true,
      'publish_at', p_publish_at, 'target_scope', v_scope);
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email,
     expires_at, target_scope, publish_at)
  values (trim(p_title), trim(p_body), v_rep ->> 'name', 'Representative',
          v_rep ->> 'email',
          p_publish_at + make_interval(hours => v_hours), v_scope, p_publish_at)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'duplicate', false,
    'publish_at', p_publish_at, 'target_scope', v_scope,
    'verified', exists (select 1 from public.tim_announcements a
                         where a.id = v_id and a.publish_at = p_publish_at));
end;
$$;
grant execute on function public.tim_bundle61_rep_schedule_announcement61(text, text, int, text, timestamptz) to anon, authenticated;

-- Scheduled list: SA/Admin all; Rep only his own rows; everyone else
-- (student/doctor/scopeless/bogus/null) refused. p_code may be a
-- session code/token or empty when the Google JWT proves the Rep.
create or replace function public.tim_bundle61_list_scheduled61(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_items jsonb;
begin
  if v_kind not in ('admin', 'super', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_kind = 'rep' and coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select coalesce(jsonb_agg(row_json order by publish_at asc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'publish_at', a.publish_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json, a.publish_at as publish_at
        from public.tim_announcements a
       where a.publish_at is not null and a.publish_at > now()
         and a.expires_at > now()
         and (v_kind in ('admin', 'super')
              or (a.created_by_role = 'Representative'
                  and lower(coalesce(a.created_by_email, '')) = v_email
                  and v_email <> ''))
       order by a.publish_at asc
       limit 100
    ) s;
  return jsonb_build_object('ok', true, 'items', v_items);
end;
$$;
grant execute on function public.tim_bundle61_list_scheduled61(text) to anon, authenticated;

-- Cancel a not-yet-due scheduled row: SA/Admin any, Rep own only.
-- Already-due rows are refused here (use the normal delete path).
create or replace function public.tim_bundle61_cancel_scheduled61(
  p_code text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_n int;
begin
  if v_kind not in ('admin', 'super', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'announcement id is required');
  end if;
  if v_kind = 'rep' and coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  delete from public.tim_announcements a
   where a.id = p_id
     and a.publish_at is not null and a.publish_at > now()
     and (v_kind in ('admin', 'super')
          or (a.created_by_role = 'Representative'
              and lower(coalesce(a.created_by_email, '')) = v_email
              and v_email <> ''));
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found_or_not_yours_or_already_due');
  end if;
  perform public.tim_fix23_audit23(v_actor, 'ANNOUNCEMENT_SCHEDULE_CANCEL',
    'announcement ' || p_id::text);
  return jsonb_build_object('ok', true, 'deleted', v_n,
    'verified_gone', not exists (
      select 1 from public.tim_announcements a where a.id = p_id));
end;
$$;
grant execute on function public.tim_bundle61_cancel_scheduled61(text, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) Due filter on every reader list (bodies copied from the live
--    definitions: server_scope #32 + announcements_my; ONLY the due
--    condition + publish_at field added).
-- ---------------------------------------------------------------------
create or replace function public.tim_rep_list_announcements()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_rep jsonb;
  v_items jsonb;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to list announcements');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  if coalesce(v_rep ->> 'scope', '') = '' then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'publish_at', a.publish_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json, a.created_at as created_at
        from public.tim_announcements a
       where coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
         and (public.tim_fix23_ann_scope_in_rep(
               a.target_scope, v_rep ->> 'scope', true)
          or (a.created_by_role = 'Representative'
              and lower(coalesce(a.created_by_email, '')) = (v_rep ->> 'email')))
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_rep_list_announcements() to anon, authenticated;

create or replace function public.tim_list_announcements(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_role text;
  v_scopes jsonb;
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list announcements');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null then
    if public.tim_fix23_doctor_identity(trim(p_code)) is not null then
      v_role := 'Doctor';
    end if;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if v_role = 'Student' then
    return jsonb_build_object('ok', false, 'error', 'student_use_scoped_list');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  if v_role in ('Admin', 'Super Admin') then
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', a.id, 'title', a.title, 'body', a.body,
                 'created_by', a.created_by,
                 'created_by_role', a.created_by_role,
                 'created_by_email', a.created_by_email,
                 'created_at', a.created_at, 'expires_at', a.expires_at,
                 'publish_at', a.publish_at,
                 'target_scope', coalesce(a.target_scope, 'ALL')
               ) as row_json, a.created_at as created_at
          from public.tim_announcements a
         where coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
         order by a.created_at desc
         limit 100
      ) s;
    return v_items;
  end if;
  v_scopes := public.tim_fix23_doctor_ann_scopes(trim(p_code));
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'publish_at', a.publish_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json, a.created_at as created_at
        from public.tim_announcements a
       where coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
         and (a.target_scope is null or a.target_scope = ''
          or a.target_scope = 'ALL'
          or (a.target_scope in ('theo-A', 'theo-B')
              and (v_scopes -> 'theo') @> to_jsonb(substring(a.target_scope from 6)))
          or (a.target_scope ~ '^prac-([1-9]|1[0-9])$'
              and (v_scopes -> 'prac') @> to_jsonb(substring(a.target_scope from 6)::int)))
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_announcements(text) to anon, authenticated;

create or replace function public.tim_list_my_announcements(
  p_reg_id text, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_proof text;
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_items jsonb;
begin
  v_proof := public.tim_ann_my_proof(p_reg_id, p_code);
  if v_proof is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_ann_my_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  delete from public.tim_announcements where expires_at <= now();
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by, 'created_by_role', a.created_by_role,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'publish_at', a.publish_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json,
             a.created_at as created_at
        from public.tim_announcements a
       where coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
         and (a.target_scope is null or a.target_scope = '' or a.target_scope = 'ALL'
          or (a.target_scope = 'theo-' || v_theo and v_theo in ('A', 'B'))
          or (a.target_scope = 'prac-' || v_prac and v_prac is not null))
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_my_announcements(text, text) to anon, authenticated;

-- Immediate posters: dedupe only against DUE rows (body copied from
-- #37; only the dedupe due condition added).
create or replace function public.tim_post_announcement(
  p_code text, p_title text, p_body text, p_hours int,
  p_target_scope text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_role text; v_hours int; v_by text; v_id uuid; v_expires timestamptz; v_scope text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to post an announcement');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to post announcements');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is not null and not public.tim_announcement_scope_valid(v_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid target scope');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id, a.expires_at into v_id, v_expires
    from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL')
         = coalesce(v_scope, 'ALL')
     and coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
      'target_scope', coalesce(v_scope, 'ALL'), 'duplicate', true);
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, expires_at, target_scope)
  values (trim(p_title), trim(p_body), v_by, v_role,
          now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', coalesce(v_scope, 'ALL'),
                            'duplicate', false);
end;
$$;
grant execute on function public.tim_post_announcement(text, text, text, int, text) to anon, authenticated;

create or replace function public.tim_rep_post_announcement(
  p_title text, p_body text, p_hours int, p_target_scope text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_rep jsonb; v_hours int; v_id uuid; v_expires timestamptz; v_scope text;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to post announcements');
  end if;
  if coalesce(v_rep ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is null
     or not public.tim_fix23_ann_scope_in_rep(v_scope, v_rep ->> 'scope', false) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id, a.expires_at into v_id, v_expires
    from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL') = v_scope
     and coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
      'target_scope', v_scope, 'duplicate', true);
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email, expires_at, target_scope)
  values (trim(p_title), trim(p_body), v_rep ->> 'name', 'Representative',
          v_rep ->> 'email', now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', v_scope, 'duplicate', false);
end;
$$;
grant execute on function public.tim_rep_post_announcement(text, text, int, text) to anon, authenticated;

-- Read receipts cannot pre-mark a not-yet-due announcement (#49 body
-- copied; only the due condition added).
create or replace function public.tim_b5_mark_ann_read(
  p_reg_id text, p_code text, p_ann_ids uuid[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_proof text := public.tim_ann_my_proof(p_reg_id, p_code);
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_scope text := public.tim_fix23_student_gender_scope(p_reg_id);
  v_marked int := 0;
begin
  if coalesce(v_proof, '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_ann_ids is null or coalesce(array_length(p_ann_ids, 1), 0) = 0 then
    return jsonb_build_object('ok', true, 'marked', 0);
  end if;
  v_scopes := public.tim_ann_my_scopes(p_reg_id);
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := coalesce(v_scopes ->> 'theo', '');
  insert into public.tim_b5_ann_reads (ann_id, reg_id, scope)
  select a.id, btrim(p_reg_id), nullif(v_scope, '')
    from public.tim_announcements a
   where a.id = any (p_ann_ids[1:100])
     and a.expires_at > now()
     and coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
     and (coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
       or a.target_scope = 'theo-' || v_theo
       or (v_prac is not null and a.target_scope = 'prac-' || v_prac::text))
  on conflict (ann_id, reg_id) do nothing;
  get diagnostics v_marked = row_count;
  return jsonb_build_object('ok', true, 'marked', v_marked);
end;
$$;
grant execute on function public.tim_b5_mark_ann_read(text, text, uuid[]) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) Messaging block: identity helpers + RPCs + trigger
-- ---------------------------------------------------------------------
-- Proven blocker identity. Student: personal-code/JWT proof.
-- Doctor/Rep: actor23 (job/device token or Google JWT), kind must
-- match the claimed p_kind. Admin/SA are not mailbox parties — they
-- moderate via the report queue, so they cannot block here.
create or replace function public.tim_bundle61_me61(
  p_kind text, p_code text, p_reg_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb;
  v_name text;
begin
  if p_kind = 'student' then
    if btrim(coalesce(p_reg_id, '')) = '' then return null; end if;
    if not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
      return null;
    end if;
    select st.name into v_name from public.tim_students st
     where st.reg_id = btrim(p_reg_id) limit 1;
    return jsonb_build_object('kind', 'student',
      'key', 'student:' || btrim(p_reg_id),
      'name', coalesce(v_name, ''), 'email', '',
      'scope', coalesce(public.tim_fix23_student_gender_scope(btrim(p_reg_id)), ''),
      'reg', btrim(p_reg_id));
  end if;
  if p_kind not in ('doctor', 'rep') then return null; end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or coalesce(v_actor ->> 'kind', '') <> p_kind then
    return null;
  end if;
  if p_kind = 'rep' then
    if coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls') then
      return null;
    end if;
    return jsonb_build_object('kind', 'rep',
      'key', 'rep:' || (v_actor ->> 'scope'),
      'name', coalesce(v_actor ->> 'name', ''),
      'email', lower(coalesce(v_actor ->> 'email', '')),
      'scope', v_actor ->> 'scope', 'reg', '');
  end if;
  -- doctor: email key when proven, else unique-name key
  if coalesce(v_actor ->> 'email', '') <> '' then
    return jsonb_build_object('kind', 'doctor',
      'key', 'doctor:email:' || lower(v_actor ->> 'email'),
      'name', coalesce(v_actor ->> 'name', ''),
      'email', lower(v_actor ->> 'email'), 'scope', '', 'reg', '');
  end if;
  if btrim(coalesce(v_actor ->> 'name', '')) = '' then return null; end if;
  return jsonb_build_object('kind', 'doctor',
    'key', 'doctor:name:' || lower(btrim(v_actor ->> 'name')),
    'name', btrim(v_actor ->> 'name'), 'email', '', 'scope', '', 'reg', '');
end;
$$;
revoke execute on function public.tim_bundle61_me61(text, text, text)
  from public, anon, authenticated;

-- Resolve the other party to a canonical key. Only real messaging
-- pairs: student<->doctor, student<->rep. Unknown/duplicate = null.
create or replace function public.tim_bundle61_other61(
  p_me jsonb, p_other_kind text, p_other_ref text, p_other_key text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me_kind text := coalesce(p_me ->> 'kind', '');
  v_ref text := btrim(coalesce(p_other_ref, ''));
  v_key text := btrim(coalesce(p_other_key, ''));
  v_doc record;
  v_name text;
  v_mailbox text;
begin
  if v_me_kind = 'student' and p_other_kind = 'doctor' then
    if v_key <> '' then
      select g.email, g.name into v_doc from public.tim_google_users g
       where g.role = 'Doctor' and g.active is distinct from false
         and md5(lower(g.email)) = v_key limit 1;
    elsif v_ref <> '' then
      if (select count(*) from public.tim_google_users g
           where g.role = 'Doctor' and g.active is distinct from false
             and lower(btrim(coalesce(g.name, ''))) = lower(v_ref)) <> 1 then
        return null;
      end if;
      select g.email, g.name into v_doc from public.tim_google_users g
       where g.role = 'Doctor' and g.active is distinct from false
         and lower(btrim(coalesce(g.name, ''))) = lower(v_ref) limit 1;
    else
      return null;
    end if;
    if not found then return null; end if;
    return jsonb_build_object('kind', 'doctor',
      'key', 'doctor:email:' || lower(v_doc.email),
      'name', coalesce(v_doc.name, ''));
  end if;
  if v_me_kind = 'student' and p_other_kind = 'rep' then
    v_mailbox := coalesce(p_me ->> 'scope', '');
    if v_mailbox not in ('boys', 'girls') then return null; end if;
    return jsonb_build_object('kind', 'rep',
      'key', 'rep:' || v_mailbox,
      'name', case when v_mailbox = 'boys' then 'مندوب العيال' else 'مندوبة البنات' end);
  end if;
  if v_me_kind in ('doctor', 'rep') and p_other_kind = 'student' then
    if v_ref = '' then return null; end if;
    if (select count(*) from public.tim_students st
         where st.reg_id = v_ref) <> 1 then
      return null;
    end if;
    select st.name into v_name from public.tim_students st
     where st.reg_id = v_ref limit 1;
    return jsonb_build_object('kind', 'student',
      'key', 'student:' || v_ref, 'name', coalesce(v_name, ''));
  end if;
  return null;
end;
$$;
revoke execute on function public.tim_bundle61_other61(jsonb, text, text, text)
  from public, anon, authenticated;

create or replace function public.tim_bundle61_block61(
  p_kind text, p_code text, p_reg_id text,
  p_other_kind text, p_other_ref text, p_other_key text, p_action text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me jsonb := public.tim_bundle61_me61(p_kind, p_code, p_reg_id);
  v_other jsonb;
  v_actor jsonb;
begin
  if v_me is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if coalesce(p_action, '') not in ('block', 'unblock') then
    return jsonb_build_object('ok', false, 'error', 'bad_action');
  end if;
  v_other := public.tim_bundle61_other61(v_me, p_other_kind, p_other_ref, p_other_key);
  if v_other is null then
    return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
  end if;
  if (v_me ->> 'key') = (v_other ->> 'key') then
    return jsonb_build_object('ok', false, 'error', 'cannot_block_self');
  end if;
  v_actor := jsonb_build_object('role',
      case v_me ->> 'kind' when 'student' then 'Student'
           when 'doctor' then 'Doctor' else 'Representative' end,
    'name', coalesce(v_me ->> 'name', ''),
    'email', coalesce(v_me ->> 'email', ''));
  if p_action = 'block' then
    insert into public.tim_message_blocks
      (blocker_key, blocked_key, blocker_kind, blocked_kind, blocked_name)
    values (v_me ->> 'key', v_other ->> 'key',
            v_me ->> 'kind', v_other ->> 'kind',
            left(coalesce(v_other ->> 'name', ''), 120))
    on conflict (blocker_key, blocked_key) do nothing;
    perform public.tim_fix23_audit23(v_actor, 'MESSAGE_BLOCK',
      (v_me ->> 'kind') || ' blocked ' || (v_other ->> 'kind'));
    return jsonb_build_object('ok', true, 'blocked', true,
      'verified', exists (select 1 from public.tim_message_blocks b
                           where b.blocker_key = (v_me ->> 'key')
                             and b.blocked_key = (v_other ->> 'key')));
  end if;
  delete from public.tim_message_blocks b
   where b.blocker_key = (v_me ->> 'key')
     and b.blocked_key = (v_other ->> 'key');
  perform public.tim_fix23_audit23(v_actor, 'MESSAGE_UNBLOCK',
    (v_me ->> 'kind') || ' unblocked ' || (v_other ->> 'kind'));
  return jsonb_build_object('ok', true, 'blocked', false,
    'verified_gone', not exists (select 1 from public.tim_message_blocks b
                                  where b.blocker_key = (v_me ->> 'key')
                                    and b.blocked_key = (v_other ->> 'key')));
end;
$$;
grant execute on function public.tim_bundle61_block61(text, text, text, text, text, text, text) to anon, authenticated;

create or replace function public.tim_bundle61_blocks61(
  p_kind text, p_code text, p_reg_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_me jsonb := public.tim_bundle61_me61(p_kind, p_code, p_reg_id);
  v_items jsonb;
begin
  if v_me is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'blocked_kind', b.blocked_kind,
               'blocked_key', b.blocked_key,
               'blocked_name', b.blocked_name,
               'created_at', b.created_at) as row_json,
             b.created_at as created_at
        from public.tim_message_blocks b
       where b.blocker_key = (v_me ->> 'key')
       order by b.created_at desc limit 100
    ) s;
  return jsonb_build_object('ok', true, 'blocks', v_items);
end;
$$;
grant execute on function public.tim_bundle61_blocks61(text, text, text) to anon, authenticated;

-- Both-ways enforcement on EVERY insert into tim_messages, whatever
-- RPC/path sends it. Doctor matches by email key OR name key (job-
-- number doctors may have no email on the row); Rep matches by
-- mailbox, with a null mailbox matching either Rep mailbox.
create or replace function public.tim_bundle61_block_guard61()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_sender text[] := '{}';
  v_recip text[] := '{}';
  v_sender_rep_wild boolean := false;
  v_recip_rep_wild boolean := false;
begin
  if new.sender_kind = 'student' then
    v_sender := array['student:' || btrim(coalesce(new.sender_ref, ''))];
  elsif new.sender_kind = 'doctor' then
    if coalesce(new.sender_email, '') <> '' then
      v_sender := v_sender || ('doctor:email:' || lower(new.sender_email));
    end if;
    if btrim(coalesce(new.sender_ref, '')) <> '' then
      v_sender := v_sender || ('doctor:name:' || lower(btrim(new.sender_ref)));
    end if;
  elsif new.sender_kind = 'rep' then
    if coalesce(new.mailbox, '') in ('boys', 'girls') then
      v_sender := array['rep:' || new.mailbox];
    else
      v_sender_rep_wild := true;
    end if;
  end if;
  if new.recipient_kind = 'student' then
    v_recip := array['student:' || btrim(coalesce(new.recipient_ref, ''))];
  elsif new.recipient_kind = 'doctor' then
    if coalesce(new.recipient_email, '') <> '' then
      v_recip := v_recip || ('doctor:email:' || lower(new.recipient_email));
    end if;
    if btrim(coalesce(new.recipient_ref, '')) <> '' then
      v_recip := v_recip || ('doctor:name:' || lower(btrim(new.recipient_ref)));
    end if;
  elsif new.recipient_kind = 'rep' then
    if coalesce(new.mailbox, '') in ('boys', 'girls') then
      v_recip := array['rep:' || new.mailbox];
    else
      v_recip_rep_wild := true;
    end if;
  end if;
  if exists (
    select 1 from public.tim_message_blocks b
     where (b.blocker_key = any (v_sender)
            and (b.blocked_key = any (v_recip)
                 or (v_recip_rep_wild and b.blocked_key like 'rep:%')))
        or (b.blocker_key = any (v_recip)
            and (b.blocked_key = any (v_sender)
                 or (v_sender_rep_wild and b.blocked_key like 'rep:%')))
        or (v_sender_rep_wild and b.blocker_key like 'rep:%'
            and b.blocked_key = any (v_recip))
        or (v_recip_rep_wild and b.blocker_key like 'rep:%'
            and b.blocked_key = any (v_sender))
  ) then
    raise exception 'blocked';
  end if;
  return new;
end;
$$;
revoke execute on function public.tim_bundle61_block_guard61()
  from public, anon, authenticated;
drop trigger if exists tim_bundle61_block_guard61 on public.tim_messages;
create trigger tim_bundle61_block_guard61
  before insert on public.tim_messages
  for each row execute function public.tim_bundle61_block_guard61();

-- Receipts + watchtower must not leak a scheduled title before
-- it is due (#49 bodies copied; only the due condition added).
create or replace function public.tim_b5_ann_receipts(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s jsonb := public.tim_b5_staff(p_code);
  v_scope text := coalesce(v_s ->> 'scope', '');
  v_theo text := coalesce(v_s ->> 'theo', '');
  v_lo int := coalesce((v_s ->> 'lo')::int, 1);
  v_hi int := coalesce((v_s ->> 'hi')::int, 19);
begin
  if not coalesce((v_s ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'scope', v_scope, 'items', (
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', a.id, 'title', a.title,
              'target_scope', coalesce(nullif(a.target_scope, ''), 'ALL'),
              'created_at', a.created_at, 'expires_at', a.expires_at,
              'reads', (select count(*) from public.tim_b5_ann_reads r
                         where r.ann_id = a.id
                           and (v_scope = 'all' or r.scope = v_scope)),
              'eligible', (select count(*) from public.tim_students st
                            where (v_scope = 'all'
                                   or public.tim_fix23_student_gender_scope(st.reg_id) = v_scope)
                              and (coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
                                or a.target_scope = 'theo-' || public.tim_fix22_theo_letter(
                                     st.theo_group,
                                     public.tim_fix23_prac_int(st.prac_group), st.gender)
                                or a.target_scope = 'prac-'
                                     || public.tim_fix23_prac_int(st.prac_group)::text)),
              'readers', (select coalesce(jsonb_agg(jsonb_build_object(
                    'name', st.name, 'reg_id', r.reg_id,
                    'prac', public.tim_fix23_prac_int(st.prac_group),
                    'read_at', r.read_at) order by r.read_at desc), '[]'::jsonb)
                  from (select * from public.tim_b5_ann_reads
                         where ann_id = a.id
                           and (v_scope = 'all' or scope = v_scope)
                         order by read_at desc limit 100) r
                  left join public.tim_students st on st.reg_id = r.reg_id)
            ) as row_json,
            a.created_at
        from public.tim_announcements a
       where a.expires_at > now()
         and coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
         and (v_scope = 'all'
           or coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
           or a.target_scope = 'theo-' || v_theo
           or (a.target_scope ~ '^prac-[0-9]{1,2}$'
               and substring(a.target_scope from 6)::int between v_lo and v_hi))
       order by a.created_at desc limit 30) s));
end;
$$;
grant execute on function public.tim_b5_ann_receipts(text) to anon, authenticated;

create or replace function public.tim_b5_watchtower(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s jsonb := public.tim_b5_staff(p_code);
  v_scope text := coalesce(v_s ->> 'scope', '');
  v_theo text := coalesce(v_s ->> 'theo', '');
  v_lo int := coalesce((v_s ->> 'lo')::int, 1);
  v_hi int := coalesce((v_s ->> 'hi')::int, 19);
begin
  if not coalesce((v_s ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'scope', v_scope, 'feed', (
    select coalesce(jsonb_agg(row_json order by at desc), '[]'::jsonb)
      from (select row_json, at from (
        select jsonb_build_object('kind', 'lecture',
                 'title', coalesce(nullif(f.title, ''), f.subject, 'محاضرة'),
                 'scope', coalesce(f.target_group, ''), 'at', f.created_at,
                 'by', coalesce(f.uploaded_by_role, '')) as row_json,
               f.created_at as at
          from public.tim_lecture_files f
         where f.created_at > now() - interval '14 days'
           and (v_scope = 'all'
             or public.tim_fx1_target_keys(f.target_group) && array['ALL', v_theo]
             or exists (select 1
                          from unnest(public.tim_fx1_target_keys(f.target_group)) k
                         where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'announcement', 'title', a.title,
                 'scope', coalesce(nullif(a.target_scope, ''), 'ALL'),
                 'at', a.created_at, 'by', coalesce(a.created_by_role, '')),
               a.created_at
          from public.tim_announcements a
         where a.created_at > now() - interval '14 days'
           and coalesce(a.publish_at, '-infinity'::timestamptz) <= now()
           and (v_scope = 'all'
             or coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
             or a.target_scope = 'theo-' || v_theo
             or (a.target_scope ~ '^prac-[0-9]{1,2}$'
                 and substring(a.target_scope from 6)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'schedule', 'title', 'نشر جدول ' || p.id,
                 'scope', p.id, 'at', p.updated_at,
                 'by', coalesce(p.published_by, '')),
               p.updated_at
          from public.tim_published_schedule p
         where p.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or p.id = 'sched-theo-' || v_theo
             or (p.id ~ '^sched-prac-[0-9]{1,2}$'
                 and substring(p.id from 12)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'sheet',
                 'title', sh.subject || ' ' || sh.lecture_key,
                 'scope', sh.kind || ' ' || sh.grp, 'at', sh.updated_at,
                 'by', coalesce(sh.saved_by_role, '')),
               sh.updated_at
          from public.tim_attendance_sheets sh
         where sh.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or (sh.kind = 'theo' and sh.grp = v_theo)
             or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
                 and sh.grp::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'audit', 'title', au.action,
                 'scope', '', 'at', au.created_at,
                 'by', coalesce(au.actor_role, '')),
               au.created_at
          from public.tim_audit_log au
         where v_scope = 'all'
           and au.created_at > now() - interval '14 days'
      ) feed
      order by at desc limit 50) s));
end;
$$;
grant execute on function public.tim_b5_watchtower(text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only): every bogus /
-- empty / null call must be refused, never ok.
-- =====================================================================
select 'sched bogus refused' as check_name,
       public.tim_bundle61_schedule_announcement61(
         'bogus-dummy-code', 'x', 'y', 24, null, now() + interval '1 day') ->> 'error' as result
union all
select 'sched null refused',
       public.tim_bundle61_schedule_announcement61(
         null, 'x', 'y', 24, null, now() + interval '1 day') ->> 'error'
union all
select 'rep sched no-jwt refused',
       public.tim_bundle61_rep_schedule_announcement61(
         'x', 'y', 24, 'theo-B', now() + interval '1 day') ->> 'error'
union all
select 'list sched bogus refused',
       public.tim_bundle61_list_scheduled61('bogus-dummy-code') ->> 'error'
union all
select 'list sched null refused',
       public.tim_bundle61_list_scheduled61(null) ->> 'error'
union all
select 'cancel sched bogus refused',
       public.tim_bundle61_cancel_scheduled61(
         'bogus-dummy-code', '00000000-0000-0000-0000-000000000000') ->> 'error'
union all
select 'cancel sched null refused',
       public.tim_bundle61_cancel_scheduled61(null, null) ->> 'error'
union all
select 'block bogus refused',
       public.tim_bundle61_block61('student', 'bogus-dummy-code', '00000000',
         'rep', 'rep', '', 'block') ->> 'error'
union all
select 'block null refused',
       public.tim_bundle61_block61(null, null, null, null, null, null, null) ->> 'error'
union all
select 'blocks bogus refused',
       public.tim_bundle61_blocks61('doctor', 'bogus-dummy-code', '') ->> 'error'
union all
select 'blocks null refused',
       public.tim_bundle61_blocks61(null, null, null) ->> 'error'
union all
select 'publish_at column',
       (select count(*)::text from information_schema.columns
         where table_schema = 'public' and table_name = 'tim_announcements'
           and column_name = 'publish_at')
union all
select 'block trigger present',
       (select count(*)::text from pg_trigger
         where tgname = 'tim_bundle61_block_guard61' and not tgisinternal);
