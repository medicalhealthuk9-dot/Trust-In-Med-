const fs=require('fs'),assert=require('assert');const app=fs.readFileSync('tim-app.js','utf8');
assert.match(app,/timS117PanelHtml/);assert.match(app,/اليوم —/);assert.match(app,/غدًا —/);
assert.match(app,/data-s117-day/);assert.match(app,/data-s117-edit/);assert.match(app,/data-s117-del/);
assert.match(app,/أدوات متقدمة/);assert.match(app,/timS117Publish/);assert.match(app,/__timPush67\.notify/);
assert.match(app,/المندوب\/المندوبة والأدمن متساويان في الجدول/);
assert.match(app,/حذف ونشر/);assert.match(app,/timS117Bind\(\);/);
console.log('bundle117 12/12');
