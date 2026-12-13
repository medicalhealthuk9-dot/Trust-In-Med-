// =====================================================================
// TRUST IN MED — attendance harness (Fix 22 candidate).
// Run (after owner go-ahead, from repo root): node --test rep-attendance.test.js
// SIMULATION ONLY — client pure functions. Real proof = live doctor
// save + cloud row + student/report reads + owner phone tests.
// Written during the read-only audit 2026-12-11; NOT run then
// (cloned content failed execution-risk check).
// Known-bug pins are test.skip with the audit finding reference —
// un-skip them as the fix lands; they must fail before, pass after.
// =====================================================================
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const htmlPath = [path.join(__dirname, "index.html"),
                  path.join(__dirname, "repo", "index.html")]
  .find(p => fs.existsSync(p));
const html = fs.readFileSync(htmlPath, "utf8") + (fs.existsSync(path.join(path.dirname(htmlPath),"tim-app.js"))?fs.readFileSync(path.join(path.dirname(htmlPath),"tim-app.js"),"utf8"):"");

function extractFn(name) {
  const i = html.indexOf("function " + name + "(");
  assert.ok(i >= 0, name + " must exist");
  let depth = 0, started = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { depth++; started = true; }
    else if (html[k] === "}") { depth--; if (started && depth === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function load(names, stubs) {
  const ctx = Object.assign({ console }, stubs || {});
  vm.createContext(ctx);
  names.forEach(n => vm.runInContext(extractFn(n), ctx));
  return ctx;
}
const F = load([
  "timFix22Completeness22",
  "timFix22DraftKey22",
  "timAttCtlPeriodRange",
  "timFix19RepScopeAllowsSheet19",
  "timFix19RepCanSeeStudent19",
  "timFix19PeriodReport19",
  "timFix16AbsenceAllowance16",
  "timFix16AbsenceRows16",
]);

// ---- period ranges -----------------------------------------------------
test("period ranges: week Sat→today, month, quarter, half, year", () => {
  // 2026-12-11 is a Friday; week starts Saturday 2026-12-05.
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("week", "2026-12-11")), JSON.stringify({ from: "2026-12-05", to: "2026-12-11" }));
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("month", "2026-12-11")), JSON.stringify({ from: "2026-12-01", to: "2026-12-11" }));
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("quarter", "2026-12-11")), JSON.stringify({ from: "2026-10-01", to: "2026-12-11" }));
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("half", "2026-12-11")), JSON.stringify({ from: "2026-11-01", to: "2026-12-11" }));
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("year", "2026-12-11")), JSON.stringify({ from: "2025-12-11", to: "2026-12-11" }));
  assert.equal(JSON.stringify(F.timAttCtlPeriodRange("quarter", "2026-01-15")), JSON.stringify({ from: "2025-11-01", to: "2026-01-15" }));
});
test("FIX22: unknown period / invalid today must fail closed, not all-time", () => {
  assert.notDeepEqual(F.timAttCtlPeriodRange("bogus", "2026-12-11"), { from: "", to: "" });
});

// ---- Rep gender scope --------------------------------------------------
test("Rep sheet scope: boys B/10-19, girls A/1-9, scopeless nothing", () => {
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "theo", "B"), true);
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "theo", "A"), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "prac", "17"), true);
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "prac", "9"), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("girls", "theo", "A"), true);
  assert.equal(F.timFix19RepScopeAllowsSheet19("girls", "prac", "1"), true);
  assert.equal(F.timFix19RepScopeAllowsSheet19("girls", "prac", "10"), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("", "theo", "B"), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("", "prac", "17"), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "prac", ""), false);
  assert.equal(F.timFix19RepScopeAllowsSheet19("boys", "", "17"), false);
});
test("Rep can-see-student folds gender (cloud انثى bare-alif)", () => {
  assert.equal(F.timFix19RepCanSeeStudent19("girls", "انثى"), true);
  assert.equal(F.timFix19RepCanSeeStudent19("girls", "أنثى"), true);
  assert.equal(F.timFix19RepCanSeeStudent19("girls", "F"), true);
  assert.equal(F.timFix19RepCanSeeStudent19("girls", "ذكر"), false);
  assert.equal(F.timFix19RepCanSeeStudent19("boys", "ذكر"), true);
  assert.equal(F.timFix19RepCanSeeStudent19("boys", ""), false);
  assert.equal(F.timFix19RepCanSeeStudent19("", "ذكر"), false);
});

// ---- absence allowance -------------------------------------------------
test("absence allowance maths: floor(attended/0.75) - held", () => {
  assert.equal(F.timFix16AbsenceAllowance16(9, 10), 2);
  assert.equal(F.timFix16AbsenceAllowance16(3, 4), 0);
  assert.equal(F.timFix16AbsenceAllowance16(2, 4), 0); // below 75%
  assert.equal(F.timFix16AbsenceAllowance16(0, 5), 0);
  assert.equal(F.timFix16AbsenceAllowance16(12, 12), 4);
});
test("FIX22: entries with missing held must not fabricate allowance", () => {
  const rows = F.timFix16AbsenceRows16(
    [{ subject: "Pathology", status: "P" }], {});
  assert.equal(rows[0].allowed, 0);
});

