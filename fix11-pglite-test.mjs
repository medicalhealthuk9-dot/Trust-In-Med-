// Fix 11 pglite check: run tim_upload_target_required_fix11.sql
// against a real Postgres (pglite) with a minimal stub schema, then
// probe the new behaviour. Needs @electric-sql/pglite once (already
// in /tmp/pgcheck/ node_modules); run from there (copied there,
// like the Fix 12 test):
//   cp /home/hatch/workspace/tim-rebuild/fix11/repo/fix11-pglite-test.mjs /tmp/pgcheck/
//   cd /tmp/pgcheck && node fix11-pglite-test.mjs
// Exit 0 = all green. Set FIX11_REPO to test another checkout.
// NOTE: this file touches ONLY tim_upload_target_required_fix11.sql
// + stubs defined here — it never reads index.html or any other
// repo file, and never touches the live database.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const REPO = process.env.FIX11_REPO || "/home/hatch/workspace/tim-rebuild/fix11/repo";
const sql = fs.readFileSync(REPO + "/tim_upload_target_required_fix11.sql", "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}

const db = new PGlite();
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$`);

// ---- minimal stubs for the prerequisites (already run live) ---------
await db.exec(`
create or replace function public.tim_validate_code(p_code text) returns text language sql as $$
  select case when p_code='SA-CODE' then 'Super Admin' when p_code='ADMIN-CODE' then 'Admin'
    when p_code='DOC-CODE' then 'Doctor' when p_code='STU-CODE' then 'Student' else null end $$;
create or replace function public.tim_hash_code(p_code text) returns text language sql as $$
  select 'h:' || p_code $$;
create or replace function public.tim_fx1_target_key(p text) returns text language sql as $$
  select case
    when p is null or btrim(p) = '' then null
    when lower(btrim(p)) = 'all' then 'ALL'
    when btrim(p) ~ '^Practical Group 0*[0-9]{1,2}$' then (regexp_match(btrim(p), '^Practical Group 0*([0-9]{1,2})$'))[1]
    when btrim(p) ~ '^Group [AB]( .*)?$' then (regexp_match(btrim(p), '^Group ([AB])'))[1]
    when btrim(p) in ('A','B') then btrim(p)
    else null end $$;
create or replace function public.tim_fx1_group_allowed(p_groups jsonb, p_target_key text)
returns boolean language sql immutable as $$
  select case
    when p_target_key is null then true
    when p_target_key = 'ALL' then false
    when p_groups is null or jsonb_typeof(p_groups) <> 'array'
         or jsonb_array_length(p_groups) = 0 then true
    else (p_groups @> to_jsonb(p_target_key))
  end $$;
create table public.tim_google_users (
  email text, role text, subject text, name text, active boolean,
  job_number text, doctor_type text, prac_group text, theo_groups text,
  linked_student_id text, personal_code_hash text);
create table public.tim_doctor_accounts (
  name text, subjects jsonb, division text, code_hash text, active boolean);
create table public.tim_students (
  reg_id text primary key, name text, group_name text, theo_group text,
  prac_group text, batch text, gender text);
create table public.tim_lecture_files (
  id uuid primary key default gen_random_uuid(),
  subject text, title text, doctor_name text, batch text, target_date text, start_time text,
  file_name text, mime_type text, size_bytes int, data_base64 text, uploaded_by_role text,
  division text, target_group text, uploaded_by_name text, uploaded_by_email text,
  uploaded_by_job_number text, created_at timestamptz default now());
create table public.tim_announcements (
  id uuid primary key default gen_random_uuid(), title text, body text, created_by text,
  created_by_role text, created_by_email text, expires_at timestamptz, target_scope text,
  created_at timestamptz default now());
create table public.tim_published_schedule (id text primary key, payload jsonb, updated_at timestamptz default now());
create or replace function public.tim_code_role94(p_code text) returns text language sql as $$
  select case when p_code = 'SESSION-DOCTOR-TOKEN' then 'Doctor' else null end $$;
create or replace function public.tim_my_student_allowed(p_reg_id text, p_code text) returns boolean language sql as $$
  select exists (select 1 from public.tim_google_users g
    where g.linked_student_id = p_reg_id and g.personal_code_hash = public.tim_hash_code(btrim(coalesce(p_code, '')))) $$;
create or replace function public.tim_my_student_scopes(p_reg_id text) returns jsonb language sql as $$
  select jsonb_build_object('ok', true,
    'prac', s.prac_group,
    'theo', case when s.theo_group like '%B%' then 'B' when s.theo_group like '%A%' then 'A' else '' end)
  from public.tim_students s where s.reg_id = p_reg_id $$;
create or replace function public.tim_fx1_resolve_actor(p_code text, p_actor_email text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_role text; v_acct record; v_g record;
begin
  select * into v_acct from public.tim_doctor_accounts a
   where a.active and a.code_hash = public.tim_hash_code(trim(coalesce(p_code, '')));
  if found then
    select * into v_g from public.tim_google_users g where g.role = 'Doctor' and g.name = v_acct.name limit 1;
    return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true, 'bound_name', v_acct.name,
      'bound_subjects', v_acct.subjects, 'bound_division', v_acct.division, 'record_role', 'Doctor',
      'name', v_acct.name, 'email', coalesce(v_g.email, null), 'job_number', coalesce(v_g.job_number, null),
      'prac_groups', case when v_g.prac_group is null or v_g.prac_group = '' then '[]'::jsonb else jsonb_build_array(v_g.prac_group) end,
      'theo_groups', case when v_g.theo_groups is null or v_g.theo_groups = '' then '[]'::jsonb else jsonb_build_array(v_g.theo_groups) end);
  end if;
  v_role := public.tim_validate_code(trim(coalesce(p_code, '')));
  if v_role is not null then
    return jsonb_build_object('ok', true, 'role', v_role, 'bound', false, 'bound_name', null,
      'bound_subjects', '[]'::jsonb, 'bound_division', 'both', 'record_role', v_role,
      'name', null, 'email', null, 'job_number', null, 'prac_groups', '[]'::jsonb, 'theo_groups', '[]'::jsonb);
  end if;
  return jsonb_build_object('ok', false, 'error', 'no-actor');
end; $$;
create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql as $$
  select jsonb_build_object('email', nullif(current_setting('app.jwt_email', true), '')) $$;
`);

// ---- seed -------------------------------------------------------------
await db.exec(`
insert into public.tim_students values
  ('27120001', 'أحمد محمد', '17', 'Group B', '17', 'Batch 11', 'ذكر'),
  ('27120002', 'سارة علي', '03', 'Group A', '3', 'Batch 11', 'أنثى'),
  ('27120003', 'خالد حسن', '05', 'Group B', '5', 'Batch 11', 'ذكر');
insert into public.tim_google_users (email, role, name, active, linked_student_id, personal_code_hash) values
  ('rep@test', 'Representative', 'المندوب', true, null, null),
  ('stu1@test', 'Student', 'أحمد محمد', true, '27120001', 'h:STU-PERSONAL'),
  ('stu2@test', 'Student', 'سارة علي', true, '27120002', 'h:STU-PERSONAL'),
  ('stu3@test', 'Student', 'خالد حسن', true, '27120003', 'h:STU-PERSONAL');
insert into public.tim_google_users (email, role, subject, name, active, doctor_type, prac_group, theo_groups) values
  ('drk@test', 'Doctor', 'Pathology', 'د. خلدون', true, 'prac', '17', null);
insert into public.tim_doctor_accounts values
  ('د. خلدون', '["Pathology"]'::jsonb, 'prac', 'h:DOC-PRIVATE', true);
insert into public.tim_announcements (title, body, created_by, created_by_role, target_scope, created_at, expires_at) values
  ('تعميم عملي 9', 'تفاصيل', 'Super Admin', 'Super Admin', 'prac-9', '2026-12-10 16:53:00+00', now() + interval '7 days'),
  ('تعميم عام', 'تفاصيل', 'Super Admin', 'Super Admin', 'ALL', '2026-12-10 10:00:00+00', now() + interval '7 days');
insert into public.tim_published_schedule values
  ('official', '{"prac": {"17": {}}, "theo": {"A": {}}, "report": {"subjects": []}, "catalogs": {"doctors": []}, "catalogsUpdatedAt": "2026-12-07T00:00:00Z", "reportPublishedAt": "2026-12-07T00:00:00Z"}'::jsonb, '2026-12-07 00:00:00+00');
`);

// ---- run the Fix 11 file ----------------------------------------------
let runError = null;
try { await db.exec(sql); } catch (e) { runError = e; }
check("tim_upload_target_required_fix11.sql runs clean in pglite", runError === null, runError ? String(runError.message).slice(0, 400) : "");
if (runError) { console.log("\nPASS " + pass + "  FAIL " + fail); process.exit(1); }

const q = async (text, params) => (await db.query(text, params || [])).rows;
async function setJwt(email) { await db.query("select set_config('app.jwt_email', $1, false)", [email]); }

// ---- functions exist ----------------------------------------------------
{
  const r = await q(`select count(*)::int as n from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in ('tim_rep_jwt_email','tim_rep_upload_lecture','tim_upload_lecture_file',
    'tim_list_my_lecture_files','tim_get_my_lecture_file','tim_list_announcements','tim_get_published_batch')`);
  check("all seven Fix 11 functions exist", r[0].n === 7, JSON.stringify(r[0]));
  const r2 = await q(`select count(*)::int as n from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname='tim_upload_lecture_file'`);
  check("exactly one tim_upload_lecture_file overload (the 13-arg; 10-arg wrapper untouched)", r2[0].n === 1, JSON.stringify(r2[0]));
}

// ---- L1: Rep upload fails closed on an empty target --------------------
{
  await setJwt("rep@test");
  const empty = await q(`select public.tim_rep_upload_lecture('Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac',null,null) as r`);
  check("L1 (server): Rep upload with an empty target is refused", empty[0].r && empty[0].r.ok === false && empty[0].r.error === "target_group_required", JSON.stringify(empty[0].r));
  const n0 = await q(`select count(*)::int as n from public.tim_lecture_files`);
  check("L1 (server): refused upload wrote no row", n0[0].n === 0, JSON.stringify(n0[0]));
  const five = await q(`select public.tim_rep_upload_lecture('Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 05',null) as r`);
  check("L1 (server): Rep upload to prac-5 lands", five[0].r && five[0].r.ok === true, JSON.stringify(five[0].r));
  const all = await q(`select public.tim_rep_upload_lecture('Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','All',null) as r`);
  check("L1 (server): Rep upload with EXPLICIT 'All' still lands", all[0].r && all[0].r.ok === true, JSON.stringify(all[0].r));
  const rows = await q(`select target_group from public.tim_lecture_files order by created_at`);
  check("L1 (server): stored targets are exactly prac-5 + All", JSON.stringify(rows.map(r => r.target_group)) === '["Practical Group 05","All"]', JSON.stringify(rows));
  await setJwt("stu1@test");
  const wrong = await q(`select public.tim_rep_upload_lecture('Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 05',null) as r`);
  check("L1 (server): a non-Rep Google account cannot upload as Rep", wrong[0].r && wrong[0].r.ok === false, JSON.stringify(wrong[0].r));
}

// ---- L2: 13-arg upload requires a target -------------------------------
{
  const nul = await q(`select public.tim_upload_lecture_file('SA-CODE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac',null,null) as r`);
  check("L2 (server): 13-arg upload with NULL target is refused", nul[0].r && nul[0].r.ok === false && nul[0].r.error === "target_group_required", JSON.stringify(nul[0].r));
  const empty = await q(`select public.tim_upload_lecture_file('SA-CODE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','',null) as r`);
  check("L2 (server): 13-arg upload with an empty target is refused", empty[0].r && empty[0].r.ok === false && empty[0].r.error === "target_group_required", JSON.stringify(empty[0].r));
  const sa = await q(`select public.tim_upload_lecture_file('SA-CODE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 05',null) as r`);
  check("L2 (server): Super Admin upload to prac-5 lands", sa[0].r && sa[0].r.ok === true && sa[0].r.target_group === "Practical Group 05", JSON.stringify(sa[0].r));
  const boundOk = await q(`select public.tim_upload_lecture_file('DOC-PRIVATE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 17',null) as r`);
  check("L2 (server): bound doctor upload to HIS group (17) lands", boundOk[0].r && boundOk[0].r.ok === true, JSON.stringify(boundOk[0].r));
  const boundBad = await q(`select public.tim_upload_lecture_file('DOC-PRIVATE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 03',null) as r`);
  check("L2 (server): bound doctor upload to ANOTHER group (3) refused", boundBad[0].r && boundBad[0].r.ok === false && boundBad[0].r.error === "doctor_group_not_allowed", JSON.stringify(boundBad[0].r));
  const boundAll = await q(`select public.tim_upload_lecture_file('DOC-PRIVATE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','All',null) as r`);
  check("L2 (server): bound doctor upload to 'All' refused", boundAll[0].r && boundAll[0].r.ok === false && boundAll[0].r.error === "doctor_group_not_allowed", JSON.stringify(boundAll[0].r));
  const unbound = await q(`select public.tim_upload_lecture_file('DOC-CODE','Pathology','t','د. خلدون','Batch 11',null,null,'f.pdf','application/pdf','AAAA','prac','Practical Group 05',null) as r`);
  check("L2 (server): unbound doctor code refused while a doctor card exists (doctor_card_required)", unbound[0].r && unbound[0].r.ok === false && unbound[0].r.error === "doctor_card_required", JSON.stringify(unbound[0].r));
}

// ---- L2: readers never serve a target-less row --------------------------
{
  const ins = await q(`insert into public.tim_lecture_files (subject, title, doctor_name, batch, target_group, file_name, mime_type, size_bytes, data_base64, uploaded_by_role, division)
    values ('Pathology','legacy no target','د. خلدون','Batch 11',null,'legacy.pdf','application/pdf',4,'AAAA','Super Admin','prac'),
           ('Pathology','prac-5 file','د. خلدون','Batch 11','Practical Group 05','p5.pdf','application/pdf',4,'AAAA','Super Admin','prac'),
           ('Pathology','all file','د. خلدون','Batch 11','All','all.pdf','application/pdf',4,'AAAA','Super Admin','prac')
    returning id, target_group`);
  const legacyId = ins.find(r => r.target_group === null).id;
  const p5Id = ins.find(r => r.target_group === "Practical Group 05").id;
  const boy = await q(`select public.tim_list_my_lecture_files('27120003','STU-PERSONAL') as r`);
  const boyFiles = boy[0].r;
  check("L2 (server): group-5 boy lists his 5 in-scope rows, never the target-less row", Array.isArray(boyFiles) && boyFiles.length === 5 && boyFiles.every(f => f.target_group !== null && f.target_group !== ""), JSON.stringify(boyFiles.map(f => f.file_name)));
  const girl = await q(`select public.tim_list_my_lecture_files('27120002','STU-PERSONAL') as r`);
  check("L2 (server): group-3 girl lists ALL only (no prac-5, no target-less)", Array.isArray(girl[0].r) && girl[0].r.length === 2 && girl[0].r.every(f => f.target_group === "All"), JSON.stringify(girl[0].r.map(f => f.file_name)));
  const getLegacy = await q(`select public.tim_get_my_lecture_file('27120003','STU-PERSONAL',$1) as r`, [legacyId]);
  check("L2 (server): bytes of a target-less row are 'file not found'", getLegacy[0].r && getLegacy[0].r.ok === false && getLegacy[0].r.error === "file not found", JSON.stringify(getLegacy[0].r));
  const getP5 = await q(`select public.tim_get_my_lecture_file('27120003','STU-PERSONAL',$1) as r`, [p5Id]);
  check("L2 (server): bytes of an in-scope row are served", getP5[0].r && getP5[0].r.ok === true && getP5[0].r.data_base64 === "AAAA", JSON.stringify(getP5[0].r && { ok: getP5[0].r.ok }));
  const getP5Girl = await q(`select public.tim_get_my_lecture_file('27120002','STU-PERSONAL',$1) as r`, [p5Id]);
  check("L2 (server): bytes of an out-of-scope row are 'file not found' (no existence leak)", getP5Girl[0].r && getP5Girl[0].r.ok === false && getP5Girl[0].r.error === "file not found", JSON.stringify(getP5Girl[0].r));
}

// ---- A2: staff list refuses students, accepts job-number doctors -------
{
  const stu = await q(`select public.tim_list_announcements('STU-CODE') as r`);
  check("A2 (server): student code is refused from the staff list", stu[0].r && stu[0].r.ok === false && stu[0].r.error === "student_use_scoped_list", JSON.stringify(stu[0].r));
  const sa = await q(`select public.tim_list_announcements('SA-CODE') as r`);
  check("A2 (server): Super Admin reads the staff list with target_scope", Array.isArray(sa[0].r) && sa[0].r.length === 2 && sa[0].r.every(a => typeof a.target_scope === "string"), JSON.stringify(sa[0].r.map(a => a.target_scope)));
  const doc = await q(`select public.tim_list_announcements('SESSION-DOCTOR-TOKEN') as r`);
  check("A2 (server): job-number doctor session token reads the staff list (Fix 12 patch)", Array.isArray(doc[0].r) && doc[0].r.length === 2, JSON.stringify(doc[0].r));
  const bad = await q(`select public.tim_list_announcements('BAD') as r`);
  check("A2 (server): a bad code is still refused", bad[0].r && bad[0].r.ok === false && bad[0].r.error === "invalid access code", JSON.stringify(bad[0].r));
}

// ---- S3: batch reader returns catalogs + report only --------------------
{
  const sa = await q(`select public.tim_get_published_batch('SA-CODE') as r`);
  const keys = sa[0].r ? Object.keys(sa[0].r).sort() : [];
  check("S3 (server): batch reader returns ONLY catalogs/report keys", JSON.stringify(keys) === '["catalogs","catalogsUpdatedAt","report","reportPublishedAt"]', JSON.stringify(keys));
  check("S3 (server): batch reader carries NO prac/theo keys", sa[0].r && !("prac" in sa[0].r) && !("theo" in sa[0].r) && !("scopes" in sa[0].r));
  await setJwt("stu1@test");
  const jwt = await q(`select public.tim_get_published_batch(null) as r`);
  check("S3 (server): batch reader works for a Google JWT student (no code)", jwt[0].r && "report" in jwt[0].r && "catalogs" in jwt[0].r && !("prac" in jwt[0].r), JSON.stringify(jwt[0].r));
  await setJwt("");
  const anon = await q(`select public.tim_get_published_batch(null) as r`);
  check("S3 (server): batch reader refuses an anonymous caller", anon[0].r && anon[0].r.ok === false && anon[0].r.error === "auth_required", JSON.stringify(anon[0].r));
  const bad = await q(`select public.tim_get_published_batch('BAD') as r`);
  check("S3 (server): batch reader refuses a bad code", bad[0].r && bad[0].r.ok === false && bad[0].r.error === "auth_required", JSON.stringify(bad[0].r));
}

console.log("\nPASS " + pass + "  FAIL " + fail);
if (failures.length) console.log("Failures:\n- " + failures.join("\n- "));
process.exit(fail ? 1 : 0);
