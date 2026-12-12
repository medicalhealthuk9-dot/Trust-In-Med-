// Fix 23 batch 10 pglite simulation (NOT phone/live proof): loads
// tim_fix23_entry_sessions.sql (#38) twice against stub schema at
// #33/#36 contracts, probes cells 91-100 server halves incl.
// bogus/NULL/duplicate/inactive/unlinked refusals.
// Run: cd /tmp/pgcheck10 && node <repo>/fix23-batch10-pglite.mjs
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO = process.env.FIX23_REPO ||
  "/home/hatch/workspace/tim-rebuild/full-qa/repo";
const sql = fs.readFileSync(REPO + "/tim_fix23_entry_sessions.sql", "utf8");
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("  PASS " + n); }
  else { fail++; console.log("  FAIL " + n + (x ? " — " + x : "")); } };
const db = new PGlite();
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$`);
await db.exec(`
create schema if not exists auth;
create schema if not exists extensions;
create or replace function extensions.gen_random_bytes(n int) returns bytea language sql as $$ select decode(md5(random()::text || clock_timestamp()::text) || md5(random()::text), 'hex') $$;
create or replace function auth.jwt() returns jsonb language sql as
$$ select jsonb_build_object('email', nullif(current_setting('app.email', true),'')) $$;
create table public.tim_google_users (
  email text primary key, name text, role text, active boolean,
  linked_student_id text, subject text, job_number text,
  job_verified_at timestamptz, doctor_type text, prac_group text,
  theo_groups text, personal_code_hash text, code_changed_at timestamptz,
  unlinked_at timestamptz, rep_scope text, updated_at timestamptz default now());
create table public.tim_students (
  reg_id text, name text, group_number text, theo_group text,
  gender text, active boolean default true);
create table public.tim_device_sessions (
  token_hash text primary key, email text, role text, proof_kind text,
  fingerprint text, created_at timestamptz default now(),
  last_used_at timestamptz default now(),
  expires_at timestamptz default now() + interval '180 days',
  revoked_at timestamptz);
create table public.tim_access_codes (
  id text primary key, student_hash text, doctor_hash text,
  admin_hash text, super_hash text);
create table public.tim_doctor_sessions (
  token_hash text primary key, doctor_email text, doctor_name text,
  expires_at timestamptz);
create table public.tim_doctor_accounts (
  name text, code_hash text, active boolean default true);
create or replace function public.tim_hash_code(p text) returns text
  language sql immutable as $$ select 'h:' || btrim(p) $$;
create or replace function public.tim_rate_note23(a text, b text default '')
  returns boolean language sql as $$ select false $$;
create or replace function public.tim_rate_clear(a text)
  returns void language sql as $$ select null::void $$;
create or replace function public.tim_device_fingerprint23(
  p_kind text, p_email text, p_proof text) returns text
  language sql immutable as $$ select 'fp:' || p_kind || ':' || coalesce(p_email,'') $$;
create or replace function public.tim_fix23_norm_job23(p text) returns text
  language sql immutable as $$ select regexp_replace(coalesce(p,''),'[\\s-]','','g') $$;
create or replace function public.tim_validate_student_code(p_email text, p_code text)
  returns boolean language sql as $$
  select exists(select 1 from public.tim_google_users
    where lower(email)=lower(btrim(p_email)) and active is true
      and personal_code_hash = public.tim_hash_code(btrim(p_code))) $$;
insert into public.tim_access_codes values
  ('official','h:stud','h:doc','h:adm','h:sup');
insert into public.tim_students values
  ('1001','طالب','17','B','ذكر',true),
  ('1002','طالبة','5','A','انثى',true),
  ('1002','طالبة مكررة','5','A','انثى',true),
  ('1003','معطّل','17','B','ذكر',false);
insert into public.tim_google_users
  (email,name,role,active,linked_student_id,subject,job_number,personal_code_hash) values
  ('stud@x','طالب','Student',true,'1001',null,null,'h:studpass'),
  ('unlinked@x','بلا ربط','Student',true,null,null,null,'h:unlinkedpass'),
  ('inactive@x','معطّل','Student',false,'1001',null,null,'h:inactivepass'),
  ('nullrole@x','بلا دور',null,true,'1001',null,null,'h:nullpass'),
  ('doc@x','دكتور','Doctor',true,null,'Pathology','JOB-1','h:docpass'),
  ('doc2@x','دكتور مكرر','Doctor',true,null,'Pathology','JOB 1','h:docpass'),
  ('nosubj@x','بلا مادة','Doctor',true,null,'','JOB-9','h:nosubjpass'),
  ('rep@x','مندوب','Representative',true,null,null,null,'h:reppass');
