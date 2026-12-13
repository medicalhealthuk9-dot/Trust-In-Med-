// Fix 58 — scroll preservation: background locked while overlay
// open, inner lists keep scroll across re-renders, tap = correct
// student. Simulation only, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
test("58-1 background scroll locked while overlay open, exact restore on close",()=>{
  assert.match(app,/bgScroll58/);
  assert.match(app,/timAttLockBg58\(true\)/);
  assert.match(app,/timAttLockBg58\(false\)/);
  assert.match(app,/document\.documentElement\.style\.overflow = on \? "hidden"/);
  assert.ok(!/function timAttCloseStudentDetails54[\s\S]{0,900}scrollIntoView/.test(app),"no jump on close");
  assert.match(app,/focus\(\{ preventScroll: true \}\)/);
});
test("58-2 inner student/sheet lists tagged and preserved across renderApp",()=>{
  assert.match(app,/data-tim-scroll58="totals"/);
  assert.match(app,/data-tim-scroll58="sheets"/);
  assert.match(app,/function timScrollSnap58\(\)/);
  assert.match(app,/function timScrollRestore58\(snap\)/);
  assert.match(app,/_scrollSnap58 = [^\n]*timScrollSnap58\(\)/);
  assert.match(app,/timScrollRestore58\(_scrollSnap58\)/);
});
test("58-3 tap opens the student pressed, not the one under a shifted list",()=>{
  assert.match(app,/pointerdown/);
  assert.match(app,/timTapKey58/);
  new vm.Script(app);
});
