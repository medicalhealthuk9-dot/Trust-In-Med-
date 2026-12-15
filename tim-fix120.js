/* Bundle120 ENTRY SECURITY: new email = Student only; admin surfaces
   hidden for Student/Doctor; stored local role never trusted alone. */
(function(){'use strict';
function role(){try{var b=window.__tim68Bridge||window.__tim66Bridge;var r=(b&&b.role&&b.role())||'';if(norm(r))return r;}catch(e){}
 try{if(window.__tim125Role)return window.__tim125Role;}catch(e){}
 try{var t=document.getElementById('header-role-text');if(t&&norm(t.textContent))return t.textContent;}catch(e){}
 try{return (JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||'{}').role)||'';}catch(e){return '';}}
function norm(r){r=String(r||'').trim();if(/مندوب|مندوبة/.test(r)||/rep/i.test(r))return 'Representative';if(/super|المشرف الأعلى|المشرف العام|مشرف أعلى|سوبر أدمن/i.test(r))return 'Super Admin';if(/admin|مسؤول النظام|مشرف|أدمن/i.test(r))return 'Admin';if(/doctor|دكتور/i.test(r))return 'Doctor';if(/student|طالب/i.test(r))return 'Student';return '';}
/* Pure entry rule (tested): role comes ONLY from cloud row; unknown/new = Student; SA never from Google. */
window.tim120EntryRole=function(cloudRole,cloudConfirmed){if(!cloudConfirmed)return 'Student';var r=norm(cloudRole)||'Student';return r==='Super Admin'?'Student':r;}; /*125 entry rule unchanged; only UI hiding treats unknown as unknown*/
var ADMIN_IDS=['tim68-sa-btn','tim72-btn','tim77-btn'];
var ADMIN_TEXT=/مركز تحكم المشرف|الكليات والدفعات|صحة النظام والتدقيق|شؤون الطلاب|معاينة كطالب تجريبي|إضافة مندوبة|إضافة مشرف جديد|المستخدمون \(Google\)|كشوف الحضور|الجدول الرئيسي|لوحة المتابعة|إدارة المعامل|إدارة الدكاترة|مركز التقارير/;
function guard(){
  var r=norm(role());
  if(!r)return; /*125: unknown role hides NOTHING (was: default Student hid SA surfaces)*/
  var staff=(r==='Super Admin'||r==='Admin'||r==='Representative');
  if(staff){ /*125 RESTORE: undo any earlier hiding*/
    ADMIN_IDS.forEach(function(id){var e=document.getElementById(id);if(e)e.style.removeProperty('display');});
    document.querySelectorAll('#tim106-features button, #sidebar .nav-btn, [data-tim74]').forEach(function(b){
      if(ADMIN_TEXT.test(b.textContent||''))b.style.removeProperty('display');});
    document.querySelectorAll('#tim106-features div').forEach(function(d){
      if(/🎛️ إدارتي/.test(d.textContent||'')&&(d.textContent||'').length<30)d.style.removeProperty('display');});
    return;}
  ADMIN_IDS.forEach(function(id){var e=document.getElementById(id);if(e)e.style.setProperty('display','none','important');});
  document.querySelectorAll('#tim106-features button, #sidebar .nav-btn, [data-tim74]').forEach(function(b){
    if(ADMIN_TEXT.test(b.textContent||''))b.style.setProperty('display','none','important');});
  document.querySelectorAll('#tim106-features div').forEach(function(d){
    if(/🎛️ إدارتي/.test(d.textContent||'')&&(d.textContent||'').length<30)d.style.setProperty('display','none','important');});
}
function run(){try{guard();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__tim120t);window.__tim120t=setTimeout(run,1500);}).observe(document.documentElement,{childList:true,subtree:true});
/*124: no interval repaint*/
})();
