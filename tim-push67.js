// Bundle 67 Web Push + Bundle128 auto-enable for every student.
// Honest browser limit: no site can enable notifications silently
// for everyone. If permission is ALREADY granted, entry subscribes
// + cloud-saves automatically (no tap). If permission is still
// 'default', the browser requires the student's own tap, so ONE
// clear banner button asks. Denied/unsupported get honest guidance.
// Dead-8 remain ممنوعة قصدًا (owner decision). Scoped send only: publish/announcement/lecture/results hooks call
// notify with their real scope — never a toast-text observer to ALL.
(function(){'use strict';
function toast(m){try{
 var inline=document.getElementById('tim91-push-status');
 if(inline&&document.getElementById('tim84-notif')){inline.style.display='block';inline.textContent=m;var oldT=document.getElementById('tim88-toast');if(oldT)oldT.remove();return;}
 var old=document.getElementById('tim88-toast');if(old)old.remove();
 var d=document.createElement('div');d.id='tim88-toast';d.setAttribute('role','status');d.setAttribute('aria-live','polite');
 d.style.cssText='position:fixed;top:calc(env(safe-area-inset-top,0px) + 10px);inset-inline:14px;max-width:520px;margin:auto;z-index:1600;background:#0f172a;color:#fff;border-radius:16px;padding:14px 16px;font-weight:800;font-family:inherit;box-shadow:0 10px 30px rgba(0,0,0,.35);text-align:center';
 d.textContent=m;var x=document.createElement('button');x.type='button';x.textContent='✕';x.setAttribute('aria-label','إغلاق');
 x.style.cssText='margin-inline-start:10px;background:#fff;color:#0f172a;border:0;border-radius:999px;width:32px;height:32px;font-weight:900';
 x.onclick=function(){d.remove();};d.appendChild(x);document.body.appendChild(d);
 setTimeout(function(){if(d.isConnected)d.remove();},9000);}catch(e){}}
function b64(s){var p='='.repeat((4-s.length%4)%4);var b=(s+p).replace(/-/g,'+').replace(/_/g,'/');var r=atob(b);var a=new Uint8Array(r.length);for(var i=0;i<r.length;i++)a[i]=r.charCodeAt(i);return a;}
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function creds(){var b=bridge(),reg='',code='',role='';
 try{reg=(b&&b.reg&&b.reg())||'';}catch(e){}
 try{code=(b&&b.actorCode&&b.actorCode())||(b&&b.code&&b.code())||'';}catch(e){}
 try{role=(b&&b.role&&b.role())||'';}catch(e){}
 if(!reg){try{var gs=JSON.parse(localStorage.getItem('trust_in_med_google_session_v1')||'null');if(gs&&gs.linked_student_id)reg=String(gs.linked_student_id);}catch(e){}}
 return{reg:String(reg||''),code:String(code||''),role:String(role||'')};
}
function signedIn(){var c=creds();return !!(c.reg||c.code);}
function supported(){return ('serviceWorker' in navigator)&&('PushManager' in window)&&('Notification' in window);}
function scopeFor(label){
 var t=String(label||'').trim();if(!t)return '';
 if(/^(all|الكل|الجميع)$/i.test(t))return 'ALL';
 if(/^theo-A$/i.test(t)||/^Group A/i.test(t)||t.indexOf('البنات')>=0&&/Group A|نظري A/.test(t))return 'THEO-A';
 if(/^theo-B$/i.test(t)||/^Group B/i.test(t)||t.indexOf('العيال')>=0&&/Group B|نظري B/.test(t))return 'THEO-B';
 var m=t.match(/^(?:prac-|Practical Group\s*0*|عملي\s*[-–—]?\s*(?:المجموعة\s*)?0*)(\d{1,2})$/i);
 if(m)return 'PRAC-'+parseInt(m[1],10);
 m=t.match(/Practical Group\s*0*(\d{1,2})/i);if(m)return 'PRAC-'+parseInt(m[1],10);
 if(/^PRAC-\d{1,2}$/i.test(t)||/^THEO-[AB]$/i.test(t))return t.toUpperCase();
 return '';
}
var busy=false,doneKey='';
async function enable(opts){
 opts=opts||{};
 if(busy)return{ok:false,error:'busy'};busy=true;
 try{
  if(!supported()){
   if(!opts.silent)toast('🔔 الإشعارات الفورية غير مدعومة في هذا المتصفح — افتح التطبيق في Chrome وثبّت التطبيق PWA (إضافة إلى الشاشة الرئيسية)، ثم فعّل الإشعارات. مركز الإشعارات داخل التطبيق يعمل.');
   return{ok:false,error:'unsupported'};}
  var perm=Notification.permission;
  if(perm==='default'){
   if(!opts.gesture)return{ok:false,error:'need_tap'};
   perm=await Notification.requestPermission();
  }
  if(perm!=='granted'){
   if(!opts.silent)toast('لم تسمح بالإشعارات — فعّلها من إعدادات المتصفح (أيقونة القفل بجانب العنوان ← الإشعارات ← سماح)، ثم عد للتطبيق وستُفعَّل تلقائيًا.');
   return{ok:false,error:'denied'};}
  var cfg;try{cfg=await(await fetch('/api/push')).json();}catch(e){cfg=null;}
  if(!cfg||!cfg.configured||!cfg.publicKey){
   if(!opts.silent)toast('الإشعارات الفورية لم تُفعَّل على الخادم بعد — مركز الإشعارات داخل التطبيق يعمل.');
   return{ok:false,error:'not_configured'};}
  var c=creds();
  if(!c.reg&&!c.code){
   if(!opts.silent)toast('سجّل دخولك أولاً لتفعيل الإشعارات.');
   return{ok:false,error:'no_session'};}
  var regSW=await navigator.serviceWorker.ready;
  var sub=await regSW.pushManager.getSubscription();
  if(!sub)sub=await regSW.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:b64(cfg.publicKey)});
  var key=c.reg+'|'+String(sub.endpoint||'').slice(-40);
  if(opts.auto&&doneKey===key)return{ok:true,already:true};
  var b=bridge(),r=null;
  if(b&&b.rpc){
   r=await b.rpc('tim_bundle94_push_subscribe94',{p_reg_id:c.reg,p_code:c.code,p_role:c.role||'Student',p_subscription:sub.toJSON()},10000).catch(function(){return null;});
   if(!r||!r.ok)r=await b.rpc('tim_bundle67_push_subscribe67',{p_reg_id:c.reg,p_code:c.code,p_subscription:sub.toJSON()},10000).catch(function(){return null;});
  }
  if(r&&r.ok){doneKey=key;try{localStorage.setItem('tim128_push_on',key);}catch(e){}
   hideBanner();
   if(!opts.silent)toast('✅ فُعّلت الإشعارات — ستصلك تنبيهات جدولك ومحاضراتك وتعاميمك ونتيجتك فور نشرها.');
   return{ok:true};}
  if(!opts.silent)toast('سمحت بالإشعارات لكن حفظ الاشتراك في السحابة لم يكتمل — أعد المحاولة بعد قليل.');
  return{ok:false,error:'cloud_save'};
 }catch(e){
  if(!opts.silent)toast('تعذر تفعيل الإشعارات — أعد المحاولة، وإن استمرت افتح التطبيق في Chrome مثبّتًا على الشاشة الرئيسية.');
  return{ok:false,error:'exception'};
 }finally{busy=false;}
}
function snoozed(){try{return Date.now()<Number(localStorage.getItem('tim128_push_snooze')||0);}catch(e){return false;}}
function snooze(days){try{localStorage.setItem('tim128_push_snooze',String(Date.now()+days*864e5));}catch(e){}hideBanner();}
function hideBanner(){var el=document.getElementById('tim128-push-banner');if(el)el.remove();}
function banner(kind){
 if(document.getElementById('tim128-push-banner')||snoozed())return;
 var bar=document.createElement('div');bar.id='tim128-push-banner';bar.setAttribute('role','region');bar.setAttribute('aria-label','تفعيل الإشعارات');
 bar.style.cssText='position:fixed;bottom:calc(env(safe-area-inset-bottom,0px) + 10px);inset-inline:10px;max-width:560px;margin:auto;z-index:1500;background:#0f172a;color:#fff;border-radius:16px;padding:12px 14px;font-family:inherit;box-shadow:0 10px 30px rgba(0,0,0,.35);display:flex;gap:10px;align-items:center';
 var txt=document.createElement('div');txt.style.cssText='flex:1;font-weight:800;font-size:14px;line-height:1.5';
 txt.textContent=kind==='denied'?'🔔 الإشعارات محظورة في متصفحك — اسمح بها من أيقونة القفل بجانب العنوان، وستُفعَّل هنا تلقائيًا.'
  :kind==='unsupported'?'🔔 لتصلك الإشعارات فور النشر: افتح التطبيق في Chrome وثبّته على الشاشة الرئيسية، ثم فعّل الإشعارات.'
  :'🔔 فعّل الإشعارات بضغطة واحدة — يصلك جدولك ومحاضراتك وتعاميمك ونتيجتك فور نشرها، دون فتح التطبيق.';
 var btn=document.createElement('button');btn.type='button';btn.id='tim128-push-enable';
 btn.textContent=kind==='default'?'تفعيل الإشعارات الآن':'فهمت';
 btn.style.cssText='background:#22c55e;color:#fff;border:0;border-radius:12px;padding:12px 16px;font-weight:900;font-family:inherit;min-height:48px;white-space:nowrap';
 btn.onclick=function(){
  if(kind!=='default'){snooze(3);return;}
  btn.disabled=true;btn.textContent='جارٍ التفعيل…';
  enable({gesture:true}).then(function(r){
   if(r&&r.ok){snooze(3650);return;}
   btn.disabled=false;btn.textContent='تفعيل الإشعارات الآن';
   if(r&&r.error==='denied')snooze(1);
  });};
 var x=document.createElement('button');x.type='button';x.textContent='✕';x.setAttribute('aria-label','إغلاق تنبيه الإشعارات');
 x.style.cssText='background:transparent;color:#fff;border:0;font-size:18px;font-weight:900;min-width:40px;min-height:48px';
 x.onclick=function(){snooze(3);};
 bar.appendChild(txt);bar.appendChild(btn);bar.appendChild(x);
 document.body.appendChild(bar);
}
var tries=0,timer=null;
function auto(){
 try{
  var old=document.getElementById('tim-push67-btn');if(old)old.remove();
  if(!signedIn())return false;
  if(!supported()){banner('unsupported');return true;}
  var perm=Notification.permission;
  if(perm==='granted'){enable({auto:true,silent:true});return true;}
  if(perm==='denied'){banner('denied');return true;}
  banner('default');return true;
 }catch(e){return false;}
}
function startAuto(){
 var tick=function(){tries++;if(auto()||tries>=40){if(timer)clearInterval(timer);timer=null;}};
 tick();timer=setInterval(tick,2500);
 document.addEventListener('visibilitychange',function(){if(!document.hidden){tries=0;if(!timer)timer=setInterval(tick,2500);tick();}});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',startAuto);else startAuto();
async function notify(title,body,scope){
 var c=creds();
 var token='';var b=bridge();
 try{if(b&&b.authToken)token=await b.authToken();}catch(e){}
 if(!c.code&&!token)return{ok:false,error:'no_code'};
 var sc=String(scope||'ALL');if(sc.indexOf('REGS:')!==0)sc=sc.toUpperCase();
 try{var r=await fetch('/api/push',{method:'POST',
  headers:Object.assign({'Content-Type':'application/json'},token?{'Authorization':'Bearer '+token}:{}),
  body:JSON.stringify({code:c.code,title:title,body:body,scope:sc,url:'./'})});
  return await r.json();}catch(e){return{ok:false,error:'network'};}
}
async function notifyScopes(title,body,scopes){
 var seen={},out=[];
 (scopes||[]).forEach(function(s){var v=scopeFor(s)||String(s||'').toUpperCase();
  if(/^(ALL|THEO-[AB]|PRAC-\d{1,2})$/.test(v)&&!seen[v]){seen[v]=1;out.push(v);}});
 if(seen.ALL)out=['ALL'];
 var res=[];
 for(var i=0;i<out.length;i++)res.push(await notify(title,body,out[i]));
 return res;
}
window.__timPush67={enable:enable,notify:notify,notifyScopes:notifyScopes,auto:auto,scopeFor:scopeFor,
 status:function(){return{supported:supported(),permission:supported()?Notification.permission:'unsupported',signedIn:signedIn()};}};
window.__tim128Push=window.__timPush67;
})();
