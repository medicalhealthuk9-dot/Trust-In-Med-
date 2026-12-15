/* Bundle129 role-switch blank-main fix.
   ROOT: Bundle125 anti-stuck guards hid the switch gate itself:
   (1) index CSS html[data-tim-session="1"] #prod-access-gate
       {display:none!important} hid the gate even when 🔑 opened it
       intentionally for role switch;
   (2) tim-fix125 restore() hid the gate whenever session alive,
       leaving #app-shell.tim-gate-open (main row display:none)
       + body.tim-login-page -> blank main, no code prompt.
   Fix: explicit switch mode (html.tim129-switch) exempt from both;
   code prompt opened+focused; cancel/back/Escape closes gate AND
   un-hides main, session untouched; watchdog un-blanks any
   gate-hidden + shell-hidden state. Success entry (gate gains
   .hidden via closeProdGate) exits switch mode, never reopens. */
(function(){'use strict';
function gate(){return document.getElementById('prod-access-gate');}
function switching(){return document.documentElement.classList.contains('tim129-switch');}
function shouldForce(switchOn,gateHiddenClass){return !!(switchOn&&!gateHiddenClass);}
window.tim129ShouldForce=shouldForce;
function toast(m){try{if(window.showToast)showToast(m,'info');}catch(e){}}
function showPrompt(){
 var g=gate();if(!g)return false;
 document.documentElement.classList.add('tim129-switch');
 g.classList.remove('hidden');g.classList.add('flex');
 g.style.setProperty('display','flex','important');
 var ctl=document.getElementById('prod-gate-switch-ctl79');
 if(ctl){ctl.classList.remove('hidden');ctl.classList.add('flex');}
 var back=document.getElementById('prod-gate-back79');
 if(back)back.textContent='✖ إلغاء — رجوع لصلاحيتي الحالية';
 var det=document.getElementById('prod-gate-code-details');if(det)det.open=true;
 var inp=document.getElementById('prod-gate-inp');
 try{g.scrollIntoView({behavior:'smooth',block:'start'});}catch(e){}
 if(inp)setTimeout(function(){try{inp.focus();}catch(e){}},80);
 return true;
}
function cancel(){
 var g=gate();
 document.documentElement.classList.remove('tim129-switch');
 if(g){g.classList.add('hidden');g.classList.remove('flex');g.style.removeProperty('display');}
 var ctl=document.getElementById('prod-gate-switch-ctl79');
 if(ctl){ctl.classList.add('hidden');ctl.classList.remove('flex');}
 var sh=document.getElementById('app-shell');if(sh)sh.classList.remove('tim-gate-open');
 document.body.classList.remove('tim-login-page');
 try{window.scrollTo({top:0,behavior:'smooth'});}catch(e){}
 toast('أُلغي تبديل الصلاحية — جلستك الحالية محفوظة كما هي.');
}
window.tim129CancelSwitch=cancel;window.tim129ShowSwitch=showPrompt;
/* 🔑 : mark switch BEFORE app handler opens gate, then guarantee prompt */
document.addEventListener('click',function(ev){
 var b=ev.target.closest&&ev.target.closest('#tim-role-switch-btn');if(!b)return;
 document.documentElement.classList.add('tim129-switch');
 setTimeout(function(){showPrompt();},60);
 setTimeout(function(){if(switching())showPrompt();},420);
},true);
/* cancel/back: capture so it always un-blanks, session preserved.
   (App back79 also closes gate; ours additionally clears shell.) */
document.addEventListener('click',function(ev){
 var b=ev.target.closest&&ev.target.closest('#prod-gate-back79');if(!b)return;
 ev.preventDefault();ev.stopImmediatePropagation();cancel();
},true);
document.addEventListener('keydown',function(ev){
 if(ev.key==='Escape'&&switching())cancel();
},true);
/* watchdog: never blank main.
   - switch on + gate not .hidden (CSS hid it) -> force prompt visible
   - switch on + gate .hidden (success/back) -> exit switch, un-hide main
   - no switch + gate hidden + shell tim-gate-open -> un-hide main */
function watchdog(){
 var g=gate();if(!g)return;
 var hiddenClass=g.classList.contains('hidden');
 if(shouldForce(switching(),hiddenClass)){
   if(getComputedStyle(g).display==='none')showPrompt();
   return;
 }
 if(switching()&&hiddenClass)document.documentElement.classList.remove('tim129-switch');
 if(hiddenClass){
   var sh=document.getElementById('app-shell');
   if(sh&&sh.classList.contains('tim-gate-open'))sh.classList.remove('tim-gate-open');
   if(document.body.classList.contains('tim-login-page'))document.body.classList.remove('tim-login-page');
   g.style.removeProperty('display');
 }
}
var pending=0;
function schedule(){if(pending)return;pending=setTimeout(function(){pending=0;try{watchdog();}catch(e){}},250);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',watchdog);else watchdog();
new MutationObserver(schedule).observe(document.documentElement,{attributes:true,attributeFilter:['class'],subtree:true});
})();
