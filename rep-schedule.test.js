// =====================================================================
// TRUST IN MED — FIX 20 harness: schedule-first audit + print/PDF/
// Excel/export engine. Run: node --test rep-schedule.test.js
// Simulation only — real-phone print/Excel checks remain the owner's.
// =====================================================================
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sql29 = fs.readFileSync(path.join(__dirname, "tim_fix20_schedule_gender.sql"), "utf8");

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

// ---- print/PDF root-cause fixes --------------------------------------
test("no in-tab window.print() print path remains (standalone docs only)", () => {
  const codeLines = html.split("\n").filter(l => l.includes("window.print()") && !l.trim().startsWith("//"));
  codeLines.forEach(l => assert.ok(l.includes("onclick="), "only standalone-doc buttons may print: " + l.trim().slice(0, 100)));
});

test("timOpenCustomHtmlPrintDoc23 (renamed Fix23 cell30) no longer depends on jsPDF/html2canvas or vendor 404s", () => {
  const fn = extractFn("timOpenCustomHtmlPrintDoc23").split("\n").filter(l => !l.trim().startsWith("//")).join("\n");
  assert.ok(!fn.includes("jspdf") && !fn.includes("html2canvas") && !fn.includes("window.print"));
  assert.ok(fn.includes("timOpenPrintDoc20"));
  assert.ok(!html.includes("./vendor/jspdf") && !html.includes("./vendor/html2canvas"));
});

test("dataset PDF callers use the real offline table PDF", () => {
  ["TRUST_IN_MED_Schedule_", "TRUST_IN_MED_My_Schedule.pdf",
   "TRUST_IN_MED_Attendance_Analytics.pdf", "TRUST_IN_MED_Results_Summary.pdf",
   "TRUST_IN_MED_Attendance_Report.pdf"].forEach(f => {
    const i = html.indexOf(f);
    assert.ok(i > 0 && html.slice(Math.max(0, i - 700), i).includes("timExportTablePdf20"), f + " via timExportTablePdf20");
  });
});

test("download engine: attached anchor + delayed revoke, share sheet on mobile", () => {
  const dl = extractFn("timDownloadBlob20");
  assert.ok(dl.includes("appendChild") && dl.includes("60000"), "attached anchor, 60s revoke");
  // FIX 23 (intentional expectation update): share moved into the
  // two-step ready sheet + fresh-gesture direct deliver — the old
  // shape shared after async generation, lost activation, fell back
  // to a silent WebView anchor and toasted fake success.
  const sh = extractFn("timShareOrDownload20");
  assert.ok(sh.includes("timFix23ReadySheet23") && sh.includes("timFix23DirectDeliver23") && sh.includes("timDownloadBlob20"));
  const dd = extractFn("timFix23DirectDeliver23");
  assert.ok(dd.includes("navigator.share") && dd.includes("AbortError"));
});

test("no immediate-revoke detached-anchor export remains", () => {
  const bad = /\.click\(\);\s*\n\s*URL\.revokeObjectURL/g;
  assert.equal((html.match(bad) || []).length, 0);
});

test("Excel: multi-mirror loader + real xlsx blob + CSV fallback; ledger real xlsx", () => {
  const ex = extractFn("exportExcelWorkbook");
  assert.ok(ex.includes("timResultsLoadXlsx") && ex.includes('bookType: "xlsx"') && ex.includes("timExportCsv20"));
  assert.ok(!ex.includes("writeFile") && !ex.includes("cdn.jsdelivr.net/npm/xlsx"));
  const led = extractFn("timLedgerExportExcel");
  assert.ok(led.includes("trust-in-med-report.xlsx") && led.includes("timShareOrDownload20"));
});

test("CSV helper: BOM + quoting + CRLF", () => {
  // timCsvText20 delegates cell escaping to timFix23CsvCell23
  // (Fix 24 formula-injection guard) — extract the dependency too,
  // or the isolated function throws ReferenceError.
  const fn = eval("(function () {\n" + extractFn("timFix23CsvCell23") + "\nreturn " + extractFn("timCsvText20") + ";\n})()");
  const csv = fn(["الاسم", "ملاحظة"], [["محمد", 'قال "نعم"'], ["سارة", null]]);
  assert.ok(csv.startsWith("\uFEFF"));
  assert.ok(csv.includes('"قال ""نعم"""'));
  assert.ok(csv.includes("\r\n"));
});

