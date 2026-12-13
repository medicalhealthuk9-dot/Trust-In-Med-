// =====================================================================
// TRUST IN MED — FIX 21 harness: lectures & library delivery.
// Run: node --test rep-lecture.test.js
// SIMULATION ONLY — client pure functions + SQL #30 text gates.
// Real delivery proof is the cloud matrix (M1/M3/M4) + owner phone
// tests; nothing here is phone confirmation.
// =====================================================================
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sql30 = fs.readFileSync(path.join(__dirname, "tim_fix21_lecture_delivery.sql"), "utf8");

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
function load(names, stubs) {
  const ctx = Object.assign({ console }, stubs || {});
  vm.createContext(ctx);
  names.forEach(n => vm.runInContext(extractFn(n), ctx));
  return ctx;
}
const F = load([
  "timMultiGroupParse", "timMultiGroupEncode", "timMultiGroupVisibleForStudent",
  "timMultiGroupCollapseAll", "timRepUploadGroups",
  "timFix21PurgeDecision21", "timFix16QuizScopeForLecture16",
  "timFix12QuizScopeMatch", "timFix12QuizScopeLabel",
  "timFix19RepTargetGroups19",
], { TIM_MULTI_GROUP_SEP: " | " });

// ---- upload encoding -> student read per group/type -------------------
test("doctor multi-group encodes one row; BOTH groups read it, others do not", () => {
  const enc = F.timMultiGroupEncode(["Practical Group 05", "Practical Group 09"]);
  assert.equal(enc, "Practical Group 05 | Practical Group 09");
  const own = g => ["Practical Group " + String(g).padStart(2, "0"), g <= 9 ? "Group A – البنات" : "Group B – العيال"];
  assert.equal(F.timMultiGroupVisibleForStudent(enc, own(5)), true, "first group");
  assert.equal(F.timMultiGroupVisibleForStudent(enc, own(9)), true, "SECOND group (Risk #1)");
  assert.equal(F.timMultiGroupVisibleForStudent(enc, own(17)), false, "prac 17 must not see it");
  assert.equal(F.timMultiGroupVisibleForStudent(enc, own(3)), false, "other girls' group must not");
});

test("theory lecture reaches its letter only; ملزمة All reaches everyone", () => {
  const girl = ["Practical Group 03", "Group A – البنات"];
  const boy = ["Practical Group 17", "Group B – العيال"];
  assert.equal(F.timMultiGroupVisibleForStudent("Group A – البنات", girl), true);
  assert.equal(F.timMultiGroupVisibleForStudent("Group A – البنات", boy), false);
  assert.equal(F.timMultiGroupVisibleForStudent("Group B – العيال", boy), true);
  assert.equal(F.timMultiGroupVisibleForStudent("Group B – العيال", girl), false);
  assert.equal(F.timMultiGroupVisibleForStudent("All", girl), true, "ملزمة to everyone");
  assert.equal(F.timMultiGroupVisibleForStudent("All", boy), true, "ملزمة to everyone");
});

test("empty target: client upload groups empty (refused), server never serves", () => {
  assert.deepEqual([...F.timRepUploadGroups({})], []);
  assert.deepEqual([...F.timRepUploadGroups({ targetGroup: "" })], []);
  assert.ok(sql30.includes("'target_group_required'"), "upload refuses empty target");
  assert.ok(sql30.includes("tim_fx1_target_keys(f.target_group)"), "scoped readers key off target");
  // empty/unknown target -> {} keys -> ANY is false on list AND get
  assert.ok(!/v_key <> 'ALL'/.test(sql30), "old NULL fall-through get is gone");
});

test("no implicit All-collapse: checking every group stays a group list", () => {
  const all21 = ["Group A – البنات", "Group B – العيال"];
  for (let i = 1; i <= 19; i++) all21.push("Practical Group " + String(i).padStart(2, "0"));
  assert.equal(F.timMultiGroupCollapseAll(all21, { scoped: false, labels: all21 }).length, 21);
  assert.deepEqual([...F.timMultiGroupCollapseAll(["All"], null)], ["All"], "explicit ملزمة stays All");
});

