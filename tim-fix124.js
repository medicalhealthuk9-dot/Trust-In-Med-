/* Bundle124 user-perspective: anti-flicker, real feedback, honest labels */
(function(){'use strict';
window.__123ok=1; /* native confirm in 123 made the key look dead */
var lastRun=0,pending=0,interacting=0;
document.addEventListener('pointerdown',function(){interacting=Date.now();},{capture:true,passive:true});
function isStaff125(){try{return !!(window.tim125IsStaff&&window.tim125IsStaff(window.__tim125Role))||document.documentElement.dataset.timStaff==='1';}catch(e){return false;}}
function toast(m){try{if(window.showToast)showToast(m,'info');else if(window.timToast)timToast(m);}catch(e){}}
function setText(e,t){if(e&&e.textContent!==t)e.textContent=t;}
function hide(e){if(e&&e.style.display!=='none')e.style.display='none';}
function show(e){if(e&&e.style.display==='none')e.style.display='';}
window.tim124IsTest=function(t){return /TEST[-_ ]?(LECTURE|FILE|RESULT|\d)/i.test(String(t||''));};
window.tim124GroupLabel=function(theo,prac){return 'نظرية '+(theo||'—')+' • عملية '+(prac||'—');};
window.tim124HealthLabel=function(weak,done){return weak&&done?'⚠️ الرموز الحالية ضعيفة — التدوير السابق لا يكفي، دوّر الآن':done?'✅ اكتمل تدوير الرموز':'⚠️ رموز ضعيفة';};

function stableAffairs(){
 var b=document.getElementById('tim89-affairs-btn');
 if(!b){document.querySelectorAll('button').forEach(function(x){if(!b&&/🎓\s*شؤون الطلاب/.test(x.textContent||''))b=x;});}
 if(!b)return;
 if(!/شؤون الطلاب/.test(b.textContent))setText(b,'🎓 شؤون الطلاب');
 b.classList.add('tim124-affairs');b.removeAttribute('hidden');
 if(b.style.display==='none')b.style.display='';
 b.style.visibility='visible';b.style.opacity='1';b.style.transform='none';
 b.style.minWidth='150px';b.style.minHeight='48px';b.style.flex='0 0 auto';
}
function emptyPills(){if(isStaff125())return;
 document.querySelectorAll('span,div').forEach(function(e){
  if(e.children.length||e.id)return;
  var t=(e.textContent||'').trim();
  if((t===''||t==='0')&&/rounded-full|pill|badge/.test(e.className||''))hide(e);
 });
}
function shield(){
 var btn=document.getElementById('header-role-btn'),txt=document.getElementById('header-role-text');
 if(!btn)return;
 var role=txt?(txt.textContent||'').trim():'';
 /*125: resolved pre-paint role wins; NO body-scan flip طالب->SA (flicker)*/
 var resolved='';try{resolved=window.__tim125Role||'';}catch(e){}
 var labels={'Super Admin':'المشرف الأعلى','Admin':'مسؤول النظام','Representative':'مندوب','Doctor':'دكتور','Student':'طالب'};
 if(resolved&&labels[resolved]){role=labels[resolved];if(txt&&txt.textContent!==role)setText(txt,role);}
 if(!role)role='طالب';
 var label='صلاحيتك: '+role+(role==='المشرف الأعلى'?' — اضغط للإعدادات':' — الإعدادات للمشرف الأعلى فقط');
 if(btn.getAttribute('aria-label')!==label){btn.setAttribute('aria-label',label);btn.title=label;}
}
function badgesReal(){if(isStaff125()){document.querySelectorAll('aside [class*="badge"],nav [class*="badge"]').forEach(show);return;}
 document.querySelectorAll('aside button,aside a,nav button,nav a').forEach(function(b){
  var badge=b.querySelector('[class*="badge"],[class*="rounded-full"]');
  if(!badge)return;
  var n=parseInt(badge.textContent,10);
  if(isNaN(n)){hide(badge);return;}
  if(n===0){hide(badge);}
  else show(badge);
  /* label trailing count must equal the real badge, never 0 vs 3 */
  b.childNodes.forEach(function(node){
   if(node.nodeType===3&&/\d+\s*$/.test(node.textContent)){
    var nt=node.textContent.replace(/\d+\s*$/,String(n));
    if(node.textContent!==nt)node.textContent=nt;
   }
  });
  b.querySelectorAll('span').forEach(function(s){
   if(s!==badge&&!s.children.length&&/^\D*\d+$/.test((s.textContent||'').trim())&&/التعاميم|المكتبة|بوابة/.test(b.textContent)){
    var nt=s.textContent.replace(/\d+\s*$/,String(n));setText(s,nt);
   }
  });
 });
}
function emptyDrawer(){if(isStaff125()){document.querySelectorAll('aside,nav').forEach(function(r){r.querySelectorAll('*').forEach(function(e){if(e.style&&e.style.display==='none')e.style.removeProperty('display');});});return;} /*125 drawer fully visible to staff*/
 document.querySelectorAll('aside,nav').forEach(function(root){
  root.querySelectorAll('h2,h3,h4,[class*="section-title"],[class*="heading"]').forEach(function(h){
   var box=h.parentElement;if(!box||box===root)return;
   var btns=[].slice.call(box.querySelectorAll('button,a')).filter(function(x){return x.offsetParent!==null||x.style.display!=='none';});
   var visible=btns.filter(function(x){return x.style.display!=='none'&&getComputedStyle(x).display!=='none';});
   if(visible.length===0)hide(box);else show(box);
  });
  /* known empty headings from device walk */
  root.querySelectorAll('*').forEach(function(e){
   if(e.children.length)return;var t=(e.textContent||'').trim();
   if(t==='الموارد والإدارة'||t==='🎛️ إدارتي'){
    var box=e.parentElement;
    var has=box&&[].slice.call(box.querySelectorAll('button,a')).some(function(x){return !/أعلى القائمة/.test(x.textContent)&&x.style.display!=='none';});
    if(!has)hide(box||e);
   }
  });
 });
}
function library(){if(isStaff125()){document.querySelectorAll('[data-tim124test]').forEach(function(c){c.style.removeProperty('display');delete c.dataset.tim124test;});} /*125 staff see library incl TEST*/
 var visible=0;
 document.querySelectorAll('[class*="card"],li,tr,article').forEach(function(c){
  var t=c.textContent||'';
  if(!isStaff125()&&window.tim124IsTest(t)&&/\.pdf|TEST-LECTURE/i.test(t)){hide(c);c.dataset.tim124test='1';}
  else if(/\.pdf/i.test(t)&&c.querySelector('button,a'))visible++;
 });
 /* blank viewer: never a white void */
 document.querySelectorAll('iframe,object,embed').forEach(function(f){
  var src=f.getAttribute('src')||f.getAttribute('data')||'';
  if(!src||src==='about:blank'){
   var wrap=f.parentElement;hide(f);
   if(wrap&&!wrap.querySelector('.tim124-viewer-msg')){
    var p=document.createElement('p');p.className='tim124-viewer-msg';
    p.textContent='تعذّر فتح الملف داخل التطبيق — استخدم زر التنزيل أو الفتح الخارجي.';
    p.style.cssText='padding:16px;font-weight:800;color:#b45309;text-align:center';
    wrap.appendChild(p);
   }
  }
 });
 return visible;
}
function studentPortal(){
 var body=document.body.textContent||'';
 if(!/بوابة الطالب/.test(body))return;
 var theo=(body.match(/نظرية\s*([AB])|Theory\s*([AB])|Group\s*([AB])/i)||[]).slice(1).filter(Boolean)[0];
 var prac=(body.match(/عملية\s*(\d{1,2})|Practical\s*0?(\d{1,2})|مجموعة\s*(\d{1,2})/)||[]).slice(1).filter(Boolean)[0];
 if(!theo&&!prac)return;
 document.querySelectorAll('span,div,p,h2,h3').forEach(function(e){
  if(e.children.length)return;var t=(e.textContent||'').trim();
  if(/^Group [AB]\s*\/\s*Practical \d+$/i.test(t)||/^نظرية [AB].*عملية \d+$/.test(t))
   setText(e,window.tim124GroupLabel(theo?theo.toUpperCase():null,prac));
  else if(theo&&/^Group [AB]$/.test(t)&&t!=='Group '+theo.toUpperCase())setText(e,'Group '+theo.toUpperCase());
 });
}
function announcements(){
 var body=document.body.textContent||'';
 if(!/التعاميم|الإعلانات/.test(body))return;
 document.querySelectorAll('pre,code,[class*="audit"],[class*="log"]').forEach(function(e){
  var t=e.textContent||'';
  if(/CONTROL_FLAGS|\{".*":|audit/i.test(t)){
   var d=e.closest('details')||e;
   if(d.parentElement)d.parentElement.appendChild(d); /* content first, audit last */
   if(d.tagName==='DETAILS')d.removeAttribute('open');
   e.style.fontSize='11px';e.style.opacity='.75';
  }
 });
}
function health(){
 var body=document.body.textContent||'';
 var weak=/رموز.*ضعيفة|الرموز الأربعة.*ضعيفة/.test(body);
 var done=/اكتمل تدوير الأربعة/.test(body);
 if(!(weak&&done))return;
 document.querySelectorAll('span,div,p,li,td').forEach(function(e){
  if(e.children.length)return;var t=(e.textContent||'').trim();
  if(/اكتمل تدوير الأربعة/.test(t))setText(e,window.tim124HealthLabel(true,true));
 });
}
function fix(){
 stableAffairs();emptyPills();shield();badgesReal();emptyDrawer();library();studentPortal();announcements();health();
}
function run(){
 var now=Date.now();
 if(now-interacting<600){schedule(700);return;} /* never repaint under the finger */
 if(now-lastRun<900){schedule(950);return;}
 lastRun=now;try{fix();}catch(e){}
}
function schedule(ms){if(pending)return;pending=setTimeout(function(){pending=0;run();},ms||1200);}
/* role-switch key: always feedback, never dead */
document.addEventListener('click',function(ev){
 var b=ev.target.closest&&ev.target.closest('#tim-role-switch-btn');
 if(!b)return;
 setTimeout(function(){
  var modal=document.querySelector('[role="dialog"]:not([style*="none"]),.modal:not(.hidden),#tim-role-switch-modal');
  var gate=document.querySelector('#access-gate:not(.hidden),[id*="gate"]:not(.hidden)');
  if(modal||gate)return;
  try{
   if(typeof window.timGateOpenSwitch79==='function'){window.timGateOpenSwitch79();return;}
   if(typeof window.showAccessGate==='function'){window.showAccessGate();return;}
  }catch(e){}
  toast('🔑 تبديل الصلاحية: أدخل رمز الصلاحية الجديدة من شاشة الدخول — جلستك الحالية محفوظة.');
  var login=document.querySelector('[data-gate-mode],#tim-known-code-btn,button');
  if(login)login.scrollIntoView({behavior:'smooth',block:'center'});
 },350);
},true);
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){schedule(1200);}).observe(document.documentElement,{childList:true,subtree:true});
})();
