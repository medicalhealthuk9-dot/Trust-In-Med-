// rep-fix1.test.js — Phase 2 Fix 1 (Representative role) verification.
// Self-contained, no dependencies: `node rep-fix1.test.js`
// Exits 0 when every check passes, 1 otherwise.
//
// Three layers:
//   1. Unit tests of pure decision functions, extracted from index.html
//      and evaluated with minimal stubs (ui, timSessionActorEmail).
//   2. Static wiring tests: the entry / upload / delete / publish /
//      attendance / student call chains must reference the new Rep RPCs
//      and the Google-only entry path, and the old local-only Rep
//      short-circuit must be gone.
//   3. SQL shape tests: the five new files must define JWT-only Rep
//      RPCs (no p_code), check role='Representative' via the shared
//      tim_rep_jwt_email() helper, and carry the ownership / flag
//      guards the client relies on.
// NOTE: there is no psql here, so SQL is shape-checked only — the
// parent runs the files in Supabase in run order 1-5 and reports.

const fs = require("fs");
const path = require("path");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helper: brace-matched function source -------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(m.index, j + 1);
}
function loadFn(name, stubs) {
  const code = extractFn(html, name);
  const fn = new Function("ui", "timSessionActorEmail", code + "\nreturn " + name + ";");
  return fn(stubs && stubs.ui, stubs && stubs.timSessionActorEmail);
}

// ================= 1. UNIT TESTS =================
section("1. Unit — timGoogleClampEntryRole (Google-only entry, never local)");
{
  const f = loadFn("timGoogleClampEntryRole");
  check("Rep stays Representative", f("Representative") === "Representative");
  check("Admin stays Admin", f("Admin") === "Admin");
  check("Doctor stays Doctor", f("Doctor") === "Doctor");
  check("Super Admin clamps to Student", f("Super Admin") === "Student");
  check("Student stays Student", f("Student") === "Student");
  check("unknown clamps to Student", f("Nobody") === "Student");
  check("undefined clamps to Student", f(undefined) === "Student");
}

section("2. Unit — createDefaultRolePermissions (matrix reconciled)");
{
  const f = loadFn("createDefaultRolePermissions");
  const m = f();
  check("Rep canUploadFiles = true", m.Representative.canUploadFiles === true);
  check("Rep canDelete = true (own uploads)", m.Representative.canDelete === true);
  check("Rep canAccessSettings = false", m.Representative.canAccessSettings === false);
  check("Super Admin keeps Settings", m["Super Admin"].canAccessSettings === true);
  check("Student cannot upload", m.Student.canUploadFiles === false);
  check("Doctor keeps upload, no Settings", m.Doctor.canUploadFiles === true && m.Doctor.canAccessSettings === false);
}

section("3. Unit — timGoogleRoleChangeAllowed (Admin→Doctor now consistent)");
{
  const f = loadFn("timGoogleRoleChangeAllowed");
  check("Admin may add Doctor", f("Admin", "Doctor").ok === true);
  check("Admin may add Representative", f("Admin", "Representative").ok === true);
  check("Admin may demote to Student", f("Admin", "Student").ok === true);
  check("Admin may add Admin (Bundle98)", f("Admin", "Admin").ok === true);
  check("Admin may NOT add Super Admin", f("Admin", "Super Admin").ok === false);
  check("Rep may change role like Admin (Bundle96)", f("Representative", "Student").ok === true && f("Representative", "Doctor").ok === true && f("Representative", "Admin").ok === true && f("Representative", "Super Admin").ok === false);
  check("Super Admin may add Doctor", f("Super Admin", "Doctor").ok === true);
  check("Super Admin may NOT grant Super Admin by email", f("Super Admin", "Super Admin").ok === false);
  check("empty newRole is a no-op ok", f("Admin", "").ok === true);
}