// ---- Rep picker -------------------------------------------------------
function repCtx(scope) {
  return load(["timMultiGroupParse", "timFix19RepTargetGroups19", "timMultiGroupOptionsForDoctor", "timMultiGroupCheckboxHtml"], {
    TIM_MULTI_GROUP_SEP: " | ",
    ui: { role: "Representative" },
    escapeHtml: s => String(s),
    timBoundDoctor: () => null,
    timDoctorPublishScope: () => null,
    timFix19MyRepScope19: () => scope,
  });
}
test("boys' Rep picker: Theory B + prac 10-19 + explicit ملزمة, no girls' groups", () => {
  const c = repCtx("boys");
  const opts = c.timMultiGroupOptionsForDoctor();
  assert.equal(opts.labels.length, 11);
  assert.ok(opts.labels.includes("Group B – العيال") && opts.labels.includes("Practical Group 17"));
  assert.ok(!opts.labels.includes("Group A – البنات") && !opts.labels.includes("Practical Group 05"));
  const box = c.timMultiGroupCheckboxHtml("lib");
  assert.ok(box.includes("data-tim-mg-malzama") && box.includes("ملزمة — للجميع"), "explicit ملزمة choice");
  assert.ok(!box.includes("Group A"), "no girls' label rendered");
});
test("girls' Rep picker: Theory A + prac 1-9 only", () => {
  const opts = repCtx("girls").timMultiGroupOptionsForDoctor();
  assert.equal(opts.labels.length, 10);
  assert.ok(opts.labels.includes("Group A – البنات") && opts.labels.includes("Practical Group 09"));
  assert.ok(!opts.labels.includes("Group B – العيال") && !opts.labels.includes("Practical Group 10"));
});
test("scopeless Rep picker: no groups, honest banner, fail closed", () => {
  const c = repCtx("");
  const opts = c.timMultiGroupOptionsForDoctor();
  assert.equal(opts.labels.length, 0);
  assert.ok(c.timMultiGroupCheckboxHtml("lib").includes("بلا نطاق"));
});
test("doctor picker has NO ملزمة box (his lecture = his groups only)", () => {
  const c = load(["timMultiGroupParse", "timMultiGroupOptionsForDoctor", "timMultiGroupCheckboxHtml"], {
    TIM_MULTI_GROUP_SEP: " | ",
    ui: { role: "Doctor" },
    escapeHtml: s => String(s),
    timBoundDoctor: () => ({ pracGroups: [5, 9], theoGroups: [] }),
    timDoctorPublishScope: () => null,
  });
  const box = c.timMultiGroupCheckboxHtml("dp");
  assert.ok(!box.includes("data-tim-mg-malzama"));
  assert.ok(box.includes("Practical Group 05") && box.includes("Practical Group 09"));
});

// ---- age-aware purge ---------------------------------------------------
test("purge decision: young+gone purges, old+gone keeps, unknown keeps", () => {
  const now = Date.parse("2026-12-11T16:00:00Z");
  const h = 3600000;
  const rec = ageH => ({ created_at: new Date(now - ageH * h).toISOString() });
  assert.equal(F.timFix21PurgeDecision21(rec(1), now), "purge", "deliberately deleted young lecture");
  assert.equal(F.timFix21PurgeDecision21(rec(167.9), now), "purge");
  assert.equal(F.timFix21PurgeDecision21(rec(168), now), "keep", "expired at 7d: device copy stays");
  assert.equal(F.timFix21PurgeDecision21(rec(200), now), "keep");
  assert.equal(F.timFix21PurgeDecision21({ created_at: "" }, now), "keep", "unknown age never purges");
  assert.equal(F.timFix21PurgeDecision21(null, now), "keep");
});
test("purge integration: truncation guard + decision wired + copy matches", () => {
  const fn = extractFn("timFix3PurgeGoneLectureCopies");
  assert.ok(fn.includes("timFix21PurgeDecision21") && fn.includes(">= 500"));
  assert.ok(html.includes("نسختك المحفوظة في جهازك تبقى عندك ولا تُحذف بانتهاء المدة"));
});

// ---- Rep verify all ids -------------------------------------------------
test("Rep upload verification re-reads ALL ids, not only the first", () => {
  const fn = extractFn("timLfRepUpload");
  assert.ok(fn.includes("timLfVerifyInCloud(_repOk.ids)"));
  assert.ok(!fn.includes("timLfVerifyInCloud([_repOk.id])"));
});

