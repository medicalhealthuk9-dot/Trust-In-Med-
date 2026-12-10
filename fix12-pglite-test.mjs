// Fix 12 pglite check: run tim_fix12.sql against a real Postgres
// (pglite) with a minimal stub schema, then probe the new behaviour.
// Needs @electric-sql/pglite once (already in /tmp/pgcheck/
// node_modules); run from there (copied there, like the Fix 9 test):
//   cp /home/hatch/workspace/tim-rebuild/fix10/repo/fix12-pglite-test.mjs /tmp/pgcheck/
//   cd /tmp/pgcheck && node fix12-pglite-test.mjs
// Exit 0 = all green. Set FIX12_REPO to test another checkout.
// NOTE: this file touches ONLY tim_fix12.sql + stubs defined here —
// it never reads index.html or any other repo file.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const REPO = process.env.FIX12_REPO || "/home/hatch/workspace/tim-rebuild/fix10/repo";
const sql = fs.readFileSync(REPO + "/tim_fix12.sql", "utf8");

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
create table public.tim_google_users (
  email text, role text, subject text, name text, active boolean,
  job_number text, doctor_type text, prac_group text, theo_groups text,
  linked_student_id text, personal_code_hash text);
create table public.tim_doctor_accounts (
  name text, subjects jsonb, division text, code_hash text, active boolean);
create table public.tim_students (
  reg_id text primary key, name text, group_name text, theo_group text,
  prac_group text, batch text, gender text);
create table public.tim_student_results (
  reg_id text, exam_name text, subject text, result text, score numeric,
  uploaded_at timestamptz default now());
create or replace function public.tim_validate_student_code(p_email text, p_code text)
returns boolean language plpgsql security definer set search_path = public as $$
declare stored text;
begin
  select g.personal_code_hash into stored from public.tim_google_users g where lower(g.email) = lower(btrim(p_email));
  if stored is null then return false; end if;
  return stored = public.tim_hash_code(btrim(p_code));
end; $$;
`);

// ---- seed -------------------------------------------------------------
await db.exec(`
insert into public.tim_students values
  ('27120001', 'أحمد محمد', '17', 'Group B', '17', 'Batch 11', 'ذكر'),
  ('27120002', 'سارة علي', '03', 'Group A', '3', 'Batch 11', 'أنثى'),
  ('27120003', 'خالد حسن', '05', 'Group B', '5', 'Batch 11', 'ذكر');
insert into public.tim_google_users (email, role, name, active, linked_student_id, personal_code_hash) values
  ('stu1@test', 'Student', 'أحمد محمد', true, '27120001', 'h:STU-PERSONAL'),
  ('stu2@test', 'Student', 'سارة علي', true, '27120002', 'h:STU-PERSONAL'),
  ('stu3@test', 'Student', 'خالد حسن', true, '27120003', 'h:STU-PERSONAL');
insert into public.tim_google_users (email, role, subject, name, active, doctor_type, prac_group, theo_groups) values
  ('drk@test', 'Doctor', 'Pathology', 'د. خلدون', true, 'prac', '17', null),
  ('drm@test', 'Doctor', 'Microbiology', 'د. منى', true, 'theo', null, 'A');
insert into public.tim_doctor_accounts values
  ('د. خلدون', '["Pathology"]'::jsonb, 'prac', 'h:DOC-PRIVATE', true),
  ('د. منى', '["Microbiology"]'::jsonb, 'theo', 'h:DOC2-PRIVATE', true);
insert into public.tim_student_results values
  ('27120001', 'اختبار 1', 'Pathology', 'ممتاز', 92, now()),
  ('27120001', 'اختبار 1', 'Microbiology', 'جيد جدا', 84, now()),
  ('27120002', 'اختبار 1', 'Pathology', 'جيد', 76, now()),
  ('27120001', 'اختبار 2', 'Pathology', 'ممتاز', 95, now());
