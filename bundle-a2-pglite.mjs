// Bundle A2 SQL #43 pglite simulation (NOT live/phone proof).
// pglite has NO pgcrypto: extensions.crypt/gen_salt/digest are
// stubbed with the same formats/semantics (salted, self-describing
// $2a$10$..., verify-by-recompute). Real bcrypt runs only on
// Supabase after parent runs #43. Dummy codes only.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";
const REPO = "/home/hatch/workspace/tim-rebuild/full-qa/repo";
const sql = fs.readFileSync(REPO + "/tim_bundle_a2_hash_upgrade.sql", "utf8")
  .replace("create extension if not exists pgcrypto with schema extensions;",
           "-- pgcrypto stubbed in pglite (see header)");
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("  PASS " + n); } else { fail++; console.log("  FAIL " + n + (x !== undefined ? " — " + JSON.stringify(x) : "")); } };
const db = new PGlite();
const q = async (s, p) => (await db.query(s, p)).rows;
const one = async (s, p) => (await q(s, p))[0];

await db.exec(`
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create schema if not exists auth;
create schema if not exists extensions;
create or replace function auth.jwt() returns jsonb language sql as $$ select '{}'::jsonb $$;
-- pgcrypto stubs (format-faithful, NOT real bcrypt/sha256)
create or replace function extensions.digest(t text, algo text) returns bytea
  language sql immutable as $$ select decode(md5(t) || md5('x' || t), 'hex') $$;
create or replace function extensions.gen_salt(kind text, cost int) returns text
  language sql volatile as $$ select '$2a$' || lpad(cost::text,2,'0') || '$' ||
    substr(md5(random()::text || clock_timestamp()::text), 1, 22) $$;
create or replace function extensions.crypt(pw text, salt text) returns text
  language sql immutable as $$ select substr(salt,1,29) ||
    substr(md5(pw || substr(salt,1,29)), 1, 31) $$;
create or replace function public.tim_hash_code(p_code text) returns text
  language sql immutable as $$
  select encode(extensions.digest('tim::' || coalesce(p_code,''), 'sha256'), 'hex') $$;
create table public.tim_access_codes (id text primary key, student_hash text,
  doctor_hash text, admin_hash text, super_hash text,
  codes_version int not null default 0, updated_at timestamptz default now());
create table public.tim_google_users (email text primary key, name text, role text,
  active boolean default true, subject text, job_number text, doctor_type text,
  prac_group text, theo_groups text, rep_scope text, linked_student_id text,
  personal_code_hash text, code_changed_at timestamptz,
  first_seen timestamptz default now(), last_seen timestamptz default now(),
  unlinked_at timestamptz, updated_at timestamptz default now());
create table public.tim_doctor_accounts (name text primary key, subjects jsonb default '[]'::jsonb,
  division text, code_hash text, active boolean default true, email text,
  prac_group text, theo_groups text, code_changed_at timestamptz,
  updated_at timestamptz default now());
create table public.tim_device_sessions (token_hash text primary key, email text,
  role text, proof_kind text, fingerprint text default '',
  revoked_at timestamptz, expires_at timestamptz default now() + interval '180 days',
  last_used_at timestamptz default now(), created_at timestamptz default now());
create table public.tim_doctor_sessions (token_hash text, email text, job_number text,
  doctor_name text, subjects jsonb, division text, expires_at timestamptz);
create table public.tim_audit_log (action text, details text, actor_role text,
  actor_name text, actor_email text);
create table public.tim_students (reg_id text, name text, group_name text,
  theo_group text, prac_group text, gender text, active boolean default true, updated_at timestamptz default now());
create table public.tim_lecture_files (id uuid primary key, subject text, title text,
  doctor_name text, file_name text, target_group text, deleted_at timestamptz,
  undo_until timestamptz, deleted_by_role text, deleted_by_name text,
  deleted_by_email text, created_at timestamptz default now());
-- dependency stubs (contracts only)
create or replace function public.tim_rate_note23(text) returns boolean language sql as $$ select false $$;
create or replace function public.tim_rate_note23(text,text) returns boolean language sql as $$ select false $$;
create or replace function public.tim_rate_clear(text) returns void language sql as $$ select null::void $$;
create or replace function public.tim_fix23_norm_job23(p text) returns text language sql immutable as $$
  select nullif(regexp_replace(coalesce(p,''),'[\\s-]','','g'),'') $$;
create or replace function public.tim_fix23_weak_code23(p text) returns boolean language sql immutable as $$
  select length(btrim(coalesce(p,''))) < 8
      or lower(btrim(coalesce(p,''))) ~ '^(password|qwerty|letmein|trust|doctor|student|12345678)' $$;
create or replace function public.tim_device_fingerprint23(p_role text, p_email text, p_kind text)
returns text language plpgsql as $$
declare r public.tim_access_codes%rowtype; g public.tim_google_users%rowtype;
begin
  if p_kind = 'shared' then
    select * into r from public.tim_access_codes where id='official';
    return case p_role when 'Super Admin' then coalesce(r.super_hash,'')
      when 'Admin' then coalesce(r.admin_hash,'')
      when 'Doctor' then coalesce(r.doctor_hash,'')
      when 'Student' then coalesce(r.student_hash,'') else '' end;
  end if;
  select * into g from public.tim_google_users where lower(email)=lower(btrim(coalesce(p_email,'')));
  if p_kind = 'personal' then return coalesce(g.personal_code_hash,''); end if;
  return '';
end $$;
create or replace function public.tim_doctor_session_valid(p text) returns boolean language sql as $$
  select exists(select 1 from public.tim_doctor_sessions s
    where s.token_hash = public.tim_hash_code(btrim(coalesce(p,''))) and s.expires_at > now()) $$;
create or replace function public.tim_log_audit(text,text,text,text) returns void language sql as $$ select null::void $$;
create or replace function public.tim_validate_code(p_code text) returns text language sql as $$ select null::text $$;
create or replace function public.tim_fix23_actor23(p text) returns jsonb language sql as $$
  select case when public.tim_validate_code(p) = 'Super Admin'
    then jsonb_build_object('kind','super','role','Super Admin','email','','name','SA','scope','')
    else null end $$;
create or replace function public.tim_fix23_student_gender_scope(p text) returns text language sql as $$ select 'boys' $$;
create or replace function public.tim_fix23_prac_int(p text) returns int language sql as $$
  select case when btrim(coalesce(p,'')) ~ '^[0-9]+$' then btrim(p)::int end $$;
create or replace function public.tim_fix23_audit23(jsonb,text,text) returns void language sql as $$ select null::void $$;
create or replace function public.tim_fix22_parse_prac_groups(p text) returns jsonb language sql as $$ select '[]'::jsonb $$;
create or replace function public.tim_fix22_parse_theo_groups(p text) returns jsonb language sql as $$ select '[]'::jsonb $$;
create or replace function public.tim_fix22_fold(p text) returns text language sql as $$ select lower(btrim(coalesce(p,''))) $$;
create or replace function public.tim_a1_audit(jsonb,uuid,text,jsonb,jsonb) returns void language sql as $$ select null::void $$;
create or replace function public.tim_a1_notice(jsonb,text,text,text[]) returns void language sql as $$ select null::void $$;
create or replace function public.tim_a1_row_json(public.tim_lecture_files) returns jsonb language sql as $$ select '{}'::jsonb $$;
create or replace function public.tim_a1_keys(text) returns text[] language sql as $$ select '{}'::text[] $$;
`);

