// Bundle A1 SQL #42 pglite simulation (NOT live/phone proof).
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO = "/home/hatch/workspace/tim-rebuild/full-qa/repo";
const sql = fs.readFileSync(REPO + "/tim_bundle_a1_lecture_correction.sql", "utf8").replace("create extension if not exists pgcrypto;", "-- pgcrypto stubbed in pglite");
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("  PASS " + n); } else { fail++; console.log("  FAIL " + n + (x ? " — " + JSON.stringify(x) : "")); } };
const db = new PGlite();
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$`);
await db.exec(`
create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql as $$ select '{}'::jsonb $$;
create table public.tim_lecture_files (
  id uuid primary key default gen_random_uuid(), subject text, title text,
  doctor_name text, batch text, target_date text, start_time text,
  file_name text, mime_type text, size_bytes int, data_base64 text,
  uploaded_by_role text, uploaded_by_name text, uploaded_by_email text,
  uploaded_by_job_number text, division text, target_group text,
  created_at timestamptz not null default now());
create table public.tim_announcements (
  id uuid primary key default gen_random_uuid(), title text, body text,
  created_by text, created_by_role text, created_by_email text,
  target_scope text, expires_at timestamptz, created_at timestamptz default now());
create table public.tim_students (
  reg_id text, name text, group_name text, theo_group text,
  prac_group text, gender text);
create table public.tim_google_users (
  email text primary key, name text, role text, active boolean default true,
  subject text, doctor_type text, prac_group text, theo_groups text, rep_scope text);
create table public.tim_doctor_accounts (
  name text, subjects jsonb default '[]'::jsonb, active boolean default true, code_hash text);
create table public.tim_access_codes (
  id text primary key, student_hash text, doctor_hash text, admin_hash text, super_hash text);
insert into public.tim_access_codes values ('official','h:stu','h:docshared','h:admin','h:sa');
create table public.tim_lecture_opens (id bigserial primary key, file_id text, device_hash text, opened_at timestamptz default now());
create table public.tim_doctor_sessions (token_hash text, doctor_name text, expires_at timestamptz);
create or replace function public.tim_hash_code(p text) returns text language sql immutable as $$ select 'h:' || btrim(p) $$;
create or replace function public.tim_validate_code(p text) returns text language sql as $$
  select case btrim(coalesce(p,'')) when 'sa' then 'Super Admin' when 'admin' then 'Admin'
    when 'docshared' then 'Doctor' when 'stu' then 'Student' else null end $$;
create or replace function public.tim_fix23_actor23(p_code text) returns jsonb language sql as $$
  select case btrim(coalesce(p_code,''))
    when 'sa' then jsonb_build_object('kind','super','role','Super Admin','email','','name','SA','scope','')
    when 'admin' then jsonb_build_object('kind','admin','role','Admin','email','','name','Admin','scope','')
    when 'rep-boys' then jsonb_build_object('kind','rep','role','Representative','email','rep@x','name','RepBoys','scope','boys')
    when 'rep-girls' then jsonb_build_object('kind','rep','role','Representative','email','repg@x','name','RepGirls','scope','girls')
    when 'rep-none' then jsonb_build_object('kind','rep','role','Representative','email','repn@x','name','RepNone','scope','')
    when 'doctor-a' then jsonb_build_object('kind','doctor','role','Doctor','email','dra@x','name','Dr A','scope','')
    when 'doctor-none' then jsonb_build_object('kind','doctor','role','Doctor','email','drn@x','name','Dr N','scope','')
    when 'docshared' then jsonb_build_object('kind','doctor-shared','role','Doctor','email','','name','','scope','')
    else null end $$;
create or replace function public.tim_fx1_norm_group(p text) returns text language sql immutable as $$
  select case when btrim(coalesce(p,'')) ~ '^[0-9]+$' then ltrim(btrim(p),'0')
    when upper(btrim(coalesce(p,''))) in ('A','B') then upper(btrim(p)) else null end $$;
