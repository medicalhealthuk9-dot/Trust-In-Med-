/* Bundle138 EN for universities panel + roster organizer. */
(function(){'use strict';
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
var D={'الجامعات والكليات والدفعات':'Universities, colleges and batches','✕ إغلاق':'✕ Close','إغلاق':'Close',
'إدارة المشرف العام':'Super Admin management','إضافة جامعة ✓':'Add university ✓','إضافة كلية في الجامعة ✓':'Add college ✓',
'إضافة دفعة ✓':'Add batch ✓','إنشاء جامعة بنظام كامل':'Create a full university system','إنشاء بنظام كامل 🏛️':'Create full system 🏛️',
'نسبة طالب لنطاقه':'Assign a student to a scope','نسبة الطالب ✓':'Assign student ✓','مستوى/ترم ومجموعات دفعة':'Level/term and batch groups',
'إضافة مستوى/ترم ✓':'Add level/term ✓','إضافة مجموعة ✓':'Add group ✓','الجامعة':'University','الكلية':'College','أول دفعة (مثال: الدفعة 1)':'First batch (e.g. Batch 1)',
'رقم قيد الطالب':'Student registration number','مجموعة نظرية (مثال: B)':'Theory group (e.g. B)','مجموعة عملية (مثال: 17)':'Practical group (e.g. 17)',
'اسم جامعة جديدة (مثال: جامعة صنعاء)':'New university name','اسم كلية داخل الجامعة المختارة':'College name in selected university',
'اسم دفعة جديدة (مثال: الدفعة 12)':'New batch name (e.g. Batch 12)','الجامعة التي ستضاف الكلية داخلها':'University for the new college',
'الكلية التي ستضاف الدفعة داخلها':'College for the new batch','دفعة الطالب':'Student batch','الدفعة للمستوى والمجموعات':'Batch for level and groups',
'اسم المستوى/الترم (مثال: المستوى الثاني — الترم الثاني)':'Level/term name','مجموعة نظرية':'Theory group','مجموعة عملية':'Practical group',
'أولاد':'Boys','بنات':'Girls','مختلط':'Mixed','جارٍ تحميل نطاقك…':'Loading your scope…','نطاقك:':'Your scope:',
'منظّم الكشوف':'Roster organizer','إرسال الكشف':'Send roster','مراجعة التنظيم والمشاكل':'Review organization and problems','تأكيد الحفظ':'Confirm save',
'اختر ملفًا':'Choose a file','الصق الكشف هنا':'Paste the roster here','تنظيم الكشف':'Organize roster','حفظ في السحابة':'Save to cloud','تراجع':'Undo',
'طلاب':'Students','نتائج':'Results','حضور':'Attendance','دكاترة':'Doctors','جديد':'New','تحديث':'Updated','بلا تغيير':'Unchanged','غائب':'Absent',
'مشاكل':'Problems','لا مشاكل':'No problems','تصدير':'Export','طباعة':'Print','إلغاء':'Cancel','رجوع':'Back','التالي':'Next','السابق':'Previous'};
function tr138(s){var out=String(s||'');Object.keys(D).sort(function(a,b){return b.length-a.length;}).forEach(function(k){out=out.split(k).join(D[k]);});return out;}
function paint(box){if(!box||!en())return;box.setAttribute('dir','ltr');
 var w=document.createTreeWalker(box,NodeFilter.SHOW_TEXT);var n;while((n=w.nextNode())){var t=tr138(n.nodeValue);if(t!==n.nodeValue)n.nodeValue=t;}
 box.querySelectorAll('[placeholder],[aria-label],[title]').forEach(function(e){['placeholder','aria-label','title'].forEach(function(a){if(e.getAttribute(a))e.setAttribute(a,tr138(e.getAttribute(a)));});});
 box.querySelectorAll('div').forEach(function(e){if(e.style.textAlign==='right')e.style.textAlign='left';});}
function wrap(name,id){var o=window[name];if(!o||o.__138)return;var orig=o.open;o.open=async function(){var r=await orig.apply(o,arguments);paint(document.getElementById(id));setTimeout(function(){paint(document.getElementById(id));},600);return r;};o.__138=1;}
var tries=0;(function boot(){wrap('__tim131','tim131-box');wrap('__tim133','tim133-box');if(++tries<20)setTimeout(boot,400);})();
window.tim138Translate=tr138;window.__tim138={paint:paint};
})();
