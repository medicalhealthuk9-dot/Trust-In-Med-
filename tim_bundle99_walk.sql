-- SQL #82 Bundle99 walkthrough: empty QR/seat server validation + SA TEST cleanup
create or replace function public.tim_bundle76_qr_scan76(p_reg_id text,p_code text,p_qr text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if btrim(coalesce(p_qr,''))='' then return jsonb_build_object('ok',false,'error','empty_qr'); end if;
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select id into v_id from public.tim_qr76 where code=upper(btrim(p_qr)) and expires_at>now();
 if v_id is null then return jsonb_build_object('ok',false,'error','qr_expired_or_wrong'); end if;
 insert into public.tim_qr_scans76(qr_id,reg_id) values(v_id,btrim(p_reg_id)) on conflict do nothing;
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_qr_scans76 where qr_id=v_id and reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle76_qr_scan76(text,text,text) to anon,authenticated;
create or replace function public.tim_bundle78_seat78(p_code text,p_reg_id text,p_exam text,p_room text,p_seat text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if btrim(coalesce(p_reg_id,''))='' or btrim(coalesce(p_exam,''))='' or btrim(coalesce(p_room,''))='' or btrim(coalesce(p_seat,''))='' then return jsonb_build_object('ok',false,'error','empty_seat'); end if;
 if not public.tim78_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 insert into public.tim_exam_seats78(reg_id,exam,room,seat) values(btrim(p_reg_id),left(btrim(p_exam),100),left(btrim(p_room),100),left(btrim(p_seat),50)) on conflict(reg_id) do update set exam=excluded.exam,room=excluded.room,seat=excluded.seat,updated_at=now();
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_exam_seats78 where reg_id=btrim(p_reg_id) and seat=left(btrim(p_seat),50))); end; $$;
grant execute on function public.tim_bundle78_seat78(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle99_cleanup99(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); a int:=0; l int:=0; r int:=0; begin
 if coalesce(v->>'kind','')<>'super' and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')<>'Super Admin' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 delete from public.tim_announcements where title ilike 'TEST-%'; get diagnostics a=row_count;
 delete from public.tim_lecture_files where title ilike 'TEST-%'; get diagnostics l=row_count;
 delete from public.tim_student_results where exam_name ilike 'TEST-%'; get diagnostics r=row_count;
 perform public.tim_fix23_audit23(v,'CLEANUP_TEST99',a||'/'||l||'/'||r);
 return jsonb_build_object('ok',true,'deleted',jsonb_build_object('announcements',a,'lectures',l,'results',r),'verified',(select count(*) from public.tim_announcements where title ilike 'TEST-%')=0); end; $$;
grant execute on function public.tim_bundle99_cleanup99(text) to anon,authenticated;
select 'qr empty' as check_name, public.tim_bundle76_qr_scan76('27120034','x','')->>'error' as result
union all select 'seat empty', public.tim_bundle78_seat78('x','','','','')->>'error'
union all select 'seat bogus', public.tim_bundle78_seat78('bogus-dummy','27120034','Bio','1','1')->>'error'
union all select 'cleanup bogus', public.tim_bundle99_cleanup99('bogus-dummy')->>'error'
union all select 'cleanup null', public.tim_bundle99_cleanup99(null)->>'error';