`);

// ---- run the Fix 12 file ----------------------------------------------
let runError = null;
try { await db.exec(sql); } catch (e) { runError = e; }
check("tim_fix12.sql runs clean in pglite", runError === null, runError ? String(runError.message).slice(0, 400) : "");
if (runError) { console.log("\nPASS " + pass + "  FAIL " + fail); process.exit(1); }

// ---- tables: RLS on, no policies ---------------------------------------
{
  const r = await db.query(`select tablename from pg_tables where schemaname='public' and tablename in ('tim_quizzes','tim_quiz_attempts','tim_messages') order by 1`);
  check("three Fix 12 tables exist", r.rows.length === 3, JSON.stringify(r.rows));
  const r2 = await db.query(`select count(*)::int as n from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname in ('tim_quizzes','tim_quiz_attempts','tim_messages') and c.relrowsecurity`);
  check("RLS enabled on all three tables", r2.rows[0].n === 3, JSON.stringify(r2.rows[0]));
  const r3 = await db.query(`select count(*)::int as n from pg_policy p join pg_class c on c.oid = p.polrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname='public' and c.relname in ('tim_quizzes','tim_quiz_attempts','tim_messages')`);
  check("no direct policies (RPC-only access)", r3.rows[0].n === 0, JSON.stringify(r3.rows[0]));
  const r4 = await db.query(`select count(*)::int as n from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and (p.proname like 'tim\_fix12\_%' or p.proname in ('tim_publish_quiz','tim_list_quizzes','tim_submit_quiz','tim_my_quiz_scores','tim_delete_quiz','tim_list_created_quizzes','tim_list_my_contacts','tim_send_message','tim_list_my_messages','tim_admin_results_summary'))`);
  check("all 14 Fix 12 functions exist", r4.rows[0].n >= 14, JSON.stringify(r4.rows[0]));
}

// ---- student proof ------------------------------------------------------
{
  const r = await db.query(`select public.tim_fix12_student_proof('27120001','STU-PERSONAL') as a, public.tim_fix12_student_proof('27120001','WRONG') as b, public.tim_fix12_student_proof('27120001',null) as c`);
  check("student proof: right code true, wrong/null false", r.rows[0].a === true && r.rows[0].b === false && r.rows[0].c === false, JSON.stringify(r.rows[0]));
}

// ---- quiz publish: roles -------------------------------------------------
const QUIZ_PRAC17 = { title: "كويز باثو 1", subject: "Pathology", lecture_title: "المحاضرة 1", scope_kind: "prac", scope_value: "17",
  questions: [{ q: "ما هو؟", choices: ["أ", "ب", "ج", "د"], answer: 1, explain: "لأن ب." }, { q: "س2؟", choices: ["1", "2", "3", "4"], answer: 0, explain: "" }] };
const QUIZ_THEO_A = { title: "كويز مايكرو", subject: "Microbiology", lecture_title: "", scope_kind: "theo", scope_value: "A",
  questions: [{ q: "س؟", choices: ["أ", "ب", "ج", "د"], answer: 2, explain: "" }] };
let q1 = null, q2 = null;
{
  const r = await db.query(`select public.tim_publish_quiz('ADMIN-CODE', $1::jsonb) as v`, [JSON.stringify(QUIZ_PRAC17)]);
  check("Admin publishes prac-17 quiz", r.rows[0].v.ok === true, JSON.stringify(r.rows[0].v));
  q1 = r.rows[0].v.id;
  const r2 = await db.query(`select public.tim_publish_quiz('ADMIN-CODE', $1::jsonb) as v`, [JSON.stringify(QUIZ_THEO_A)]);
  check("Admin publishes theo-A quiz", r2.rows[0].v.ok === true, JSON.stringify(r2.rows[0].v));
  q2 = r2.rows[0].v.id;
  const bad = await db.query(`select public.tim_publish_quiz('ADMIN-CODE', $1::jsonb) as v`, [JSON.stringify({ title: "", subject: "X", scope_kind: "prac", scope_value: "17", questions: [{ q: "q", choices: ["a", "b", "c", "d"], answer: 0 }] })]);
  check("empty title refused (title_required)", bad.rows[0].v.ok === false && bad.rows[0].v.error === "title_required", JSON.stringify(bad.rows[0].v));
  const bad2 = await db.query(`select public.tim_publish_quiz('ADMIN-CODE', $1::jsonb) as v`, [JSON.stringify({ title: "t", subject: "X", scope_kind: "prac", scope_value: "17", questions: [{ q: "q", choices: ["a", "b", "c"], answer: 0 }] })]);
  check("3 choices refused (choices_4_required)", bad2.rows[0].v.ok === false && bad2.rows[0].v.error === "choices_4_required", JSON.stringify(bad2.rows[0].v));
  const shared = await db.query(`select public.tim_publish_quiz('DOC-CODE', $1::jsonb) as v`, [JSON.stringify(QUIZ_PRAC17)]);
  check("shared Doctor code cannot publish (doctor_private_code_required)", shared.rows[0].v.ok === false && shared.rows[0].v.error === "doctor_private_code_required", JSON.stringify(shared.rows[0].v));
  const docOk = await db.query(`select public.tim_publish_quiz('DOC-PRIVATE', $1::jsonb) as v`, [JSON.stringify(QUIZ_PRAC17)]);
  check("doctor private code publishes own subject + own group", docOk.rows[0].v.ok === true, JSON.stringify(docOk.rows[0].v));
  const docWrongSubj = await db.query(`select public.tim_publish_quiz('DOC-PRIVATE', $1::jsonb) as v`, [JSON.stringify({ ...QUIZ_PRAC17, subject: "Microbiology" })]);
  check("doctor cannot publish another subject", docWrongSubj.rows[0].v.ok === false && docWrongSubj.rows[0].v.error === "doctor_subject_not_allowed", JSON.stringify(docWrongSubj.rows[0].v));
  const docWrongGrp = await db.query(`select public.tim_publish_quiz('DOC-PRIVATE', $1::jsonb) as v`, [JSON.stringify({ ...QUIZ_PRAC17, scope_value: "5" })]);
  check("doctor cannot publish to a group he does not teach", docWrongGrp.rows[0].v.ok === false && docWrongGrp.rows[0].v.error === "scope_not_assigned", JSON.stringify(docWrongGrp.rows[0].v));
  const docAll = await db.query(`select public.tim_publish_quiz('DOC-PRIVATE', $1::jsonb) as v`, [JSON.stringify({ ...QUIZ_PRAC17, scope_kind: "all", scope_value: "" })]);
  check("doctor cannot publish batch-wide", docAll.rows[0].v.ok === false && docAll.rows[0].v.error === "scope_not_assigned", JSON.stringify(docAll.rows[0].v));
}

// ---- quiz list: scope + answers stripped ----------------------------------
{
  const r = await db.query(`select public.tim_list_quizzes('27120001','STU-PERSONAL') as v`);
  const list = r.rows[0].v;
  check("prac-17 boy lists his quizzes (2: prac17 x2 — admin + doctor)", Array.isArray(list) && list.length === 2, JSON.stringify(list && list.length));
  const stripped = Array.isArray(list) && list.every(q => (q.questions || []).every(qq => qq.answer === undefined && qq.explain === undefined && Array.isArray(qq.choices) && qq.choices.length === 4));
  check("answers + explanations stripped from list", stripped === true);
  const r2 = await db.query(`select public.tim_list_quizzes('27120002','STU-PERSONAL') as v`);
  const list2 = r2.rows[0].v;
  check("theo-A girl lists only the theo-A quiz", Array.isArray(list2) && list2.length === 1 && list2[0].id === q2, JSON.stringify(list2 && list2.map(x => x.id)));
  const r3 = await db.query(`select public.tim_list_quizzes('27120003','STU-PERSONAL') as v`);
  check("prac-5 boy lists nothing", Array.isArray(r3.rows[0].v) && r3.rows[0].v.length === 0, JSON.stringify(r3.rows[0].v));
  const r4 = await db.query(`select public.tim_list_quizzes('27120001','WRONG') as v`);
  check("no proof → auth_required, no rows", r4.rows[0].v.ok === false && r4.rows[0].v.error === "auth_required", JSON.stringify(r4.rows[0].v));
}

// ---- quiz submit: server-side grading + attempts ---------------------------
{
  const r = await db.query(`select public.tim_submit_quiz('27120001','STU-PERSONAL', $1::uuid, '[1,0]'::jsonb) as v`, [q1]);
  check("all-correct submit scores 2/2 with feedback", r.rows[0].v.ok === true && r.rows[0].v.score === 2 && r.rows[0].v.total === 2 && r.rows[0].v.feedback[0].correct === true && r.rows[0].v.feedback[0].explain === "لأن ب.", JSON.stringify(r.rows[0].v));
  const r2 = await db.query(`select public.tim_submit_quiz('27120001','STU-PERSONAL', $1::uuid, '[0,0]'::jsonb) as v`, [q1]);
  check("one-wrong submit scores 1/2", r2.rows[0].v.ok === true && r2.rows[0].v.score === 1, JSON.stringify(r2.rows[0].v));
  const r3 = await db.query(`select public.tim_my_quiz_scores('27120001','STU-PERSONAL') as v`);
  check("best score kept (2/2 over 2 attempts)", Array.isArray(r3.rows[0].v) && r3.rows[0].v.length === 1 && r3.rows[0].v[0].best === 2 && r3.rows[0].v[0].attempts === 2, JSON.stringify(r3.rows[0].v));
  const r4 = await db.query(`select public.tim_submit_quiz('27120002','STU-PERSONAL', $1::uuid, '[1,1]'::jsonb) as v`, [q1]);
  check("out-of-scope student cannot submit (quiz_not_in_scope)", r4.rows[0].v.ok === false && r4.rows[0].v.error === "quiz_not_in_scope", JSON.stringify(r4.rows[0].v));
  const r5 = await db.query(`select public.tim_my_quiz_scores('27120002','STU-PERSONAL') as v`);
  check("other student sees none of my scores", Array.isArray(r5.rows[0].v) && r5.rows[0].v.length === 0, JSON.stringify(r5.rows[0].v));
}

// ---- quiz delete ------------------------------------------------------------
{
  const mine = await db.query(`select public.tim_list_created_quizzes('DOC-PRIVATE') as v`);
  check("doctor lists only his own created quizzes", Array.isArray(mine.rows[0].v) && mine.rows[0].v.length === 1, JSON.stringify(mine.rows[0].v && mine.rows[0].v.length));
  const all = await db.query(`select public.tim_list_created_quizzes('ADMIN-CODE') as v`);
  check("Admin lists all created quizzes", Array.isArray(all.rows[0].v) && all.rows[0].v.length === 3, JSON.stringify(all.rows[0].v && all.rows[0].v.length));
  const delOther = await db.query(`select public.tim_delete_quiz('DOC2-PRIVATE', $1::uuid) as v`, [q1]);
  check("another doctor cannot delete my quiz", delOther.rows[0].v.ok === false && delOther.rows[0].v.error === "forbidden", JSON.stringify(delOther.rows[0].v));
  const delMine = await db.query(`select public.tim_delete_quiz('ADMIN-CODE', $1::uuid) as v`, [q1]);
  check("Admin deletes a quiz (attempts cascade)", delMine.rows[0].v.ok === true, JSON.stringify(delMine.rows[0].v));
  const gone = await db.query(`select count(*)::int as n from public.tim_quiz_attempts where quiz_id = $1::uuid`, [q1]);
  check("attempts of the deleted quiz are gone", gone.rows[0].n === 0, JSON.stringify(gone.rows[0]));
}

// ---- contacts + messaging: scope enforcement ---------------------------------
{
  const c1 = await db.query(`select public.tim_list_my_contacts('27120001','STU-PERSONAL') as v`);
  const names1 = (c1.rows[0].v || []).map(x => x.kind + ":" + x.name);
  check("boy-17 contacts: his prac doctor + Rep only", names1.includes("doctor:د. خلدون") && names1.includes("rep:المندوب") && !names1.includes("doctor:د. منى"), JSON.stringify(names1));
  const c2 = await db.query(`select public.tim_list_my_contacts('27120002','STU-PERSONAL') as v`);
  const names2 = (c2.rows[0].v || []).map(x => x.kind + ":" + x.name);
  check("girl-A contacts: her theo doctor + Rep only", names2.includes("doctor:د. منى") && names2.includes("rep:المندوب") && !names2.includes("doctor:د. خلدون"), JSON.stringify(names2));

  const m1 = await db.query(`select public.tim_send_message('student','27120001','STU-PERSONAL','doctor','د. خلدون','Pathology','سؤال عن المحاضرة') as v`);
  check("student → own-group doctor sends", m1.rows[0].v.ok === true, JSON.stringify(m1.rows[0].v));
  const m2 = await db.query(`select public.tim_send_message('student','27120001','STU-PERSONAL','doctor','د. منى','Microbiology','سؤال') as v`);
  check("student → other group's doctor refused (recipient_not_in_scope)", m2.rows[0].v.ok === false && m2.rows[0].v.error === "recipient_not_in_scope", JSON.stringify(m2.rows[0].v));
  const m3 = await db.query(`select public.tim_send_message('student','27120001','STU-PERSONAL','student','27120002','','مرحبا') as v`);
  check("student → student forbidden", m3.rows[0].v.ok === false && m3.rows[0].v.error === "student_to_student_forbidden", JSON.stringify(m3.rows[0].v));
  const m4 = await db.query(`select public.tim_send_message('student','27120001','STU-PERSONAL','rep','rep','موعد','أريد موعدا') as v`);
  check("student → Rep sends", m4.rows[0].v.ok === true, JSON.stringify(m4.rows[0].v));
  const m5 = await db.query(`select public.tim_send_message('student','27120001','WRONG','rep','rep','','x') as v`);
  check("no proof → auth_required", m5.rows[0].v.ok === false && m5.rows[0].v.error === "auth_required", JSON.stringify(m5.rows[0].v));
  const m6 = await db.query(`select public.tim_send_message('doctor','د. خلدون','DOC-CODE','student','27120001','Pathology','رد') as v`);
  check("doctor with shared code cannot reply (doctor_private_code_required)", m6.rows[0].v.ok === false && m6.rows[0].v.error === "doctor_private_code_required", JSON.stringify(m6.rows[0].v));
  const m7 = await db.query(`select public.tim_send_message('doctor','د. خلدون','DOC-PRIVATE','student','27120001','Pathology','رد على سؤالك') as v`);
  check("doctor with private code replies to in-scope student", m7.rows[0].v.ok === true, JSON.stringify(m7.rows[0].v));
  const m8 = await db.query(`select public.tim_send_message('doctor','د. خلدون','DOC-PRIVATE','student','27120002','Pathology','رد') as v`);
  check("doctor cannot message a student outside his scope", m8.rows[0].v.ok === false && m8.rows[0].v.error === "recipient_not_in_scope", JSON.stringify(m8.rows[0].v));
  const m9 = await db.query(`select public.tim_send_message('rep','rep','ADMIN-CODE','student','27120002','','رد المندوب') as v`);
  check("Rep (Admin code) replies to a student", m9.rows[0].v.ok === true, JSON.stringify(m9.rows[0].v));
  const longBody = "x".repeat(2001);
  const m10 = await db.query(`select public.tim_send_message('student','27120001','STU-PERSONAL','rep','rep','', $1) as v`, [longBody]);
  check("body over 2000 chars refused", m10.rows[0].v.ok === false && m10.rows[0].v.error === "body_required", JSON.stringify(m10.rows[0].v));

  const l1 = await db.query(`select public.tim_list_my_messages('student','27120001','STU-PERSONAL','27120001') as v`);
  check("student-1 lists his own threads (3: to doctor, to rep, doctor reply)", Array.isArray(l1.rows[0].v) && l1.rows[0].v.length === 3, JSON.stringify(l1.rows[0].v && l1.rows[0].v.length));
  const l2 = await db.query(`select public.tim_list_my_messages('student','27120002','STU-PERSONAL','27120002') as v`);
  check("student-2 sees only her own threads (1: rep reply)", Array.isArray(l2.rows[0].v) && l2.rows[0].v.length === 1 && l2.rows[0].v[0].sender_kind === "rep", JSON.stringify(l2.rows[0].v && l2.rows[0].v.length));
  const l3 = await db.query(`select public.tim_list_my_messages('doctor','د. خلدون','DOC-PRIVATE','') as v`);
  check("doctor lists only his own threads (2)", Array.isArray(l3.rows[0].v) && l3.rows[0].v.length === 2, JSON.stringify(l3.rows[0].v && l3.rows[0].v.length));
  const l4 = await db.query(`select public.tim_list_my_messages('doctor','د. منى','DOC2-PRIVATE','') as v`);
  check("other doctor sees none of these threads", Array.isArray(l4.rows[0].v) && l4.rows[0].v.length === 0, JSON.stringify(l4.rows[0].v));
  const l5 = await db.query(`select public.tim_list_my_messages('rep','rep','ADMIN-CODE','') as v`);
  check("Rep lists rep-addressed threads only (2: stu1→rep, rep→stu2)", Array.isArray(l5.rows[0].v) && l5.rows[0].v.length === 2, JSON.stringify(l5.rows[0].v && l5.rows[0].v.length));
  const l6 = await db.query(`select public.tim_list_my_messages('rep','rep','ADMIN-CODE','') as v`);
  const hasPrivate = (l6.rows[0].v || []).some(m => m.sender_kind === "doctor" || m.recipient_kind === "doctor");
  check("Rep/Admin inbox never contains private doctor↔student threads", hasPrivate === false);
  const l7 = await db.query(`select public.tim_list_my_messages('doctor','د. خلدون','DOC-CODE','') as v`);
  check("doctor with shared code reads nothing", l7.rows[0].v.ok === false && l7.rows[0].v.error === "doctor_private_code_required", JSON.stringify(l7.rows[0].v));
  const read = await db.query(`select count(*)::int as n from public.tim_messages where recipient_kind='student' and recipient_ref='27120001' and read_at is not null`);
  check("listing marks the recipient's messages read", read.rows[0].n >= 1, JSON.stringify(read.rows[0]));
}

// ---- admin results summary: aggregates only ---------------------------------
{
  const r = await db.query(`select public.tim_admin_results_summary('ADMIN-CODE') as v`);
  const rows = r.rows[0].v;
  const okShape = Array.isArray(rows) && rows.length === 3
    && rows.every(x => x.exam_name && x.subject && typeof x.n === "number" && x.avg_score != null)
    && rows.every(x => x.reg_id === undefined && x.name === undefined);
  check("Admin gets per-exam+subject aggregates, no reg_id/name anywhere", okShape === true, JSON.stringify(rows));
  const ex1path = (rows || []).find(x => x.exam_name === "اختبار 1" && x.subject === "Pathology");
  check("avg is right (92+76)/2 = 84", ex1path && Number(ex1path.avg_score) === 84 && ex1path.n === 2, JSON.stringify(ex1path));
  const r2 = await db.query(`select public.tim_admin_results_summary('DOC-CODE') as v`);
  check("Doctor role cannot read the summary (forbidden)", r2.rows[0].v.ok === false && r2.rows[0].v.error === "forbidden", JSON.stringify(r2.rows[0].v));
  const r3 = await db.query(`select public.tim_admin_results_summary('') as v`);
  check("no code → code_required", r3.rows[0].v.ok === false && r3.rows[0].v.error === "code_required", JSON.stringify(r3.rows[0].v));
}

console.log("\nPASS " + pass + "  FAIL " + fail + (failures.length ? "\nFAILURES:\n- " + failures.join("\n- ") : ""));
process.exit(fail ? 1 : 0);