// load SQL twice = idempotent
await db.exec(sql);
await db.exec(sql);
check("sql loads twice (idempotent)", true);

// seed legacy world (dummy codes only)
await db.exec(`
insert into public.tim_access_codes values ('official',
  public.tim_hash_code('DummyStudent1'), public.tim_hash_code('DummyDocShared1'),
  public.tim_hash_code('DummyAdmin1'), public.tim_hash_code('DummySuper1'), 1, now());
insert into public.tim_google_users (email,name,role,linked_student_id,personal_code_hash,code_changed_at)
  values ('stu@x.invalid','Stu','Student','1001',public.tim_hash_code('DummyPersonal1'),'2026-01-01T00:00:00Z');
insert into public.tim_google_users (email,name,role,subject,job_number,doctor_type,personal_code_hash)
  values ('dr@x.invalid','Dr A','Doctor','Pathology','9001','prac',public.tim_hash_code('DummyDrPers1'));
insert into public.tim_doctor_accounts (name,subjects,division,code_hash,email)
  values ('Dr B','["Pathology"]'::jsonb,'prac',public.tim_hash_code('DummyDrAcct1'),'');
insert into public.tim_device_sessions (token_hash,email,role,proof_kind,fingerprint)
  values (public.tim_hash_code('timdev_dummyadmin'),null,'Admin','shared',public.tim_hash_code('DummyAdmin1')),
         (public.tim_hash_code('timdev_dummystu'),'stu@x.invalid','Student','personal',public.tim_hash_code('DummyPersonal1'));
insert into public.tim_students values ('1001','Stu','17','B','17','ذكر',true);
`);

