/* Bundle121 full system clean: role surfaces + button honesty
   Bundle125 RESTORE: SA/Rep/Admin see ALL surfaces (schedule publish,
   drawer, library, settings); hiding ONLY Student/Doctor; unknown
   role hides nothing; staff sweep restores anything hidden earlier. */
(function(){'use strict';
function norm(r){r=String(r||'').trim();if(!r)return'';if(/مندوب|مندوبة|representative|^rep$/i.test(r))return'Representative';if(/المشرف الأعلى|المشرف العام|مشرف أعلى|سوبر أدمن|super/i.test(r))return'Super Admin';if(/مسؤول النظام|مشرف|أدمن|admin/i.test(r))return'Admin';if(/دكتور|doctor/i.test(r))return'Doctor';if(/طالب|student/i.test(r))return'Student';return'';}
window.tim121Role=norm;
window.tim121CanSeeAdmin=function(r){r=norm(r);return r==='Super Admin'||r==='Admin'||r==='Representative';};
window.tim121CanSettings=function(r){return window.tim121CanSeeAdmin(r);}; /*125 staff see settings surface; SA-only actions remain app/server gated*/
function role(){try{var r=window.currentRole||window.timCurrentRole||'';if(norm(r))return r;}catch(e){}
 try{if(window.__tim125Role)return window.__tim125Role;}catch(e){}
 try{var t=document.getElementById('header-role-text');if(t&&norm(t.textContent))return t.textContent;}catch(e){}
 try{return (JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||'{}').role)||'';}catch(e){return '';}}
var ADMIN=/مركز تحكم|الكليات والدفعات|صحة النظام|شؤون الطلاب|معاينة كطالب|إضافة مندوبة|إضافة مشرف|المستخدمون|كشوف الحضور|الجدول الرئيسي|لوحة المتابعة|إدارة المعامل|إدارة الدكاترة|مركز التقارير|إضافة \(دكتور|نشر الجدول|حذف الجدول|تنسيق الجدول/;
var SETTINGS=/الإعدادات والمزامنة|إعدادات النظام/;
function guard(){var r=norm(role());if(!r)return; /*125 unknown hides nothing*/
 var staff=window.tim121CanSeeAdmin(r);
 document.querySelectorAll('button,a,[role="button"]').forEach(function(b){
  var t=(b.textContent||'').trim(); if(!t)return;
  if(staff&&(ADMIN.test(t)||SETTINGS.test(t)))b.style.removeProperty('display'); /*125 RESTORE*/
  if(!staff&&ADMIN.test(t))b.style.setProperty('display','none','important');
  if(!staff&&SETTINGS.test(t)&&/sidebar|nav/.test((b.className||'')+' '+(b.parentElement&&b.parentElement.className||'')))b.style.setProperty('display','none','important');
  if(!b.getAttribute('aria-label')&&t.length<80)b.setAttribute('aria-label',t.replace(/\s+/g,' '));
  if(b.tagName==='BUTTON'&&!b.type)b.type='button';
 });
}
function run(){try{guard();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__tim121t);window.__tim121t=setTimeout(run,1500);}).observe(document.documentElement,{childList:true,subtree:true});
/*124: no interval repaint*/
})();
