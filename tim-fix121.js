/* Bundle121 full system clean: role surfaces + button honesty */
(function(){'use strict';
function norm(r){r=String(r||'').trim();if(/مندوب|representative|^rep$/i.test(r))return'Representative';if(/مشرف أعلى|super/i.test(r))return'Super Admin';if(/أدمن|admin/i.test(r))return'Admin';if(/دكتور|doctor/i.test(r))return'Doctor';return'Student';}
window.tim121Role=norm;
window.tim121CanSeeAdmin=function(r){r=norm(r);return r==='Super Admin'||r==='Admin'||r==='Representative';};
window.tim121CanSettings=function(r){return norm(r)==='Super Admin';};
function role(){try{return window.currentRole||window.timCurrentRole||(JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||'{}').role)||'Student';}catch(e){return'Student';}}
var ADMIN=/مركز تحكم|الكليات والدفعات|صحة النظام|شؤون الطلاب|معاينة كطالب|إضافة مندوبة|إضافة مشرف|المستخدمون|كشوف الحضور|الجدول الرئيسي|لوحة المتابعة|إدارة المعامل|إدارة الدكاترة|مركز التقارير|إضافة \(دكتور|نشر الجدول|حذف الجدول|تنسيق الجدول/;
var SETTINGS=/الإعدادات والمزامنة|إعدادات النظام/;
function guard(){var r=norm(role()),staff=window.tim121CanSeeAdmin(r);
 document.querySelectorAll('button,a,[role="button"]').forEach(function(b){
  var t=(b.textContent||'').trim(); if(!t)return;
  if(!staff&&ADMIN.test(t))b.style.setProperty('display','none','important');
  if(!window.tim121CanSettings(r)&&SETTINGS.test(t)&&/sidebar|nav/.test((b.className||'')+' '+(b.parentElement&&b.parentElement.className||'')))b.style.setProperty('display','none','important');
  if(!b.getAttribute('aria-label')&&t.length<80)b.setAttribute('aria-label',t.replace(/\s+/g,' '));
  if(b.tagName==='BUTTON'&&!b.type)b.type='button';
 });
}
function run(){try{guard();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__tim121t);window.__tim121t=setTimeout(run,1500);}).observe(document.documentElement,{childList:true,subtree:true});
/*124: no interval repaint*/
})();
