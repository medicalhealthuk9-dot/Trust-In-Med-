// Fix 23 batch 9 pglite simulation (NOT phone/live proof): loads
// tim_fix23_ann_ai_reports.sql (#37) twice (idempotent) against stub
// schema + actor23/validate stubs at the #32/#34 contracts, probes
// cells 81/86/89/90 server halves incl. bogus-code refusal.
// Run: cd /tmp/pgcheck9 && node <repo>/fix23-batch9-pglite.mjs
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO = process.env.FIX23_REPO ||
  "/home/hatch/workspace/tim-rebuild/full-qa/repo";
const sql37 = fs.readFileSync(REPO + "/tim_fix23_ann_ai_reports.sql", "utf8");
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("  PASS " + n); }
  else { fail++; console.log("  FAIL " + n + (x ? " — " + x : "")); } };
const db = new PGlite();
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$`);
await db.exec(`
create table public.tim_announcements (
  id uuid primary key default gen_random_uuid(), title text, body text,
  created_by text, created_by_role text,
  created_at timestamptz not null default now(), expires_at timestamptz not null);
create table public.tim_lecture_files (
  id uuid primary key default gen_random_uuid(), title text,
  doctor_name text, uploaded_by_email text, target_group text);
create table public.tim_access_codes (
  id text primary key, student_hash text, doctor_hash text,
  admin_hash text, super_hash text,
  codes_version int not null default 1, updated_at timestamptz default now());
create or replace function public.tim_hash_code(p text) returns text
  language sql immutable as $$ select 'h:' || btrim(p) $$;
insert into public.tim_access_codes values
  ('official','h:old-student','h:old-doctor','h:old-admin','h:old-super',1,now());
create or replace function public.tim_validate_code(p_code text) returns text
  language sql as $$ select case btrim(p_code)
    when 'ADMIN-CODE' then 'Admin' when 'SA-CODE' then 'Super Admin'
    when 'old-super' then 'Super Admin' else null end $$;
create or replace function public.tim_announcement_scope_valid(p text)
  returns boolean language sql immutable as $$
  select p is null or p='ALL' or p like 'theo-%' or p like 'prac-%' $$;
create or replace function public.tim_fix23_rep_identity() returns jsonb
  language sql as $$ select case current_setting('app.rep', true)
    when 'boys' then jsonb_build_object('email','rep@x','name','مندوب','scope','boys')
    when 'none' then jsonb_build_object('email','rep@x','name','مندوب','scope','')
    else null end $$;
create or replace function public.tim_fix23_ann_scope_in_rep(
  p_scope text, p_rep text, p_allow_all boolean) returns boolean
  language sql immutable as $$
  select case when p_rep='boys' then p_scope='theo-B' or p_scope ~ '^prac-(1[0-9])$'
              when p_rep='girls' then p_scope='theo-A' or p_scope ~ '^prac-[1-9]$'
              else false end $$;
create or replace function public.tim_fix23_actor23(p_code text)
  returns jsonb language sql as $$ select case btrim(coalesce(p_code,''))
    when 'SA-CODE' then jsonb_build_object('kind','super','role','Super Admin')
    when 'ADMIN-CODE' then jsonb_build_object('kind','admin','role','Admin')
    when 'REP-BOYS' then jsonb_build_object('kind','rep','scope','boys')
    when 'REP-NONE' then jsonb_build_object('kind','rep','scope','')
    when 'DOC-A' then jsonb_build_object('kind','doctor','name','د. أ','email','a@x')
    when 'DOC-SHARED' then jsonb_build_object('kind','doctor-shared')
    else null end $$;
