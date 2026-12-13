const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const org=fs.readFileSync(__dirname+'/tim-organize74.js','utf8');
test('82 Rep is admin-like except settings/colleges/rotation',()=>{
 assert.match(app,/actorRole === "Representative"[\s\S]{0,300}\["Representative", "Student", "Doctor", "Admin"\]/);
 assert.match(app,/canEditRows = ui\.role === "Admin" \|\| ui\.role === "Super Admin" \|\| ui\.role === "Representative"/);
 assert.match(org,/isAdmin79[\s\S]{0,120}Representative/);
 assert.match(org,/tim72-btn[\s\S]{0,80}saOnly|saOnly[\s\S]{0,80}tim72-btn/);
 const sql=fs.readFileSync(__dirname+'/tim_bundle82_rep_admin.sql','utf8');
 for(const f of ['tim_bundle76_admin76','tim_bundle77_health77','tim_doctor_save_all23','tim_google_admin_upsert','tim_bundle65_delete_all_results65','tim_bundle76_honor76']) assert.ok(sql.includes(f),f);
 assert.match(sql,/'rep'/);
 assert.ok(!/create or replace function public\.tim_set_codes/.test(sql),'rotation stays SA');
 assert.match(sql,/rep bogus|admin76 bogus/);
});