create or replace function public.tim_fx1_target_key(p text) returns text language plpgsql immutable as $$
declare v text := btrim(coalesce(p,'')); m text[];
begin
  if v='' then return null; end if;
  if lower(v)='all' then return 'ALL'; end if;
  m := regexp_match(v, '(?i)practical group\\s*0*([0-9]+)');
  if m is not null then return public.tim_fx1_norm_group(m[1]); end if;
  if v ilike 'group a%' then return 'A'; end if;
  if v ilike 'group b%' then return 'B'; end if;
  return public.tim_fx1_norm_group(v);
end $$;
create or replace function public.tim_fx1_target_keys(p text) returns text[] language plpgsql immutable as $$
declare parts text[]; out text[] := '{}'; k text; i int;
begin
  if btrim(coalesce(p,''))='' then return '{}'; end if;
  if lower(btrim(p))='all' then return array['ALL']; end if;
  parts := string_to_array(p,'|');
  for i in 1..coalesce(array_length(parts,1),0) loop
    k := public.tim_fx1_target_key(btrim(parts[i]));
    if k is not null and not (k = any(out)) then out := out || k; end if;
  end loop;
  return out;
end $$;
create or replace function public.tim_fix23_prac_int(p text) returns int language sql immutable as $$
  select case when btrim(coalesce(p,'')) ~ '^[0-9]{1,2}$' then btrim(p)::int else null end $$;
create or replace function public.tim_fix23_student_gender_scope(p_reg_id text) returns text language plpgsql as $$
declare r record; v_prac int; v_scope text;
begin
  if coalesce(btrim(p_reg_id),'')='' then return ''; end if;
  select * into r from public.tim_students s where s.reg_id=btrim(p_reg_id) limit 1;
  if not found then return ''; end if;
  v_prac := coalesce(public.tim_fix23_prac_int(r.prac_group), public.tim_fix23_prac_int(r.group_name));
  if v_prac is null then return ''; end if;
  if v_prac between 1 and 9 then v_scope:='girls';
  elsif v_prac between 10 and 19 then v_scope:='boys'; else return ''; end if;
  if coalesce(r.gender,'')='ذكر' and v_scope<>'boys' then return ''; end if;
  if coalesce(r.gender,'')='أنثى' and v_scope<>'girls' then return ''; end if;
  return v_scope;
end $$;
create or replace function public.tim_code_role94(p text) returns text language sql as $$
  select case btrim(coalesce(p,'')) when 'sa' then 'super' when 'admin' then 'admin'
    when 'doctor-a' then 'doctor_account' when 'stu' then 'student' else null end $$;
create or replace function public.tim_rep_jwt_email() returns text language sql as $$
  select nullif(current_setting('app.rep_email', true),'') $$;
create or replace function public.tim_my_student_allowed(p_reg_id text, p_code text) returns boolean language sql as $$ select true $$;
create or replace function public.tim_my_student_scopes(p_reg_id text) returns jsonb language sql as $$
  select jsonb_build_object('ok', true, 'prac', 17, 'theo', 'B') $$;
insert into public.tim_google_users values
  ('dra@x','Dr A','Doctor',true,'Pathology','prac','5,9','',''),
  ('drn@x','Dr N','Doctor',true,'','','','',''),
  ('rep@x','RepBoys','Representative',true,'','','','','boys');
insert into public.tim_students values
  ('1','G1','05','','5','أنثى'),('2','G2','05','','5','أنثى'),
  ('3','B1','17','','17','ذكر'),('4','B2','17','','17','ذكر'),
  ('5','Bad','01','','1','ذكر'),('6','NoGrp','','','','ذكر');
