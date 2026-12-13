const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const tenant=fs.readFileSync('tim-tenant72.js','utf8'),index=fs.readFileSync('index.html','utf8');
const sql=fs.existsSync('tim_bundle83_defects.sql')?fs.readFileSync('tim_bundle83_defects.sql','utf8'):'';
test('colleges locked non-SA client',()=>{assert.match(tenant,/tim83-locked/);assert.match(tenant,/role\(\)!=='Super Admin'/);assert.match(tenant,/🔒 إضافة كلية أو دفعة للمشرف العام فقط/);});
test('list72 requires SA code',()=>{assert.match(tenant,/tim_bundle72_list72',\{p_code:/);assert.match(sql,/tim_bundle72_list72\(p_code text\)/);assert.match(sql,/drop function if exists public\.tim_bundle72_list72\(\)/);});
test('promote SA only + college gates reasserted',()=>{assert.match(sql,/promote.*super|super.*promote/is);for(const f of['college_add72','batch_add72','provision73','assign72'])assert.match(sql,new RegExp(f));});
test('tenant legacy guard',()=>{assert.match(sql,/tim83_batch_guard/);assert.match(sql,/batch_id73 is not distinct from/);});
test('perf defer feature scripts',()=>{for(const s of['tim-a11y66','tim-push67','tim-control68','tim-study69','tim-cards70','tim-integrate71','tim-tenant72','tim-roadmap75','tim-batch76','tim-audit77','tim-organize74'])assert.match(index,new RegExp(s+'[^>]*defer'));});
test('push prep honest',()=>{assert.ok(fs.existsSync('PUSH-VAPID-PREP.md'));});
