// Fix 52 — student attendance properties (SA/Admin/Rep only).
// Simulation only: source assertions, not phone proof.
"use strict";
const test = require("node:test"), assert = require("node:assert/strict"),
  fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const R = __dirname;
const app = fs.readFileSync(path.join(R, "tim-app.js"), "utf8");
const sql = fs.readFileSync(path.join(R, "tim_fix52_rep_attendance_control.sql"), "utf8");

test("52A-1 panel exists, gated SA/Admin/Rep only", () => {
  assert.match(app, /function timAttStudentPropsHtml52/);
  assert.match(app, /\["Super Admin", "Admin", "Representative"\]\.indexOf\(ui\.role\)/);
  assert.match(app, /خصائص حضور الطالب — للسوبر أدمن والأدمن والمندوب فقط/);
  // Doctor/Student never in the allowed list of this panel
  const gate = app.match(/function timAttPropAllowed52\(\) \{[^}]+\}/)[0];
  assert.ok(!/Doctor|Student/.test(gate), gate);
});

test("52A-2 Rep gender-scoped, scopeless sees nobody", () => {
  assert.match(app, /timFix19MyRepScope19\(\)/);
  assert.match(app, /if \(!scope\) return \[\];/);
  assert.match(app, /timTheoLetterFor\(s\.gender, s\.group\) === theo/);
});

test("52A-3 per-subject counts + per-sheet toggle + cloud save verify", () => {
  assert.match(app, /حضر \$\{b\.present\} من \$\{b\.held\}/);
  assert.match(app, /data-timatt-prop-set52/);
  assert.match(app, /timAttSaveSheetRpc\(code, sheet, payload\)/);
  assert.match(app, /timAttVerifyCloudSave\(sheet, payload\)/);
  assert.match(app, /يرى الطالب التحديث في «ملخص حضوري»/);
});

test("52A-4 student data edit via scoped cloud RPCs, no inline handlers", () => {
  assert.match(app, /tim_rep_set_roster_override/);
  assert.match(app, /timAttOverrideRpc\(code, action, data\)/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app), "inline handler");
  new vm.Script(app);
});

test("52A-5 SQL #52 flips rep flag + scoped Rep roster RPC + refusals", () => {
  assert.match(sql, /rep_can_mark = true/);
  assert.match(sql, /create or replace function public\.tim_rep_set_roster_override/);
  assert.match(sql, /rep_scope_mismatch/);
  assert.match(sql, /tim_fix22_rep_actor\(\)/);
  assert.match(sql, /must_refuse/);
  // NULL-gate rule: no bare NOT IN on nullable role
  assert.ok(!/v_role not in/.test(sql));
});
