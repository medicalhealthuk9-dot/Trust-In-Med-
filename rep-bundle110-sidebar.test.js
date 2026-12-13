const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs'),vm=require('node:vm');
const js=fs.readFileSync(__dirname+'/tim-cells110.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
const sql=fs.readFileSync(__dirname+'/tim_bundle110_cells.sql','utf8');
test('ONE scroll container: aside hidden, nav only scroller',()=>{
 assert.match(js,/#sidebar\{overflow:hidden!important/);
 assert.match(js,/#sidebar>nav\{[^}]*overflow-y:auto!important/);
 assert.doesNotMatch(js,/#sidebar\{overflow-y:auto/);});
test('children re-homed into nav, top button last inside nav',()=>{
 assert.match(js,/nav\.appendChild\(ch\)/);
 assert.match(js,/tim109-top/);assert.match(js,/tim110-top/);
 assert.match(js,/nav\.lastElementChild!==b/);});
test('scrollAllTop zeroes every ancestor (simulated scrollHeight)',()=>{
 const mk=(h)=>({scrollTop:900,scrollHeight:h,parentElement:null,parentNode:null});
 const nav=mk(4000),aside=mk(800),body=mk(2000);
 nav.parentElement=aside;aside.parentElement=body;
 const btn={scrollTop:0,parentElement:nav,parentNode:nav};
 const sandbox={window:{},document:{documentElement:{scrollTop:500},body:{scrollTop:500},
  getElementById:()=>aside,querySelector:()=>nav,head:{appendChild(){}},
  createElement:()=>({style:{},setAttribute(){}}),addEventListener(){}},
  MutationObserver:function(){this.observe=()=>{};},Element:undefined,console};
 sandbox.window=sandbox;vm.createContext(sandbox);vm.runInContext(js,sandbox);
 sandbox.__tim110.scrollAllTop(btn);
 assert.strictEqual(nav.scrollTop,0);assert.strictEqual(aside.scrollTop,0);
 assert.strictEqual(body.scrollTop,0);assert.strictEqual(sandbox.document.documentElement.scrollTop,0);});
test('no scrollIntoView interference inside sidebar',()=>{
 assert.match(js,/closest\('#sidebar'\)/);assert.match(js,/__tim110/);});
test('cells61-70 labels + SQL90 bogus checks',()=>{
 assert.match(js,/تبديل الصلاحية يطلب رمز/);
 assert.match(js,/المندوب يحذف نتائج جنسه فقط/);
 assert.match(sql,/auth_required \/ forbidden \/ forbidden/);});
test('wiring',()=>{assert.match(idx,/tim-cells110\.js\?v=110/);assert.match(sw,/tim-cells110\.js\?v=110/);});
