// Fix 57 — unify student details: «كم حضر كل طالب؟» totals list
// opened a read-only record BELOW the full list; every details
// entry must open the same in-place overlay خصائص حضور الطالب
// (edit + cloud save, SA/Admin/Rep scope). Simulation only.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
test("57-1 totals row uses overlay details entry with student key",()=>{
  const totals=app.slice(app.indexOf("function timAttSheetsPortalTotalsHtml"),app.indexOf("// FIX 52"));
  assert.match(totals,/data-timatt-student-details53="\$\{esc\(r\.key\)\}"/);
  assert.match(totals,/👤 التفاصيل/);
  assert.ok(!/data-timatt-sheets-student/.test(totals),"no below-list entry left in totals");
});
test("57-2 no below-list student record remains anywhere",()=>{
  assert.ok(!/data-timatt-sheets-student/.test(app));
  assert.ok(!/studentReg/.test(app),"studentReg below-list state removed");
  assert.ok(!/سجل \$\{esc\(selStudent\.name\)\}/.test(app));
});
test("57-3 portal binds overlay entry incl. after search re-render",()=>{
  const bind=app.slice(app.indexOf("function bindTimAttSheetsPortalStudentRows"),app.indexOf("function bindTimAttSheetsPortalEvents"));
  assert.match(bind,/\[data-timatt-student-details53\]/);
  assert.match(bind,/timAttOpenStudentDetails53\(b\.getAttribute\("data-timatt-student-details53"\)\)/);
  assert.match(app,/bindTimAttSheetsPortalStudentRows\(\);/);
});
test("57-4 overlay is the edit+cloud panel, scope-gated, close returns to row",()=>{
  assert.match(app,/function timAttOpenStudentDetails53\(key\)/);
  assert.match(app,/timAttProp52\.open54 = true/);
  assert.match(app,/timAttPropStudents52\(\)\.some\(s => s\.key === key\)/);
  assert.match(app,/حفظ التعديلات ورفعها إلى السحابة/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app));
  new vm.Script(app);
});
