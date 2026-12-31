/* Bundle132 practical interface — واجهة عملية أكثر.
   One fixed quick-actions strip (static reserved HTML, in flow,
   never floating/covering) with the daily tasks of each role one
   tap away from ANY screen. Every button drives the app's own
   real navigation/buttons (nav-btn data-view, compose, affairs,
   results, today tab, publish form) — no fake data, no dead
   buttons, nothing hidden: the ☰ drawer keeps every tool.
   Badges reuse the app's existing real badge counts.
   Anti-flicker kept: paint only when the signature changes,
   reserved height from first paint, no observers, no rebuild
   while typing (this strip never touches the view). */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return (b&&b.role&&b.role())||'';}catch(e){return '';}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}

/* Pure logic (tested): daily tasks per role. view = real nav view,
   act = real in-app element driven after navigation. */
function actionsForRole132(r,isEn){
  var L=function(ar,enTxt){return isEn?enTxt:ar;};
  if(r==='Student')return[
    {id:'today',icon:'📅',label:L('جدولي اليوم','Today'),view:'student-portal',act:'today-tab'},
    {id:'ann',icon:'📢',label:L('الإعلانات','Notices'),view:'announcements',badge:'tim-ann-badge84'},
    {id:'lib',icon:'📚',label:L('المحاضرات','Lectures'),view:'library',badge:'tim-lib-badge61'},
    {id:'results',icon:'📊',label:L('نتيجتي','My result'),view:'student-portal',act:'my-results'}];
  if(r==='Doctor')return[
    {id:'today',icon:'🩺',label:L('محاضراتي اليوم','My lectures'),view:'doctor-portal',act:'doctor-today'},
    {id:'upload',icon:'⬆️',label:L('رفع محاضرة','Upload'),view:'doctor-portal',act:'upload-form'},
    {id:'ann',icon:'📢',label:L('الإعلانات','Notices'),view:'announcements',badge:'tim-ann-badge84'},
    {id:'lib',icon:'📚',label:L('المكتبة','Library'),view:'library',badge:'tim-lib-badge61'},
      {id:'roster',icon:'🗂️',label:L('منظّم الكشوف','Rosters'),act:'organizer'}];
  if(r==='Representative'||r==='Admin'||r==='Super Admin'){
    var staff=[
      {id:'ann-post',icon:'📣',label:L('نشر إعلان','Post notice'),view:'announcements',act:'compose'},
      {id:'sched',icon:'🗓️',label:L('نشر الجدول','Schedule'),view:'master-schedule',act:'publish-btn'},
      {id:'affairs',icon:'🎓',label:L('شؤون الطلاب','Students'),act:'affairs'},
      {id:'att',icon:'✅',label:L('الحضور','Attendance'),view:'attendance-sheets'},
      {id:'roster',icon:'🗂️',label:L('منظّم الكشوف','Rosters'),act:'organizer'}];
    if(r==='Super Admin')staff.push(
      {id:'unis',icon:'🌍',label:L('الجامعات','Universities'),act:'universities'});
    return staff;
  }
  return[];
}
window.tim132Actions=actionsForRole132;

