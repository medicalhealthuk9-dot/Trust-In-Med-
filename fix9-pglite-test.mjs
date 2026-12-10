// Fix 9 pglite check: run tim_exam_dates.sql against a real
// Postgres (pglite) with a minimal stub schema, then probe the new
// behaviour. Needs @electric-sql/pglite once (already in
// /tmp/pgcheck/node_modules); run from there:
//   cd /tmp/pgcheck && node /home/hatch/workspace/tim-rebuild/fix8/repo/fix9-pglite-test.mjs
// Exit 0 = all green. Set FIX9_REPO to test another checkout.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const REPO = process.env.FIX9_REPO || "/home/hatch/workspace/tim-rebuild/fix8/repo";
const sql = fs.readFileSync(REPO + "/tim_exam_dates.sql", "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}

const db = new PGlite();
// Supabase roles the GRANTs need (pglite has no anon/authenticated).
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$`);
// Minimal stub the file needs: tim_validate_code (from tim_access_codes.sql).
await db.query(`create or replace function public.tim_validate_code(p_code text) returns text language sql as $$ select case when p_code='SA-CODE' then 'Super Admin' when p_code='ADMIN-CODE' then 'Admin' when p_code='DOC-CODE' then 'Doctor' when p_code='STU-CODE' then 'Student' else null end $$`);

// ---- run the Fix 9 file ----------------------------------------------
let runError = null;
try { await db.exec(sql); } catch (e) { runError = e; }
check("tim_exam_dates.sql runs clean in pglite", runError === null, runError ? String(runError.message).slice(0, 300) : "");
if (runError) { console.log("\nPASS " + pass + "  FAIL " + fail); process.exit(1); }

// ---- list: public, empty at first -------------------------------------
{
  const r = await db.query(`select public.tim_list_exam_dates() as v`);
  check("list returns an empty array before any publish", Array.isArray(r.rows[0].v) && r.rows[0].v.length === 0, JSON.stringify(r.rows[0].v));
}

// ---- publish: role gate ------------------------------------------------
{
  const bad = await db.query(`select public.tim_publish_exam_date('WRONG', 'اختبار', '2026-12-20', null, null) as v`);
  check("publish with a wrong code is refused", bad.rows[0].v && bad.rows[0].v.ok === false);
  const doc = await db.query(`select public.tim_publish_exam_date('DOC-CODE', 'اختبار', '2026-12-20', null, null) as v`);
  check("publish with a Doctor code is refused (Admin/SA only)", doc.rows[0].v && doc.rows[0].v.ok === false);
  const stu = await db.query(`select public.tim_publish_exam_date('STU-CODE', 'اختبار', '2026-12-20', null, null) as v`);
  check("publish with a Student code is refused", stu.rows[0].v && stu.rows[0].v.ok === false);
  const noTitle = await db.query(`select public.tim_publish_exam_date('ADMIN-CODE', '   ', '2026-12-20', null, null) as v`);
  check("publish with an empty title is refused", noTitle.rows[0].v && noTitle.rows[0].v.ok === false);
  const noDate = await db.query(`select public.tim_publish_exam_date('ADMIN-CODE', 'اختبار', null, null, null) as v`);
  check("publish with no date is refused", noDate.rows[0].v && noDate.rows[0].v.ok === false);
}

// ---- publish: happy path + list ordering -------------------------------
let idMid = null, idFar = null;
{
  const a = await db.query(`select public.tim_publish_exam_date('ADMIN-CODE', 'اختبار منتصف الفصل', '2026-12-20', 'Pathology', 'يشمل المحاضرات 1-6') as v`);
  check("Admin publish returns ok + id", a.rows[0].v && a.rows[0].v.ok === true && !!a.rows[0].v.id, JSON.stringify(a.rows[0].v));
  idMid = a.rows[0].v.id;
  const b = await db.query(`select public.tim_publish_exam_date('SA-CODE', 'الاختبار النهائي', '2027-01-15', null, null) as v`);
  check("Super Admin publish returns ok + id", b.rows[0].v && b.rows[0].v.ok === true && !!b.rows[0].v.id);
  idFar = b.rows[0].v.id;
  const r = await db.query(`select public.tim_list_exam_dates() as v`);
  const rows = r.rows[0].v;
  check("list returns both dates", Array.isArray(rows) && rows.length === 2, JSON.stringify(rows));
  check("list is soonest-first", rows[0].exam_date === "2026-12-20" && rows[1].exam_date === "2027-01-15", JSON.stringify(rows.map(x => x.exam_date)));
  check("row carries title + subject + notes + created_by_role", rows[0].title === "اختبار منتصف الفصل" && rows[0].subject === "Pathology" && rows[0].notes === "يشمل المحاضرات 1-6" && rows[0].created_by_role === "Admin");
  check("null subject/notes stay null (not empty strings)", rows[1].subject === null && rows[1].notes === null);
}

// ---- delete: role gate + happy path ------------------------------------
{
  const bad = await db.query(`select public.tim_delete_exam_date('WRONG', $1::uuid) as v`, [idMid]);
  check("delete with a wrong code is refused", bad.rows[0].v && bad.rows[0].v.ok === false);
  const doc = await db.query(`select public.tim_delete_exam_date('DOC-CODE', $1::uuid) as v`, [idMid]);
  check("delete with a Doctor code is refused", doc.rows[0].v && doc.rows[0].v.ok === false);
  const ok = await db.query(`select public.tim_delete_exam_date('ADMIN-CODE', $1::uuid) as v`, [idMid]);
  check("Admin delete returns ok", ok.rows[0].v && ok.rows[0].v.ok === true);
  const r = await db.query(`select public.tim_list_exam_dates() as v`);
  check("deleted date is gone from the list (verified by re-read)", Array.isArray(r.rows[0].v) && r.rows[0].v.length === 1 && r.rows[0].v[0].id === idFar);
  const noId = await db.query(`select public.tim_delete_exam_date('ADMIN-CODE', null) as v`);
  check("delete with no id is refused", noId.rows[0].v && noId.rows[0].v.ok === false);
}

// ---- idempotency: run the file a second time ---------------------------
{
  let err2 = null;
  try { await db.exec(sql); } catch (e) { err2 = e; }
  check("file is idempotent (second run clean)", err2 === null, err2 ? String(err2.message).slice(0, 200) : "");
  const r = await db.query(`select public.tim_list_exam_dates() as v`);
  check("the surviving date is still there after the second run", Array.isArray(r.rows[0].v) && r.rows[0].v.length === 1);
}

await db.close();
console.log("\n========================================");
console.log("PASS " + pass + "  FAIL " + fail);
if (fail) { console.log("Failures:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("FIX 9 PGLITE: ALL GREEN");
