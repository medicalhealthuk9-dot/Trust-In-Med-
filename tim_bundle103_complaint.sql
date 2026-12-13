-- SQL #84 complaint accept device-session token (read-only/linked student)
create or replace function public.tim_bundle89_complaint89(p_reg_id text,p_code text,p_kind text,p_message text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if btrim(coalesce(p_reg_id,''))='' or not (public.tim_fix12_student_proof(btrim(p_reg_id),p_code) or public.tim_ann_my_proof(btrim(p_reg_id),p_code)='STUDENT') then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if exists(select 1 from public.tim_affairs_blocks89 where reg_id=btrim(p_reg_id)) then return jsonb_build_object('ok',false,'error','blocked'); end if;
 if length(btrim(coalesce(p_message,'')))<5 or length(p_message)>1000 then return jsonb_build_object('ok',false,'error','bad_message'); end if;
 if (select count(*) from public.tim_support76 where reg_id=btrim(p_reg_id) and created_at>now()-interval '1 day')>=3 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
 if p_kind='suggestion' then insert into public.tim_suggestions89(reg_id,message) values(btrim(p_reg_id),btrim(p_message)) returning id into v_id;
 else insert into public.tim_support76(reg_id,message) values(btrim(p_reg_id),left(coalesce(nullif(p_kind,''),'شكوى')||': ',30)||btrim(p_message)) returning id into v_id; end if;
 return jsonb_build_object('ok',true,'id',v_id,'verified',v_id is not null); end; $$;
grant execute on function public.tim_bundle89_complaint89(text,text,text,text) to anon,authenticated;
select 'complaint bogus' as check_name,public.tim_bundle89_complaint89('27120034','bogus-dummy','شكوى','رسالة كافية هنا')->>'error' as result union all select 'complaint device bogus',public.tim_bundle89_complaint89('27120034','timdev_bogus','شكوى','رسالة كافية هنا')->>'error';
