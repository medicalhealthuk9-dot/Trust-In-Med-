-- SQL #91 Bundle113 deep hidden fix.
-- 1) Drop unauthenticated link overwrite.
drop function if exists public.tim_google_link_regid(text,text);
-- patch helper
create or replace function pg_temp.tim113_patch(p_sig text,p_marker text,p_pat text,p_rep text)
returns void language plpgsql as $$ declare v_def text; v_new text; begin
 select pg_get_functiondef(to_regprocedure(p_sig)) into v_def;
 if v_def is null then raise exception 'tim113 missing %',p_sig; end if;
 if position(p_marker in v_def)>0 then return; end if;
 v_new:=regexp_replace(v_def,p_pat,p_rep,'g');
 if v_new=v_def then raise exception 'tim113 anchor not found in %',p_sig; end if;
 execute v_new; end $$;
-- 2) No relink: already-linked account cannot switch reg id (link-once).
select pg_temp.tim113_patch('public.tim_google_link_self(text)','tim113nore',
 'select lower\(email\) into v_other',
 $r$/*tim113nore*/ if exists(select 1 from public.tim_google_users where lower(email)=v_email and nullif(btrim(coalesce(linked_student_id,'')),'') is not null and btrim(linked_student_id)<>v_reg) then return jsonb_build_object('ok',false,'error','already_linked'); end if; select lower(email) into v_other$r$);
select pg_temp.tim113_patch('public.tim_google_link_by_code(text,text,text)','tim113nore',
 'select lower\(email\) into v_other',
 $r$/*tim113nore*/ if exists(select 1 from public.tim_google_users where lower(email)=v_email and nullif(btrim(coalesce(linked_student_id,'')),'') is not null and btrim(linked_student_id)<>v_reg) then return jsonb_build_object('ok',false,'error','already_linked'); end if; select lower(email) into v_other$r$);
-- 3) Push list scoped: SA/Admin ALL; Rep own gender only (ALL coerced); Doctor/other forbidden.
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
   elsif v_scope not in ('THEO-A','THEO-B') and v_scope !~ '^PRAC-[0-9]+$' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 else return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'scope',v_scope,'items',coalesce((select jsonb_agg(jsonb_build_object('reg_id',s.reg_id,'subscription',s.subscription)) from (select * from public.tim_push_subscriptions67 order by updated_at desc limit 500) s
  where v_scope in ('ALL','') or s.reg_id like 'staff:%'
   or (v_scope='THEO-B' and public.tim_fix23_student_gender_scope(s.reg_id)='boys')
   or (v_scope='THEO-A' and public.tim_fix23_student_gender_scope(s.reg_id)='girls')
   or (v_scope ~ '^PRAC-[0-9]+$' and exists(select 1 from public.tim_students st where st.reg_id=s.reg_id and public.tim_fix23_prac_int(st.prac_group)=substring(v_scope from 6)::int))),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle94_push_list94(text,text) to anon,authenticated;
-- 4) Girls range bug v_hi 19 -> 9 for girls.
select pg_temp.tim113_patch('public.tim_bundle90_overview90(text,text)','tim113girls',
 'v_hi\s*:=\s*case when v_scope=''boys'' then 19 else 19 end',
 $r$v_hi:=case when v_scope='boys' then 19 else 9 end /*tim113girls*/$r$);
select pg_temp.tim113_patch('public.tim_bundle105_reports105(text)','tim113girls',
 'v_hi\s*:=\s*19',
 $r$v_hi:=case when v_scope='boys' then 19 else 9 end /*tim113girls*/$r$);
select pg_temp.tim113_patch('public.tim_bundle108_delivery108(text)','tim113girls',
 'v_hi int\s*:=\s*19',
 $r$v_hi int /*tim113girls*/$r$);
