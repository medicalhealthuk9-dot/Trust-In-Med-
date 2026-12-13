// =====================================================================
// TRUST IN MED — Phase 2 Fix 19 (period attendance reports for the
// university + gender-scoped Reps) harness. Self-contained, no
// dependencies: `node rep-fix19.test.js [path/to/index.html]` — exits 0
// when every check passes. Reads index.html from ./repo/index.html by
// default (override with TIM19_HTML env or the first argv path), so it
// runs from the fix folder without touching the clone; copy it into
// the repo when the owner's go-ahead to implement lands.
//
// STATUS — NOT RUN (2026-12-10 ~23:45 +03): the Fix 19 clone failed an
// execution-risk check, so this file has NOT been executed, no code
// has been changed, and nothing has been pushed. Checks marked
// FIX19-REQUIRED encode the behaviour the fix MUST produce and are
// EXPECTED TO FAIL on head a8b3b8f6 until the implementation lands —
// a failing run there is the definition of done, not a broken harness.
// Checks marked SKIP are implementation-bound (exact function name /
// contract to be bound by the implementation worker; see
// FIX19-NOTES.md §5/§10).
//
// NOTE: no live Supabase here — every cloud answer is a fixture.
// Fixture codes below are FAKE (SA-CODE etc.), never real codes.
// Fixture names/numbers are invented for tests only.
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

// This file now lives IN the repo root (the old default assumed a
// fix folder beside a ./repo clone, giving repo/repo/index.html).
// Env/argv override still wins. External split: app JS is in the
// sibling tim-app.js and CSS in tim-style.css — read all three.
const HTML_PATH = process.env.TIM19_HTML || process.argv[2] ||
  (fs.existsSync(path.join(__dirname, "index.html")) ? path.join(__dirname, "index.html") : path.join(__dirname, "repo", "index.html"));
const html = fs.readFileSync(HTML_PATH, "utf8")
  + (fs.existsSync(path.join(path.dirname(HTML_PATH), "tim-app.js")) ? fs.readFileSync(path.join(path.dirname(HTML_PATH), "tim-app.js"), "utf8") : "")
  + (fs.existsSync(path.join(path.dirname(HTML_PATH), "tim-style.css")) ? fs.readFileSync(path.join(path.dirname(HTML_PATH), "tim-style.css"), "utf8") : "");

