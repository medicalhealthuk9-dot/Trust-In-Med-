// Bundle 67 Web Push (free): subscribe only when server VAPID is
// configured (/api/push). Honest: until VAPID env vars are set in
// Vercel, button says not configured — no fake notifications.
// Dead-8 remain ممنوعة قصدًا (owner decision 2026-12-13).
(function(){'use strict';
function toast(m){try{
 /* Bundle91: if notifications panel open, result goes INLINE inside
    it (tim91-push-status) — never a floating toast over the modal. */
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
async function enable(){
  if(!('serviceWorker' in navigator)||!('PushManager' in window)||!('Notification' in window)){toast('🔔 مركز الإشعارات داخل التطبيق يعمل. الإشعارات الفورية غير مدعومة في هذا المتصفح — افتح التطبيق في Chrome ثم ثبّت التطبيق (PWA) من قائمة المتصفح: تثبيت التطبيق / إضافة إلى الشاشة الرئيسية، ثم فعّلها.');return;}
  var cfg;try{cfg=await(await fetch('/api/push')).json();}catch(e){cfg=null;}
  if(!cfg||!cfg.configured||!cfg.publicKey){toast('الإشعارات الفورية لم تُفعَّل على الخادم بعد (مفاتيح VAPID) — التنبيهات داخل التطبيق تعمل.');return;}
  var perm=await Notification.requestPermission();
  if(perm!=='granted'){toast('لم تسمح بالإشعارات — يمكنك تفعيلها من إعدادات المتصفح.');return;}
  var reg=await navigator.serviceWorker.ready;
  var sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:b64(cfg.publicKey)});
  var b=window.__tim68Bridge||window.__tim66Bridge;
  var code94='';try{code94=(b&&b.actorCode&&b.actorCode())||(b&&b.code&&b.code())||'';}catch(e){}
  if(b&&b.rpc&&(code94||(b.reg&&b.reg()))){
    var r=await b.rpc('tim_bundle94_push_subscribe94',{p_reg_id:(b.reg&&b.reg())||'',p_code:code94,p_role:(b.role&&b.role())||'',p_subscription:sub.toJSON()},10000).catch(function(){return null;});
    if(!r||!r.ok)r=await b.rpc('tim_bundle67_push_subscribe67',{p_reg_id:(b.reg&&b.reg())||'',p_code:(b.code&&b.code())||'',p_subscription:sub.toJSON()},10000).catch(function(){return null;});
    toast(r&&r.ok?'✅ فُعّلت الإشعارات الفورية وحُفظ اشتراكك في السحابة.':'اشتركت في المتصفح لكن حفظ السحابة لم يكتمل — أعد المحاولة.');
  }else toast('سجّل دخولك أولاً لتفعيل الإشعارات.');
}
function mount(){
  if(document.getElementById('tim-push67-btn'))return;
  var btn=document.createElement('button');btn.id='tim-push67-btn';btn.type='button';
  btn.textContent='🔔';btn.title='تفعيل الإشعارات الفورية';btn.setAttribute('aria-label','تفعيل الإشعارات الفورية');
  btn.style.cssText='position:fixed;bottom:76px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#5B63F6;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',function(){enable().catch(function(){toast('تعذر تفعيل الإشعارات.');});});
  document.body.appendChild(btn);
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount);else mount();
async function notify(title,body,scope){
  var b=window.__tim68Bridge||window.__tim66Bridge;
  var code='';try{code=(b&&b.actorCode&&b.actorCode())||(b&&b.code&&b.code())||'';}catch(e){}
  if(!code)return{ok:false,error:'no_code'};
  try{var r=await fetch('/api/push',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({code:code,title:title,body:body,scope:scope||'ALL',url:'./'})});
  return await r.json();}catch(e){return{ok:false,error:'network'};}
}
var lastNotify='';
try{new MutationObserver(function(){
  var t=(document.body&&document.body.innerText)||'';
  var m=t.match(/(تم إرسال التعميم|نُشر التعميم|تم نشر التعميم|حُذف التعميم نهائياً|انتهى التعميم|حُفظت \d+ نتيجة|نُشرت المحاضرة|تم رفع المحاضرة|تم إرسال رسالتك)[^\n]{0,80}/);
  if(m&&m[0]!==lastNotify){lastNotify=m[0];notify('Trust in Med',m[0].indexOf('رسالتك')>=0?'💬 رسالة جديدة وصلت':m[0]);}
}).observe(document.documentElement,{childList:true,subtree:true,characterData:true});}catch(e){}
window.__timPush67={enable:enable,notify:notify};
})();
