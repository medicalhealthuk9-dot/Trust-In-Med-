const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const walk=fs.readFileSync(__dirname+'/tim-walk84.js','utf8');
const push=fs.readFileSync(__dirname+'/tim-push67.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sql=fs.existsSync(__dirname+'/tim_bundle92_ann_delivery.sql')?fs.readFileSync(__dirname+'/tim_bundle92_ann_delivery.sql','utf8'):'';
test('student reader accepts restored device-session proof linked to reg',()=>{
  assert.match(sql,/tim_ann_my_proof/);
  assert.match(sql,/timdev_/);
  assert.match(sql,/tim_device_sessions/);
  assert.match(sql,/linked_student_id/);
  assert.match(sql,/ann proof bogus/);
  assert.match(sql,/ann proof null/);
});
test('announcement fetch passes device token when personal code absent',()=>{
  assert.match(app,/tim92AnnProof/);
  assert.match(app,/p_code: tim92AnnProof\(pc\)/);
  assert.match(walk,/tim92DeviceProof/);
});
test('auth-required is honest, never fake empty announcements',()=>{
  assert.match(app,/authRequired92/);
  assert.match(app,/اربط حسابك برقم القيد/);
  assert.match(walk,/سجّل دخولك كطالب مربوط برقم القيد/);
});
test('push trigger matches real announcement success toast',()=>{
  // Bundle128: direct scoped hook after cloud-verified announcement,
  // replacing the toast-text observer that broadcast to ALL.
  const app=fs.readFileSync('tim-app.js','utf8');
  assert.ok(app.includes('tim128Notify("📢 تعميم جديد",title,[scope])'));
  assert.ok(!push.includes('MutationObserver'));
});
test('bundle92 assets versioned',()=>{
  assert.match(idx,/tim-walk84\.js\?v=107/);
  assert.match(idx,/tim-push67\.js\?v=128/);
});
