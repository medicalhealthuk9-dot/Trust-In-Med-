-- SQL #81 Bundle98: Rep (and Admin) add Admins by email. Parent after #80.
-- Owner: Rep everything except Settings; add supervisors, never SA.
-- Existing Admin/Doctor/SA targets stay protected (add/promote only).
create or replace function public.tim_admin_can_manage(p_actor_role text,p_target_role text,p_new_role text)
returns boolean language plpgsql immutable as $$ begin
  if p_actor_role='Super Admin' then return p_new_role is null or p_new_role<>'Super Admin'; end if;
  if p_actor_role in ('Admin','Representative') then
    if p_target_role in ('Super Admin','Doctor','Admin') then return false; end if;
    return p_new_role is null or p_new_role in ('Representative','Student','Doctor','Admin');
  end if; return false; end $$;
revoke execute on function public.tim_admin_can_manage(text,text,text) from public,anon,authenticated;
-- Audit: tim_google_admin_upsert already writes USER_UPSERT via
-- tim_fix23_audit23 with actor + email + final role (verified in code).
select 'can_manage rep->admin' as check_name,public.tim_admin_can_manage('Representative','Student','Admin')::text as result
union all select 'can_manage rep new->admin',public.tim_admin_can_manage('Representative',null,'Admin')::text
union all select 'can_manage rep->sa',public.tim_admin_can_manage('Representative','Student','Super Admin')::text
union all select 'can_manage rep admin target',public.tim_admin_can_manage('Representative','Admin',null)::text
union all select 'can_manage rep doctor target',public.tim_admin_can_manage('Representative','Doctor','Admin')::text
union all select 'upsert bogus',public.tim_google_admin_upsert('bogus-dummy','{"email":"bogus98@example.com","role":"Admin","name":"x"}'::jsonb)->>'error';
