-- SQL #75 Bundle90 student-affairs overview. Parent runs AFTER #74.
-- Rep scoped to own gender, SA all. Bogus/null forbidden.
create or replace function public.tim_bundle90_overview90(p_code text,p_query text default '')
returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim89_staff(p_code); v_scope text; v_theo text; v_lo int; v_hi int; v_q text:=btrim(coalesce(p_query,''));
begin
 if v is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(v->>'kind','')='rep' then
  v_scope:=coalesce(v->>'scope','');
  if v_scope not in ('boys','girls') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 else v_scope:='all'; end if;
 v_theo:=case when v_scope='boys' then 'B' when v_scope='girls' then 'A' else '' end;
 v_lo:=case when v_scope='boys' then 10 else 1 end;
 v_hi:=case when v_scope='boys' then 19 else 19 end;
 return jsonb_build_object('ok',true,'scope',v_scope,'theo',v_theo,
 'students_count',(select count(*) from public.tim_students s where v_scope='all' or public.tim_fix23_student_gender_scope(s.reg_id)=v_scope),
 'groups',coalesce((select jsonb_agg(jsonb_build_object('prac',g.prac,'count',g.c) order by g.prac) from (select public.tim_fix23_prac_int(s.prac_group) as prac,count(*) c from public.tim_students s where (v_scope='all' or public.tim_fix23_student_gender_scope(s.reg_id)=v_scope) and public.tim_fix23_prac_int(s.prac_group) is not null group by 1) g),'[]'::jsonb),
 'below75',coalesce((select jsonb_agg(row_json order by pct,name) from (select jsonb_build_object('name',st.name,'reg_id',st.reg_id,'prac',public.tim_fix23_prac_int(st.prac_group),'held',agg.held,'attended',agg.attended,'pct',round(agg.attended::numeric*100/agg.held)) as row_json,(agg.attended::numeric/agg.held) pct,st.name from public.tim_students st join lateral (select count(*) held,count(*) filter(where exists(select 1 from jsonb_each_text(coalesce(sh.payload->'regIds','{}'::jsonb)) e where e.value=st.reg_id and coalesce(sh.payload->'present','[]'::jsonb) @> to_jsonb(e.key))) attended from public.tim_attendance_sheets sh where (sh.kind='theo' and (v_scope='all' or sh.grp=v_theo)) or (sh.kind='prac' and sh.grp=public.tim_fix23_prac_int(st.prac_group)::text)) agg on agg.held>0 where (v_scope='all' or public.tim_fix23_student_gender_scope(st.reg_id)=v_scope) and agg.attended::numeric/agg.held<0.75 order by pct,st.name limit 20) s),'[]'::jsonb),
 'top_absentees',coalesce((select jsonb_agg(row_json order by absent desc,name) from (select jsonb_build_object('name',st.name,'reg_id',st.reg_id,'prac',public.tim_fix23_prac_int(st.prac_group),'held',agg.held,'attended',agg.attended,'absent',agg.held-agg.attended) as row_json,(agg.held-agg.attended) absent,st.name from public.tim_students st join lateral (select count(*) held,count(*) filter(where exists(select 1 from jsonb_each_text(coalesce(sh.payload->'regIds','{}'::jsonb)) e where e.value=st.reg_id and coalesce(sh.payload->'present','[]'::jsonb) @> to_jsonb(e.key))) attended from public.tim_attendance_sheets sh where (sh.kind='theo' and (v_scope='all' or sh.grp=v_theo)) or (sh.kind='prac' and sh.grp=public.tim_fix23_prac_int(st.prac_group)::text)) agg on agg.held>0 where (v_scope='all' or public.tim_fix23_student_gender_scope(st.reg_id)=v_scope) and agg.held>agg.attended order by absent desc,st.name limit 10) s),'[]'::jsonb),
 'announcements',jsonb_build_object('count',(select count(*) from public.tim_announcements a where a.expires_at>now() and (v_scope='all' or coalesce(nullif(btrim(coalesce(a.target_scope,'')),''),'ALL')='ALL' or a.target_scope='theo-'||v_theo or (a.target_scope ~ '^prac-[0-9]+$' and substring(a.target_scope from 6)::int between v_lo and v_hi))),
  'recent',coalesce((select jsonb_agg(jsonb_build_object('title',a.title,'at',a.created_at,'scope',coalesce(nullif(a.target_scope,''),'ALL')) order by a.created_at desc) from (select * from public.tim_announcements where expires_at>now() and (v_scope='all' or coalesce(nullif(btrim(coalesce(target_scope,'')),''),'ALL')='ALL' or target_scope='theo-'||v_theo or (target_scope ~ '^prac-[0-9]+$' and substring(target_scope from 6)::int between v_lo and v_hi)) order by created_at desc limit 5) a),'[]'::jsonb)),
 'lectures',jsonb_build_object('count',(select count(*) from public.tim_lecture_files f where f.created_at>now()-interval '7 days' and (v_scope='all' or public.tim_fx1_target_keys(f.target_group) && array['ALL',v_theo] or exists(select 1 from unnest(public.tim_fx1_target_keys(f.target_group)) k where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi)))),
  'recent',coalesce((select jsonb_agg(jsonb_build_object('title',f.title,'subject',f.subject,'target',f.target_group,'at',f.created_at) order by f.created_at desc) from (select * from public.tim_lecture_files where created_at>now()-interval '7 days' and (v_scope='all' or public.tim_fx1_target_keys(target_group) && array['ALL',v_theo] or exists(select 1 from unnest(public.tim_fx1_target_keys(target_group)) k where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi)) order by created_at desc limit 5) f),'[]'::jsonb)),
 'results',jsonb_build_object('rows',(select count(*) from public.tim_student_results r where v_scope='all' or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope),
  'students',(select count(distinct r.reg_id) from public.tim_student_results r where v_scope='all' or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope),
  'latest',(select max(r.uploaded_at) from public.tim_student_results r where v_scope='all' or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope)),
 'counts',jsonb_build_object(
  'support',(select count(*) from public.tim_support76),
  'anon',(select count(*) from public.tim_anon_q75),
  'excuses',(select count(*) from public.tim_absence_excuses),
  'appeals',(select count(*) from public.tim_appeals78),
  'suggestions',(select count(*) from public.tim_suggestions89),
  'honor',(select count(*) from public.tim_honor76),
  'shared',(select count(*) from public.tim_shared76 where not approved)),
 'search_results',case when v_q='' then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('name',s.name,'reg_id',s.reg_id,'theo',s.theo_group,'prac',s.prac_group) order by s.name) from (select * from public.tim_students where (v_scope='all' or public.tim_fix23_student_gender_scope(reg_id)=v_scope) and (name ilike '%'||v_q||'%' or reg_id ilike '%'||v_q||'%') order by name limit 20) s),'[]'::jsonb) end);
end; $$;
grant execute on function public.tim_bundle90_overview90(text,text) to anon,authenticated;
select 'overview bogus' as check_name, public.tim_bundle90_overview90('bogus-dummy','') ->> 'error' as result
union all select 'overview null', public.tim_bundle90_overview90(null,'') ->> 'error'
union all select 'overview empty', public.tim_bundle90_overview90('','') ->> 'error';
