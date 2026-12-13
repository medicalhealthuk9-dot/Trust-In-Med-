-- SQL #73 Bundle88 push list (staff only)
create or replace function public.tim_bundle88_push_list88(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin
 if coalesce(v->>'kind','') not in ('super','admin','rep','doctor') and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') not in ('Super Admin','Admin') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('reg_id',reg_id,'subscription',subscription)) from (select * from public.tim_push_subscriptions67 order by updated_at desc limit 500) s),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle88_push_list88(text) to anon,authenticated;
select 'push list bogus' as check_name, public.tim_bundle88_push_list88('bogus-dummy') ->> 'error' as result
union all select 'push list null', public.tim_bundle88_push_list88(null) ->> 'error'
union all select 'subs table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_push_subscriptions67');
