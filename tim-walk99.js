// Bundle99 deep-walkthrough defects. Overlay only; no storage clear, no auth change.
(function(){'use strict';
var ERR={forbidden:'غير مسموح لصلاحيتك',auth_required:'سجّل دخولك كطالب مربوط برقم القيد أولاً',rate_limited:'حاول لاحقاً — تجاوزت الحد اليومي',blocked:'محظور من الإرسال مؤقتاً',not_found:'غير موجود',cloud_unavailable:'تعذّر الاتصال بالسحابة',empty_qr:'أدخل رمز الحضور',empty_seat:'أدخل رقم القيد والقاعة والمقعد',bad_message:'اكتب رسالة أوضح',bad_reply:'اكتب رداً أوضح',rep_scope_required:'نطاق المندوب غير محدد',rep_scope_mismatch:'خارج نطاقك'};
function tim99ArabicError(e){e=String(e||'');return ERR[e]||(/^[a-z_]+$/.test(e)?'تعذّر التنفيذ — حاول مجدداً':e);}
window.tim99ArabicError=tim99ArabicError;
function toast(m){var t=document.getElementById('tim99-toast');if(!t){t=document.createElement('div');t.id='tim99-toast';t.setAttribute('role','status');t.style.cssText='position:fixed;top:calc(env(safe-area-inset-top,0px) + 12px);inset-inline:12px;z-index:3000;background:#0f172a;color:#fff;border-radius:14px;padding:12px 16px;font-weight:900;text-align:center;box-shadow:0 10px 30px rgba(0,0,0,.35)';document.body.appendChild(t);}t.textContent=m;t.style.display='block';clearTimeout(t._h);t._h=setTimeout(function(){t.style.display='none';},4500);}
async function tim99ProbeOnline(){try{var r=await fetch('/manifest.json?tim99='+Date.now(),{method:'HEAD',cache:'no-store'});return r.ok;}catch(e){return false;}}
window.tim99ProbeOnline=tim99ProbeOnline;
async function fixOffline(){var ok=await tim99ProbeOnline();document.querySelectorAll('span,div,p,button').forEach(function(el){if(el.children.length)return;var s=(el.textContent||'').trim();if(ok&&/^(📴\s*)?(دون اتصال|غير متصل|لا يوجد اتصال)/.test(s)&&s.length<80)el.textContent='🟢 متصل';if(!ok&&/^🟢\s*متصل$/.test(s))el.textContent='📴 دون اتصال — آخر نسخة محفوظة';});}
function tim99RepScope(){try{var v=JSON.parse(localStorage.getItem('tim_rep_scope56')||'null');return v&&(v.scope||v);}catch(e){return null;}}
window.tim99RepScope=tim99RepScope;
function scopeDefaults(){var sc=tim99RepScope();if(sc!=='boys'&&sc!=='girls')return;document.querySelectorAll('select').forEach(function(sel){var lab=(sel.closest('label,div')||{}).textContent||'';if(/نظري|المجموعة النظرية/.test(lab)&&!sel.dataset.tim99){sel.dataset.tim99='1';var want=sc==='boys'?'B':'A';[].forEach.call(sel.options,function(o){if(o.value===want||o.textContent.trim()===want)sel.value=o.value;});}});}
function tim99AdenDate(d){try{return new Intl.DateTimeFormat('ar-YE',{timeZone:'Asia/Aden',dateStyle:'medium',timeStyle:'short'}).format(d||new Date());}catch(e){return String(d||'');}}
window.tim99AdenDate=tim99AdenDate;
function tim99CopySpaces(s){return String(s||'').replace(/\s+/g,' ').replace(/\s+([،.؟!؛:])/g,'$1').trim();}
window.tim99CopySpaces=tim99CopySpaces;
function tim99SessionGuard(){try{var keys=Object.keys(localStorage).filter(function(k){return /tim|session|role|scope/i.test(k);});sessionStorage.setItem('tim99_keys_before_update',String(keys.length));}catch(e){}}
window.tim99SessionGuard=tim99SessionGuard;
function labelCounts(){document.querySelectorAll('div,p,span,h3').forEach(function(el){if(el.children.length||el.dataset.tim99c)return;var s=(el.textContent||'').trim();if(/^(طلاب نطاقك|التعاميم|المحاضرات|النتائج|الطلاب)\s*\d+$/.test(s)){el.dataset.tim99c='1';el.textContent=s+' (من السحابة — نطاقك)';}});}
function arabize(){var w=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);var n;while(n=w.nextNode()){var s=n.nodeValue.trim();if(ERR[s])n.nodeValue=n.nodeValue.replace(s,ERR[s]);}}
function cleanupBtn(){if(document.getElementById('tim99-clean'))return;if(!/المشرف الأعلى|Super Admin/.test(document.body.textContent||''))return;var b=document.createElement('button');b.id='tim99-clean';b.type='button';b.textContent='🧹 تنظيف بيانات الاختبار';b.style.cssText='display:block;width:100%;margin:10px 0;min-height:44px;border-radius:12px;border:2px solid #f59e0b;background:#fffbeb;color:#92400e;font-weight:900;padding:0 14px;font-family:inherit;cursor:pointer' /* Bundle106: inside drawer */;b.onclick=async function(){if(!confirm('حذف بيانات TEST فقط (محاضرات/نتائج/تعميمات اختبار)؟ لا تُمس بيانات حقيقية.'))return;var br=window.__tim68Bridge||window.__tim66Bridge;if(!br||!br.rpc){toast('⚠️ ينتظر تحديث الخادم (SQL #82)');return;}var r=await br.rpc('tim_bundle99_cleanup99',{p_code:(br.actorCode&&br.actorCode())||(br.code?br.code():'')},12000).catch(function(){return null;});toast(r&&r.ok&&r.data&&r.data.ok?'✅ نُظّفت بيانات الاختبار: '+JSON.stringify(r.data.deleted||{}):'⚠️ '+tim99ArabicError(r&&r.data&&r.data.error));};var nav106=document.querySelector('#sidebar nav');(nav106||document.body).appendChild(b);}
var style=document.createElement('style');style.id='tim99-safe';style.textContent='body{padding-bottom:0!important}' /* Bundle106: nothing floats, no bottom padding */;document.head.appendChild(style);
document.addEventListener('click',function(e){
 var qr=e.target.closest&&e.target.closest('[data-qr-scan],[data-qr-new]');
 if(qr){var box=qr.closest('section,div');var inp=box&&box.querySelector(qr.hasAttribute('data-qr-scan')?'[data-qr-code]':'[data-qr-subj]');if(inp&&!inp.value.trim()){e.preventDefault();e.stopPropagation();toast(qr.hasAttribute('data-qr-scan')?'⚠️ أدخل رمز الحضور أولاً':'⚠️ أدخل المادة أولاً');inp.focus();return;}}
 var seat=e.target.closest&&e.target.closest('[data-seat-save]');
 if(seat){var b2=seat.closest('section,div');var vals=['[data-seat-reg]','[data-seat-exam]','[data-seat-room]','[data-seat-no]'].map(function(s){var i=b2&&b2.querySelector(s);return i?i.value.trim():'';});if(vals.some(function(v){return !v;})){e.preventDefault();e.stopPropagation();toast('⚠️ أدخل رقم القيد والقاعة والمقعد والاختبار');return;}}
 var smart=e.target.closest&&e.target.closest('[data-view="all-schedules"]');
 if(smart&&!smart.classList.contains('nav-btn')){var orig=document.querySelector('.nav-btn[data-view="all-schedules"]');if(orig){e.preventDefault();orig.click();toast('🗓️ الجداول الشاملة والذكية');}}
 if(e.target.closest&&e.target.closest('#tim-update-btn,[data-tim-update],#tim-app-update-btn'))tim99SessionGuard();
},true);
document.addEventListener('copy',function(){var s=String(window.getSelection&&window.getSelection()||'');if(s&&/\s{2,}|\n{3,}/.test(s)){/* keep native copy; helper exposed for share buttons */}},true);
var mo=new MutationObserver(function(){arabize();labelCounts();scopeDefaults();cleanupBtn();});
function init(){fixOffline();arabize();labelCounts();scopeDefaults();cleanupBtn();mo.observe(document.body,{childList:true,subtree:true});setInterval(fixOffline,30000);window.addEventListener('online',fixOffline);window.addEventListener('offline',fixOffline);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
})();
