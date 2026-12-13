import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO = "/home/hatch/workspace/tim-rebuild/full-qa/repo";
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("PASS", n); } else { fail++; console.log("FAIL", n, JSON.stringify(x)); } };
const db = new PGlite();
await db.exec(`
do $$ begin
 if not exists(select 1 from pg_roles where rolname='anon') then create role anon; end if;
 if not exists(select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create table public.tim_quizzes(id uuid primary key default gen_random_uuid(),title text,subject text,lecture_title text,
 scope_kind text check(scope_kind in ('prac','theo','all')),scope_value text default '',questions jsonb default '[]',
 created_by text default '',created_by_role text default '',created_by_email text,version int default 1,
 updated_at timestamptz,created_at timestamptz default now());
create table public.tim_quiz_attempts(id uuid primary key default gen_random_uuid(),reg_id text,quiz_id uuid,
 score int,total int,official boolean default false,quiz_version int default 1,created_at timestamptz default now());
create table public.tim_google_users(email text,name text,role text,active boolean default true,subject text,doctor_type text,prac_group text,theo_groups text);
create table public.tim_doctor_accounts(name text,subjects jsonb,active boolean default true);
create or replace function public.tim_fix23_actor23(p text) returns jsonb language sql as $$
 select case p when 'ADMINCODE' then jsonb_build_object('kind','admin','role','Admin','email','admin@x','name','Admin','scope','')
 when 'REPCODE' then jsonb_build_object('kind','rep','role','Representative','email','rep@x','name','Rep','scope','boys')
 when 'DOCCODE' then jsonb_build_object('kind','doctor','role','Doctor','email','doc@x','name','Dr Doc','scope','')
 else null end $$;
create or replace function public.tim_fix23_prac_int(a text) returns int language sql as $$
 select nullif(regexp_replace(coalesce(a,''),'[^0-9]','','g'),'')::int $$;
create or replace function public.tim_fix12_student_proof(a text,b text) returns boolean language sql as $$ select b='STUCODE' $$;
create or replace function public.tim_fix12_student_scope(a text) returns table(prac text,theo text) language sql as $$ select '17','B' $$;
insert into public.tim_google_users values('doc@x','Dr Doc','Doctor',true,'Pathology','prac','17','');
`);
const sql = fs.readFileSync(REPO + "/tim_bundle62_learning.sql", "utf8");
try { await db.exec(sql); check("SQL55 executes", true); } catch (e) { check("SQL55 executes", false, e.message); }
const q = async s => (await db.query(s)).rows[0];
let r = await q(`select public.tim_fix23_canon_scope23('mixed','tB,p09,p5') v`);
check("canon mixed", r.v === "p5,p9,tB", r);
r = await q(`select public.tim_fix23_quiz_scope_in_rep23('mixed','p10,tA','boys') v`);
check("rep cross-gender refused", r.v === false, r);
r = await q(`select public.tim_bundle62_bank_save62('ADMINCODE','Pathology','{"type":"multi","q":"x","choices":["a","b","c","d"],"answers":[0,2]}'::jsonb) v`);
check("admin bank save verified", r.v.ok === true && r.v.verified === true, r.v);
r = await q(`select public.tim_bundle62_bank_list62('ADMINCODE') v`);
check("bank list 1", r.v.ok && r.v.items.length === 1, r.v);
r = await q(`select public.tim_bundle62_bank_list62('bogus') v`);
check("bank bogus refused", r.v.ok === false, r.v);
r = await q(`select public.tim_bundle62_bank_save62('DOCCODE','Anatomy','{"type":"tf","q":"x","choices":["صح","خطأ"],"answer":0}'::jsonb) v`);
check("doctor wrong subject refused", r.v.ok === false, r.v);
// mixed quiz submit multi grading
await db.exec(`insert into public.tim_quizzes(title,subject,scope_kind,scope_value,questions)
 values('Q','Pathology','mixed','p17,tB','[{"type":"multi","q":"x","choices":["a","b","c","d"],"answers":[0,2],"explain":"e"},{"type":"tf","q":"y","choices":["صح","خطأ"],"answer":1}]')`);
r = await q(`select id from public.tim_quizzes limit 1`);
const qid = r.id;
r = await q(`select public.tim_list_quizzes('111','STUCODE') v`);
check("student sees mixed quiz, no answers leaked", Array.isArray(r.v) && r.v.length === 1 &&
  !JSON.stringify(r.v).includes('"answers"') && r.v[0].questions[0].type === "multi", r.v);
r = await q(`select public.tim_submit_quiz('111','STUCODE','${qid}','[[2,0],1]'::jsonb) v`);
check("multi exact set + tf graded 2/2 official", r.v.ok && r.v.score === 2 && r.v.official === true, r.v);
r = await q(`select public.tim_submit_quiz('111','STUCODE','${qid}','[[0],0]'::jsonb) v`);
check("partial multi wrong, practice", r.v.ok && r.v.score === 0 && r.v.official === false, r.v);
console.log(pass + "/" + (pass + fail));
process.exitCode = fail ? 1 : 0;
