// =====================================================================
// TRUST IN MED — Fix 14 (remove the رقم القيد step from returning
// entry for saved accounts + auto-activate the cloud-verified role)
// reproduction + verification harness.
// Self-contained, no dependencies: `node rep-fix14.test.js` —
// exits 0 when every check passes.
//
// OWNER REPORTS (live, device browser):
//  * 2026-12-10 21:20–21:32 +03: saved account (Google signed in,
//    greeted by name, «حسابك محفوظ على هذا الجهاز — أدخل رمزك
//    الشخصي فقط») still reached a «رقم القيد الخاص بك» re-link
//    dialog after he typed 27120034. Owner instruction, verbatim:
//    «أريدك أن تلغيها للأشخاص الذين حفظوا حساباتهم... وتصبح صفحة
//    الرمز فقط بدون القيد» — cancel that page for people who saved
//    their accounts; the page becomes CODE-ONLY, no رقم القيد.
//  * 2026-12-10 21:39 +03: he entered his personal code TWICE in
//    the re-link dialog; both failed with «تعذّر إعادة الربط —
//    تحقق من الإنترنت وحاول مرة أخرى.» while the browser was
//    online. Root cause (proven by code reading): the server link
//    RPCs return "forbidden" for his Representative row, and the
//    client maps every non-listed error to the internet message.
//  * 2026-12-10 21:41 +03: code-only login SUCCEEDED (personal
//    page opened: 27120034, Batch 11, Group B, Practical 17) BUT
//    the Rep role stayed inactive — read-only Student banner,
//    Library «0 ملف نشط», no upload form; the app wanted ANOTHER
//    role code via «تبديل الصلاحية بإدخال الرمز». Owner standing
//    rule, verbatim: «حافظي على صلاحيات الدخول، فإني لن أكتب الرمز
//    مرة أخرى إذا كتبت مرة واحدة خلاص» — once he types a code
//    once, he never types it again.
//
// This harness proves each root cause behaviourally against the
// REAL functions extracted from index.html, then proves the fixes.
//
// SERVER MODEL: the mock resolves a personal code the way the
// design intends (tim_validate_student_code) and implements the
// link RPCs twice — `patched: false` is the LIVE server today
// (link RPCs refuse every non-Student role with "forbidden"),
// `patched: true` is tim_fix14_rep_link.sql (Representative may
// link; the admin-unlink check runs before the role guard). The
// harness proves the client fix AND that the server patch is
// required for the owner's code-only entry to succeed.
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");
const nodeCrypto = require("node:crypto");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) return null;
  let start = m.index;
  if (src.slice(Math.max(0, start - 6), start) === "async ") start -= 6;
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(start, j + 1);
}

const REAL_BUILD_ID = (html.match(/const TIM_BUILD_ID = "([0-9a-f]{12})"/) || [])[1] || "????????????";

// ---- localStorage stub (shared across "reloads") --------------------
class LS {
  constructor() { this.m = new Map(); }
  getItem(k) { const v = this.m.get(String(k)); return v === undefined ? null : v; }
  setItem(k, v) { this.m.set(String(k), String(v)); }
  removeItem(k) { this.m.delete(String(k)); }
  clear() { this.m.clear(); }
  keys() { return [...this.m.keys()]; }
}

// ---- fake DOM --------------------------------------------------------
class FakeEl {
  constructor(tag, id) {
    this.tagName = (tag || "DIV").toUpperCase();
    this.id = id || "";
    this.dataset = {};
    this.style = {};
    this.value = "";
    this.textContent = "";
    this.innerHTML = "";
    this.children = [];
    this.parentNode = null;
    this._cls = new Set();
    this.classList = {
      add: (...c) => c.forEach(x => this._cls.add(x)),
      remove: (...c) => c.forEach(x => this._cls.delete(x)),
      contains: (c) => this._cls.has(c),
      toggle: (c, f) => { if (f === undefined) f = !this._cls.has(c); if (f) this._cls.add(c); else this._cls.delete(c); }
    };
    this._listeners = {};
    this._removed = false;
  }
  addEventListener(ev, fn) { (this._listeners[ev] = this._listeners[ev] || []).push(fn); }
  remove() { this._removed = true; if (this.parentNode) { const i = this.parentNode.children.indexOf(this); if (i >= 0) this.parentNode.children.splice(i, 1); } }
  appendChild(c) { c.parentNode = this; this.children.push(c); return c; }
  insertBefore(c, ref) { c.parentNode = this; const i = ref ? this.children.indexOf(ref) : -1; if (i >= 0) this.children.splice(i, 0, c); else this.children.push(c); return c; }
  querySelectorAll() { return []; }
  querySelector() { return null; }
  get firstChild() { return this.children[0] || null; }
  focus() {}
  scrollIntoView() {}
  click() { (this._listeners.click || []).forEach(fn => fn({ preventDefault() {} })); }
}
function makeDocument() {
  const els = new Map();
  const doc = {
    _els: els,
    getElementById(id) { return els.get(id) || null; },
    createElement(tag) { return new FakeEl(tag); },
    addEventListener() {},
    querySelectorAll() { return []; },
    querySelector() { return null; },
    visibilityState: "visible"
  };
  doc.register = (el) => { els.set(el.id, el); return el; };
  return doc;
}

// ---- mock cloud ------------------------------------------------------
// google_users rows (the mock's "server"). personal_code is the
// PLAINTEXT test code the mock RPC compares — the real server
// stores a SHA-256 hash and compares server-side; behaviour is
// identical for every path this harness exercises. These are
// HARNESS-ONLY codes, never the owner's real code.
const OWNER_EMAIL = "mohammedsadiqmunif456789@gmail.com";
const STUDENT_EMAIL = "student1@example.com";
const DOCTOR_EMAIL = "dr.path@example.com";
const NEW_EMAIL = "newuser@example.com";
const OWNER_CODE = "REPCODE1";
const STUDENT_CODE = "STUCODE1";
const OWNER_REG = "27120034";
const STUDENT_REG = "27120021";

