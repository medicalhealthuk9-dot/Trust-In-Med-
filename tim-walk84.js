/* Bundle84 device walkthrough fixes */
(function(){'use strict';
var st=document.createElement('style');st.textContent='body{padding-bottom:150px!important}';document.head.appendChild(st);
function role(){var b=window.__tim68Bridge||window.__tim66Bridge;try{return b&&b.role?b.role():'';}catch(e){return '';}}
function notifPanel(){
 var old=document.getElementById('tim84-notif');if(old){old.remove();return;}
 var offline=!navigator.onLine;
 var box=document.createElement('div');box.id='tim84-notif';box.setAttribute('role','dialog');box.setAttribute('aria-label','مركز الإشعارات');
 box.style.cssText='position:fixed;inset:0;z-index:1460;background:rgba(15,23,42,.6);display:flex;align-items:center;justify-content:center;padding:14px';
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:480px;width:100%;max-height:90dvh;overflow:auto;padding:20px;font-family:inherit">'
 +'<h2 style="font-weight:900;margin:0 0 8px">🔔 مركز الإشعارات</h2>'
 +'<p style="font-size:13px;color:#475569">'+(offline?'📴 دون اتصال — تُعرض آخر نسخة محفوظة، والتنبيهات الجديدة تصل عند عودة الاتصال.':'✅ متصل. تنبيهات التطبيق: التعاميم الجديدة والمحاضرات والنتائج تظهر داخل أقسامها، وشارة غير المقروء على الأقسام.')+'</p>'
 +'<p style="font-size:13px;color:#475569">الإشعارات الفورية على الهاتف '+(('Notification' in window&&Notification.permission==='granted')?'مسموحة في المتصفح.':'غير مفعّلة بعد — فعّلها من الزر بالأسفل إن ظهر.')+'</p>'
 +'<button id="tim84-push" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0">تفعيل الإشعارات الفورية</button>'
 +'<button id="tim84-close" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:8px">إغلاق</button></div>';
 document.body.appendChild(box);
 box.querySelector('#tim84-close').onclick=function(){box.remove();};
 box.querySelector('#tim84-push').onclick=function(){if(window.__timPush67&&window.__timPush67.enable)window.__timPush67.enable();};
}
function tick(){
 // hide raw debug/UUID/internal labels in visible text nodes (light-touch, known patterns)
 document.querySelectorAll('span,div,p').forEach(function(el){
   if(el.children.length===0&&/^(عمق التنقل:|sched-(prac|theo)-)/.test((el.textContent||'').trim()))el.style.display='none';
 });
 // add-student defaults for Rep boys B/10 (girls A/1 by scope text)
 var g=document.getElementById('tim-gu-add-group')||document.getElementById('tim-gu-cloud-group');
 if(g&&!g.value&&role()==='Representative'){g.value=/بنات|A/.test(document.body.innerText.slice(0,4000))?'نظري A · عملي 1':'نظري B · عملي 10';g.placeholder='نظري B · عملي 10';}
 // Vault upload explanatory text once
 var bv=document.getElementById('bv-add-sub-btn');
 if(bv&&!document.getElementById('tim84-vault-note')){
   var n=document.createElement('p');n.id='tim84-vault-note';n.style.cssText='font-size:12px;color:#475569;margin:6px 0';
   n.textContent='رفع ملف إلى ملفات الدفعة: اختر المادة ثم الملف (PDF) وعنوانه — يصل الطلاب بعد المزامنة السحابية، واحفظ نسخة أوفلاين عند الحاجة.';
   bv.parentElement.appendChild(n);
 }
 // loaders: after 8000ms honest offline/cached message
 document.querySelectorAll('div').forEach(function(el){
   if(el.children.length===0&&/^جارٍ التحميل/.test((el.textContent||'').trim())&&!el.dataset.tim84){
     el.dataset.tim84='1';var target=el;
     setTimeout(function(){if(target.isConnected&&/^جارٍ التحميل/.test((target.textContent||'').trim()))
       target.textContent=navigator.onLine?'⚠️ تعذر التحميل — تحقق من الاتصال ثم أعد فتح القسم.':'📴 دون اتصال — تُعرض آخر نسخة محفوظة إن وجدت، وسيُحدَّث عند عودة الاتصال.';},8000);
   }
 });
}
document.addEventListener('click',function(e){
 var b=e.target.closest&&e.target.closest('#tim-push67-btn,[data-tim74="tim-push67-btn"]');
 if(b){e.preventDefault();e.stopImmediatePropagation();notifPanel();}
},true);
setInterval(tick,2500);setTimeout(tick,800);
window.__tim84={notifPanel:notifPanel};
})();
