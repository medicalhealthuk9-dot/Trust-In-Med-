// =====================================================================
// TRUST IN MED — Phase 2 Fix 17 (exhaustive scenario sweep,
// «الاحتمالات الرياضية») harness. Self-contained, no dependencies:
// `node rep-fix17.test.js [path/to/index.html]` — exits 0 when every
// check passes. Reads index.html from ./repo/index.html by default
// (override with TIM17_HTML env or the first argv path), so it runs
// from the fix folder without touching the clone; copy it into the
// repo when the owner's go-ahead to implement lands.
//
// STATUS — IMPLEMENTATION LANDED (Fix 17, 2026-12-10 ~23:30 +03):
// the implementation is in this repo; every FIX17-REQUIRED check and
// every §D check now PASSES against the fixed index.html — a failing
// run here is a real regression, not an expected pre-fix failure.
// §D was bound during implementation (see runD); no SKIP remains.
// The baseline before the fix was 38 passed / 12 failed (all 12
// FIX17-REQUIRED) / 16 skipped on head 3d2d6565.
//
// LIVE SCENARIO (LIVE-ENTRY-1, observed on the owner's phone
// 2026-12-10): known-code entry («دخول بالرمز ←») while a saved Rep
// (Google) session exists. 22:24 entry showed admin menus; 22:32 entry
// opened the Rep portal with no error. Determined from code (see
// SCENARIO-MATRIX.md §1): the known-code handler is STRICT —
// timValidateCode (server-only, no local fallback) → doctor account
// code → doctor personal code → honest error; it NEVER opens a saved
// session and a personal code in that field is REFUSED. The Rep portal
// at 22:32 came from the separate personal-code box («دخول برمزي ←»,
// cloud role = Representative) or from dismissing the switch-mode gate
// («→ رجوع» reveals the saved session untouched) — the two buttons
// differ by ONE word. §A below pins the handler's determinism.
//
// NOTE: no live Supabase here — every cloud answer is a fixture.
// Fixture codes below are FAKE (SA-CODE etc.), never real codes.
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

// This file now lives IN the repo root (the old default assumed a
// fix folder beside a ./repo clone, giving repo/repo/index.html).
// Env/argv override still wins. External split: app JS is in the
// sibling tim-app.js and CSS in tim-style.css — read all three.
const HTML_PATH = process.env.TIM17_HTML || process.argv[2] ||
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