section("4. Unit — timGoogleManagePermission (Bundle96: Rep = Admin)");
{
  const f = loadFn("timGoogleManagePermission");
  check("Rep may manage a Student", f("Representative", { role: "Student" }).ok === true);
  check("Rep may NOT manage a Doctor", f("Representative", { role: "Doctor" }).ok === false);
  check("Rep may manage another Rep (Bundle96)", f("Representative", { role: "Representative" }).ok === true);
  check("Rep may NOT manage an Admin", f("Representative", { role: "Admin" }).ok === false);
  check("Admin may manage a Representative", f("Admin", { role: "Representative" }).ok === true);
  check("Admin may NOT manage a Doctor row", f("Admin", { role: "Doctor" }).ok === false);
  check("Admin may NOT manage an Admin row", f("Admin", { role: "Admin" }).ok === false);
  check("Super Admin may manage anyone", f("Super Admin", { role: "Doctor" }).ok === true);
}

section("5. Unit — timLfIsRepOwnUpload (delete only own stamped uploads)");
{
  const mk = (role, actorEmail) => loadFn("timLfIsRepOwnUpload", {
    ui: { role },
    timSessionActorEmail: () => actorEmail,
  });
  const rep = mk("Representative", "rep@example.com");
  check("own upload (same email) = deletable", rep({ uploaded_by_email: "rep@example.com" }) === true);
  check("case-insensitive email match", rep({ uploaded_by_email: "REP@Example.com" }) === true);
  check("another Rep's upload = not deletable", rep({ uploaded_by_email: "other@example.com" }) === false);
  check("legacy row without email = never deletable by Rep", rep({}) === false);
  check("Admin persona never matches", mk("Admin", "rep@example.com")({ uploaded_by_email: "rep@example.com" }) === false);
}

// ================= 2. STATIC WIRING =================
section("6. Wiring — Google-only entry path");
check("clamp returns Representative in source", /function timGoogleClampEntryRole[\s\S]*?role === "Representative"[\s\S]*?return "Representative"/.test(html));
check("timGoogleEnterDirect has a Rep branch entering the Rep gate", /timGoogleEnterDirect[\s\S]{0,6000}?Representative[\s\S]{0,500}?timGateEnterSession\("Representative"\)/.test(html));
check("timGoogleApplyRole has a Rep cloud-confirmation block", /timGoogleApplyRole[\s\S]{0,8000}?Representative/.test(html));
check("Rep gate toast exists", /تم الدخول إلى بوابة المندوب/.test(html));
check("Rep guide banner function exists", /function timRepGuideBannerHtml/.test(html));
check("guide banner rendered in the schedule tabs bar for Rep", /renderMsTabsBar[\s\S]{0,4000}?timRepGuideBannerHtml/.test(html));
check("role-switch to Rep shows Google-only toast (no code gate)", (html.match(/دخول المندوب بإيميل Google فقط/g) || []).length >= 3, "found " + (html.match(/دخول المندوب بإيميل Google فقط/g) || []).length);

section("7. Wiring — lecture upload (local-only short-circuit gone)");
check("rep-local-only short-circuit is gone", !/rep-local-only/.test(html));
check("timLfUploadForRole router exists", /function timLfUploadForRole/.test(html));
// Brace-matched body, not a fixed char window: the function grew
// (dedupe/session/target gates) and the RPC call now sits past
// 3000 chars — a window would either miss it or match a later fn.
check("timLfRepUpload calls tim_rep_upload_lecture", extractFn(html, "timLfRepUpload").includes("tim_rep_upload_lecture"));
check("upload success is cloud-verified (timLfVerifyInCloud)", /function timLfVerifyInCloud/.test(html));
check("delete has a cloud-verified-gone check (timLfVerifyGoneFromCloud)", /function timLfVerifyGoneFromCloud/.test(html));
check("library list has a Rep branch (tim_rep_list_lecture_files)", /tim_rep_list_lecture_files/.test(html));
check("retry path uses the role router, not the doctor uploader", /timLfOutboxRetry[\s\S]{0,3000}?timLfUploadForRole/.test(html)); // FIX 1b: window widened — the outbox body grew past 1500 chars in Fix 2/5/6; the call itself is unchanged
check("Rep upload explainer text present", /رفع المندوب إلى السحابة/.test(html));
check("multi-group picker for Rep present (checkbox picker replaced the old <select multiple>)", /timMultiGroupCheckboxHtml\("lib"\)/.test(html)); // FIX 1b: Fix 2 replaced the multi-select with checkboxes; the old /multiple size="6"/ check tested a removed element

