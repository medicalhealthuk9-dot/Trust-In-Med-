/* Bundle100: simple easy app. Fewer top buttons, one features entry,
   Arabic labels, clear sections per role, onboarding once.
   Logos (channel + scientific committee) always preserved visible. */
(function(){'use strict';
function role(){var b=window.__tim68Bridge||window.__tim66Bridge;try{return b&&b.role?b.role():'';}catch(e){return '';}}
function signedIn(){if(!role())return false;var g=document.getElementById('prod-access-gate');return !(g&&!g.classList.contains('hidden'));}
var GUIDES={
 'Student':'دراستي: جدولي ومحاضراتي · حضوري ونتائجي · اختباراتي · تعاميمي · حسابي',
 'Doctor':'محاضراتي: مادتي ومجموعاتي · رفع المحاضرة · الحضور · تعاميمي',
 'Representative':'شؤون الطلاب · جدولي ونشر الجداول · الحضور · التعاميم · حسابي',
 'Admin':'شؤون الطلاب · الجداول · الحضور · المستخدمون · التقارير',
 'Super Admin':'شؤون الطلاب · الجداول · الحضور · المستخدمون · الإعدادات'};
function tim100RoleGuide(){return GUIDES[role()]||'جدولي · محاضراتي · تعاميمي · حسابي';}
function tim100TopBar(){
  var strip=document.getElementById('tim81-features-strip');
  if(strip){
    strip.textContent='✨ الميزات';
    strip.setAttribute('aria-label','الميزات والأقسام');
    var bar=strip.parentElement;
    if(bar&&!bar.id){bar.id='tim100-topbar';
      bar.style.cssText='display:flex;flex-wrap:wrap;gap:8px;justify-content:center;align-items:center;padding:8px 10px;background:#fffbeb;border-bottom:1px solid #fde68a';}
  }
  /* Preview is a staff tool, not a front button: move into ☰ menu. */
  var pv=document.getElementById('tim87-preview-btn');
  if(pv)pv.style.setProperty('display','none','important');
  /* Duplicate features entry in sidebar: dock/strip is the one entry. */
  var dup=document.getElementById('tim79-features-nav');
  if(dup)dup.style.setProperty('display','none','important');
  /* Update lives in the menu, not floating over content. */
  var up=document.getElementById('tim97-update-btn');
  if(up)up.style.setProperty('display','none','important');
  /* Compact the remaining top buttons (affairs / complaint / features). */
  ['tim89-affairs-btn','tim89-complaint-btn','tim81-features-strip'].forEach(function(id){
    var e=document.getElementById(id);if(!e)return;
    e.style.minHeight='48px';e.style.fontSize='15px';e.style.padding='10px 18px';e.style.margin='0';
  });
  /* Logos: never hide header images. */
  document.querySelectorAll('header img').forEach(function(img){
    img.style.removeProperty('display');img.style.visibility='visible';
    if(!img.title)img.title='شعار Trust in Med';
  });
}
function menuExtras100(){
  var menu=document.getElementById('tim74-menu');
  if(!menu||menu.querySelector('#tim100-extras'))return;
  var box=document.createElement('div');box.id='tim100-extras';
  box.style.cssText='border-top:2px solid #e5e7eb;margin-top:10px;padding-top:10px';
  var guide=document.createElement('div');
  guide.style.cssText='font-size:13px;color:#334155;font-weight:800;line-height:1.8;margin-bottom:8px';
  guide.textContent='أقسامك: '+tim100RoleGuide();
  box.appendChild(guide);
  function add(label,fn){
    var b=document.createElement('button');b.type='button';b.textContent=label;
    b.style.cssText='display:block;width:100%;text-align:start;padding:12px;border:1px solid #e5e7eb;border-radius:12px;background:#fff;margin:4px 0;cursor:pointer;font-family:inherit;font-weight:800;min-height:48px';
    b.onclick=function(){menu.remove();fn();};box.appendChild(b);
  }
  var r=role();
  if(r==='Super Admin'||r==='Representative')
    add('🧪 معاينة كطالب تجريبي',function(){
      if(window.__tim87&&window.__tim87.openPreview)window.__tim87.openPreview();
      else{var p=document.getElementById('tim87-preview-btn');if(p)p.click();}
    });
  add('🔄 تحديث التطبيق',function(){
    if(window.timForceUpdate97)window.timForceUpdate97();
    else{var u=document.getElementById('tim97-update-btn');if(u)u.click();}
  });
  add('❓ كيفية استخدام التطبيق',function(){
    var h=document.getElementById('tim-help-btn');if(h)h.click();
  });
  menu.appendChild(box);
}
function onboarding100(){
  if(!signedIn()||document.getElementById('tim100-onboard'))return;
  var key='tim100_onboard_'+role();
  try{if(localStorage.getItem(key)==='1')return;}catch(e){}
  var card=document.createElement('div');card.id='tim100-onboard';
  card.setAttribute('role','dialog');card.setAttribute('aria-label','ابدأ من هنا');
  card.style.cssText='position:fixed;bottom:140px;inset-inline:14px;z-index:1465;max-width:460px;margin:auto;background:#fff;color:#0f172a;border:2px solid #5B63F6;border-radius:18px;padding:16px;box-shadow:0 12px 32px rgba(0,0,0,.3);font-family:inherit';
  card.innerHTML='<div style="font-weight:900;font-size:17px">👋 ابدأ من هنا</div>'
    +'<div style="font-size:14px;line-height:1.9;color:#334155;margin:6px 0">١) أقسامك في القائمة الجانبية.<br>٢) كل الميزات من زر <b>☰ الميزات</b> بالأسفل.<br>٣) '+tim100RoleGuide()+'</div>'
    +'<button id="tim100-onboard-ok" type="button" style="width:100%;min-height:48px;border:0;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;cursor:pointer">فهمت ✓</button>';
  document.body.appendChild(card);
  card.querySelector('#tim100-onboard-ok').onclick=function(){
    try{localStorage.setItem(key,'1');}catch(e){}card.remove();
  };
}
function tick100(){tim100TopBar();menuExtras100();onboarding100();}
try{new MutationObserver(function(){tim100TopBar();menuExtras100();})
  .observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
setInterval(tick100,3000);setTimeout(tick100,900);
window.__tim100={topBar:tim100TopBar,guide:tim100RoleGuide};
})();
