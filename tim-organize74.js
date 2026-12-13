/* Bundle 74: clean organization. One dock instead of floating clutter;
   student sections grouped; Google-linked student returning after app
   kill (sessionStorage gone, no personal code in memory) must enter
   personal code. Reload keeps sessionStorage -> no re-ask. Staff and
   fresh sign-in (personal code in memory) unaffected. */
(function(){
'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
var GROUPS=[
 {title:'✨ ميزات جديدة',items:[['tim75-btn','✨ ميزات جديدة — ساعات مكتبية وبطاقات وخطة اختبار'],['tim76-btn','🚀 مراجع وميزات ٢ — كتب وفيديو وتقييم وQR'],['tim78-btn','🌍 نظامي العالمي — واجبات وتقدمي ومجموعات']]},
 {title:'📚 دراستي',items:[['tim69-btn','📚 خطة مذاكرتي وملاحظاتي'],['tim70-btn','🃏 بطاقاتي وعلاماتي ولوحة الخدمات']]},
 {title:'🧭 خدماتي',items:[['tim71-btn','🔗 مشاركة وتكاملات'],['tim-push67-btn','🔔 إشعارات'],['tim68-fb-btn','💬 اقتراحاتي للمشرف العام']]},
 {title:'🎛️ إدارتي',admin79:true,items:[['tim68-sa-btn','🎛️ مركز تحكم المشرف العام','saOnly'],['tim72-btn','🏛️ الكليات والدفعات — إضافة كلية','saOnly'],['tim77-btn','🩺 صحة النظام والتدقيق']]}
];
function role79(){var b=bridge();try{return (b&&b.role&&b.role())||'';}catch(e){return '';}}
function signedIn79(){if(!role79())return false;var g=document.getElementById('prod-access-gate');if(g&&!g.classList.contains('hidden'))return false;return true;}
function isAdmin79(){var r=role79();return r==='Super Admin'||r==='Admin'||r==='Representative';} function isSA79(){return role79()==='Super Admin';}
function collect(){
  var found=[];
  GROUPS.forEach(function(g){
    if(g.admin79&&!isAdmin79()){g.items.forEach(function(it){var e=document.getElementById(it[0]);if(e)e.style.setProperty('display','none','important');});return;} if(g.admin79){g.items.forEach(function(it){if(it[2]==='saOnly'&&!isSA79()){var e=document.getElementById(it[0]);if(e)e.style.setProperty('display','none','important');}});}
    g.items.forEach(function(it){
      if(it[2]==='saOnly'&&!isSA79())return;
      var el=document.getElementById(it[0]);
      if(el){el.style.setProperty('display','none','important');found.push({group:g.title,id:it[0],label:it[1]});}
    });
  });
  return found;
}
function dock(){
  /* Bundle106 owner: NO floating icons on the front. Features live
     inside the top \u2630 drawer (sidebar beside the logo). */
  var items=collect();
  var old=document.getElementById('tim74-dock'); if(old)old.remove();
  var oldMenu=document.getElementById('tim74-menu'); if(oldMenu)oldMenu.remove();
  var nav=document.querySelector('#sidebar nav'); if(!nav)return;
  var box=document.getElementById('tim106-features');
  if(!signedIn79()){if(box)box.remove();return;}
  if(!box){box=document.createElement('div');box.id='tim106-features';nav.appendChild(box);}
  var html='<div style="font-weight:900;margin:14px 0 4px;color:#5B63F6">\u2728 الميزات والأقسام</div>'
    +'<div style="font-size:11px;color:#64748b;margin-bottom:6px">أقسام الطالب: محاضراتي وجدولي \u00b7 حضوري ونتائجي \u00b7 اختباراتي \u00b7 تعاميمي</div>';
  var last='';
  items.forEach(function(it){
    if(it.group!==last){html+='<div style="font-weight:800;margin:10px 0 4px;font-size:13px">'+it.group+'</div>';last=it.group;}
    html+='<button type="button" data-tim74="'+it.id+'" style="display:block;width:100%;text-align:start;padding:11px;border:1px solid #e5e7eb;border-radius:12px;background:#f8fafc;margin:4px 0;cursor:pointer;font-family:inherit;font-weight:700;font-size:13px">'+it.label+'</button>';
  });
  if(!items.length)html+='<div style="color:#64748b;font-size:12px">جار\u064d تجهيز الميزات\u2026</div>';
  if(box.__tim106html!==html){box.__tim106html=html;box.innerHTML=html;
    box.querySelectorAll('[data-tim74]').forEach(function(b){
      b.onclick=function(){var t=document.getElementById(b.getAttribute('data-tim74'));if(t)t.click();};
    });}
}
function needsGate(){
  var b=bridge(); if(!b)return false;
  var role='';try{role=b.role();}catch(e){}
  if(role!=='Student')return false; /*tim102 proven Rep/Admin/Doctor never code-gated*/ try{var _s102=JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||localStorage.getItem('tim-google-session')||'null');if(_s102&&/Representative|Admin|Doctor|مندوب/.test(String(_s102.role||'')))return false;}catch(e){}
  var reg='';try{reg=b.reg();}catch(e){}
  if(!reg)return false;
  var alive=false;try{alive=sessionStorage.getItem('tim74_alive')==='1';}catch(e){}
  if(alive)return false;
  var code='';try{code=b.code();}catch(e){}
  if(code){try{sessionStorage.setItem('tim74_alive','1');}catch(e){}return false;}
  return true;
}
function gate(){
  if(document.getElementById('tim74-gate'))return;
  var b=bridge();var reg='';try{reg=b.reg();}catch(e){}
  var box=document.createElement('div');box.id='tim74-gate';box.setAttribute('role','dialog');box.setAttribute('aria-label','إدخال الرمز الشخصي');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.92);display:flex;align-items:center;justify-content:center;padding:18px';
  box.innerHTML='<div style="background:#fff;border-radius:20px;padding:22px;width:min(380px,94vw);text-align:center;font-family:inherit">'
    +'<div style="font-size:34px">🔐</div><h2 style="font-weight:900">أهلًا بعودتك</h2>'
    +'<p style="color:#475569;font-size:14px">أدخل رمزك الشخصي المرتبط بحساب Google للمتابعة. لن يُطلب منك أثناء استخدامك التطبيق.</p>'
    +'<div style="display:flex;gap:6px"><input id="tim74-code" type="password" autocomplete="current-password" placeholder="رمزك الشخصي" style="flex:1;padding:13px;border:1px solid #cbd5e1;border-radius:12px;font-family:inherit">'
    +'<button id="tim74-eye" type="button" aria-label="إظهار الرمز" style="width:48px;border:1px solid #cbd5e1;border-radius:12px;background:#f8fafc;cursor:pointer">👁️</button></div>'
    +'<div id="tim74-err" style="color:#dc2626;font-size:13px;min-height:20px;margin:6px 0"></div>'
    +'<button id="tim74-go" type="button" style="width:100%;padding:14px;border:none;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;cursor:pointer;font-family:inherit">دخول ✓</button></div>';
  document.body.appendChild(box);
  var inp=box.querySelector('#tim74-code'),eye=box.querySelector('#tim74-eye');
  eye.onclick=function(){inp.type=inp.type==='password'?'text':'password';eye.textContent=inp.type==='password'?'👁️':'🙈';};
  box.querySelector('#tim74-go').onclick=async function(){
    var err=box.querySelector('#tim74-err');err.textContent='جارٍ التحقق…';
    var r=null;try{r=await b.rpc('tim_bundle74_return_proof74',{p_reg_id:reg,p_code:inp.value});
      if(r&&r.kind==='missing')r=await b.rpc('tim_bundle69_task_list69',{p_reg_id:reg,p_code:inp.value});}catch(e){}
    var ok=!!(r&&r.data&&r.data.ok===true);
    if(ok){window.__timStudentPersonalCode=inp.value;try{sessionStorage.setItem('tim74_alive','1');}catch(e){}box.remove();}
    else err.textContent='رمز غير صحيح، حاول مرة أخرى.';
  };
  inp.focus();
}
function openMenu79(){dock();if(!signedIn79())return;var sb=document.getElementById('sidebar');if(sb){sb.style.visibility='visible';sb.classList.remove('translate-x-full');}var ov=document.getElementById('sidebar-overlay');if(ov)ov.classList.remove('hidden');var f=document.getElementById('tim106-features');if(f)f.scrollIntoView({block:'start'});}
function wire79(){['tim81-features-strip','tim79-features-nav'].forEach(function(id){var e=document.getElementById(id);if(e&&!e.__tim79){e.__tim79=true;e.addEventListener('click',openMenu79);}});}
function tick(){wire79();dock();if(needsGate())gate();}
try{new MutationObserver(function(){collect();}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',function(){setTimeout(tick,1200);});
else setTimeout(tick,1200);
setInterval(tick,4000);
})();
