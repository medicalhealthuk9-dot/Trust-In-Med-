-- SQL #74 Bundle89 student affairs. Parent after #73.
create table if not exists public.tim_affairs_blocks89(reg_id text primary key,blocked_by text not null default '',reason text not null default '',created_at timestamptz not null default now());
alter table public.tim_affairs_blocks89 enable row level security;
create table if not exists public.tim_suggestions89(id uuid primary key default gen_random_uuid(),reg_id text not null,message text not null,reply text not null default '',status text not null default 'open',created_at timestamptz not null default now());
alter table public.tim_suggestions89 enable row level security;
alter table public.tim_appeals78 add column if not exists reply text not null default '';
create or replace function public.tim89_staff(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin if coalesce(v->>'kind','') in ('super','rep') or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin' then return v; end if; return null; end; $$;
revoke execute on function public.tim89_staff(text) from public,anon,authenticated;
create or replace function public.tim_bundle89_inbox89(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if public.tim89_staff(p_code) is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,
 'support',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'reg_id',s.reg_id,'sender_name',coalesce(st.name,''),'group',coalesce(st.theo_group,'')||'/'||coalesce(st.prac_group,''),'message',s.message,'reply',s.reply,'status',s.status,'blocked',exists(select 1 from public.tim_affairs_blocks89 b where b.reg_id=s.reg_id),'at',s.created_at) order by s.created_at desc) from (select * from public.tim_support76 order by created_at desc limit 50) s left join public.tim_students st on st.reg_id=s.reg_id),'[]'::jsonb),
 'anon',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'subject',q.subject,'question',q.question,'answer',q.answer,'at',q.created_at) order by q.created_at desc) from (select * from public.tim_anon_q75 order by created_at desc limit 50) q),'[]'::jsonb),
 'excuses',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'reg_id',e.reg_id,'sender_name',coalesce(st.name,''),'subject',e.subject,'reason',e.reason,'status',e.status,'at',e.created_at) order by e.created_at desc) from (select * from public.tim_absence_excuses order by created_at desc limit 50) e left join public.tim_students st on st.reg_id=e.reg_id),'[]'::jsonb),
 'appeals',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'reg_id',a.reg_id,'sender_name',coalesce(st.name,''),'subject',a.subject,'body',a.body,'reply',a.reply,'status',a.status,'at',a.created_at) order by a.created_at desc) from (select * from public.tim_appeals78 order by created_at desc limit 50) a left join public.tim_students st on st.reg_id=a.reg_id),'[]'::jsonb),
 'suggestions',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'reg_id',g.reg_id,'sender_name',coalesce(st.name,''),'message',g.message,'reply',g.reply,'status',g.status,'at',g.created_at) order by g.created_at desc) from (select * from public.tim_suggestions89 order by created_at desc limit 50) g left join public.tim_students st on st.reg_id=g.reg_id),'[]'::jsonb),
 'honor',coalesce((select jsonb_agg(jsonb_build_object('id',h.id,'reg_id',h.reg_id,'name',h.name,'reason',h.reason,'approved',h.approved) order by h.created_at desc) from (select * from public.tim_honor76 order by created_at desc limit 50) h),'[]'::jsonb),
 'shared',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'reg_id',s.reg_id,'subject',s.subject,'question',s.question,'approved',s.approved) order by s.created_at desc) from (select * from public.tim_shared76 where not approved order by created_at desc limit 50) s),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle89_inbox89(text) to anon,authenticated;
create or replace function public.tim_bundle89_reply89(p_code text,p_kind text,p_id uuid,p_reply text,p_status text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim89_staff(p_code); v_n int:=0; begin
 if v is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_reply,'')))<2 then return jsonb_build_object('ok',false,'error','bad_reply'); end if;
 if p_kind='support' then update public.tim_support76 set reply=left(btrim(p_reply),1000),status=coalesce(nullif(p_status,''),'answered') where id=p_id;
 elsif p_kind='appeal' then update public.tim_appeals78 set reply=left(btrim(p_reply),1000),status=coalesce(nullif(p_status,''),'answered') where id=p_id;
 elsif p_kind='suggestion' then update public.tim_suggestions89 set reply=left(btrim(p_reply),1000),status=coalesce(nullif(p_status,''),'answered') where id=p_id;
 else return jsonb_build_object('ok',false,'error','bad_kind'); end if;
 get diagnostics v_n=row_count;
 perform public.tim_fix23_audit23(v,'AFFAIRS_REPLY',p_kind||' '||p_id::text);
 return jsonb_build_object('ok',v_n>0,'verified',v_n>0); end; $$;
grant execute on function public.tim_bundle89_reply89(text,text,uuid,text,text) to anon,authenticated;
create or replace function public.tim_affairs_block89(p_code text,p_reg_id text,p_reason text,p_block boolean) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim89_staff(p_code); begin
 if v is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(p_block,true) then insert into public.tim_affairs_blocks89(reg_id,blocked_by,reason) values(btrim(p_reg_id),coalesce(v->>'name',v->>'kind'),left(btrim(coalesce(p_reason,'')),300)) on conflict(reg_id) do update set reason=excluded.reason;
 else delete from public.tim_affairs_blocks89 where reg_id=btrim(p_reg_id); end if;
 perform public.tim_fix23_audit23(v,'AFFAIRS_BLOCK',btrim(p_reg_id)||' '||coalesce(p_block,true)::text);
 return jsonb_build_object('ok',true,'blocked',exists(select 1 from public.tim_affairs_blocks89 where reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_affairs_block89(text,text,text,boolean) to anon,authenticated;
create or replace function public.tim_bundle89_complaint89(p_reg_id text,p_code text,p_kind text,p_message text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if exists(select 1 from public.tim_affairs_blocks89 where reg_id=btrim(p_reg_id)) then return jsonb_build_object('ok',false,'error','blocked'); end if;
 if length(btrim(coalesce(p_message,'')))<5 or length(p_message)>1000 then return jsonb_build_object('ok',false,'error','bad_message'); end if;
 if (select count(*) from public.tim_support76 where reg_id=btrim(p_reg_id) and created_at>now()-interval '1 day')>=3 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
 if p_kind='suggestion' then insert into public.tim_suggestions89(reg_id,message) values(btrim(p_reg_id),btrim(p_message)) returning id into v_id;
 else insert into public.tim_support76(reg_id,message) values(btrim(p_reg_id),left(coalesce(nullif(p_kind,''),'شكوى')||': ',30)||btrim(p_message)) returning id into v_id; end if;
 return jsonb_build_object('ok',true,'id',v_id,'verified',v_id is not null); end; $$;
grant execute on function public.tim_bundle89_complaint89(text,text,text,text) to anon,authenticated;
select 'inbox bogus' as check_name, public.tim_bundle89_inbox89('bogus-dummy') ->> 'error' as result
union all select 'reply bogus', public.tim_bundle89_reply89('bogus-dummy','support','00000000-0000-0000-0000-000000000000','رد','answered') ->> 'error'
union all select 'block bogus', public.tim_affairs_block89('bogus-dummy','27120034','x',true) ->> 'error'
union all select 'complaint bogus', public.tim_bundle89_complaint89('00000000','bogus-dummy','شكوى','رسالة كافية هنا') ->> 'error'
union all select 'blocks table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_affairs_blocks89');