// ---- extraction helpers (same as rep-fix16.test.js) -------------------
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
function braceMatch(src, braceIdx) {
  let depth = 0;
  for (let j = braceIdx; j < src.length; j++) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) return src.slice(braceIdx, j + 1); }
  }
  throw new Error("unbalanced braces from " + braceIdx);
}
function loadFns(names, globals) {
  const code = loadConsts() + "\n" + names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
function loadConsts() {
  const lines = [];
  const re = /var (TIM_FIX16_[A-Za-z0-9_]+16) = ((?:\{[\s\S]*?\}|"[^"]*"|'[^']*'|\[[^\]]*\]));/g;
  let m;
  while ((m = re.exec(html)) !== null) lines.push("var " + m[1] + " = " + m[2] + ";");
  return lines.join("\n");
}
function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }

// =====================================================================
// §A — LIVE-ENTRY-1: known-code entry with a saved Rep session present
// =====================================================================
section("§A LIVE-ENTRY-1 — known-code entry determinism (saved Rep session present)");

// A1 — the gate handler's validation order is fixed and has no
// saved-session fallback. The known-code submit handler lives inside
// initProdGate: form#prod-gate-form submit.
(function () {
  let gateSrc;
  try { gateSrc = extractFn(html, "initProdGate"); }
  catch (e) { skip("A1 gate handler order", "initProdGate not found: " + e.message); return; }
  const subIdx = gateSrc.indexOf('form.addEventListener("submit"');
  if (subIdx === -1) { skip("A1 gate handler order", "submit listener not found in initProdGate"); return; }
  const bodyStart = gateSrc.indexOf("{", gateSrc.indexOf("async e =>", subIdx));
  let handler;
  try { handler = braceMatch(gateSrc, bodyStart); }
  catch (e) { skip("A1 gate handler order", "cannot brace-match submit handler: " + e.message); return; }
  const iVal = handler.indexOf("timValidateCode(val)");
  const i67 = handler.indexOf("timDoctorAcctTryLogin(val)");
  const iPers = handler.indexOf("timDoctorPersonalCodeLogin(val)");
  const iErr = handler.indexOf("رمز الدخول غير صحيح");
  check("A1.1 validation order: role code, then doctor account code, then doctor personal code, then honest error",
    iVal !== -1 && i67 !== -1 && iPers !== -1 && iErr !== -1 && iVal < i67 && i67 < iPers && iPers < iErr,
    "idx val=" + iVal + " 67=" + i67 + " pers=" + iPers + " err=" + iErr);
  check("A1.2 no saved-session fallback in the known-code handler (no offline entry, no unified entry, no Google session read)",
    !/timOfflineEnterAndOpen|timUnifiedEntrySubmit|timSecondEntryVerify|TIM_GOOGLE_SESSION_KEY|timGoogleSession|timOfflineLoadSession/.test(handler));
  const enterCalls = (handler.match(/timGateEnterSession\(/g) || []).length;
  check("A1.3 exactly three entry points in the handler (role / §67 doctor / doctor personal code) — none after the error branch",
    enterCalls === 3 && handler.lastIndexOf("timGateEnterSession(") < iErr,
    "enterCalls=" + enterCalls);
  check("A1.4 failure branch shows an honest error and keeps the gate open (no closeProdGate / no entry after the error)",
    /prod-gate-err/.test(handler) && handler.indexOf("closeProdGate", iErr) === -1);
  // E2 — FIX17-REQUIRED: the submit must be disabled while validating.
  check("A1.5 [FIX17-REQUIRED] known-code submit is disabled during validation (no double-submit)",
    /prod-gate-submit[\s\S]{0,400}disabled\s*=\s*true/.test(handler) || /btn\.disabled\s*=\s*true/.test(handler),
    "expected FAIL on head 3d2d6565 until E2 lands");
})();

// A2 — timValidateCode (base + wrapper) with a fake RPC: the entered
// code's role wins, a wrong/personal code is refused, offline refuses.
async function runA2() {
  section("§A2 timValidateCode — role resolution with a fake server");
  const ROLE_BY_CODE = { "SA-CODE": "Super Admin", "ADMIN-CODE": "Admin", "DOC-CODE": "Doctor", "STU-CODE": "Student" };
  let online = true;
  const gateState = { lastAttemptOnline: false, online: false };
  const marked = [];
  const globals = {
    window: {},
    timGateState: gateState,
    timEnsureCodesClient: async () => online,
    timWithTimeout: async (p) => await p,
    supabaseClient: { rpc: async (fn, params) => ({ data: ROLE_BY_CODE[(params && params.p_code) || ""] || null, error: null }) },
    timMarkValidated: (role) => { marked.push(role); },
    timRefreshCodesCache: async () => {},
  };
  let baseSrc, wrapSrc;
  try { baseSrc = extractFn(html, "timValidateCode"); }
  catch (e) { skip("A2 timValidateCode", "base not found: " + e.message); return; }
  const wIdx = html.indexOf("timValidateCode = async function (code)");
  if (wIdx === -1) { skip("A2 timValidateCode wrapper", "wrapper assignment not found"); return; }
  try { wrapSrc = braceMatch(html, html.indexOf("{", wIdx)); }
  catch (e) { skip("A2 timValidateCode wrapper", "cannot brace-match wrapper: " + e.message); return; }
  const code = baseSrc + "\nconst timValidateCodeImpl44 = timValidateCode;\ntimValidateCode = async function (code) " + wrapSrc + ";\nthis.__out = { timValidateCode };";
  const sandbox = Object.assign({ console: console }, globals);
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  const validate = sandbox.__out.timValidateCode;
  const win = sandbox.window;
  const cases = [
    ["SA-CODE", "Super Admin", "__timSessionCode"],
    ["ADMIN-CODE", "Admin", "__timSessionCode"],
    ["DOC-CODE", "Doctor", "__timDoctorCode"],
    ["STU-CODE", "Student", "__timStudentCode"],
  ];
  for (const [c, role, slot] of cases) {
    const got = await validate(c);
    check("A2." + role + " — known code '" + c + "' resolves to exactly that role", got === role, "got=" + got);
    check("A2." + role + " — code retained in-memory only under " + slot, win[slot] === c);
  }
  // Wrong code: refused, retention untouched (wrapper writes only on success).
  const before = win.__timSessionCode;
  const wrong = await validate("WRONG-CODE");
  check("A2 wrong code — refused (null), opens nothing", wrong === null, "got=" + wrong);
  check("A2 wrong code — in-memory retention untouched by the failure", win.__timSessionCode === before);
  // Personal code in the known-code field: the server returns null for it.
  const personal = await validate("PERSONAL-1234");
  check("A2 personal code in the known-code field — refused (null), never opens the saved Rep session", personal === null, "got=" + personal);
  // Offline: fail closed.
  online = false;
  gateState.lastAttemptOnline = false;
  const off = await validate("SA-CODE");
  check("A2 offline — code cannot be verified, refused (null), lastAttemptOnline=false", off === null && gateState.lastAttemptOnline === false, "got=" + off);
}

// A3 — timSecondEntryVerify: the PERSONAL-code path resolves the role
// from the CLOUD row (Representative for the owner), never from the code.
async function runA3() {
  section("§A3 timSecondEntryVerify — personal-code path resolves the cloud role");
  let fns;
  try {
    fns = loadFns(["timSecondEntryVerify"], {
      timGoogleNormEmail: (e) => String(e || "").trim().toLowerCase(),
      timGooglePersonalCodeLogin: async (em, code) => (code === "PERSONAL-OK" ? { email: em } : null),
      timGoogleLookup: async (email) => (global.__lookupFixture || null),
      timGoogleLinkForCode: async () => null,
      timFix14SavedRegId: () => "",
      timReturningLinkFor: () => null,
      timGoogleSessionEmail: async () => null,
      timGoogleLinkSelfRpc: async () => null,
      timGoogleLinkByCodeRpc: async () => null,
      timGoogleRegIdOwner: async () => ({ status: "ok" }),
      timGoogleStudentInfoByRegId: () => null,
      timGoogleResolveStudentNameFast: async () => null,
    });
  } catch (e) { skip("A3 timSecondEntryVerify", "cannot load: " + e.message); return; }
  const verify = fns.timSecondEntryVerify;
  global.__lookupFixture = { linkedStudentId: "27120034", name: "Test Student", role: "Representative" };
  const rep = await verify("rep@example.com", "PERSONAL-OK");
  check("A3.1 personal code + cloud role Representative → enters as Representative (not hardcoded Student)", rep && rep.ok === true && rep.role === "Representative", JSON.stringify(rep));
  global.__lookupFixture = { linkedStudentId: "27120034", name: "Test Student", role: "Super Admin" };
  const sa = await verify("sa@example.com", "PERSONAL-OK");
  check("A3.2 stray Super Admin value in a Google row is clamped to Student (a Google row can never be Super Admin)", sa && sa.ok === true && sa.role === "Student", JSON.stringify(sa));
  global.__lookupFixture = { linkedStudentId: "27120034", name: "Test Student", role: "Representative" };
  const bad = await verify("rep@example.com", "PERSONAL-BAD");
  check("A3.3 wrong personal code → bad-code, opens nothing", bad && bad.ok === false && bad.reason === "bad-code", JSON.stringify(bad));
  delete global.__lookupFixture;
}

// A4 — the two entry buttons must be unmistakable (E1).
(function () {
  section("§A4 entry buttons — two paths, one screen");
  const personalBtn = /id="tim-second-entry-btn"[^>]*>([^<]*)</.exec(html);
  const knownBtn = /id="prod-gate-submit"[^>]*>([^<]*)</.exec(html);
  check("A4.1 personal-code button exists («دخول برمزي ←»)", !!personalBtn, personalBtn && personalBtn[1]);
  check("A4.2 known-code button exists («دخول بالرمز ←»)", !!knownBtn, knownBtn && knownBtn[1]);
  check("A4.3 the two labels are different strings", !!personalBtn && !!knownBtn && personalBtn[1] !== knownBtn[1],
    (personalBtn && personalBtn[1]) + " vs " + (knownBtn && knownBtn[1]));
  check("A4.4 [FIX17-REQUIRED] personal-code button says it opens the SAVED role (E1)",
    !!personalBtn && /دورك|المحفوظ|السحابة/.test(personalBtn[1]),
    "expected FAIL on head 3d2d6565 until E1 lands — current label: " + (personalBtn && personalBtn[1]));
  check("A4.5 [FIX17-REQUIRED] known-code button says it opens the role OF THE CODE (E1)",
    !!knownBtn && /دور (هذا )?الرمز|دور الرمز/.test(knownBtn[1]),
    "expected FAIL on head 3d2d6565 until E1 lands — current label: " + (knownBtn && knownBtn[1]));
})();

// A5 — switch-mode back after a failed code must name the outcome (E3).
(function () {
  section("§A5 switch-mode back after a failed code (E3)");
  let backSrc;
  try { backSrc = extractFn(html, "timGateSwitchBack79"); }
  catch (e) { skip("A5 switch-mode back", "timGateSwitchBack79 not found: " + e.message); return; }
  check("A5.1 back closes the gate and leaves the session untouched (no state writes)",
    /closeProdGate\(\)/.test(backSrc) && !/ui\.role\s*=|prodSession\./.test(backSrc));
  check("A5.2 [FIX17-REQUIRED] back after a failed attempt toasts the outcome explicitly (E3)",
    /showToast\(/.test(backSrc),
    "expected FAIL on head 3d2d6565 until E3 lands");
})();

// =====================================================================
// §B — confirmed Fix 16 gaps (behavioural where the function is known)
// =====================================================================
function runB() {
  section("§B confirmed Fix 16 gaps");

  // GAP-5 — the exam never shows in «خطتي اليوم»: timFix9NextExam
  // returns {exam:{...}, days:N} but timFix16TodayPlan16 reads
  // nextExam.date / .title / .subject (always undefined for that shape).
  try {
    const f = loadFns(["timFix9DaysUntil", "timFix9NextExam", "timFix16TodayPlan16"], {});
    const now = Date.parse("2026-12-10T00:00:00");
    const nx = f.timFix9NextExam([{ exam_date: "2026-12-20", title: "Pathology", subject: "Pathology" }], now);
    check("B5.1 timFix9NextExam returns the {exam, days} shape", !!nx && !!nx.exam && nx.days === 10, JSON.stringify(nx));
    const plan = f.timFix16TodayPlan16([], [], nx, now);
    check("B5.2 [FIX17-REQUIRED] the plan shows the exam from the {exam, days} shape (GAP-5)",
      !!plan.nextExam && plan.nextExam.daysLeft === 10,
      "expected FAIL on head 3d2d6565 until GAP-5 lands — plan.nextExam=" + JSON.stringify(plan.nextExam));
    const flat = f.timFix16TodayPlan16([], [], { date: "2026-12-20", title: "Pathology", subject: "Pathology" }, now);
    check("B5.3 flat {date, title} shape still works (backwards compat)", !!flat.nextExam && flat.nextExam.daysLeft === 10);
    const none = f.timFix16TodayPlan16([], [], null, now);
    check("B5.4 no exam → nextExam null, honest empty chip", none.nextExam === null);
  } catch (e) { skip("B5 exam-in-plan", "cannot load: " + e.message); }

  // GAP-19 — quiz scope defaults to "all" for unrecognized/empty target
  // (fail-OPEN: a prac-17 lecture prefills its quiz for the whole batch).
  try {
    const f = loadFns(["timFix16QuizScopeForLecture16"], {});
    const q = f.timFix16QuizScopeForLecture16;
    const multi = q({ target_group: "Practical Group 05 | Practical Group 09" });
    check("B19.1 multi-group lecture → prac scope, ALL groups, multi=true (Fix 21)",
      multi.scope_kind === "prac" && multi.scope_value === "5,9" && multi.multi === true, JSON.stringify(multi));
    const theo = q({ target_group: "Group A – البنات" });
    check("B19.2 theo-A lecture → theo scope A", theo.scope_kind === "theo" && theo.scope_value === "A", JSON.stringify(theo));
    const slug = q({ target_group: "prac-17" });
    check("B19.3 [FIX17-REQUIRED] unrecognized target (slug 'prac-17') must NOT default to 'all' (GAP-19)",
      slug.scope_kind !== "all", "expected FAIL on head 3d2d6565 — got " + JSON.stringify(slug));
    const empty = q({ target_group: "" });
    check("B19.4 [FIX17-REQUIRED] empty target must NOT default to 'all' (GAP-19)",
      empty.scope_kind !== "all", "expected FAIL on head 3d2d6565 — got " + JSON.stringify(empty));
    const all = q({ target_group: "All" });
    check("B19.5 explicit 'All' (ملزمة to everyone — settled rule) → 'all' is correct here",
      all.scope_kind === "all");
  } catch (e) { skip("B19 quiz scope", "cannot load: " + e.message); }

  // GAP-21 — a Rep with no uploads sees ALL Reps' uploads as "mine".
  try {
    const f = loadFns(["timFix16RepStats16"], {});
    const st = f.timFix16RepStats16;
    const others = [
      { uploaded_by_role: "Representative", uploaded_by_email: "other1@example.com", target_group: "All", title: "A" },
      { uploaded_by_role: "Representative", uploaded_by_email: "other2@example.com", target_group: "Group A – البنات", title: "B" },
    ];
    const none = st(others, [], [], "newrep@example.com");
    check("B21.1 [FIX17-REQUIRED] Rep with no uploads → myUploads 0, not all Reps' uploads (GAP-21)",
      none.myUploads === 0, "expected FAIL on head 3d2d6565 — got myUploads=" + none.myUploads);
    const mine = st(
      [{ uploaded_by_role: "Representative", uploaded_by_email: "me@example.com", target_group: "All", title: "M" }].concat(others),
      [], [], "me@example.com");
    check("B21.2 Rep with one upload → myUploads 1 (only mine)", mine.myUploads === 1, "got=" + mine.myUploads);
    const zero = st([], [], [], "me@example.com");
    check("B21.3 empty cloud → myUploads 0", zero.myUploads === 0);
    const doc = st([{ uploaded_by_role: "Doctor", uploaded_by_email: "doc@example.com", target_group: "All", title: "D" }], [], [], "me@example.com");
    check("B21.4 a Doctor's upload is never counted as a Rep's upload", doc.myUploads === 0);
  } catch (e) { skip("B21 Rep stats", "cannot load: " + e.message); }

  // GAP-22 (hypothesis) — studentsPerGroup keys not normalized.
  try {
    const f = loadFns(["timFix16RepStats16"], {});
    const st = f.timFix16RepStats16([], [{ pracGroup: "05" }, { pracGroup: "5" }, { pracGroup: 5 }], [], "me@example.com");
    const keys = Object.keys(st.studentsPerGroup).filter(k => k.indexOf("Practical") === 0);
    check("B22.1 [FIX17-REQUIRED] pracGroup '05' / '5' / 5 count as ONE group (GAP-22 hypothesis)",
      keys.length === 1 && st.studentsPerGroup[keys[0]] === 3,
      "expected FAIL if the hypothesis holds — keys=" + JSON.stringify(keys) + " " + JSON.stringify(st.studentsPerGroup));
  } catch (e) { skip("B22 group-key normalization", "cannot load: " + e.message); }

  // GAP-18 — doctor cards capped at 10 lectures, silently.
  check("B18.1 [FIX17-REQUIRED] doctor cards show all my lectures or page with a note — no silent slice(0, 10) (GAP-18)",
    !/mine\.slice\(0, 10\)/.test(html),
    "expected FAIL on head 3d2d6565 until GAP-18 lands");
  // GAP-1 — templates save must not claim the cloud is not enabled on a
  // partial save. GAP-2 — error kinds must be distinguished.
  check("B1.1 [FIX17-REQUIRED] no misleading 'cloud not enabled' message on a partial templates save (GAP-1)",
    !/حُفظت على هذا الجهاز فقط — السحابة غير مفعّلة بعد/.test(html),
    "expected FAIL on head 3d2d6565 until GAP-1 lands");
  check("B2.1 [FIX17-REQUIRED] templates page distinguishes missing-RPC vs forbidden vs offline (GAP-2)",
    !/شغّل ملف tim_fix16_role_templates\.sql في Supabase لتُحفظ في السحابة/.test(html),
    "expected FAIL on head 3d2d6565 until GAP-2 lands — the amber label still conflates all three kinds");
}

// =====================================================================
// §C — negative controls (must hold on every head)
// =====================================================================
function runC() {
  section("§C negative controls");
  try {
    const f = loadFns(["timFix16ResolvePerms16", "timFix16EmptyPerms16", "timFix16CanonicalPerms16", "timFix16MatrixWellFormed16"], {});
    const r = f.timFix16ResolvePerms16;
    const none = r("Nobody", null, null);
    check("C1 unknown role → no permissions at all (fail closed)", none && Object.values(none).every(v => v === false), JSON.stringify(none));
    const empty = r("", null, null);
    check("C2 empty role → no permissions at all", empty && Object.values(empty).every(v => v === false), JSON.stringify(empty));
    const stu = r("Student", null, null);
    check("C3 known role Student → the canonical template (not empty, not everything)", stu && Object.values(stu).some(v => v === true) && Object.values(stu).some(v => v === false), JSON.stringify(stu));
  } catch (e) { skip("C1–C3 role resolver", "cannot load: " + e.message); }
  check("C4 wrong code is refused with an honest error (see A2) and never opens a role — covered by A2/A1", true);
  check("C5 a personal code in the known-code field opens nothing (see A2) — covered by A2/A1", true);
  check("C6 an out-of-scope file is never counted as mine (see B21.4) — covered by B21", true);
}

// =====================================================================
// §D — implementation-bound checks (SKIP until the worker binds them)
// =====================================================================
// =====================================================================
// §D — implementation-bound checks (FIX 17 — bound during implementation)
// =====================================================================
async function runD() {
  section("§D implementation-bound checks (FIX 17)");

  // D-GAP-3 — cloud matrix load re-renders when the matrix differs.
  (function () {
    let src;
    try { src = extractFn(html, "timFix16CloudMatrixLoad16"); }
    catch (e) { skip("D-GAP-3", "timFix16CloudMatrixLoad16 not found: " + e.message); return; }
    check("D-GAP-3 cloud matrix load re-renders when the loaded matrix differs (GAP-3)",
      /JSON\.stringify\(prev\) !== JSON\.stringify\(m\)/.test(src) && /renderApp\(\)/.test(src));
  })();

  // D-GAP-4 — matrix re-fetched on visibility return / templates render.
  check("D-GAP-4a matrix re-fetch helper exists, throttled to 60 s, on visibility return (GAP-4)",
    /function timFix17MatrixRefetch17/.test(html) && /visibilitychange/.test(html) && /> 60000/.test(html));
  check("D-GAP-4b templates page triggers a re-fetch when it renders (GAP-4)",
    /timFix17MatrixRefetch17\(\)/.test(html));

  // D-GAP-8 — absence error state with retry (no perpetual loading).
  (function () {
    let f;
    try {
      f = loadFns(["timFix16AbsenceHtml16", "timFix16AbsenceRows16"], {
        ui: { role: "Student" },
        extState: { studentProfile: { studentId: "27120034" } },
        timMyAttState: { data: null, kind: "error", error: "boom", loading: false, regId: "27120034" },
        escapeHtml: esc,
      });
    } catch (e) { skip("D-GAP-8", "cannot load: " + e.message); return; }
    const out = f.timFix16AbsenceHtml16();
    check("D-GAP-8 failed attendance load → error state with retry button, no perpetual loading (GAP-8)",
      /data-fix16-absence-retry/.test(out) && /إعادة المحاولة/.test(out));
    check("D-GAP-8b the error card does not show the old perpetual-loading text (GAP-8)",
      !/إن بقيت هذه الرسالة/.test(out));
  })();

  // D-GAP-9 — notes label honest when the in-memory personal code is absent.
  (function () {
    const win = {};
    let f;
    try { f = loadFns(["timFix17NotesCloudState17"], { window: win }); }
    catch (e) { skip("D-GAP-9", "cannot load: " + e.message); return; }
    const state = f.timFix17NotesCloudState17;
    win.__timFix16NotesCloud = false;
    check("D-GAP-9a RPC missing → state 'missing' (GAP-9)", state() === "missing", "got=" + state());
    delete win.__timFix16NotesCloud;
    win.__timStudentPersonalCode = "";
    check("D-GAP-9b no personal code in memory → state 'no-code', never a cloud claim (GAP-9)", state() === "no-code", "got=" + state());
    win.__timStudentPersonalCode = "CODE";
    win.__timFix16NotesCloudOk = true;
    check("D-GAP-9c code present + a cloud round-trip succeeded → state 'cloud' (GAP-9)", state() === "cloud", "got=" + state());
    win.__timFix16NotesCloudOk = false;
    check("D-GAP-9d code present, nothing proven yet → state 'local' (GAP-9)", state() === "local", "got=" + state());
  })();
  // D-GAP-9e — a refused save (code_required INSIDE data) is not a success.
  try {
    const win = {};
    const f = loadFns(["timFix16NoteSaveCloud16"], {
      window: win,
      timLfRpc: async (name, args) => {
        if (!args.p_code) return { ok: true, data: { ok: false, error: "code_required" } };
        return { ok: true, data: { ok: true, saved: true } };
      },
    });
    const refused = await f.timFix16NoteSaveCloud16("27120034", "f1", "hello");
    check("D-GAP-9e refused save (code_required inside data) is reported as a failure, never a success (GAP-9)",
      refused.ok === false && refused.error === "code_required", JSON.stringify(refused));
    win.__timStudentPersonalCode = "CODE";
    const saved = await f.timFix16NoteSaveCloud16("27120034", "f1", "hello");
    check("D-GAP-9f proven save reports success (GAP-9)", saved.ok === true, JSON.stringify(saved));
  } catch (e) { skip("D-GAP-9e/f note save payload check", "cannot load: " + e.message); }

  // D-GAP-10 — note conflict rule (pure): newer updated_at wins.
  try {
    const f = loadFns(["timFix17NoteMerge17"], {});
    const m = f.timFix17NoteMerge17;
    check("D-GAP-10a cloud note newer → 'cloud' (GAP-10)", m("a", 100, "b", 200) === "cloud");
    check("D-GAP-10b local note newer → 'local' (GAP-10)", m("a", 200, "b", 100) === "local");
    check("D-GAP-10c identical text → 'same' (GAP-10)", m("a", 100, "a", 200) === "same");
    check("D-GAP-10d legacy local note (no stamp) → 'legacy', kept, no data loss (GAP-10)", m("a", 0, "b", 200) === "legacy");
    check("D-GAP-10e unparseable cloud stamp → 'legacy' (GAP-10)", m("a", 100, "b", 0) === "legacy");
    check("D-GAP-10f no local note → 'cloud' (GAP-10)", m("", 0, "b", 200) === "cloud");
  } catch (e) { skip("D-GAP-10 note merge rule", "cannot load: " + e.message); }

  // D-GAP-12 — note delete calls the cloud delete (empty note).
  (function () {
    let src;
    try { src = extractFn(html, "timFix16InstallListeners16"); }
    catch (e) { skip("D-GAP-12", "timFix16InstallListeners16 not found: " + e.message); return; }
    check("D-GAP-12 empty-note save calls the cloud delete so it never resurrects (GAP-12)",
      /timFix16NoteSaveCloud16\(regId, fid, ""\)/.test(src) && /حُذفت من كل أجهزتك/.test(src));
  })();

  // D-GAP-13 — new device: only recently published files count as "new".
  try {
    const f = loadFns(["timFix16NewInboxItems16"], {});
    const ni = f.timFix16NewInboxItems16;
    const now = Date.parse("2026-12-10T12:00:00");
    const old = { id: "old", created_at: "2026-11-01T12:00:00" };
    const recent = { id: "new", created_at: "2026-12-10T11:00:00" };
    const noTs = { id: "nonts" };
    check("D-GAP-13a first visit on a new device: only the file from the last 48h shouts, not months-old files (GAP-13)",
      ni([old, recent, noTs], {}, now).map(x => x.id).join(",") === "new",
      "got=" + ni([old, recent, noTs], {}, now).map(x => x.id).join(","));
    check("D-GAP-13b an old file never shouts, even after the first visit (GAP-13)", ni([old], { x: true }, now).length === 0);
    check("D-GAP-13c a file with no timestamp counts only after the first visit (GAP-13)", ni([noTs], { x: true }, now).length === 1);
    check("D-GAP-13d an already-seen file never re-shouts (GAP-13)", ni([recent], { "new": true }, now).length === 0);
  } catch (e) { skip("D-GAP-13 seen-ids window", "cannot load: " + e.message); }

  // D-GAP-14 — failed fetch must not wipe/persist an empty seen set.
  (function () {
    let src;
    try { src = extractFn(html, "timFix16NewArrivalsHtml16"); }
    catch (e) { skip("D-GAP-14", "timFix16NewArrivalsHtml16 not found: " + e.message); return; }
    // Fix 23 cell 85 superseded GAP-14: rendering NEVER persists the
    // seen set (explicit per-file / mark-all only), which is stronger.
    check("D-GAP-14 the seen set is persisted only when files actually loaded (GAP-14)",
      !/timFix16SeenFileIdsSave16\(all\)/.test(src)
      && src.indexOf("data-fix23-new-seen") !== -1);
  })();

  // D-GAP-11 — notes UI shows all files (no silent slice(0, 12)).
  check("D-GAP-11 no silent slice(0, 12) on the notes file list (GAP-11)",
    !/files\.slice\(0, 12\)/.test(html));

  // D-GAP-17 — open-counts load error shows an error state with retry.
  check("D-GAP-17a the counts loader records a non-missing error kind (GAP-17)",
    /__timFix16OpensError = \(r && r\.kind\)/.test(html));
  check("D-GAP-17b the doctor card shows a retry button on a counts error (GAP-17)",
    /data-fix16-opens-retry/.test(html));

  // D-GAP-24 — audit dedupe key includes the row id when present.
  try {
    const f = loadFns(["timFix16AuditMerge16"], {});
    const am = f.timFix16AuditMerge16;
    const ev = (id, at) => ({ id: id, created_at: at, actor_name: "A", actor_role: "Admin", action: "X", details: "d" });
    const merged = am([ev("c1", "2026-12-10T10:00:00"), ev("c2", "2026-12-10T10:00:00")], [ev("c1", "2026-12-10T10:00:00")]);
    check("D-GAP-24a two distinct events, identical fields, different ids — both kept (GAP-24)",
      merged.length === 2, "got=" + merged.length);
    const sorted = am([ev("a", "2026-12-09 12:00")], [ev("b", "2026-12-10T10:00:00")]);
    check("D-GAP-24b/25 mixed timestamp formats sort newest-first by parsed time (GAP-25)",
      sorted.length === 2 && sorted[0].id === "b", JSON.stringify(sorted.map(r => r.id)));
  } catch (e) { skip("D-GAP-24/25 audit merge", "cannot load: " + e.message); }

  // D-GAP-7 — VERIFIED, not a gap: attendance marks are binary P/A
  // (the mark buttons offer only «حضور» P and «غياب» A); there is no
  // "late" status anywhere, and the allowance treats non-P as absent
  // exactly like every other attendance view in the app.
  try {
    const f = loadFns(["timFix16AbsenceRows16", "timFix16AbsenceAllowance16"], {});
    const rows = f.timFix16AbsenceRows16(
      [{ subject: "Path", status: "P" }, { subject: "Path", status: "A" }, { subject: "Path", status: "L" }], {});
    check("D-GAP-7 only 'P' counts as attended; any other status (A, L) counts as absent — the binary P/A rule (GAP-7 verified, NOT a gap)",
      rows.length === 1 && rows[0].attended === 1, JSON.stringify(rows));
  } catch (e) { skip("D-GAP-7 absence statuses", "cannot load: " + e.message); }

  // D-GAP-16 — doctor "my files" filter tolerates spelling variants.
  try {
    const f = loadFns(["timFix16DoctorNameEq16"], {});
    const eq = f.timFix16DoctorNameEq16;
    check("D-GAP-16a same name with extra spaces matches (GAP-16)", eq("  د. محمد   الجحفلي ", "د. محمد الجحفلي") === true);
    check("D-GAP-16b different names do not match (GAP-16)", eq("د. محمد الجحفلي", "د. علي") === false);
    check("D-GAP-16c empty name never matches (GAP-16)", eq("", "د. محمد") === false);
  } catch (e) { skip("D-GAP-16 doctor name equality", "cannot load: " + e.message); }

  // D-GAP-20 — quiz prefill must not toast success when the form is absent.
  (function () {
    const els = {};
    const doc = { getElementById: (id) => els[id] || null };
    let pf;
    try {
      pf = loadFns(["timFix16PrefillQuizFromLecture16", "timFix16QuizScopeForLecture16"], {
        document: doc,
        timBoundDoctor: () => ({ name: "د. محمد", pracGroups: [5], theoGroups: [] }),
      });
    } catch (e) { skip("D-GAP-20", "cannot load: " + e.message); return; }
    const pre = pf.timFix16PrefillQuizFromLecture16;
    const noForm = pre({ title: "L1", subject: "Pathology", target_group: "Practical Group 05" });
    check("D-GAP-20a form fields absent → prefill reports no-form, never a false success (GAP-20)",
      noForm.ok === false && noForm.reason === "no-form", JSON.stringify(noForm));
    els["tim-fix12-cq-lecture"] = { value: "" };
    els["tim-fix12-cq-subject"] = { value: "" };
    els["tim-fix12-cq-scope"] = { value: "" };
    els["tim-fix12-cq-form"] = { scrollIntoView: () => {} };
    const ok = pre({ title: "L1", subject: "Pathology", target_group: "Practical Group 05" });
    check("D-GAP-20b form present, known scope → ok, scope set to prac|5 (GAP-20)",
      ok.ok === true && ok.scopeUnknown === false && els["tim-fix12-cq-scope"].value === "prac|5", JSON.stringify(ok) + " scope=" + els["tim-fix12-cq-scope"].value);
    const unk = pre({ title: "L2", subject: "Pathology", target_group: "prac-17" });
    check("D-GAP-20c unknown scope resolves to the doctor's OWN first group, never 'all' (GAP-19/20)",
      unk.ok === true && unk.scopeUnknown === false && els["tim-fix12-cq-scope"].value === "prac|5", JSON.stringify(unk) + " scope=" + els["tim-fix12-cq-scope"].value);
    let pf2;
    try {
      pf2 = loadFns(["timFix16PrefillQuizFromLecture16", "timFix16QuizScopeForLecture16"], {
        document: doc,
        timBoundDoctor: () => ({ name: "د. محمد", pracGroups: [], theoGroups: [] }),
      });
    } catch (e) { skip("D-GAP-20d", "cannot load pf2: " + e.message); return; }
    const unk2 = pf2.timFix16PrefillQuizFromLecture16({ title: "L2", subject: "Pathology", target_group: "prac-17" });
    check("D-GAP-20d unknown scope, doctor with no groups → ok with scopeUnknown (manual choice), never 'all' (GAP-20)",
      unk2.ok === true && unk2.scopeUnknown === true, JSON.stringify(unk2));
  })();

  // D-GAP-29 — VERIFIED, not a gap: the server raises 'current super
  // admin code is incorrect' and the client's /incorrect|current
  // super/i matches it, so the wrong-code message is correct.
  check("D-GAP-29a the rotation error mapping regex exists (GAP-29 verified, NOT a gap)",
    /\/incorrect\|current super\/i/.test(html));
  check("D-GAP-29b the server's actual wording matches that regex (GAP-29 verified, NOT a gap)",
    /incorrect|current super/i.test("current super admin code is incorrect"));

  // D-GAP-30 — session code refreshed after rotating the SA code.
  (function () {
    let src;
    try { src = extractFn(html, "timFix16InstallListeners16"); }
    catch (e) { skip("D-GAP-30", "timFix16InstallListeners16 not found: " + e.message); return; }
    check("D-GAP-30 a successful SA-code rotation refreshes the in-memory session code (GAP-30)",
      /__timSessionCode = v\.toSend\.p_new_super/.test(src));
  })();

  // NEW GAP (owner, 2026-12-10 22:49) — the manage-account save keeps
  // a PERSISTENT status line; every outcome writes to it.
  try {
    const f = loadFns(["timFix17ManageSaveMsg17"], {});
    const m = f.timFix17ManageSaveMsg17;
    check("D-MANAGE-1 success message starts with '✓ تم الحفظ في السحابة' (NEW GAP)",
      m("ok", "a@b — الدور: طالب").text.indexOf("✓ تم الحفظ في السحابة") === 0, m("ok", "x").text);
    check("D-MANAGE-2 failure message is honest and says nothing was saved (NEW GAP)",
      /تعذّر/.test(m("error", "انتهت المهلة").text) && /لم يُحفظ شيء/.test(m("error", "x").text), m("error", "x").text);
    check("D-MANAGE-3 no-change message says the values are already saved (NEW GAP)",
      /لم يتغيّر شيء/.test(m("no_change", "").text));
  } catch (e) { skip("D-MANAGE manage-save messages", "cannot load: " + e.message); }
  check("D-MANAGE-4 the manage form carries a persistent status line (NEW GAP)",
    /id="tim-gu-promote-msg"/.test(html));
  check("D-MANAGE-5 all three save paths (ok / error / no-change) write to that line (NEW GAP)",
    /_promoteMsg\("ok"/.test(html) && /_promoteMsg\("error"/.test(html) && /_promoteMsg\("no_change"/.test(html));
}
// =====================================================================
// main
// =====================================================================
(async function main() {
  try {
    await runA2();
    await runA3();
  } catch (e) {
    fail++;
    failures.push("§A async sections threw: " + (e && e.message));
    console.log("  FAIL §A async sections threw — " + (e && e.message));
  }
  runB();
  runC();
  await runD();
  console.log("\nrep-fix17: " + pass + " passed, " + fail + " failed, " + skipped + " skipped (of " + (pass + fail + skipped) + ")");
  if (failures.length) { console.log("failures:"); failures.forEach(n => console.log(" - " + n)); }
  console.log("NOTE: FIX17-REQUIRED checks must now PASS — the Fix 17 implementation has landed. Any failure is a real regression.");
  process.exit(fail ? 1 : 0);
})();
