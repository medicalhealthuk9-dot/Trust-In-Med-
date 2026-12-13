// =====================================================================
// TRUST IN MED — Phase 2 Fix 12 (world-class features) verification
// harness. Self-contained, no dependencies:
// `node rep-fix12.test.js` — exits 0 when every check passes.
// Five layers (same pattern as rep-fix9.test.js):
//   1. Unit tests of the pure helpers, extracted from index.html and
//      evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulation on a mock cloud: quiz list is scope-
//      filtered and answer-free, submit grades server-side and the
//      best score is kept; messaging threads group per other party
//      and never show another student's rows; analytics computed
//      from fixture sheets finds the at-risk students.
//   3. Static wiring tests: the Fix 12 cards live on the right
//      views (student portal, doctor portal, dashboard, reports,
//      add-hub), the bindings are called from the render chain, the
//      results trend rides inside «نتيجتي», the larger-text option
//      sits next to dark mode, and nothing from the deliberately-
//      NOT-implemented list (§H: AMBOSS, FCM/push, video streaming,
//      GPA, guardian alerts, books library) was added.
//   4. SQL shape tests: tim_fix12.sql must define the three tables
//      + the fourteen RPCs, RLS with no direct policies, and
//      grants. No psql here — SQL is shape-checked only; the
//      parent runs the file in Supabase (and fix12-pglite-test.mjs
//      runs it for real).
//   5. JS syntax check: every inline <script> block in index.html
//      must compile.
// NOTE: there is no live Supabase here, so every cloud answer is a
// fixture. The owner still confirms on a real phone (see the Fix 12
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));
const sql = fs.readFileSync(path.join(ROOT, "tim_fix12.sql"), "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers --------------------------------------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\\]\\\\]/g, "\\$&") + "\\s*\\(").exec(src);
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
function extractConst(src, name) {
  const m = new RegExp("const " + name.replace(/[.*+?^${}()|[\\]\\\\]/g, "\\$&") + "\\s*=\\s*\\{").exec(src);
  if (!m) throw new Error("const not found: " + name);
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(m.index, j + 1) + ";";
}
function loadFns(names, globals, consts) {
  const code = (consts || []).map(n => extractConst(html, n)).join("\n") + "\n"
    + names.map(n => extractFn(html, n)).join("\n")
    + "\nthis.__out = {" + names.concat(consts || []).join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  // Expose the sandbox realm's Date: app code checks
  // `instanceof Date`, which a host-realm Date fails inside vm —
  // tests passing a Date in must construct it from this.
  sandbox.__out.__Date = vm.runInContext("Date", sandbox);
  return sandbox.__out;
}
function esc(s) {
  if (s === null || s === undefined) return "";
  return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;").replace(/`/g, "&#96;");
}
function countOccurrences(hay, needle) {
  let n = 0, i = 0;
  while ((i = hay.indexOf(needle, i)) !== -1) { n++; i += needle.length; }
  return n;
}

// =====================================================================
// 1. Pure helpers
// =====================================================================
section("1. Pure helpers (timFix12*)");
let PURE = null;
try {
  PURE = loadFns([
    "timFix12NormName", "timGenderNorm", "timTheoLetterFor", "timFix12TheoLetterOf", "timFix12QuizScopeMatch", "timBundle96QuizConsistent96",
    "timFix12GradeQuiz", "timFix12QuizScopeLabel", "timFix12ResultsTrend",
    "timFix12ResultsTrendHtml", "timFix12AttAnalytics", "timFix12ParseTime",
    "timFix12NextWeekdayDate", "timFix12IcsEscape", "timFix12IcsDateTime",
    "timFix12BuildIcs", "timFix12GroupThreads"
  ], { escapeHtml: esc });
} catch (e) {
  check("Fix 12 pure helpers exist in index.html (block spliced)", false, e.message);
}
if (PURE) {

check("scope: all matches anyone", PURE.timFix12QuizScopeMatch({ scope_kind: "all" }, 17, "B") === true);
check("scope: prac-17 matches 17, not 5", PURE.timFix12QuizScopeMatch({ scope_kind: "prac", scope_value: "17" }, 17, "B") === true && PURE.timFix12QuizScopeMatch({ scope_kind: "prac", scope_value: "17" }, 5, "B") === false);
check("scope: theo-A matches A only (Bundle96 #41: prac17+theoA contradictory = closed)", PURE.timFix12QuizScopeMatch({ scope_kind: "theo", scope_value: "A" }, 3, "A") === true && PURE.timFix12QuizScopeMatch({ scope_kind: "theo", scope_value: "A" }, 17, "B") === false && PURE.timFix12QuizScopeMatch({ scope_kind: "theo", scope_value: "A" }, 17, "A") === false);
check("scope: unknown client scope fails closed (Fix 23 cell 53)", PURE.timFix12QuizScopeMatch({ scope_kind: "prac", scope_value: "17" }, null, "") === false && PURE.timFix12QuizScopeMatch({ scope_kind: "all" }, null, "") === true && PURE.timFix12QuizScopeMatch({ scope_kind: "prac", scope_value: "05,5" }, 5, "A") === true);
check("scope labels prac/theo/all", PURE.timFix12QuizScopeLabel({ scope_kind: "prac", scope_value: "3" }) === "عملي — المجموعة 3" && PURE.timFix12QuizScopeLabel({ scope_kind: "theo", scope_value: "b" }) === "نظري — Group B" && PURE.timFix12QuizScopeLabel({ scope_kind: "all" }) === "كل الدفعة");
check("theo letter from theoGroup/gender", PURE.timFix12TheoLetterOf({ theoGroup: "Group A" }) === "A" && PURE.timFix12TheoLetterOf({ gender: "ذكر" }) === "B" && PURE.timFix12TheoLetterOf({}) === "");

{
  const q = { questions: [{ q: "q1", choices: ["a", "b"], answer: 1, explain: "e1" }, { q: "q2", choices: ["a", "b"], answer: 0, explain: "" }] };
  const g = PURE.timFix12GradeQuiz(q, [1, 0]);
  check("grade: all correct 2/2 + feedback", g.score === 2 && g.total === 2 && g.feedback[0].correct === true && g.feedback[0].explain === "e1");
  const g2 = PURE.timFix12GradeQuiz(q, [0, 0]);
  check("grade: one wrong 1/2", g2.score === 1 && g2.feedback[0].correct === false && g2.feedback[0].answer === 1);
}

{
  const rows = [
    { exam_name: "اختبار 1", subject: "Pathology", result: "ممتاز", score: 92 },
    { exam_name: "اختبار 1", subject: "Microbiology", result: "جيد جدا", score: 84 },
    { exam_name: "اختبار 2", subject: "Pathology", result: "ممتاز", score: 95 },
    { exam_name: "اختبار 2", subject: "Anatomy", result: "مقبول", score: null }
  ];
  const t = PURE.timFix12ResultsTrend(rows);
  check("trend: per-exam avg (88, 95)", t.exams.length === 2 && t.exams[0].avg === 88 && t.exams[1].avg === 95, JSON.stringify(t.exams));
  check("trend: unscored row counts but skips avg", t.exams[1].n === 2 && t.exams[1].scored === 1);
  check("trend: per-subject avg Pathology 93.5", (t.subjects.find(s => s.subject === "Pathology") || {}).avg === 93.5);
  check("trend: overall (92+84+95)/3 = 90.33", t.overall === 90.33, String(t.overall));
  const htmlOut = PURE.timFix12ResultsTrendHtml(rows);
  check("trend html: mentions overall + subject", htmlOut.indexOf("90.33") !== -1 && htmlOut.indexOf("Pathology") !== -1);
  check("trend: empty rows → empty html", PURE.timFix12ResultsTrendHtml([]) === "");
}

{
  const sheets = [
    { subject: "Pathology", kind: "prac", grp: "17", session_date: "2026-12-01", payload: { present: ["g17|أحمد محمد", "g17|خالد حسن"], absent: ["g17|سعيد علي"] } },
    { subject: "Pathology", kind: "prac", grp: "17", session_date: "2026-12-02", payload: { present: ["g17|أحمد محمد"], absent: ["g17|خالد حسن", "g17|سعيد علي"] } },
    { subject: "Microbiology", kind: "theo", grp: "B", session_date: "2026-12-01", payload: { present: ["g17|أحمد محمد"], absent: [] } }
  ];
  const roster = [
    { name: "أحمد محمد", studentCode: "27120001", pracGroup: 17, gender: "ذكر" },
    { name: "خالد حسن", studentCode: "27120003", pracGroup: 17, gender: "ذكر" },
    { name: "سعيد علي", studentCode: "27120004", pracGroup: 17, gender: "ذكر" },
    { name: "بلا مجموعة", studentCode: "27120005" }
  ];
  const a = PURE.timFix12AttAnalytics(sheets, roster);
  check("analytics: 3 sheets counted", a.sheetsCount === 3);
  check("analytics: Pathology rate 3/6 = 50%", (a.subjects.find(s => s.subject === "Pathology") || {}).rate === 50, JSON.stringify(a.subjects));
  check("analytics: at-risk = سعيد (0%) + خالد (33% held), worst first", a.atRisk.length === 2 && a.atRisk[0].name === "سعيد علي" && a.atRisk[0].pct === 0 && a.atRisk[1].name === "خالد حسن" && a.atRisk[1].pct === 33, JSON.stringify(a.atRisk));
  check("analytics: أحمد 3/3 = 100% not at risk", a.atRisk.every(x => x.name !== "أحمد محمد"));
  check("analytics: group prac-17 rate 50%, theo-B 33% held", (a.groups.find(g => g.key === "prac-17") || {}).rate === 50 && (a.groups.find(g => g.key === "theo-B") || {}).rate === 33);
  check("analytics: roster row without group counted as unmatched, never guessed", a.unmatched === 1 && a.studentsCounted === 3);
  check("analytics: empty sheets → empty", PURE.timFix12AttAnalytics([], roster).sheetsCount === 0 && PURE.timFix12AttAnalytics([], roster).atRisk.length === 0);
}

{
  check("parseTime: 08:30, 2:15 PM, junk", JSON.stringify(PURE.timFix12ParseTime("08:30")) === JSON.stringify({ h: 8, m: 30 }) && JSON.stringify(PURE.timFix12ParseTime("2:15 PM")) === JSON.stringify({ h: 14, m: 15 }) && PURE.timFix12ParseTime("غداً") === null);
  const base = new PURE.__Date(2026, 11, 10, 9, 0, 0); // Thu 2026-12-10, vm-realm Date (instanceof check in timFix12BuildIcs)
  const sat = PURE.timFix12NextWeekdayDate("Saturday", base);
  check("next Saturday from Thu 2026-12-10 is 2026-12-12", sat && sat.getFullYear() === 2026 && sat.getMonth() === 11 && sat.getDate() === 12, sat && sat.toDateString());
  check("next Thursday from Thu is today", PURE.timFix12NextWeekdayDate("Thursday", base).getDate() === 10);
  check("unknown day → null", PURE.timFix12NextWeekdayDate("Funday", base) === null);
  const items = [
    { day: "Saturday", startTime: "08:00", endTime: "09:30", subject: "Pathology", doctor: "د. خلدون", location: "قاعة 1", topic: "التهاب", activityType: "Practical Lectures" },
    { day: "Saturday", startTime: "08:00", endTime: "09:30", subject: "Pathology", doctor: "د. خلدون", location: "قاعة 1", topic: "التهاب", activityType: "Practical Lectures" },
    { day: "Funday", startTime: "08:00", endTime: "09:30", subject: "X", doctor: "", location: "", topic: "" },
    { day: "Sunday", startTime: "", endTime: "", subject: "Microbiology; خاص", doctor: "", location: "مختبر, 2", topic: "" }
  ];
  const ics = PURE.timFix12BuildIcs(items, base);
  check("ics: VCALENDAR + 2 events (dup dropped, bad day dropped)", ics.indexOf("BEGIN:VCALENDAR") === 0 && (ics.match(/BEGIN:VEVENT/g) || []).length === 2, "events=" + (ics.match(/BEGIN:VEVENT/g) || []).length);
  check("ics: Saturday event dated 20261212, 08:00–09:30", ics.indexOf("DTSTART;TZID=Asia/Aden:20261212T080000") !== -1 && ics.indexOf("DTEND;TZID=Asia/Aden:20261212T093000") !== -1);
  check("ics: commas/semicolons escaped", ics.indexOf("Microbiology\\; خاص") !== -1 && ics.indexOf("مختبر\\, 2") !== -1);
  check("ics: ends with END:VCALENDAR", ics.trimEnd().endsWith("END:VCALENDAR"));
}

{
  const msgs = [
    { sender_kind: "student", sender_ref: "27120001", sender_name: "أحمد", recipient_kind: "doctor", recipient_ref: "د. خلدون", subject: "Pathology", body: "سؤال", created_at: "2026-12-10T08:00:00", read_at: null },
    { sender_kind: "doctor", sender_ref: "د. خلدون", sender_name: "د. خلدون", recipient_kind: "student", recipient_ref: "27120001", subject: "Pathology", body: "رد", created_at: "2026-12-10T09:00:00", read_at: null },
    { sender_kind: "student", sender_ref: "27120001", sender_name: "أحمد", recipient_kind: "rep", recipient_ref: "rep", subject: "", body: "للمندوب", created_at: "2026-12-10T10:00:00", read_at: null }
  ];
  const th = PURE.timFix12GroupThreads(msgs, "student", "27120001");
  const docTh = th.find(t => t.otherKind === "doctor");
  check("threads: 2 threads (doctor + rep)", th.length === 2, JSON.stringify(th.map(t => t.key)));
  check("threads: doctor thread has 2 items, 1 unread (the reply)", !!docTh && docTh.items.length === 2 && docTh.unread === 1, JSON.stringify(docTh));
  check("threads: newest thread first", th[0].lastAt > th[1].lastAt);
  check("threads: empty → empty", PURE.timFix12GroupThreads([], "student", "1").length === 0);
}

} // end if (PURE)

// =====================================================================
// 2. Lifecycle simulation on a mock cloud
// =====================================================================
section("2. Mock-cloud lifecycle");
(async () => {
  const quizFixture = [
    { id: "q1", title: "كويز باثو 1", subject: "Pathology", lecture_title: "المحاضرة 1", scope_kind: "prac", scope_value: "17", created_by: "د. خلدون", created_at: "2026-12-10T08:00:00", questions: [{ q: "ما هو؟", choices: ["أ", "ب", "ج", "د"] }, { q: "س2؟", choices: ["1", "2", "3", "4"] }] },
    { id: "q2", title: "كويز مايكرو", subject: "Microbiology", lecture_title: "", scope_kind: "theo", scope_value: "A", created_by: "د. منى", created_at: "2026-12-10T08:00:00", questions: [{ q: "س؟", choices: ["أ", "ب", "ج", "د"] }] }
  ];
  const scoresFixture = [{ quiz_id: "q1", best: 2, total: 2, attempts: 1 }];
  const rpcLog = [];
  async function timLfRpc(name, args) {
    rpcLog.push(name);
    if (name === "tim_list_quizzes") return { ok: true, data: quizFixture };
    if (name === "tim_my_quiz_scores") return { ok: true, data: scoresFixture };
    if (name === "tim_submit_quiz") return { ok: true, data: { ok: true, score: 2, total: 2, feedback: [{ correct: true, explain: "لأن ب.", answer: 1 }, { correct: true, explain: "", answer: 0 }] } };
    if (name === "tim_list_my_contacts") return { ok: true, data: [{ kind: "doctor", name: "د. خلدون", subject: "Pathology", doctor_type: "prac" }, { kind: "rep", name: "المندوب", subject: "", doctor_type: "" }] };
    if (name === "tim_list_my_messages") return { ok: true, data: [
      { sender_kind: "student", sender_ref: "27120001", sender_name: "أحمد", recipient_kind: "doctor", recipient_ref: "د. خلدون", subject: "Pathology", body: "سؤال", created_at: "2026-12-10T08:00:00", read_at: null },
      { sender_kind: "doctor", sender_ref: "د. خلدون", sender_name: "د. خلدون", recipient_kind: "student", recipient_ref: "27120001", subject: "Pathology", body: "رد", created_at: "2026-12-10T09:00:00", read_at: null }
    ] };
    return { ok: false, kind: "error" };
  }
  async function timAttRpc(name) {
    rpcLog.push(name);
    if (name === "tim_get_attendance") return { ok: true, data: [
      { subject: "Pathology", kind: "prac", grp: "17", session_date: "2026-12-01", payload: { present: ["g17|أحمد محمد"], absent: ["g17|سعيد علي"] } }
    ] };
    return { ok: false, kind: "error" };
  }
  const fakeDoc = {
    getElementById: () => null,
    querySelector: (sel) => {
      const m = /tim-fix12-q-(\d+)/.exec(String(sel || ""));
      if (!m) return null;
      return { value: m[1] === "0" ? "1" : "0" }; // Q1 -> 1, Q2 -> 0 (all correct)
    },
    querySelectorAll: () => []
  };
  const globals = {
    escapeHtml: esc,
    timLfRpc: timLfRpc,
    timAttRpc: timAttRpc,
    timAttNormalizeSheets: (items) => items,
    timGetAnySessionCode: () => "ADMIN-CODE",
    timGetDoctorSessionCode: () => "DOC-PRIVATE",
    timBoundDoctor: () => ({ name: "د. خلدون", subjects: ["Pathology"] }),
    showToast: () => {},
    renderApp: () => {},
    document: fakeDoc,
    window: { __timStudentPersonalCode: "STU-PERSONAL" },
    extState: { studentProfile: { studentId: "27120001", studentName: "أحمد محمد", pracGroup: 17, theoGroup: "Group B" }, students: [{ name: "أحمد محمد", studentCode: "27120001", pracGroup: 17 }, { name: "سعيد علي", studentCode: "27120004", pracGroup: 17 }], settings: { appearance: {} } },
    ui: { role: "Student", activeView: "student-portal" }
  };

  // -- quiz load + submit --
  const Q = loadFns(["timFix12QuizScopeMatch", "timFix12QuizBest", "timFix12QuizCardHtml", "timFix12QuizLoad", "timFix12QuizSubmit", "timFix12TheoLetterOf", "timGenderNorm", "timTheoLetterFor", "timFix12QuizScopeLabel", "timFix12RefreshDom", "timFix12StudentCode"], globals, ["timFix12QuizState"]);
  await Q.timFix12QuizLoad(true);
  check("quiz load: list + scores land, kind ok", Array.isArray(Q.timFix12QuizState.list) && Q.timFix12QuizState.list.length === 2 && Q.timFix12QuizState.kind === "ok", JSON.stringify(Q.timFix12QuizState.kind));
  const visible = Q.timFix12QuizState.list.filter(q => Q.timFix12QuizScopeMatch(q, 17, "B"));
  check("quiz load: client scope filter shows only prac-17 (not theo-A)", visible.length === 1 && visible[0].id === "q1");
  check("quiz load: no answers reach the client", JSON.stringify(Q.timFix12QuizState.list).indexOf("لأن ب.") === -1);
  const cardHtml = Q.timFix12QuizCardHtml();
  check("quiz card: renders title + official score, no explanation leak (Fix 23 cell 56)", cardHtml.indexOf("كويز باثو 1") !== -1 && cardHtml.indexOf("النتيجة الرسمية") !== -1 && cardHtml.indexOf("لأن ب.") === -1);
  Q.timFix12QuizState.openId = "q1";
  const sub = await Q.timFix12QuizSubmit("q1");
  check("quiz submit: server-graded 2/2 stored in state.result", sub.ok === true && Q.timFix12QuizState.result && Q.timFix12QuizState.result.score === 2 && Q.timFix12QuizState.result.total === 2, JSON.stringify(sub) + " " + JSON.stringify(Q.timFix12QuizState.result));
  check("quiz submit: called the submit RPC", rpcLog.indexOf("tim_submit_quiz") !== -1);

  // -- messaging load --
  const M = loadFns(["timFix12MsgLoad", "timFix12MsgCardHtml", "timFix12GroupThreads", "timFix12RefreshDom", "timFix12StudentCode"], globals, ["timFix12MsgState"]);
  await M.timFix12MsgLoad("student", true);
  check("msg load: contacts (own doctor + Rep) + threads land", Array.isArray(M.timFix12MsgState.contacts) && M.timFix12MsgState.contacts.length === 2 && Array.isArray(M.timFix12MsgState.msgs) && M.timFix12MsgState.msgs.length === 2, JSON.stringify(M.timFix12MsgState.kind));
  check("msg load: no other group's doctor in contacts", !M.timFix12MsgState.contacts.some(c => c.name === "د. منى"));
  const msgHtml = M.timFix12MsgCardHtml("student");
  check("msg card: shows the doctor thread, never another student's name", msgHtml.indexOf("د. خلدون") !== -1 && msgHtml.indexOf("سارة") === -1 && msgHtml.indexOf("27120002") === -1);

  // -- analytics load --
  const A = loadFns(["timFix12AnalyticsLoad", "timFix12AnalyticsHtml", "timFix12AttAnalytics", "timFix12RefreshDom", "timFix12NormName", "timFix12ParseTime"], Object.assign({}, globals, { ui: { role: "Admin", activeView: "dashboard" } }), ["timFix12AnalyticsState"]);
  await A.timFix12AnalyticsLoad(true);
  check("analytics load: sheets land from the code-gated RPC", Array.isArray(A.timFix12AnalyticsState.sheets) && A.timFix12AnalyticsState.sheets.length === 1 && A.timFix12AnalyticsState.kind === "ok");
  const anHtml = A.timFix12AnalyticsHtml();
  check("analytics card: at-risk student shown + PDF export button present", anHtml.indexOf("سعيد علي") !== -1 && anHtml.indexOf("tim-fix12-analytics-pdf") !== -1);

  finish();
})().catch(e => { console.log("  FAIL lifecycle threw — " + (e && e.stack || e)); fail++; finish(); });

function finish() {
  if (finish.done) return;
  finish.done = true;
  // =====================================================================
  // 3. Static wiring
  // =====================================================================
  section("3. Static wiring");
  check("Fix 12 block present exactly once", countOccurrences(html, "timFix12QuizScopeMatch") >= 2 && countOccurrences(html, "function timFix12QuizScopeMatch") === 1);
  check("student portal composes the Fix 12 cards after the Fix 9 cards", html.indexOf("timFix9StudentHomeCardsHtml()") !== -1 && html.indexOf("timFix12StudentCardsHtml()") !== -1 && html.indexOf("timFix12StudentCardsHtml()") > html.indexOf("timFix9StudentHomeCardsHtml()"));
  check("quiz card + msg card + ICS button + appearance card in the student assembly", html.indexOf("timFix12QuizCardHtml()") !== -1 && html.indexOf('timFix12MsgCardHtml("student")') !== -1 && html.indexOf("tim-fix12-ics-btn") !== -1 && html.indexOf("timFix12AppearanceCardHtml()") !== -1);
  check("dashboard appends the analytics card", html.indexOf("timFix12AnalyticsHtml()") !== -1);
  check("dashboard shows the Rep inbox (rep-addressed threads only)", html.indexOf('timFix12MsgCardHtml("rep")') !== -1);
  check("reports appends the results-summary card", html.indexOf("timFix12ResultsSummaryHtml()") !== -1);
  check("doctor portal appends inbox + create-quiz", html.indexOf("timFix12DoctorCardsHtml()") !== -1 && html.indexOf('timFix12CreateQuizHtml("doctor")') !== -1);
  check("add-hub appends the create-quiz card for Admin/Rep", html.indexOf('timFix12CreateQuizHtml("admin")') !== -1);
  check("bindings are called from the render chain", html.indexOf("bindTimFix12Events();") !== -1);
  check("results trend rides inside «نتيجتي»", html.indexOf("timFix12ResultsTrendHtml(rows)") !== -1);
  check("larger-text toggle applied next to dark mode", html.indexOf("tim-large-text") !== -1 && html.indexOf('classList.toggle("tim-large-text"') !== -1);
  check("larger-text option in the personal preferences panel", html.indexOf("gs-p-textsize") !== -1);
  check("quiz delete goes through the shared confirm modal", html.indexOf("timFix12QuizDelete") !== -1 && html.indexOf('openModal("حذف الكويز؟"') !== -1);
  check("§H: no AMBOSS, no FCM/push, no video streaming, no GPA", !/amboss/i.test(html) && !/firebase\.messaging|timFix12[A-Za-z]*(Push|Fcm|Sms)/.test(html) && !/timFix12[A-Za-z]*Gpa/.test(html));
  check("§H: no books-library UI over nothing", !/timFix12[A-Za-z]*Book/.test(html));
  check("Fix 9 'deliberately NOT added' comment updated for Fix 12", /Deliberately NOT added[^/]*push\/SMS/.test(html) && !/Deliberately NOT added: push\/SMS, in-app chat, dark mode,\n  \/\/ English UI, calendar sync/.test(html));
  check("quiz creation is scoped (no batch-wide option for doctors/Rep, Fix 23 cells 51/52)", html.indexOf("timFix23QuizScopeOptions23(role, repScope") !== -1 && html.indexOf("if (opts.all) scopeOpts.push") !== -1);

  // =====================================================================
  // 4. SQL shape
  // =====================================================================
  section("4. SQL shape (tim_fix12.sql)");
  check("SQL mentions Fix 12 + run order #21 after #20", sql.indexOf("PHASE 2 Fix 12") !== -1 && sql.indexOf("RUN ORDER: #21") !== -1 && sql.indexOf("AFTER #20 tim_role_publish_fix12.sql") !== -1);
  check("three tables created", ["tim_quizzes", "tim_quiz_attempts", "tim_messages"].every(t => sql.indexOf("create table if not exists public." + t) !== -1));
  check("fourteen functions defined", ["tim_fix12_student_proof", "tim_fix12_student_scope", "tim_fix12_doctor_may_reach", "tim_fix12_quiz_error", "tim_publish_quiz", "tim_list_quizzes", "tim_submit_quiz", "tim_my_quiz_scores", "tim_delete_quiz", "tim_list_created_quizzes", "tim_list_my_contacts", "tim_send_message", "tim_list_my_messages", "tim_admin_results_summary"].every(f => sql.indexOf("function public." + f) !== -1));
  check("RLS enabled, no direct policies (RPC-only access)", sql.indexOf("enable row level security") !== -1 && !/create policy/i.test(sql));
  check("student proof reuses the linked-email + personal-code pattern", sql.indexOf("tim_validate_student_code(v_email, btrim(p_code))") !== -1);
  check("answers stripped in tim_list_quizzes (only q + choices)", sql.indexOf("jsonb_build_object('q', qq ->> 'q', 'choices', qq -> 'choices')") !== -1);
  check("no student-to-student path (explicit guard)", sql.indexOf("student_to_student_forbidden") !== -1);
  const sumFnStart = sql.indexOf("function public.tim_admin_results_summary");
  const sumFnBody = sumFnStart === -1 ? "" : sql.slice(sumFnStart, sql.indexOf("$$;", sumFnStart));
  check("results summary returns aggregates only (group by exam+subject, no reg_id)", sumFnBody.indexOf("group by r.exam_name, r.subject") !== -1 && sumFnBody.indexOf("reg_id") === -1);
  check("grants for all functions to anon + authenticated", (sql.match(/grant execute on function public\.tim_/g) || []).length >= 14);
  check("nothing destructive: no DROP TABLE / TRUNCATE", !/\bdrop\s+table\b/i.test(sql) && !/\btruncate\b/i.test(sql));
  check("no secret values in the SQL file", !/SA-CODE|ADMIN-CODE|DOC-PRIVATE|STU-PERSONAL/.test(sql));

  // =====================================================================
  // 5. JS syntax check
  // =====================================================================
  section("5. JS syntax check (inline blocks + local external scripts compile)");
  // External split: the app JS lives in tim-app.js et al., linked
  // from index.html. Parse index.html ONLY (tim-app.js contains
  // "<script ...>" template strings for print docs), compile every
  // inline block, and compile every LOCAL external script it links
  // (a missing file is a failure, not a skip). CDN scripts are the
  // only ones not compiled here.
  const indexHtml = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
  const scriptRe = /<script([^>]*)>([\s\S]*?)<\/script>/gi;
  let m, nScripts = 0, nBad = 0;
  while ((m = scriptRe.exec(indexHtml)) !== null) {
    const attrs = m[1] || "";
    const type = /type\s*=\s*["']([^"']+)["']/i.exec(attrs);
    if (type && !/javascript|ecmascript|module/.test(type[1])) continue; // JSON-LD etc. is not JS
    const src = /src\s*=\s*["']([^"']+)["']/i.exec(attrs);
    nScripts++;
    try {
      if (src && /^https?:\/\//i.test(src[1])) { nScripts--; continue; } // CDN, not local code
      const code = src ? fs.readFileSync(path.join(ROOT, src[1].split("?")[0].replace(/^\//, "")), "utf8") : m[2];
      new vm.Script(code, { filename: src ? src[1] : "index.html:inline-script-" + nScripts });
    } catch (e) { nBad++; console.log("  FAIL script #" + nScripts + " — " + String((e && e.message) || e).slice(0, 200)); fail++; }
  }
  check("scripts found and all compile (" + nScripts + " inline+local external)", nScripts > 0 && nBad === 0);

  console.log("\nPASS " + pass + "  FAIL " + fail + (failures.length ? "\nFAILURES:\n- " + failures.join("\n- ") : ""));
  process.exit(fail ? 1 : 0);
}
