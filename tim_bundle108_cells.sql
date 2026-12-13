-- SQL #88 Bundle108 cells41-50. Parent runs. (#80 pending separate.)
-- 48/49 delivery verification: opens + unique devices, actor-scoped.
-- Doctor: own-subject files only (actor email subject match via google users);
-- Rep: own gender targets; Admin/SA: all. Bogus/null forbidden.
create or replace function public.tim_bundle108_delivery108(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v->>'kind','');
 v_scope text:=coalesce(v->>'scope',''); v_theo text; v_lo int; v_hi int:=19; v_rows jsonb;
begin
 if v_kind not in ('rep','admin','super','doctor') then
  if coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') in ('Admin','Super Admin') then v_kind:='super';
  else return jsonb_build_object('ok',false,'error','forbidden'); end if;
 end if;
 if v_kind='rep' and v_scope not in ('boys','girls') then
  return jsonb_build_object('ok',false,'error','forbidden'); end if;
 v_theo:=case when v_scope='boys' then 'B' when v_scope='girls' then 'A' else '' end;
 v_lo:=case when v_scope='boys' then 10 else 1 end;
 select coalesce(jsonb_agg(jsonb_build_object('file_id',f.id,'title',f.title,
   'subject',f.subject,'target_group',f.target_group,
   'opens',(select count(*) from public.tim_lecture_opens o where o.file_id=f.id),
   'unique_devices',(select count(distinct o.device_hash) from public.tim_lecture_opens o
                      where o.file_id=f.id and coalesce(o.device_hash,'')<>''),
   'note','الفتحات والأجهزة لا تثبت تسليم كل طالب') order by f.created_at desc),'[]'::jsonb)
 into v_rows from public.tim_lecture_files f
 where f.created_at>now()-interval '7 days'
  and (v_kind in ('admin','super')
   or (v_kind='rep' and (public.tim_fx1_target_keys(f.target_group) && array['ALL',v_theo]
        or exists(select 1 from unnest(public.tim_fx1_target_keys(f.target_group)) k
                  where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi)))
   or (v_kind='doctor' and exists(select 1 from public.tim_google_users g
        where lower(g.email)=lower(coalesce(v->>'email','')) and g.role='Doctor'
          and lower(btrim(coalesce(g.subject,'')))=lower(btrim(coalesce(f.subject,''))))));
 return jsonb_build_object('ok',true,'kind',v_kind,'scope',v_scope,'rows',v_rows);
end; $$;
grant execute on function public.tim_bundle108_delivery108(text) to anon,authenticated;
-- 50 A5: announcement publish missing/unknown scope fail-closed for
-- Admin/SA too (was manager missing-scope -> ALL). Definition patch:
-- only the scope-default line; raises loudly if anchor differs.
do $do$ declare d text; n text; begin
 d:=pg_get_functiondef('public.tim_post_announcement(text,text,text,int,text)'::regprocedure);
 if position('scope_required108' in d)=0 then
  n:=replace(d,'v_scope := nullif(btrim(coalesce(p_target_scope, '''')), '''');',
   'v_scope := nullif(btrim(coalesce(p_target_scope, '''')), ''''); -- scope_required108
  if v_scope is null then return jsonb_build_object(''ok'',false,''error'',''scope_required''); end if;');
  if n=d then raise exception 'anchor ann scope108'; end if; execute n;
 end if;
end $do$;
select public.tim_bundle108_delivery108('bogus-dummy')->>'error' as delivery_bogus,
 public.tim_bundle108_delivery108(null)->>'error' as delivery_null;
-- Expected: forbidden / forbidden. Doctor/Rep/SA proof on device.
