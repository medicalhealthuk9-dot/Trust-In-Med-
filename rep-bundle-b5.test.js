// Bundle B5 — announcement read receipts + publish watchtower (2026-12-13). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql = fs.existsSync(path.join(__dirname, "tim_bundle_b5_receipts_watchtower.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_b5_receipts_watchtower.sql"), "utf8") : "";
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
  for (const n of ["timB5Decision", "timB5ReceiptRows", "timB5FeedRows", "timB5MarkIds"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}

test("b5-1 decision: SA/Admin/Rep-scoped only; doctor/student/scopeless refused", () => {
  const F = loadPure();
  assert.equal(F.timB5Decision(null, "Super Admin", "").show, true);
  assert.equal(F.timB5Decision(null, "Admin", "").show, true);
  assert.equal(F.timB5Decision(null, "Representative", "girls").show, true);
  assert.equal(F.timB5Decision(null, "Representative", "").show, false);
  for (const r of ["Doctor", "Student", ""])
    assert.equal(F.timB5Decision(null, r, "boys").show, false, r);
  assert.equal(F.timB5Decision({ missing: true }, "Admin", "").state, "missing");
  assert.match(F.timB5Decision({ missing: true }, "Admin", "").text, /#49/);
});

test("b5-2 receipt rows: read/eligible pct, unknown eligible honest, readers capped label", () => {
  const F = loadPure();
  const rows = F.timB5ReceiptRows([
    { id: "a", title: "تعميم", target_scope: "theo-B", reads: 120, eligible: 240, readers: [] },
    { id: "b", title: "آخر", target_scope: "ALL", reads: 5, eligible: null, readers: [] },
    { id: "c", title: "ثالث", target_scope: "prac-17", reads: 0, eligible: 0, readers: [] }
  ]);
  assert.equal(rows[0].pct, 50);
  assert.equal(rows[1].pct, null, "unknown eligible never fake pct");
  assert.equal(rows[2].pct, null, "zero eligible no div0");
  assert.equal(F.timB5ReceiptRows(null).length, 0);
});

test("b5-3 feed rows: newest first, kinds labelled, bogus rows dropped", () => {
  const F = loadPure();
  const rows = F.timB5FeedRows([
    { kind: "lecture", title: "محاضرة", scope: "Practical Group 17", at: "2026-12-12T00:00:00Z", by: "Doctor" },
    { kind: "announcement", title: "تعميم", scope: "ALL", at: "2026-12-13T00:00:00Z", by: "Admin" },
    { kind: "", title: "", at: "2026-12-13T01:00:00Z" },
    null
  ]);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].kind, "announcement");
  assert.ok(rows[0].label.length > 0 && rows[1].label.length > 0);
  assert.notEqual(rows[0].label, rows[1].label);
  assert.equal(F.timB5FeedRows(null).length, 0);
});

test("b5-4 mark ids: only real uuids, deduped, capped", () => {
  const F = loadPure();
  const u = "123e4567-e89b-12d3-a456-426614174000";
  assert.equal(F.timB5MarkIds([{ id: u }, { id: u }, { id: "x" }, {}, null]).join(","), u);
  assert.equal(F.timB5MarkIds(null).length, 0);
});

test("b5-5 card in announcements for staff, student mark-on-open hook, honest missing", () => {
  assert.ok(html.includes('id="tim-b5-watch"'));
  assert.match(extractFn("renderApp"), /timB5WatchHtml/);
  const inner = extractFn("timB5WatchInner");
  for (const s of ["برج مراقبة النشر", "إيصالات قراءة", "قرأها"])
    assert.ok(inner.includes(s), s);
  assert.match(extractFn("timB5Fetch"), /tim_b5_watchtower/);
  assert.match(extractFn("timB5Fetch"), /tim_b5_ann_receipts/);
  assert.match(extractFn("timB5MarkSeen"), /tim_b5_mark_ann_read/);
  assert.match(html, /SQL #49/);
  const block = html.slice(html.indexOf("BUNDLE B5"), html.indexOf("BUNDLE B5 END"));
  assert.ok(block.length > 1000 && !/console\./.test(block));
});

test("b5-6 SQL #49: proof-gated mark, scoped receipts/watchtower, bogus probes, RLS", () => {
  assert.ok(sql.length > 2000, "SQL #49 exists");
  for (const fn of ["tim_b5_mark_ann_read", "tim_b5_ann_receipts", "tim_b5_watchtower"])
    assert.ok(sql.includes(fn), fn);
  assert.match(sql, /tim_b5_ann_reads/);
  assert.match(sql, /tim_ann_my_proof/);
  assert.match(sql, /tim_fix23_student_gender_scope/);
  assert.match(sql, /enable row level security/);
  assert.match(sql, /bogus/); assert.match(sql, /null/);
  assert.ok(!/_hash/.test(sql.replace(/--.*$/gm, "")));
});

test("b5-7 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
