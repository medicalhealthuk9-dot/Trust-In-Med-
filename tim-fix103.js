(function(){'use strict';
// prof not defined guard: some inline/legacy handlers reference bare prof
try{if(typeof window.prof==='undefined')Object.defineProperty(window,'prof',{configurable:true,get:function(){return (window.extState&&window.extState.studentProfile)||{};}});}catch(e){window.prof={};}
var MAP={'Master Schedule':'الجدول الرئيسي','Dashboard':'لوحة المتابعة','Labs':'المعامل','Doctors':'الدكاترة','Vault':'ملفات الدفعة','Print Selected':'طباعة المحدد','Choose File':'اختر ملفًا','Cancelled':'ملغاة','Progress':'التقدم','Students':'الطلاب','Reports':'التقارير','ينشرالجدول':'ينشر الجدول','نتائجالعيال':'نتائج العيال','حذفنتائجك':'حذف نتائجك','ماده الامانه الطبية':'مادة الأمانة الطبية'};
function isEn112(){try{return localStorage.getItem('tim111_lang')==='en'||document.documentElement.lang==='en';}catch(e){return false;}}
function spacing(s){var o=s;if(!isEn112())Object.keys(MAP).forEach(function(k){o=o.split(k).join(MAP[k]);});return o.replace(/([؀-ۿ])([A-Za-z])/g,'$1 $2').replace(/([A-Za-z])([؀-ۿ])/g,'$1 $2');}
function fix(root){try{
 (root||document).querySelectorAll('h1,h2,h3,button,span,p,td,th,label').forEach(function(el){if(el.children.length===0&&el.textContent){var n=spacing(el.textContent);if(n!==el.textContent)el.textContent=n;}});
 document.querySelectorAll('img').forEach(function(img){if(!img.alt||img.alt==='TRUST IN MED'){var s=(img.src||'')+(img.title||'');img.alt=/channel|قناة/i.test(s)?'شعار قناة TRUST IN MED':'شعار TRUST IN MED';}});
 document.querySelectorAll('[class*="badge"],[data-badge]').forEach(function(b){var n=(b.textContent||'').trim();if(n&&!b.getAttribute('aria-label'))b.setAttribute('aria-label',n+' غير مقروء');b.setAttribute('role','status');});
 document.querySelectorAll('[id*="features"],[class*="features-menu"],[id*="dock"]').forEach(function(m){m.style.maxHeight='calc(100dvh - 96px)';m.style.overflowY='auto';m.style.overscrollBehavior='contain';});
}catch(e){}}
document.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('[data-view="all-schedules"],button,a');if(t&&/الجداول الشاملة والذكية/.test(t.textContent||'')){var orig=document.querySelector('.nav-btn[data-view="all-schedules"]');if(orig&&orig!==t){e.preventDefault();orig.click();}}},true);
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',function(){fix();});else fix();
try{new MutationObserver(function(){fix();}).observe(document.body,{childList:true,subtree:true});}catch(e){}
})();
// complaint auth arabize + dock not cover sidebar/channel
(function(){var s=document.createElement('style');s.textContent='#tim-dock-btn{inset-inline-end:12px!important;inset-inline-start:auto!important;bottom:76px!important} #tim-update97-btn{inset-inline-end:12px!important;inset-inline-start:auto!important;bottom:140px!important}';document.head.appendChild(s);
var MAP2={auth_required:'سجّل دخولك كطالب مربوط برقم القيد أولاً — أو حدّث التطبيق ثم أعد الإرسال'};
new MutationObserver(function(){document.querySelectorAll('div,p,span').forEach(function(el){if(el.children.length===0&&/auth_required/.test(el.textContent||''))el.textContent=el.textContent.replace(/auth_required/g,MAP2.auth_required);});}).observe(document.body,{childList:true,subtree:true});})();