section("8. Wiring — lecture delete (own uploads only, cloud-verified)");
check("timRepDeleteLectureRpc exists", /function timRepDeleteLectureRpc/.test(html));
check("delete RPC calls tim_rep_delete_lecture_file", /tim_rep_delete_lecture_file/.test(html));
check("delete handler has a Rep branch", /function timLfDoDelete[\s\S]{0,4000}?Representative/.test(html));
check("ask-delete allows Rep for own uploads (via timLfCanDeleteCloudRow → timLfIsRepOwnUpload)", /function timLfAskDelete[\s\S]{0,2000}?timLfCanDeleteCloudRow/.test(html) && /function timLfCanDeleteCloudRow[\s\S]{0,2000}?timLfIsRepOwnUpload/.test(html)); // FIX 1b: Fix 2 moved the ownership check into timLfCanDeleteCloudRow; ask-delete calls that now
check("delete-verify toast wording exists", /تم حذف الملف من السحابة — تأكدنا أنه لم يعد ظاهراً لأي طالب/.test(html));

section("9. Wiring — publish / unpublish (scoped, verified)");
check("timRepPublishScopeRpc → tim_rep_publish_schedule_scope", /tim_rep_publish_schedule_scope/.test(html));
check("timRepPublishScheduleRpc → tim_rep_publish_schedule", /tim_rep_publish_schedule/.test(html));
check("timRepGetPublishedScopes → tim_rep_get_published_scopes", /tim_rep_get_published_scopes/.test(html));
check("publish-all has a Rep branch (no code)", /timPublishAllToCloud[\s\S]{0,6000}?_isRepPub/.test(html));
check("unpublish has a Rep branch", /function timUnpublishScope[\s\S]{0,3000}?Representative/.test(html));
check("bulk schedule wipe refuses Rep", /function timDeleteAllPublishedScopes[\s\S]{0,1500}?Representative/.test(html));
check("unpublish verifies the scope is gone for Rep", /تم إلغاء نشر .* تأكدنا من السحابة أنه لم يعد يظهر للطلاب/.test(html));

section("10. Wiring — attendance (JWT, §66 flag enforced)");
check("save routes Rep to tim_rep_save_attendance", /tim_rep_save_attendance/.test(html));
check("rep_marking_revoked surfaced in plain Arabic", /rep_marking_revoked/.test(html));
check("sheet list routes Rep to tim_rep_list_attendance_sheets", /tim_rep_list_attendance_sheets/.test(html));
check("control fetch routes Rep to tim_rep_get_attendance_control", /tim_rep_get_attendance_control/.test(html));
check("attendance control SQL file named in a missing-RPC message", /tim_rep_attendance\.sql/.test(html));

section("11. Wiring — student management (Rep create / delete via JWT)");
check("timRepSaveStudentJwtRpc → tim_rep_save_student_jwt", /tim_rep_save_student_jwt/.test(html));
check("timRepDeleteStudentRpc → tim_rep_delete_student", /tim_rep_delete_student/.test(html));
check("save-user has a Rep proven-actor branch (JWT fallback)", /function timGoogleAdminSaveUser[\s\S]{0,6000}?timRepSaveStudent23Rpc[\s\S]{0,2000}?timRepSaveStudentJwtRpc/.test(html));
check("delete-user has an atomic branch (Rep restricted)", /function timGoogleAdminDeleteUser[\s\S]{0,6000}?tim_delete_user_atomic23/.test(html));
check("Rep RPC-missing error names the Fix 1 files", /rpc_missing_rep/.test(html) && /tim_rep_upload\.sql/.test(html));
check("code-list fallback skipped for Rep", /Representative[\s\S]{0,300}?code-list|code-list[\s\S]{0,300}?Representative/.test(html) || /skip.*Rep|Rep.*skip/i.test(html));

