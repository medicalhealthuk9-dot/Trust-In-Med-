const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const js=fs.readFileSync(__dirname+'/tim-cells109.js','utf8');
const sql=fs.readFileSync(__dirname+'/tim_bundle109_cells.sql','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
const org=fs.readFileSync(__dirname+'/tim-organize74.js','utf8');
test('sidebar one scroll container no anchoring top button',()=>{
 assert.match(js,/#sidebar\{overflow-y:auto!important/);
 assert.match(js,/overflow-anchor:none/);assert.match(js,/tim109-top/);
 assert.match(js,/أعلى القائمة الرئيسية/);});
test('open menu no auto scrollIntoView',()=>{
 assert.doesNotMatch(org,/tim106-features'\);if\(f\)f\.scrollIntoView/);
 assert.match(org,/109: no auto-scroll/);});
test('51-54 code weak hint',()=>{assert.match(js,/رمز قصير/);assert.match(js,/لا تشارك/);});
test('55 return wording',()=>{assert.match(js,/مرحبا بعودتك/);});
test('56-58 results preview client+server',()=>{
 assert.match(js,/فحص المعاينة/);assert.match(sql,/results_preview109/);
 assert.match(sql,/duplicate_regs/);assert.match(sql,/score_over_100/);});
test('59 whatsnew 60 tenant',()=>{
 assert.match(js,/آخر المستجدات/);assert.match(sql,/tenant109/);
 assert.match(sql,/tim_batches72/);});
test('wiring',()=>{assert.match(idx,/tim-cells109\.js\?v=109/);assert.match(sw,/tim-cells109\.js\?v=109/);});
