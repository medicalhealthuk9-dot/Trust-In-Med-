const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
const cells=fs.readFileSync(__dirname+'/tim-cells108.js','utf8');
const sql=fs.readFileSync(__dirname+'/tim_bundle108_cells.sql','utf8');
test('41-42 student/doctor own table export csv/xls/pdf',()=>{
 assert.match(cells,/'Student','Doctor'/);assert.match(cells,/text\/csv/);
 assert.match(cells,/vnd\.ms-excel/);assert.match(cells,/window\.print/);});
test('43 reports SA cloud (105 card includes SA)',()=>{
 const c105=fs.readFileSync(__dirname+'/tim-cells105.js','utf8');
 assert.match(c105,/Super Admin/);assert.match(c105,/tim_bundle105_reports105/);});
test('44 whats-new honest delivery label',()=>{
 assert.match(cells,/لا تثبت التسليم/);});
test('45-46 dark/larger scaling',()=>{
 assert.match(cells,/tim-large-text/);assert.match(cells,/theme-dark/);});
test('47 PWA install in drawer, no floating',()=>{
 assert.match(cells,/beforeinstallprompt/);assert.match(cells,/tim106-features/);
 assert.ok(!/position:\s*fixed/.test(cells),'no floating UI 106/107 kept');});
test('48-49 delivery unique devices scoped server',()=>{
 assert.match(sql,/tim_bundle108_delivery108/);assert.match(sql,/count\(distinct o\.device_hash\)/);
 assert.match(sql,/forbidden/);assert.match(sql,/'doctor'/);});
test('50 A5 missing scope fail-closed explicit ALL client',()=>{
 assert.match(sql,/scope_required108/);assert.match(app,/108 explicit ALL/);});
test('wiring',()=>{assert.match(idx,/tim-cells108\.js\?v=108/);assert.match(sw,/tim-cells108\.js\?v=108/);});
test('sidebar scroll up/down touch',()=>{
 const css=fs.readFileSync(__dirname+'/tim-style.css','utf8');
 assert.match(css,/#sidebar\{height:100dvh/);assert.match(css,/#sidebar nav\{[^}]*min-height:0/);
 assert.match(css,/overscroll-behavior:contain/);assert.match(css,/touch-action:pan-y/);});