function makeMockCloud(opts) {
  opts = opts || {};
  const normEmail = s => String(s || "").trim().toLowerCase();
  const normReg = s => String(s == null ? "" : s).trim().replace(/[\s-]/g, "");
  const cloud = {
    patched: !!opts.patched,
    sessionEmail: opts.sessionEmail || null, // live GoTrue session email, or null
    rpcCalls: [],
    users: [
      { email: OWNER_EMAIL, role: "Representative", subject: "", name: "محمد صادق محمد احمد منيف",
        active: true, linked_student_id: "", personal_code: OWNER_CODE,
        first_seen: "2026-12-03T00:00:00.000Z", last_seen: "2026-12-10T21:00:00.000Z",
        code_changed_at: "2026-12-08T00:00:00.000Z", job_number: "", job_verified_at: "",
        doctor_type: "", prac_group: "", theo_groups: "", unlinked_at: null },
      { email: STUDENT_EMAIL, role: "Student", subject: "", name: "أحمد محمد علي",
        active: true, linked_student_id: STUDENT_REG, personal_code: STUDENT_CODE,
        first_seen: "2026-12-08T00:00:00.000Z", last_seen: "2026-12-10T20:00:00.000Z",
        code_changed_at: "2026-12-08T00:00:00.000Z", job_number: "", job_verified_at: "",
        doctor_type: "", prac_group: "", theo_groups: "", unlinked_at: null },
      { email: DOCTOR_EMAIL, role: "Doctor", subject: "Pathology", name: "Dr Pathology",
        active: true, linked_student_id: "", personal_code: "",
        first_seen: "2026-12-07T00:00:00.000Z", last_seen: "2026-12-10T20:00:00.000Z",
        code_changed_at: "", job_number: "777001", job_verified_at: "2026-12-07T00:00:00.000Z",
        doctor_type: "prac", prac_group: "2", theo_groups: "", unlinked_at: null }
    ],
    roster: [
      { id: "27120034", name: "محمد صادق محمد احمد منيف", group: 17, theoGroup: "B", batch: "Batch 11", gender: "M" },
      { id: "27120021", name: "أحمد محمد علي", group: 17, theoGroup: "B", batch: "Batch 11", gender: "M" }
    ]
  };
  const findUser = em => cloud.users.find(u => normEmail(u.email) === normEmail(em)) || null;
  const codeProves = (em, code) => {
    const u = findUser(em);
    return !!(u && u.active !== false && u.personal_code && u.personal_code === String(code || "").trim());
  };
  const snakeRow = u => {
    if (!u) return null;
    return { email: u.email, role: u.role, subject: u.subject || "", name: u.name || "",
      active: u.active !== false, linked_student_id: u.linked_student_id || "",
      first_seen: u.first_seen || "", last_seen: u.last_seen || "",
      code_changed_at: u.code_changed_at || "", job_number: u.job_number || "",
      job_verified_at: u.job_verified_at || "", doctor_type: u.doctor_type || "",
      prac_group: u.prac_group || "", theo_groups: u.theo_groups || "" };
  };
  // tim_google_link_by_code, exactly as the SQL: the `patched`
  // variant is tim_fix14_rep_link.sql (Rep allowed; unlinked
  // checked BEFORE the role guard), the other is the live server.
  function linkByCode(p_email, p_code, p_reg_id) {
    const em = normEmail(p_email), reg = normReg(p_reg_id);
    if (!em || !reg || !p_code || !String(p_code).trim()) return { ok: false, error: "bad_request" };
    if (!codeProves(em, p_code)) return { ok: false, error: "bad_code" };
    const row = findUser(em);
    if (!row) return { ok: false, error: "not_found" };
    if (cloud.patched) {
      if (row.unlinked_at) return { ok: false, error: "unlinked" };
      if (row.role !== "Student" && row.role !== "Representative") return { ok: false, error: "forbidden" };
    } else {
      if (row.role !== "Student") return { ok: false, error: "forbidden" };
      if (row.unlinked_at) return { ok: false, error: "unlinked" };
    }
    const other = cloud.users.find(u => normReg(u.linked_student_id) === reg && normEmail(u.email) !== em);
    if (other) return { ok: false, error: "taken" };
    const codeOwner = cloud.users.find(u => normReg(u.linked_student_id) === reg && normEmail(u.email) !== em && u.personal_code);
    if (codeOwner) return { ok: false, error: "code_protected" };
    row.linked_student_id = reg;
    row.unlinked_at = null;
    row.last_seen = new Date().toISOString();
    return { ok: true, linked: reg };
  }
  function linkSelf(p_reg_id) {
    const em = cloud.sessionEmail ? normEmail(cloud.sessionEmail) : "";
    if (!em) return { ok: false, error: "auth_required" };
    const reg = normReg(p_reg_id);
    if (!reg) return { ok: false, error: "regid_required" };
    const row = findUser(em);
    if (row && !cloud.patched && row.role !== "Student") return { ok: false, error: "forbidden" };
    if (row && cloud.patched && row.role !== "Student" && row.role !== "Representative") return { ok: false, error: "forbidden" };
    const other = cloud.users.find(u => normReg(u.linked_student_id) === reg && normEmail(u.email) !== em);
    if (other) return { ok: false, error: "taken" };
    const codeOwner = cloud.users.find(u => normReg(u.linked_student_id) === reg && normEmail(u.email) !== em && u.personal_code);
    if (codeOwner) return { ok: false, error: "code_protected" };
    if (!row) {
      cloud.users.push({ email: em, role: "Student", subject: "", name: "", active: true,
        linked_student_id: reg, personal_code: "", first_seen: new Date().toISOString(),
        last_seen: new Date().toISOString(), code_changed_at: "", job_number: "",
        job_verified_at: "", doctor_type: "", prac_group: "", theo_groups: "", unlinked_at: null });
    } else {
      row.linked_student_id = reg;
      row.unlinked_at = null;
      row.last_seen = new Date().toISOString();
    }
    return { ok: true, linked: reg };
  }
  function queryBuilder(table) {
    const filters = [];
    const qb = {
      select() { return qb; },
      eq(col, val) { filters.push([col, val]); return qb; },
      limit() { return qb; },
      maybeSingle() {
        return Promise.resolve().then(() => {
          if (table !== "tim_google_users") return { data: null, error: null };
          // RLS is authenticated-only: no GoTrue session -> empty read.
          if (!cloud.sessionEmail) return { data: null, error: null };
          const rows = cloud.users.filter(u =>
            filters.every(([c, v]) => String(c === "linked_student_id" ? normReg(u.linked_student_id) : (u[c] === undefined ? "" : u[c])) === String(c === "linked_student_id" ? normReg(v) : v)));
          return { data: rows.length ? snakeRow(rows[0]) : null, error: null };
        });
      },
      then(resolve, reject) {
        return Promise.resolve().then(() => {
          if (table !== "tim_google_users") return { data: [], error: null };
          if (!cloud.sessionEmail) return { data: [], error: null };
          const rows = cloud.users.filter(u =>
            filters.every(([c, v]) => String(c === "linked_student_id" ? normReg(u.linked_student_id) : (u[c] === undefined ? "" : u[c])) === String(c === "linked_student_id" ? normReg(v) : v)));
          return { data: rows.map(snakeRow), error: null };
        }).then(resolve, reject);
      }
    };
    return qb;
  }
  cloud.client = {
    rpc(name, args) {
      cloud.rpcCalls.push(name);
      return Promise.resolve().then(() => {
        if (name === "tim_validate_student_code") {
          return { data: codeProves(args && args.p_email, args && args.p_code), error: null };
        }
        if (name === "tim_google_lookup_self") {
          const row = cloud.sessionEmail ? findUser(cloud.sessionEmail) : null;
          return { data: row ? snakeRow(row) : null, error: null };
        }
        if (name === "tim_google_lookup_by_code") {
          if (!codeProves(args && args.p_email, args && args.p_code)) return { data: { ok: false }, error: null };
          const row = findUser(args.p_email);
          return { data: { ok: true, row: snakeRow(row) }, error: null };
        }
        if (name === "tim_google_link_for_code") {
          if (!codeProves(args && args.p_email, args && args.p_code)) return { data: null, error: null };
          const row = findUser(args.p_email);
          if (!row) return { data: null, error: null };
          return { data: { linked_student_id: row.linked_student_id || "", name: row.name || "", role: row.role || "", active: row.active !== false }, error: null };
        }
        if (name === "tim_google_link_by_code") {
          return { data: linkByCode(args && args.p_email, args && args.p_code, args && args.p_reg_id), error: null };
        }
        if (name === "tim_google_link_self") {
          return { data: linkSelf(args && args.p_reg_id), error: null };
        }
        if (name === "tim_student_has_personal_code") {
          const byEmail = args && args.p_email ? findUser(args.p_email) : null;
          const byId = args && args.p_reg_id ? cloud.users.find(u => normReg(u.linked_student_id) === normReg(args.p_reg_id)) : null;
          const row = byEmail || byId;
          return { data: !!(row && row.personal_code), error: null };
        }
        if (name === "tim_google_record_signin") {
          return { data: { ok: true }, error: null };
        }
        return { error: { message: "Could not find the function public." + name + " in the schema cache", code: "PGRST202" } };
      });
    },
    from(table) { return queryBuilder(table); },
    auth: {
      getSession() {
        return Promise.resolve({ data: { session: cloud.sessionEmail ? { user: { email: cloud.sessionEmail } } : null }, error: null });
      },
      initialize() { return Promise.resolve({}); }
    }
  };
  cloud.findUser = findUser;
  cloud.snakeRow = snakeRow;
  cloud.normEmail = normEmail;
  cloud.normReg = normReg;
  return cloud;
}