test("table PDF column widths: proportional, clamped, sum within page", () => {
  const fn = eval("(" + extractFn("timTableColWidths20").replace(/^function timTableColWidths20/, "function") + ")");
  const measure = s => s.length * 9;
  const w = fn(["المجموعة", "المادة", "الدكتور"], [["17", "Pathology طويلة جدا جدا جدا", "د. محمد"]], 1662, measure);
  assert.equal(w.length, 3);
  w.forEach(x => assert.ok(x >= 56));
  assert.ok(w[1] > w[0], "longer content gets a wider column");
});

test("text wrap: splits, never silently truncates (Fix 24)", () => {
  const fn = eval("(" + extractFn("timWrapLines20").replace(/^function timWrapLines20/, "function") + ")");
  const ctx = { measureText: s => ({ width: s.length * 10 }) };
  // Fix 24 removed the maxLines cap on purpose: rows paginate
  // instead of dropping text. The old "caps at 4 lines" expectation
  // asserted the silent-truncation bug; assert the new contract —
  // every word survives, each line fits the width.
  const text = "كلمة ".repeat(30).trim();
  const lines = fn(ctx, text, 120, 4);
  assert.ok(lines.length > 4, "no line cap: got " + lines.length);
  assert.equal(lines.join(" "), text);
  lines.forEach(l => assert.ok(ctx.measureText(l).width <= 120, "line fits: " + l));
  assert.deepEqual(fn(ctx, "", 120, 4), [""]);
});

// ---- schedule publish/read fixes --------------------------------------
test("S1: bundle publish verifies from cloud before success", () => {
  const i = html.indexOf("FIX 20 (S1)");
  assert.ok(i > 0);
  const seg = html.slice(i, i + 1600);
  assert.ok(seg.includes("timRepGetPublishedScopes") && seg.includes("timFetchPublishedScopes"));
  assert.ok(seg.includes("verify-missing") && seg.includes("تعذّر التحقق من السحابة"));
});

test("S2: Rep publish modal offers only his gender scopes, no «الكل»", () => {
  assert.ok(html.includes('ui.role === "Representative" ? "" :'));
  const i = html.indexOf("FIX 20 (S2)");
  const seg = html.slice(i, i + 900);
  assert.ok(seg.includes("theo-B") && seg.includes("theo-A") && seg.includes("o.remove()"));
});

test("S4: ungrouped draft item is not labelled «كل الدفعة»", () => {
  assert.ok(html.includes("بلا مجموعة محددة — لن يصل لأحد"));
  assert.ok(!html.includes('|| "كل الدفعة"'));
});

test("student read stays fail-closed: unknown group -> empty, no default", () => {
  const S = require("./tim_schedule_scope.js");
  const cache = S.timEmptyScopeCache();
  const r = S.timFilterScopesForStudent(cache, { prac: "", theo: "" });
  assert.equal(r.empty, true);
  assert.deepEqual(r.prac, []);
  assert.deepEqual(r.theo, {});
});

test("official-only cloud state: empty fragments -> student sees nothing (pre-SQL#29)", () => {
  const S = require("./tim_schedule_scope.js");
  const r = S.timFilterScopesForStudent(S.timEmptyScopeCache(), { prac: "17", theo: "B" });
  assert.equal(r.empty, true, "no fragments = no schedule until SQL #29 fallback / re-publish");
});

// ---- SQL #29 -----------------------------------------------------------
test("SQL #29: gender fold, no else-A, official fallback in all 3 readers", () => {
  assert.ok(sql29.includes("translate(lower(btrim(coalesce(p_gender, ''))), 'أإآىة', 'ااايه')"));
  assert.ok(!sql29.includes("else v_theo := 'A'"));
  assert.equal((sql29.match(/FIX 20 \(S5\)/g) || []).length, 3);
  assert.ok(sql29.includes("where id = 'official'"));
  assert.ok(sql29.includes("(g ->> 'id')::int = v_prac"), "own prac group only");
  assert.ok(sql29.includes("v_off -> 'theo' -> v_theo"), "own theo letter only");
  assert.ok(!/drop\s+(table|function)/i.test(sql29), "no drops");
});
