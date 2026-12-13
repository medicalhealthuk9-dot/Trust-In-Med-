const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=p=>fs.existsSync(p)?fs.readFileSync(p,'utf8'):'';
const idx=read('index.html'),simple=read('tim-simple100.js');
test('101 simple100 no longer loaded or active',()=>{
  assert.doesNotMatch(idx,/tim-simple100\.js/);
  assert.doesNotMatch(simple,/tim100TopBar|tim100-onboard|tim100-extras/);
});
test('101 pre-100 design labels restored',()=>{
  for(const s of ['✨ الميزات الجديدة 🚀 🌍','التنظيم والجداول','الجدول الرئيسي (Master)','تقدم المجموعات الـ19','الموارد والإدارة','لوحة التحكم (Dashboard)','إدارة المعامل (Labs)','إدارة الدكاترة (Doctors)','التصدير والنظام','الطباعة وتصدير PDF/Excel','المنصة الأكاديمية المتكاملة','ملخصات وملفات الدفعة (Vault)','بوابة الطالب (محاضرات غداً)','بوابة الدكتور (تحضير غداً)','المكتبة الأكاديمية (PDF)','المستخدمون (Google)','الطلاب والمجموعات A/B','مركز التقارير الشاملة'])
    assert.ok(idx.includes(s),s);
});
test('101 bundle99 fixes kept',()=>{
  assert.match(idx,/tim-walk99\.js\?v=104/);
  assert.match(read('tim-walk99.js'),/empty_qr|empty_seat|tim99/);
});
