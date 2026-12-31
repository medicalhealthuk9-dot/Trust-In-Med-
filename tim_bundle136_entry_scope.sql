-- SQL #136 student entry scope: chosen university/college/batch is
-- linked to the Google account server-side. JWT email only, role is
-- forced Student (Super Admin never from Google). Only the active
-- scope is accepted; anything else is refused fail-closed.
create table if not exists public.tim_entry_scope136(
  email text primary key, university text not null, college text not null,
  batch text not null, role text not null default 'Student' check(role='Student'),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now());
alter table public.tim_entry_scope136 enable row level security;
create or replace function public.tim_bundle136_save_entry_scope(p_university text,p_college text,p_batch text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_email text:=nullif(auth.jwt()->>'email','');
begin
 if v_email is null then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if p_university<>'جامعة 21 سبتمبر للعلوم الطبية والتطبيقية'
    or p_college<>'كلية الطب البشري' or p_batch<>'الدفعة 11' then
   return jsonb_build_object('ok',false,'error','scope_not_active'); end if;
 insert into public.tim_entry_scope136(email,university,college,batch)
 values(lower(v_email),p_university,p_college,p_batch)
 on conflict(email) do update set university=excluded.university,
   college=excluded.college,batch=excluded.batch,updated_at=now();
 return jsonb_build_object('ok',true,'role','Student','verified',
   exists(select 1 from public.tim_entry_scope136 where email=lower(v_email)));
end $$;
grant execute on function public.tim_bundle136_save_entry_scope(text,text,text) to authenticated;
select 'save anon' as check_name,
 public.tim_bundle136_save_entry_scope('جامعة صنعاء','كلية الطب البشري','الدفعة 11')->>'error' as result
union all select 'scope table',
 (select count(*)::text from information_schema.tables
  where table_schema='public' and table_name='tim_entry_scope136');
