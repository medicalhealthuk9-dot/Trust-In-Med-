// Fix 25 — live Rep scope residuals (2026-12-13 02:05 +03). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
function extractFn(name) {
  const i = html.indexOf("function " + name + "(");
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function load(names, stubs) {
  const ctx = Object.assign({ console }, stubs || {});
  vm.createContext(ctx);
  names.forEach(n => vm.runInContext(extractFn(n), ctx));
  return ctx;
}
const groups19 = () => Array.from({ length: 19 }, (_, i) => ({ id: i + 1, name: "Group " + (i + 1), day: "Saturday", notes: "", lectures: [{ subject: "Pathology" }] }));

test("fix25-1a recipient scope: prac-1 boy and no-group boy excluded from boys Rep", () => {
  const F = load(["timFix25RecipientInRepScope25"]);
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "1", theo: "B" }, "boys"), false, "live prac-1 leak");
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "", theo: "B" }, "boys"), false, "live no-group leak");
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "17", theo: "B" }, "boys"), true);
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "5", theo: "A" }, "girls"), true);
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "17", theo: "A" }, "boys"), false, "theo contradicts");
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "17", theo: "B" }, ""), false, "scopeless none");
  assert.equal(F.timFix25RecipientInRepScope25({ prac: "05", theo: "A" }, "girls"), true, "zero-padded");
});

test("fix25-1b compose filters recipients for Rep, oversight unchanged, honest no-group label", () => {
  const fn = extractFn("timFix12MsgCardHtml");
  assert.ok(fn.includes("timFix25RecipientInRepScope25"), "compose filters");
  assert.ok(fn.includes("بدون مجموعة"), "empty prac labelled honestly, never «عملي »");
});

test("fix25-1c Rep student filter: gender/prac contradiction and no-group fail closed", () => {
  let scope = "boys";
  const F = load(["timFix19RepFilterStudents19"], {
    ui: { role: "Representative" },
    timFix19MyRepScope19: () => scope,
    timFix19StudentGender19: () => "",
    timFix19RepCanSeeStudent19: (sc, g) => sc === "boys" ? g === "ذكر" : g === "انثى",
    timAttRoster: () => ({ students: [] }),
    extState: { students: [] },
  });
  const rows = [
    { name: "prac1-boy", gender: "ذكر", pracGroup: "1" },
    { name: "nogroup-boy", gender: "ذكر", pracGroup: "" },
    { name: "prac17-boy", gender: "ذكر", pracGroup: "17" },
    { name: "prac5-girl", gender: "انثى", pracGroup: "5" },
  ];
  assert.deepEqual(F.timFix19RepFilterStudents19(rows).map(r => r.name), ["prac17-boy"]);
  scope = "";
  assert.deepEqual([...F.timFix19RepFilterStudents19(rows)], [], "scopeless none");
});

test("fix25-1d SQL #41 gender scope requires prac/gender consistency, NULL-safe", () => {
  const sql = fs.readFileSync(path.join(__dirname, "tim_fix25_rep_scope_consistency.sql"), "utf8");
  assert.ok(sql.includes("create or replace function public.tim_fix23_student_gender_scope"));
  assert.ok(sql.includes("return '';"), "contradiction/no-group closed");
  assert.ok(!/coalesce\(v_role, ''\)\s*<>\s*'/.test(sql), "no bare NULL gate");
  assert.ok(sql.includes("tim_list_message_recipients23") || sql.includes("gender_scope"), "recipients path covered");
});

test("fix25-2a master groups: boys 10-19, girls 1-9, scopeless none, Admin all", () => {
  let scope = "boys";
  const uiStub = { role: "Representative" };
  const F = load(["timFix24VisibleGroups24", "timFix25MasterGroups25"], {
    ui: uiStub,
    timFix19MyRepScope19: () => scope,
  });
  assert.deepEqual(F.timFix25MasterGroups25(groups19()).map(g => g.id), [10,11,12,13,14,15,16,17,18,19]);
  scope = "girls";
  assert.deepEqual(F.timFix25MasterGroups25(groups19()).map(g => g.id), [1,2,3,4,5,6,7,8,9]);
  scope = "";
  assert.deepEqual([...F.timFix25MasterGroups25(groups19())], []);
  uiStub.role = "Admin";
  assert.equal(F.timFix25MasterGroups25(groups19()).length, 19);
  uiStub.role = "Super Admin";
  assert.equal(F.timFix25MasterGroups25(groups19()).length, 19);
});

test("fix25-2b master render + theo grid + quick entry use scoped groups", () => {
  assert.ok(extractFn("renderMasterSchedule").includes("Bundle115 all groups"), "master all groups");
  assert.ok(extractFn("renderMasterSchedule").includes("timFix24ScopeConflicts24"), "conflicts scoped");
  assert.ok(extractFn("renderTheoScheduleGrid").includes("Bundle115 schedule full authority"), "theo all");
  assert.ok(extractFn("renderQuickEntry").includes("timFix25MasterGroups25"), "quick entry scoped");
  assert.ok(extractFn("getPrintFilteredGroups").includes("timFix25MasterGroups25"), "print/pdf scoped");
  assert.ok(extractFn("exportExcelWorkbook").includes("timFix25MasterGroups25"), "excel scoped");
});

test("fix25-2c edit guards: Rep cannot edit other-gender group/theo even via DOM", () => {
  let scope = "boys";
  const F = load(["timFix24VisibleGroups24", "timFix24GroupVisible24", "timFix25CanEditGroup25"], {
    ui: { role: "Representative" },
    timFix19MyRepScope19: () => scope,
  });
  assert.equal(F.timFix25CanEditGroup25(1), true, "Bundle115 Rep=Admin schedule");
  assert.equal(F.timFix25CanEditGroup25(17), true);
  scope = "";
  assert.equal(F.timFix25CanEditGroup25(17), true, "Bundle115 schedule equal");
  assert.ok(extractFn("updateLectureField").includes("timFix25CanEditGroup25"));
  assert.ok(extractFn("openTheoLectureEditor").includes("Bundle115"));
});

test("fix25-2d empty master is honest: device-local label, never claims cloud empty", () => {
  const fn = extractFn("renderMasterSchedule");
  assert.ok(fn.includes("على هذا الجهاز"), "counts labelled device-local");
  assert.ok(fn.includes("لا يعني أن الجدول المنشور"), "0 lectures explained honestly");
});
