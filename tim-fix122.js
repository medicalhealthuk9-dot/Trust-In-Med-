/* Bundle122 device exhaustive fixes */
(function(){'use strict';
window.prof=window.prof||{};
function toast(m){try{if(window.showToast)showToast(m);else if(window.timToast)timToast(m);}catch(e){}}
window.tim122GpaValid=function(v){v=Number(v);return isFinite(v)&&v>=0&&v<=4;};
window.tim122Title=function(t){t=String(t||'').trim();return t||'تعليم بدون عنوان';};
function fix(){
 document.querySelectorAll('button,a').forEach(function(b){
  var t=(b.textContent||'').trim();
  if(/^(✨\s*)?الميزات الجديدة/.test(t)&&!b.__122){b.__122=1;b.addEventListener('click',function(){setTimeout(function(){var d=document.querySelector('#tim106-features,aside,nav');if(d){d.scrollIntoView({behavior:'smooth'});}else toast('سجّل الدخول أولًا لعرض الميزات');},50);});}
  if(/القائمة والميزات/.test(t)&&!b.__122){b.__122=1;b.addEventListener('click',function(){setTimeout(function(){if(!document.querySelector('aside:not([style*="none"])'))toast('القائمة تظهر بعد تسجيل الدخول');},80);});}
  if(/تثبيت التطبيق|Install/.test(t)&&!b.__122){b.__122=1;b.addEventListener('click',function(){setTimeout(function(){toast('إذا لم تظهر نافذة التثبيت: قائمة Chrome ← تثبيت التطبيق');},300);});}
 });
 // GPA validation
 document.querySelectorAll('input').forEach(function(i){
  if(/gpa|معدل/i.test((i.id||'')+(i.placeholder||''))&&!i.__122){i.__122=1;i.addEventListener('change',function(){if(i.value&&!window.tim122GpaValid(i.value)){toast('المعدل بين 0 و 4');i.focus();}});}
 });
 // help outdated + about dup + announcement empty title + counts label
 var seen={};
 document.querySelectorAll('h1,h2,h3,h4,p,span,div').forEach(function(e){
  if(e.children.length)return;var t=(e.textContent||'').trim();
  if(/v1\.8|الإصدار القديم/.test(t))e.textContent=t.replace(/v1\.8/g,'أحدث نسخة');
  if(t==='')return;
 });
 document.querySelectorAll('[class*="card"],section').forEach(function(c){
  var t=(c.textContent||'').trim().slice(0,80);
  if(/GitHub|Vercel/.test(t)){if(seen[t])c.style.display='none';seen[t]=1;}
 });
}
function run(){try{fix();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__122t);window.__122t=setTimeout(run,1500);}).observe(document.documentElement,{childList:true,subtree:true});
})();
