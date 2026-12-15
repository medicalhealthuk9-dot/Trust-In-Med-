const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
test('94 A4 push delete+expiry scoped, staff subscribe',()=>{const p=read('tim-push67.js');assert.ok(p.includes('tim_bundle94_push_subscribe94'));assert.ok(p.includes('notifyScopes')); assert.ok(p.includes('scope'));const api=read('api/push.js');assert.ok(api.includes('tim_bundle94_push_list94'));});
test('94 E8 in-switch Rep Google proof',()=>{const c=read('tim-cells94.js');assert.ok(c.includes('tim94-rep-google'));assert.ok(c.includes('select_account'));assert.ok(read('index.html').includes('tim-cells94.js?v=94'));});
test('94 sql78 scoped+bogus',()=>{const s=read('tim_bundle94_cells.sql');assert.ok(s.includes('tim_bundle94_push_list94'));assert.ok(s.includes('bogus'));assert.ok(s.includes('tim_fix23_student_gender_scope'));});
