const fs=require('fs'),assert=require('assert');const app=fs.readFileSync('tim-app.js','utf8');const sql=fs.readFileSync('tim_bundle114_manduba.sql','utf8');
assert.match(app,/إضافة مندوبة البنات بالإيميل/);assert.match(app,/نفس صلاحيات المندوب كاملة/);assert.match(app,/نظري A \+ عملي 1–9/);
assert.match(app,/repScope: "girls"/);assert.match(app,/ADD_MANDUBA114/);assert.match(app,/مقعد المندوبة مشغول/);
assert.match(app,/"مندوبة" : \(roleLabel/);assert.match(app,/المندوبة/);
assert.match(sql,/tim_bundle114_manduba_seat114/);assert.match(sql,/rep_scope='girls'/);
console.log('bundle114 10/10');