// ---- sandbox builder -------------------------------------------------
// Real functions extracted from index.html; everything else is a
// stub or a recorder. The wrappers below count regid prompts,
// code-only routings, job-number routings and entered roles — the
// ground truth for every assertion.
const FN_NAMES = [
  "timGoogleNormEmail", "timGoogleNormRegId", "timGoogleNormJobNum",
  "timGoogleLoadUsers", "timGoogleSaveUsersLocal",
  "timReturningLinksLoad", "timReturningLinksSave", "timReturningLinkFor",
  "timFix14SavedRegId", "timFix14SavedAccount", "timFix14ToCodeOnly", "timFix14PromptOrCode",
  "timGoogleLookup", "timGoogleLookupByCode", "timGoogleLookupNoPrune",
  "timGooglePersonalCodeLogin", "timGoogleLinkForCode", "timGoogleLinkForCodeChecked",
  "timGoogleLinkSelfRpc", "timGoogleLinkByCodeRpc", "timGoogleSessionEmail",
  "timGoogleRegIdOwner", "timGoogleClaimRegId",
  "timGoogleSaveUser", "timGoogleRecordSigninRpc",
  "timGoogleStudentHasPersonalCode",
  "timGoogleStudentInfoByRegId",
  "timGoogleApplyLinkedStudent", "timGoogleClearStudentIdentity", "timGoogleEnsureProfileFor",
  "timGoogleClampEntryRole",
  "timGoogleRecordSignIn",
  "timGoogleDoctorVerifiedFor", "timGoogleBindDoctor",
  "timGooglePromptJobNumber", "timGoogleShowJobNumScreen", "timGoogleHideJobNumScreen",
  "timGooglePromptStudentId", "timGoogleShowRegIdScreen", "timGoogleHideRegIdScreen",
  "timGoogleGoToPersonalCodeLogin", "timReturningFormSelect",
  "timGoogleEnterLinkedOrPrompt",
  "timGoogleApplyRole", "timGoogleEnterDirect", "timGoogleVerifyDirectLink", "timGoogleEnterGenericAfterGoogle",
  "timSecondEntryVerify", "timSecondEntryApplyCloud", "timUnifiedEntrySubmit",
  "timGoogleSha256Hex", "timOfflineSha256Hex",
  "timDeviceTrustRecord", "timDeviceTrustLoad", "timDeviceTrustValid",
  "timOfflineSaveSession", "timOfflineLoadSession", "timOfflineSaveFromCurrentState",
  "timGateEnterSession", "timWithTimeout", "hasPerm", "getRolePerms", "createDefaultRolePermissions",
  "timOfflineIntegrityInput", "escapeHtml"
];

