// Fix 54 — details overlay in place + auto-load sheets + stale update.
// Simulation only: source assertions, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
test("54-1 details opens overlay in place, no view jump to top panel",()=>{
  assert.match(app,/timAttProp52\.open54 = true/);
  assert.match(app,/id="timatt-prop-overlay54"/);
  assert.match(app,/fixed inset-0 z-\[120\]/);
  assert.ok(!/function timAttOpenStudentDetails53\(key\) \{[^}]*ui\.activeView = "attendance-sheets"/s.test(app));
});
test("54-2 close returns to same row, backdrop + back close",()=>{
  assert.match(app,/function timAttCloseStudentDetails54\(\)/);
  assert.match(app,/data-timatt-student-details53=.*scrollIntoView/s);
  assert.match(app,/timatt-prop-close54/);
});
test("54-3 attendance entry auto-loads cloud sheets, honest loading, no manual refresh",()=>{
  assert.match(app,/timAttAutoLoadSheets54\(\)/);
  assert.match(app,/جارٍ جلب الكشوفات من السحابة/);
  assert.match(app,/sheetsFetchedOk/);
});
test("54-4 stale client prompts reload on new build promptly",()=>{
  assert.match(app,/timCheckForUpdate\(true\); \}, 2000\)/);
  assert.match(app,/timShowUpdateBanner\(remoteId\)/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app));
  new vm.Script(app);
});