let r = await one(`select public.tim_validate_code('DummyAdmin1') as v`);
check("legacy shared code validates", r.v === 'Admin', r);
r = await one(`select admin_hash like 'tim2:%' as up from public.tim_access_codes`);
check("shared hash upgraded on verify", r.up === true, r);
r = await one(`select fingerprint = (select admin_hash from public.tim_access_codes) as fp
  from public.tim_device_sessions where role='Admin'`);
check("device fingerprint migrated (session survives)", r.fp === true, r);
r = await one(`select public.tim_validate_code('DummyAdmin1') as v,
  public.tim_validate_code('DummyWrong99') as w,
  public.tim_validate_code('') as e, public.tim_validate_code(null) as n`);
check("tim2 shared re-validates; wrong/empty/null refuse", r.v==='Admin' && r.w===null && r.e===null && r.n===null, r);

r = await one(`select public.tim_validate_student_code('stu@x.invalid','DummyPersonal1') as v`);
check("legacy personal validates", r.v === true, r);
r = await one(`select personal_code_hash like 'tim2:%' as up,
  code_changed_at = '2026-01-01T00:00:00Z'::timestamptz as cc
  from public.tim_google_users where email='stu@x.invalid'`);
check("personal upgraded, code_changed_at untouched", r.up && r.cc, r);
r = await one(`select fingerprint = (select personal_code_hash from public.tim_google_users where email='stu@x.invalid') as fp
  from public.tim_device_sessions where proof_kind='personal'`);
check("personal fingerprint migrated", r.fp === true, r);
r = await one(`select public.tim_validate_student_code('stu@x.invalid','DummyWrong99') as w,
  public.tim_validate_student_code('bogus@x.invalid','DummyPersonal1') as b,
  (public.tim_validate_student_code_checked('stu@x.invalid','DummyPersonal1')->>'ok') as c`);
check("personal wrong/bogus refuse, checked ok", r.w===false && r.b===false && r.c==='true', r);

r = await one(`select public.tim_doctor_login('DummyDrAcct1')->>'name' as v,
  public.tim_doctor_login('DummyWrong99') as w`);
check("legacy doctor account login", r.v==='Dr B' && r.w===null, r);
r = await one(`select code_hash like 'tim2:%' as up from public.tim_doctor_accounts where name='Dr B'`);
check("doctor account upgraded", r.up === true, r);
r = await one(`select public.tim_doctor_validate_personal_code('DummyDrPers1')->>'ok' as v,
  public.tim_doctor_validate_personal_code('DummyWrong99')->>'ok' as w`);
check("legacy doctor personal validates, wrong refuses", r.v==='true' && r.w==='false', r);
r = await one(`select personal_code_hash like 'tim2:%' as up from public.tim_google_users where email='dr@x.invalid'`);
check("doctor personal upgraded", r.up === true, r);

// identity resolvers dual-verify against tim2
r = await one(`select public.tim_fix23_doctor_identity('DummyDrAcct1')->>'name' as a,
  (public.tim_fix22_resolve_code('DummyDrAcct1')->>'ok') as b,
  public.tim_code_role94('DummyDrAcct1') as c,
  public.tim_fx1_any_code_role('DummyDrAcct1') as d,
  public.tim_fx1_resolve_actor('DummyDrAcct1','')->>'role' as e`);
check("identity/fix22/code_role94/fx1 accept tim2 doctor code",
  r.a==='Dr B' && r.b==='true' && !!r.c && r.d==='Doctor' && r.e==='Doctor', r);
r = await one(`select public.tim_fix23_doctor_identity('bogus-a2') as a,
  (public.tim_fix22_resolve_code('bogus-a2')->>'ok') as b`);
check("identity resolvers refuse bogus", r.a===null && r.b==='false', r);

// rotation
let threw = "";
try { await q(`select public.tim_set_codes('DummyWrong99','','','','')`); } catch(e){ threw = e.message; }
check("set_codes wrong current raises", /incorrect/.test(threw), threw);
threw = "";
try { await q(`select public.tim_set_codes('DummySuper1','password123','','','')`); } catch(e){ threw = e.message; }
check("set_codes weak refused", /weak_code/.test(threw), threw);
threw = "";
try { await q(`select public.tim_set_codes('DummySuper1','DummyAdmin1','','','')`); } catch(e){ threw = e.message; }
check("set_codes duplicate vs unchanged (tim2) refused", /duplicate_code/.test(threw), threw);
r = await one(`select public.tim_set_codes('DummySuper1','DummyStudent2','','','') as v`);
check("set_codes rotates student", r.v === 2, r);
r = await one(`select student_hash like 'tim2:%' as s, super_hash like 'tim2:%' as sa,
  public.tim_validate_code('DummyStudent1') as old,
  public.tim_validate_code('DummyStudent2') as nw from public.tim_access_codes`);
