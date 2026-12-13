// Bundle 67 Web Push (free): subscribe only when server VAPID is
// configured (/api/push). Honest: until VAPID env vars are set in
// Vercel, button says not configured — no fake notifications.
// Dead-8 remain ممنوعة قصدًا (owner decision 2026-12-13).
(function(){'use strict';
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');else alert(m);}catch(e){}}
function b64(s){var p='='.repeat((4-s.length%4)%4);var b=(s+p).replace(/-/g,'+').replace(/_/g,'/');var r=atob(b);var a=new Uint8Array(r.length);for(var i=0;i<r.length;i++)a[i]=r.charCodeAt(i);return a;}
async function enable(){
  if(!('serviceWorker' in navigator)||!('PushManager' in window)||!('Notification' in window)){toast('الإشعارات الفورية غير مدعومة في هذا المتصفح.');return;}
  var cfg;try{cfg=await(await fetch('/api/push')).json();}catch(e){cfg=null;}
  if(!cfg||!cfg.configured||!cfg.publicKey){toast('الإشعارات الفورية لم تُفعَّل على الخادم بعد (مفاتيح VAPID) — التنبيهات داخل التطبيق تعمل.');return;}
  var perm=await Notification.requestPermission();
  if(perm!=='granted'){toast('لم تسمح بالإشعارات — يمكنك تفعيلها من إعدادات المتصفح.');return;}
  var reg=await navigator.serviceWorker.ready;
  var sub=await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:b64(cfg.publicKey)});
  var b=window.__tim66Bridge;
  if(b&&b.rpc&&b.reg&&b.reg()&&b.code&&b.code()){
    var r=await b.rpc('tim_bundle67_push_subscribe67',{p_reg_id:b.reg(),p_code:b.code(),p_subscription:sub.toJSON()},10000).catch(function(){return null;});
    toast(r&&r.ok?'✅ فُعّلت الإشعارات الفورية وحُفظ اشتراكك في السحابة.':'اشتركت في المتصفح لكن حفظ السحابة لم يكتمل — أعد المحاولة.');
  }else toast('سجّل دخولك كطالب مربوط برقم القيد أولاً لتفعيل الإشعارات.');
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
window.__timPush67={enable:enable};
})();
