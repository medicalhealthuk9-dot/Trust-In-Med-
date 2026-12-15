-- SQL #95 Bundle126 publish root fix.
-- ROOT: tim_code_role94 returns lowercase 'admin'/'superadmin', but
-- bundle/get/delete/verify compared 'Admin'/'Super Admin' — every
-- code publish failed 'admin code required', schedule never spread.
-- Also scope/official publish hash-compared only, rejecting the
-- device token (timdev_) of a restored SA/Admin session.
-- Fix: accept lowercase roles; publish accepts tim_validate_code
-- (shared code OR device token for its own role). Idempotent patches.
create or replace function pg_temp.tim126_patch(p_sig text,p_marker text,p_pat text,p_rep text)
returns void language plpgsql as $$ declare v_def text; v_new text; begin
 select pg_get_functiondef(to_regprocedure(p_sig)) into v_def;
 if v_def is null then raise exception 'tim126 missing %',p_sig; end if;
 if position(p_marker in v_def)>0 then return; end if;
 v_new:=regexp_replace(v_def,p_pat,p_rep,'g');
 if v_new=v_def then raise exception 'tim126 anchor not found in %',p_sig; end if;
 execute v_new; end $$;
select pg_temp.tim126_patch('public.tim_publish_schedule_bundle(text,jsonb,jsonb)','tim126role',
 '\(v_role <> ''Admin'' and v_role <> ''Super Admin''\)',
 $r$(v_role not in ('admin','superadmin')) /*tim126role*/$r$);
select pg_temp.tim126_patch('public.tim_delete_all_schedule_scopes(text)','tim126role',
 '\(v_role <> ''Admin'' and v_role <> ''Super Admin''\)',
 $r$(v_role not in ('admin','superadmin')) /*tim126role*/$r$);
select pg_temp.tim126_patch('public.tim_verify_published_scopes(text)','tim126role',
 '\(v_role <> ''Admin'' and v_role <> ''Super Admin''\)',
 $r$(v_role not in ('admin','superadmin')) /*tim126role*/$r$);
select pg_temp.tim126_patch('public.tim_get_published_scopes(text)','tim126role',
 '\(v_role <> ''Admin'' and v_role <> ''Super Admin''\)',
 $r$(v_role not in ('admin','superadmin')) /*tim126role*/$r$);
select pg_temp.tim126_patch('public.tim_delete_schedule_scope(text,text)','tim126role',
 '\(v_role <> ''Admin'' and v_role <> ''Super Admin''\)',
 $r$(v_role not in ('admin','superadmin')) /*tim126role*/$r$);
-- scope + official: device token / code via tim_validate_code
select pg_temp.tim126_patch('public.tim_publish_schedule_scope(text,text,jsonb,text)','tim126token',
 'if r\.super_hash is not null and public\.tim_code_verify\(p_code, r\.super_hash\) then',
 $r$if public.tim_validate_code(p_code)='Super Admin' /*tim126token*/ then$r$);
select pg_temp.tim126_patch('public.tim_publish_schedule_scope(text,text,jsonb,text)','tim126token2',
 'elsif r\.admin_hash is not null and public\.tim_code_verify\(p_code, r\.admin_hash\) then',
 $r$elsif public.tim_validate_code(p_code)='Admin' /*tim126token2*/ then$r$);
select pg_temp.tim126_patch('public.tim_publish_schedule(text,jsonb,text)','tim126token',
 'if r\.super_hash is not null and public\.tim_code_verify\(p_code, r\.super_hash\) then',
 $r$if public.tim_validate_code(p_code)='Super Admin' /*tim126token*/ then$r$);
select pg_temp.tim126_patch('public.tim_publish_schedule(text,jsonb,text)','tim126token2',
 'elsif r\.admin_hash is not null and public\.tim_code_verify\(p_code, r\.admin_hash\) then',
 $r$elsif public.tim_validate_code(p_code)='Admin' /*tim126token2*/ then$r$);
-- verify (bogus must stay refused; markers present)
select 'bundle126' as check_name,(position('tim126role' in pg_get_functiondef('public.tim_publish_schedule_bundle(text,jsonb,jsonb)'::regprocedure))>0)::text as result
union all select 'get126',(position('tim126role' in pg_get_functiondef('public.tim_get_published_scopes(text)'::regprocedure))>0)::text
union all select 'delete126',(position('tim126role' in pg_get_functiondef('public.tim_delete_schedule_scope(text,text)'::regprocedure))>0)::text
union all select 'scope token126',(position('tim126token' in pg_get_functiondef('public.tim_publish_schedule_scope(text,text,jsonb,text)'::regprocedure))>0)::text
union all select 'bundle bogus',public.tim_publish_schedule_bundle('bogus-dummy','[]'::jsonb,null)->>'error'
union all select 'get bogus',public.tim_get_published_scopes('bogus-dummy')->>'error'
union all select 'delete bogus',public.tim_delete_schedule_scope('bogus-dummy','sched-prac-17')->>'error';