function buildSandbox(cloud, ls, opts) {
  opts = opts || {};
  const windowObj = {
    __timSessionCode: null, __timDoctorCode: null, __timStudentCode: null,
    __timStudentPersonalCode: null, __timBoundDoctor: null,
    __timOfflineMode: false, __timOfflineIdentity: null,
    __timDoctorMintedAt: null, __timDoctorExpiresAt: null,
    crypto: globalThis.crypto
  };
  const toasts = [];
  const doc = makeDocument();
  function reg(tag, id, hidden) {
    const el = doc.register(new FakeEl(tag, id));
    if (hidden) el.classList.add("hidden");
    return el;
  }
  // Gate + unified code box.
  const gate = reg("div", "prod-access-gate", false);
  reg("div", "tim-second-entry-box", true);
  reg("input", "tim-second-entry-code", false);
  reg("p", "tim-second-entry-err", true);
  reg("button", "tim-second-entry-btn", false);
  reg("p", "tim-second-entry-sub", false);
  reg("button", "tim-second-entry-switch", false);
  reg("input", "prod-gate-personal-email", false);
  // Regid screen (first-time linking — must stay intact).
  reg("div", "tim-google-regid-screen", true);
  reg("form", "tim-google-regid-form", false);
  reg("input", "tim-google-regid", false);
  reg("div", "tim-google-regid-code-step", true);
  reg("input", "tim-google-regid-code", false);
  reg("p", "tim-google-regid-code-err", true);
  reg("button", "tim-google-regid-code-submit", false);
  reg("button", "tim-google-regid-code-cancel", false);
  reg("p", "tim-google-regid-err", true);
  reg("div", "tim-google-regid-pick", true);
  reg("button", "tim-google-regid-back", false);
  reg("button", "tim-google-regid-goto-code", false);
  reg("button", "tim-google-regid-goto-code2", false);
  // Job-number screen (doctor code page).
  reg("div", "tim-google-jobnum-screen", true);
  reg("form", "tim-google-jobnum-form", false);
  reg("input", "tim-google-jobnum", false);
  reg("p", "tim-google-jobnum-err", true);
  reg("button", "tim-google-jobnum-back", false);
  // Code-setup screen (first-time personal-code creation).
  reg("div", "tim-google-code-setup-screen", true);
  reg("form", "tim-google-code-setup-form", false);
  reg("input", "tim-google-code-new", false);
  reg("input", "tim-google-code-new2", false);
  reg("p", "tim-google-code-setup-err", true);
  reg("button", "tim-google-code-setup-back", false);
  // Misc.
  reg("p", "tim-google-status", true);
  reg("p", "tim-offline-hint", false);
  reg("div", "modal-backdrop", true);
  reg("div", "readonly-banner", true);
  reg("main", "main-content", false);
  reg("div", "app-shell", false);
  const extState = {
    doctorProfile: {}, studentProfile: {}, rolePermissions: {},
    students: cloud.roster.map(r => ({ studentCode: r.id, name: r.name, pracGroup: r.group, theoGroup: r.theoGroup, batch: r.batch, gender: r.gender, active: true })),
    errorLog: [], settings: {}, prodSecurity: {}
  };
  const ctx = {
    console,
    crypto: globalThis.crypto,
    TextEncoder, TextDecoder,
    setTimeout, clearTimeout, setInterval, clearInterval,
    window: windowObj,
    localStorage: ls,
    sessionStorage: new LS(),
    navigator: { onLine: true },
    document: doc,
    location: { href: "https://trust-in-med.vercel.app/index.html", origin: "https://trust-in-med.vercel.app", pathname: "/index.html", reload() {} },
    fetch: async () => ({ ok: true, status: 200 }),
    ui: { role: "Student", activeView: "student-portal" },
    prodSession: { unlocked: false, sessionValidated: false, saValidated: false },
    lockSession: { authenticated: false },
    extState,
    state: { subjects: [{ name: "Pathology" }, { name: "Metabolism" }], labs: [], isDemoMode: false },
    timDoctorAcctState: { bound: null },
    timGoogleCloudLinkedEmails: {},
    timGoogleLastApplied: { email: "", at: 0, role: "Student" },
    timGoogleSessionApplied: false,
    timGooglePendingId: { email: "", name: "" },
    timGooglePendingRelink: { email: "", regId: "", name: "" },
    timGooglePendingJob: { email: "", name: "", entry: null },
    timReturningSelectedEmail: "",
    timUnifiedEntryTypedOnly: false,
    timUnifiedEntryBindSeq: 0,
    // Exact key literals from index.html (asserted in §0 below).
    TIM_GOOGLE_SESSION_KEY: "trust_in_med_google_session_v1",
    TIM_GOOGLE_USERS_KEY: "trust_in_med_google_users_v1",
    TIM_RETURNING_LINKS_KEY: "tim_returning_links_v1",
    TIM_DEVICE_TRUST_KEY: "trust_in_med_device_trust_v1",
    TIM_OFFLINE_SESSION_KEY: "trust_in_med_offline_session_v1",
    TIM_CLOUD_STUDENTS_KEY: "trust_in_med_cloud_students_v1",
    TIM_GOOGLE_ROLES: ["Student", "Doctor", "Admin", "Representative"],
    TIM_OFFLINE_ROLES: ["Student", "Doctor", "Admin", "Representative"],
    TIM_BUILD_ID: REAL_BUILD_ID,
    supabaseClient: cloud.client,
    // Recorders / counters.
    __toasts: toasts,
    __renders: 0,
    __promptCount: 0,
    __codeOnlyRoutes: 0,
    __jobNumRoutes: 0,
    __enteredRoles: [],
    __codeSetupShown: false,
    __offlineEnterCalls: 0,
    __online: opts.online !== false,
    __gateClosed: false,
    showToast(msg, kind) { toasts.push(String(msg)); },
    renderApp() {
      ctx.__renders++;
      // Faithful copy of the real renderApp banner line:
      // the read-only banner shows ONLY for a Student session.
      const b = doc.getElementById("readonly-banner");
      if (b) b.classList.toggle("hidden", ctx.ui.role !== "Student");
    },
    closeProdGate() { ctx.__gateClosed = true; gate.classList.add("hidden"); },
    saveExtState() {}, saveState() {}, logAudit() {},
    timGoogleDiag() {},
    timEnsureCodesClient: async () => { ctx.supabaseClient = cloud.client; return true; },
    initSupabase: async () => { ctx.supabaseClient = cloud.client; return true; },
    timUnifiedEntryBind() {},
    timUnifiedEntryProbeOnline: async () => ctx.__online,
    timGoogleRefreshCloudStudents() {},
    timGoogleShowCodeSetupScreen() { ctx.__codeSetupShown = true; },
    timGoogleLocalStudentName: () => "",
    timGoogleEnsureStudentName() {},
    timGoogleCloudStudentByRegId: async () => null,
    timTheoLetter: () => "",
    timGoogleJobNumSubmit: async () => ({ ok: false }),
    timGateSwitchPreEnter79() {},
    timGoogleResolveStudentNameFast: async () => null,
    timReturnHintUpdate: async () => "returning",
    timDoctorMintJobSessionOrWarn: async () => true,
    timOfflineEnterAndOpen: async () => { ctx.__offlineEnterCalls++; return { ok: false, reason: "code-wrong" }; },
    timOfflineEnterCore: async () => ({ ok: false, reason: "code-wrong" })
  };
  vm.createContext(ctx);
  // Load the real functions.
  const missing = [];
  const code = [];
  for (const name of FN_NAMES) {
    const fn = extractFn(html, name);
    if (!fn) { missing.push(name); continue; }
    code.push(fn);
  }
  if (missing.length) console.log("  [harness note] not extracted (stubbed): " + missing.join(", "));
  vm.runInContext(code.join("\n;\n"), ctx);
  // Wrappers: count routing decisions without changing behaviour.
  const _realPrompt = ctx.timGooglePromptStudentId;
  ctx.timGooglePromptStudentId = function (...a) { ctx.__promptCount++; return _realPrompt.apply(this, a); };
  const _realGoto = ctx.timGoogleGoToPersonalCodeLogin;
  ctx.timGoogleGoToPersonalCodeLogin = function (...a) { ctx.__codeOnlyRoutes++; return _realGoto.apply(this, a); };
  const _realJob = ctx.timGooglePromptJobNumber;
  ctx.timGooglePromptJobNumber = function (...a) { ctx.__jobNumRoutes++; return _realJob.apply(this, a); };
  const _realEnter = ctx.timGateEnterSession;
  ctx.timGateEnterSession = function (role, boundName) { ctx.__enteredRoles.push(role); return _realEnter.apply(this, [role, boundName]); };
  return { ctx, doc, toasts, windowObj, extState };
}

