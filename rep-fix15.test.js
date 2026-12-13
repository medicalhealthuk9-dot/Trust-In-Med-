// =====================================================================
// TRUST IN MED — Phase 2 Fix 15 (student-page audit + per-subject
// Library + automatic offline save) harness.
// Self-contained, no dependencies: `node rep-fix15.test.js`
// — exits 0 when every check passes.
//
// Owner report (2026-12-10 21:53 +03, verbatim):
// «شوفي في صفحة الطالب ايش الشيء الناقص. وإذا هناك شيء ناقص
// صلحيه من السحابة مثلا حق المكتبة أو المحاضرات ضروري أن ينزلين
// كل مادة إلى مكتبتها. وأن يكون الحفظ عند الطالب أول ما ينشر إلى
// السحابة، ويصل إلى كل ملف ملزمة تصل إلى كل طالب. تحفظ عنده
// مباشرة أول ما يفتح الإنترنت، ليس بالضرورة يعمل عليها تنسيق،
// وإنما تنزل تلقائيا على هواتف الطلاب اللي معاهم حساب Google»
//
// AUDIT (proven by code trace on head 8ddc1711 / build b1e2f24c9860):
//   * PRESENT: name + رقم القيد + groups on the personal page;
//     schedule (own groups); attendance summary; results («نتيجتي»);
//     what's-new inbox (Fix 9); Library view with per-subject
//     pickers (§85/§87) for the cloud + saved tabs; auto-save §83
//     ON by default into IndexedDB, scoped to the student's own
//     groups, skipping already-saved files, with a «✓ محفوظة في
//     جهازك» badge; 'All' ملزمة visible to every student.
//   * MISSING (1): NO per-subject library ON THE PERSONAL PAGE —
//     lectures there are only a flat today/tomorrow list
//     (renderTimLfStudentCloudSection); a student had to leave his
//     page to browse by subject.
//   * MISSING (2): NO background sync — timLfRefresh ran only on
//     view render (bindTimLfEvents) and on tab-visibility return.
//     No periodic timer, no `online` hook (the only `online`
//     listener updated the Fix 9 net pill), no boot hook for
//     lectures. A file published while the app sat open was never
//     fetched/saved until the student navigated.
//   * MISSING (3): no literal «محفوظ دون إنترنت» marker on cached
//     cloud cards.
// FIX 15: (a) a per-subject library section on the personal page
// («📚 مكتبة موادّي»), one visible block per subject, fed from the
// same in-scope cloud list; (b) a 5-minute background sync +
// `online` hook + prompt post-install sync, student-only, gated by
// the pure timFix15SyncShouldRun15 gate; (c) the «📴 محفوظ دون
// إنترنت» badge on cached cloud cards.
// HONESTY (hard constraint): the save is the in-app IndexedDB
// cache — a web app CANNOT silently write into the phone's
// Downloads folder, so no download prompt is ever triggered and
// nothing here claims the file lands in Downloads.
// NOTE: no live Supabase here — every cloud answer is a fixture.
// The owner still confirms on a real phone (see the Fix 15 report).
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");
const { execSync } = require("child_process");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as rep-fix11.test.js) -------------------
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
  const code = names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
function esc(s) { return String(s == null ? "" : s); }

// ================= 1. UNIT — subject grouping =========================
section("1. Unit — per-subject grouping (Fix 15 §A)");
{
  const fns = loadFns(["timLibGroup83", "timLibSubjectGroupsOf85"], {});
  const recs = [
    { id: "1", subject: "Pathology", title: "L1", created_at: "2026-12-10T10:00:00Z" },
    { id: "2", subject: "Microbiology", title: "M1", created_at: "2026-12-10T11:00:00Z" },
    { id: "3", subject: "Pathology", title: "L2", created_at: "2026-12-10T09:00:00Z" },
    { id: "4", subject: "", title: "NoSubj", created_at: "2026-12-10T12:00:00Z" }
  ];
  const g83 = fns.timLibGroup83(recs);
  check("A: timLibGroup83 makes one group per subject", g83.length === 3, JSON.stringify(g83.map(g => g.subject)));
  check("A: timLibGroup83 groups Pathology's 2 files together", (g83.find(g => g.subject === "Pathology") || { items: [] }).items.length === 2);
  check("A: timLibGroup83 sorts newest first inside a subject", (g83.find(g => g.subject === "Pathology") || { items: [] }).items[0].id === "1");
  check("A: timLibGroup83 files a missing subject under عام", (g83.find(g => g.subject === "عام") || { items: [] }).items.length === 1);
  const g85 = fns.timLibSubjectGroupsOf85(recs);
  check("A: timLibSubjectGroupsOf85 makes one group per subject", g85.length === 3);
  check("A: timLibSubjectGroupsOf85 keeps Pathology's 2 files together", (g85.find(g => g.subject === "Pathology") || { items: [] }).items.length === 2);
  check("A: timLibSubjectGroupsOf85 files a missing subject under عام", (g85.find(g => g.subject === "عام") || { items: [] }).items.length === 1);
}

