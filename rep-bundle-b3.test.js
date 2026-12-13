// Bundle B3 — Doctor tools: timeline+opens, smart attendance clone (2026-12-13). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql = fs.existsSync(path.join(__dirname, "tim_bundle_b3_doctor_tools.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_b3_doctor_tools.sql"), "utf8") : "";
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
  for (const n of ["timB3Decision", "timB3TimelineRows", "timB3DraftMarks", "timB3DraftValid"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}

test("b3-1 decision: Doctor only, bound identity required, honest missing SQL", () => {
  const F = loadPure();
  assert.equal(F.timB3Decision({ ok: true }, "Doctor", true).show, true);
  assert.equal(F.timB3Decision(null, "Doctor", true).state, "loading");
  assert.equal(F.timB3Decision(null, "Doctor", false).show, false, "shared-code/unbound doctor sees nothing");
  for (const r of ["Super Admin", "Admin", "Representative", "Student", ""])
    assert.equal(F.timB3Decision({ ok: true }, r, true).show, false, r);
  assert.equal(F.timB3Decision({ missing: true }, "Doctor", true).state, "missing");
  assert.match(F.timB3Decision({ missing: true }, "Doctor", true).text, /#47/);
});

test("b3-2 timeline rows: own lectures newest first with opens, expired labelled", () => {
  const F = loadPure();
  const rows = F.timB3TimelineRows([
    { id: "1", subject: "Pathology", title: "L1", target_group: "Practical Group 17",
      created_at: "2026-12-10T00:00:00Z", opens: 30, unique_devices: 25, expired: true },
    { id: "2", subject: "Pathology", title: "L2", target_group: "Practical Group 17",
      created_at: "2026-12-13T00:00:00Z", opens: 5, unique_devices: null, expired: false }
  ]);
  assert.equal(rows[0].id, "2"); assert.equal(rows[1].id, "1");
  assert.equal(rows[0].opens, 5); assert.equal(rows[0].uniqueDevices, null);
  assert.equal(rows[1].expired, true);
  assert.equal(F.timB3TimelineRows(null).length, 0);
});

test("b3-3 clone draft marks: structure = all unmarked; absent-yesterday pre-marks only yesterday absent", () => {
  const F = loadPure();
  const roster = [
    { key: "g17|أحمد", name: "أحمد" }, { key: "g17|سارة", name: "سارة" }, { key: "g17|عمر", name: "عمر" }];
  const structure = F.timB3DraftMarks(roster, ["g17|سارة"], "structure");
  assert.deepEqual(structure.map(m => m.mark), ["", "", ""]);
  const absent = F.timB3DraftMarks(roster, ["g17|سارة"], "absent_yesterday");
  assert.deepEqual(absent.map(m => m.mark), ["", "absent", ""]);
  assert.equal(F.timB3DraftMarks(null, [], "structure").length, 0);
  // unknown mode fails closed to structure (no fabricated marks)
  assert.deepEqual(F.timB3DraftMarks(roster, ["g17|سارة"], "bogus").map(m => m.mark), ["", "", ""]);
});

test("b3-4 draft validation: completeness gate + lock honesty before save", () => {
  const F = loadPure();
  const marks = [{ key: "a", mark: "present" }, { key: "b", mark: "" }];
  const v = F.timB3DraftValid(marks, "L3", "2026-12-14");
  assert.equal(v.ok, false); assert.ok(v.errors.includes("unmarked"));
  assert.equal(F.timB3DraftValid([{ key: "a", mark: "present" }], "", "2026-12-14").ok, false);
  assert.equal(F.timB3DraftValid([{ key: "a", mark: "present" }], "L3", "bad").ok, false);
  assert.equal(F.timB3DraftValid([{ key: "a", mark: "absent" }], "L3", "2026-12-14").ok, true);
  assert.equal(F.timB3DraftValid([], "L3", "2026-12-14").ok, false);
});

test("b3-5 card in doctor portal, clone save via existing locked RPC, no fake save", () => {
  assert.ok(html.includes('id="tim-b3-doctor"'));
  assert.match(extractFn("renderApp"), /timB3DoctorHtml/);
  const inner = extractFn("timB3DoctorInner");
  for (const s of ["محاضراتي", "فتحات", "استنساخ", "غائبو الأمس", "هيكل فقط"])
    assert.ok(inner.includes(s), s);
  assert.match(extractFn("timB3Fetch"), /tim_b3_doctor_timeline/);
  assert.match(extractFn("timB3CloneFetch"), /tim_b3_clone_draft/);
  assert.match(extractFn("timB3DraftSave"), /timAttSaveSheetRpc/);
  assert.match(html, /SQL #47/);
  const block = html.slice(html.indexOf("BUNDLE B3"), html.indexOf("BUNDLE B3 END"));
  assert.ok(block.length > 1000 && !/console\./.test(block));
});

test("b3-6 SQL #47: bound-doctor gate NULL-safe, own-only timeline/opens, clone draft no write, bogus probes", () => {
  assert.ok(sql.length > 1200, "SQL #47 exists");
  assert.match(sql, /tim_b3_doctor_timeline\(p_code text\)/);
  assert.match(sql, /tim_b3_clone_draft\(\s*p_code text/);
  assert.match(sql, /tim_fix23_actor23/);
  assert.match(sql, /coalesce\(v_actor ->> 'kind', ''\) <> 'doctor'/);
  assert.match(sql, /doctor-shared|shared.*refused|kind.*doctor'/);
  assert.ok(!/\b(insert into|update |delete from)\b/i.test(sql.replace(/--.*$/gm, "")), "draft RPC writes nothing");
  assert.match(sql, /bogus/); assert.match(sql, /null/);
  assert.match(sql, /grant execute on function public\.tim_b3_doctor_timeline\(text\) to anon, authenticated/);
  assert.match(sql, /grant execute on function public\.tim_b3_clone_draft\(text, uuid, text\) to anon, authenticated/);
});

test("b3-7 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