// ---- device seeders --------------------------------------------------
// Local users row shape, exactly as timGoogleSaveUser writes it.
function localUserRow(email, extra) {
  return Object.assign({
    email: email, role: "Student", subject: "", name: "",
    active: true, linkedStudentId: "", group: "",
    firstSeen: "2026-12-08T00:00:00.000Z", lastSeen: "2026-12-10T21:00:00.000Z",
    codeChangedAt: "2026-12-08T00:00:00.000Z", personalCodeHash: "", hasPersonalCode: false,
    jobNumber: "", jobVerifiedAt: "", doctorType: "", pracGroup: "", theoGroups: "",
    updated_at: "2026-12-10T21:00:00.000Z"
  }, extra || {});
}
function seedSavedRepDevice(ls) {
  // The owner's device, as observed 21:20 +03: Google signed in,
  // local Rep row WITH the student link (the link the old code
  // wiped on every sign-in), returning-links cache holding it.
  ls.setItem("trust_in_med_google_users_v1", JSON.stringify([
    localUserRow(OWNER_EMAIL, { role: "Representative", name: "محمد صادق محمد احمد منيف", linkedStudentId: OWNER_REG, personalCodeHash: nodeCrypto.createHash("sha256").update("tim::" + OWNER_CODE).digest("hex"), hasPersonalCode: true })
  ]));
  ls.setItem("tim_returning_links_v1", JSON.stringify([
    { email: OWNER_EMAIL, linkedStudentId: OWNER_REG, name: "محمد صادق محمد احمد منيف", updatedAt: "2026-12-10T21:00:00.000Z" }
  ]));
  ls.setItem("trust_in_med_google_session_v1", JSON.stringify({ email: OWNER_EMAIL, role: "Representative", name: "محمد صادق محمد احمد منيف", at: "2026-12-10T21:00:00.000Z", generic: false }));
}
function seedSavedStudentDevice(ls) {
  ls.setItem("trust_in_med_google_users_v1", JSON.stringify([
    localUserRow(STUDENT_EMAIL, { role: "Student", name: "أحمد محمد علي", linkedStudentId: STUDENT_REG, personalCodeHash: nodeCrypto.createHash("sha256").update("tim::" + STUDENT_CODE).digest("hex"), hasPersonalCode: true })
  ]));
  ls.setItem("tim_returning_links_v1", JSON.stringify([
    { email: STUDENT_EMAIL, linkedStudentId: STUDENT_REG, name: "أحمد محمد علي", updatedAt: "2026-12-10T21:00:00.000Z" }
  ]));
}
function seedSavedDoctorDevice(ls) {
  ls.setItem("trust_in_med_google_users_v1", JSON.stringify([
    localUserRow(DOCTOR_EMAIL, { role: "Doctor", subject: "Pathology", name: "Dr Pathology", linkedStudentId: "", personalCodeHash: "", hasPersonalCode: false, jobNumber: "777001", jobVerifiedAt: "2026-12-07T00:00:00.000Z", doctorType: "prac", pracGroup: "2" })
  ]));
  ls.setItem("trust_in_med_google_session_v1", JSON.stringify({ email: DOCTOR_EMAIL, role: "Doctor", subject: "Pathology", name: "Dr Pathology", jobNumber: "777001", at: "2026-12-10T21:00:00.000Z", generic: false }));
}
function seedDeviceTrustOnly(ls, email, regId, code) {
  // A device whose ONLY stored link is the trust record (no cache,
  // no local row link) — the third Fix 14 heal source.
  const hash = nodeCrypto.createHash("sha256").update("tim::" + code).digest("hex");
  const rec = { v: 1, email: email, linkedStudentId: regId, codeHash: hash, codeChangedAt: "2026-12-08T00:00:00.000Z", verifiedAt: "2026-12-10T21:00:00.000Z", check: "" };
  const input = "tim-device-trust-v1::" + rec.email + "|" + rec.linkedStudentId + "|" + rec.codeHash + "|" + rec.codeChangedAt;
  rec.check = nodeCrypto.createHash("sha256").update(input).digest("hex");
  ls.setItem("trust_in_med_device_trust_v1", JSON.stringify(rec));
}
function regidScreenVisible(doc) {
  const sc = doc.getElementById("tim-google-regid-screen");
  return !!(sc && !sc.classList.contains("hidden"));
}
function codeBoxVisible(doc) {
  const box = doc.getElementById("tim-second-entry-box");
  return !!(box && !box.classList.contains("hidden"));
}
function jobNumScreenVisible(doc) {
  const sc = doc.getElementById("tim-google-jobnum-screen");
  return !!(sc && !sc.classList.contains("hidden"));
}

// ---- test helpers ------------------------------------------------------
function fire(el, ev, arg) {
  const list = (el && el._listeners && el._listeners[ev]) || [];
  const results = [];
  for (const fn of list) results.push(fn(arg || { preventDefault() {} }));
  return results;
}
const tick = (ms) => new Promise(r => setTimeout(r, ms || 50));

