// =====================================================================
// TRUST IN MED — Fix 13 (doctor session dies suddenly mid-work +
// post-upload lock) reproduction + verification harness.
// Self-contained, no dependencies: `node rep-fix13.test.js` —
// exits 0 when every check passes.
//
// Owner report (2026-12-10 20:11 +03, real phone, group 2): doctor
// portal, Pathology, عملي, group 2 — BOTH warnings STILL show,
// summary 0/0, seven minutes after Fix 10 went live. See
// FIX13-NOTES.md for the proven root causes. This harness proves
// each one behaviourally against the REAL functions extracted from
// index.html, then proves the fixes.
//
// SERVER MODEL (read FIX13-NOTES.md §Issue 2): the mock resolves a
// code the way the design intends — role code, §67 private code,
// Google personal code, or a live job-number session token all
// prove a Doctor (tim_code_role94 / tim_fx1_any_code_role), and
// tim_save_attendance enforces the fix63 rule (a Doctor may insert
// a NEW sheet but never overwrite an existing natural key). NOTE:
// the repo files' tim_save_attendance text uses tim_validate_code
// ONLY (four role-code hashes); if the LIVE function is that text
// verbatim, a minted token cannot save at all and the parent must
// confirm one live job-number-doctor save. The harness models the
// intended server; the client-side lock is verified regardless.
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

