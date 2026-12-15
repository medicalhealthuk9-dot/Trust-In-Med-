-- SQL #97 Bundle128 push auto-enable + scoped send. Parent runs after #96.
-- Root gaps: (1) subscribe94 accepted only personal-code student proof,
-- so a restored enter-once student (device token) or Google-JWT linked
-- student could not cloud-save a push subscription -> auto-enable died.
-- (2) push list had no per-student scope, so results push went to ALL.
-- Fix: subscribe accepts tim_ann_my_proof='STUDENT' (JWT-linked OR
-- device token linked exactly to this reg OR personal code); list94
-- gains REGS:<reg,reg,...> (results: only saved students), Rep REGS
-- intersected with own gender server-side. Idempotent.
create or replace function pg_temp.tim128_patch(p_sig text,p_marker text,p_pat text,p_rep text)
returns void language plpgsql as $$ declare v_def text; v_new text; begin
 select pg_get_functiondef(to_regprocedure(p_sig)) into v_def;
 if v_def is null then raise exception 'tim128 missing %',p_sig; end if;
 if position(p_marker in v_def)>0 then return; end if;
 v_new:=regexp_replace(v_def,p_pat,p_rep,'g');
 if v_new=v_def then raise exception 'tim128 anchor not found in %',p_sig; end if;
 execute v_new; end $$;
-- 1) subscribe: JWT/device/personal student proof
select pg_temp.tim128_patch('public.tim_bundle94_push_subscribe94(text,text,text,jsonb)','tim128sub',
 'if not \(\(btrim\(coalesce\(p_reg_id,''''\)\)<>'''' and public\.tim_fix12_student_proof\(btrim\(p_reg_id\),p_code\)\)',
 $r$if not ((btrim(coalesce(p_reg_id,''))<>'' and (public.tim_fix12_student_proof(btrim(p_reg_id),p_code) or coalesce(public.tim_ann_my_proof(btrim(p_reg_id),p_code),'')='STUDENT' /*tim128sub*/)$r$);
-- 2) list94 full replace (Bundle113 scoped version + REGS)
create or replace function public.tim_bundle94_push_list94(p_code text,p_scope text default 'ALL')
returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v->>'kind','');
 v_rscope text:=coalesce(v->>'scope',''); v_scope text:=upper(btrim(coalesce(p_scope,'ALL')));
begin
 if v_kind in ('super','admin') or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') in ('Super Admin','Admin') then null;
 elsif v_kind='rep' and v_rscope in ('boys','girls') then
   if v_scope in ('ALL','') then v_scope:=case when v_rscope='boys' then 'THEO-B' else 'THEO-A' end;
   elsif v_scope='THEO-B' and v_rscope<>'boys' then return jsonb_build_object('ok',false,'error','forbidden');
   elsif v_scope='THEO-A' and v_rscope<>'girls' then return jsonb_build_object('ok',false,'error','forbidden');
   elsif v_scope ~ '^PRAC-[0-9]+$' and not ((v_rscope='boys' and substring(v_scope from 6)::int between 10 and 19) or (v_rscope='girls' and substring(v_scope from 6)::int between 1 and 9)) then return jsonb_build_object('ok',false,'error','forbidden');
   elsif v_scope ~ '^REGS:[0-9,]+$' then null; /*tim128regs rep intersect below*/
   elsif v_scope not in ('THEO-A','THEO-B') and v_scope !~ '^PRAC-[0-9]+$' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 else return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if v_scope !~ '^(ALL|THEO-[AB]|PRAC-[0-9]+|REGS:[0-9,]+)$' and v_scope<>'' then
   return jsonb_build_object('ok',false,'error','bad_scope'); end if;
 return jsonb_build_object('ok',true,'scope',v_scope,'items',coalesce((select jsonb_agg(jsonb_build_object('reg_id',s.reg_id,'subscription',s.subscription)) from (select * from public.tim_push_subscriptions67 order by updated_at desc limit 500) s
  where case
   when v_scope ~ '^REGS:[0-9,]+$' then s.reg_id = any(string_to_array(substring(v_scope from 6),','))
     and (v_kind<>'rep' or public.tim_fix23_student_gender_scope(s.reg_id)=v_rscope) /*tim128regs*/
   else v_scope in ('ALL','') or s.reg_id like 'staff:%'
     or (v_scope='THEO-B' and public.tim_fix23_student_gender_scope(s.reg_id)='boys')
     or (v_scope='THEO-A' and public.tim_fix23_student_gender_scope(s.reg_id)='girls')
     or (v_scope ~ '^PRAC-[0-9]+$' and exists(select 1 from public.tim_students st where st.reg_id=s.reg_id and public.tim_fix23_prac_int(st.prac_group)=substring(v_scope from 6)::int))
  end),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle94_push_list94(text,text) to anon,authenticated;
-- verify markers + bogus refused everywhere (no leak)
select 'sub128' as check_name,(position('tim128sub' in pg_get_functiondef('public.tim_bundle94_push_subscribe94(text,text,text,jsonb)'::regprocedure))>0)::text as result
union all select 'regs128',(position('tim128regs' in pg_get_functiondef('public.tim_bundle94_push_list94(text,text)'::regprocedure))>0)::text
union all select 'sub bogus',public.tim_bundle94_push_subscribe94('27120034','bogus-dummy','Student','{"endpoint":"https://x","keys":{}}'::jsonb)->>'error'
union all select 'sub device bogus',public.tim_bundle94_push_subscribe94('27120034','timdev_bogus','Student','{"endpoint":"https://x","keys":{}}'::jsonb)->>'error'
union all select 'list bogus',public.tim_bundle94_push_list94('bogus-dummy','ALL')->>'error'
union all select 'list regs bogus',public.tim_bundle94_push_list94('bogus-dummy','REGS:27120034')->>'error'
union all select 'list null',public.tim_bundle94_push_list94(null,'THEO-B')->>'error';
