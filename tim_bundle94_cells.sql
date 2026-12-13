-- SQL #78 Bundle94 first10: A4 push scoped+staff, E8 support
alter table public.tim_push_subscriptions67 add column if not exists role text not null default 'Student';
create or replace function public.tim_bundle94_push_subscribe94(p_reg_id text,p_code text,p_role text,p_subscription jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$ declare v_ep text:=btrim(coalesce(p_subscription->>'endpoint','')); v_actor jsonb; begin
 if v_ep='' or length(v_ep)>1000 or p_subscription->'keys' is null then return jsonb_build_object('ok',false,'error','bad_subscription'); end if;
 v_actor:=public.tim_fix23_actor23(p_code);
 if not ((btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code))
   or coalesce(v_actor->>'kind','') in ('super','admin','rep','doctor')
   or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') in ('Super Admin','Admin','Doctor'))
 then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 insert into public.tim_push_subscriptions67(reg_id,endpoint,subscription,role)
 values(coalesce(nullif(btrim(p_reg_id),''),'staff:'||coalesce(v_actor->>'kind',p_role,'staff')),v_ep,p_subscription,left(coalesce(nullif(p_role,''),'Student'),40))
 on conflict(endpoint) do update set reg_id=excluded.reg_id,subscription=excluded.subscription,role=excluded.role,updated_at=now();
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_push_subscriptions67 where endpoint=v_ep));
end; $$;
grant execute on function public.tim_bundle94_push_subscribe94(text,text,text,jsonb) to anon,authenticated;
create or replace function public.tim_bundle94_push_list94(p_code text,p_scope text default 'ALL')
returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); v_scope text:=upper(btrim(coalesce(p_scope,'ALL'))); begin
 if coalesce(v->>'kind','') not in ('super','admin','rep','doctor') and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') not in ('Super Admin','Admin') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('reg_id',s.reg_id,'subscription',s.subscription)) from (select * from public.tim_push_subscriptions67 order by updated_at desc limit 500) s
  where v_scope in ('ALL','') or s.reg_id like 'staff:%'
   or (v_scope='THEO-B' and public.tim_fix23_student_gender_scope(s.reg_id)='boys')
   or (v_scope='THEO-A' and public.tim_fix23_student_gender_scope(s.reg_id)='girls')
   or (v_scope ~ '^PRAC-[0-9]+$' and exists(select 1 from public.tim_students st where st.reg_id=s.reg_id and public.tim_fix23_prac_int(st.prac_group)=substring(v_scope from 6)::int))),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle94_push_list94(text,text) to anon,authenticated;
select 'push sub bogus' as check_name, public.tim_bundle94_push_subscribe94('00000000','bogus-dummy','Student','{"endpoint":"https://x","keys":{}}'::jsonb)->>'error' as result
union all select 'push list bogus', public.tim_bundle94_push_list94('bogus-dummy','ALL')->>'error'
union all select 'push list null', public.tim_bundle94_push_list94(null,'THEO-B')->>'error'
union all select 'role column', (select count(*)::text from information_schema.columns where table_name='tim_push_subscriptions67' and column_name='role');
