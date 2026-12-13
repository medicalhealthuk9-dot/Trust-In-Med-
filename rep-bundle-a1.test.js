// Bundle A1 — lecture correction center + publish preview (2026-12-13).
// Simulation only — never phone proof. SQL #42 parent runs.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
function extractFn(name) {
  const i = html.indexOf("function " + name + "(");
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function load(names, stubs) {
  const ctx = Object.assign({ console }, stubs || {});
  vm.createContext(ctx);
  names.forEach(n => vm.runInContext(extractFn(n), ctx));
  return ctx;
}
const roster = [
  { id: "1", group: 5, gender: "أنثى" }, { id: "2", group: 5, gender: "أنثى" },
  { id: "3", group: 17, gender: "ذكر" }, { id: "4", group: 17, gender: "ذكر" },
  { id: "5", group: 1, gender: "ذكر" },   // contradictory: boy in prac 1
  { id: "6", group: "", gender: "ذكر" },  // no group
  { id: "3", group: 17, gender: "ذكر" },  // duplicate reg id
];

test("a1-1 target keys: known labels only, All sole, unknown/empty fail closed", () => {
  const F = load(["timA1TargetKeysA1"]);
  assert.deepEqual([...F.timA1TargetKeysA1(["Practical Group 05", "Group B – العيال"]).keys], ["5", "B"]);
  assert.deepEqual([...F.timA1TargetKeysA1(["All"]).keys], ["ALL"]);
  assert.equal(F.timA1TargetKeysA1(["All", "Practical Group 05"]).ok, false, "mixed All refused");
  assert.equal(F.timA1TargetKeysA1(["Practical Group 99"]).ok, false);
  assert.equal(F.timA1TargetKeysA1(["whatever"]).ok, false);
  assert.equal(F.timA1TargetKeysA1([]).ok, false);
  assert.equal(F.timA1TargetKeysA1(null).ok, false);
});

test("a1-2 preview counts: per-group, deduped total, contradictory/no-group excluded, malzama labelled", () => {
  const F = load(["timA1TargetKeysA1", "timA1StudentScopeA1", "timA1PreviewCountsA1"]);
  const p = F.timA1PreviewCountsA1(["Practical Group 17", "Group B – العيال"], roster);
  assert.equal(p.ok, true);
  assert.equal(p.groups[0].count, 2, "prac17 deduped");
  assert.equal(p.groups[1].count, 2, "theo B = consistent boys only");
  assert.equal(p.total, 2, "union deduped, not 4");
  const g = F.timA1PreviewCountsA1(["Group A – البنات"], roster);
  assert.equal(g.groups[0].count, 2, "prac-1 boy not in girls");
  const all = F.timA1PreviewCountsA1(["All"], roster);
  assert.equal(all.malzama, true);
  assert.equal(all.groups[0].count, 6, "malzama reaches every distinct reg id");
  assert.equal(F.timA1PreviewCountsA1(["nope"], roster).ok, false, "unknown fail closed");
  const unk = F.timA1PreviewCountsA1(["Practical Group 17"], []);
  assert.equal(unk.groups[0].count, null, "empty roster = unknown, never fake 0");
  assert.equal(unk.total, null);
});

test("a1-3 scope check: Rep gender, doctor assigned, Admin/SA all, scopeless/none/student fail closed", () => {
  const F = load(["timA1TargetKeysA1", "timA1ScopeCheckA1"]);
  assert.equal(F.timA1ScopeCheckA1({ role: "Representative", repScope: "boys" }, ["Practical Group 17"]).ok, true);
  assert.equal(F.timA1ScopeCheckA1({ role: "Representative", repScope: "boys" }, ["Practical Group 05"]).ok, false, "other gender");
  assert.equal(F.timA1ScopeCheckA1({ role: "Representative", repScope: "boys" }, ["All"]).ok, true, "malzama");
  assert.equal(F.timA1ScopeCheckA1({ role: "Representative", repScope: "" }, ["Practical Group 17"]).ok, false, "scopeless");
  assert.equal(F.timA1ScopeCheckA1({ role: "Doctor", pracGroups: [5, 9], theoGroups: [] }, ["Practical Group 09"]).ok, true);
  assert.equal(F.timA1ScopeCheckA1({ role: "Doctor", pracGroups: [5], theoGroups: [] }, ["Practical Group 17"]).ok, false, "unassigned");
  assert.equal(F.timA1ScopeCheckA1({ role: "Doctor", pracGroups: [], theoGroups: [] }, ["Practical Group 05"]).ok, false, "no assignment");
  assert.equal(F.timA1ScopeCheckA1({ role: "Doctor", pracGroups: [5], theoGroups: ["A"] }, ["All"]).ok, false, "doctor never All");
  assert.equal(F.timA1ScopeCheckA1({ role: "Admin" }, ["Practical Group 01", "Group B – العيال"]).ok, true);
  assert.equal(F.timA1ScopeCheckA1({ role: "Super Admin" }, ["All"]).ok, true);
  assert.equal(F.timA1ScopeCheckA1({ role: "Student" }, ["All"]).ok, false);
  assert.equal(F.timA1ScopeCheckA1({}, ["All"]).ok, false);
});

test("a1-4 undo windows: publish 15min, delete 15min, after window refused, 7d expired", () => {
  const F = load(["timA1UndoWindowA1"]);
  const now = Date.parse("2026-12-13T10:00:00Z");
  const fresh = { created_at: "2026-12-13T09:50:00Z" };
  assert.equal(F.timA1UndoWindowA1(fresh, now).publishUndo, true);
  assert.equal(F.timA1UndoWindowA1({ created_at: "2026-12-13T09:44:00Z" }, now).publishUndo, false, "16min");
  const del = { created_at: "2026-12-13T08:00:00Z", deleted_at: "2026-12-13T09:55:00Z", undo_until: "2026-12-13T10:10:00Z" };
  assert.equal(F.timA1UndoWindowA1(del, now).deleteUndo, true);
  assert.equal(F.timA1UndoWindowA1(del, now + 11 * 60000).deleteUndo, false, "after window");
  assert.equal(F.timA1UndoWindowA1({ created_at: "2026-12-05T09:00:00Z" }, now).expired48, true);
  assert.equal(F.timA1UndoWindowA1({}, now).publishUndo, false, "unknown date fail closed");
});

test("a1-5 notice scopes = old union new, malzama = ALL", () => {
  const F = load(["timA1TargetKeysA1", "timA1NoticeScopesA1"]);
  assert.deepEqual([...F.timA1NoticeScopesA1(["Practical Group 05"], ["Practical Group 17", "Group B – العيال"])],
    ["prac-5", "prac-17", "theo-B"]);
  assert.deepEqual([...F.timA1NoticeScopesA1(["All"], ["Practical Group 17"])], ["ALL", "prac-17"]);
  assert.deepEqual([...F.timA1NoticeScopesA1(["bogus"], [])], [], "unknown yields no scope");
});

test("a1-6 manage rights mirror: Admin/SA/Rep any (Bundle82), doctor own only, student none", () => {
  const F = load(["timA1CanManageClientA1"]);
  const row = { uploaded_by_email: "rep@x", uploaded_by_role: "Representative", doctor_name: "Dr A" };
  assert.equal(F.timA1CanManageClientA1(row, { role: "Admin" }), true);
  assert.equal(F.timA1CanManageClientA1(row, { role: "Representative", email: "rep@x" }), true);
  assert.equal(F.timA1CanManageClientA1(row, { role: "Representative", email: "other@x" }), true, "Bundle82 Rep=Admin");
  assert.equal(F.timA1CanManageClientA1({ doctor_name: "Dr A", uploaded_by_email: "" }, { role: "Doctor", name: "Dr A" }), true);
  assert.equal(F.timA1CanManageClientA1({ doctor_name: "Dr B", uploaded_by_email: "" }, { role: "Doctor", name: "Dr A" }), false);
  assert.equal(F.timA1CanManageClientA1(row, { role: "Student", email: "rep@x" }), false);
});

test("a1-7 honest degrade: missing RPC names SQL #42, never fake success", () => {
  const F = load(["timA1ErrorTextA1"]);
  assert.ok(F.timA1ErrorTextA1({ kind: "missing" }).includes("#42"));
  assert.ok(F.timA1ErrorTextA1({ error: "undo_window_expired" }).includes("15"));
  assert.ok(F.timA1ErrorTextA1({ kind: "offline" }).includes("اتصال"));
  const fn = extractFn("timA1RpcA1");
  assert.ok(fn.includes("tim_bundle_a1") || fn.includes("#42") || extractFn("timA1ErrorTextA1").includes("tim_bundle_a1_lecture_correction.sql"));
});

test("a1-8 wiring: card correction + undo-publish, publish preview intercepts both forms before mirrors", () => {
  const card = extractFn("timLfCardHtml");
  assert.ok(card.includes("data-timlf-correct"), "correction button on card");
  assert.ok(card.includes("data-timlf-undopub"), "undo publish button");
  assert.ok(extractFn("bindTimLfEvents").includes("data-timlf-correct"), "bound");
  assert.ok(html.includes("timA1InstallPublishPreviewA1"), "preview installer");
  assert.ok(html.includes("lib-upload-form") && html.includes("dp-publish-form"), "both publish flows");
  assert.ok(extractFn("timA1PreviewConfirmA1").includes("ملزمة"), "malzama labelled in preview");
  assert.ok(extractFn("timA1AskCorrectionA1").includes("timMultiGroupCheckboxHtml"), "group picker in correction");
});

test("a1-9 SQL #42: soft state, readers exclude, scope server-side, audit+notice, NULL-safe bogus", () => {
  const sql = fs.readFileSync(path.join(__dirname, "tim_bundle_a1_lecture_correction.sql"), "utf8");
  for (const s of ["deleted_at", "undo_until", "lec_num", "tim_lecture_corrections",
    "tim_a1_correct_lecture", "tim_a1_soft_delete_lecture", "tim_a1_undo_lecture",
    "tim_a1_preview_counts", "tim_a1_list_deleted", "tim_fix23_actor23",
    "undo_window_expired", "lecture_expired", "rep_scope_required",
    "insert into public.tim_announcements", "deleted_at is null"])
    assert.ok(sql.includes(s), "SQL has " + s);
  assert.ok(!/coalesce\(v_role, ''\)\s*<>\s*'/.test(sql), "no bare NULL gate");
  assert.ok(!/\bv_role not in \(/.test(sql), "no bare not-in gate");
  assert.ok(sql.includes("bogus"), "bogus verification present");
  // readers redefined excluding soft-deleted
  for (const fn of ["tim_list_my_lecture_files", "tim_get_my_lecture_file",
    "tim_list_lecture_files", "tim_get_lecture_file", "tim_rep_list_lecture_files",
    "tim_delete_lecture_file", "tim_rep_delete_lecture_file"])
    assert.ok(sql.includes("function public." + fn), "redefines " + fn);
});
