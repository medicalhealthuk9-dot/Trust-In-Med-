const fs=require('fs'),assert=require('assert');
const s=fs.readFileSync('tim-fix124.js','utf8'),h=fs.readFileSync('index.html','utf8');
['tim124-antiflicker','tim124-affairs','emptyPills','tim-role-switch-btn','صلاحيتك:','badgesReal','emptyDrawer','tim124IsTest','تعذّر فتح الملف','tim124GroupLabel','CONTROL_FLAGS','tim124HealthLabel','never repaint under the finger','__123ok'].forEach(x=>assert((s+h).includes(x),x));
assert(h.includes('tim-fix124.js?v=124'));
['tim-fix120.js','tim-fix121.js'].forEach(f=>assert(!fs.readFileSync(f,'utf8').includes('setInterval(run'),'interval repaint '+f));
console.log('bundle124 ok');