`);
const q = async (s) => (await db.query(s)).rows[0];
await db.exec(sql);
await db.exec(sql); // idempotent second load (verification selects run too)
check("SQL #38 loads twice (idempotent)", true);

// 91/95 checked personal validator
let r = (await q(`select public.tim_validate_student_code_checked('stud@x','studpass') v`)).v;
check("95 correct personal ok", r.ok === true && r.role === "Student");
r = (await q(`select public.tim_validate_student_code_checked('stud@x','wrong') v`)).v;
check("95 wrong personal bad-code", r.ok === false && r.error === "bad-code");
r = (await q(`select public.tim_validate_student_code_checked('inactive@x','inactivepass') v`)).v;
check("91 inactive distinct", r.ok === false && r.error === "inactive");
r = (await q(`select public.tim_validate_student_code_checked('bogus@x','bogus') v`)).v;
check("95 bogus bad-code", r.ok === false);

// 91 set personal code hardening
r = (await q(`select public.tim_google_set_personal_code('not-a-hash','stud@x','studpass') v`)).v;
check("91 bad hash refused", r.ok === false);
const H = "a".repeat(64);
r = (await q(`select public.tim_google_set_personal_code('${H}','stud@x','wrong') v`)).v;
check("91 current proof required", r.ok === false);
r = (await q(`select public.tim_google_set_personal_code('${H}','stud@x','studpass') v`)).v;
check("91 set verified", r.ok === true && r.verified === true);
await db.exec(`update public.tim_google_users set personal_code_hash='h:studpass' where email='stud@x'`);

// 91 link duplicate/inactive roster + Rep heal
await db.exec(`select set_config('app.email','new@x',false)`);
r = (await q(`select public.tim_google_link_self('1002') v`)).v;
check("91 duplicate reg refused", r.ok === false && r.error === "duplicate_reg_id");
r = (await q(`select public.tim_google_link_self('1003') v`)).v;
check("91 inactive roster refused", r.ok === false);
r = (await q(`select public.tim_google_link_by_code('rep@x','reppass','1001') v`)).v;
check("95 Rep missing-link heal (taken by stud@x refused, not role trap)",
  r.ok === false && (r.error === "taken" || r.error === "code_protected"));

// 93/98 device issue: NULL role cannot issue Admin; unlinked student refused on verify
r = (await q(`select public.tim_device_session_issue('Admin','nullrole@x','google','') v`)).v;
check("98 NULL role cannot issue Admin", r.ok === false);
r = (await q(`select public.tim_device_session_issue('Student','unlinked@x','personal','unlinkedpass') v`)).v;
check("98 unlinked personal issue ok then verify revokes", r.ok === true);
if (r.ok) {
  const v = (await q(`select public.tim_device_session_verify('${r.token}') v`)).v;
  check("98 unlinked student verify revoked", v.ok === false);
}
r = (await q(`select public.tim_device_session_issue('Student','','shared','stud') v`)).v;
check("93 shared Student device token", r.ok === true && r.role === "Student");
if (r.ok) {
  const v = (await q(`select public.tim_device_session_verify('${r.token}') v`)).v;
  check("93 shared generic verify ok (no email/link)", v.ok === true);
}
r = (await q(`select public.tim_validate_code('bogus-code-fix23') v`)).v;
check("NULL-gate bogus shared null", r === null);

// 94/96/97 doctor duplicate job/personal, subject
let rows = (await db.query(`select * from public.tim_doctor_lookup_by_job_number('JOB1')`)).rows;
check("97 duplicate job no rows", rows.length === 0);
rows = (await db.query(`select * from public.tim_doctor_lookup_by_job_number('JOB-9')`)).rows;
check("97 subjectless lookup row (client refuses no-subject)", rows.length === 1);
r = (await q(`select public.tim_doctor_validate_personal_code('docpass') v`)).v;
check("96 duplicate doctor personal refused", r.ok === false && r.error === "duplicate");
r = (await q(`select public.tim_doctor_validate_personal_code('nosubjpass') v`)).v;
check("96 no-subject distinct", r.ok === false && r.error === "no-subject");
r = (await q(`select public.tim_doctor_validate_personal_code('bogus') v`)).v;
check("96 bogus doctor personal refused", r.ok === false);
r = (await q(`select public.tim_device_session_issue('Doctor','','job','JOB1') v`)).v;
check("99 duplicate job device issue refused", r.ok === false);

// 99 demotion kills email-bound token validation
await db.exec(`delete from public.tim_google_users where email='doc2@x'`);
r = (await q(`select public.tim_device_session_issue('Doctor','','job','JOB1') v`)).v;
check("99 doctor job issue ok", r.ok === true);
if (r.ok) {
  const tok = r.token;
  let role = (await q(`select public.tim_validate_code('${tok}') v`)).v;
  check("99 token validates Doctor", role === "Doctor");
  await db.exec(`update public.tim_google_users set role='Student', linked_student_id='1001' where email='doc@x'`);
  role = (await q(`select public.tim_validate_code('${tok}') v`)).v;
  check("99 demoted token no longer Doctor", role === null);
  await db.exec(`update public.tim_google_users set role='Doctor', linked_student_id=null where email='doc@x'`);
}
console.log(`\nfix23-batch10 pglite: ${pass} pass, ${fail} fail`);
process.exit(fail ? 1 : 0);
