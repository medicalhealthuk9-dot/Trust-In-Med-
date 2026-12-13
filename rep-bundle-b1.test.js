// Bundle B1 — SA health dashboard (2026-12-13). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql = fs.existsSync(path.join(__dirname, "tim_bundle_b1_health.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_b1_health.sql"), "utf8") : "";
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
  for (const n of ["timB1FmtBytes", "timB1FmtWhen", "timB1HealthDecision", "timB1HealthRows", "timB1HealthVerdict"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}
const sample = { ok: true, students: 447, closed_rows: 5, duplicate_reg_ids: 4,
  duplicate_job_numbers: 0, google_users: 300, doctors: 3, doctors_no_groups: 1,
  lecture_files: 40, lecture_expired: 12, lecture_bytes: 5242880,
  attendance_sheets: 9, announcements_active: 2, published_scopes: 20,
  missing_scopes: ["sched-prac-3"], last_publish_at: "2026-12-13T00:00:00Z",
  last_lecture_at: "2026-12-13T01:00:00Z", last_sheet_at: null,
  results_rows: 100, audit_7d: 50, failed_7d: 1, codes_version: 1,
  all_rotated: false, server_time: "2026-12-13T02:00:00Z" };

test("b1-1 SA-only decision: every other role refused, scopeless/empty refused", () => {
  const F = loadPure();
  assert.equal(F.timB1HealthDecision(sample, "Super Admin").show, true);
  for (const r of ["Admin", "Representative", "Doctor", "Student", "", null, undefined])
    assert.equal(F.timB1HealthDecision(sample, r).show, false, String(r));
  assert.equal(F.timB1HealthDecision(null, "Super Admin").show, true);
  assert.equal(F.timB1HealthDecision(null, "Super Admin").state, "loading");
  assert.equal(F.timB1HealthDecision({ missing: true }, "Super Admin").state, "missing");
  assert.match(F.timB1HealthDecision({ missing: true }, "Super Admin").text, /#45/);
  assert.equal(F.timB1HealthDecision({ error: "forbidden" }, "Super Admin").state, "refused");
});

test("b1-2 rows: counts, closed rows, duplicates, missing scopes, storage, code age surfaced honestly", () => {
  const F = loadPure();
  const rows = F.timB1HealthRows(sample);
  const by = {}; rows.forEach(r => { by[r.key] = r; });
  assert.equal(by.students.value, "447");
  assert.equal(by.closed_rows.value, "5"); assert.equal(by.closed_rows.kind, "warn");
  assert.equal(by.duplicate_reg_ids.kind, "warn");
  assert.equal(by.missing_scopes.value, "1"); assert.match(by.missing_scopes.note, /sched-prac-3/);
  assert.match(by.lecture_bytes.value, /MB|ميغا/);
  assert.equal(by.codes.kind, "warn"); assert.match(by.codes.note, /لم تكتمل|غير مُدوَّرة/);
  assert.equal(by.last_sheet.value, "لا يوجد بعد");
  const clean = F.timB1HealthRows({ ...sample, closed_rows: 0, duplicate_reg_ids: 0,
    missing_scopes: [], all_rotated: true, failed_7d: 0, doctors_no_groups: 0 });
  assert.ok(clean.every(r => r.kind !== "warn"), "clean cloud has no warnings");
});

test("b1-3 verdict: warn count drives headline, never fake-ok on missing data", () => {
  const F = loadPure();
  assert.equal(F.timB1HealthVerdict(sample).kind, "warn");
  assert.ok(F.timB1HealthVerdict(sample).warnings >= 3);
  const clean = { ...sample, closed_rows: 0, duplicate_reg_ids: 0, duplicate_job_numbers: 0,
    missing_scopes: [], all_rotated: true, failed_7d: 0, doctors_no_groups: 0 };
  assert.equal(F.timB1HealthVerdict(clean).kind, "ok");
  assert.equal(F.timB1HealthVerdict(null).kind, "unknown");
  assert.equal(F.timB1HealthVerdict({}).kind, "unknown");
});

test("b1-4 card wired in SA settings only, refresh, build id, honest missing-SQL text", () => {
  assert.ok(html.includes('id="tim-b1-health"'), "card id");
  assert.match(extractFn("renderApp"), /timB1HealthHtml/);
  const card = extractFn("timB1HealthHtml");
  assert.match(card, /Super Admin/);
  assert.match(extractFn("timB1HealthInner"), /TIM_BUILD_ID/);
  assert.match(extractFn("timB1Fetch"), /tim_b1_health/);
  assert.match(html, /SQL #45/);
  assert.ok(!/console\./.test(html.slice(html.indexOf("BUNDLE B1"), html.indexOf("BUNDLE B1 END"))));
});

test("b1-5 SQL #45: SA-only NULL-gate, bogus/empty/null probes, no hash/code exposure, read-only", () => {
  assert.ok(sql.length > 800, "SQL #45 exists");
  assert.match(sql, /tim_b1_health\(p_code text\)/);
  assert.match(sql, /tim_fix23_actor23/);
  assert.match(sql, /coalesce\(v_actor ->> 'kind', ''\) <> 'super'/);
  assert.ok(!/_hash|personal_code|code_hash/.test(sql.replace(/--.*$/gm, "")), "no secrets read");
  assert.ok(!/\b(insert into|update |delete from)\b/i.test(sql.replace(/--.*$/gm, "")), "read-only");
  assert.match(sql, /bogus/); assert.match(sql, /null/);
  assert.match(sql, /grant execute on function public\.tim_b1_health\(text\) to anon, authenticated/);
  assert.match(sql, /closed_rows/); assert.match(sql, /missing_scopes/);
});

test("b1-6 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
