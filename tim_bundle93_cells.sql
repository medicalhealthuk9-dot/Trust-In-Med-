-- SQL #77 Bundle93 cell recount fixes: Rep delete-all scoped, affairs inbox scoped
create or replace function public.tim_bundle65_delete_all_results65(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_deleted int; v_remaining int; v_scope text;
begin
 if v_actor is null or coalesce(v_actor->>'kind','') not in ('super','admin','rep') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(v_actor->>'kind','')='rep' then
  v_scope:=coalesce(v_actor->>'scope','');
  if v_scope not in ('boys','girls') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  delete from public.tim_student_results r where public.tim_fix23_student_gender_scope(r.reg_id)=v_scope;
 else
  delete from public.tim_student_results r where true;
 end if;
 get diagnostics v_deleted=row_count;
 select count(*) into v_remaining from public.tim_student_results r where v_scope is null or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope;
 perform public.tim_fix23_audit23(v_actor,'RESULTS_DELETE_ALL','rows '||v_deleted::text||' scope '||coalesce(v_scope,'all'));
 return jsonb_build_object('ok',v_remaining=0,'deleted',v_deleted,'remaining',v_remaining,'verified_gone',v_remaining=0,'scope',coalesce(v_scope,'all'));
end; $$;
grant execute on function public.tim_bundle65_delete_all_results65(text) to anon,authenticated;
-- affairs inbox: scope Rep to own gender via in-place definition guard on reg lists is complex;
-- replace with scoped version filtering every reg-bearing section
create or replace function public.tim_bundle89_inbox89(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim89_staff(p_code); v_scope text; begin
 if v is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 v_scope:=case when coalesce(v->>'kind','')='rep' then coalesce(v->>'scope','') else 'all' end;
 if v_scope not in ('all','boys','girls') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,
 'support',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'reg_id',s.reg_id,'sender_name',coalesce(st.name,''),'group',coalesce(st.theo_group,'')||'/'||coalesce(st.prac_group,''),'message',s.message,'reply',s.reply,'status',s.status,'blocked',exists(select 1 from public.tim_affairs_blocks89 b where b.reg_id=s.reg_id),'at',s.created_at) order by s.created_at desc) from (select * from public.tim_support76 where v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope order by created_at desc limit 50) s left join public.tim_students st on st.reg_id=s.reg_id),'[]'::jsonb),
 'anon',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'subject',q.subject,'question',q.question,'answer',q.answer,'at',q.created_at) order by q.created_at desc) from (select * from public.tim_anon_q75 order by created_at desc limit 50) q),'[]'::jsonb),
 'excuses',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'reg_id',e.reg_id,'sender_name',coalesce(st.name,''),'subject',e.subject,'reason',e.reason,'status',e.status,'at',e.created_at) order by e.created_at desc) from (select * from public.tim_absence_excuses where v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope order by created_at desc limit 50) e left join public.tim_students st on st.reg_id=e.reg_id),'[]'::jsonb),
 'appeals',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'reg_id',a.reg_id,'sender_name',coalesce(st.name,''),'subject',a.subject,'body',a.body,'reply',a.reply,'status',a.status,'at',a.created_at) order by a.created_at desc) from (select * from public.tim_appeals78 where v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope order by created_at desc limit 50) a left join public.tim_students st on st.reg_id=a.reg_id),'[]'::jsonb),
 'suggestions',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'reg_id',g.reg_id,'sender_name',coalesce(st.name,''),'message',g.message,'reply',g.reply,'status',g.status,'at',g.created_at) order by g.created_at desc) from (select * from public.tim_suggestions89 where v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope order by created_at desc limit 50) g left join public.tim_students st on st.reg_id=g.reg_id),'[]'::jsonb),
 'honor',coalesce((select jsonb_agg(jsonb_build_object('id',h.id,'reg_id',h.reg_id,'name',h.name,'reason',h.reason,'approved',h.approved) order by h.created_at desc) from (select * from public.tim_honor76 where v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope order by created_at desc limit 50) h),'[]'::jsonb),
 'shared',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'reg_id',s.reg_id,'subject',s.subject,'question',s.question,'approved',s.approved) order by s.created_at desc) from (select * from public.tim_shared76 where not approved and (v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope) order by created_at desc limit 50) s),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle89_inbox89(text) to anon,authenticated;
select 'delete-all bogus' as check_name, public.tim_bundle65_delete_all_results65('bogus-dummy')->>'error' as result
union all select 'delete-all null', public.tim_bundle65_delete_all_results65(null)->>'error'
union all select 'inbox bogus', public.tim_bundle89_inbox89('bogus-dummy')->>'error'
union all select 'inbox null', public.tim_bundle89_inbox89(null)->>'error';
