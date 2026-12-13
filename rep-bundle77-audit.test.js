const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
test('77 audit center + staff queues + storage',()=>{
 const js=read('tim-audit77.js'),sql=read('tim_bundle77_audit.sql'),org=read('tim-organize74.js'),idx=read('index.html');
 assert.match(js,/tim_bundle77_health77/);assert.match(js,/10GB|١٠/);assert.match(js,/طابور المقالي/);
 assert.match(js,/tim_bundle75_office_add75/);assert.match(js,/tim_bundle76_essay_mark76/);
 assert.match(js,/tim_bundle77_support_reply77/);assert.match(js,/ترقية الدفعة/);
 assert.match(sql,/tim_bundle77_health77/);assert.match(sql,/pg_total_relation_size/);
 assert.match(sql,/batch_id73 is null/);assert.match(sql,/forbidden/);assert.match(sql,/auth_required/);
 assert.match(org,/tim76-btn/);assert.match(org,/tim77-btn/);
 assert.match(idx,/tim-audit77\.js/);
});
test('77 no fake success',()=>{const js=read('tim-audit77.js');assert.match(js,/SQL #69/);assert.doesNotMatch(js,/نجاح وهمي|fake success/i);});