`);
const q = async (s) => (await db.query(s)).rows[0];
await db.exec(sql37);
await db.exec(sql37); // idempotent second load
check("SQL #37 loads twice (idempotent)", true);

// 81 announcements
let r = (await q(`select public.tim_post_announcement('bogus','t','b',24,null) v`)).v;
check("81 bogus post refused (NULL gate)", r.ok === false);
r = (await q(`select public.tim_post_announcement('ADMIN-CODE','عنوان','نص',24,'theo-B') v`)).v;
check("81 first post ok", r.ok === true && r.duplicate === false);
const firstId = r.id;
r = (await q(`select public.tim_post_announcement('ADMIN-CODE','عنوان','نص',24,'theo-B') v`)).v;
check("81 duplicate returns existing, no copy", r.ok === true && r.duplicate === true && r.id === firstId);
r = (await q(`select count(*)::int n from public.tim_announcements`));
check("81 one row only", r.n === 1);
await db.exec(`update public.tim_announcements set expires_at = now() - interval '1 hour'`);
r = (await q(`select public.tim_post_announcement('ADMIN-CODE','عنوان','نص',24,'theo-B') v`)).v;
check("81 re-post after expiry is fresh", r.ok === true && r.duplicate === false);
await db.exec(`select set_config('app.rep','boys',false)`);
r = (await q(`select public.tim_rep_post_announcement('للبنات','نص',24,'theo-A') v`)).v;
check("81 Rep other-gender refused", r.ok === false);
r = (await q(`select public.tim_rep_post_announcement('للعيال','نص',24,'theo-B') v`)).v;
check("81 Rep own-gender ok", r.ok === true);
await db.exec(`select set_config('app.rep','none',false)`);
r = (await q(`select public.tim_rep_post_announcement('x','y',24,'theo-B') v`)).v;
check("81 scopeless Rep refused", r.ok === false);

// 86 exams
r = (await q(`select public.tim_publish_exam_date('bogus','اختبار',current_date+7,null,null) v`)).v;
check("86 bogus publish refused (NULL gate)", r.ok === false);
r = (await q(`select public.tim_publish_exam_date('ADMIN-CODE','ماضٍ',current_date-1,null,null) v`)).v;
check("86 past date refused", r.ok === false && r.error === "past_date");
r = (await q(`select public.tim_publish_exam_date('ADMIN-CODE','اختبار',current_date+7,'Pathology',null) v`)).v;
check("86 publish ok + verified", r.ok === true && r.verified === true);
const examId = r.id;
r = (await q(`select public.tim_publish_exam_date('ADMIN-CODE','اختبار',current_date+7,'Pathology',null) v`)).v;
check("86 duplicate refused", r.ok === false && r.error === "duplicate_exam");
r = (await q(`select public.tim_delete_exam_date('bogus','${examId}') v`)).v;
check("86 bogus delete refused (NULL gate)", r.ok === false);
r = (await q(`select public.tim_delete_exam_date('ADMIN-CODE','${examId}') v`)).v;
check("86 delete verified_gone", r.ok === true && r.verified_gone === true && r.deleted === 1);

// 89 opens/counts
await db.exec(`insert into public.tim_lecture_files (id,title,doctor_name,uploaded_by_email,target_group) values
  ('11111111-1111-1111-1111-111111111111','محاضرة أ','د. أ','a@x','Practical Group 17'),
  ('22222222-2222-2222-2222-222222222222','محاضرة ب','د. ب','b@x','Practical Group 03')`);
const H1 = "a".repeat(64), H2 = "b".repeat(64);
await q(`select public.tim_record_lecture_open('11111111-1111-1111-1111-111111111111','${H1}') v`);
await q(`select public.tim_record_lecture_open('11111111-1111-1111-1111-111111111111','${H1}') v`);
await q(`select public.tim_record_lecture_open('11111111-1111-1111-1111-111111111111','${H2}') v`);
await q(`select public.tim_record_lecture_open('22222222-2222-2222-2222-222222222222','${H1}') v`);
r = (await q(`select public.tim_lecture_open_counts('bogus','a@x') v`)).v;
check("89 bogus+spoofed email forbidden", r.ok === false);
r = (await q(`select public.tim_lecture_open_counts('DOC-SHARED','a@x') v`)).v;
check("89 shared doctor code forbidden", r.ok === false);
r = (await q(`select public.tim_lecture_open_counts('DOC-A','b@x') v`)).v;
check("89 doctor own only, claimed email ignored",
  r.ok === true && r.counts.length === 1 && r.counts[0].opens === 3
  && r.counts[0].unique_devices === 2, JSON.stringify(r));
r = (await q(`select public.tim_lecture_open_counts('REP-BOYS',null) v`)).v;
check("89 Rep boys sees group17 only", r.ok === true && r.counts.length === 1);
r = (await q(`select public.tim_lecture_open_counts('REP-NONE',null) v`)).v;
check("89 scopeless Rep empty", r.ok === true && r.counts.length === 0);
r = (await q(`select public.tim_lecture_open_counts('SA-CODE',null) v`)).v;
check("89 SA all files", r.ok === true && r.counts.length === 2);

// 90 set_codes
const trySet = async (args) => {
  try { const v = (await q(`select public.tim_set_codes(${args}) v`)).v;
    return { ok: true, v }; }
  catch (e) { return { ok: false, err: String(e.message || e) }; }
};
r = await trySet(`'wrong','Str0ng-Stud-1','','',''`);
check("90 wrong current refused", !r.ok);
r = await trySet(`'old-super','12345678','','',''`);
check("90 weak refused", !r.ok && r.err.includes("weak_code"));
r = await trySet(`'old-super','Str0ng-Same-1','','Str0ng-Same-1',''`);
check("90 duplicate across roles refused", !r.ok && r.err.includes("duplicate_code"));
r = await trySet(`'old-super','old-super','','',''`);
check("90 student = current SA refused (dup vs unchanged)", !r.ok);
r = await trySet(`'old-super','Str0ng-Stud-1','Str0ng-Doc-1','Str0ng-Adm-1','N3w-Super-Code!'`);
check("90 valid rotation returns version 2", r.ok && r.v === 2, JSON.stringify(r));
r = await q(`select details from public.tim_audit_log order by id desc limit 1`);
check("90 audit has roles, no code/hash",
  r.details.includes("student") && !r.details.includes("Str0ng")
  && !r.details.includes("h:"));
console.log(`\nfix23-batch9 pglite: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