let pass = 0, fail = 0, skipped = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function skip(name, why) {
  skipped++; console.log("  SKIP " + name + " — " + why);
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as rep-fix17.test.js) -------------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  let start = m.index;
  if (src.slice(Math.max(0, m.index - 6), m.index) === "async ") start = m.index - 6;
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(start, j + 1);
}
function loadFns(names, globals) {
  const code = loadConsts() + "\n" + names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
// Tolerant loader for NEW Fix 19 functions: null when absent (the
// check then FAILS with "not implemented" instead of crashing the run).
function loadFnOrNull(name, globals) {
  try { return loadFns([name], globals)[name]; }
  catch (e) { return null; }
}
function loadConsts() {
  const lines = [];
  const re = /var (TIM_FIX19_[A-Za-z0-9_]+19) = ((?:\{[\s\S]*?\}|"[^"]*"|'[^']*'|\[[^\]]*\]));/g;
  let m;
  while ((m = re.exec(html)) !== null) lines.push("var " + m[1] + " = " + m[2] + ";");
  return lines.join("\n");
}

// ---- fixtures ----------------------------------------------------------
// Students use the app's roster shape: {name, pracGroup, gender, id}.
// Keys are already-normalized g<group>|<name> (fixtures use plain names
// so normalization is the identity — the builder must use the same
// keying the app uses: norm("g"+prac+"|"+name)).
function stu(name, prac, gender, id) {
  return { name: name, pracGroup: String(prac), group: String(prac), gender: gender, id: id, key: "g" + prac + "|" + name };
}
function sheet(subject, kind, grp, date, presentKeys, absentKeys) {
  return {
    subject: subject, kind: kind, grp: String(grp),
    lecture_key: "L" + subject.slice(0, 2) + "-" + (date || "nodate"),
    session_date: date || "",
    payload: { present: presentKeys || [], absent: absentKeys || [], lectureTitle: subject, sessionDate: date || "" }
  };
}
// Today is fixed at 2026-12-10 (Thursday) for every period test.
const TODAY = "2026-12-10";
const BOY17 = stu("Test Boy Seventeen", 17, "ذكر", "27120034");
const BOY10 = stu("Test Boy Ten", 10, "ذكر", "27120010");
const GIRL3 = stu("Test Girl Three", 3, "أنثى", "27120003");
const GIRL9 = stu("Test Girl Nine", 9, "أنثى", "27120009");
const ALL_STUDENTS = [BOY17, BOY10, GIRL3, GIRL9];
// Sheets: Pathology x2 in Dec (prac 17 + theo B), Pharmacology x1 in
// Dec (prac 17), Histology x1 in Oct (prac 17 — outside "month", inside
// "quarter"), one theo-A sheet in Dec (girls), one prac-5 sheet in Dec
// (neither boy 17 nor girl 3), one dateless Pathology sheet (prac 17).
function fixtureSheets() {
  return [
    sheet("Pathology", "prac", "17", "2026-12-02", [BOY17.key], [BOY10.key]),
    sheet("Pathology", "prac", "17", "2026-12-08", [BOY17.key, BOY10.key], []),
    sheet("Pharmacology", "prac", "17", "2026-12-03", [BOY17.key], []),
    sheet("Histology", "prac", "17", "2026-10-15", [BOY17.key], []),
    sheet("Pathology", "theo", "B", "2026-12-04", [BOY17.key], [BOY10.key]),
    sheet("Pathology", "theo", "A", "2026-12-04", [GIRL3.key], [GIRL9.key]),
    sheet("Pathology", "prac", "5", "2026-12-06", [], []),
    sheet("Pathology", "prac", "17", "", [BOY17.key], [])
  ];
}

// =====================================================================
// §A — PERIODS: range + label (FIX19-REQUIRED on existing functions)
// =====================================================================
section("§A Periods — timAttCtlPeriodRange / timAttCtlPeriodLabel");

(function () {
  let range, label;
  try { const f = loadFns(["timAttCtlPeriodRange", "timAttCtlPeriodLabel"]); range = f.timAttCtlPeriodRange; label = f.timAttCtlPeriodLabel; }
  catch (e) { check("A0 range/label load", false, "cannot load: " + e.message); return; }

  // A1 — existing periods keep their contract (regression pins).
  check("A1.1 week: Saturday -> today (2026-12-10 Thu)",
    JSON.stringify(range("week", TODAY)) === JSON.stringify({ from: "2026-12-05", to: "2026-12-10" }),
    JSON.stringify(range("week", TODAY)));
  check("A1.2 month: 1st -> today",
    JSON.stringify(range("month", TODAY)) === JSON.stringify({ from: "2026-12-01", to: "2026-12-10" }),
    JSON.stringify(range("month", TODAY)));
  check("A1.3 all: unbounded",
    JSON.stringify(range("all", TODAY)) === JSON.stringify({ from: "", to: "" }),
    JSON.stringify(range("all", TODAY)));
  check("A1.4 week across a month boundary (2026-03-01 Sun -> Sat 2026-02-28)",
    JSON.stringify(range("week", "2026-03-01")) === JSON.stringify({ from: "2026-02-28", to: "2026-03-01" }),
    JSON.stringify(range("week", "2026-03-01")));

  // A2 — NEW periods (FIX19-REQUIRED: these FAIL on head a8b3b8f6,
  // whose range() returns unbounded for anything but week/month/all).
  check("A2.1 quarter (آخر 3 أشهر): 1st of month 2 months ago -> today",
    JSON.stringify(range("quarter", TODAY)) === JSON.stringify({ from: "2026-10-01", to: "2026-12-10" }),
    JSON.stringify(range("quarter", TODAY)));
  check("A2.2 quarter across a year boundary (today 2026-01-05 -> 2025-11-01)",
    JSON.stringify(range("quarter", "2026-01-05")) === JSON.stringify({ from: "2025-11-01", to: "2026-01-05" }),
    JSON.stringify(range("quarter", "2026-01-05")));
  check("A2.3 half (نصف الترم = شهران): 1st of last month -> today",
    JSON.stringify(range("half", TODAY)) === JSON.stringify({ from: "2026-11-01", to: "2026-12-10" }),
    JSON.stringify(range("half", TODAY)));
  check("A2.4 half across a year boundary (today 2026-01-05 -> 2025-12-01)",
    JSON.stringify(range("half", "2026-01-05")) === JSON.stringify({ from: "2025-12-01", to: "2026-01-05" }),
    JSON.stringify(range("half", "2026-01-05")));
  check("A2.5 year (السنوي = آخر 12 شهراً): same date 12 months ago -> today",
    JSON.stringify(range("year", TODAY)) === JSON.stringify({ from: "2025-12-10", to: "2026-12-10" }),
    JSON.stringify(range("year", TODAY)));
  check("A2.6 unknown period -> FAIL CLOSED empty range (Fix 22)",
    JSON.stringify(range("nonsense", TODAY)) === JSON.stringify({ from: "9999-12-31", to: "0000-01-01" }),
    JSON.stringify(range("nonsense", TODAY)));

  // A3 — labels: each new period has its own non-empty label, distinct
  // from the "كل الفترات" fallback.
  const lq = String(label("quarter") || ""), lh = String(label("half") || ""),
        ly = String(label("year") || ""), la = String(label("all") || "");
  check("A3.1 quarter label names 3 months", lq.length > 0 && lq !== la && /3/.test(lq), lq);
  check("A3.2 half label names نصف الترم", lh.length > 0 && lh !== la && /نصف الترم/.test(lh), lh);
  check("A3.3 year label names السنوي", ly.length > 0 && ly !== la && /سنوي/.test(ly), ly);
  check("A3.4 the three new labels are distinct from each other", lq !== lh && lh !== ly && lq !== ly, [lq, lh, ly].join(" | "));
})();

// =====================================================================
// §B — PART A BUILDER: timFix19PeriodReport19 (FIX19-REQUIRED, new)
// =====================================================================
section("§B Part A builder — timFix19PeriodReport19");

(function () {
  const build = loadFnOrNull("timFix19PeriodReport19");
  if (!build) { check("B0 builder exists", false, "timFix19PeriodReport19 not implemented"); return; }

  // B1 — month: only subjects with a sheet IN the period are columns.
  // Histology (Oct only) must NOT appear; Pathology + Pharmacology do.
  const m = build(fixtureSheets(), ALL_STUDENTS, "month", TODAY);
  check("B1.1 month subjects = Pathology + Pharmacology only (Histology is Oct)",
    JSON.stringify(m.subjects) === JSON.stringify(["Pathology", "Pharmacology"]),
    JSON.stringify(m.subjects));
  check("B1.2 month range is exact",
    m.range && m.range.from === "2026-12-01" && m.range.to === "2026-12-10",
    JSON.stringify(m.range));
  check("B1.3 dateless sheet counted separately, never silently included",
    m.dateless === 1, "dateless=" + m.dateless);
  check("B1.4 sheetCount counts only in-period sheets in scope (all 4 students' scopes)",
    m.sheetCount === 5, "sheetCount=" + m.sheetCount);

  // B2 — per-student per-subject math for BOY17 (prac 17 + theo B).
  // Pathology in Dec for him: prac17 x2 + theo B x1 = 3 held, all present.
  // Pharmacology: prac17 x1 = 1 held, present. Histology: 0 held in Dec.
  const r17 = m.rows.find(r => r.student.id === "27120034");
  const c17path = r17 && r17.cells.find(c => c.subject === "Pathology");
  const c17pharm = r17 && r17.cells.find(c => c.subject === "Pharmacology");
  check("B2.1 BOY17 Pathology Dec: attended 3 / held 3 / pct 100",
    !!c17path && c17path.attended === 3 && c17path.held === 3 && c17path.pct === 100,
    JSON.stringify(c17path));
  check("B2.2 BOY17 Pharmacology Dec: attended 1 / held 1 / pct 100",
    !!c17pharm && c17pharm.attended === 1 && c17pharm.held === 1 && c17pharm.pct === 100,
    JSON.stringify(c17pharm));
  check("B2.3 BOY17 total Dec: 4/4, pct 100",
    !!r17 && r17.totalAttended === 4 && r17.totalHeld === 4 && r17.pct === 100,
    JSON.stringify({ a: r17 && r17.totalAttended, h: r17 && r17.totalHeld, p: r17 && r17.pct }));

  // B3 — BOY10 (prac 10, theo B): Pathology prac17 sheets must NOT
  // count for him; only the theo-B sheet counts (he was absent there).
  const r10 = m.rows.find(r => r.student.id === "27120010");
  const c10path = r10 && r10.cells.find(c => c.subject === "Pathology");
  check("B3.1 BOY10 Pathology Dec: attended 0 / held 1 (theo B only) / pct 0",
    !!c10path && c10path.attended === 0 && c10path.held === 1 && c10path.pct === 0,
    JSON.stringify(c10path));
  check("B3.2 BOY10 Pharmacology Dec: held 0 -> pct null (لا بيانات), never 0%",
    !!r10 && (function () { const c = r10.cells.find(x => x.subject === "Pharmacology"); return c && c.held === 0 && c.pct === null; })(),
    JSON.stringify(r10 && r10.cells.find(x => x.subject === "Pharmacology")));

  // B4 — GIRL3 (prac 3, theo A): only the theo-A sheet counts in Dec.
  const r3 = m.rows.find(r => r.student.id === "27120003");
  const c3path = r3 && r3.cells.find(c => c.subject === "Pathology");
  check("B4.1 GIRL3 Pathology Dec: attended 1 / held 1 (theo A only) / pct 100",
    !!c3path && c3path.attended === 1 && c3path.held === 1 && c3path.pct === 100,
    JSON.stringify(c3path));

  // B5 — quarter: Histology (Oct) reappears; month-only subjects stay.
  const q = build(fixtureSheets(), ALL_STUDENTS, "quarter", TODAY);
  check("B5.1 quarter subjects include Histology",
    q.subjects.indexOf("Histology") !== -1, JSON.stringify(q.subjects));
  const q17 = q.rows.find(r => r.student.id === "27120034");
  const q17hist = q17 && q17.cells.find(c => c.subject === "Histology");
  check("B5.2 BOY17 Histology quarter: attended 1 / held 1 / pct 100",
    !!q17hist && q17hist.attended === 1 && q17hist.held === 1 && q17hist.pct === 100,
    JSON.stringify(q17hist));

  // B6 — a student with NO records in the period at all: every cell
  // null, total null — listed, never hidden, never 0%.
  const nobody = stu("Test Nobody", 18, "ذكر", "27120018");
  const m2 = build(fixtureSheets(), [nobody], "month", TODAY);
  const rn = m2.rows[0];
  check("B6.1 no-record student: one row, all cells pct null",
    !!rn && rn.cells.every(c => c.pct === null) && rn.pct === null,
    JSON.stringify(rn));
  check("B6.2 no-record student: cells لا بيانات, scopeHeld counted in total (Fix22)",
    !!rn && rn.cells.every(c => c.held === 0 && c.pct === null) && rn.totalHeld === 1 && rn.pct === null,
    JSON.stringify(rn));

  // B7 — unmarked sheet counts in held (statement convention): add a
  // prac-17 Pathology sheet where BOY17 is in NEITHER present nor
  // absent; held grows by 1, attended does not.
  const withUnmarked = fixtureSheets().concat([
    sheet("Pathology", "prac", "17", "2026-12-09", [], [])
  ]);
  const m3 = build(withUnmarked, [BOY17], "month", TODAY);
  const cU = m3.rows[0].cells.find(c => c.subject === "Pathology");
  check("B7.1 unmarked in-scope sheet counts in held, not in attended",
    !!cU && cU.held === 4 && cU.attended === 3 && cU.pct === 75,
    JSON.stringify(cU));

  // B8 — the builder never widens scope: given only girls, no boy
  // rows appear; given [], no rows and no subjects leak through.
  const gOnly = build(fixtureSheets(), [GIRL3, GIRL9], "month", TODAY);
  check("B8.1 girls-only input -> only girls rows",
    gOnly.rows.length === 2 && gOnly.rows.every(r => r.student.gender === "أنثى"),
    "rows=" + gOnly.rows.length);
  const empty = build(fixtureSheets(), [], "month", TODAY);
  check("B8.2 empty student list -> no rows, no subjects",
    empty.rows.length === 0 && empty.subjects.length === 0,
    JSON.stringify({ rows: empty.rows.length, subjects: empty.subjects }));
})();

// =====================================================================
// §C — PART B SCOPE: pure helpers (FIX19-REQUIRED, new)
// =====================================================================
section("§C Part B scope — timFix19RepScope19 + helpers");

(function () {
  const scopeOf = loadFnOrNull("timFix19RepScope19");
  const labelOf = loadFnOrNull("timFix19RepScopeLabel19");
  const groupsOf = loadFnOrNull("timFix19RepGenderGroups19");
  const canSee = loadFnOrNull("timFix19RepCanSeeStudent19");
  const sheetOk = loadFnOrNull("timFix19RepScopeAllowsSheet19");
  const schedOk = loadFnOrNull("timFix19RepScopeAllowsSched19");
  const targets = loadFnOrNull("timFix19RepTargetGroups19");

  // C1 — resolution from the cloud row only.
  check("C1.1 Rep row with repScope boys -> boys",
    scopeOf && scopeOf({ role: "Representative", repScope: "boys" }) === "boys",
    scopeOf ? String(scopeOf({ role: "Representative", repScope: "boys" })) : "not implemented");
  check("C1.2 Rep row with repScope girls -> girls",
    scopeOf && scopeOf({ role: "Representative", repScope: "girls" }) === "girls",
    scopeOf ? String(scopeOf({ role: "Representative", repScope: "girls" })) : "not implemented");
  check("C1.3 Rep row with no scope -> empty (fail closed)",
    scopeOf && scopeOf({ role: "Representative" }) === "",
    scopeOf ? JSON.stringify(scopeOf({ role: "Representative" })) : "not implemented");
  check("C1.4 local-only row (_fromLocal) -> empty, never trusted",
    scopeOf && scopeOf({ role: "Representative", repScope: "boys", _fromLocal: true }) === "",
    scopeOf ? JSON.stringify(scopeOf({ role: "Representative", repScope: "boys", _fromLocal: true })) : "not implemented");
  check("C1.5 a Student row carrying a stale repScope -> empty (scope is Rep-only)",
    scopeOf && scopeOf({ role: "Student", repScope: "boys" }) === "",
    scopeOf ? JSON.stringify(scopeOf({ role: "Student", repScope: "boys" })) : "not implemented");
  check("C1.6 garbage scope value -> empty",
    scopeOf && scopeOf({ role: "Representative", repScope: "everyone" }) === "",
    scopeOf ? JSON.stringify(scopeOf({ role: "Representative", repScope: "everyone" })) : "not implemented");

  // C2 — labels + gender groups.
  check("C2.1 boys label names مندوب العيال",
    labelOf && /العيال/.test(String(labelOf("boys"))), labelOf ? labelOf("boys") : "not implemented");
  check("C2.2 girls label names مندوبة البنات",
    labelOf && /البنات/.test(String(labelOf("girls"))), labelOf ? labelOf("girls") : "not implemented");
  check("C2.3 empty scope label says بلا نطاق",
    labelOf && /بلا نطاق/.test(String(labelOf(""))), labelOf ? labelOf("") : "not implemented");
  check("C2.4 boys groups: theo B + prac 10-19",
    groupsOf && (function () { const g = groupsOf("boys"); return g && g.theo === "B" && JSON.stringify(g.prac) === JSON.stringify([10, 11, 12, 13, 14, 15, 16, 17, 18, 19]); })(),
    groupsOf ? JSON.stringify(groupsOf("boys")) : "not implemented");
  check("C2.5 girls groups: theo A + prac 1-9",
    groupsOf && (function () { const g = groupsOf("girls"); return g && g.theo === "A" && JSON.stringify(g.prac) === JSON.stringify([1, 2, 3, 4, 5, 6, 7, 8, 9]); })(),
    groupsOf ? JSON.stringify(groupsOf("girls")) : "not implemented");
  check("C2.6 empty scope -> null groups",
    groupsOf && groupsOf("") === null,
    groupsOf ? JSON.stringify(groupsOf("")) : "not implemented");

  // C3 — student visibility.
  check("C3.1 girls Rep sees a girl", canSee && canSee("girls", "أنثى") === true, canSee ? String(canSee("girls", "أنثى")) : "not implemented");
  check("C3.2 girls Rep does NOT see a boy", canSee && canSee("girls", "ذكر") === false, canSee ? String(canSee("girls", "ذكر")) : "not implemented");
  check("C3.3 boys Rep sees a boy", canSee && canSee("boys", "ذكر") === true, canSee ? String(canSee("boys", "ذكر")) : "not implemented");
  check("C3.4 boys Rep does NOT see a girl", canSee && canSee("boys", "أنثى") === false, canSee ? String(canSee("boys", "أنثى")) : "not implemented");
  check("C3.5 scopeless Rep sees NOBODY", canSee && canSee("", "أنثى") === false && canSee("", "ذكر") === false, canSee ? "checked" : "not implemented");
  check("C3.6 unknown gender string -> not visible (fail closed)",
    canSee && canSee("girls", "???") === false, canSee ? String(canSee("girls", "???")) : "not implemented");

  // C4 — sheet visibility.
  check("C4.1 girls: theo A allowed, theo B refused",
    sheetOk && sheetOk("girls", "theo", "A") === true && sheetOk("girls", "theo", "B") === false,
    sheetOk ? "checked" : "not implemented");
  check("C4.2 girls: prac 3 allowed, prac 17 refused",
    sheetOk && sheetOk("girls", "prac", "3") === true && sheetOk("girls", "prac", "17") === false,
    sheetOk ? "checked" : "not implemented");
  check("C4.3 boys: theo B allowed, prac 10 allowed, prac 9 refused",
    sheetOk && sheetOk("boys", "theo", "B") === true && sheetOk("boys", "prac", "10") === true && sheetOk("boys", "prac", "9") === false,
    sheetOk ? "checked" : "not implemented");
  check("C4.4 scopeless: nothing allowed",
    sheetOk && sheetOk("", "theo", "A") === false && sheetOk("", "prac", "3") === false,
    sheetOk ? "checked" : "not implemented");

  // C5 — schedule fragments.
  check("C5.1 girls: sched-theo-A + sched-prac-5 allowed; sched-theo-B + sched-prac-12 refused",
    schedOk && schedOk("girls", "sched-theo-A") === true && schedOk("girls", "sched-prac-5") === true &&
    schedOk("girls", "sched-theo-B") === false && schedOk("girls", "sched-prac-12") === false,
    schedOk ? "checked" : "not implemented");
  check("C5.2 boys: sched-theo-B + sched-prac-19 allowed; sched-theo-A + sched-prac-9 refused",
    schedOk && schedOk("boys", "sched-theo-B") === true && schedOk("boys", "sched-prac-19") === true &&
    schedOk("boys", "sched-theo-A") === false && schedOk("boys", "sched-prac-9") === false,
    schedOk ? "checked" : "not implemented");
  check("C5.3 scopeless: no fragment allowed",
    schedOk && schedOk("", "sched-theo-A") === false,
    schedOk ? "checked" : "not implemented");

  // C6 — upload targets: exact labels the server accepts.
  check("C6.1 girls lecture targets: Group A + prac 01-09 only, no All, no B, no prac 10",
    targets && (function () {
      const t = targets("girls", "lecture");
      return Array.isArray(t) && t.indexOf("Group A – البنات") !== -1 && t.indexOf("Practical Group 01") !== -1 &&
        t.indexOf("Practical Group 09") !== -1 && t.indexOf("All") === -1 &&
        t.indexOf("Group B – العيال") === -1 && t.indexOf("Practical Group 10") === -1;
    })(),
    targets ? JSON.stringify(targets("girls", "lecture")) : "not implemented");
  check("C6.2 girls malzama targets: All IS allowed (handout goes to everyone)",
    targets && (function () { const t = targets("girls", "malzama"); return Array.isArray(t) && t.indexOf("All") !== -1; })(),
    targets ? JSON.stringify(targets("girls", "malzama")) : "not implemented");
  check("C6.3 boys lecture targets: Group B + prac 10-19 only, no All, no A, no prac 9",
    targets && (function () {
      const t = targets("boys", "lecture");
      return Array.isArray(t) && t.indexOf("Group B – العيال") !== -1 && t.indexOf("Practical Group 10") !== -1 &&
        t.indexOf("Practical Group 19") !== -1 && t.indexOf("All") === -1 &&
        t.indexOf("Group A – البنات") === -1 && t.indexOf("Practical Group 09") === -1;
    })(),
    targets ? JSON.stringify(targets("boys", "lecture")) : "not implemented");
  check("C6.4 scopeless Rep: no targets at all",
    targets && (function () { const t = targets("", "lecture"); return Array.isArray(t) && t.length === 0; })(),
    targets ? JSON.stringify(targets("", "lecture")) : "not implemented");
})();

// =====================================================================
// §D — SKIP stubs (implementation-bound)
// =====================================================================
section("§D Implementation-bound (SKIP)");
skip("D1 period picker offers all six periods in the §68 matrix + the university report block", "rendering — bind in implementation");
skip("D2 university report block renders in the attendance-sheets view AND as a reports-center type with PDF/CSV/print", "rendering — bind in implementation");
skip("D3 promotion form shows the gender choice when role = Representative (Users panel + SA Google accounts card)", "rendering — bind in implementation");
skip("D4 scopeless Rep sees the honest 'no scope' banner instead of any data", "rendering — bind in implementation");
skip("D5 Rep dashboard shows scope-filtered counts + the scope label", "rendering — bind in implementation");
skip("D6 tim_google_admin_upsert verify block checks rep_scope", "RPC wiring — bind in implementation");
skip("D7 lookup SELECT lists include rep_scope (graceful degradation kept)", "RPC wiring — bind in implementation");
skip("D8 student «ملخص حضوري» period picker (attended exact; pct لا بيانات until H-19-4)", "rendering — bind in implementation");

// ---- summary -----------------------------------------------------------
console.log("\nrep-fix19: " + pass + " passed, " + fail + " failed, " + skipped + " skipped");
if (failures.length) { console.log("FAILURES:\n  - " + failures.join("\n  - ")); }
process.exit(fail ? 1 : 0);