// ================= 2. UNIT — scope filter ============================
section("2. Unit — in-scope only: own groups + 'All' ملزمة (Fix 15 §B)");
{
  const student = () => ({ prac: "17", theoLabel: "Group B – العيال" });
  const fns = loadFns(["timLfOwnGroupItems", "timMultiGroupVisibleForStudent", "timMultiGroupParse"], {
    ui: { role: "Student" },
    timLinkedStudentInfo: student
  });
  const items = [
    { id: "f-all", target_group: "All" },
    { id: "f-own-prac", target_group: "Practical Group 17" },
    { id: "f-own-theo", target_group: "Group B – العيال" },
    { id: "f-multi", target_group: "Practical Group 05 | Practical Group 17" },
    { id: "f-other-prac", target_group: "Practical Group 05" },
    { id: "f-other-theo", target_group: "Group A – البنات" },
    { id: "f-untargeted", target_group: "" }
  ];
  const kept = fns.timLfOwnGroupItems(items).map(x => x.id);
  check("B: 'All' ملزمة kept for every student", kept.indexOf("f-all") !== -1);
  check("B: own practical group kept", kept.indexOf("f-own-prac") !== -1);
  check("B: own theory group kept", kept.indexOf("f-own-theo") !== -1);
  check("B: multi-group file kept when ANY label is his", kept.indexOf("f-multi") !== -1);
  check("B: other practical group EXCLUDED", kept.indexOf("f-other-prac") === -1);
  check("B: other theory group EXCLUDED", kept.indexOf("f-other-theo") === -1);
  check("B: untargeted legacy row still visible (server drops it from readers)", kept.indexOf("f-untargeted") !== -1);
  const unlinked = loadFns(["timLfOwnGroupItems"], {
    ui: { role: "Student" },
    timLinkedStudentInfo: () => null,
    timMultiGroupVisibleForStudent: fns.timMultiGroupVisibleForStudent,
    timMultiGroupParse: fns.timMultiGroupParse
  });
  check("B: unlinked student gets NOTHING (fail closed)", unlinked.timLfOwnGroupItems(items).length === 0);
  const staff = loadFns(["timLfOwnGroupItems"], {
    ui: { role: "Representative" },
    timLinkedStudentInfo: student,
    timMultiGroupVisibleForStudent: fns.timMultiGroupVisibleForStudent,
    timMultiGroupParse: fns.timMultiGroupParse
  });
  check("B: non-student filter is a no-op (staff see their own lists)", staff.timLfOwnGroupItems(items).length === items.length);
}

