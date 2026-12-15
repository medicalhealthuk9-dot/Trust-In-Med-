/* Bundle125 RESTORE: SA/Rep/Admin see ALL surfaces; hiding only
   Student/Doctor. Fixes gate stuck (SA badge + login card), ☰ dead
   on gate, role key dead, flicker role flip + affairs pop.
   Role resolved pre-paint in tim-boot.js (dataset on <html>). */
(function(){'use strict';
window.__123ok=1; /* native confirm made role key look dead */
function norm(r){return window.tim125Norm?window.tim125Norm(r):'';}
function role(){try{if(window.__tim125Role)return window.__tim125Role;}catch(e){}
 try{var t=document.getElementById('header-role-text');if(t&&norm(t.textContent))return norm(t.textContent);}catch(e){}
 try{return norm((JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||'{}').role)||'');}catch(e){return '';}}
function staff(){var r=role();return r==='Super Admin'||r==='Admin'||r==='Representative';}
window.tim125Role=role;window.tim125Staff=staff;
var LABELS={'Super Admin':'المشرف الأعلى','Admin':'مسؤول النظام','Representative':'مندوب','Doctor':'دكتور','Student':'طالب'};
function toast(m){try{if(window.showToast)showToast(m,'info');else if(window.timToast)timToast(m);}catch(e){}}
function gateVisible(){var g=document.getElementById('prod-access-gate');
 return !!(g&&!g.classList.contains('hidden')&&getComputedStyle(g).display!=='none');}
function alive(){try{return sessionStorage.getItem('tim107_alive')==='1'||sessionStorage.getItem('tim74_alive')==='1';}catch(e){return false;}}

function restore(){
 var r=role();if(!r)return; /* unknown: touch nothing */
 /* settled: header text matches resolved role -> drop pre-paint CSS */
 var txt=document.getElementById('header-role-text');
 if(txt&&LABELS[r]&&txt.textContent.trim()===LABELS[r])
  document.documentElement.classList.add('tim125-settled');
 if(!staff())return;
 /* RESTORE every surface earlier overlays hid from staff */
 document.querySelectorAll('#sidebar .nav-btn,#tim106-features button,[data-tim74],button,a,[role="button"]').forEach(function(b){
  if(b.style&&b.style.display==='none')b.style.removeProperty('display');
 });
 document.querySelectorAll('#sidebar .nav-btn').forEach(function(b){b.classList.remove('hidden');});
 ['tim68-sa-btn','tim72-btn','tim77-btn','tim89-affairs-btn'].forEach(function(id){
  var e=document.getElementById(id);if(e){e.style.removeProperty('display');e.removeAttribute('hidden');}});
 document.querySelectorAll('aside,nav').forEach(function(root){
  root.querySelectorAll('*').forEach(function(e){
   if(e.style&&e.style.display==='none')e.style.removeProperty('display');});});
 /* gate stuck: live staff session (reload, alive) + login card on top
    of SA badge -> card goes, session stays. Return-code gate after
    full exit (not alive) is untouched. */
 if(alive()&&gateVisible()&&!document.documentElement.classList.contains('tim129-switch')){
  var g=document.getElementById('prod-access-gate');g.classList.add('hidden');g.classList.remove('flex');
  var sh=document.getElementById('app-shell');if(sh)sh.classList.remove('tim-gate-open');
  document.body.classList.remove('tim-login-page');
  var g2=document.getElementById('tim-access-gate');if(g2)g2.classList.add('hidden');
 }
}
/* ☰ on gate: never dead — opens drawer above gate; staff+alive also
   clears the stuck card. No session: drawer still opens (features). */
document.addEventListener('click',function(ev){
 var b=ev.target.closest&&ev.target.closest('#mobile-menu-btn');if(!b)return;
 setTimeout(function(){
  var sb=document.getElementById('sidebar'),ov=document.getElementById('sidebar-overlay');
  if(sb&&sb.classList.contains('translate-x-full')){
   sb.style.visibility='visible';sb.style.zIndex='120';
   sb.classList.remove('translate-x-full');
   if(ov){ov.classList.remove('hidden');ov.style.zIndex='119';}
  }
  if(staff()&&alive()&&gateVisible())restore();
 },60);
},true);
/* role key: never dead, no native confirm. If app handler opened
   nothing in 350ms, open switch gate ourselves / honest toast. */
document.addEventListener('click',function(ev){
 var b=ev.target.closest&&ev.target.closest('#tim-role-switch-btn');if(!b)return;
 var wasGate=gateVisible();document.documentElement.classList.add('tim129-switch');
 setTimeout(function(){
  if(gateVisible()&&!wasGate)return; /* app opened it */
  var modal=document.querySelector('[role="dialog"]:not(.hidden)');
  if(modal&&getComputedStyle(modal).display!=='none')return;
  try{if(typeof window.timGateOpenSwitch79==='function'){window.timGateOpenSwitch79();if(gateVisible())return;}}catch(e){}
  var g=document.getElementById('prod-access-gate');
  if(g){g.classList.remove('hidden');g.scrollIntoView({behavior:'smooth',block:'start'});
   toast('🔑 تبديل الصلاحية: أدخل رمز الصلاحية الجديدة — جلستك الحالية محفوظة حتى تنجح.');return;}
  toast('🔑 تبديل الصلاحية غير متاح الآن — جلستك الحالية محفوظة.');
 },350);
},true);
var pending=0;
function schedule(){if(pending)return;pending=setTimeout(function(){pending=0;try{restore();}catch(e){}},900);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',function(){restore();schedule();});
else{restore();schedule();}
new MutationObserver(schedule).observe(document.documentElement,{childList:true,subtree:true});
})();