// ---- period report builder ---------------------------------------------
const boy = { name: "Boy One", gender: "ذكر", pracGroup: 17 };
const girl = { name: "Girl One", gender: "انثى", pracGroup: 3 };
const sheets = [
  { subject: "Pathology", kind: "theo", grp: "B", session_date: "2026-12-08",
    payload: { present: ["g17|Boy One"], absent: [] } },
  { subject: "Pathology", kind: "theo", grp: "B", session_date: "2026-12-09",
    payload: { present: [], absent: ["g17|Boy One"] } },
  { subject: "Pathology", kind: "theo", grp: "A", session_date: "2026-12-08",
    payload: { present: ["g3|Girl One"], absent: [] } },
  { subject: "Pharmacology", kind: "prac", grp: "17", session_date: "2026-11-02",
    payload: { present: ["g17|Boy One"], absent: [] } }, // outside December
];
test("period % is per-subject, in-period, in-scope only", () => {
  const r = F.timFix19PeriodReport19(sheets, [boy], "month", "2026-12-11");
  assert.equal(JSON.stringify(r.subjects), JSON.stringify(["Pathology"])); // Pharmacology sheet out of period
  const cell = r.rows[0].cells[0];
  assert.equal(cell.held, 2);       // theo B sheets only, not theo A
  assert.equal(cell.attended, 1);
  assert.equal(cell.pct, 50);
});
test("no marks in subject → pct null («لا بيانات»), never 0%", () => {
  const r = F.timFix19PeriodReport19(sheets, [girl, boy], "month", "2026-12-11");
  const boyCell = r.rows[1].cells[0];
  assert.equal(boyCell.pct, 50);
  const noMark = F.timFix19PeriodReport19(sheets,
    [{ name: "Boy Two", gender: "ذكر", pracGroup: 17 }], "month", "2026-12-11");
  assert.equal(noMark.rows[0].cells[0].pct, null);
  assert.equal(noMark.rows[0].cells[0].held, 0);
});
test("unmarked held lecture still counts in held denominator", () => {
  const withUnmarked = sheets.concat([
    { subject: "Pathology", kind: "theo", grp: "B", session_date: "2026-12-10",
      payload: { present: [], absent: [] } }]); // boy unmarked
  const r = F.timFix19PeriodReport19(withUnmarked, [boy], "month", "2026-12-11");
  assert.equal(r.rows[0].cells[0].held, 3);
  assert.equal(r.rows[0].cells[0].pct, 33);
});
test("FIX22: sheetCount must count only in-scope dated sheets feeding the table", () => {
  const r = F.timFix19PeriodReport19(sheets, [boy], "month", "2026-12-11");
  assert.equal(r.sheetCount, 2); // currently counts theo A too
});
test("FIX22: total % must not blend away a no-marks subject (100% trap)", () => {
  const two = [
    { subject: "Pathology", kind: "theo", grp: "B", session_date: "2026-12-08",
      payload: { present: ["g17|Boy One"], absent: [] } },
    { subject: "Histology", kind: "theo", grp: "B", session_date: "2026-12-08",
      payload: { present: [], absent: [] } }];
  const r = F.timFix19PeriodReport19(two, [boy], "month", "2026-12-11");
  assert.notEqual(r.rows[0].pct, 100);
});

// ---- Fix 22 owner emphases (simulation) --------------------------------
test("sheet updating: completeness gate — unmarked is not absent", () => {
  assert.equal(F.timFix22Completeness22(10, 9, 0).ok, false);
  assert.equal(F.timFix22Completeness22(10, 9, 0).unmarked, 1);
  assert.equal(F.timFix22Completeness22(10, 0, 0).reason, "all-unmarked");
  assert.equal(F.timFix22Completeness22(0, 0, 0).reason, "empty-roster");
  assert.equal(F.timFix22Completeness22(10, 9, 1).ok, true);
  assert.equal(F.timFix22DraftKey22({subject:"Pathology",kind:"theo",grp:"B",lectureKey:"L1"}), "tim-att-draft22:Pathology|theo|B|L1");
});
test("PDF/print: attendance print delegates to Fix20 engine, mobile share-first", () => {
  const openPrint = extractFn("timAttOpenPrint");
  assert.ok(openPrint.includes("timOpenPrintDoc20"), "delegates");
  assert.ok(!openPrint.includes("window.open"), "no window.open");
  const pdf = extractFn("timExportTablePdf20");
  assert.ok(pdf.includes("timIsMobile20") && pdf.includes("timShareOrDownload20"), "mobile share sheet");
  assert.ok(html.includes('id="timatt-sheets-pdf"') && html.includes('id="timatt-sheets-excel"'), "portal PDF/Excel buttons");
  assert.ok(html.includes('id="timfix19-univ-pdf"') && html.includes('id="timfix19-univ-xlsx"'), "university PDF/Excel");
  assert.ok(html.includes('id="timgenrep-pdf"'), "matrix PDF");
});
test("practical/theory buttons present on every attendance surface", () => {
  for (const marker of ["data-timatt-sheets-kind", "data-timgenrep-scope", "data-timgenrep-theo", "data-timattctl-scope", "data-timattctl-theo", "timatt-rest-absent"])
    assert.ok(html.includes(marker), marker);
});
test("Rep portal scope helper + §68/university reachable in portal", () => {
  assert.ok(html.includes("timFix22PortalData22"), "scope helper");
  const portal = extractFn("timAttSheetsPortalHtml");
  assert.ok(portal.includes("timGenRep68SectionHtml"), "§68 in portal");
  assert.ok(portal.includes("timFix19UnivReportHtml19"), "university in portal");
  assert.ok(portal.includes("sheetsError"), "honest fetch error");
});
