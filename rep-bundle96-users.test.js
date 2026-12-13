const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
const app=read('tim-app.js');const sql=read('tim_bundle96_users.sql');
// cells21-24: users list Rep / manage Rep / manage Admin / delete Rep.
// Owner rule: Rep = Admin except Settings/colleges; student data stays
// gender-scoped; nobody below SA makes SA (or Admin); every write audited.
test('96 cell21 list Rep: staff rows + own-gender students only, masked links/code dates',()=>{
 assert.ok(sql.includes('tim_google_list_users'),'list rpc');
 assert.ok(sql.includes('tim_google_list_users_jwt'),'jwt list rpc');
 assert.match(sql,/g\.role <> 'Student'[\s\S]{0,300}tim_fix23_student_gender_scope\(g\.linked_student_id\)/,'staff + scoped students');
 assert.match(sql,/case when[\s\S]{0,200}linked_student_id[\s\S]{0,80}end/,'linked id masked for Rep cross-gender');
 assert.match(sql,/code_changed_at[\s\S]{0,120}super|super[\s\S]{0,120}code_changed_at/,'code date SA only');
 // client panel + CSV use the same visibility, not student-only
 assert.match(app,/Bundle96[\s\S]{0,400}\(u\.role \|\| "Student"\) !== "Student"/,'panel staff visible to Rep');
 assert.ok(!app.includes('المندوب يعدّل رقم القيد للطلاب فقط — تغيير الصلاحيات للسوبر أدمن والأدمن'),'no student-only form');
});
test('96 cell22 manage/promote Rep = Admin matrix, gender-scoped, audited',()=>{
 assert.match(app,/function timGoogleManagePermission[\s\S]{0,900}actorRole === "Admin" \|\| actorRole === "Representative"/,'manage perm Rep=Admin');
 assert.match(app,/function timGoogleRoleChangeAllowed[\s\S]{0,900}actorRole === "Admin" \|\| actorRole === "Representative"[\s\S]{0,300}\["Representative", "Student", "Doctor", "Admin"\]/,'promote Rep=Admin');
 assert.ok(!app.includes('if (clean.role !== "Student") return { ok: false, error: "forbidden" };'),'Rep save not student-only');
 assert.match(sql,/p_actor_role in \('Admin', 'Representative'\)/,'server can_manage Rep=Admin');
 assert.match(sql,/tim_google_admin_upsert[\s\S]*rep_scope_mismatch/,'upsert gender guard');
 assert.match(sql,/USER_UPSERT[\s\S]{0,200}actor/,'upsert audit with actor');
});
test('96 cell23 manage Admin: same ceiling, can make Admin, never SA',()=>{
 assert.match(sql,/no_google_super_admin/,'SA never for Google email');
 assert.match(sql,/p_new_role in \('Representative', 'Student', 'Doctor', 'Admin'\)/,'Admin/Rep assign ceiling');
 assert.ok(!/create or replace function public\.tim_set_role_permissions/.test(sql),'settings untouched');
 assert.ok(!/tim_colleges72|tim_batches72/.test(sql),'colleges untouched');
});
test('96 cell24 delete Rep: own-gender student or Representative, never Doctor/Admin/SA/self, audited',()=>{
 assert.match(sql,/tim_delete_user_atomic23[\s\S]*v_target\.role = 'Representative'/,'rep may delete Representative');
 assert.match(sql,/USER_DELETE_ATOMIC/,'delete audit');
 assert.match(app,/Bundle96 delete[\s\S]{0,500}Representative/,'client delete guard');
 // Admin delete stays its separate cell: unchanged Student/Representative ceiling
 assert.match(sql,/v_actor ->> 'kind' = 'admin'[\s\S]{0,160}not in \('Student', 'Representative'\)/,'admin delete unchanged');
});
test('96 sql80 bogus checks fail closed',()=>{
 assert.match(sql,/SQL #80/);
 for(const s of ['list bogus','upsert bogus','delete bogus','can_manage']) assert.ok(sql.includes(s),s);
 assert.ok(sql.includes('bogus-dummy'));
});