check("rotated tim2, old refused, new works, unchanged super upgraded",
  r.s && r.sa && r.old===null && r.nw==='Student', r);

// student set overload (plaintext) + weak refusal
r = await one(`select public.tim_google_set_personal_code('','stu@x.invalid','DummyPersonal1','password123')->>'error' as e`);
check("student set weak refused", r.e==='weak_or_bad_hash', r);
r = await one(`select public.tim_google_set_personal_code('','stu@x.invalid','DummyWrong99','DummyPersonal2')->>'error' as e`);
check("student set wrong current refused", r.e==='auth_required' || r.e==='current_required', r);
r = await one(`select public.tim_google_set_personal_code('','stu@x.invalid','DummyPersonal1','DummyPersonal2')->>'ok' as ok`);
check("student set plaintext ok", r.ok==='true', r);
r = await one(`select personal_code_hash like 'tim2:%' as up,
  public.tim_validate_student_code('stu@x.invalid','DummyPersonal1') as old,
  public.tim_validate_student_code('stu@x.invalid','DummyPersonal2') as nw
  from public.tim_google_users where email='stu@x.invalid'`);
check("student new code tim2, old refused", r.up && r.old===false && r.nw===true, r);

// legacy hash set signature still works, upgrades on verify
r = await one(`select public.tim_google_set_personal_code(public.tim_hash_code('DummyPersonal3'),'stu@x.invalid','DummyPersonal2')->>'ok' as ok`);
check("legacy hash set still works", r.ok==='true', r);
r = await one(`select public.tim_code_is_legacy(personal_code_hash) as leg
  from public.tim_google_users where email='stu@x.invalid'`);
check("legacy set stores legacy (pre-#43 client path)", r.leg===true, r);
await q(`select public.tim_validate_student_code('stu@x.invalid','DummyPersonal3')`);
r = await one(`select personal_code_hash like 'tim2:%' as up from public.tim_google_users where email='stu@x.invalid'`);
check("legacy-set code upgrades on next verify", r.up===true, r);

// doctor change overload + duplicate + weak
r = await one(`select public.tim_doctor_change_own_code('Dr B','DummyDrAcct1','','DummyDrPers1')->>'error' as e`);
check("doctor change duplicate vs tim2 personal refused", r.e==='duplicate_code', r);
r = await one(`select public.tim_doctor_change_own_code('Dr B','DummyDrAcct1','','DummyDrAcct2')->>'ok' as ok`);
check("doctor change plaintext ok", r.ok==='true', r);
r = await one(`select code_hash like 'tim2:%' as up, public.tim_doctor_login('DummyDrAcct1') as old
  from public.tim_doctor_accounts where name='Dr B'`);
check("doctor new code tim2, old refused", r.up && r.old===null, r);

// doctor set personal overload via job session
await db.exec(`insert into public.tim_doctor_sessions values
  (public.tim_hash_code('dummy-job-token'),'dr@x.invalid','9001','Dr A','[]'::jsonb,'prac',now()+interval '1 hour')`);
r = await one(`select public.tim_doctor_set_personal_code('9001','dummy-job-token','DummyDrPers1','','DummyDrPers2')->>'ok' as ok`);
check("doctor set personal plaintext ok", r.ok==='true', r);
r = await one(`select public.tim_doctor_validate_personal_code('DummyDrPers2')->>'ok' as nw,
  public.tim_doctor_validate_personal_code('DummyDrPers1')->>'ok' as old`);
check("doctor personal new works old refused", r.nw==='true' && r.old==='false', r);