// ================= 3. UNIT — sync gate ===============================
section("3. Unit — background-sync gate, pure (Fix 15 §B)");
{
  const fns = loadFns(["timFix15SyncShouldRun15"], {});
  const base = { role: "Student", online: true, hidden: false, autoEnabled: true, linkedRegId: "27120034", hasCode: true, hasGoogleEmail: true, fetching: false, nowMs: 1000000, lastSyncAtMs: 0, minIntervalMs: 300000 };
  check("C: gate passes for a signed-in Google student, online, auto-save on", fns.timFix15SyncShouldRun15(base) === true);
  check("C: gate passes for a Google-only student (no code in memory)", fns.timFix15SyncShouldRun15(Object.assign({}, base, { hasCode: false })) === true);
  check("C: gate FAILS with no proven session (no code AND no Google email)", fns.timFix15SyncShouldRun15(Object.assign({}, base, { hasCode: false, hasGoogleEmail: false })) === false);
  check("C: gate FAILS for an unlinked student (no رقم القيد)", fns.timFix15SyncShouldRun15(Object.assign({}, base, { linkedRegId: "" })) === false);
  check("C: gate FAILS for non-students (Rep/Admin/Doctor)", fns.timFix15SyncShouldRun15(Object.assign({}, base, { role: "Representative" })) === false && fns.timFix15SyncShouldRun15(Object.assign({}, base, { role: "Doctor" })) === false);
  check("C: gate FAILS offline", fns.timFix15SyncShouldRun15(Object.assign({}, base, { online: false })) === false);
  check("C: gate FAILS when the tab is hidden", fns.timFix15SyncShouldRun15(Object.assign({}, base, { hidden: true })) === false);
  check("C: gate FAILS when auto-save is toggled off", fns.timFix15SyncShouldRun15(Object.assign({}, base, { autoEnabled: false })) === false);
  check("C: gate FAILS while a fetch is already in flight", fns.timFix15SyncShouldRun15(Object.assign({}, base, { fetching: true })) === false);
  check("C: gate FAILS within 5 min of the last sync", fns.timFix15SyncShouldRun15(Object.assign({}, base, { lastSyncAtMs: 900000 })) === false);
  check("C: gate passes after 5 min elapsed", fns.timFix15SyncShouldRun15(Object.assign({}, base, { lastSyncAtMs: 600000 })) === true);
}

