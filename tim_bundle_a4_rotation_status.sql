-- =====================================================================
-- TRUST IN MED — Bundle A4 (SQL #44): rotation status, read-only.
-- Parent runs AFTER #42 (lecture correction) and #43 (bcrypt).
-- This worker did NOT run it.
--
-- Why: the A4 wizard/banner must know whether all four shared codes
-- were actually rotated, without ever exposing a code or a hash.
-- tim_codes_info (version + updated_at) can prove "never rotated"
-- (bootstrap version 1) but not "all four rotated" — a partial
-- rotation bumps the version too. The server audit already records
-- ACCESS_CODES_ROTATED with the roles changed (#37 body, kept by
-- #43), but audit rows are pruned after 180 days, so this file adds
-- a durable single-row state seeded from the audit and kept current
-- by a trigger on the audit insert. tim_set_codes itself is NOT
-- redefined here.
--
-- tim_a4_rotation_status(p_code): SA/Admin only, proven through
-- tim_fix23_actor23 (shared code, device token, or Google Admin
-- JWT). Returns ONLY {codes_version, updated_at, last_rotated_at,
-- rotated_roles, all_rotated, needs_rotation} — no code material,
-- no hashes. Bogus/empty/missing/student/doctor/rep credentials
-- are refused (NULL-gate safe: coalesce on the actor kind).
-- Idempotent: safe to run twice.
-- =====================================================================

create table if not exists public.tim_codes_rotation_state (
  id              text primary key default 'official',
  rotated_roles   text[] not null default '{}',
  last_rotated_at timestamptz,
  last_version    int
);
alter table public.tim_codes_rotation_state enable row level security;
-- No policies: RPC-only, like tim_access_codes.

-- Parse the roles out of an audit details string written by
-- tim_set_codes: 'roles changed: student,doctor version 7'.
create or replace function public.tim_a4_parse_rotated_roles(p_details text)
returns text[]
language sql
immutable
set search_path = public
as $$
  select coalesce(array_agg(r), '{}')
    from unnest(array['super', 'admin', 'doctor', 'student']) as r
   where coalesce(p_details, '') ~ ('(^|[^a-z])' || r || '([^a-z]|$)')
$$;
revoke execute on function public.tim_a4_parse_rotated_roles(text)
  from public, anon, authenticated;

-- Seed/refresh the durable state from whatever audit history exists
-- (union of every ACCESS_CODES_ROTATED row still present).
insert into public.tim_codes_rotation_state (id, rotated_roles, last_rotated_at)
select 'official',
       coalesce((select array_agg(distinct r)
                   from public.tim_audit_log a,
                        unnest(public.tim_a4_parse_rotated_roles(a.details)) as r
                  where a.action = 'ACCESS_CODES_ROTATED'), '{}'),
       (select max(a.created_at) from public.tim_audit_log a
         where a.action = 'ACCESS_CODES_ROTATED')
on conflict (id) do update set
  rotated_roles = (
    select coalesce(array_agg(distinct r), '{}')
      from unnest(public.tim_codes_rotation_state.rotated_roles
                  || excluded.rotated_roles) as r),
  last_rotated_at = greatest(public.tim_codes_rotation_state.last_rotated_at,
                             excluded.last_rotated_at);

-- Keep the state current on every future rotation audit insert.
create or replace function public.tim_a4_rotation_state_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_roles text[] := public.tim_a4_parse_rotated_roles(new.details);
  v_version int := nullif(substring(coalesce(new.details, '')
                                     from 'version ([0-9]+)'), '')::int;
begin
  if new.action is distinct from 'ACCESS_CODES_ROTATED' then
    return new;
  end if;
  insert into public.tim_codes_rotation_state
    (id, rotated_roles, last_rotated_at, last_version)
  values ('official', v_roles, coalesce(new.created_at, now()), v_version)
  on conflict (id) do update set
    rotated_roles = (
      select coalesce(array_agg(distinct r), '{}')
        from unnest(public.tim_codes_rotation_state.rotated_roles
                    || excluded.rotated_roles) as r),
    last_rotated_at = greatest(public.tim_codes_rotation_state.last_rotated_at,
                               excluded.last_rotated_at),
    last_version = coalesce(excluded.last_version,
                            public.tim_codes_rotation_state.last_version);
  return new;
end;
$$;
revoke execute on function public.tim_a4_rotation_state_trigger()
  from public, anon, authenticated;

drop trigger if exists tim_a4_rotation_state_trg on public.tim_audit_log;
create trigger tim_a4_rotation_state_trg
  after insert on public.tim_audit_log
  for each row execute function public.tim_a4_rotation_state_trigger();

-- Read-only status for the wizard card + reminder banner.
create or replace function public.tim_a4_rotation_status(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_version int;
  v_updated timestamptz;
  v_roles text[] := '{}';
  v_last timestamptz;
  v_all boolean;
begin
  if coalesce(v_actor ->> 'kind', '') not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select codes_version, updated_at into v_version, v_updated
    from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'codes_not_bootstrapped');
  end if;
  select rotated_roles, last_rotated_at into v_roles, v_last
    from public.tim_codes_rotation_state where id = 'official';
  v_roles := coalesce(v_roles, '{}');
  v_all := array['super', 'admin', 'doctor', 'student'] <@ v_roles;
  return jsonb_build_object(
    'ok', true,
    'codes_version', coalesce(v_version, 0),
    'updated_at', v_updated,
    'last_rotated_at', v_last,
    'rotated_roles', to_jsonb(v_roles),
    'all_rotated', v_all,
    'needs_rotation', not v_all);
end;
$$;
grant execute on function public.tim_a4_rotation_status(text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only, no code values):
-- bogus / empty / null must all answer forbidden, never status.
-- =====================================================================
select 'a4 bogus refused' as check_name,
       public.tim_a4_rotation_status('bogus-dummy-code') ->> 'error' as result
union all
select 'a4 empty refused',
       public.tim_a4_rotation_status('') ->> 'error'
union all
select 'a4 null refused',
       public.tim_a4_rotation_status(null) ->> 'error'
union all
select 'a4 state roles count (no values)',
       coalesce(array_length(rotated_roles, 1), 0)::text
  from public.tim_codes_rotation_state where id = 'official';
