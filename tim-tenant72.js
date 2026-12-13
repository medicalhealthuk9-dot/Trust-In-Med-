// TRUST IN MED Bundle 72 — multi-tenant colleges/batches + button audit.
// SA manages colleges/batches; student sees own college/batch (default
// كلية الطب البشري / الدفعة 11). Codes hashed: لا تُعرض الرموز لأحد —
// forgotten codes path = معالج تدوير الرموز (Super Admin wizard).
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();return (b&&b.role&&b.role())||'';}
function esc(s){return String(s==null?'':s).replace(/[&<>\"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');}catch(e){}}
async function rpc(name,args){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
  var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
  if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};
  return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px';
var BTN='min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:0 14px;width:100%;margin-top:8px';
// Button audit enhancement: every button gets accessible name + title
// from its text, 44px touch target, press feedback. No handler changes.
function auditButtons(root){
  (root||document).querySelectorAll('button:not([data-tim72-audited])').forEach(function(b){
    b.setAttribute('data-tim72-audited','1');
    var label=(b.textContent||'').trim().replace(/\s+/g,' ');
    if(label&&!b.getAttribute('aria-label'))b.setAttribute('aria-label',label.slice(0,80));
    if(label&&!b.title)b.title=label.slice(0,80);
    if(!b.style.minHeight)b.style.minHeight='44px';
  });
}
window.__tim72AuditButtons=auditButtons;
async function openTenant(){
  if(role()!=='Super Admin'){toast('🔒 إضافة كلية أو دفعة للمشرف العام فقط — محجوبة عن الطالب والمندوب والدكتور والأدمن.');return;}
  var old=document.getElementById('tim72-box');if(old)old.remove();
  var isSA=role()==='Super Admin',isStudent=role()==='Student';
  var box=document.createElement('div');box.id='tim72-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','الكليات والدفعات');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:500px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 8px">🏛️ الكليات والدفعات</h2>'
   +'<div style="font-size:13px;color:#475569">النظام يستوعب كل دفعات كلية الطب وكليات مختلفة. كل طالب منسوب لكليته ودفعته، والدفعة 11 هي الافتراضية الحالية دون أي كسر لبياناتها.</div>'
   +(isStudent?'<div id="tim72-mine" style="margin-top:10px;font-weight:900">جارٍ تحميل كليتك ودفعتك…</div>':'')
   +'<div id="tim72-list" style="margin-top:12px">جارٍ التحميل…</div>'
   +(isSA?'<h3 style="font-weight:900;margin-top:16px">🎛️ إدارة المشرف العام</h3>'
     +'<input id="tim72-college" placeholder="اسم كلية جديدة (مثال: كلية الصيدلة)" maxlength="120" style="'+INP+'">'
     +'<button id="tim72-cadd" type="button" style="'+BTN+'">إضافة كلية ✓</button>'
     +'<input id="tim72-pbatch" placeholder="أول دفعة في الكلية الجديدة (مثال: الدفعة 1)" maxlength="80" style="'+INP+'">'
     +'<button id="tim72-provision" type="button" style="'+BTN+';background:#7c3aed">إنشاء كلية بنظام كامل 🏛️</button>'
     +'<div style="font-size:12px;color:#475569;margin-top:6px">إنشاء الكلية للمشرف العام فقط، وينشأ لها نظام كامل: دفعة أولى + إعدادات كل الأقسام + عزل محتوى المحاضرات والتعاميم والجدول والنتائج والاختبارات والحضور عن باقي الدفعات.</div>'
     +'<select id="tim72-college-sel" style="'+INP+'"></select>'
     +'<input id="tim72-batch" placeholder="اسم دفعة جديدة (مثال: الدفعة 12)" maxlength="80" style="'+INP+'">'
     +'<button id="tim72-badd" type="button" style="'+BTN+';background:#0ea5a4">إضافة دفعة ✓</button>'
     +'<input id="tim72-reg" placeholder="رقم قيد طالب لنسبته لدفعة" maxlength="20" style="'+INP+'">'
     +'<select id="tim72-batch-sel" style="'+INP+'"></select>'
     +'<button id="tim72-assign" type="button" style="'+BTN+';background:#f59e0b">نسبة الطالب للدفعة ✓</button>'
     +'<div style="font-size:12px;color:#475569;margin-top:12px;line-height:1.8">🔐 لا تُعرض الرموز لأحد أبدًا — الرموز محفوظة مشفرة (hash) ولا يمكن استرجاعها حتى للمشرف العام. من نسي رمزًا: الحل هو معالج تدوير الرموز لتعيين رموز جديدة قوية.</div>'
     :'<div style="font-size:12px;color:#475569;margin-top:12px">إضافة الكليات والدفعات للمشرف العام فقط. الدكتور يرى موادّه ومجموعاته، والأدمن يدير ضمن صلاحياته، وإنشاء كلية جديدة للمشرف العام فقط وينشأ لها نظام كامل نفس النظام الموجود.</div>')
   +'<button data-tim72-close type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
  document.body.appendChild(box);auditButtons(box);
  box.querySelector('[data-tim72-close]').addEventListener('click',function(){box.remove();});
  var r=await rpc('tim_bundle72_list72',{p_code:creds().p_code});
  var el=box.querySelector('#tim72-list');
  if(!r.ok){el.innerHTML='⚠️ ينتظر تحديث الخادم (SQL #64).';}
  else{
    var colleges=(r.data&&r.data.colleges)||[];
    el.innerHTML=colleges.map(function(c){
      return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px"><strong>🏛️ '+esc(c.name)+'</strong>'
       +(c.batches||[]).map(function(b){return '<div style="font-size:13px;margin-top:4px">🎓 '+esc(b.name)+(b.active?'':' (موقوفة)')+'</div>';}).join('')
       +'</div>';}).join('')||'لا كليات بعد.';
    if(isSA){
      box.querySelector('#tim72-college-sel').innerHTML=colleges.map(function(c){return '<option value="'+esc(c.id)+'">'+esc(c.name)+'</option>';}).join('');
      var batches=[];colleges.forEach(function(c){(c.batches||[]).forEach(function(b){batches.push({id:b.id,label:c.name+' — '+b.name});});});
      box.querySelector('#tim72-batch-sel').innerHTML=batches.map(function(b){return '<option value="'+esc(b.id)+'">'+esc(b.label)+'</option>';}).join('');
    }
  }
  if(isStudent){var c=creds();var m=await rpc('tim_bundle72_my_tenant72',c);
    box.querySelector('#tim72-mine').textContent=m.ok?('🏛️ '+m.data.college+' · 🎓 '+m.data.batch):'⚠️ سجّل دخولك كطالب مربوط.';}
  if(isSA){
    var code=creds().p_code;
    box.querySelector('#tim72-cadd').addEventListener('click',async function(){
      var rr=await rpc('tim_bundle72_college_add72',{p_code:code,p_name:box.querySelector('#tim72-college').value});
      if(rr.ok){toast('أُضيفت الكلية في السحابة ✓');openTenant();}else toast('⚠️ لم يتم: '+(rr.kind==='missing'?'ينتظر SQL #64':'رفض الخادم'));});
    box.querySelector('#tim72-provision').addEventListener('click',async function(){
      var rr=await rpc('tim_bundle73_provision73',{p_code:code,p_college:box.querySelector('#tim72-college').value,p_batch:box.querySelector('#tim72-pbatch').value});
      if(rr.ok){toast('أُنشئت الكلية بنظام كامل في السحابة ✓');openTenant();}else toast('⚠️ لم يتم: '+(rr.kind==='missing'?'ينتظر SQL #65':'رفض الخادم'));});
    box.querySelector('#tim72-badd').addEventListener('click',async function(){
      var rr=await rpc('tim_bundle72_batch_add72',{p_code:code,p_college:box.querySelector('#tim72-college-sel').value,p_name:box.querySelector('#tim72-batch').value});
      if(rr.ok){toast('أُضيفت الدفعة في السحابة ✓');openTenant();}else toast('⚠️ لم يتم.');});
    box.querySelector('#tim72-assign').addEventListener('click',async function(){
      var rr=await rpc('tim_bundle72_assign72',{p_code:code,p_reg_id:box.querySelector('#tim72-reg').value,p_batch:box.querySelector('#tim72-batch-sel').value});
      if(rr.ok)toast('نُسب الطالب للدفعة ✓');else toast('⚠️ لم يتم: تأكد من رقم القيد.');});
  }
}

// 👁 eye toggle on every code/password field (entry, code-change,
// wizard, role switch). Tap shows typed code, tap again hides to dots.
// Excludes prefilled secret-token fields (sb-key/gh-token) by design.
function eyeToggle72(root){
  (root||document).querySelectorAll('input[type="password"]:not([data-tim72-eye])').forEach(function(inp){
    if(['sb-key','gh-token','tim-sb-key-input'].indexOf(inp.id)>=0)return;
    inp.setAttribute('data-tim72-eye','1');
    var wrap=document.createElement('span');
    wrap.style.cssText='position:relative;display:block';
    inp.parentNode.insertBefore(wrap,inp);wrap.appendChild(inp);
    inp.style.paddingInlineEnd='48px';
    var b=document.createElement('button');b.type='button';b.textContent='👁';
    b.setAttribute('aria-label','إظهار الرمز');b.title='إظهار الرمز';
    b.setAttribute('aria-pressed','false');
    b.style.cssText='position:absolute;inset-inline-end:4px;top:50%;transform:translateY(-50%);width:44px;height:44px;border:0;background:transparent;font-size:18px;cursor:pointer';
    b.addEventListener('click',function(){
      var show=inp.type==='password';
      inp.type=show?'text':'password';
      b.textContent=show?'🙈':'👁';
      b.setAttribute('aria-label',show?'إخفاء الرمز':'إظهار الرمز');
      b.title=show?'إخفاء الرمز':'إظهار الرمز';
      b.setAttribute('aria-pressed',show?'true':'false');
      inp.focus();
    });
    wrap.appendChild(b);
  });
}
window.__tim72EyeToggle=eyeToggle72;

function mount(){
  auditButtons(document);eyeToggle72(document);
  if(role()!=='Super Admin'){var old72=document.getElementById('tim72-btn');if(old72)old72.remove();var lk=document.getElementById('tim83-locked');if(lk)lk.remove();return;}
  if(document.getElementById('tim72-btn'))return;
  var btn=document.createElement('button');btn.id='tim72-btn';btn.type='button';
  btn.textContent='🏛️';btn.title='الكليات والدفعات';btn.setAttribute('aria-label','الكليات والدفعات');
  btn.style.cssText='position:fixed;bottom:340px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#7c3aed;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openTenant);document.body.appendChild(btn);
}
var timer=null;function queue(){clearTimeout(timer);timer=setTimeout(mount,300);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',queue);else queue();
new MutationObserver(queue).observe(document.documentElement,{childList:true,subtree:true});
})();