function badgeCount(id){
  if(!id)return 0;
  var el=document.getElementById(id);
  if(!el||el.classList.contains('hidden'))return 0;
  var n=parseInt(String(el.textContent||'').replace(/\D/g,''),10);
  return isNaN(n)?0:n;
}
function activeView(){
  var el=document.querySelector('.nav-btn.active[data-view]');
  return el?el.getAttribute('data-view'):'';
}
var lastSig='';
function paint(){
  var strip=document.getElementById('tim132-quick');
  if(!strip)return;
  var r=role(),acts=actionsForRole132(r,en()),av=activeView();
  var sig=r+'|'+en()+'|'+av+'|'+acts.map(function(a){return a.id+':'+badgeCount(a.badge);}).join(',');
  if(sig===lastSig)return; /* write only on change: no repaint churn */
  lastSig=sig;
  if(!acts.length){strip.innerHTML='';strip.style.display='none';return;}
  strip.style.display='flex';
  strip.innerHTML=acts.map(function(a){
    var n=badgeCount(a.badge);
    var on=a.view&&a.view===av;
    return '<button type="button" data-tim132="'+a.id+'" aria-label="'+esc(a.label)+(n?' ('+n+')':'')+'"'
      +' style="flex:1 0 auto;min-width:70px;min-height:52px;border-radius:14px;cursor:pointer;'
      +'border:2px solid '+(on?'#5B63F6':'#e2e8f0')+';background:'+(on?'#eef0ff':'#fff')+';'
      +'color:#0f172a;font-weight:900;font-size:12px;padding:4px 6px;position:relative;'
      +'display:flex;flex-direction:column;align-items:center;justify-content:center;gap:1px;touch-action:manipulation">'
      +'<span style="font-size:18px;line-height:1">'+a.icon+'</span>'
      +'<span style="white-space:nowrap">'+esc(a.label)+'</span>'
      +(n?'<span style="position:absolute;top:3px;inset-inline-end:5px;background:#e11d48;color:#fff;'
        +'border-radius:999px;min-width:19px;height:19px;font-size:11px;line-height:19px;padding:0 4px">'+n+'</span>':'')
      +'</button>';
  }).join('');
}
function go(view){
  var btn=document.querySelector('.nav-btn[data-view="'+view+'"]');
  if(btn){btn.click();return true;}
  return false;
}
function scrollToEl(sel){
  var el=document.querySelector(sel);
  if(!el)return false;
  try{el.scrollIntoView({behavior:'smooth',block:'start'});}catch(e){el.scrollIntoView();}
  var old=el.style.outline;
  el.style.outline='3px solid #f59e0b';el.style.outlineOffset='2px';
  setTimeout(function(){el.style.outline=old;},1600);
  return true;
}
function run(act){
  var acts=actionsForRole132(role(),en());
  var a=null;acts.forEach(function(x){if(x.id===act)a=x;});
  if(!a)return;
  if(a.act==='organizer'){
    if(window.__tim133&&window.__tim133.open){window.__tim133.open();return;}
    return;
  }
  if(a.act==='affairs'){
    var ab=document.getElementById('tim89-affairs-btn');
    if(ab){ab.click();return;}
    go('dashboard');return;
  }
  if(a.act==='universities'){
    if(window.__tim131&&window.__tim131.open){window.__tim131.open();return;}
    var chip=document.getElementById('tim131-scope-chip');if(chip)chip.click();
    return;
  }
  if(a.view)go(a.view);
  /* Let the real view render, then drive its real control. */
  setTimeout(function(){
    if(a.act==='today-tab'){
      var t=document.querySelector('[data-sp-tab="today"]');
      if(t&&t.className.indexOf('bg-[#5B63F6]')===-1)t.click();
      setTimeout(function(){scrollToEl('#tim-fix9-lec-list');},80);
    }else if(a.act==='doctor-today'){
      var d=document.querySelector('[data-dp-tab="today"]');
      if(d)d.click();
    }else if(a.act==='my-results'){
      var rb=document.getElementById('sp-my-results-btn');
      if(rb){rb.click();setTimeout(function(){scrollToEl('#sp-my-results-box');},150);}
      else scrollToEl('#view-container');
    }else if(a.act==='upload-form'){
      scrollToEl('#dp-publish-form');
    }else if(a.act==='compose'){
      var cb=document.getElementById('tim-ann-compose84');
      if(cb)cb.click();
      setTimeout(function(){scrollToEl('#tim-ann-title84');},120);
    }else if(a.act==='publish-btn'){
      /* Never auto-publish: bring the real publish button to hand. */
      if(!scrollToEl('#ms-publish-btn'))scrollToEl('#s115-publish');
    }
    paint();
  },120);
}
function mount(){
  var strip=document.getElementById('tim132-quick');
  if(!strip)return false;
  if(!strip.dataset.tim132Bound){
    strip.dataset.tim132Bound='1';
    strip.addEventListener('click',function(e){
      var b=e.target.closest&&e.target.closest('[data-tim132]');
      if(b)run(b.getAttribute('data-tim132'));
    });
    /* Refresh role/active/badges after any app interaction,
       signature-guarded so unchanged state writes nothing. */
    document.addEventListener('click',function(){setTimeout(paint,350);},true);
  }
  paint();
  return role()!=='';
}
var tries132=0;
(function boot132(){
  if(mount())return;
  if(++tries132<20)setTimeout(boot132,400);
})();
window.__tim132={paint:paint,run:run};
})();
