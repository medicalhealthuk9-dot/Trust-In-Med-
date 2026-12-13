/* Bundle84 device walkthrough fixes */
(function(){'use strict';
var st=document.createElement('style');st.textContent='body{padding-bottom:190px!important}#tim74-dock{opacity:.72;transform:scale(.92);transition:opacity .25s,transform .25s}#tim74-dock:hover,#tim74-dock:focus{opacity:1;transform:scale(1)}#tim74-dock.tim85-dock-hidden{opacity:0;pointer-events:none;transform:translateY(24px) scale(.9)}';document.head.appendChild(st);
function role(){var b=window.__tim68Bridge||window.__tim66Bridge;try{return b&&b.role?b.role():'';}catch(e){return '';}}
function closeDock85(){var m=document.getElementById('tim74-menu');if(m)m.remove();}
/* Bundle91: ONE modal at a time. Opening notifications closes the
   help modal (كيفية استخدام), every other overlay dialog, dock and
   any floating toast — screenshot showed all three stacked. */
function closeOtherModals91(){
 closeDock85();
 var mb=document.getElementById('modal-backdrop');
 if(mb){mb.classList.add('hidden');mb.classList.remove('flex');}
 ['tim88-toast','tim68-box','tim68-fb-box','tim70-box','tim71-box','tim72-box','tim75-box','tim76-box','tim77-box','tim78-box','tim87-preview','tim89-box','timatt-prop-overlay54'].forEach(function(id){var el=document.getElementById(id);if(el)el.remove();});
}
function copyAppLink91(statusEl){
 var url=(location.origin&&/^https?:$/.test(location.protocol))?location.origin+'/':'https://trust-in-med.vercel.app/';
 function done(ok){if(statusEl)statusEl.textContent=ok?'✅ نُسخ رابط التطبيق: '+url+' — الصقه في Chrome ثم ثبّت التطبيق من قائمة المتصفح (⋮ ← تثبيت التطبيق / إضافة إلى الشاشة الرئيسية) وفعّل الإشعارات.':'انسخ الرابط يدويًا: '+url;}
 if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(url).then(function(){done(true);}).catch(function(){fallback();});}
 else fallback();
 function fallback(){try{var ta=document.createElement('textarea');ta.value=url;ta.style.cssText='position:fixed;opacity:0';document.body.appendChild(ta);ta.select();var ok=document.execCommand&&document.execCommand('copy');ta.remove();done(!!ok);}catch(e){done(false);}}
}
function notifPanel(){
 closeOtherModals91();
 var old=document.getElementById('tim84-notif');if(old){old.remove();return;}
 var offline=!navigator.onLine;
 var box=document.createElement('div');box.id='tim84-notif';box.setAttribute('role','dialog');box.setAttribute('aria-label','مركز الإشعارات');
 box.style.cssText='position:fixed;inset:0;z-index:1460;background:rgba(15,23,42,.6);display:flex;align-items:center;justify-content:center;padding:14px';
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:480px;width:100%;max-height:90dvh;overflow:auto;padding:20px;font-family:inherit">'
 +'<h2 style="font-weight:900;margin:0 0 8px">🔔 مركز الإشعارات</h2>'
 +'<p style="font-size:13px;color:#475569">'+(offline?'📴 دون اتصال — تُعرض آخر نسخة محفوظة، والتنبيهات الجديدة تصل عند عودة الاتصال.':'✅ متصل. تنبيهات التطبيق: التعاميم الجديدة والمحاضرات والنتائج تظهر داخل أقسامها، وشارة غير المقروء على الأقسام.')+'</p>'
 +'<p style="font-size:13px;color:#475569">الإشعارات الفورية على الهاتف '+(('Notification' in window&&Notification.permission==='granted')?'مسموحة في المتصفح.':'غير مفعّلة بعد — فعّلها من الزر بالأسفل. إن قال غير مدعومة: افتح في Chrome وثبّت التطبيق (PWA) من قائمة المتصفح (تثبيت التطبيق / إضافة إلى الشاشة الرئيسية) ثم أعد المحاولة. مركز الإشعارات داخل التطبيق يعمل دائمًا.')+'</p>'
 +'<div id="tim85-ann-list" style="margin:10px 0;font-size:13px">جارٍ تحميل التعاميم…</div>'
 +'<div id="tim91-push-status" role="status" aria-live="polite" style="display:none;margin:10px 0;padding:12px;border-radius:12px;background:#eef2ff;color:#1e293b;font-size:13px;font-weight:800;line-height:1.7"></div>'
 +'<button id="tim84-push" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0">تفعيل الإشعارات الفورية</button>'
 +'<button id="tim91-copy-link" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#0f766e;color:#fff;font-weight:900;border:0;margin-top:8px">📋 نسخ رابط التطبيق — افتح في Chrome وثبّته</button>'
 +'<p style="font-size:12px;color:#475569;margin:8px 0 0;line-height:1.7">لإشعارات خارج التطبيق: انسخ الرابط، افتحه في <b>Chrome</b>، من قائمة ⋮ اختر <b>تثبيت التطبيق / إضافة إلى الشاشة الرئيسية</b>، افتحه من الأيقونة ثم اضغط تفعيل الإشعارات واسمح.</p>'
 +'<button id="tim84-close" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:8px">إغلاق</button></div>';
 document.body.appendChild(box);
 box.querySelector('#tim84-close').onclick=function(){box.remove();};
 loadAnn85(box);
 box.querySelector('#tim84-push').onclick=function(){var s=box.querySelector('#tim91-push-status');if(s){s.style.display='block';s.textContent='جارٍ تفعيل الإشعارات…';}if(window.__timPush67&&window.__timPush67.enable)window.__timPush67.enable();};
 box.querySelector('#tim91-copy-link').onclick=function(){var s=box.querySelector('#tim91-push-status');if(s)s.style.display='block';copyAppLink91(s);};
}

function tim92DeviceProof(code){if(code)return code;try{var r=JSON.parse(localStorage.getItem('tim_device_session_v1')||'null');if(r&&r.token)return String(r.token);}catch(e){}return '';}
function loadAnn85(box){
 var list=box.querySelector('#tim85-ann-list');var b=window.__tim68Bridge||window.__tim66Bridge;
 function show(items){list.innerHTML='';if(!items||!items.length){list.textContent='لا تعاميم جديدة الآن.';return;}
  items.slice(0,10).forEach(function(a){var d=document.createElement('div');d.style.cssText='border:1px solid #e5e7eb;border-radius:12px;padding:10px;margin:6px 0;background:#f8fafc';
   var t=document.createElement('div');t.style.fontWeight='900';t.textContent='📢 '+(a.title||a.subject||'تعميم');
   var bd=document.createElement('div');bd.style.color='#475569';bd.textContent=String(a.body||a.message||a.text||'').slice(0,220);
   d.appendChild(t);d.appendChild(bd);list.appendChild(d);});}
 if(!b||!b.rpc){show([]);return;}
 var r=role(),fn,args;
 if(r==='Representative'){fn='tim_rep_list_announcements';args={};}
 else if(r==='Student'){fn='tim_list_my_announcements';args={p_reg_id:b.reg?b.reg():'',p_code:tim92DeviceProof(b.code?b.code():'')};}
 else{fn='tim_list_announcements';args={p_code:b.actorCode?b.actorCode():''};}
 Promise.resolve(b.rpc(fn,args,12000)).then(function(res){
   var data=res&&(res.data!==undefined?res.data:res);
   if(data&&data.ok===false&&data.error==='auth_required'){list.textContent='🔒 سجّل دخولك كطالب مربوط برقم القيد أولاً لتصلك تعاميم مجموعتك هنا.';return;}
   if(r==='Student'&&!(b.reg&&b.reg())){list.textContent='🔒 سجّل دخولك كطالب مربوط برقم القيد أولاً لتصلك تعاميم مجموعتك هنا.';return;}
   show(Array.isArray(data)?data:(data&&Array.isArray(data.items)?data.items:[]));
 }).catch(function(){list.textContent='تعذر تحميل التعاميم الآن — افتح قسم التعاميم.';});
}
function hideAccounts85(){
 if(role()==='Super Admin')return;
 document.querySelectorAll('[data-view="accounts"],[data-module="accounts"],[data-nav-jump="accounts"],[data-quick-view="accounts"]').forEach(function(el){el.style.setProperty('display','none','important');el.setAttribute('aria-hidden','true');});
 document.querySelectorAll('button,a').forEach(function(el){
   if((el.textContent||'').trim().includes('الحسابات والصلاحيات')){el.style.setProperty('display','none','important');el.setAttribute('aria-hidden','true');}
 });
}
function tim85ScrollSchedule(){
 var cands=[...document.querySelectorAll('h1,h2,h3,button,section,div')].filter(function(el){
   var t=(el.textContent||'').trim();
   return el.children.length<8&&(/تنسيق الجدول العملي|تنسيق الجدول النظري|نشر الجدول للطلاب|الجدول الرئيسي/.test(t));
 });
 var target=cands.sort(function(a,b){return a.textContent.length-b.textContent.length;})[0]
   ||document.querySelector('[data-tim84-schedule],#tim-b2-today,main');
 if(target){target.scrollIntoView({behavior:'smooth',block:'start'});
   target.style.outline='3px solid #f59e0b';setTimeout(function(){target.style.outline='';},1600);}
 else window.scrollBy({top:window.innerHeight*.8,behavior:'smooth'});
}
function tick(){
 hideAccounts85();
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
 var sch=e.target.closest&&e.target.closest('[data-tim-b2-go="master-schedule"]');
 if(sch){e.preventDefault();e.stopImmediatePropagation();tim85ScrollSchedule();return;}
 var b=e.target.closest&&e.target.closest('#tim-push67-btn,[data-tim74="tim-push67-btn"]');
 if(b){e.preventDefault();e.stopImmediatePropagation();notifPanel();return;}
 /* Bundle91: opening help (or any modal trigger) closes notifications+toast: single modal */
 var h=e.target.closest&&e.target.closest('#tim-help-btn');
 if(h){var n=document.getElementById('tim84-notif');if(n)n.remove();var t=document.getElementById('tim88-toast');if(t)t.remove();}
},true);
try{new MutationObserver(function(){hideAccounts85();}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
var lastY=window.scrollY,idle85=null;
window.addEventListener('scroll',function(){
 var d=document.getElementById('tim74-dock');if(!d)return;
 var y=window.scrollY;
 if(y>lastY+8&&y>240)d.classList.add('tim85-dock-hidden');else d.classList.remove('tim85-dock-hidden');
 lastY=y;clearTimeout(idle85);idle85=setTimeout(function(){d.classList.remove('tim85-dock-hidden');},1800);
},{passive:true});
function tim93LoaderTimeout(){document.querySelectorAll('div,p').forEach(function(el){if(el.children.length===0&&/^جارٍ (جلب|تحميل)/.test((el.textContent||'').trim())&&!el.dataset.tim93){el.dataset.tim93='1';var t=el;setTimeout(function(){if(t.isConnected&&/^جارٍ (جلب|تحميل)/.test((t.textContent||'').trim()))t.textContent=navigator.onLine?'⚠️ تعذر التحميل — تحقق من الاتصال ثم أعد فتح القسم.':'📴 دون اتصال — تُعرض آخر نسخة محفوظة إن وجدت.';},8000);}});}
setInterval(function(){tick();tim93LoaderTimeout();},2500);setTimeout(tick,800);
window.__tim84={notifPanel:notifPanel,tim85ScrollSchedule:tim85ScrollSchedule,hideAccounts85:hideAccounts85,closeOtherModals91:closeOtherModals91,copyAppLink91:copyAppLink91};
})();
