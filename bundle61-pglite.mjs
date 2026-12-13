import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO="/home/hatch/workspace/tim-rebuild/full-qa/repo";
let pass=0,fail=0; const check=(n,c,x)=>{if(c){pass++;console.log("PASS",n)}else{fail++;console.log("FAIL",n,JSON.stringify(x))}};
const db=new PGlite();
await db.exec(`do $$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql as $$ select '{}'::jsonb $$;
create table public.tim_announcements(id uuid primary key default gen_random_uuid(),title text,body text,created_by text,created_by_role text,created_by_email text,target_scope text,expires_at timestamptz,created_at timestamptz default now());
create table public.tim_students(reg_id text,name text,group_name text,theo_group text,prac_group text,gender text,active boolean default true);
create table public.tim_google_users(email text,name text,role text,rep_scope text,active boolean default true,linked_student_id text,subject text);
create table public.tim_messages(id uuid primary key default gen_random_uuid(),sender_kind text,sender_ref text,sender_name text,recipient_kind text,recipient_ref text,subject text,body text,mailbox text,sender_email text,recipient_email text,created_at timestamptz default now());
create table public.tim_b5_ann_reads(ann_id uuid,reg_id text,scope text,read_at timestamptz default now(),primary key(ann_id,reg_id));
create table public.tim_lecture_files(id uuid primary key default gen_random_uuid(),title text,subject text,target_group text,uploaded_by_role text,created_at timestamptz default now());
create table public.tim_published_schedule(id text primary key,updated_at timestamptz default now(),published_by text);
create table public.tim_attendance_sheets(subject text,lecture_key text,kind text,grp text,updated_at timestamptz default now(),saved_by_role text);
create table public.tim_audit_log(id bigserial primary key,action text,details text,actor_role text,actor_name text,actor_email text,created_at timestamptz default now());
-- stubs mirroring live contracts
create or replace function public.tim_validate_code(p text) returns text language sql as $$ select case p when 'ADMINCODE' then 'Admin' when 'SACODE' then 'Super Admin' else null end $$;
create or replace function public.tim_announcement_scope_valid(p text) returns boolean language sql as $$ select p='ALL' or p in('theo-A','theo-B') or p ~ '^prac-([1-9]|1[0-9])$' $$;
create or replace function public.tim_fix23_rep_identity() returns jsonb language sql as $$ select case when current_setting('tim.rep',true)='boys' then jsonb_build_object('email','rep@x','name','Rep','scope','boys') when current_setting('tim.rep',true)='scopeless' then jsonb_build_object('email','rep@x','name','Rep','scope','') else null end $$;
create or replace function public.tim_fix23_ann_scope_in_rep(p_scope text,p_rep text,p_all boolean) returns boolean language sql immutable as $$ select case when p_rep='boys' then (p_scope='theo-B' or p_scope ~ '^prac-(1[0-9])$' or ((p_scope is null or p_scope='ALL') and p_all)) when p_rep='girls' then (p_scope='theo-A' or p_scope ~ '^prac-[1-9]$' or ((p_scope is null or p_scope='ALL') and p_all)) else false end $$;
create or replace function public.tim_fix23_actor23(p text) returns jsonb language sql as $$ select case p when 'ADMINCODE' then jsonb_build_object('kind','admin','role','Admin','email','admin@x','name','Admin','scope','') when 'SACODE' then jsonb_build_object('kind','super','role','Super Admin','email','sa@x','name','SA','scope','') when 'REPCODE' then jsonb_build_object('kind','rep','role','Representative','email','rep@x','name','Rep','scope','boys') when 'DOCCODE' then jsonb_build_object('kind','doctor','role','Doctor','email','doc@x','name','Dr Doc','scope','') else null end $$;
create or replace function public.tim_fix23_audit23(a jsonb,b text,c text) returns void language sql as $$ insert into public.tim_audit_log(action,details,actor_role,actor_name,actor_email) values(b,c,a->>'role',a->>'name',a->>'email') $$;
create or replace function public.tim_fix23_doctor_identity(p text) returns jsonb language sql as $$ select null::jsonb $$;
create or replace function public.tim_fix23_doctor_ann_scopes(p text) returns jsonb language sql as $$ select '{"theo":[],"prac":[]}'::jsonb $$;
create or replace function public.tim_ann_my_proof(a text,b text) returns text language sql as $$ select case when b='STUCODE' then 'STUDENT' else null end $$;
create or replace function public.tim_ann_my_scopes(a text) returns jsonb language sql as $$ select '{"ok":true,"prac":17,"theo":"B"}'::jsonb $$;
create or replace function public.tim_fix23_student_gender_scope(a text) returns text language sql as $$ select 'boys' $$;
create or replace function public.tim_fix12_student_proof(a text,b text) returns boolean language sql as $$ select b='STUCODE' $$;
create or replace function public.tim_fix22_theo_letter(a text,b int,c text) returns text language sql as $$ select 'B' $$;
create or replace function public.tim_fix23_prac_int(a text) returns int language sql as $$ select nullif(regexp_replace(coalesce(a,''),'[^0-9]','','g'),'')::int $$;
create or replace function public.tim_fx1_target_keys(a text) returns text[] language sql as $$ select array['ALL'] $$;
insert into public.tim_students(reg_id,name,theo_group,prac_group,gender) values('111','Stu One','B','17','ذكر');
insert into public.tim_google_users(email,name,role) values('doc@x','Dr Doc','Doctor');
`);
const sql=fs.readFileSync(REPO+"/tim_bundle61_communication.sql","utf8");
try{ await db.exec(sql); check("SQL54 executes",true);}catch(e){check("SQL54 executes",false,e.message)}
const q=async(s)=> (await db.query(s)).rows[0];
// schedule future
let r=await q(`select public.tim_bundle61_schedule_announcement61('ADMINCODE','Future','Body',24,'theo-B',now()+interval '2 hours') v`);
check("admin schedules",r.v.ok===true&&r.v.verified===true,r.v);
const schedId=r.v.id;
r=await q(`select public.tim_list_announcements('ADMINCODE') v`);
check("staff list hides scheduled",Array.isArray(r.v)&&r.v.length===0,r.v);
r=await q(`select public.tim_list_my_announcements('111','STUCODE') v`);
check("student list hides scheduled",Array.isArray(r.v)&&r.v.length===0,r.v);
r=await q(`select public.tim_bundle61_list_scheduled61('ADMINCODE') v`);
check("admin lists scheduled",r.v.ok&&r.v.items.length===1,r.v);
r=await q(`select public.tim_bundle61_list_scheduled61('bogus') v`);
check("bogus list refused",r.v.ok===false,r.v);
r=await q(`select public.tim_bundle61_list_scheduled61(null) v`);
check("null list refused",r.v.ok===false,r.v);
// make due -> appears
await db.exec(`update public.tim_announcements set publish_at=now()-interval '1 minute' where id='${schedId}'`);
r=await q(`select public.tim_list_my_announcements('111','STUCODE') v`);
check("due appears for student",Array.isArray(r.v)&&r.v.length===1,r.v);
r=await q(`select public.tim_bundle61_cancel_scheduled61('ADMINCODE','${schedId}') v`);
check("cancel due refused",r.v.ok===false,r.v);
// rep schedule scope
await db.exec(`set tim.rep='boys'`);
r=await q(`select public.tim_bundle61_rep_schedule_announcement61('RepSched','B',24,'theo-A',now()+interval '1 day') v`);
check("rep other-gender refused",r.v.ok===false,r.v);
r=await q(`select public.tim_bundle61_rep_schedule_announcement61('RepSched','B',24,'theo-B',now()+interval '1 day') v`);
check("rep own-gender schedules",r.v.ok===true,r.v);
const repId=r.v.id;
r=await q(`select public.tim_rep_list_announcements() v`);
check("rep list hides own scheduled, shows due",Array.isArray(r.v)&&r.v.length===1&&r.v[0].title==='Future',r.v);
r=await q(`select public.tim_bundle61_list_scheduled61('REPCODE') v`);
check("rep lists own scheduled only",r.v.ok&&r.v.items.length===1&&r.v.items[0].id===repId,r.v);
r=await q(`select public.tim_bundle61_cancel_scheduled61('REPCODE','${repId}') v`);
check("rep cancels own",r.v.ok===true&&r.v.verified_gone===true,r.v);
// past refused
r=await q(`select public.tim_bundle61_schedule_announcement61('ADMINCODE','Past','B',24,null,now()-interval '1 hour') v`);
check("past refused",r.v.ok===false,r.v);
// block: student blocks doctor
r=await q(`select public.tim_bundle61_block61('student','STUCODE','111','doctor','Dr Doc','','block') v`);
check("student blocks doctor",r.v.ok===true&&r.v.verified===true,r.v);
let blocked=false;
try{ await db.exec(`insert into public.tim_messages(sender_kind,sender_ref,recipient_kind,recipient_ref,recipient_email,subject,body) values('student','111','doctor','Dr Doc','doc@x','Pathology','hi')`);}catch(e){blocked=/blocked/.test(e.message)}
check("trigger stops student->doctor",blocked);
blocked=false;
try{ await db.exec(`insert into public.tim_messages(sender_kind,sender_ref,sender_email,recipient_kind,recipient_ref,subject,body) values('doctor','Dr Doc','doc@x','student','111','Pathology','hi')`);}catch(e){blocked=/blocked/.test(e.message)}
check("trigger stops doctor->student",blocked);
r=await q(`select public.tim_bundle61_blocks61('student','STUCODE','111') v`);
check("blocks list",r.v.ok&&r.v.blocks.length===1,r.v);
r=await q(`select public.tim_bundle61_block61('student','bogus','111','doctor','Dr Doc','','unblock') v`);
check("bogus unblock refused",r.v.ok===false,r.v);
r=await q(`select public.tim_bundle61_block61('student','STUCODE','111','doctor','Dr Doc','','unblock') v`);
check("unblock verified gone",r.v.ok===true&&r.v.verified_gone===true,r.v);
await db.exec(`insert into public.tim_messages(sender_kind,sender_ref,recipient_kind,recipient_ref,recipient_email,subject,body) values('student','111','doctor','Dr Doc','doc@x','Pathology','hi')`);
check("send works after unblock",true);
// rep blocks student; admin oversight also stopped (documented)
r=await q(`select public.tim_bundle61_block61('rep','REPCODE','','student','111','','block') v`);
check("rep blocks student",r.v.ok===true,r.v);
blocked=false;
try{ await db.exec(`insert into public.tim_messages(sender_kind,sender_ref,recipient_kind,recipient_ref,mailbox,body) values('student','111','rep','rep','boys','hi')`);}catch(e){blocked=/blocked/.test(e.message)}
check("trigger stops student->rep mailbox",blocked);
console.log(pass+"/"+(pass+fail)); if(fail)process.exitCode=1;