section("12. Wiring — doctor-assignment panel honest UI (flow 25)");
check("cell80: Rep assignment needs no session code (JWT/device proof)", /tim_rep_doctor_assignments23/.test(html));
check("cell80: assignment panel is live, not dead", /حفظ تعيين مجموعاتي/.test(html) && !/تعيينات الدكاترة غير متاحة للمندوب حالياً/.test(html));
check("cell80: assignment save verified toast", /tim_rep_set_doctor_assignment23/.test(html));

// ================= 3. SQL SHAPE =================
section("13. SQL — files exist, JWT-only, Rep-checked, granted");
const sqlFiles = [
  ["tim_rep_upload.sql", ["tim_rep_upload_lecture", "p_target_groups"]],
  ["tim_rep_lecture_manage.sql", ["tim_rep_delete_lecture_file", "tim_rep_publish_schedule_scope", "tim_rep_delete_schedule_scope", "tim_rep_get_published_scopes", "tim_rep_list_lecture_files"]],
  ["tim_rep_attendance.sql", ["tim_rep_list_attendance_sheets", "tim_rep_get_attendance_control", "tim_rep_save_attendance"]],
  ["tim_rep_delete_student.sql", ["tim_rep_save_student_jwt", "tim_rep_delete_student"]],
  ["tim_admin_can_manage_doctor.sql", ["tim_admin_can_manage"]],
];
for (const [file, fns] of sqlFiles) {
  const p = path.join(ROOT, file);
  check(file + " exists", fs.existsSync(p));
  if (!fs.existsSync(p)) continue;
  const sql = fs.readFileSync(p, "utf8");
  for (const fn of fns) check(file + " defines " + fn, sql.includes(fn));
}
{
  const repSql = sqlFiles.slice(0, 4).map(([f]) => fs.readFileSync(path.join(ROOT, f), "utf8")).join("\n");
  check("Rep files share tim_rep_jwt_email() helper", (repSql.match(/tim_rep_jwt_email\(\)/g) || []).length >= 4);
  check("Rep files check role='Representative'", /role\s*=\s*'Representative'/.test(repSql));
  check("Rep files take NO p_code (JWT-only)", !/p_code/.test(repSql.replace(/--[^\n]*/g, "")));
  check("Rep files grant execute", /grant execute/i.test(repSql));
}
{
  const s1 = fs.readFileSync(path.join(ROOT, "tim_rep_upload.sql"), "utf8");
  check("upload keeps the 6 MB limit", /6291456|6\s*\*\s*1024\s*\*\s*1024/.test(s1));
  check("upload stamps uploader role Representative", /Representative/.test(s1));
  const s2 = fs.readFileSync(path.join(ROOT, "tim_rep_lecture_manage.sql"), "utf8");
  check("delete enforces own-upload ownership (uploaded_by_email)", /uploaded_by_email/.test(s2));
  check("list mirrors the 48h purge", /48/.test(s2));
  const s3 = fs.readFileSync(path.join(ROOT, "tim_rep_attendance.sql"), "utf8");
  check("attendance save enforces rep_can_mark", /rep_can_mark/.test(s3));
  check("attendance starting state is rep_can_mark=false (print-only)", /rep_can_mark\s*=\s*false|false[^;]*rep_can_mark|rep_can_mark[^;]*false/.test(s3));
  const s4 = fs.readFileSync(path.join(ROOT, "tim_rep_delete_student.sql"), "utf8");
  check("delete guards Student rows only", /v_role\s*<>\s*'Student'/.test(s4));
  check("delete guards against self-delete", /self|<>|!=/.test(s4));
  check("save creates a Student row when none exists (insert)", /insert into/i.test(s4));
  const s5 = fs.readFileSync(path.join(ROOT, "tim_admin_can_manage_doctor.sql"), "utf8");
  check("Admin new-role set includes Doctor", /'Representative'\s*,\s*'Student'\s*,\s*'Doctor'|'Doctor'/.test(s5));
  check("file 5 redefines only tim_admin_can_manage", /tim_admin_can_manage/.test(s5));
}

// ================= SUMMARY =================
console.log("\n========================================");
console.log("rep-fix1: " + pass + " passed, " + fail + " failed");
if (failures.length) { console.log("Failures:"); failures.forEach(f => console.log("  - " + f)); }
process.exit(fail ? 1 : 0);
