// TRUST IN MED boot (extracted step 52)
window.timDeferredPrompt = null;
    window.addEventListener('beforeinstallprompt', function (e) { e.preventDefault(); window.timDeferredPrompt = e; });

/* Bundle125 RESTORE: resolve session role BEFORE first paint.
   Staff evidence wins; unknown stays unknown (never default Student
   for hiding). Hiding is cosmetic only — server enforces roles. */
(function(){'use strict';
function norm125(r){r=String(r||'').trim();if(!r)return '';
 if(/مندوب|مندوبة|representative|^rep$/i.test(r))return 'Representative';
 if(/super\s*admin|المشرف الأعلى|المشرف العام|مشرف أعلى|سوبر أدمن/i.test(r))return 'Super Admin';
 if(/admin|مسؤول النظام|مشرف|أدمن/i.test(r))return 'Admin';
 if(/doctor|دكتور/i.test(r))return 'Doctor';
 if(/student|طالب/i.test(r))return 'Student';
 return '';}
function isStaff125(r){r=norm125(r);return r==='Super Admin'||r==='Admin'||r==='Representative';}
window.tim125Norm=norm125;window.tim125IsStaff=isStaff125;
var roles=[];
['trust_in_med_google_session_v1','trust_in_med_offline_session_v1','trust_in_med_device_trust_v1'].forEach(function(k){
 try{var s=JSON.parse(localStorage.getItem(k)||'null');if(s&&s.role)roles.push(norm125(s.role));}catch(e){}});
var role=roles.filter(isStaff125)[0]||roles.filter(Boolean)[0]||'';
window.__tim125Role=role;
try{
 var d=document.documentElement;
 if(role){d.dataset.timRole=role;if(isStaff125(role))d.dataset.timStaff='1';}
 var alive=false;try{alive=sessionStorage.getItem('tim107_alive')==='1'||sessionStorage.getItem('tim74_alive')==='1';}catch(e){}
 if(role&&alive)d.dataset.timSession='1'; /* reload: gate must not flash/stick over a live session */
}catch(e){}
})();
