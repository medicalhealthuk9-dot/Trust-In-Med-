// Bundle B2 — Rep «اليوم لمجموعتي» today board (2026-12-13). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql = fs.existsSync(path.join(__dirname, "tim_bundle_b2_rep_today.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_b2_rep_today.sql"), "utf8") : "";
function extractFn(name) {
  let i = html.indexOf("function " + name + "(");
  if (i >= 6 && html.slice(i - 6, i) === "async ") i -= 6;
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function loadPure() {
  const ctx = { console };
  vm.createContext(ctx);
  for (const n of ["timB2Decision", "timB2TodayLectures", "timB2ChaseRows", "timB2DayName"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}

test("b2-1 decision: Rep with scope only; scopeless/other roles fail closed", () => {
  const F = loadPure();
  assert.equal(F.timB2Decision({ ok: true, scope: "boys" }, "Representative", "boys").show, true);
  assert.equal(F.timB2Decision({ ok: true, scope: "girls" }, "Representative", "girls").show, true);
  assert.equal(F.timB2Decision(null, "Representative", "").show, false, "scopeless sees nothing");
  assert.equal(F.timB2Decision(null, "Representative", "boys").state, "loading");
  for (const r of ["Super Admin", "Admin", "Doctor", "Student", ""])
    assert.equal(F.timB2Decision({ ok: true }, r, "boys").show, false, r);
  assert.equal(F.timB2Decision({ missing: true }, "Representative", "boys").state, "missing");
  assert.match(F.timB2Decision({ missing: true }, "Representative", "boys").text, /#46/);
  assert.equal(F.timB2Decision({ error: "forbidden" }, "Representative", "boys").state, "refused");
});

test("b2-2 today lectures: prac day match + theo day list, empty slots skipped, other days excluded", () => {
  const F = loadPure();
  const payloads = [
    { scope: "sched-prac-17", payload: { prac: [{ id: 17, name: "Group 17", day: "Sunday",
      lectures: [{ subject: "Pathology", doctor: "Dr A", startTime: "08:00" }, { subject: "", doctor: "" }] }], theo: {} } },
    { scope: "sched-prac-18", payload: { prac: [{ id: 18, name: "Group 18", day: "Monday",
      lectures: [{ subject: "Micro", doctor: "Dr B" }] }], theo: {} } },
    { scope: "sched-theo-B", payload: { prac: [], theo: { B: { Sunday: [{ subject: "Pharma", doctor: "Dr C", startTime: "10:00" }],
      Monday: [{ subject: "Anatomy" }] } } } }
  ];
  const out = F.timB2TodayLectures(payloads, "Sunday");
  assert.equal(out.length, 2);
  assert.ok(out.some(l => l.subject === "Pathology" && /17/.test(l.group)));
  assert.ok(out.some(l => l.subject === "Pharma"));
  assert.equal(F.timB2TodayLectures(payloads, "Friday").length, 0);
  assert.equal(F.timB2TodayLectures(null, "Sunday").length, 0);
  assert.equal(F.timB2TodayLectures([{ payload: null }, {}], "Sunday").length, 0);
  assert.equal(F.timB2DayName(new Date(2026, 11, 13)), "Sunday");
});

test("b2-3 chase rows: <75% only, sorted worst first, honest no-data", () => {
  const F = loadPure();
  const rows = F.timB2ChaseRows([
    { name: "أ", reg_id: "1", prac: 17, held: 8, attended: 4 },
    { name: "ب", reg_id: "2", prac: 17, held: 8, attended: 7 },
    { name: "ج", reg_id: "3", prac: 18, held: 4, attended: 0 },
    { name: "د", reg_id: "4", prac: 18, held: 0, attended: 0 },
    { name: "هـ", reg_id: "5", prac: 18, held: 4, attended: 3 }
  ]);
  assert.deepEqual(rows.map(r => r.reg_id), ["3", "1"]);
  assert.equal(rows[0].pct, 0); assert.equal(rows[1].pct, 50);
  assert.equal(F.timB2ChaseRows(null).length, 0);
  assert.equal(F.timB2ChaseRows([]).length, 0);
});

test("b2-4 card on Rep home, quick actions, scoped labels, honest missing SQL", () => {
  assert.ok(html.includes('id="tim-b2-today"'));
  assert.match(extractFn("renderApp"), /timB2TodayHtml/);
  const card = extractFn("timB2TodayInner");
  for (const s of ["اليوم لمجموعتي", "أقل من 75", "إجراءات سريعة", "attendance-sheets", "announcements", "library"])
    assert.ok(card.includes(s) || html.includes(s), s);
  assert.match(extractFn("timB2Fetch"), /tim_b2_rep_today/);
  assert.match(html, /SQL #46/);
  const block = html.slice(html.indexOf("BUNDLE B2"), html.indexOf("BUNDLE B2 END"));
  assert.ok(block.length > 1000 && !/console\./.test(block));
});

test("b2-5 SQL #46: Rep+scope gate NULL-safe, scoped counts/chase, bogus probes, no other-gender leak", () => {
  assert.ok(sql.length > 1000, "SQL #46 exists");
  assert.match(sql, /tim_b2_rep_today\(p_code text\)/);
  assert.match(sql, /tim_fix23_actor23/);
  assert.match(sql, /coalesce\(v_actor ->> 'kind', ''\) <> 'rep'/);
  assert.match(sql, /rep_scope_required|scope.*boys.*girls/);
  assert.match(sql, /tim_fix23_student_gender_scope/);
  assert.match(sql, /chase/);
  assert.ok(!/_hash/.test(sql.replace(/--.*$/gm, "")));
  assert.match(sql, /bogus/); assert.match(sql, /null/);
  assert.match(sql, /grant execute on function public\.tim_b2_rep_today\(text\) to anon, authenticated/);
});

test("b2-6 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
