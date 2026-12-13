const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const sql=fs.existsSync(__dirname+'/tim_bundle98_rep_admins.sql')?fs.readFileSync(__dirname+'/tim_bundle98_rep_admins.sql','utf8'):'';
test('98 Rep can add Admin by email, never SA',()=>{
 assert.match(app,/tim-gu-add-admin-form/);
 assert.match(app,/إضافة مشرف جديد بالإيميل/);
 assert.match(app,/actorRole === "Admin" \|\| actorRole === "Representative"[\s\S]{0,220}"Admin"/);
 assert.match(sql,/p_actor_role in \('Admin','Representative'\)[\s\S]{0,300}'Admin'/);
 assert.match(sql,/can_manage rep->admin/);
 assert.match(sql,/can_manage rep->sa/);
});
test('98 existing Admin Doctor SA targets stay protected',()=>{
 assert.match(app,/tRole === "Doctor" \|\| tRole === "Admin"/);
 assert.match(sql,/p_target_role in \('Super Admin','Doctor','Admin'\) then return false/);
});
test('98 Rep schedule publish edit paths present, settings SA only',()=>{
 assert.match(app,/tim_rep_publish_schedule_bundle/);
 assert.match(app,/tim_rep_publish_schedule_scope/);
 assert.match(app,/نشر الجدول للطلاب/);
 assert.doesNotMatch(app,/Representative[^\n]{0,80}settings:\s*true/);
});
test('98 audit on admin add',()=>{
 assert.match(app,/ADD_ADMIN98|إضافة مشرف/);
 assert.match(sql,/USER_UPSERT|audit/i);
});
