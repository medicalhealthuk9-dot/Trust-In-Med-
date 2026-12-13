-- SQL #60 Bundle 67 owner decisions. Parent runs after #59. Idempotent.
-- 1) Lecture cloud window 48h -> 7 days in EVERY tim_* function that
--    carries interval '48 hours', EXCEPT tim64_errors_trends (its 48h
--    is the prev-24h error window, not lectures).
-- 2) Storage guard: report + refuse new lecture uploads when total
--    stored lecture bytes exceed cap (honest, checked in upload RPCs
--    via trigger on tim_lecture_files insert).
-- 3) Web Push subscriptions (own student proof only).
do $$
declare r record; v_def text; v_new text; v_n int := 0;
begin
  for r in select p.oid, p.proname from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname like 'tim%'
     and p.proname <> 'tim64_errors_trends'
  loop
    v_def := pg_get_functiondef(r.oid);
    if position('interval ''48 hours''' in v_def) > 0 then
      v_new := replace(v_def, 'interval ''48 hours''', 'interval ''7 days''');
      execute v_new;
      v_n := v_n + 1;
    end if;
  end loop;
  raise notice 'bundle67 window rewritten functions: %', v_n;
end $$;

-- Storage guard trigger: cap total lecture storage at 400 MB
-- (base64 length sum). Existing rows untouched; only new inserts
-- refused honestly when full, so 7-day window cannot fill the DB.
create or replace function public.tim_bundle67_storage_guard67()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_total bigint;
begin
  select coalesce(sum(length(coalesce(data_base64,''))),0) into v_total
    from public.tim_lecture_files where deleted_at is null;
  if v_total + length(coalesce(new.data_base64,'')) > 400 * 1024 * 1024 then
    raise exception 'storage_full: lecture storage cap reached';
  end if;
  return new;
end; $$;
drop trigger if exists tim_bundle67_storage_guard67_trg on public.tim_lecture_files;
create trigger tim_bundle67_storage_guard67_trg
  before insert on public.tim_lecture_files
  for each row execute function public.tim_bundle67_storage_guard67();

create table if not exists public.tim_push_subscriptions67 (
  id uuid primary key default gen_random_uuid(),
  reg_id text not null, endpoint text not null unique,
  subscription jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.tim_push_subscriptions67 enable row level security;

create or replace function public.tim_bundle67_push_subscribe67(
  p_reg_id text, p_code text, p_subscription jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ep text := btrim(coalesce(p_subscription ->> 'endpoint',''));
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if v_ep = '' or length(v_ep) > 1000
     or p_subscription -> 'keys' is null then
    return jsonb_build_object('ok',false,'error','bad_subscription'); end if;
  insert into public.tim_push_subscriptions67 (reg_id, endpoint, subscription)
  values (btrim(p_reg_id), v_ep, p_subscription)
  on conflict (endpoint) do update
    set reg_id = excluded.reg_id, subscription = excluded.subscription,
        updated_at = now();
  return jsonb_build_object('ok',true,'verified',
    exists(select 1 from public.tim_push_subscriptions67
            where endpoint = v_ep and reg_id = btrim(p_reg_id)));
end; $$;
grant execute on function public.tim_bundle67_push_subscribe67(text,text,jsonb)
  to anon, authenticated;

-- Verification bogus refusals + window check
select 'push bogus' as check_name,
  public.tim_bundle67_push_subscribe67('00000000','bogus-dummy','{"endpoint":"https://x","keys":{}}'::jsonb) ->> 'error' as result
union all select 'push null',
  public.tim_bundle67_push_subscribe67(null,null,null) ->> 'error'
union all select 'push table',
  (select count(*)::text from information_schema.tables
    where table_schema='public' and table_name='tim_push_subscriptions67')
union all select 'storage trigger',
  (select count(*)::text from pg_trigger
    where tgname='tim_bundle67_storage_guard67_trg')
union all select 'remaining 48h lecture fns',
  (select count(*)::text from pg_proc p
     join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname like 'tim%'
      and p.proname <> 'tim64_errors_trends'
      and pg_get_functiondef(p.oid) like '%interval ''48 hours''%');
