-- SQL #92 Bundle114 صلاحية المندوبة: one girls seat + one boys seat, server-enforced.
-- Existing rep_scope_taken check in upsert stays; unique partial indexes make it race-proof.
do $$ declare v_g int; v_b int; begin
 select count(*) into v_g from public.tim_google_users where role='Representative' and rep_scope='girls' and active;
 select count(*) into v_b from public.tim_google_users where role='Representative' and rep_scope='boys' and active;
 if v_g<=1 then create unique index if not exists tim_bundle114_manduba_seat114 on public.tim_google_users(rep_scope) where role='Representative' and rep_scope='girls' and active;
 else raise notice 'bundle114: % active girls reps; resolve before index',v_g; end if;
 if v_b<=1 then create unique index if not exists tim_bundle114_mandub_seat114 on public.tim_google_users(rep_scope) where role='Representative' and rep_scope='boys' and active;
 else raise notice 'bundle114: % active boys reps; resolve before index',v_b; end if;
end $$;
-- scopeless rep fail-closed already (tim_rep_jwt_email requires rep_scope, SQL91); verify + seat counts (no emails)
select 'girls seat count' as check_name,(select count(*)::text from public.tim_google_users where role='Representative' and rep_scope='girls' and active) as result
union all select 'boys seat count',(select count(*)::text from public.tim_google_users where role='Representative' and rep_scope='boys' and active)
union all select 'manduba index',(select count(*)::text from pg_indexes where schemaname='public' and indexname='tim_bundle114_manduba_seat114')
union all select 'mandub index',(select count(*)::text from pg_indexes where schemaname='public' and indexname='tim_bundle114_mandub_seat114')
union all select 'scopeless guard',(position('rep_scope' in pg_get_functiondef('public.tim_rep_jwt_email()'::regprocedure))>0)::text
union all select 'upsert bogus',public.tim_google_admin_upsert('bogus-dummy','{"email":"bogus114@example.com","role":"Representative","rep_scope":"girls","name":"x"}'::jsonb)->>'error';
