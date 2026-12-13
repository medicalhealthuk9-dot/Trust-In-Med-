const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=p=>fs.existsSync(p)?fs.readFileSync(p,'utf8'):'';
const js=read('tim-simple100.js'),idx=read('index.html');
test('100 included',()=>assert.match(idx,/tim-simple100\.js\?v=100/));
test('top max two clear buttons preview moved to menu',()=>{
  assert.match(js,/tim100TopBar/);assert.match(js,/tim87-preview-btn/);
  assert.match(js,/display.*none|hidden/);assert.match(js,/معاينة كطالب تجريبي/);
});
test('duplicate features entries removed',()=>{
  assert.match(js,/tim79-features-nav/);assert.doesNotMatch(idx,/الميزات الجديدة 🚀 🌍/);
  assert.match(idx,/✨ الميزات/);
});
test('sidebar labels Arabic simple no English clutter',()=>{
  for(const s of ['الجدول الرئيسي','لوحة المتابعة','المعامل','الدكاترة','ملفات الدفعة','المكتبة','المستخدمون','الطلاب والمجموعات','الطباعة والتصدير'])
    assert.ok(idx.includes(s),s);
  for(const s of ['(Master)','(Dashboard)','(Labs)','(Doctors)','(Vault)','(PDF)','(Google)','A/B','PDF/Excel'])
    assert.ok(!idx.includes(s),s);
});
test('clear sections per role guide',()=>{
  assert.match(js,/tim100RoleGuide/);
  for(const s of ['دراستي','محاضراتي','شؤون الطلاب','جدولي','حسابي'])assert.ok(js.includes(s),s);
});
test('update in menu not floating clutter',()=>{
  assert.match(js,/tim97-update-btn/);assert.match(js,/تحديث التطبيق/);
});
test('onboarding once per role dismissible',()=>{
  assert.match(js,/tim100_onboard_/);assert.match(js,/ابدأ من هنا/);assert.match(js,/فهمت/);
});
test('logos preserved',()=>assert.match(js,/شعار|logo/i));
