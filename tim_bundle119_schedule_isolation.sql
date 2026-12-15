-- SQL #93 Bundle119 schedule isolation (international/university standard).
-- Leak closed: legacy 'official' payload may still carry prac/theo grids;
-- student/doctor readers now receive catalogs/report only. Staff
-- (Rep/Admin/Super Admin) keep full official for publish merge.
-- Scoped readers (jwt/my/for_me) already return own prac+theo only.
create or replace function public.tim_bundle119_official_safe119(p_payload jsonb)
returns jsonb language sql immutable as $$
 select case when p_payload is null then null else jsonb_build_object(
  'catalogs',p_payload->'catalogs','catalogsUpdatedAt',p_payload->>'catalogsUpdatedAt',
  'report',p_payload->'report','reportPublishedAt',p_payload->>'reportPublishedAt') end $$;
revoke execute on function public.tim_bundle119_official_safe119(jsonb) from public,anon,authenticated;
create or replace function public.tim_get_published_schedule(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_payload jsonb; v_actor jsonb; v_role text;
begin
 v_actor:=public.tim_fix23_actor23(p_code); v_role:=public.tim_code_role94(p_code);
 if v_actor is null and v_role is null then return jsonb_build_object('ok',false,'error','invalid access code'); end if;
 select payload into v_payload from public.tim_published_schedule where id='official';
 if coalesce(v_actor->>'kind','') in ('super','admin','rep') or v_role in ('superadmin','admin') then return v_payload; end if;
 return public.tim_bundle119_official_safe119(v_payload);
end $$;
grant execute on function public.tim_get_published_schedule(text) to anon,authenticated;
create or replace function public.tim_get_published_schedule_jwt()
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_email text; v_payload jsonb; v_role text; v_active boolean;
begin
 v_email:=nullif(auth.jwt()->>'email','');
 if v_email is null then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select role,active into v_role,v_active from public.tim_google_users where lower(email)=lower(v_email) limit 1;
 if not found or v_active is false then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select payload into v_payload from public.tim_published_schedule where id='official';
 if v_role in ('Super Admin','Admin','Representative') then return v_payload; end if;
 return public.tim_bundle119_official_safe119(v_payload);
end $$;
grant execute on function public.tim_get_published_schedule_jwt() to anon,authenticated;
-- Audit every schedule publish/unpublish with scope + version timestamp.
create table if not exists public.tim_audit_log (id bigint generated always as identity primary key,action text,details text,actor_role text,actor_name text,actor_email text,created_at timestamptz default now());
alter table public.tim_audit_log enable row level security;
create or replace function public.tim_bundle119_sched_audit119() returns trigger
language plpgsql security definer set search_path=public as $$
begin
 insert into public.tim_audit_log(action,details,actor_role,actor_name,actor_email)
 values('SCHEDULE_'||tg_op,coalesce(new.id,old.id)||' version '||coalesce(new.updated_at,old.updated_at)::text,
  coalesce(new.published_by,old.published_by),coalesce(new.published_by_name,old.published_by_name),coalesce(new.published_by_email,old.published_by_email));
 return coalesce(new,old);
end $$;
drop trigger if exists tim_bundle119_sched_audit119 on public.tim_published_schedule;
create trigger tim_bundle119_sched_audit119 after insert or update or delete on public.tim_published_schedule
for each row execute function public.tim_bundle119_sched_audit119();
-- Synthetic isolation proof in a temp table mirroring fragment rules:
-- prac17 fragment visible to prac17/theoB, excluded prac16/theoA.
select 'official student stripped' as check_name,
 (public.tim_bundle119_official_safe119('{"prac":[1],"theo":{"B":{}},"report":{"x":1}}'::jsonb) ? 'prac')::text as result
union all select 'official report kept',(public.tim_bundle119_official_safe119('{"report":{"x":1}}'::jsonb)->'report'->>'x')
union all select 'bogus official',public.tim_get_published_schedule('bogus-dummy')->>'error'
union all select 'audit trigger',(select count(*)::text from pg_trigger where tgname='tim_bundle119_sched_audit119')
union all select 'prac17 fragment valid',coalesce(public.tim_bundle_fragment_error('sched-prac-17','{"scope":"sched-prac-17","kind":"prac","group":17,"prac":[{"id":17,"lectures":[{"subject":"TEST-119"}]}],"theo":{}}'::jsonb),'valid')
union all select 'prac17 smuggled 16 rejected',coalesce(public.tim_bundle_fragment_error('sched-prac-17','{"scope":"sched-prac-17","kind":"prac","group":17,"prac":[{"id":17},{"id":16}],"theo":{}}'::jsonb),'valid')
union all select 'theoB smuggled A rejected',coalesce(public.tim_bundle_fragment_error('sched-theo-B','{"scope":"sched-theo-B","kind":"theo","group":"B","prac":[],"theo":{"A":{},"B":{}}}'::jsonb),'valid');