// =====================================================================
// TESTS
// =====================================================================
(async function main() {
  console.log("Trust in Med — Fix 14 harness (build " + REAL_BUILD_ID + ")");

  // §0 — static guards: the fix is in the file, the first-time
  // screens are intact (the fix removes the PATH, not the screens).
  section("§0 Static guards");
  check("fix14 helpers exist in index.html",
    html.includes("function timFix14SavedRegId") && html.includes("function timFix14SavedAccount") &&
    html.includes("function timFix14ToCodeOnly") && html.includes("function timFix14PromptOrCode"));
  check("session key literals match the file",
    html.includes('const TIM_GOOGLE_SESSION_KEY = "trust_in_med_google_session_v1"') &&
    html.includes('const TIM_RETURNING_LINKS_KEY = "tim_returning_links_v1"') &&
    html.includes('const TIM_DEVICE_TRUST_KEY = "trust_in_med_device_trust_v1"') &&
    html.includes('const TIM_GOOGLE_USERS_KEY = "trust_in_med_google_users_v1"'));
  check("code-only entry enters the cloud role (no hardcoded Student)",
    html.includes("timGateEnterSession(_enterRole)") && html.includes("role: _enterRole"));
  check("first-time regid screen still in the file (path removed, screen kept)",
    html.includes('id="tim-google-regid-screen"') && html.includes("رقم القيد الخاص بك") &&
    html.includes("هذا الرقم له رمز شخصي") && html.includes("تأكيد الرمز وإعادة الربط"));
  check("first-time code-setup screen still in the file",
    html.includes('id="tim-google-code-setup-screen"') && html.includes("timGoogleShowCodeSetupScreen"));
  check("relink maps forbidden honestly (not as an internet error)",
    html.includes('else if (_er === "forbidden")') && html.includes("تعذّر إعادة الربط من الخادم لهذا الحساب"));
  check("no-link error no longer funnels to Google sign-in",
    !html.includes("ادخل مرة واحدة بإيميل Google لربط حسابك، وبعدها يكفي رمزك الشخصي") &&
    html.includes("راجع المشرف العام لمراجعة الربط من لوحة المستخدمين"));
  check("Representative can save an offline session (TIM_OFFLINE_ROLES includes it)",
    /const TIM_OFFLINE_ROLES = \[[^\]]*"Representative"[^\]]*\]/.test(html));

  // §A — Fix 14 helpers: saved-account detection + routing.
  section("§A Saved-account detection + routing (helpers)");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    check("A1 saved reg_id resolves from the returning-links cache",
      ctx.timFix14SavedRegId(OWNER_EMAIL) === OWNER_REG);
    check("A2 saved reg_id resolves from the local users row (no cache)",
      (() => { const ls2 = new LS(); ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow(OWNER_EMAIL, { role: "Representative", linkedStudentId: OWNER_REG })])); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14SavedRegId(OWNER_EMAIL) === OWNER_REG; })());
    check("A3 saved reg_id resolves from the device-trust record only",
      (() => { const ls3 = new LS(); seedDeviceTrustOnly(ls3, OWNER_EMAIL, OWNER_REG, OWNER_CODE); const s3 = buildSandbox(makeMockCloud({ patched: true }), ls3); return s3.ctx.timFix14SavedRegId(OWNER_EMAIL) === OWNER_REG; })());
    check("A4 unknown email has no saved reg_id", ctx.timFix14SavedRegId(NEW_EMAIL) === "");
    check("A5a saved account: cached link", ctx.timFix14SavedAccount(OWNER_EMAIL) === true);
    check("A5b saved account: local row with a personal-code hash, no link",
      (() => { const ls2 = new LS(); ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow(STUDENT_EMAIL, { linkedStudentId: "", personalCodeHash: "abc", hasPersonalCode: true })])); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14SavedAccount(STUDENT_EMAIL) === true; })());
    check("A5c saved account: local staff row (Rep), no link, no code",
      (() => { const ls2 = new LS(); ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow(OWNER_EMAIL, { role: "Representative", linkedStudentId: "" })])); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14SavedAccount(OWNER_EMAIL) === true; })());
    check("A5d NOT saved: unknown email", ctx.timFix14SavedAccount(NEW_EMAIL) === false);
    check("A5e NOT saved: plain local student row, no link, no code",
      (() => { const ls2 = new LS(); ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow(NEW_EMAIL, { role: "Student", linkedStudentId: "" })])); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14SavedAccount(NEW_EMAIL) === false; })());
    check("A6 prompts suppressed on silent restore (allowPrompt=false)",
      ctx.timFix14PromptOrCode(OWNER_EMAIL, "", false) === false && ctx.__promptCount === 0 && ctx.__codeOnlyRoutes === 0 && !regidScreenVisible(doc));
    check("A7 saved account routes to the code-only page, zero رقم القيد prompts",
      ctx.timFix14PromptOrCode(OWNER_EMAIL, "محمد صادق محمد احمد منيف", true) === true &&
      ctx.__codeOnlyRoutes === 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc));
    check("A8 first-time account gets the رقم القيد prompt once",
      (() => { const ls2 = new LS(); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14PromptOrCode(NEW_EMAIL, "", true) === true && s2.ctx.__promptCount === 1 && regidScreenVisible(s2.doc) && s2.ctx.__codeOnlyRoutes === 0; })());
    check("A9 saved doctor routes to the job-number screen (his code page)",
      (() => { const ls2 = new LS(); seedSavedDoctorDevice(ls2); const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2); return s2.ctx.timFix14ToCodeOnly(DOCTOR_EMAIL) === true && s2.ctx.__jobNumRoutes === 1 && jobNumScreenVisible(s2.doc) && !regidScreenVisible(s2.doc) && s2.ctx.__promptCount === 0; })());
  }

  // §B — RecordSignIn must not wipe the stored link.
  section("§B Google sign-in must not wipe the stored link");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx } = buildSandbox(cloud, ls);
    const entry = await ctx.timGoogleLookup(OWNER_EMAIL);
    check("B0 cloud Rep row carries no link (the live shape)", entry && entry.role === "Representative" && !entry.linkedStudentId);
    await ctx.timGoogleRecordSignIn(OWNER_EMAIL, "محمد صادق محمد احمد منيف", entry);
    const kept = ctx.timGoogleLoadUsers().find(u => ctx.timGoogleNormEmail(u.email) === OWNER_EMAIL);
    check("B1 stored link survives a Google sign-in (was wiped to \"\" before the fix)",
      kept && kept.linkedStudentId === OWNER_REG, kept && ("kept=" + JSON.stringify(kept.linkedStudentId)));
    const ls2 = new LS();
    ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow(OWNER_EMAIL, { role: "Representative", linkedStudentId: "" })]));
    const cloud2 = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const s2 = buildSandbox(cloud2, ls2);
    const entry2 = await s2.ctx.timGoogleLookup(OWNER_EMAIL);
    await s2.ctx.timGoogleRecordSignIn(OWNER_EMAIL, "محمد صادق محمد احمد منيف", entry2);
    const kept2 = s2.ctx.timGoogleLoadUsers().find(u => s2.ctx.timGoogleNormEmail(u.email) === OWNER_EMAIL);
    check("B2 no link stored stays unlinked (no resurrection)", kept2 && kept2.linkedStudentId === "");
  }

  // §C — code-only verify + unified submit (the owner's live flow).
  section("§C Code-only entry (patched server = Fix 14 SQL applied)");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    const res = await ctx.timSecondEntryVerify(OWNER_EMAIL, OWNER_CODE);
    check("C1 saved Rep: code proves, link heals from the device, role is Representative",
      res && res.ok === true && res.linked === OWNER_REG && res.role === "Representative",
      res && JSON.stringify(res));
    check("C1b the heal persisted the link in the cloud row",
      cloud.findUser(OWNER_EMAIL).linked_student_id === OWNER_REG);
    ctx.timReturningSelectedEmail = OWNER_EMAIL;
    doc.getElementById("tim-second-entry-code").value = OWNER_CODE;
    const sub = await ctx.timUnifiedEntrySubmit();
    check("C2 code-only submit enters as Representative (no second code, no role-switch prompt)",
      sub && sub.ok === true && sub.mode === "online" && sub.role === "Representative" && ctx.ui.role === "Representative",
      sub && JSON.stringify(sub) + " ui.role=" + ctx.ui.role);
    check("C2b session marker carries the Representative role",
      (() => { try { return JSON.parse(ls.getItem("trust_in_med_google_session_v1") || "{}").role === "Representative"; } catch (e) { return false; } })());
    check("C2c student profile applied (own page: 27120034)",
      ctx.extState.studentProfile.studentId === OWNER_REG);
    check("C2d read-only Student banner hidden for a Rep session",
      doc.getElementById("readonly-banner").classList.contains("hidden"));
    check("C2e Library upload permitted for the entered Rep role",
      ctx.hasPerm("canUploadFiles") === true);
    check("C2f zero رقم القيد prompts and the regid screen never showed",
      ctx.__promptCount === 0 && !regidScreenVisible(doc));
    check("C2g offline record saved with the Representative role",
      await (async () => { await tick(200); const rec = await ctx.timOfflineLoadSession(); return !!(rec && rec.role === "Representative" && rec.linkedStudentId === OWNER_REG); })());
  }

  // §C3 — the same flow against the LIVE (unpatched) server proves
  // the SQL patch is required, and that the client now fails honestly.
  section("§C3 Unpatched server: the SQL patch is required (honest failure, no loop)");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: false, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    const res = await ctx.timSecondEntryVerify(OWNER_EMAIL, OWNER_CODE);
    check("C3a unpatched server: heal returns forbidden -> verify is no-link (SQL patch required)",
      res && res.ok === false && res.reason === "no-link", res && JSON.stringify(res));
    check("C3b the cloud link was NOT persisted (server refused it)",
      cloud.findUser(OWNER_EMAIL).linked_student_id === "");
    ctx.timReturningSelectedEmail = OWNER_EMAIL;
    doc.getElementById("tim-second-entry-code").value = OWNER_CODE;
    const sub = await ctx.timUnifiedEntrySubmit();
    const errEl = doc.getElementById("tim-second-entry-err");
    check("C3c submit fails honestly: Super Admin message, no Google re-link funnel",
      sub && sub.ok === false && sub.reason === "no-link" &&
      errEl && errEl.textContent.indexOf("المشرف العام") !== -1 &&
      errEl.textContent.indexOf("Google") === -1, errEl && errEl.textContent);
    check("C3d still zero رقم القيد prompts on the unpatched server",
      ctx.__promptCount === 0 && !regidScreenVisible(doc));
  }

  // §C4–C6 — student flows + wrong code.
  section("§C4–C6 Student code-only entry + wrong code");
  {
    const ls = new LS();
    seedSavedStudentDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: STUDENT_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    const res = await ctx.timSecondEntryVerify(STUDENT_EMAIL, STUDENT_CODE);
    check("C4 saved student: code proves, role is Student only (no Rep offered)",
      res && res.ok === true && res.linked === STUDENT_REG && res.role === "Student", res && JSON.stringify(res));
    ctx.timReturningSelectedEmail = STUDENT_EMAIL;
    doc.getElementById("tim-second-entry-code").value = STUDENT_CODE;
    const sub = await ctx.timUnifiedEntrySubmit();
    check("C4b student enters the student portal, own profile applied",
      sub && sub.ok === true && ctx.ui.role === "Student" && ctx.extState.studentProfile.studentId === STUDENT_REG);
    check("C4c student cannot upload (Library form stays hidden for students)",
      ctx.hasPerm("canUploadFiles") === false);
    check("C4d zero رقم القيد prompts for the saved student", ctx.__promptCount === 0 && !regidScreenVisible(doc));
  }
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    const res = await ctx.timSecondEntryVerify(OWNER_EMAIL, "WRONGCODE");
    check("C5 wrong code is refused (bad-code)", res && res.ok === false && res.reason === "bad-code", res && JSON.stringify(res));
    ctx.timReturningSelectedEmail = OWNER_EMAIL;
    doc.getElementById("tim-second-entry-code").value = "WRONGCODE";
    const sub = await ctx.timUnifiedEntrySubmit();
    const errEl = doc.getElementById("tim-second-entry-err");
    check("C5b wrong code shows the wrong-code message and enters nothing",
      sub && sub.ok === false && ctx.__enteredRoles.length === 0 &&
      errEl && errEl.textContent.indexOf("غير صحيح") !== -1, errEl && errEl.textContent);
  }
  {
    // A Super Admin value in the cloud row must never enter as
    // Super Admin through the code-only path (allowlist).
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    cloud.users.push({ email: "sa-student@example.com", role: "Super Admin", subject: "", name: "SA Student",
      active: true, linked_student_id: "27120099", personal_code: "SACODE11",
      first_seen: "", last_seen: "", code_changed_at: "", job_number: "", job_verified_at: "",
      doctor_type: "", prac_group: "", theo_groups: "", unlinked_at: null });
    ls.setItem("trust_in_med_google_users_v1", JSON.stringify([localUserRow("sa-student@example.com", { role: "Super Admin", linkedStudentId: "27120099", personalCodeHash: "x", hasPersonalCode: true })]));
    ls.setItem("tim_returning_links_v1", JSON.stringify([{ email: "sa-student@example.com", linkedStudentId: "27120099", name: "SA Student", updatedAt: "" }]));
    const { ctx } = buildSandbox(cloud, ls);
    const res = await ctx.timSecondEntryVerify("sa-student@example.com", "SACODE11");
    check("C6 Super Admin cloud value falls back to Student on the code-only path",
      res && res.ok === true && res.role === "Student", res && JSON.stringify(res));
  }

  // §D — Google sign-in flows: saved accounts never see رقم القيد.
  section("§D Google sign-in flows (saved vs first-time)");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: null }); // lookup cannot answer from the cloud
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleApplyRole(OWNER_EMAIL, "محمد صادق محمد احمد منيف", { allowPrompt: true });
    check("D1 ApplyRole, saved Rep, cloud lookup dead: code-only page, zero prompts",
      ctx.__codeOnlyRoutes >= 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc),
      "routes=" + ctx.__codeOnlyRoutes + " prompts=" + ctx.__promptCount);
  }
  {
    const ls = new LS();
    const cloud = makeMockCloud({ patched: true, sessionEmail: null });
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleApplyRole(NEW_EMAIL, "", { allowPrompt: true });
    check("D2 ApplyRole, first-time user: رقم القيد prompt exactly once",
      ctx.__promptCount === 1 && regidScreenVisible(doc) && ctx.__codeOnlyRoutes === 0);
  }
  {
    const ls = new LS();
    seedSavedStudentDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: null });
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleApplyRole(STUDENT_EMAIL, "أحمد محمد علي", { allowPrompt: true });
    check("D3 ApplyRole, saved student, local-only link: code-only page, zero prompts",
      ctx.__codeOnlyRoutes >= 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc));
  }
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: null });
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleEnterDirect(OWNER_EMAIL, "محمد صادق محمد احمد منيف");
    await tick(80);
    check("D4 EnterDirect, saved Rep, cloud-confirm dead: code-only page, zero prompts",
      ctx.__codeOnlyRoutes >= 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc),
      "routes=" + ctx.__codeOnlyRoutes + " prompts=" + ctx.__promptCount);
  }
  {
    const ls = new LS();
    const cloud = makeMockCloud({ patched: true, sessionEmail: null });
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleEnterDirect(NEW_EMAIL, "");
    await tick(80);
    check("D5 EnterDirect, first-time user: رقم القيد prompt exactly once",
      ctx.__promptCount === 1 && regidScreenVisible(doc));
  }
  {
    const ls = new LS();
    seedSavedStudentDevice(ls);
    ls.setItem("trust_in_med_google_session_v1", JSON.stringify({ email: STUDENT_EMAIL, role: "Student", name: "أحمد محمد علي", at: "2026-12-10T21:00:00.000Z", generic: false }));
    const cloud = makeMockCloud({ patched: true, sessionEmail: STUDENT_EMAIL });
    cloud.findUser(STUDENT_EMAIL).linked_student_id = ""; // cloud link wiped
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleVerifyDirectLink(STUDENT_EMAIL, STUDENT_REG);
    await tick(80);
    check("D6 VerifyDirectLink, cloud link empty: code-only page, zero prompts",
      ctx.__codeOnlyRoutes >= 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc));
  }
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    ctx.timGoogleEnterGenericAfterGoogle(OWNER_EMAIL);
    check("D7a EnterGenericAfterGoogle, saved Rep: code-only page, zero prompts",
      ctx.__codeOnlyRoutes >= 1 && ctx.__promptCount === 0 && codeBoxVisible(doc) && !regidScreenVisible(doc));
    const ls2 = new LS();
    const s2 = buildSandbox(makeMockCloud({ patched: true }), ls2);
    s2.ctx.timGoogleEnterGenericAfterGoogle(NEW_EMAIL);
    check("D7b EnterGenericAfterGoogle, first-time user: رقم القيد prompt once",
      s2.ctx.__promptCount === 1 && regidScreenVisible(s2.doc));
  }
  {
    // Linked student WITH a personal code goes to the code box from
    // the pre-linked path too (pre-existing NEW-ACCOUNT rule).
    const ls = new LS();
    seedSavedStudentDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: STUDENT_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    await ctx.timGoogleEnterLinkedOrPrompt(STUDENT_EMAIL, STUDENT_REG, "أحمد محمد علي", "", { allowPrompt: true });
    check("D8 EnterLinkedOrPrompt, code-holding student: code box, zero prompts",
      ctx.__promptCount === 0 && !regidScreenVisible(doc) && ctx.timReturningSelectedEmail === STUDENT_EMAIL);
  }

  // §E — re-link error mapping, driven through the real DOM flow.
  section("§E Re-link dialog: the 21:39 double failure, honestly labelled");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: false, sessionEmail: OWNER_EMAIL }); // live server: forbidden
    const { ctx, doc } = buildSandbox(cloud, ls);
    // The roster lookup the regid form uses (stubbed to the mock roster).
    ctx.timGoogleFindStudentsByRegIdCloud = async (regId) => {
      const m = cloud.roster.filter(r => r.id === String(regId).trim());
      return { matches: m, cloudUsed: true, cloudChecked: true, totalStudents: 450, disabled: false };
    };
    ctx.timGooglePromptStudentId(OWNER_EMAIL, "محمد صادق محمد احمد منيف");
    check("E0 regid screen opens when deliberately prompted", regidScreenVisible(doc));
    doc.getElementById("tim-google-regid").value = OWNER_REG;
    fire(doc.getElementById("tim-google-regid-form"), "submit");
    await tick(120);
    const step = doc.getElementById("tim-google-regid-code-step");
    check("E1 code-protected reg_id opens the re-link code step (not a refusal)",
      step && !step.classList.contains("hidden"),
      "pending=" + JSON.stringify(ctx.timGooglePendingRelink));
    doc.getElementById("tim-google-regid-code").value = OWNER_CODE;
    fire(doc.getElementById("tim-google-regid-code-submit"), "click");
    await tick(120);
    const errEl = doc.getElementById("tim-google-regid-code-err");
    check("E2 forbidden is labelled as a SERVER refusal, never as an internet error",
      errEl && !errEl.classList.contains("hidden") &&
      errEl.textContent.indexOf("الخادم") !== -1 &&
      errEl.textContent.indexOf("الإنترنت") === -1, errEl && errEl.textContent);
    check("E3 the RPC really answered forbidden (the server, not the network)",
      cloud.rpcCalls.includes("tim_google_link_by_code") &&
      cloud.findUser(OWNER_EMAIL).linked_student_id === "");
  }

  // §F — reload persistence: the standing rule (21:41 +03).
  section("§F Reload persistence (standing rule: never type the code twice)");
  {
    // First establish the Rep session by code (C2 flow), then reload.
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const s1 = buildSandbox(cloud, ls);
    const res = await s1.ctx.timSecondEntryVerify(OWNER_EMAIL, OWNER_CODE);
    check("F0 setup: code-only Rep entry succeeds", res && res.ok === true && res.role === "Representative");
    s1.ctx.timReturningSelectedEmail = OWNER_EMAIL;
    s1.doc.getElementById("tim-second-entry-code").value = OWNER_CODE;
    const sub = await s1.ctx.timUnifiedEntrySubmit();
    check("F0b setup: submitted as Representative", sub && sub.ok === true && s1.ctx.ui.role === "Representative");
    // RELOAD: fresh page context, SAME device storage, GoTrue alive.
    const s2 = buildSandbox(cloud, ls);
    await s2.ctx.timGoogleApplyRole(OWNER_EMAIL, "محمد صادق محمد احمد منيف", { allowPrompt: false });
    check("F1 reload restores the Representative session with NO code asked",
      s2.ctx.__enteredRoles.includes("Representative") && s2.ctx.ui.role === "Representative" &&
      s2.ctx.__promptCount === 0 && s2.ctx.__codeOnlyRoutes === 0 && !regidScreenVisible(s2.doc),
      "entered=" + JSON.stringify(s2.ctx.__enteredRoles));
    check("F1b reload: read-only Student banner stays hidden",
      s2.doc.getElementById("readonly-banner").classList.contains("hidden"));
    check("F1c reload: Library upload still permitted",
      s2.ctx.hasPerm("canUploadFiles") === true);
    // RELOAD with the cloud unreachable: nothing may show رقم القيد.
    const s3 = buildSandbox(makeMockCloud({ patched: true, sessionEmail: null }), ls);
    await s3.ctx.timGoogleApplyRole(OWNER_EMAIL, "محمد صادق محمد احمد منيف", { allowPrompt: false });
    check("F2 reload with the cloud dead: no رقم القيد prompt appears (code box is the fallback)",
      s3.ctx.__promptCount === 0 && !regidScreenVisible(s3.doc));
  }

  // §G — the exact live strings never appear in the saved-account path.
  section("§G Live strings: never shown in the saved-account path");
  {
    const ls = new LS();
    seedSavedRepDevice(ls);
    const cloud = makeMockCloud({ patched: true, sessionEmail: OWNER_EMAIL });
    const { ctx, doc } = buildSandbox(cloud, ls);
    ctx.timReturningSelectedEmail = OWNER_EMAIL;
    doc.getElementById("tim-second-entry-code").value = OWNER_CODE;
    await ctx.timUnifiedEntrySubmit();
    await ctx.timGoogleApplyRole(OWNER_EMAIL, "محمد صادق محمد احمد منيف", { allowPrompt: true });
    const stepHidden = doc.getElementById("tim-google-regid-code-step").classList.contains("hidden");
    check("G1 saved-account path: regid screen + relink code step never visible",
      !regidScreenVisible(doc) && stepHidden);
    check("G2 the three live strings belong only to the (unshown) first-time screen",
      html.includes("رقم القيد الخاص بك") && html.includes("هذا الرقم له رمز شخصي") &&
      html.includes("تأكيد الرمز وإعادة الربط") && !regidScreenVisible(doc));
  }

  console.log("\nFix 14: " + pass + " passed, " + fail + " failed.");
  if (failures.length) console.log("Failures:\n- " + failures.join("\n- "));
  process.exit(fail ? 1 : 0);
})().catch(e => { console.error("HARNESS ERROR:", e && e.stack ? e.stack : e); process.exit(2); });
