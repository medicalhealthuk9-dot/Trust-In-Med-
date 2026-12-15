const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const fix=fs.readFileSync('tim-fix120.js','utf8');const sql=fs.readFileSync('tim_bundle120_entry.sql','utf8');const idx=fs.readFileSync('index.html','utf8');
global.window={};global.document={readyState:'complete',querySelectorAll:()=>[],getElementById:()=>null,documentElement:{}};global.MutationObserver=class{observe(){}};global.localStorage={getItem:()=>null,setItem:()=>{}};
eval(fix.replace("setInterval(run,3000);",""));
test('120 new/unknown email student only',()=>{assert.equal(window.tim120EntryRole('',true),'Student');assert.equal(window.tim120EntryRole('Admin',false),'Student');assert.equal(window.tim120EntryRole('Super Admin',true),'Student');assert.equal(window.tim120EntryRole('Representative',true),'Representative');});
test('120 admin surfaces hidden non-staff',()=>{assert.match(fix,/tim68-sa-btn/);assert.match(fix,/إدارتي/);assert.match(idx,/tim-fix120\.js\?v=120/);});
test('120 SQL jwt required new student',()=>{assert.match(sql,/v_jwt is null/);assert.match(sql,/'Student'/);assert.match(sql,/forbidden/);});
