// Fix 53 — details button beside every student in attendance sheet.
// Simulation only: source assertions, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
test("53-1 sheet row has tappable name + details button gated SA/Admin/Rep",()=>{
  assert.match(app,/data-timatt-student-details53="\$\{esc\(st\.key\)\}"/);
  assert.match(app,/👤 التفاصيل/);
  assert.match(app,/timAttPropAllowed52()/);
});
test("53-2 handler opens props preloaded, scope-checked, preserves sheet",()=>{
  assert.match(app,/function timAttOpenStudentDetails53\(key\)/);
  assert.match(app,/timAttPropStudents52\(\)\.some\(s => s\.key === key\)/);
  assert.match(app,/timAttProp52\.returnView53 = ui\.activeView/);
  assert.match(app,/timAttProp52\.open54 = true/); // Fix54 overlay in place supersedes view jump
  assert.match(app,/querySelectorAll\("\[data-timatt-student-details53\]"\)/);
});
test("53-3 back returns to sheet, large touch target, no inline handlers",()=>{
  assert.match(app,/رجوع إلى الكشف/);
  assert.match(app,/min-h-\[44px\]/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app));
  new vm.Script(app);
});
