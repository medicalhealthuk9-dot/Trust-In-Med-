-- SQL #79 Bundle95 cells11-20 messaging unread x5 + delete/block x5. Parent after #78.
create table if not exists public.tim_message_hidden95(message_id uuid not null references public.tim_messages(id) on delete cascade,reader_key text not null,created_at timestamptz not null default now(),primary key(message_id,reader_key));
alter table public.tim_message_hidden95 enable row level security;
create or replace function public.tim_bundle95_unread95(p_kind text,p_code text,p_reg_id text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb; v_unread int:=0; v_reports int:=0; v_reader text;
begin
 if p_kind='student' then
  if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id,'')),p_code) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  v_reader:='student:'||btrim(p_reg_id);
  select count(*) into v_unread from public.tim_messages m where m.recipient_kind='student' and m.recipient_ref=btrim(p_reg_id) and m.read_at is null and not exists(select 1 from public.tim_message_hidden95 h where h.message_id=m.id and h.reader_key=v_reader);
 else
  v_actor:=public.tim_fix23_actor23(p_code);
  if v_actor is null or coalesce(v_actor->>'kind','') not in ('doctor','rep','admin','super') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_actor->>'kind'='doctor' then
   v_reader:='doctor:'||lower(coalesce(v_actor->>'email',v_actor->>'name',''));
   select count(*) into v_unread from public.tim_messages m where m.recipient_kind='doctor' and (lower(coalesce(m.recipient_email,''))=lower(coalesce(v_actor->>'email','')) or lower(btrim(m.recipient_ref))=lower(btrim(coalesce(v_actor->>'name','')))) and not exists(select 1 from public.tim_message_reads r where r.message_id=m.id) and not exists(select 1 from public.tim_message_hidden95 h where h.message_id=m.id and h.reader_key=v_reader);
   select count(*) into v_reports from public.tim_message_reports r join public.tim_messages m on m.id=r.message_id where r.status='open' and r.reporter_kind='doctor' and lower(coalesce(r.reporter_email,''))=lower(coalesce(v_actor->>'email',''));
  elsif v_actor->>'kind'='rep' then
   if coalesce(v_actor->>'scope','') not in ('boys','girls') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
   v_reader:='rep:'||(v_actor->>'scope');
   select count(*) into v_unread from public.tim_messages m where m.recipient_kind='rep' and m.mailbox=(v_actor->>'scope') and not exists(select 1 from public.tim_message_reads r where r.message_id=m.id and r.reader_key like 'rep:%') and not exists(select 1 from public.tim_message_hidden95 h where h.message_id=m.id and h.reader_key=v_reader);
   select count(*) into v_reports from public.tim_message_reports r join public.tim_messages m on m.id=r.message_id where r.status='open' and r.reporter_kind='doctor' and public.tim_fix23_student_gender_scope(m.sender_ref)=(v_actor->>'scope');
  else
   v_reader:='admin-oversight';
   select count(*) into v_unread from public.tim_messages m where m.recipient_kind='rep' and not exists(select 1 from public.tim_message_reads r where r.message_id=m.id and r.reader_key='admin-oversight') and not exists(select 1 from public.tim_message_hidden95 h where h.message_id=m.id and h.reader_key=v_reader);
   select count(*) into v_reports from public.tim_message_reports where status='open';
  end if;
 end if;
 return jsonb_build_object('ok',true,'unread',v_unread,'reports',v_reports,'exact',true);
end; $$;
grant execute on function public.tim_bundle95_unread95(text,text,text) to anon,authenticated;
create or replace function public.tim_bundle95_hide95(p_kind text,p_code text,p_reg_id text,p_message_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb; v_reader text; m record;
begin
 select * into m from public.tim_messages where id=p_message_id;
 if not found then return jsonb_build_object('ok',false,'error','not_found'); end if;
 if p_kind='student' then
  if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id,'')),p_code) or not(m.recipient_kind='student' and m.recipient_ref=btrim(p_reg_id)) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  v_reader:='student:'||btrim(p_reg_id);
 else
  v_actor:=public.tim_fix23_actor23(p_code);
  if v_actor is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_actor->>'kind'='doctor' then v_reader:='doctor:'||lower(coalesce(v_actor->>'email',v_actor->>'name',''));
  elsif v_actor->>'kind'='rep' then if coalesce(v_actor->>'scope','') not in ('boys','girls') or m.mailbox is distinct from (v_actor->>'scope') then return jsonb_build_object('ok',false,'error','forbidden'); end if; v_reader:='rep:'||(v_actor->>'scope');
  elsif v_actor->>'kind' in ('admin','super') then v_reader:='admin-oversight';
  else return jsonb_build_object('ok',false,'error','forbidden'); end if;
 end if;
 insert into public.tim_message_hidden95(message_id,reader_key) values(p_message_id,v_reader) on conflict do nothing;
 return jsonb_build_object('ok',true,'hidden',exists(select 1 from public.tim_message_hidden95 where message_id=p_message_id and reader_key=v_reader));
end; $$;
grant execute on function public.tim_bundle95_hide95(text,text,text,uuid) to anon,authenticated;
create or replace function public.tim_bundle95_block95(p_code text,p_reg_id text,p_block boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code);
begin
 if v_actor is null or coalesce(v_actor->>'kind','') not in ('admin','super','rep','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(p_block,true) then
  insert into public.tim_message_blocks(blocker_key,blocked_key,blocker_kind,blocked_kind,blocked_name) values('rep:boys','student:'||btrim(p_reg_id),'rep','student',''),('rep:girls','student:'||btrim(p_reg_id),'rep','student','') on conflict(blocker_key,blocked_key) do nothing;
 else delete from public.tim_message_blocks where blocked_key='student:'||btrim(p_reg_id) and blocker_key in ('rep:boys','rep:girls'); end if;
 perform public.tim_fix23_audit23(v_actor,'MESSAGE_STAFF_BLOCK',btrim(p_reg_id));
 return jsonb_build_object('ok',true,'blocked',exists(select 1 from public.tim_message_blocks where blocked_key='student:'||btrim(p_reg_id)));
end; $$;
grant execute on function public.tim_bundle95_block95(text,text,boolean) to anon,authenticated;
select 'unread bogus' as check_name,public.tim_bundle95_unread95('rep','bogus-dummy','')->>'error' as result
union all select 'unread null',public.tim_bundle95_unread95('rep',null,'')->>'error'
union all select 'hide bogus',public.tim_bundle95_hide95('rep','bogus-dummy','','00000000-0000-0000-0000-000000000000')->>'error'
union all select 'block bogus',public.tim_bundle95_block95('bogus-dummy','27120034',true)->>'error';
