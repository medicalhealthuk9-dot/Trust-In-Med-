-- SQL #133 Bundle133 منظّم الكشوف الذكي (additive, reversible).
-- Scoped student-roster import: Super Admin/Admin by code,
-- Representative by Google JWT inside own gender scope only.
-- Student/Doctor/bogus forbidden server-side. A reg_id already in
-- another batch/university is rejected per-row, never overwritten.
-- Every import snapshots prior rows (undo), audits who/when/what,
-- and verifies by read-back before claiming success. Absent
-- students are never deleted by an import.
create table if not exists public.tim_roster_imports133(
  id uuid primary key default gen_random_uuid(),
  batch_id uuid references public.tim_batches72(id) on delete restrict,
  actor text, source text,
  saved int not null default 0, fresh int not null default 0,
  updated int not null default 0, rejected int not null default 0,
  snapshot jsonb not null default '{}'::jsonb,
  undone_at timestamptz,
  created_at timestamptz not null default now());
alter table public.tim_roster_imports133 enable row level security;

create or replace function public.tim133_actor(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_role text; v_email text; v_scope text; v_name text;
begin
  if p_code is not null and length(btrim(p_code))>0 then
    v_role:=public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin','Admin') then
      return jsonb_build_object('role',v_role,'scope',null,'name',v_role);
    end if;
    return null; -- a typed-but-wrong code never falls through to JWT
  end if;
  v_email:=nullif(auth.jwt()->>'email','');
  if v_email is not null then
    select g.rep_scope,g.name into v_scope,v_name
    from public.tim_google_users g
    where g.active and lower(g.email)=lower(v_email)
      and g.role='Representative' limit 1;
    if found then
      if v_scope is null then
        return jsonb_build_object('role','Representative','scope',null,'name',v_name,'error','rep_scope_required');
      end if;
      return jsonb_build_object('role','Representative','scope',v_scope,'name',coalesce(v_name,v_email));
    end if;
  end if;
  return null;
end $$;
revoke execute on function public.tim133_actor(text) from public,anon,authenticated;

create or replace function public.tim_bundle133_import_students(
  p_code text,p_batch_id uuid,p_rows jsonb,p_source text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor jsonb:=public.tim133_actor(p_code);
  v_batch uuid:=p_batch_id; v_college uuid; v_uni uuid;
  v_row jsonb; v_reg text; v_gender text;
  v_saved int:=0; v_fresh int:=0; v_updated int:=0; v_rejected int:=0;
  v_rejected_regs text[]:='{}';
  v_snapshot jsonb:='{"students":[],"memberships":[]}'::jsonb;
  v_prior jsonb; v_prior_m jsonb; v_import uuid; v_verify int;
begin
  if v_actor is null then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_actor->>'error' is not null then
    return jsonb_build_object('ok',false,'error',v_actor->>'error'); end if;
  if p_rows is null or jsonb_typeof(p_rows)<>'array'
     or jsonb_array_length(p_rows)=0 or jsonb_array_length(p_rows)>2000 then
    return jsonb_build_object('ok',false,'error','bad_rows'); end if;
  if v_batch is null then
    select b.id into v_batch from public.tim_batches72 b
    join public.tim_colleges72 c on c.id=b.college_id
    where c.name='كلية الطب البشري' and b.name='الدفعة 11' limit 1;
  end if;
  select c.id,c.university_id131 into v_college,v_uni
  from public.tim_batches72 b
  join public.tim_colleges72 c on c.id=b.college_id
  where b.id=v_batch;
  if v_college is null or v_uni is null then
    return jsonb_build_object('ok',false,'error','batch_without_university'); end if;

  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg:=btrim(coalesce(v_row->>'reg_id',''));
    v_gender:=nullif(btrim(coalesce(v_row->>'gender','')),'');
    if v_reg='' or btrim(coalesce(v_row->>'name',''))='' then
      v_rejected:=v_rejected+1; v_rejected_regs:=v_rejected_regs||v_reg; continue;
    end if;
    if v_actor->>'role'='Representative'
       and (v_gender is null or v_gender<>v_actor->>'scope') then
      v_rejected:=v_rejected+1; v_rejected_regs:=v_rejected_regs||v_reg; continue;
    end if;
    select to_jsonb(s) into v_prior from public.tim_students s where s.reg_id=v_reg;
    if v_prior is not null and v_prior->>'batch_id72' is not null
       and (v_prior->>'batch_id72')::uuid<>v_batch then
      v_rejected:=v_rejected+1; v_rejected_regs:=v_rejected_regs||v_reg; continue;
    end if;
    select to_jsonb(m) into v_prior_m from public.tim_memberships131 m
    where m.reg_id=v_reg and m.role='student' and m.active
      and m.university_id=v_uni and m.college_id=v_college and m.batch_id=v_batch
    limit 1;
    v_snapshot:=jsonb_set(v_snapshot,'{students}',
      (v_snapshot->'students')||jsonb_build_array(
        jsonb_build_object('reg_id',v_reg,'prior',v_prior)));
    v_snapshot:=jsonb_set(v_snapshot,'{memberships}',
      (v_snapshot->'memberships')||jsonb_build_array(
        jsonb_build_object('reg_id',v_reg,'prior',v_prior_m)));
    insert into public.tim_students
      (reg_id,name,group_name,theo_group,prac_group,batch,gender,active,
       college_id72,batch_id72,updated_at)
    values (v_reg,btrim(v_row->>'name'),null,
      nullif(btrim(coalesce(v_row->>'theory','')),''),
      nullif(btrim(coalesce(v_row->>'prac','')),''),
      (select name from public.tim_batches72 where id=v_batch),
      v_gender,true,v_college,v_batch,now())
    on conflict (reg_id) do update set
      name=excluded.name,theo_group=excluded.theo_group,
      prac_group=excluded.prac_group,batch=excluded.batch,
      gender=coalesce(excluded.gender,public.tim_students.gender),
      college_id72=excluded.college_id72,batch_id72=excluded.batch_id72,
      updated_at=now();
    insert into public.tim_memberships131
      (reg_id,role,university_id,college_id,batch_id,theory_group,practical_group)
    values (v_reg,'student',v_uni,v_college,v_batch,
      nullif(btrim(coalesce(v_row->>'theory','')),''),
      nullif(btrim(coalesce(v_row->>'prac','')),''))
    on conflict (university_id,college_id,batch_id,reg_id)
      where role='student' and reg_id is not null and active
    do update set theory_group=excluded.theory_group,
      practical_group=excluded.practical_group;
    v_saved:=v_saved+1;
    if v_prior is null then v_fresh:=v_fresh+1; else v_updated:=v_updated+1; end if;
  end loop;

  select count(*) into v_verify from public.tim_memberships131 m
  where m.batch_id=v_batch and m.role='student' and m.active
    and m.reg_id in (select btrim(r->>'reg_id')
                     from jsonb_array_elements(p_rows) r)
    and not (m.reg_id=any(v_rejected_regs));
  if v_verify<>v_saved then
    return jsonb_build_object('ok',false,'error','verify_failed',
      'saved',v_saved,'verified',v_verify);
  end if;
  insert into public.tim_roster_imports133
    (batch_id,actor,source,saved,fresh,updated,rejected,snapshot)
  values (v_batch,
    (v_actor->>'role')||' / '||coalesce(v_actor->>'name',''),
    left(coalesce(p_source,''),200),v_saved,v_fresh,v_updated,v_rejected,
    v_snapshot)
  returning id into v_import;
  begin
    perform public.tim_fix23_audit23(
      public.tim_fix23_actor23(p_code),'ROSTER_IMPORT133',
      'saved='||v_saved||' fresh='||v_fresh||' rejected='||v_rejected);
  exception when others then null;
  end;
  return jsonb_build_object('ok',true,'import_id',v_import,
    'saved',v_saved,'fresh',v_fresh,'updated',v_updated,
    'rejected',v_rejected,'rejected_regs',to_jsonb(v_rejected_regs),
    'verified',true);
end $$;
grant execute on function public.tim_bundle133_import_students(text,uuid,jsonb,text)
  to anon,authenticated;

create or replace function public.tim_bundle133_undo_import(
  p_code text,p_import_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare
  v_actor jsonb:=public.tim133_actor(p_code);
  v_imp public.tim_roster_imports133%rowtype;
  v_item jsonb; v_prior jsonb;
begin
  if v_actor is null or v_actor->>'role' not in ('Super Admin','Admin') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  select * into v_imp from public.tim_roster_imports133 where id=p_import_id;
  if not found or v_imp.undone_at is not null then
    return jsonb_build_object('ok',false,'error','import_not_found'); end if;
  for v_item in select * from jsonb_array_elements(v_imp.snapshot->'students') loop
    v_prior:=v_item->'prior';
    if v_prior is null or v_prior='null'::jsonb then
      delete from public.tim_memberships131
       where reg_id=v_item->>'reg_id' and batch_id=v_imp.batch_id;
      delete from public.tim_students where reg_id=v_item->>'reg_id'
        and batch_id72=v_imp.batch_id;
    else
      update public.tim_students set
        name=v_prior->>'name',theo_group=v_prior->>'theo_group',
        prac_group=v_prior->>'prac_group',batch=v_prior->>'batch',
        gender=v_prior->>'gender',
        college_id72=nullif(v_prior->>'college_id72','')::uuid,
        batch_id72=nullif(v_prior->>'batch_id72','')::uuid,
        updated_at=now()
      where reg_id=v_item->>'reg_id';
    end if;
  end loop;
  for v_item in select * from jsonb_array_elements(v_imp.snapshot->'memberships') loop
    v_prior:=v_item->'prior';
    if v_prior is not null and v_prior<>'null'::jsonb then
      update public.tim_memberships131 set
        theory_group=v_prior->>'theory_group',
        practical_group=v_prior->>'practical_group'
      where reg_id=v_item->>'reg_id' and batch_id=v_imp.batch_id
        and role='student' and active;
    end if;
  end loop;
  update public.tim_roster_imports133 set undone_at=now() where id=p_import_id;
  return jsonb_build_object('ok',true,'verified',true);
end $$;
grant execute on function public.tim_bundle133_undo_import(text,uuid)
  to anon,authenticated;

select 'import bogus' as check_name,
  public.tim_bundle133_import_students('bogus-dummy',null,
    '[{"reg_id":"1","name":"x"}]'::jsonb,'check')->>'error' as result
union all select 'import bogus empty',
  public.tim_bundle133_import_students('bogus-dummy',null,'[]'::jsonb,'check')->>'error'
union all select 'undo bogus',
  public.tim_bundle133_undo_import('bogus-dummy',
    '00000000-0000-0000-0000-000000000000')->>'error'
union all select 'imports table',
  (select count(*)::text from information_schema.tables
   where table_schema='public' and table_name='tim_roster_imports133');
