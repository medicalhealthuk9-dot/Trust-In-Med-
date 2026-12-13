// TRUST IN MED Bundle 71 — global-company integrations, optional only.
// النظام لا يحتاج ربط تطبيق آخر إجباريًا. Share/calendar links work
// with no account on our side; user picks app. Deep integrations
// (Telegram import, Drive storage, Zoom hosting, email sending, push)
// need accounts/مفاتيح — labelled honestly, never faked.
(function(){'use strict';
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');}catch(e){}}
function tim71CalUrl71(title,date){
  var d=String(date||'').replace(/-/g,'');
  return 'https://calendar.google.com/calendar/render?action=TEMPLATE&text='+encodeURIComponent('Trust in Med: '+(title||'موعد'))
    +'&dates='+d+'/'+d+'&details='+encodeURIComponent('من نظام Trust in Med https://trust-in-med.vercel.app');
}
window.__tim71CalUrl=tim71CalUrl71;
var APP='https://trust-in-med.vercel.app';
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px';
function linkBtn(href,label,bg){return '<a href="'+esc(href)+'" target="_blank" rel="noopener" style="display:flex;align-items:center;justify-content:center;min-height:44px;border-radius:12px;background:'+bg+';color:#fff;font-weight:900;text-decoration:none;margin-top:8px;padding:0 12px">'+label+'</a>';}
function openIntegrate(){
  var old=document.getElementById('tim71-box');if(old)old.remove();
  var shareText='نظام Trust in Med لدفعة الطب — محاضرات وحضور ونتائج واختبارات: '+APP;
  var box=document.createElement('div');box.id='tim71-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','الربط والمشاركة');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:500px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 6px">🔗 الربط والمشاركة العالمية</h2>'
   +'<div style="background:#ecfdf5;border:1px solid #6ee7b7;border-radius:12px;padding:10px;font-size:13px;font-weight:800">✅ النظام لا يحتاج ربط أي تطبيق آخر إجباريًا — يعمل وحده كاملًا. كل ما هنا اختياري لتسهيل الوصول.</div>'
   +'<h3 style="font-weight:900;margin-top:14px">📤 شارك النظام</h3>'
   +linkBtn('https://wa.me/?text='+encodeURIComponent(shareText),'💬 مشاركة عبر واتساب','#25D366')
   +linkBtn('https://t.me/share/url?url='+encodeURIComponent(APP)+'&text='+encodeURIComponent('نظام Trust in Med لدفعة الطب'),'✈️ مشاركة عبر تيليغرام','#229ED9')
   +linkBtn('mailto:?subject='+encodeURIComponent('Trust in Med')+'&body='+encodeURIComponent(shareText),'✉️ مشاركة بالبريد','#334155')
   +'<button id="tim71-copy" type="button" style="width:100%;min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;margin-top:8px">📋 نسخ رابط النظام</button>'
   +'<h3 style="font-weight:900;margin-top:16px">📅 أضف موعدًا لتقويم جوجل</h3>'
   +'<input id="tim71-title" placeholder="الموعد (مثال: اختبار Bio 2)" maxlength="120" style="'+INP+'">'
   +'<input id="tim71-date" type="date" style="'+INP+'">'
   +'<button id="tim71-cal" type="button" style="width:100%;min-height:44px;border-radius:12px;background:#0ea5a4;color:#fff;font-weight:900;border:0;margin-top:8px">📅 إضافة إلى Google Calendar</button>'
   +'<h3 style="font-weight:900;margin-top:16px">🌐 خدمات اختيارية</h3>'
   +linkBtn('https://drive.google.com','🗂️ Google Drive — ملفاتك الشخصية','#4285F4')
   +linkBtn('https://meet.google.com','🎥 Google Meet — اجتماع مباشر','#00832d')
   +linkBtn('https://zoom.us/join','🎥 Zoom — انضمام لاجتماع','#2D8CFF')
   +'<div style="font-size:12px;color:#475569;margin-top:12px;line-height:1.8">'
   +'ما يعمل الآن بلا مفاتيح: مشاركة واتساب/تيليغرام/بريد، نسخ الرابط، إضافة تقويم جوجل، فتح Drive/Meet/Zoom.<br>'
   +'ما يحتاج حسابات ومفاتيح من المالك قبل تفعيله بصدق: استيراد تعاميم تيليغرام تلقائيًا، تخزين المحاضرات في Drive، إنشاء اجتماعات Zoom/Meet من داخل النظام، إرسال بريد من النظام، إشعارات Push (مفاتيح VAPID). لن ندّعي عملها قبل ربطها فعليًا.</div>'
   +'<button data-tim71-close type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
  document.body.appendChild(box);
  box.querySelector('[data-tim71-close]').addEventListener('click',function(){box.remove();});
  box.querySelector('#tim71-copy').addEventListener('click',async function(){
    try{await navigator.clipboard.writeText(APP);toast('نُسخ رابط النظام ✓');}
    catch(e){toast('انسخ الرابط يدويًا: '+APP);}});
  box.querySelector('#tim71-cal').addEventListener('click',function(){
    var t=box.querySelector('#tim71-title').value,d=box.querySelector('#tim71-date').value;
    if(!d){toast('اختر التاريخ أولاً.');return;}
    window.open(tim71CalUrl71(t,d),'_blank','noopener');});
}
function mount(){
  if(document.getElementById('tim71-btn'))return;
  var btn=document.createElement('button');btn.id='tim71-btn';btn.type='button';
  btn.textContent='🔗';btn.title='الربط والمشاركة';btn.setAttribute('aria-label','الربط والمشاركة العالمية');
  btn.style.cssText='position:fixed;bottom:288px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#0ea5a4;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openIntegrate);document.body.appendChild(btn);
}
var timer=null;function queue(){clearTimeout(timer);timer=setTimeout(mount,300);}
function init(){mount();new MutationObserver(queue).observe(document.body,{childList:true,subtree:true});}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
window.__tim71={open:openIntegrate,calUrl:tim71CalUrl71};
})();
