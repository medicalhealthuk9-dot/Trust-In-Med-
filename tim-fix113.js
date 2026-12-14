/* Bundle113 deep hidden fix overlay: spaces/typo/Aden date/vault honest/users label. */
(function(){'use strict';
var MAP={'ماده الامانه الطبية':'مادة الأمانة الطبية','نتائجالعيال':'نتائج العيال','حذفنتائجك':'حذف نتائجك','ينشرالجدول':'ينشر الجدول','Choose File':'اختر ملفًا','No file chosen':'لم يُختر ملف'};
function aden(){try{return new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Aden',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}catch(e){return new Date().toISOString().slice(0,10);}}
function fixText(n){var t=n.nodeValue;if(!t)return;var o=t;
 for(var k in MAP)o=o.split(k).join(MAP[k]);
 o=o.replace(/النسخة:([0-9a-f]{6,})/g,'النسخة: $1').replace(/(\d)Groups/g,'$1 مجموعة').replace(/(\d)محاضرة/g,'$1 محاضرة')
    .replace(/عملي(\d+):/g,'عملي $1:').replace(/(202\d-\d\d-\d\d \d\d:\d\d)ينتهي/g,'$1 — ينتهي')
    .replace(/🔔تحديث/g,'🔔 تحديث').replace(/المستخدمون (\d+)(?!\s*\()/g,'المستخدمون $1 (حسابات Google المسجلة)');
 if(o!==t)n.nodeValue=o;}
function walk(root){var w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);var a=[];while(w.nextNode())a.push(w.currentNode);a.forEach(fixText);
 root.querySelectorAll&&root.querySelectorAll('input[type="date"]').forEach(function(i){if(!i.value)i.value=aden();});
 /* vault honest empty */
 root.querySelectorAll&&root.querySelectorAll('button').forEach(function(b){
  if(/حفظ.*دون اتصال|حفظ.*أوفلاين/.test(b.textContent)&&!b.dataset.tim113){b.dataset.tim113='1';
   b.addEventListener('click',function(){setTimeout(function(){if(/0\s*ملف|لا توجد ملفات/.test(document.body.textContent)&&typeof window.showToast==='function')window.showToast('لا توجد ملفات لحفظها دون اتصال بعد.','warning');},50);},true);}});}
var busy=false;function run(){if(busy)return;busy=true;try{walk(document.body);}catch(e){}busy=false;}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__tim113t);window.__tim113t=setTimeout(run,300);}).observe(document.documentElement,{childList:true,subtree:true});
window.tim113AdenDate=aden;
})();