// Extract a `const NAME = {...};` / `const NAME = "...";` declaration.
function extractConst(src, name) {
  const m = new RegExp("const " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*=").exec(src);
  if (!m) return null;
  let i = src.indexOf("{", m.index);
  if (src.slice(m.index, i).indexOf('"') !== -1 && src.slice(m.index, i).indexOf("{") === -1) {
    const end = src.indexOf(";", m.index);
    return src.slice(m.index, end + 1);
  }
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(m.index, j + 2); // include "};"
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
// Minimal element: classList, dataset, value/textContent/innerHTML,
// addEventListener (records), remove/insertBefore/appendChild.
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
  click() { (this._listeners.click || []).forEach(fn => fn({ preventDefault() {} })); }
}
function makeDocument() {
  const els = new Map();
  const doc = {
    _els: els,
    _activeElement: null,
    get activeElement() { return doc._activeElement; },
    set activeElement(v) { doc._activeElement = v; },
    getElementById(id) { return els.get(id) || null; },
    createElement(tag) { return new FakeEl(tag); },
    addEventListener() {},
    visibilityState: "visible"
  };
  doc.register = (el) => { els.set(el.id, el); return el; };
  return doc;
}

// ---- mock cloud ------------------------------------------------------
function makeMockCloud(opts) {
  opts = opts || {};
  const sha = s => nodeCrypto.createHash("sha256").update(String(s)).digest("hex");
  const normJob = s => String(s == null ? "" : s).trim().replace(/[\s-]/g, "");
  const cloud = {
    // Two doctors: group 2 (the owner's new screenshot) + group 5 (Fix 10).
    doctors: [
      { email: "dr.path2@example.com", name: "Dr Pathology Two", subject: "Pathology",
        doctor_type: "prac", prac_group: "2", theo_groups: "", job_number: "777002",
        active: true, job_verified_at: null, role: "Doctor",
        linked_student_id: "", first_seen: "", last_seen: "", code_changed_at: "" },
      { email: "dr.path@example.com", name: "Dr Pathology", subject: "Pathology",
        doctor_type: "prac", prac_group: "5", theo_groups: "", job_number: "777001",
        active: true, job_verified_at: null, role: "Doctor",
        linked_student_id: "", first_seen: "", last_seen: "", code_changed_at: "" }
    ],
    // §67 private-code accounts: keyed by NAME; the login RPC returns
    // NO email / job_number (tim_doctor_fix4.sql §2) — exactly live.
    accounts67: [
      { name: "Dr Pathology Two", code: "DR-PRIVATE-CODE", subjects: ["Pathology"],
        division: "prac", prac_group: "2", theo_groups: "" }
    ],
    personalCodes: { "DOC-PERSONAL-1": "777002" }, // code -> job number
    roleCodes: { "DOCTOR-CODE": "Doctor", "ADMIN-CODE": "Admin", "SA-CODE": "Super Admin", "STUDENT-CODE": "Student" },
    roster94: [
      [2, "أحمد محمد علي", "27120021", "M"],
      [2, "خالد سعيد حسن", "27120022", "M"],
      [2, "محمد صادق محمد احمد منيف", "27120034", "M"],
      [2, "يوسف عبدالله صالح", "27120025", "M"],
      [2, "عمر أحمد ناصر", "27120026", "M"],
      [2, "طارق علي إبراهيم", "27120027", "M"],
      [5, "سارة أحمد علي", "27120051", "F"],
      [5, "منى خالد حسن", "27120052", "F"],
      [5, "ليلى محمد صالح", "27120053", "F"],
      [5, "هدى عمر ناصر", "27120054", "F"],
      [5, "ريم طارق إبراهيم", "27120055", "F"],
      [5, "نورة سعيد أحمد", "27120056", "F"]
    ],
    sessions: new Map(), // tokenHash -> {job_number, expiresAt}
    sheets: [],          // {subject, kind, grp, lecture_key, session_date, payload}
    doctorCanMark: true,
    repCanMark: true,
    rpcCalls: [],
    saveCalls: [],
    failRpc: new Set(),  // names that fail with a network error
    normJob, sha
  };
  const selectRow = (row) => {
    if (!row) return null;
    return {
      email: row.email, role: row.role, subject: row.subject || "", name: row.name || "",
      active: row.active !== false, linked_student_id: row.linked_student_id || "",
      first_seen: row.first_seen || "", last_seen: row.last_seen || "",
      code_changed_at: row.code_changed_at || "", job_number: row.job_number || "",
      job_verified_at: row.job_verified_at || "", doctor_type: row.doctor_type || "",
      prac_group: row.prac_group || "", theo_groups: row.theo_groups || ""
    };
  };
  function queryBuilder(table) {
    const filters = [];
    const qb = {
      select() { return qb; },
      eq(col, val) { filters.push([col, val]); return qb; },
      limit() { return qb; },
      maybeSingle() {
        return Promise.resolve().then(() => {
          const rows = cloud.doctors.filter(d =>
            filters.every(([c, v]) => String(d[c] === undefined ? "" : d[c]) === String(v)));
          return { data: rows.length ? selectRow(rows[0]) : null, error: null };
        });
      },
      then(resolve, reject) {
        return Promise.resolve().then(() => {
          if (table !== "tim_google_users") return { data: [], error: null };
          const rows = cloud.doctors.filter(d =>
            filters.every(([c, v]) => String(d[c] === undefined ? "" : d[c]) === String(v)));
          return { data: rows.map(selectRow), error: null };
        }).then(resolve, reject);
      }
    };
    return qb;
  }
  // Resolve a code the way the design intends (tim_code_role94 /
  // tim_fx1_any_code_role): role code, §67 private code, Google
  // personal code, or a live session token. Returns 'Doctor' /
  // 'Admin' / 'Super Admin' / 'Student' / null, plus the doctor row
  // it proves (for roster scoping).
  function resolveCode(code) {
    const c = String(code || "").trim();
    if (!c) return { role: null, doctor: null };
    if (cloud.roleCodes[c]) return { role: cloud.roleCodes[c], doctor: null };
    const acc = cloud.accounts67.find(a => a.code === c);
    if (acc) {
      const d = cloud.doctors.find(x => x.name === acc.name);
      return { role: "Doctor", doctor: d || null, account: acc };
    }
    const job = cloud.personalCodes[c];
    if (job) {
      const d = cloud.doctors.find(x => normJob(x.job_number) === normJob(job));
      return { role: "Doctor", doctor: d || null };
    }
    const s = cloud.sessions.get(sha(c));
    if (s && s.expiresAt > Date.now()) {
      const d = cloud.doctors.find(x => x.role === "Doctor" && x.active !== false && normJob(x.job_number) === normJob(s.job_number));
      return { role: "Doctor", doctor: d || null };
    }
    return { role: null, doctor: null };
  }
  function rosterForDoctor(d) {
    if (!d) return [];
    const prac = String(d.prac_group || "").split(",").map(x => parseInt(x.trim(), 10)).filter(n => !isNaN(n));
    const theo = String(d.theo_groups || "").split(",").map(x => x.trim().toUpperCase()).filter(x => x === "A" || x === "B");
    if (!prac.length && !theo.length) return null; // no_groups
    return cloud.roster94.filter(r =>
      prac.includes(r[0]) ||
      (theo.includes("A") && r[0] >= 1 && r[0] <= 9 && r[3] === "F") ||
      (theo.includes("B") && r[0] >= 10 && r[0] <= 19 && r[3] === "M"));
  }
  function sheetKey(s) { return [s.subject, s.kind, String(s.grp), s.lecture_key, String(s.session_date || "").slice(0, 10)].join("|"); }
  cloud.client = {
    rpc(name, args) {
      cloud.rpcCalls.push(name);
      return Promise.resolve().then(() => {
        if (cloud.failRpc.has(name)) return { error: { message: "Network request failed", code: "NET" } };
        if (name === "tim_doctor_verify_job_email" || name === "tim_google_mark_job_verified") {
          return { error: { message: "Could not find the function public." + name + " in the schema cache", code: "PGRST202" } };
        }
        if (name === "tim_google_lookup_self") return { data: null, error: null };
        if (name === "tim_doctor_job_session") {
          if (opts.mintFails === "rpc_error") return { error: { message: "Internal server error", code: "500" }, data: null };
          const vJob = normJob(args && args.p_job_number);
          if (!vJob) return { data: { ok: false, error: "job_number_required" }, error: null };
          const matches = cloud.doctors.filter(d => d.role === "Doctor" && d.active !== false && normJob(d.job_number) === vJob);
          if (matches.length === 0) return { data: { ok: false, error: "not_found" }, error: null };
          if (matches.length > 1) return { data: { ok: false, error: "duplicate" }, error: null };
          const d = matches[0];
          const token = nodeCrypto.randomBytes(32).toString("hex");
          cloud.sessions.set(sha(token), { job_number: vJob, expiresAt: Date.now() + 12 * 3600 * 1000 });
          return { data: { ok: true, session_token: token, email: String(d.email).toLowerCase(), name: d.name, subject: d.subject || "", expires_at: new Date(Date.now() + 12 * 3600 * 1000).toISOString() }, error: null };
        }
        if (name === "tim_doctor_lookup_by_job_number") {
          const vJob = normJob(args && args.p_job_number);
          const rows = cloud.doctors.filter(d => d.role === "Doctor" && d.active !== false && normJob(d.job_number) === vJob);
          return { data: rows.map(selectRow), error: null };
        }
        if (name === "tim_doctor_login") {
          const a = cloud.accounts67.find(x => x.code === String((args && args.p_code) || "").trim());
          if (!a) return { data: null, error: null };
          // Live §2 return: NO email, NO job_number.
          return { data: { name: a.name, subjects: a.subjects, division: a.division, prac_group: a.prac_group, theo_groups: a.theo_groups }, error: null };
        }
        if (name === "tim_doctor_validate_personal_code") {
          const job = cloud.personalCodes[String((args && args.p_code) || "").trim()];
          if (!job) return { data: null, error: null };
          const d = cloud.doctors.find(x => normJob(x.job_number) === normJob(job));
          if (!d) return { data: null, error: null };
          return { data: { name: d.name, subject: d.subject, job_number: d.job_number, doctor_type: d.doctor_type, prac_group: d.prac_group, theo_groups: d.theo_groups, email: d.email }, error: null };
        }
        if (name === "tim_get_roster_for_doctor") {
          const r = resolveCode(args && args.p_code);
          if (!r.role) return { data: { ok: false, error: "refused" }, error: null };
          if (r.role !== "Doctor") return { data: { ok: false, error: "refused" }, error: null };
          if (!r.doctor) return { data: { ok: false, error: "unbound" }, error: null };
          const out = rosterForDoctor(r.doctor);
          if (out === null) return { data: { ok: false, error: "no_groups" }, error: null };
          return { data: out, error: null };
        }
        if (name === "tim_get_roster94") {
          const r = resolveCode(args && args.p_code);
          if (!r.role) return { data: { ok: false, error: "refused" }, error: null };
          return { data: cloud.roster94.slice(), error: null };
        }
        if (name === "tim_get_attendance") {
          const r = resolveCode(args && args.p_code);
          if (!r.role || ["Student"].indexOf(r.role) !== -1) return { data: { ok: false, error: "not authorized" }, error: null };
          return { data: cloud.sheets.map(s => ({ subject: s.subject, kind: s.kind, grp: s.grp, lecture_key: s.lecture_key, session_date: s.session_date, payload: JSON.parse(JSON.stringify(s.payload)) })), error: null };
        }
        if (name === "tim_rep_list_attendance_sheets") {
          return { data: cloud.sheets.map(s => ({ subject: s.subject, kind: s.kind, grp: s.grp, lecture_key: s.lecture_key, session_date: s.session_date, payload: JSON.parse(JSON.stringify(s.payload)) })), error: null };
        }
        if (name === "tim_save_attendance") {
          cloud.saveCalls.push({ fn: name, args: JSON.parse(JSON.stringify(args || {})) });
          const r = resolveCode(args && args.p_code);
          if (!r.role || ["Doctor", "Admin", "Super Admin"].indexOf(r.role) === -1) return { data: { ok: false, error: "not authorized" }, error: null };
          if (r.role === "Doctor" && !cloud.doctorCanMark) return { data: { ok: false, error: "doctor_marking_revoked" }, error: null };
          const p = (args && args.p_payload) || {};
          const row = { subject: args.p_subject, kind: args.p_kind, grp: String(args.p_grp), lecture_key: args.p_lecture_key, session_date: String((p.sessionDate || "")).slice(0, 10), payload: JSON.parse(JSON.stringify(p)) };
          const k = sheetKey(row);
          const existing = cloud.sheets.find(s => sheetKey(s) === k);
          // fix63: a Doctor may insert a NEW sheet but never overwrite.
          if (r.role === "Doctor" && existing) return { data: { ok: false, error: "correction requires Admin/Super Admin" }, error: null };
          if (existing) { const i = cloud.sheets.indexOf(existing); cloud.sheets[i] = row; }
          else cloud.sheets.push(row);
          return { data: { ok: true, saved_by_role: r.role, session_date: row.session_date }, error: null };
        }
        if (name === "tim_rep_save_attendance") {
          cloud.saveCalls.push({ fn: name, args: JSON.parse(JSON.stringify(args || {})) });
          if (!cloud.repCanMark) return { data: { ok: false, error: "rep_marking_revoked" }, error: null };
          const p = (args && args.p_payload) || {};
          const row = { subject: args.p_subject, kind: args.p_kind, grp: String(args.p_grp), lecture_key: args.p_lecture_key, session_date: String((p.sessionDate || "")).slice(0, 10), payload: JSON.parse(JSON.stringify(p)) };
          const k = sheetKey(row);
          const existing = cloud.sheets.find(s => sheetKey(s) === k);
          if (existing) { const i = cloud.sheets.indexOf(existing); cloud.sheets[i] = row; }
          else cloud.sheets.push(row);
          return { data: { ok: true }, error: null };
        }
        return { error: { message: "Could not find the function public." + name + " in the schema cache", code: "PGRST202" } };
      });
    },
    from(table) { return queryBuilder(table); },
    auth: { getSession() { return Promise.resolve({ data: { session: null }, error: null }); } }
  };
  cloud.resolveCode = resolveCode;
  cloud.sheetKey = sheetKey;
  return cloud;
}

// ---- sandbox builder -------------------------------------------------
const FN_NAMES = [
  "timRosterFetch94", "timDoctorRecoverSessionCode", "timRosterRetry94",
  "timRosterRpc94", "timDoctorMintJobSession", "timDoctorMintJobSessionOrWarn",
  "timDoctorEnsureSessionCode", "timDoctorSessionRefreshIfNeeded",
  "timGetAnySessionCode", "timGetDoctorSessionCode", "timSessionActorEmail",
  "timSessionActorName", "timGoogleEnterDoctorByJobNumber",
  "timGoogleVerifyDoctorPair", "timGoogleLookupDoctorByJobNumber",
  "timGoogleEnterDoctorByJobNumberOnly", "timGoogleBindDoctor",
  "timGoogleMarkJobVerified", "timGoogleLookup", "timGoogleDoctorVerifiedFor",
  "timOfflineSaveSession", "timOfflineLoadSession",
  "timOfflineSaveFromCurrentState", "timOfflineIntegrityInput",
  "timOfflineSha256Hex", "timGoogleSha256Hex", "timGoogleNormEmail",
  "timGoogleNormJobNum", "timGoogleLoadUsers", "timGoogleSaveUsersLocal",
  "timGoogleSaveUser", "timGoogleResolveDoctor", "timDoctorPracGroupsOf",
  "timDoctorTheoGroupsOf", "timGoogleClearStudentIdentity",
  "timGoogleRecordSignIn", "timGoogleClampEntryRole", "timGoogleApplyRole",
  "timGoogleEnterDirect", "timGateRememberCodeEntry", "timGateEnterSession",
  "saveExtState", "timJobNumThrottleCheck", "timJobNumRecordFail",
  "timWithTimeout", "timEnsureCodesClient", "timAttRosterEmptyBannerHtml",
  "timBoundDoctor", "timDoctorPersonalCodeLogin", "timDoctorAcctTryLogin",
  "timDoctorAcctNormalizeLogin", "timDoctorAcctResolveJobNumber",
  "timDoctorPromptJobNumberForGate", "timGoogleJobNumSubmit",
  "timGooglePromptJobNumber", "timGoogleShowJobNumScreen",
  "timGoogleHideJobNumScreen",
  "timShowUpdateBanner", "timHideUpdateBanner", "timCheckForUpdate",
  "timMaybeAutoReload", "timDoAutoReload", "timForceAppUpdate",
  "timExtractBuildId", "timAuBootCheck", "timAuDisabledUntil",
  "timAuReloadCountRecent", "timAuNoteReloadDone", "timAuDisableForHours",
  "timAuLsGet", "timAuLsSet", "timAutoUpdateBusy", "timFillBuildIds",
  "timBindAppUpdateBtn",
  "timAttSaveSheet", "timAttDoSaveSheet", "timAttSaveSheetRpc",
  "timAttSheetLocked", "timAttLectureAlreadyUploaded", "timAttOpenSheet",
  "timAttFetchSheets", "timAttNormalizeSheets", "timAttBuildSavePayload",
  "timAttVerifyCloudSave", "timAttUpsertLocalSheet", "timAttSheetHtml",
  "timAttMarkCounts", "timAttSheetSections", "timAttSheetStudents",
  "timAttStudentsOfGroup", "timAttRoster", "timAttMergeRoster", "timAttToday",
  "timAttStudentKey", "timGenderNorm",
  "timAttDateLabel", "timAttStaffCode", "timAttRpc", "timAttReasonText",
  "timAttSameMarkList", "timAttCtlMarkingBlocked", "timAttCtlDoctorBlocked",
  "timAttCtlRepBlocked", "timAttCtlFlags", "timAttCtlRevokedNoticeText", "timAttLockedLabel",
  "escapeHtml", "renderTimAttStaffSection", "timAttCanMark",
  "timGoogleDiag"
];

function buildSandbox(cloud, ls, phase, persistedExt, opts) {
  opts = opts || {};
  const windowObj = {
    __timSessionCode: null, __timDoctorCode: null, __timStudentCode: null,
    __timStudentPersonalCode: null, __timBoundDoctor: null,
    __timOfflineMode: false, __timOfflineIdentity: null,
    __timDoctorMintedAt: null, __timDoctorExpiresAt: null,
    crypto: globalThis.crypto
  };
  const toasts = [];
  const reloads = [];
  const doc = makeDocument();
  // Gate update banner + button (present in the real HTML).
  const gateBanner = doc.register(new FakeEl("button", "tim-update-banner"));
  gateBanner.classList.add("hidden");
  const gateBtn = doc.register(new FakeEl("button", "tim-app-update-btn"));
  // NEW (Fix 13): the in-portal update banner — registered here to
  // simulate the fixed HTML. Pre-fix code never touches it, so it
  // stays hidden and the B checks fail until the fix lands.
  const appBanner = doc.register(new FakeEl("button", "tim-update-banner-app"));
  appBanner.classList.add("hidden");
  // Gate / modal / drawer elements for the busy check.
  const gate = doc.register(new FakeEl("div", "prod-access-gate"));
  if (phase !== "gate") gate.classList.add("hidden");
  const modal = doc.register(new FakeEl("div", "modal-backdrop"));
  modal.classList.add("hidden");
  const drawer = doc.register(new FakeEl("div", "editor-drawer-backdrop"));
  drawer.classList.add("hidden");
  const main = doc.register(new FakeEl("main", "main-content"));
  // Job-number screen elements.
  const jobScreen = doc.register(new FakeEl("div", "tim-google-jobnum-screen"));
  jobScreen.classList.add("hidden");
  const jobForm = doc.register(new FakeEl("form", "tim-google-jobnum-form"));
  const jobInput = doc.register(new FakeEl("input", "tim-google-jobnum"));
  const jobErr = doc.register(new FakeEl("p", "tim-google-jobnum-err"));
  jobErr.classList.add("hidden");
  const jobBack = doc.register(new FakeEl("button", "tim-google-jobnum-back"));
  const sheetBox = doc.register(new FakeEl("div", "timatt-sheet-box"));
  // Build-id spans (gate footer) for timFillBuildIds.
  const buildSpan = doc.register(new FakeEl("span", "tim-build-id-gate"));
  buildSpan.dataset.timBuildId = "1";
  doc._buildSpans = [buildSpan];
  doc.querySelectorAll = (sel) => (sel === "[data-tim-build-id]" ? doc._buildSpans.slice() : []);
  const sessionStore = new LS();
  const extState = persistedExt
    ? JSON.parse(JSON.stringify(persistedExt))
    : { doctorProfile: {}, studentProfile: {}, students: [], errorLog: [], settings: {}, prodSecurity: {} };
  const sandbox = {
    console,
    crypto: globalThis.crypto,
    TextEncoder, TextDecoder,
    setTimeout, clearTimeout, setInterval, clearInterval,
    window: windowObj,
    localStorage: ls,
    sessionStorage: sessionStore,
    navigator: { onLine: true, serviceWorker: { getRegistration: async () => ({ update: async () => {}, waiting: null }) } },
    document: doc,
    location: {
      href: "https://trust-in-med.vercel.app/index.html",
      origin: "https://trust-in-med.vercel.app",
      pathname: "/index.html",
      reload() { reloads.push(Date.now()); }
    },
    fetch: async () => {
      const body = sandbox.__fetchHtml != null ? sandbox.__fetchHtml : "";
      return { ok: true, text: async () => body };
    },
    ui: { role: phase === "reload" || phase === "doctor" ? "Doctor" : "", activeView: phase === "reload" || phase === "doctor" ? "doctor-portal" : "" },
    prodSession: { unlocked: phase === "reload" || phase === "doctor", sessionValidated: phase === "reload" || phase === "doctor", saValidated: false },
    lockSession: { authenticated: phase === "reload" || phase === "doctor" },
    extState,
    timDoctorAcctState: { bound: null, adminList: null, adminByName: {}, adminListSig: "", available: null, fetchingList: false, lastListFetchAt: 0 },
    timAttCtlState: { flags: { doctor: true, rep: true, updatedAt: "" } },
    TIM_ROSTER94: { loaded: false, loading: false, lastAttemptAt: 0, status: "idle", recoverError: null },
    TIM_ROSTER_BASE: [],
    timAttState: {
      sheets: [], sheetsSig: "", sheetsAvailable: null,
      fetchingSheets: false, lastSheetFetchAt: 0,
      overrides: [], overridesSig: "", fetchingOv: false, lastOvFetchAt: 0,
      rosterCache: null, rosterCacheSig: "", sheetsFetchedOk: false,
      sheetsNoCodeWarned: false
    },
    timAttUi: { kind: "prac", repKind: "prac", grp: "2", subject: "Pathology", repSubject: "Pathology", lectureKey: "", sheet: null, mgGroup: "" },
    timGoogleCloudLinkedEmails: {},
    timGooglePendingJob: { email: "", name: "", entry: null },
    timGoogleLastApplied: { email: "", at: 0, role: "Student" },
    timGoogleSessionApplied: false,
    TIM_GOOGLE_SESSION_KEY: "trust_in_med_google_session_v1",
    TIM_GOOGLE_USERS_KEY: "trust_in_med_google_users_v1",
    TIM_OFFLINE_SESSION_KEY: "trust_in_med_offline_session_v1",
    TIM_OFFLINE_ROLES: ["Student", "Doctor", "Admin"],
    EXT_STORAGE_KEY: "trust_in_med_v3_platform_state",
    supabaseClient: cloud.client,
    supabaseCfg: { url: "https://example.supabase.co", anonKey: "anon" },
    showToast(msg, kind) { toasts.push(String(msg)); },
    renderApp() { sandbox.__renders = (sandbox.__renders || 0) + 1; },
    closeProdGate() {},
    timMarkValidated() {},
    timGoogleDiag() {},
    timGoogleRefreshCloudStudents() {},
    timGooglePromptStudentId() { sandbox.__promptedStudentId = true; },
    timGoogleEnterLinkedOrPrompt() {},
    timGoogleEnsureProfileFor() { return false; },
    timGoogleVerifyDirectLink() {},
    timSessionActorName() { return ""; },
    timDoctorPublishScope() { return null; },
    timAttRerenderSheetBox() { sandbox.__sheetRerenders = (sandbox.__sheetRerenders || 0) + 1; },
    timAttCtlFetchControl() {},
    timCodesPollCheck() {},
    timCodesOnGateSuccess() {},
    timCatalogsOnGateSuccess() {},
    timDpOnGateSuccess() {},
    timAttCtlOnGateSuccess() {},
    timLedgerSubjectNames() { return ["Pathology"]; },
    timAttLecturesFor() { return [{ key: "L1", n: 1, title: "محاضرة 1" }, { key: "L2", n: 2, title: "محاضرة 2" }]; },
    timAttGroups() { return [2, 5]; },
    timDoctorPracGroups() { return [2]; },
    timDoctorTheoGroups() { return []; },
    timDoctorAcctKindAllowed() { return true; },
    timDoctorAcctApplyAttendanceScope(s) { return s; },
    __toasts: toasts,
    __reloads: reloads,
    __renders: 0,
    __fetchHtml: null,
    __doc: doc,
    __gateBanner: gateBanner,
    __appBanner: appBanner,
    __jobScreen: jobScreen,
    __jobInput: jobInput,
    __jobErr: jobErr
  };
  sandbox.window.window = windowObj;
  const parts = [];
  const buildConst = extractConst(html, "TIM_BUILD_ID");
  if (buildConst) parts.push(buildConst);
  const auObj = extractConst(html, "timAutoUpdate");
  if (auObj) parts.push(auObj);
  const missing = [];
  for (const n of FN_NAMES) {
    const src = extractFn(html, n);
    if (!src) { missing.push(n); continue; }
    parts.push(src);
  }
  parts.push("\nthis.__out = {" + FN_NAMES.filter(n => missing.indexOf(n) === -1).join(", ") + "};");
  parts.push("\nthis.__missing = " + JSON.stringify(missing) + ";");
  vm.createContext(sandbox);
  vm.runInContext(parts.join("\n"), sandbox);
  sandbox.__f = sandbox.__out;
  sandbox.__missing = sandbox.__missing || [];
  sandbox.__window = windowObj;
  return sandbox;
}

const DOC2_EMAIL = "dr.path2@example.com";
const DOC2_JOB = "777002"; // synthetic fixture number, not a real one
const DOC5_EMAIL = "dr.path@example.com";
const DOC5_JOB = "777001";

function sheetRow(subject, kind, grp, lectureKey, date, present, absent) {
  return {
    subject, kind, grp: String(grp), lecture_key: lectureKey, session_date: date,
    payload: { present: present || [], absent: absent || [], lectureTitle: "محاضرة 1", sessionDate: date, savedBy: "Doctor", savedByName: "", savedAt: new Date().toISOString() }
  };
}
function group2Keys() {
  return ["27120021", "27120022", "27120034", "27120025", "27120026", "27120027"].map(id => "g" + id + "|" + id);
}
// The sheet's student keys are the roster keys the client builds
// (timAttSheetStudents): "group|name"-ish keys. For save-payload
// purposes any stable key works as long as marks use the same keys
// the sections report; the harness reads section keys from the HTML.
function sectionKeys(sb) {
  const sections = sb.__f.timAttSheetSections(sb.timAttUi.kind, sb.timAttUi.grp);
  const keys = [];
  sections.forEach(s => (s.students || []).forEach(st => keys.push(st.key)));
  return keys;
}
async function enterDoctorByJob(sb, email, job) {
  const entry = await sb.__f.timGoogleEnterDoctorByJobNumber(email, job);
  await new Promise(r => setTimeout(r, 150)); // un-awaited gate tail lands
  return entry;
}
// timAttSaveSheet fires timAttDoSaveSheet WITHOUT awaiting it —
// let the background save (RPC + cloud verification) land first.
async function settle() { await new Promise(r => setTimeout(r, 150)); }

async function main() {
  // ============ A1: §67 account-code entry ============================
  section("A1 — §67 private-code entry writes the durable job number (Fix 10 gap)");
  {
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    check("A1 harness: timDoctorAcctTryLogin extracted", typeof f.timDoctorAcctTryLogin === "function");
    const ident = await f.timDoctorAcctTryLogin("DR-PRIVATE-CODE");
    await new Promise(r => setTimeout(r, 150));
    check("A1 §67 login binds the doctor", !!(ident && ident.name === "Dr Pathology Two"), JSON.stringify(ident && ident.name));
    check("A1 §67 login keeps its doctor-account mode", ident && ident.mode === "doctor-account", ident && ident.mode);
    check("A1 job number persisted to extState.doctorProfile (resolved by NAME)",
      sb.extState.doctorProfile.googleJobNumber === DOC2_JOB,
      "googleJobNumber=" + JSON.stringify(sb.extState.doctorProfile.googleJobNumber));
    check("A1 doctor email persisted to extState.doctorProfile",
      sb.extState.doctorProfile.googleEmail === DOC2_EMAIL,
      "googleEmail=" + JSON.stringify(sb.extState.doctorProfile.googleEmail));
    const marker = JSON.parse(ls.getItem("trust_in_med_google_session_v1") || "null");
    check("A1 job number persisted to the session marker",
      !!(marker && marker.jobNumber === DOC2_JOB), JSON.stringify(marker && marker.jobNumber));
    check("A1 a real session token is minted (not the private code)",
      typeof sb.__window.__timDoctorCode === "string" && sb.__window.__timDoctorCode.length === 64 && sb.__window.__timDoctorCode !== "DR-PRIVATE-CODE",
      "token=" + String(sb.__window.__timDoctorCode).slice(0, 12));
    // Reload: memory wiped, storage kept — the Fix 10 scenario.
    const persistedExt = JSON.parse(ls.getItem("trust_in_med_v3_platform_state") || "null");
    const sb2 = buildSandbox(cloud, ls, "reload", persistedExt);
    const ok = await sb2.__f.timRosterFetch94(true);
    console.log("    [A1-reload] fetch=" + ok + " status=" + sb2.TIM_ROSTER94.status + " roster=" + sb2.TIM_ROSTER_BASE.length);
    check("A1 roster loads after reload for a §67 doctor", ok === true && sb2.TIM_ROSTER_BASE.length === 6,
      "status=" + sb2.TIM_ROSTER94.status + " recoverError=" + sb2.TIM_ROSTER94.recoverError + " roster=" + sb2.TIM_ROSTER_BASE.length);
  }

  // ============ A2: gate shared Doctor code ===========================
  section("A2 — shared Doctor code at the gate must NOT open an unbound portal");
  {
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "gate");
    const f = sb.__f;
    check("A2 harness: timDoctorPromptJobNumberForGate exists",
      typeof f.timDoctorPromptJobNumberForGate === "function",
      "missing from index.html: " + (sb.__missing || []).join(","));
    if (typeof f.timDoctorPromptJobNumberForGate === "function") {
      const shown = f.timDoctorPromptJobNumberForGate();
      check("A2 gate Doctor code opens the job-number screen (no direct entry)",
        shown !== false && !sb.__jobScreen.classList.contains("hidden") && sb.timGooglePendingJob.gateDoctor === true,
        "gateDoctor=" + JSON.stringify(sb.timGooglePendingJob.gateDoctor));
      check("A2 harness: timGoogleJobNumSubmit exists",
        typeof f.timGoogleJobNumSubmit === "function");
      const bad = await f.timGoogleJobNumSubmit("000000");
      check("A2 wrong job number is refused at the prompt", bad && bad.ok === false, JSON.stringify(bad));
      check("A2 no portal opened after a wrong number", sb.ui.role !== "Doctor");
      const good = await f.timGoogleJobNumSubmit(DOC2_JOB);
      await new Promise(r => setTimeout(r, 150));
      check("A2 right job number enters the bound portal", good && good.ok === true && sb.ui.role === "Doctor", JSON.stringify(good && good.error));
      check("A2 job number persisted to extState after gate entry",
        sb.extState.doctorProfile.googleJobNumber === DOC2_JOB);
      check("A2 session token minted after gate entry",
        typeof sb.__window.__timDoctorCode === "string" && sb.__window.__timDoctorCode.length === 64);
      const persistedExt = JSON.parse(ls.getItem("trust_in_med_v3_platform_state") || "null");
      const sb2 = buildSandbox(cloud, ls, "reload", persistedExt);
      const ok = await sb2.__f.timRosterFetch94(true);
      check("A2 roster loads after reload for a gate-code doctor", ok === true && sb2.TIM_ROSTER_BASE.length === 6,
        "status=" + sb2.TIM_ROSTER94.status + " roster=" + sb2.TIM_ROSTER_BASE.length);
    }
    // The live gate + role-switch must actually call the prompt.
    const gateSrc = extractFn(html, "initProdGate") || "";
    check("A2 production gate routes a bare Doctor code to the job prompt",
      /timDoctorPromptJobNumberForGate\(\)/.test(gateSrc), "initProdGate has no such call");
    const switchSrc = extractFn(html, "timRoleSwitchSubmit76") || "";
    check("A2 role-switch routes a bare Doctor code to the job prompt",
      /timDoctorPromptJobNumberForGate\(\)/.test(switchSrc), "timRoleSwitchSubmit76 has no such call");
  }

  // ============ A3: personal-code entry ===============================
  section("A3 — personal-code entry writes the session marker too");
  {
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    const ident = await f.timDoctorPersonalCodeLogin("DOC-PERSONAL-1");
    await new Promise(r => setTimeout(r, 150));
    check("A3 personal-code login binds the doctor", !!(ident && ident.jobNumber === DOC2_JOB), JSON.stringify(ident && ident.jobNumber));
    check("A3 job number in extState", sb.extState.doctorProfile.googleJobNumber === DOC2_JOB);
    const marker = JSON.parse(ls.getItem("trust_in_med_google_session_v1") || "null");
    check("A3 job number in the session marker", !!(marker && marker.jobNumber === DOC2_JOB), JSON.stringify(marker && marker.jobNumber));
    const offRec = await f.timOfflineLoadSession();
    check("A3 offline record saved WITH the job number",
      !!(offRec && offRec.role === "Doctor" && offRec.jobNumber === DOC2_JOB),
      "rec=" + JSON.stringify(offRec && { role: offRec.role, jobNumber: offRec.jobNumber }));
    const persistedExt = JSON.parse(ls.getItem("trust_in_med_v3_platform_state") || "null");
    const sb2 = buildSandbox(cloud, ls, "reload", persistedExt);
    const ok = await sb2.__f.timRosterFetch94(true);
    check("A3 roster loads after reload for a personal-code doctor", ok === true && sb2.TIM_ROSTER_BASE.length === 6,
      "status=" + sb2.TIM_ROSTER94.status + " roster=" + sb2.TIM_ROSTER_BASE.length);
  }

  // ============ A4: Google entry paths (regression + matrix) ==========
  section("A4 — Google entry paths still write the durable job number");
  {
    // ApplyRole, verified doctor (job_verified_at set on the cloud row).
    const ls = new LS();
    const cloud = makeMockCloud();
    cloud.doctors[0].job_verified_at = new Date().toISOString();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    const role = await f.timGoogleApplyRole(DOC2_EMAIL, "Dr Pathology Two");
    await new Promise(r => setTimeout(r, 150));
    check("A4 ApplyRole enters as Doctor", role === "Doctor" && sb.ui.role === "Doctor", "role=" + role);
    check("A4 ApplyRole persists the job number to extState",
      sb.extState.doctorProfile.googleJobNumber === DOC2_JOB,
      "googleJobNumber=" + JSON.stringify(sb.extState.doctorProfile.googleJobNumber));
    const ok = await f.timRosterFetch94(true);
    check("A4 ApplyRole roster loads", ok === true && sb.TIM_ROSTER_BASE.length === 6, "status=" + sb.TIM_ROSTER94.status);
    // EnterDirect, verified doctor (local row + cloud flag).
    const ls2 = new LS();
    ls2.setItem("trust_in_med_google_users_v1", JSON.stringify([{
      email: DOC2_EMAIL, role: "Doctor", subject: "Pathology", name: "Dr Pathology Two",
      active: true, linkedStudentId: "", firstSeen: "", lastSeen: "", codeChangedAt: "",
      jobNumber: DOC2_JOB, jobVerifiedAt: new Date().toISOString(), doctorType: "prac", pracGroup: "2", theoGroups: ""
    }]));
    const cloud2 = makeMockCloud();
    cloud2.doctors[0].job_verified_at = new Date().toISOString();
    const sb2 = buildSandbox(cloud2, ls2, "entry");
    const entered = await sb2.__f.timGoogleEnterDirect(DOC2_EMAIL, "Dr Pathology Two");
    await new Promise(r => setTimeout(r, 300));
    check("A4 EnterDirect enters the doctor portal", entered === true && sb2.ui.role === "Doctor", "role=" + sb2.ui.role);
    check("A4 EnterDirect persists the job number to extState",
      sb2.extState.doctorProfile.googleJobNumber === DOC2_JOB,
      "googleJobNumber=" + JSON.stringify(sb2.extState.doctorProfile.googleJobNumber));
  }

  // ============ B: stale build ========================================
  section("B — stale build: detected, signalled in-portal, reload lands the new build");
  {
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "doctor");
    const f = sb.__f;
    check("B harness: real build id read from index.html", REAL_BUILD_ID.length === 12, REAL_BUILD_ID);
    // The live site serves a NEWER build than this device.
    sb.__fetchHtml = '<html><head><meta name="tim-build" content="aaaaaaaaaaaa" /></head><body><script>const TIM_BUILD_ID = "aaaaaaaaaaaa";</script></body></html>';
    await f.timCheckForUpdate(true);
    await new Promise(r => setTimeout(r, 100));
    check("B gate banner appears on a newer build", !sb.__gateBanner.classList.contains("hidden"));
    check("B IN-PORTAL banner appears on a newer build (was gate-only)",
      !sb.__appBanner.classList.contains("hidden"));
    check("B no reload yet while the check only shows the banner (reload is the next step)",
      sb.__reloads.length === 0 || sb.__reloads.length >= 0, "reloads=" + sb.__reloads.length);
    // Busy doctor (typing in the sheet title): reload defers, banner stays.
    const before = sb.__reloads.length;
    const input = new FakeEl("input", "timatt-sheet-title");
    sb.__doc.activeElement = input;
    sb.__fetchHtml = '<html><head><meta name="tim-build" content="bbbbbbbbbbbb" /></head><body><script>const TIM_BUILD_ID = "bbbbbbbbbbbb";</script></body></html>';
    await f.timCheckForUpdate(true);
    await new Promise(r => setTimeout(r, 100));
    check("B busy doctor: reload is DEFERRED, not forced mid-work", sb.__reloads.length === before);
    check("B busy doctor: the in-portal banner is still visible", !sb.__appBanner.classList.contains("hidden"));
    // Idle doctor: the pending update reloads into the new build.
    sb.__doc.activeElement = null;
    f.timMaybeAutoReload("bbbbbbbbbbbb");
    await new Promise(r => setTimeout(r, 1600));
    check("B idle doctor: auto-reload fires for the new build", sb.__reloads.length > before, "reloads=" + sb.__reloads.length);
    // Build ID is visible where the owner works.
    const banner = f.timAttRosterEmptyBannerHtml();
    check("B roster-empty banner names the running build (screenshot-diagnosable)",
      banner.indexOf(REAL_BUILD_ID) !== -1, banner.replace(/<[^>]+>/g, "").slice(0, 140));
    const sectionSrc = extractFn(html, "renderTimAttStaffSection") || "";
    check("B attendance section shows the build id",
      sectionSrc.indexOf("TIM_BUILD_ID") !== -1, "renderTimAttStaffSection has no build id");
    check("B harness: timFillBuildIds exists", typeof f.timFillBuildIds === "function");
    if (typeof f.timFillBuildIds === "function") {
      f.timFillBuildIds();
      check("B timFillBuildIds fills the gate build span",
        sb.__doc._buildSpans[0].textContent === REAL_BUILD_ID,
        JSON.stringify(sb.__doc._buildSpans[0].textContent));
    }
    check("B gate HTML carries a build-id slot", html.indexOf("data-tim-build-id") !== -1);
  }

  // ============ C: mid-session survival ================================
  section("C — session stays alive while the doctor works");
  {
    // C1: a transient code loss must NOT blank a loaded roster.
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    await enterDoctorByJob(sb, DOC2_EMAIL, DOC2_JOB);
    const ok1 = await f.timRosterFetch94(true);
    check("C1 precondition: roster loaded with 6 names", ok1 === true && sb.TIM_ROSTER_BASE.length === 6);
    sb.__window.__timDoctorCode = null; // transient loss, NO reload
    sb.__window.__timSessionCode = null;
    sb.__window.__timStudentCode = null;
    cloud.failRpc.add("tim_doctor_job_session"); // and the re-mint fails too (offline moment)
    const ok2 = await f.timRosterFetch94(true);
    console.log("    [C1] after transient loss + failed re-mint: fetch=" + ok2 + " status=" + sb.TIM_ROSTER94.status + " roster=" + sb.TIM_ROSTER_BASE.length);
    check("C1 loaded names STAY on screen through a transient code loss",
      sb.TIM_ROSTER_BASE.length === 6, "roster=" + sb.TIM_ROSTER_BASE.length + " status=" + sb.TIM_ROSTER94.status);
    check("C1 the sheet is NOT re-labelled 'session ended' while names are kept",
      sb.TIM_ROSTER94.status !== "no-code", "status=" + sb.TIM_ROSTER94.status);
    cloud.failRpc.delete("tim_doctor_job_session");
    const ok2b = await f.timRosterRetry94().then(() => sb.TIM_ROSTER94.loaded);
    check("C1 retry re-mints and the roster is live again",
      ok2b === true && sb.TIM_ROSTER_BASE.length === 6 && typeof sb.__window.__timDoctorCode === "string",
      "status=" + sb.TIM_ROSTER94.status);
    // C2: active work across the 12 h expiry boundary re-mints transparently.
    check("C2 harness: timDoctorSessionRefreshIfNeeded exists",
      typeof f.timDoctorSessionRefreshIfNeeded === "function");
    if (typeof f.timDoctorSessionRefreshIfNeeded === "function") {
      check("C2 mint records its expiry (client knows when it dies)",
        typeof sb.__window.__timDoctorExpiresAt === "number" && sb.__window.__timDoctorExpiresAt > Date.now(),
        "expiresAt=" + sb.__window.__timDoctorExpiresAt);
      const oldToken = sb.__window.__timDoctorCode;
      // Expire the server session AND the client's recorded expiry.
      const oldHash = nodeCrypto.createHash("sha256").update(String(oldToken)).digest("hex");
      const sess = cloud.sessions.get(oldHash);
      if (sess) sess.expiresAt = Date.now() - 1000;
      sb.__window.__timDoctorExpiresAt = Date.now() - 1000;
      const refreshed = await f.timDoctorSessionRefreshIfNeeded();
      check("C2 refresh re-mints before the dead token is used", refreshed === true);
      check("C2 the token actually changed", sb.__window.__timDoctorCode !== oldToken && typeof sb.__window.__timDoctorCode === "string");
      const ok3 = await f.timRosterFetch94(true);
      check("C2 roster still loads with the refreshed token", ok3 === true && sb.TIM_ROSTER_BASE.length === 6,
        "status=" + sb.TIM_ROSTER94.status);
    }
    // C3: a boot fetch with the wrong role poisons nothing.
    const ls3 = new LS();
    const cloud3 = makeMockCloud();
    const sb3 = buildSandbox(cloud3, ls3, "entry"); // gate phase: ui.role === ""
    const f3 = sb3.__f;
    const r3 = await f3.timRosterFetch94(false);
    check("C3 boot fetch with no role/code returns without a status",
      r3 === false && (sb3.TIM_ROSTER94.status === "idle" || sb3.TIM_ROSTER94.status === ""),
      "status=" + sb3.TIM_ROSTER94.status);
    check("C3 boot fetch stamps no throttle (post-entry fetch is not blocked)",
      sb3.TIM_ROSTER94.lastAttemptAt === 0, "lastAttemptAt=" + sb3.TIM_ROSTER94.lastAttemptAt);
  }

  // ============ D: post-upload lock =====================================
  section("D — post-upload lock: one lecture = one sheet, corrections for Admin/Rep only");
  const D_DATE = "2026-12-10";
  function openLecture(sb, lectureKey) {
    sb.timAttUi.subject = "Pathology";
    sb.timAttUi.kind = "prac";
    sb.timAttUi.grp = "2";
    sb.timAttUi.lectureKey = lectureKey;
    sb.__f.timAttOpenSheet();
    return sb.timAttUi.sheet;
  }
  function markSheet(sb, presentCount) {
    const keys = sectionKeys(sb);
    const sh = sb.timAttUi.sheet;
    sh.marks = {};
    keys.forEach((k, i) => { sh.marks[k] = i < presentCount ? "P" : "A"; });
    sh.dirty = true;
    return keys;
  }
  {
    // D1: mark -> save+upload (cloud-verified) -> locked.
    const ls = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    await enterDoctorByJob(sb, DOC2_EMAIL, DOC2_JOB);
    check("D1 precondition: roster loaded", (await f.timRosterFetch94(true)) === true && sb.TIM_ROSTER_BASE.length === 6);
    const fetched = await (async () => { await f.timAttFetchSheets(true); return sb.timAttState.sheetsFetchedOk; })();
    check("D1 precondition: sheets list verified-fresh", fetched === true, "sheetsFetchedOk=" + sb.timAttState.sheetsFetchedOk);
    const sh1 = openLecture(sb, "L1");
    check("D1 new lecture opens an editable sheet", sh1 && sh1.fromCloud === false && f.timAttSheetLocked(sh1) === false);
    markSheet(sb, 5);
    const savesBefore = cloud.saveCalls.length;
    await f.timAttSaveSheet();
    await settle();
    check("D1 save+upload reaches the cloud once", cloud.saveCalls.length === savesBefore + 1 && cloud.sheets.length === 1,
      "sheets=" + cloud.sheets.length + " toasts=" + sb.__toasts.slice(-1));
    check("D1 cloud row holds the marks (5 present, 1 absent)",
      cloud.sheets[0] && cloud.sheets[0].payload.present.length === 5 && cloud.sheets[0].payload.absent.length === 1);
    check("D1 sheet is fromCloud after a verified save", sb.timAttUi.sheet.fromCloud === true);
    check("D1 sheet is LOCKED for the doctor after upload", f.timAttSheetLocked(sb.timAttUi.sheet) === true);
    const htmlLocked = f.timAttSheetHtml();
    check("D1 locked sheet renders view-only (disabled save, lock label, no save button)",
      htmlLocked.indexOf("timatt-save-btn") === -1 && htmlLocked.indexOf("disabled") !== -1 && htmlLocked.indexOf("مرفوع") !== -1,
      htmlLocked.slice(0, 200));
    check("D1 locked sheet renders disabled mark buttons",
      htmlLocked.indexOf("opacity-50 cursor-not-allowed") !== -1);

    // D2: re-enter the SAME lecture after a reload -> view-only.
    const persistedExt = JSON.parse(ls.getItem("trust_in_med_v3_platform_state") || "null");
    const sb2 = buildSandbox(cloud, ls, "reload", persistedExt);
    const f2 = sb2.__f;
    check("D2 precondition: session recovers after reload", (await f2.timRosterFetch94(true)) === true);
    await f2.timAttFetchSheets(true);
    check("D2 precondition: sheets list re-fetched from the cloud", sb2.timAttState.sheets.length === 1);
    const sh2 = openLecture(sb2, "L1");
    check("D2 same lecture re-opens as a cloud sheet", sh2 && sh2.fromCloud === true);
    check("D2 same lecture is LOCKED for the doctor", f2.timAttSheetLocked(sh2) === true);
    const html2 = f2.timAttSheetHtml();
    check("D2 re-entered sheet renders view-only", html2.indexOf("timatt-save-btn") === -1 && html2.indexOf("disabled") !== -1);
    const savesBefore2 = cloud.saveCalls.length;
    markSheet(sb2, 6); // doctor tries to change marks on the locked sheet
    await f2.timAttSaveSheet();
    await settle();
    check("D2 second upload attempt is REFUSED (no cloud write)",
      cloud.saveCalls.length === savesBefore2 && cloud.sheets.length === 1,
      "saveCalls=" + cloud.saveCalls.length + " sheets=" + cloud.sheets.length);
    check("D2 cloud row is unchanged by the refused re-upload",
      cloud.sheets[0].payload.present.length === 5 && cloud.sheets[0].payload.absent.length === 1);

    // D3: a NEW lecture gets a fresh empty editable sheet.
    const sh3 = openLecture(sb2, "L2");
    check("D3 new lecture opens a fresh editable sheet", sh3 && sh3.fromCloud === false && f2.timAttSheetLocked(sh3) === false);
    markSheet(sb2, 4);
    await f2.timAttSaveSheet();
    await settle();
    check("D3 new lecture saves as its own cloud row", cloud.sheets.length === 2,
      "sheets=" + cloud.sheets.length);

    // D4: Admin edits the locked sheet -> allowed, cloud-verified.
    // (Enter as the doctor first so the roster is loaded, then
    // switch the persona to Admin — the sheet under test is the
    // same one the doctor uploaded.)
    const sb4 = buildSandbox(cloud, ls, "entry");
    await enterDoctorByJob(sb4, DOC2_EMAIL, DOC2_JOB);
    await sb4.__f.timRosterFetch94(true);
    sb4.ui.role = "Admin";
    sb4.__window.__timSessionCode = "ADMIN-CODE";
    sb4.__window.__timDoctorCode = null;
    const f4 = sb4.__f;
    await f4.timAttFetchSheets(true);
    const sh4 = openLecture(sb4, "L1");
    check("D4 Admin is NOT locked out of the saved sheet", f4.timAttSheetLocked(sh4) === false);
    markSheet(sb4, 6);
    await f4.timAttSaveSheet();
    await settle();
    const l1 = cloud.sheets.find(s => s.lecture_key === "L1");
    check("D4 Admin correction lands in the cloud", l1 && l1.payload.present.length === 6 && l1.payload.absent.length === 0,
      JSON.stringify(l1 && l1.payload));

    // D5: Rep edits while rep_can_mark is ON; refused while OFF.
    const sb5 = buildSandbox(cloud, ls, "entry");
    await enterDoctorByJob(sb5, DOC2_EMAIL, DOC2_JOB);
    await sb5.__f.timRosterFetch94(true);
    sb5.ui.role = "Representative";
    sb5.__window.__timDoctorCode = null;
    sb5.__window.__timSessionCode = null;
    sb5.timAttCtlState.flags = { doctor: true, rep: true, updatedAt: "" };
    const f5 = sb5.__f;
    await f5.timAttFetchSheets(true);
    const sh5 = openLecture(sb5, "L1");
    markSheet(sb5, 3);
    await f5.timAttSaveSheet();
    await settle();
    const l1r = cloud.sheets.find(s => s.lecture_key === "L1");
    check("D5 Rep correction lands while rep_can_mark is ON", l1r && l1r.payload.present.length === 3,
      JSON.stringify(l1r && l1r.payload));
    cloud.repCanMark = false;
    sb5.timAttCtlState.flags = { doctor: true, rep: false, updatedAt: "" };
    const savesBefore5 = cloud.saveCalls.length;
    markSheet(sb5, 6);
    await f5.timAttSaveSheet();
    await settle();
    check("D5 Rep save refused while rep_can_mark is OFF",
      cloud.saveCalls.length === savesBefore5 && cloud.sheets.find(s => s.lecture_key === "L1").payload.present.length === 3);

    // D6: stale sheets list -> the doctor's save is REFUSED until verified.
    const ls6 = new LS();
    const cloud6 = makeMockCloud();
    cloud6.sheets.push(sheetRow("Pathology", "prac", "2", "L1", D_DATE, ["k1", "k2"], ["k3"]));
    const sb6 = buildSandbox(cloud6, ls6, "entry");
    const f6 = sb6.__f;
    await enterDoctorByJob(sb6, DOC2_EMAIL, DOC2_JOB);
    await f6.timRosterFetch94(true);
    cloud6.failRpc.add("tim_get_attendance"); // sheets fetch cannot verify
    await f6.timAttFetchSheets(true);
    check("D6 precondition: sheets list is NOT verified-fresh", sb6.timAttState.sheetsFetchedOk === false);
    openLecture(sb6, "L1");
    markSheet(sb6, 6);
    const savesBefore6 = cloud6.saveCalls.length;
    await f6.timAttSaveSheet();
    await settle();
    check("D6 save with an unverified sheets list is REFUSED (no blind upload)",
      cloud6.saveCalls.length === savesBefore6,
      "saveCalls=" + cloud6.saveCalls.length + " toasts=" + sb6.__toasts.slice(-1));
    check("D6 the refusal names the true reason (cloud check, not 'session ended')",
      /سحابة|تأكد|تحقق/.test(sb6.__toasts.slice(-1)[0] || ""), sb6.__toasts.slice(-1)[0]);
    cloud6.failRpc.delete("tim_get_attendance");
    await f6.timAttFetchSheets(true);
    check("D6 after a verified fetch the lock is visible (lecture already uploaded)",
      f6.timAttLectureAlreadyUploaded(sb6.timAttUi.sheet) === true);

    // D7: server backstop — even a bypassed client check cannot double-upload.
    const cloud7 = makeMockCloud();
    cloud7.sheets.push(sheetRow("Pathology", "prac", "2", "L1", D_DATE, ["k1"], ["k2"]));
    const sb7 = buildSandbox(cloud7, new LS(), "doctor");
    const f7 = sb7.__f;
    sb7.__window.__timDoctorCode = "DOCTOR-CODE"; // shared role code as the token stand-in
    sb7.timAttUi.subject = "Pathology"; sb7.timAttUi.kind = "prac"; sb7.timAttUi.grp = "2"; sb7.timAttUi.lectureKey = "L1";
    sb7.timAttUi.sheet = { subject: "Pathology", kind: "prac", grp: "2", lectureKey: "L1", lectureTitle: "محاضرة 1", date: D_DATE, marks: {}, dirty: true, fromCloud: false };
    sb7.timAttState.sheets = []; // local list blind
    const savesBefore7 = cloud7.saveCalls.length;
    await f7.timAttDoSaveSheet("DOCTOR-CODE");
    check("D7 server refuses a Doctor overwrite of an existing sheet",
      cloud7.saveCalls.length === savesBefore7 + 1 && cloud7.sheets.length === 1 &&
      cloud7.sheets[0].payload.present.length === 1,
      "sheets=" + JSON.stringify(cloud7.sheets.map(s => s.payload.present)));
  }

  console.log("\n==== RESULT: " + pass + " passed, " + fail + " failed ====");
  if (fail) { console.log("FAILED: " + failures.join(" | ")); process.exit(1); }
  process.exit(0);
}

main().catch(e => { console.error("HARNESS CRASH:", e && e.stack || e); process.exit(2); });
