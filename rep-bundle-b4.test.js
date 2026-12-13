// Bundle B4 — SA backup/restore dry-run + staff report archive (2026-12-13). Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql = fs.existsSync(path.join(__dirname, "tim_bundle_b4_backup_archive.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_b4_backup_archive.sql"), "utf8") : "";
function extractFn(name) {
  let i = html.indexOf("function " + name + "(");
  if (i >= 6 && html.slice(i - 6, i) === "async ") i -= 6;
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function loadPure() {
  const ctx = { console };
  vm.createContext(ctx);
  for (const n of ["timB4BackupDecision", "timB4ArchiveDecision", "timB4DryRunRows", "timB4BackupShape"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}

test("b4-1 backup SA-only; archive SA/Admin/Rep-scoped, student/doctor never", () => {
  const F = loadPure();
  assert.equal(F.timB4BackupDecision({ ok: true }, "Super Admin").show, true);
  for (const r of ["Admin", "Representative", "Doctor", "Student", ""])
    assert.equal(F.timB4BackupDecision({ ok: true }, r).show, false, r);
  assert.equal(F.timB4BackupDecision({ missing: true }, "Super Admin").state, "missing");
  assert.match(F.timB4BackupDecision({ missing: true }, "Super Admin").text, /#48/);
  assert.equal(F.timB4ArchiveDecision("Super Admin", "").show, true);
  assert.equal(F.timB4ArchiveDecision("Admin", "").show, true);
  assert.equal(F.timB4ArchiveDecision("Representative", "boys").show, true);
  assert.equal(F.timB4ArchiveDecision("Representative", "").show, false, "scopeless rep");
  for (const r of ["Doctor", "Student", ""])
    assert.equal(F.timB4ArchiveDecision(r, "boys").show, false, r);
});

test("b4-2 backup shape validation: envelope, counts, secrets refused", () => {
  const F = loadPure();
  const good = { app: "trust-in-med", kind: "cloud-backup", version: 1,
    exported_at: "2026-12-13T00:00:00Z", checksum: "abc",
    counts: { students: 2 }, data: { students: [{ reg_id: "1" }, { reg_id: "2" }] } };
  assert.equal(F.timB4BackupShape(good).ok, true);
  assert.equal(F.timB4BackupShape(null).ok, false);
  assert.equal(F.timB4BackupShape({}).ok, false);
  assert.equal(F.timB4BackupShape({ ...good, data: { students: "x" } }).ok, false);
  const secret = JSON.parse(JSON.stringify(good));
  secret.data.google_users = [{ email: "a@b.c", personal_code_hash: "x" }];
  assert.equal(F.timB4BackupShape(secret).ok, false, "hash in file refused");
  const b64 = JSON.parse(JSON.stringify(good));
  b64.data.lecture_files = [{ id: "1", data_base64: "AAAA" }];
  assert.equal(F.timB4BackupShape(b64).ok, false, "file bytes not in metadata backup");
});

test("b4-3 dry-run rows: file vs current counts, delta, zero writes labelled", () => {
  const F = loadPure();
  const rows = F.timB4DryRunRows({ preview: [
    { table: "students", in_file: 447, current: 447 },
    { table: "attendance_sheets", in_file: 9, current: 12 },
    { table: "announcements", in_file: 3, current: 0 }], writes: 0 });
  assert.equal(rows.length, 3);
  assert.equal(rows[0].delta, 0); assert.equal(rows[1].delta, -3); assert.equal(rows[2].delta, 3);
  assert.equal(F.timB4DryRunRows(null).length, 0);
});

test("b4-4 cards wired: SA settings backup + reports archive, honest dry-run text", () => {
  assert.ok(html.includes('id="tim-b4-backup"'));
  assert.ok(html.includes('id="tim-b4-archive"'));
  assert.match(extractFn("renderApp"), /timB4BackupHtml/);
  assert.match(extractFn("renderApp"), /timB4ArchiveHtml/);
  const inner = extractFn("timB4BackupInner");
  for (const s of ["نسخة سحابية", "تجربة استعادة", "لا يكتب", "آخر تصدير"])
    assert.ok(inner.includes(s), s);
  const arch = extractFn("timB4ArchiveInner");
  for (const s of ["أرشيف تقارير الطاقم", "لا يراه الطلاب"])
    assert.ok(arch.includes(s), s);
  assert.match(extractFn("timB4Export"), /tim_b4_backup_export/);
  assert.match(extractFn("timB4DryRun"), /tim_b4_restore_dry_run/);
  assert.match(html, /SQL #48/);
  const block = html.slice(html.indexOf("BUNDLE B4"), html.indexOf("BUNDLE B4 END"));
  assert.ok(block.length > 1000 && !/console\./.test(block));
});

test("b4-5 SQL #48: SA backup, scoped archive, no secret columns exported, bogus probes", () => {
  assert.ok(sql.length > 2000, "SQL #48 exists");
  for (const fn of ["tim_b4_backup_export", "tim_b4_restore_dry_run", "tim_b4_backup_status",
                    "tim_b4_archive_save", "tim_b4_archive_list", "tim_b4_archive_get", "tim_b4_archive_delete"])
    assert.ok(sql.includes(fn), fn);
  assert.match(sql, /tim_b4_report_archive/);
  assert.match(sql, /coalesce\(v_actor ->> 'kind', ''\) <> 'super'/);
  const code = sql.replace(/--.*$/gm, "");
  assert.ok(!/personal_code_hash|code_hash|data_base64/.test(code), "secrets/file bytes never exported");
  assert.match(sql, /bogus/); assert.match(sql, /null/);
  assert.match(sql, /enable row level security/);
});

test("b4-6 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
