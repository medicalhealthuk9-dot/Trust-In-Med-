const fs=require('fs'),assert=require('assert');const app=fs.readFileSync('tim-app.js','utf8'),up=fs.readFileSync('tim-update97.js','utf8');
assert.match(app,/اكتب المادة أولًا — لم يُحفظ شيء/);assert.match(app,/aria-invalid/);
assert.match(app,/بدون تعارضات — الجدول سليم/);assert.match(app,/_confCount118/);
assert.match(app,/118 day mismatch/);assert.match(app,/مسجلة يوم/);
assert.match(app,/لم تُفتح طباعة فارغة/);assert.match(app,/لم يُنشأ Excel فارغ/);assert.match(app,/لم يُنشأ PDF فارغ/);
assert.match(up,/118 always visible/);assert.match(up,/جارٍ التحديث/);
assert.match(app,/لا بطاقات بعد/);assert.match(app,/s117Adv\?"open"/);assert.match(app,/ui\.s117Adv=adv\.open/);
console.log('bundle118 13/13');
