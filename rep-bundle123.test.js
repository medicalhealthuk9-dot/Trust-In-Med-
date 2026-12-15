const fs=require('fs'),assert=require('assert');
const s=fs.readFileSync('tim-fix123.js','utf8'),h=fs.readFileSync('index.html','utf8');
['tim123Title','تعميم بدون عنوان','tim123IsEmptyText','badges','تبديل الصلاحية','كل الأيام','حذف بيانات الاختبار','أرقام قيد مكررة','tim123En','املأ الحقول المطلوبة'].forEach(x=>assert(s.includes(x),x));
assert(h.includes('tim-fix123.js?v=123'));
console.log('bundle123 ok');