-- delivery108: set v_hi after v_lo assignment if present, else after v_theo
do $$ declare d text; n text; begin
 d:=pg_get_functiondef('public.tim_bundle108_delivery108(text)'::regprocedure);
 if position('tim113girls2' in d)=0 then
  n:=regexp_replace(d,'(v_lo\s*:=[^;]+;)','\1 v_hi:=case when v_scope=''boys'' then 19 when v_scope=''girls'' then 9 else 19 end; /*tim113girls2*/');
  if n=d then raise exception 'tim113 anchor delivery v_lo'; end if; execute n; end if; end $$;
-- 5) Schedule authority owner 2026-12-14: Admin+Rep FULL publish/format/delete ALL scopes;
--    scopeless Rep fail-closed (tim_rep_jwt_email requires rep_scope).
create or replace function public.tim_rep_jwt_email() returns text language plpgsql security definer set search_path=public as $$
declare v_email text; v_role text; v_scope text; begin
 v_email:=nullif(auth.jwt()->>'email',''); if v_email is null then return null; end if;
 select g.role,g.rep_scope into v_role,v_scope from public.tim_google_users g where g.active and lower(g.email)=lower(v_email) limit 1;
 if v_role='Representative' and coalesce(v_scope,'') in ('boys','girls') then return lower(v_email); end if;
 return null; end $$;
grant execute on function public.tim_rep_jwt_email() to anon,authenticated;
-- remove gender mismatch in schedule publish scope + bundle (keep scope-presence).
select pg_temp.tim113_patch('public.tim_rep_publish_schedule_scope(text,jsonb)','tim113sched',
 '\(v_kind = ''theo'' and \(\(v_scope = ''boys'' and v_group <> ''B''\) or \(v_scope = ''girls'' and v_group <> ''A''\)\)\)\s+or \(v_kind = ''prac'' and v_group ~ ''\^\[0-9\]\+\$'' and \(\(v_scope = ''boys'' and v_group::int not between 10 and 19\) or \(v_scope = ''girls'' and v_group::int not between 1 and 9\)\)\)',
 $r$false /*tim113sched full schedule authority*/$r$);
select pg_temp.tim113_patch('public.tim_rep_publish_schedule_bundle(jsonb,jsonb)','tim113sched',
 'v_actor_scope <> ''(girls|boys)''',
 $r$false /*tim113sched*/$r$);
-- verify-live
select 'link_regid exists' as check_name,(select count(*)::text from pg_proc where proname='tim_google_link_regid') as result
union all select 'link_self nore', (position('tim113nore' in pg_get_functiondef('public.tim_google_link_self(text)'::regprocedure))>0)::text
union all select 'link_by_code nore', (position('tim113nore' in pg_get_functiondef('public.tim_google_link_by_code(text,text,text)'::regprocedure))>0)::text
union all select 'push bogus', public.tim_bundle94_push_list94('bogus-dummy','ALL')->>'error'
union all select 'push null', public.tim_bundle94_push_list94(null,'THEO-B')->>'error'
union all select 'girls90', (position('tim113girls' in pg_get_functiondef('public.tim_bundle90_overview90(text,text)'::regprocedure))>0)::text
union all select 'girls105', (position('tim113girls' in pg_get_functiondef('public.tim_bundle105_reports105(text)'::regprocedure))>0)::text
union all select 'girls108', (position('tim113girls2' in pg_get_functiondef('public.tim_bundle108_delivery108(text)'::regprocedure))>0)::text
union all select 'sched scope full', (position('tim113sched' in pg_get_functiondef('public.tim_rep_publish_schedule_scope(text,jsonb)'::regprocedure))>0)::text
union all select 'sched bundle full', (position('tim113sched' in pg_get_functiondef('public.tim_rep_publish_schedule_bundle(jsonb,jsonb)'::regprocedure))>0)::text
union all select 'rep jwt scopeless guard', (position('rep_scope' in pg_get_functiondef('public.tim_rep_jwt_email()'::regprocedure))>0)::text;
