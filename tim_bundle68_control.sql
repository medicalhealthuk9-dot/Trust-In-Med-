-- SQL #61 Bundle 68 SA control centre + student feedback.
-- Parent runs after #60. Idempotent/additive. NULL-gate rule.
create table if not exists public.tim_control_flags68 (
  id int primary key check (id = 1),
  flags jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by text not null default ''
);
alter table public.tim_control_flags68 enable row level security;
create table if not exists public.tim_feedback68 (
  id uuid primary key default gen_random_uuid(),
  reg_id text not null, category text not null, message text not null,
  status text not null default 'new',
  created_at timestamptz not null default now()
);
alter table public.tim_feedback68 enable row level security;
create index if not exists tim_feedback68_idx on public.tim_feedback68(created_at desc);

-- Public read: flags contain no secrets, every device must see them.
create or replace function public.tim_bundle68_flags_get68()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  select flags into v from public.tim_control_flags68 where id = 1;
  return jsonb_build_object('ok', true, 'flags', coalesce(v, '{}'::jsonb));
end; $$;
grant execute on function public.tim_bundle68_flags_get68() to anon, authenticated;

-- SA only set, sanitised keys.
create or replace function public.tim_bundle68_flags_set68(p_code text, p_flags jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_clean jsonb := '{}'::jsonb; k text;
begin
  if coalesce(v_actor->>'kind','') is distinct from 'super'
     and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if p_flags is null or jsonb_typeof(p_flags) <> 'object' then
    return jsonb_build_object('ok',false,'error','bad_flags'); end if;
  foreach k in array array['announcements','schedule','lectures','quizzes','results','attendance','excuses','messages','maintenance'] loop
    v_clean := v_clean || jsonb_build_object(k,
      case when k = 'maintenance'
        then jsonb_typeof(p_flags->k) = 'boolean' and (p_flags->>k) = 'true'
        else not (jsonb_typeof(p_flags->k) = 'boolean' and (p_flags->>k) = 'false') end);
  end loop;
  v_clean := v_clean || jsonb_build_object('banner',
    left(btrim(coalesce(p_flags->>'banner','')), 200));
  insert into public.tim_control_flags68 (id, flags, updated_at, updated_by)
  values (1, v_clean, now(), 'Super Admin')
  on conflict (id) do update set flags = excluded.flags,
    updated_at = now(), updated_by = 'Super Admin';
  perform public.tim_fix23_audit23(v_actor, 'CONTROL_FLAGS68', v_clean::text);
  return jsonb_build_object('ok', true, 'flags', v_clean,
    'verified', exists(select 1 from public.tim_control_flags68
      where id = 1 and flags = v_clean));
end; $$;
grant execute on function public.tim_bundle68_flags_set68(text, jsonb) to anon, authenticated;

create or replace function public.tim_bundle68_feedback_submit68(
  p_reg_id text, p_code text, p_category text, p_message text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if coalesce(p_category,'') not in ('اقتراح ميزة','مشكلة واجهتني','طلب محاضرة/ملزمة','أخرى') then
    return jsonb_build_object('ok',false,'error','bad_category'); end if;
  if length(btrim(coalesce(p_message,''))) < 3 or length(btrim(p_message)) > 600 then
    return jsonb_build_object('ok',false,'error','bad_message'); end if;
  if (select count(*) from public.tim_feedback68
       where reg_id = btrim(p_reg_id) and created_at > now() - interval '1 day') >= 5 then
    return jsonb_build_object('ok',false,'error','rate_limited'); end if;
  insert into public.tim_feedback68 (reg_id, category, message)
  values (btrim(p_reg_id), p_category, btrim(p_message)) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id,
    'verified', exists(select 1 from public.tim_feedback68 where id = v_id));
end; $$;
grant execute on function public.tim_bundle68_feedback_submit68(text,text,text,text) to anon, authenticated;

create or replace function public.tim_bundle68_feedback_list68(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
begin
  if coalesce(v_actor->>'kind','') is distinct from 'super'
     and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  return jsonb_build_object('ok', true, 'items', coalesce((
    select jsonb_agg(jsonb_build_object('id',f.id,'reg_id',f.reg_id,
      'name',coalesce(st.name,''),'category',f.category,'message',f.message,
      'status',f.status,'created_at',f.created_at) order by f.created_at desc)
    from (select * from public.tim_feedback68 order by created_at desc limit 100) f
    left join public.tim_students st on st.reg_id = f.reg_id), '[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle68_feedback_list68(text) to anon, authenticated;

select 'flags set bogus' as check_name, public.tim_bundle68_flags_set68('bogus-dummy','{"maintenance":true}'::jsonb) ->> 'error' as result
union all select 'flags set null', public.tim_bundle68_flags_set68(null,null) ->> 'error'
union all select 'flags get ok', public.tim_bundle68_flags_get68() ->> 'ok'
union all select 'feedback bogus', public.tim_bundle68_feedback_submit68('00000000','bogus-dummy','أخرى','رسالة كافية') ->> 'error'
union all select 'feedback null', public.tim_bundle68_feedback_submit68(null,null,null,null) ->> 'error'
union all select 'feedback list bogus', public.tim_bundle68_feedback_list68('bogus-dummy') ->> 'error'
union all select 'feedback list null', public.tim_bundle68_feedback_list68(null) ->> 'error'
union all select 'flags table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_control_flags68');
