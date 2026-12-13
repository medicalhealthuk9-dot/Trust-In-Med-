// Fix 55 — attendance auto-load root: identity-keyed fetch.
// Simulation only: extracted logic + source assertions, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
function extract(name){const i=app.indexOf("function "+name+"(");assert.ok(i>=0,name);let d=0,j=app.indexOf("{",i);for(let k=j;k<app.length;k++){if(app[k]==="{")d++;if(app[k]==="}"){d--;if(!d)return app.slice(i,k+1);}}throw new Error(name);}
test("55-1 entry sequence: student empty fetch then Rep entry forces cloud fetch",()=>{
  const calls=[];let timers=[];
  const ctx={console,Date,setTimeout:(f,ms)=>{timers.push([f,ms]);return timers.length;},
    ui:{role:"Student",activeView:"student-portal"},
    timAttState:{sheets:[],sheetsFetchedOk:true,sheetsFetchedFor55:"Student|",fetchingSheets:false,lastSheetFetchAt:Date.now(),sheetsError:""},
    timFix19MyRepScope19:()=>"boys",
    timAttFetchSheets:(force)=>{calls.push(force);},
    timAttFetchOverrides:()=>{}};
  vm.createContext(ctx);
  vm.runInContext("let timAttAutoFetchAt54=0;let timAttAutoRetry55=0;\n"+extract("timAttIdentityKey55")+"\n"+extract("timAttAutoLoadSheets54"),ctx);
  // Owner sequence: personal page first (empty student fetch ok),
  // Rep auto-activates, opens attendance within throttle window.
  ctx.ui.role="Representative";ctx.ui.activeView="attendance-sheets";
  vm.runInContext("timAttAutoLoadSheets54(true)",ctx);
  assert.deepEqual(calls,[true],"entry must force, not throttled fetch(false)");
});
test("55-2 failed fetch schedules retry while on attendance view",()=>{
  const calls=[];let timers=[];
  const ctx={console,Date,setTimeout:(f,ms)=>{timers.push(f);return 1;},
    ui:{role:"Representative",activeView:"attendance-sheets"},
    timAttState:{sheetsFetchedOk:false,sheetsFetchedFor55:"",fetchingSheets:false,lastSheetFetchAt:0,sheetsError:"x"},
    timFix19MyRepScope19:()=>"boys",
    timAttFetchSheets:(f)=>calls.push(f),timAttFetchOverrides:()=>{}};
  vm.createContext(ctx);
  vm.runInContext("let timAttAutoFetchAt54=0;let timAttAutoRetry55=0;\n"+extract("timAttIdentityKey55")+"\n"+extract("timAttAutoLoadSheets54"),ctx);
  vm.runInContext("timAttAutoLoadSheets54(true)",ctx);
  assert.deepEqual(calls,[true]);assert.equal(timers.length,1,"retry scheduled");
  timers[0]();assert.deepEqual(calls,[true,true],"retry forces again");
});
test("55-3 fetch success stamps identity; entry transition wired; no false zero totals",()=>{
  assert.match(app,/sheetsFetchedFor55 = _idKey55/);
  assert.match(app,/timAttPrevView55 !== ui\.activeView/);
  assert.match(app,/timAttAutoLoadSheets54\(true\)/);
  assert.match(app,/جارٍ جلب الكشوفات من السحابة… لا أعداد بعد/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app));
  new vm.Script(app);
});