// ================= 4. UNIT — personal-page section ===================
section("4. Unit — per-subject library section on the personal page (Fix 15 §A)");
{
  const cloudItems = [
    { id: "f1", subject: "Pathology", title: "Path L1", file_name: "p1.pdf", target_group: "All", batch: "Batch 11" },
    { id: "f2", subject: "Pathology", title: "Path L2", file_name: "p2.pdf", target_group: "Practical Group 17", batch: "Batch 11" },
    { id: "f3", subject: "Microbiology", title: "Micro L1", file_name: "m1.pdf", target_group: "Group B – العيال", batch: "Batch 11" },
    { id: "f4", subject: "Anatomy", title: "Anat L1", file_name: "a1.pdf", target_group: "Practical Group 05", batch: "Batch 11" }
  ];
  const savedIds = { f1: true };
  const mk = (over) => {
    const g = Object.assign({
      timLfState: { available: true, lastFetchAt: 123456 },
      timLinkedStudentInfo: () => ({ prac: "17", theoLabel: "Group B – العيال" }),
      ui: { role: "Student" },
      timLfItems: () => cloudItems,
      timLfOwnGroupItems: null, // filled below with the real one
      extState: { studentProfile: { studentId: "27120034", batch: "Batch 11" } },
      navigator: { onLine: true },
      window: {},
      timLib83State: { savedIds: savedIds },
      timLibSubjectGroupsOf85: null, // filled below with the real one
      timLibGroup83: null,
      timLfCardHtml: (f) => '<div class="card">' + esc(f.title) + (savedIds[f.id] ? " 📴 محفوظ دون إنترنت" : "") + "</div>",
      escapeHtml: esc
    }, over || {});
    return g;
  };
  // Wire the REAL scope filter + grouping into the sandbox.
  const realScope = loadFns(["timLfOwnGroupItems", "timMultiGroupVisibleForStudent", "timMultiGroupParse"], {
    ui: { role: "Student" },
    timLinkedStudentInfo: () => ({ prac: "17", theoLabel: "Group B – العيال" })
  });
  const realGroup = loadFns(["timLibSubjectGroupsOf85", "timLibGroup83"], {});
  const globals = mk({
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibSubjectGroupsOf85: realGroup.timLibSubjectGroupsOf85,
    timLibGroup83: realGroup.timLibGroup83
  });
  const fns = loadFns(["renderTimLfStudentSubjectLibrary15"], globals);
  const out = fns.renderTimLfStudentSubjectLibrary15();
  check("D: section header says «مكتبة موادّي — كل مادة في مكتبتها»", out.indexOf("مكتبة موادّي") !== -1 && out.indexOf("كل مادة في مكتبتها") !== -1);
  check("D: Pathology gets its own library block (2 files)", out.indexOf("📖 Pathology (2)") !== -1);
  check("D: Microbiology gets its own library block (1 file)", out.indexOf("📖 Microbiology (1)") !== -1);
  check("D: out-of-scope Anatomy file is NOT in the section", out.indexOf("Anat L1") === -1 && out.indexOf("Anatomy") === -1);
  check("D: header counts saved-offline files honestly (1 of 3)", out.indexOf("محفوظ في التطبيق دون إنترنت: 1 من 3") !== -1);
  check("D: saved file's card carries the «محفوظ دون إنترنت» marker", out.indexOf("Path L1") !== -1 && out.indexOf("📴 محفوظ دون إنترنت") !== -1);
  check("D: honest label — in-app cache, not the Downloads folder", out.indexOf("ليست في مجلد التنزيلات") !== -1);
  // Unlinked student → honest note, no files.
  const unlinked = loadFns(["renderTimLfStudentSubjectLibrary15"], mk({
    timLinkedStudentInfo: () => null,
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibSubjectGroupsOf85: realGroup.timLibSubjectGroupsOf85,
    timLibGroup83: realGroup.timLibGroup83
  }));
  const outU = unlinked.renderTimLfStudentSubjectLibrary15();
  check("D: unlinked student sees the link-first note, no files", outU.indexOf("اربط رقم قيدك") !== -1 && outU.indexOf("Path L1") === -1);
  // Not fetched yet → silent (no stale empty state).
  const fresh = loadFns(["renderTimLfStudentSubjectLibrary15"], mk({
    timLfState: { available: true, lastFetchAt: 0 },
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibSubjectGroupsOf85: realGroup.timLibSubjectGroupsOf85,
    timLibGroup83: realGroup.timLibGroup83
  }));
  check("D: not-fetched-yet renders nothing (no fake empty state)", fresh.renderTimLfStudentSubjectLibrary15() === "");
  // SQL not run → honest note.
  const noSql = loadFns(["renderTimLfStudentSubjectLibrary15"], mk({
    timLfState: { available: false, lastFetchAt: 0 },
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibSubjectGroupsOf85: realGroup.timLibSubjectGroupsOf85,
    timLibGroup83: realGroup.timLibGroup83
  }));
  check("D: SQL-not-run renders the honest not-enabled note", noSql.renderTimLfStudentSubjectLibrary15().indexOf("غير مفعّلة بعد على الخادم") !== -1);
}