`);
await db.exec(sql);
await db.exec(sql); // idempotent re-run
console.log("loaded twice ok");
const q = async (s, p) => (await db.query(s, p)).rows[0];
const j = async (s, p) => { const r = await q(s, p); return r[Object.keys(r)[0]]; };
// seed lectures
const L = {};
for (const [key, subj, title, doc, role, email, target, age] of [
  ["rep17", "Pathology", "Lec old", "RepBoys", "Representative", "rep@x", "Practical Group 17", "1 hour"],
  ["rep5", "Pathology", "Girls lec", "RepGirls", "Representative", "repg@x", "Practical Group 05", "1 hour"],
  ["doc5", "Pathology", "Doc lec", "Dr A", "Doctor", "dra@x", "Practical Group 05", "1 hour"],
  ["fresh", "Micro", "Fresh", "Admin", "Admin", "", "Practical Group 17", "5 minutes"],
  ["old", "Micro", "Expired", "Admin", "Admin", "", "Practical Group 17", "49 hours"],
]) {
  const r = await q(`insert into public.tim_lecture_files
    (subject,title,doctor_name,file_name,data_base64,uploaded_by_role,uploaded_by_email,target_group,created_at)
    values ($1,$2,$3,'f.pdf','AA==',$4,$5,$6, now() - $7::interval) returning id`,
    [subj, title, doc, role, email, target, age]);
  L[key] = r.id;
}
// bogus/empty/missing
for (const code of ["bogus", "", null]) {
  const r = await j(`select public.tim_a1_correct_lecture($1,$2,'x','Pathology','','All')`, [code, L.rep17]);
  check("correct refuses code=" + JSON.stringify(code), r.ok === false && r.error === "auth_required", r);
  const p = await j(`select public.tim_a1_preview_counts($1,'All')`, [code]);
  check("preview refuses code=" + JSON.stringify(code), p.ok === false, p);
}
check("shared doctor code refused", (await j(`select public.tim_a1_preview_counts('docshared','Practical Group 05')`)).ok === false);
// happy correction by Rep boys: metadata + move 17 -> 18? use theo B
let r = await j(`select public.tim_a1_correct_lecture('rep-boys',$1,'Lec corrected','Pathology','Lec 04','Group B – العيال')`, [L.rep17]);
check("rep correct+move ok", r.ok === true && r.lecture.lec_num === "Lec 04", r);
check("notice old union new", JSON.stringify(r.notice_scopes) === JSON.stringify(["prac-17", "theo-B"]), r.notice_scopes);
let ann = await q(`select count(*)::int c from public.tim_announcements where title='تم تصحيح محاضرة'`);
check("notice rows inserted", ann.c === 2, ann);
r = await j(`select public.tim_a1_correct_lecture('rep-boys',$1,'Lec corrected','Pathology','Lec 04','Group B – العيال')`, [L.rep17]);
check("duplicate correction no-op", r.ok === true && r.duplicate === true, r);
ann = await q(`select count(*)::int c from public.tim_announcements where title='تم تصحيح محاضرة'`);
check("duplicate adds no notice", ann.c === 2, ann);
// wrong group move / other gender / scopeless / not own
r = await j(`select public.tim_a1_correct_lecture('rep-boys',$1,'X','Pathology','','Practical Group 05')`, [L.rep17]);
check("rep move to girls refused", r.ok === false && r.error === "rep_scope_mismatch", r);
r = await j(`select public.tim_a1_correct_lecture('rep-girls',$1,'X','Pathology','','Practical Group 05')`, [L.rep17]);
check("other rep not own refused", r.ok === false, r);
r = await j(`select public.tim_a1_correct_lecture('rep-none',$1,'X','Pathology','','Practical Group 17')`, [L.rep17]);
check("scopeless rep refused", r.ok === false, r);
// doctor assigned/unassigned/subject
r = await j(`select public.tim_a1_correct_lecture('doctor-a',$1,'Doc corrected','Pathology','Lec 2','Practical Group 09')`, [L.doc5]);
check("doctor move within assigned ok", r.ok === true, r);
r = await j(`select public.tim_a1_correct_lecture('doctor-a',$1,'Doc corrected','Pathology','Lec 2','Practical Group 17')`, [L.doc5]);
check("doctor unassigned group refused", r.ok === false && r.error === "scope_not_assigned", r);
r = await j(`select public.tim_a1_correct_lecture('doctor-a',$1,'Doc corrected','Micro','Lec 2','Practical Group 09')`, [L.doc5]);
check("doctor unassigned subject refused", r.ok === false, r);
r = await j(`select public.tim_a1_correct_lecture('doctor-none',$1,'X','Pathology','','Practical Group 05')`, [L.doc5]);
check("doctor no assignment/not own refused", r.ok === false, r);
// expired
r = await j(`select public.tim_a1_correct_lecture('admin',$1,'X','Micro','','Practical Group 17')`, [L.old]);
check("expired lecture correction refused", r.ok === false && r.error === "lecture_expired", r);
// preview counts
r = await j(`select public.tim_a1_preview_counts('rep-boys','Practical Group 17 | Group B – العيال')`);
check("preview counts deduped", r.ok && r.total === 2 && r.groups[0].count === 2, r);
r = await j(`select public.tim_a1_preview_counts('rep-boys','Practical Group 05')`);
check("preview other gender refused", r.ok === false, r);
r = await j(`select public.tim_a1_preview_counts('admin','All')`);
check("preview malzama all distinct", r.ok && r.malzama && r.total === 6, r);
r = await j(`select public.tim_a1_preview_counts('doctor-a','All')`);
check("preview doctor All refused", r.ok === false, r);
// undo publish within window, reader exclusion, undo restore
r = await j(`select public.tim_a1_soft_delete_lecture('admin',$1,'undo_publish')`, [L.fresh]);
check("undo publish ok", r.ok === true && !!r.lecture.undo_until, r);
let lst = await j(`select public.tim_list_my_lecture_files('3', null)`);
check("student list excludes soft-deleted", !JSON.stringify(lst).includes(L.fresh), lst);
r = await j(`select public.tim_a1_undo_lecture('admin',$1)`, [L.fresh]);
check("undo delete restores", r.ok === true && r.lecture.deleted_at === null, r);
lst = await j(`select public.tim_list_my_lecture_files('3', null)`);
check("student list sees restored", JSON.stringify(lst).includes(L.fresh), lst);
// undo publish after window (rep17 created 1h ago)
r = await j(`select public.tim_a1_soft_delete_lecture('rep-boys',$1,'undo_publish')`, [L.rep17]);
check("undo publish after 15min refused", r.ok === false && r.error === "undo_window_expired", r);
// delete + undo after window
r = await j(`select public.tim_a1_soft_delete_lecture('rep-boys',$1,'delete')`, [L.rep17]);
check("soft delete ok", r.ok === true, r);
await db.query(`update public.tim_lecture_files set undo_until = now() - interval '1 minute' where id=$1`, [L.rep17]);
r = await j(`select public.tim_a1_undo_lecture('rep-boys',$1)`, [L.rep17]);
check("undo after window refused", r.ok === false && r.error === "undo_window_expired", r);
// existing delete RPC soft + audit
r = await j(`select public.tim_delete_lecture_file('admin',$1)`, [L.doc5]);
check("legacy delete soft ok", r.ok === true && !!r.undo_until, r);
const row = await q(`select deleted_at is not null as soft from public.tim_lecture_files where id=$1`, [L.doc5]);
check("legacy delete did not hard-delete", row.soft === true, row);
r = await j(`select public.tim_a1_list_corrections('admin',$1)`, [L.rep17]);
check("audit who/when listed", r.ok && r.items.length >= 2 && !!r.items[0].actor_role, r);
r = await j(`select public.tim_a1_list_deleted('admin')`);
check("list deleted scoped admin", r.ok && JSON.stringify(r.items).includes(L.doc5), r);
// replace: correction notice old union new, no delete alarm
const newRow = await q(`insert into public.tim_lecture_files
  (subject,title,doctor_name,file_name,data_base64,uploaded_by_role,uploaded_by_email,target_group)
  values ('Pathology','Doc lec v2','Dr A','f2.pdf','AA==','Doctor','dra@x','Practical Group 09') returning id`);
await db.query(`update public.tim_lecture_files set deleted_at=null, undo_until=null where id=$1`, [L.doc5]);
r = await j(`select public.tim_a1_soft_delete_lecture('doctor-a',$1,'replace',$2)`, [L.doc5, newRow.id]);
check("replace soft delete ok", r.ok === true, r);
check("replace notice scopes old+new", JSON.stringify(r.notice_scopes) === JSON.stringify(["prac-9"]), r.notice_scopes);
ann = await q(`select count(*)::int c from public.tim_announcements where title='تم حذف محاضرة' and body like '%Doc lec%'`);
check("replace sends no delete alarm", ann.c === 0, ann);
r = await j(`select public.tim_record_lecture_open($1, null)`, [L.doc5]);
check("open on soft-deleted refused", r.ok === false, r);
r = await j(`select public.tim_record_lecture_open($1, null)`, [newRow.id]);
check("open on active recorded", r.ok === true, r);
console.log(`\n${pass} pass, ${fail} fail`);
process.exit(fail ? 1 : 0);
