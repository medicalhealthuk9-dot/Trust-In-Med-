-- =====================================================================
-- TRUST IN MED — Bundle C (SQL #50): student prefs/favourites cloud
-- sync + in-app error log. Parent runs AFTER #49. Worker did NOT run.
-- Prefs/favourites: proven student only (tim_ann_my_proof='STUDENT';
-- STAFF proof cannot write a student's prefs). Prefs jsonb validated
-- to known keys only. Error log: proven actor (tim_fix23_actor23
-- kind non-empty), message capped 300, SA-only read. Bogus/empty/
-- null refused (NULL-gate safe). No code/hash columns anywhere.
-- =====================================================================

create table if not exists public.tim_c1_student_prefs (
  reg_id text primary key, prefs jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now());
alter table public.tim_c1_student_prefs enable row level security;

create table if not exists public.tim_c3_student_favs (
  reg_id text not null, file_id text not null,
  created_at timestamptz not null default now(),
  primary key (reg_id, file_id));
alter table public.tim_c3_student_favs enable row level security;

create table if not exists public.tim_c5_error_log (
  id bigserial primary key, actor_kind text, message text not null,
  build text, created_at timestamptz not null default now());
alter table public.tim_c5_error_log enable row level security;

create or replace function public.tim_c1_prefs_set(
  p_reg_id text, p_code text, p_prefs jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_clean jsonb;
begin
  if coalesce(public.tim_ann_my_proof(p_reg_id, p_code), '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  if p_prefs is null or jsonb_typeof(p_prefs) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'bad_prefs'); end if;
  v_clean := jsonb_build_object(
    'fontScale', least(130, greatest(90,
      coalesce(nullif(p_prefs ->> 'fontScale', '')::int, 100))),
    'dark', coalesce((p_prefs ->> 'dark')::boolean, false),
    'notif', jsonb_build_object(
      'lecture', coalesce((p_prefs -> 'notif' ->> 'lecture')::boolean, true),
      'announcement', coalesce((p_prefs -> 'notif' ->> 'announcement')::boolean, true),
      'exam', coalesce((p_prefs -> 'notif' ->> 'exam')::boolean, true),
      'schedule', coalesce((p_prefs -> 'notif' ->> 'schedule')::boolean, true)));
  insert into public.tim_c1_student_prefs (reg_id, prefs, updated_at)
  values (btrim(p_reg_id), v_clean, now())
  on conflict (reg_id) do update set prefs = excluded.prefs, updated_at = now();
  return jsonb_build_object('ok', true, 'prefs', v_clean);
end;
$$;
grant execute on function public.tim_c1_prefs_set(text, text, jsonb) to anon, authenticated;

create or replace function public.tim_c1_prefs_get(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.tim_ann_my_proof(p_reg_id, p_code), '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  return jsonb_build_object('ok', true, 'prefs',
    coalesce((select prefs from public.tim_c1_student_prefs
               where reg_id = btrim(p_reg_id)), '{}'::jsonb),
    'favs', coalesce((select jsonb_agg(file_id) from public.tim_c3_student_favs
                       where reg_id = btrim(p_reg_id)), '[]'::jsonb));
end;
$$;
grant execute on function public.tim_c1_prefs_get(text, text) to anon, authenticated;

create or replace function public.tim_c3_fav_toggle(
  p_reg_id text, p_code text, p_file_id text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if coalesce(public.tim_ann_my_proof(p_reg_id, p_code), '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required'); end if;
  if btrim(coalesce(p_file_id, '')) = '' or length(p_file_id) > 200 then
    return jsonb_build_object('ok', false, 'error', 'bad_file_id'); end if;
  delete from public.tim_c3_student_favs
   where reg_id = btrim(p_reg_id) and file_id = btrim(p_file_id);
  get diagnostics v_n = row_count;
  if v_n = 0 then
    insert into public.tim_c3_student_favs (reg_id, file_id)
    values (btrim(p_reg_id), btrim(p_file_id))
    on conflict do nothing;
    return jsonb_build_object('ok', true, 'fav', true);
  end if;
  return jsonb_build_object('ok', true, 'fav', false);
end;
$$;
grant execute on function public.tim_c3_fav_toggle(text, text, text) to anon, authenticated;

create or replace function public.tim_c5_error_log(
  p_code text, p_message text, p_build text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  if coalesce(v_actor ->> 'kind', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  if btrim(coalesce(p_message, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'message_required'); end if;
  insert into public.tim_c5_error_log (actor_kind, message, build)
  values (v_actor ->> 'kind', left(p_message, 300), left(coalesce(p_build, ''), 40));
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_c5_error_log(text, text, text) to anon, authenticated;

create or replace function public.tim_c5_errors_list(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  if coalesce(v_actor ->> 'kind', '') <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  return jsonb_build_object('ok', true, 'items', coalesce((
    select jsonb_agg(jsonb_build_object('at', created_at, 'kind', actor_kind,
             'message', message, 'build', build) order by created_at desc)
      from (select * from public.tim_c5_error_log
             order by created_at desc limit 50) s), '[]'::jsonb));
end;
$$;
grant execute on function public.tim_c5_errors_list(text) to anon, authenticated;

-- Verification (dummy credentials only): all must refuse.
select 'c prefs bogus refused' as check_name,
  public.tim_c1_prefs_set('00000000', 'bogus-dummy-code', '{}'::jsonb) ->> 'error' as result
union all select 'c prefs null refused',
  public.tim_c1_prefs_get(null, null) ->> 'error'
union all select 'c fav bogus refused',
  public.tim_c3_fav_toggle('00000000', 'bogus-dummy-code', 'x') ->> 'error'
union all select 'c error bogus refused',
  public.tim_c5_error_log('bogus-dummy-code', 'x', 'b') ->> 'error'
union all select 'c errors list empty refused',
  public.tim_c5_errors_list('') ->> 'error';