// ---- quiz multi-group scope ---------------------------------------------
test("quiz scope from multi-group lecture carries every group", () => {
  const sc = F.timFix16QuizScopeForLecture16({ target_group: "Practical Group 05 | Practical Group 09", division: "prac" });
  assert.equal(sc.scope_kind, "prac");
  assert.equal(sc.scope_value, "5,9");
  const th = F.timFix16QuizScopeForLecture16({ target_group: "Group A – البنات | Group B – العيال", division: "theo" });
  assert.equal(th.scope_value, "A,B");
  assert.equal(F.timFix16QuizScopeForLecture16({ target_group: "" }).scope_kind, "unknown", "never defaults to all");
  assert.equal(F.timFix16QuizScopeForLecture16({ target_group: "All" }).scope_kind, "all");
});
test("student quiz match: ANY token, no leak to other groups", () => {
  const q = { scope_kind: "prac", scope_value: "5,9" };
  assert.equal(F.timFix12QuizScopeMatch(q, 5, "A"), true);
  assert.equal(F.timFix12QuizScopeMatch(q, 9, "A"), true, "second group gets the quiz");
  assert.equal(F.timFix12QuizScopeMatch(q, 17, "B"), false);
  const t = { scope_kind: "theo", scope_value: "A,B" };
  assert.equal(F.timFix12QuizScopeMatch(t, 3, "A"), true);
  assert.equal(F.timFix12QuizScopeMatch(t, 17, "B"), true);
  assert.ok(F.timFix12QuizScopeLabel(q).includes("5، 9"));
});

// ---- SQL #30 gates (text-level; live proof is the cloud matrix) ---------
test("SQL: scoped readers ANY-key, 7d via SQL60, limit 500", () => {
  assert.ok((sql30.match(/= any \(public\.tim_fx1_target_keys/g) || []).length >= 3, "list ANY-key x3");
  assert.ok((sql30.match(/= any \(v_keys\)/g) || []).length >= 3, "get ANY-key x3");
  assert.ok(sql30.includes("interval '48 hours'"), "historical SQL30; SQL60 rewrites to 7 days");
  assert.ok(!/^\s*limit 100\s*$/m.test(sql30), "no silent 100 truncation left");
  assert.ok((sql30.match(/limit 500/g) || []).length >= 3);
});
test("SQL: staff list/get refuse the shared Student code", () => {
  const staff = sql30.slice(sql30.indexOf("tim_list_lecture_files(p_code"), sql30.indexOf("tim_rep_list_lecture_files()"));
  assert.equal((staff.match(/v_role = 'student'/g) || []).length, 2, "both list and get refuse student");
});
test("SQL: Rep list gender filter, scopeless empty", () => {
  assert.ok(sql30.includes("rep_scope") && sql30.includes("&& v_allowed"));
  assert.ok(sql30.includes("array['ALL', 'B', '10'") && sql30.includes("array['ALL', 'A', '1'"));
});
test("SQL: upload validates every label, All sole, bound doctor every key", () => {
  assert.ok(sql30.includes("foreach v_label in array v_labels"));
  assert.ok(sql30.includes("'target_group_invalid'"));
  assert.ok(sql30.includes("'ALL' = any (v_keys) and array_length(v_keys, 1) > 1"));
  assert.ok(sql30.includes("foreach v_key in array v_keys"));
  assert.ok(html.includes("target_group_invalid"), "client maps the refusal to Arabic");
});
test("SQL: open counts proven caller, email hint ignored", () => {
  const oc = sql30.slice(sql30.indexOf("tim_lecture_open_counts("), sql30.indexOf("-- ---- 7)"));
  assert.ok(oc.includes("auth.jwt()") && oc.includes("tim_doctor_sessions"));
  assert.ok(!/lower\(btrim\(coalesce\(p_email/.test(oc), "hint never resolved");
  assert.ok(oc.includes("'forbidden'"));
});
test("SQL: quiz comma scope validator + ANY match + every-token doctor check", () => {
  assert.ok(sql30.includes("^[0-9]{1,2}(,[0-9]{1,2})*$"));
  assert.ok(sql30.includes("string_to_array(q.scope_value, ',')"));
  assert.ok(sql30.includes("foreach v_tok in array string_to_array(v_val, ',')"));
});
test("SQL: verification queries with expected results present", () => {
  assert.ok(sql30.includes("multi_prac_expect_5_9") && sql30.includes("open_counts_hint_expect_forbidden"));
  assert.ok(sql30.includes("pg_get_function_identity_arguments"));
});