// ================= 5. BEHAVIOURAL — auto-download ====================
section("5. Behavioural — auto-download fetches only in-scope, unsaved files (Fix 15 §B/D)");
(async () => {
  const getCalls = [];
  const putCalls = [];
  const items = [
    { id: "f-all", subject: "Pathology", title: "Malzama All", file_name: "all.pdf", target_group: "All", size_bytes: 10, created_at: "2026-12-10T10:00:00Z" },
    { id: "f-own", subject: "Microbiology", title: "Micro 17", file_name: "m17.pdf", target_group: "Practical Group 17", size_bytes: 10, created_at: "2026-12-10T10:00:00Z" },
    { id: "f-saved", subject: "Pathology", title: "Path saved", file_name: "ps.pdf", target_group: "Group B – العيال", size_bytes: 10, created_at: "2026-12-10T10:00:00Z" },
    { id: "f-other", subject: "Anatomy", title: "Anat 5", file_name: "a5.pdf", target_group: "Practical Group 05", size_bytes: 10, created_at: "2026-12-10T10:00:00Z" }
  ];
  const state83 = { autoPromise: null, savedIds: { "f-saved": true }, downloading: {}, records: [] };
  const realScope = loadFns(["timLfOwnGroupItems", "timMultiGroupVisibleForStudent", "timMultiGroupParse"], {
    ui: { role: "Student" },
    timLinkedStudentInfo: () => ({ prac: "17", theoLabel: "Group B – العيال" })
  });
  const fns = loadFns(["timLibAutoDownload83", "timLibAutoEnabled83", "timLibRecordFromItem83"], {
    timLib83State: state83,
    navigator: { onLine: true },
    timLibIdbAvailable83: () => true,
    timLfGet: async (id) => { getCalls.push(id); return { ok: true, dataBase64: "QUJD", fileName: "x.pdf", mimeType: "application/pdf" }; },
    timLfItems: () => items,
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibRefreshIndex83: async () => {},
    timLibBadgeSync83: () => {},
    timLibDbPut83: async (rec) => { putCalls.push(rec.id); return true; },
    extState: {}
  });
  check("E: auto-save is ON by default (no toggle tap needed)", fns.timLibAutoEnabled83() === true);
  await fns.timLibAutoDownload83();
  check("E: already-saved file is NOT re-fetched", getCalls.indexOf("f-saved") === -1, JSON.stringify(getCalls));
  check("E: out-of-scope file is NEVER fetched", getCalls.indexOf("f-other") === -1, JSON.stringify(getCalls));
  check("E: 'All' ملزمة IS fetched for every student", getCalls.indexOf("f-all") !== -1, JSON.stringify(getCalls));
  check("E: own-group file IS fetched", getCalls.indexOf("f-own") !== -1, JSON.stringify(getCalls));
  check("E: fetched files are stored (IndexedDB put)", putCalls.indexOf("f-all") !== -1 && putCalls.indexOf("f-own") !== -1, JSON.stringify(putCalls));
  check("E: after the run every in-scope file is marked saved", state83.savedIds["f-all"] === true && state83.savedIds["f-own"] === true && state83.savedIds["f-saved"] === true);
  // Toggle OFF → nothing fetched at all.
  const getCalls2 = [];
  const state83b = { autoPromise: null, savedIds: {}, downloading: {}, records: [] };
  const fnsOff = loadFns(["timLibAutoDownload83", "timLibAutoEnabled83"], {
    timLib83State: state83b,
    navigator: { onLine: true },
    timLibIdbAvailable83: () => true,
    timLfGet: async (id) => { getCalls2.push(id); return { ok: true, dataBase64: "QUJD" }; },
    timLfItems: () => items,
    timLfOwnGroupItems: realScope.timLfOwnGroupItems,
    timLibRefreshIndex83: async () => {},
    timLibBadgeSync83: () => {},
    timLibDbPut83: async () => true,
    extState: { libraryAuto83: false }
  });
  await fnsOff.timLibAutoDownload83();
  check("E: auto-save OFF fetches nothing", getCalls2.length === 0, JSON.stringify(getCalls2));

  // ================= 6. BEHAVIOURAL — offline open =================
  section("6. Behavioural — offline open of a cached file needs no network (Fix 15 §E)");
  {
    let viewerArgs = null;
    let fetchCalls = 0;
    let rpcCalls = 0;
    const fns6 = loadFns(["timLibOpenLocal83", "timLibFindLocal83"], {
      timLib83State: { records: [{ id: "f1", title: "Path L1", file_name: "p1.pdf", mime_type: "application/pdf", data_base64: "QUJD" }] },
      timLibDbGet83: async (id) => null,
      timLfBase64ToBlob: () => ({ size: 3 }),
      timLfShowInViewer: (meta, blob, b64, local) => { viewerArgs = { meta: meta, local: local }; },
      showToast: () => {},
      fetch: () => { fetchCalls++; throw new Error("network used"); },
      timLfRpc: () => { rpcCalls++; throw new Error("rpc used"); }
    });
    await fns6.timLibOpenLocal83("f1");
    check("F: cached file opens from the device record (no fetch)", viewerArgs !== null && viewerArgs.meta && viewerArgs.meta.title === "Path L1");
    check("F: offline open marks the file as local", viewerArgs !== null && viewerArgs.local === true);
    check("F: offline open made zero network calls", fetchCalls === 0 && rpcCalls === 0);
  }

  // ================= 7. STATIC WIRING ==============================
  section("7. Static wiring — Fix 15 is installed and honest");
  check("G: personal-page composition renders the per-subject library section", html.indexOf("renderTimLfStudentSubjectLibrary15()") !== -1 && html.indexOf('typeof renderTimLfStudentSubjectLibrary15 === "function" ? renderTimLfStudentSubjectLibrary15() : ""') !== -1);
  check("G: background sync installs a 5-minute interval", /setInterval\(function \(\) \{ try \{ timFix15BackgroundSync15\(\); \} catch \(e\) \{\} \}, TIM_FIX15_SYNC_MS\)/.test(html));
  check("G: background sync hooks the `online` event", html.indexOf('addEventListener("online", function ()') !== -1 && html.indexOf("timFix15BackgroundSync15") !== -1);
  check("G: sync calls timLfRefresh (which triggers §83 auto-download)", extractFn(html, "timFix15BackgroundSync15").indexOf("timLfRefresh(false)") !== -1);
  check("G: sync is gated — refresh runs only if the gate passes", extractFn(html, "timFix15BackgroundSync15").indexOf("timFix15SyncShouldRun15(gate)") !== -1);
  check("G: cached cloud cards carry the «محفوظ دون إنترنت» marker", extractFn(html, "timLibBadgeInner83").indexOf("محفوظ دون إنترنت") !== -1);
  check("G: no new code claims files land in Downloads (only the honest negation)", (function () {
    const i = html.indexOf("AUTOMATIC OFFLINE SAVE — background sync");
    const end = html.indexOf("try { timFix15InstallBackgroundSync15(); } catch (e) {}", i);
    if (i === -1 || end === -1) return false;
    const regions = [html.slice(i, end), extractFn(html, "timLibBadgeInner83"), extractFn(html, "renderTimLfStudentSubjectLibrary15")];
    const all = regions.join("\n");
    const hits = (all.match(/التنزيلات/g) || []).length;
    return hits === 1 && all.indexOf("ليست في مجلد التنزيلات") !== -1;
  })());
  check("G: Fix 15 adds no secret (no tim:: hash literal, no 64-hex in the new code)", (function () {
    const i = html.indexOf("AUTOMATIC OFFLINE SAVE — background sync");
    const end = html.indexOf("try { timFix15InstallBackgroundSync15(); } catch (e) {}", i);
    if (i === -1 || end === -1) return false;
    const parts = [html.slice(i, end), extractFn(html, "timLibBadgeInner83"), extractFn(html, "renderTimLfStudentSubjectLibrary15")];
    return parts.every(p => p.indexOf("tim::") === -1 && !/[0-9a-f]{64}/.test(p));
  })());
  check("G: the local-library section still reads only the on-device index (no fetch/rpc)", (function () {
    const src = extractFn(html, "renderTimLibLocalSection83");
    return src.indexOf("fetch(") === -1 && src.indexOf("timLfRpc") === -1 && src.indexOf(".rpc(") === -1;
  })());
  // Main script compiles. External split: it lives in tim-app.js
  // now (linked from index.html), so node --check that file
  // directly — no temp copy — and compile index.html's inline
  // blocks too.
  try {
    const indexHtml = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
    if (!/<script[^>]+src="\/tim-app\.js"/.test(indexHtml)) throw new Error("index.html does not link /tim-app.js");
    execSync("node --check " + JSON.stringify(path.join(ROOT, "tim-app.js")), { stdio: "ignore" });
    [...indexHtml.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)]
      .filter(m => !/src\s*=/.test(m[1]) && !/type\s*=\s*["']application\/ld\+json/.test(m[1]))
      .forEach((m, i) => { new vm.Script(m[2], { filename: "index.html:inline-script-" + i }); });
    check("G: main script tim-app.js + inline blocks compile (node --check)", true);
  } catch (e) {
    check("G: main script tim-app.js + inline blocks compile (node --check)", false, String(e && e.message || e));
  }

  // ================= SUMMARY =======================================
  console.log("\n================ RESULT ================");
  console.log("PASS: " + pass + "  FAIL: " + fail);
  if (failures.length) console.log("Failures:\n- " + failures.join("\n- "));
  process.exit(fail ? 1 : 0);
})().catch(e => { console.error("HARNESS CRASH:", e); process.exit(2); });