// admin set doctor + admin reset overloads
r = await one(`select public.tim_admin_set_doctor('bogus-a2','Dr C','[]'::jsonb,'prac','DummyDrC123',true)->>'error' as e`);
check("admin set doctor bogus actor refused", r.e==='forbidden', r);
r = await one(`select public.tim_admin_set_doctor('DummySuper1','Dr C','[]'::jsonb,'prac','password123',true)->>'error' as e`);
check("admin set doctor weak refused", r.e==='weak_or_bad_hash', r);
r = await one(`select public.tim_admin_set_doctor('DummySuper1','Dr C','[]'::jsonb,'prac','DummyDrAcct2',true)->>'error' as e`);
check("admin set doctor duplicate refused", r.e==='duplicate_code', r);
r = await one(`select public.tim_admin_set_doctor('DummySuper1','Dr C','[]'::jsonb,'prac','DummyDrC123',true)->>'ok' as ok`);
check("admin set doctor ok", r.ok==='true', r);
r = await one(`select code_hash like 'tim2:%' as up from public.tim_doctor_accounts where name='Dr C'`);
check("admin-set doctor code tim2", r.up===true, r);
r = await one(`select public.tim_admin_reset_personal_code('DummySuper1','stu@x.invalid','','DummyPersonal9')->>'ok' as ok`);
check("admin reset overload ok", r.ok==='true', r);
r = await one(`select public.tim_validate_student_code('stu@x.invalid','DummyPersonal9') as v`);
check("admin-reset code validates", r.v===true, r);

// SA save overload reset + staff duplicate
r = await one(`select public.tim_sa_save_student23('DummySuper1','stu@x.invalid','{}'::jsonb,null,'DummyDrPers2')->>'error' as e`);
check("SA reset duplicate vs staff tim2 refused", r.e==='code_taken', r);
r = await one(`select public.tim_sa_save_student23('DummySuper1','stu@x.invalid','{}'::jsonb,null,'DummyPersonal10')->>'ok' as ok`);
check("SA save reset plaintext ok", r.ok==='true', r);
r = await one(`select personal_code_hash like 'tim2:%' as up,
  public.tim_validate_student_code('stu@x.invalid','DummyPersonal10') as v
  from public.tim_google_users where email='stu@x.invalid'`);
check("SA-reset code tim2 + validates", r.up && r.v, r);

// weak hash both formats + bogus stored formats
r = await one(`select public.tim_fix23_weak_hash23(public.tim_hash_code('password123')) as a,
  public.tim_fix23_weak_hash23(public.tim_code_hash_new('password123')) as b,
  public.tim_fix23_weak_hash23(public.tim_code_hash_new('DummyStrong99')) as c,
  public.tim_fix23_weak_hash23('bogus') as d,
  public.tim_code_verify('DummyStrong99','tim2:not-a-hash') as e,
  public.tim_code_verify('DummyStrong99','') as f`);
check("weak both formats; bogus stored refuses",
  r.a && r.b && !r.c && r.d && !r.e && !r.f, r);

// delete lecture with tim2 admin code; bogus refused
await db.exec(`insert into public.tim_lecture_files (id,subject,title,doctor_name)
  values ('11111111-1111-1111-1111-111111111111','Pathology','L1','Dr B')`);
r = await one(`select public.tim_delete_lecture_file('bogus-a2','11111111-1111-1111-1111-111111111111')->>'ok' as ok`);
check("delete lecture bogus refused", r.ok==='false', r);
r = await one(`select public.tim_delete_lecture_file('DummyAdmin1','11111111-1111-1111-1111-111111111111')->>'ok' as ok`);
check("delete lecture tim2 admin ok", r.ok==='true', r);

// smoke: extracted legacy bodies parse + refuse bogus (missing-table
// errors from unstubbed siblings are acceptable, hash errors are not)
for (const [n, call] of [
  ["roster_for_doctor", "select public.tim_get_roster_for_doctor('bogus-a2') as v"],
  ["list_doctor_cards", "select public.tim_list_doctor_cards('bogus-a2') as v"],
  ["roster_overrides", "select public.tim_get_roster_overrides('bogus-a2') as v"],
  ["publish_schedule", "select public.tim_publish_schedule('bogus-a2','{}'::jsonb,'') as v"],
  ["publish_schedule_scope", "select public.tim_publish_schedule_scope('bogus-a2','all','{}'::jsonb,'') as v"],
  ["mark_job_verified", "select public.tim_google_mark_job_verified('bogus-a2','dr@x.invalid') as v"],
]) {
  try {
    const rr = await one(call);
    check("smoke " + n + " bogus refused", JSON.stringify(rr) === "{\"v\":[]}" || JSON.stringify(rr).includes("false") || JSON.stringify(rr).includes("not") || rr.v === null, rr);
  } catch (e) {
    check("smoke " + n + " no hash/syntax error", !/tim_code_verify|syntax/i.test(e.message), e.message);
  }
}
console.log(`\nbundle-a2-pglite: ${pass}/${pass+fail} (simulation, pgcrypto stubbed)`);
process.exit(fail ? 1 : 0);
