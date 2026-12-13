// TRUST IN MED Bundle 70 — proposed features (owner asked Muse to propose).
// 🃏 بطاقاتي flashcards + spaced review (own cloud) · 🔖 علاماتي lecture
// bookmarks (own cloud) · 🧭 لوحة الخدمات والمفقودات board (linked
// students post, staff moderate). Honest refusal until SQL #63.
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();return (b&&b.role&&b.role())||'';}
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');}catch(e){}}
async function rpc(name,args){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
  var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
  if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};
  return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function failMsg(r){return '⚠️ لم يتم: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #63).':(r.error==='auth_required'?'سجّل دخولك كطالب مربوط برقم القيد أولاً.':(r.error==='rate_limited'?'حد يومي: انتظر غدًا.':'رفض الخادم.')));}
function tim70NextDays70(cur,known){if(!known)return 1;cur=Number(cur)||0;if(cur<3)return 3;if(cur<7)return 7;if(cur<14)return 14;return 30;}
window.__tim70NextDays=tim70NextDays70;
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px';
var BTN='min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:0 14px';
function shell(title,body){
  var old=document.getElementById('tim70-box');if(old)old.remove();
  var box=document.createElement('div');box.id='tim70-box';box.setAttribute('role','dialog');box.setAttribute('aria-label',title);
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:500px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 8px">'+title+'</h2>'+body
   +'<button data-tim70-close type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
  document.body.appendChild(box);
  box.querySelector('[data-tim70-close]').addEventListener('click',function(){box.remove();});
  return box;
}
async function openCards(){
  var isStudent=role()==='Student';
  var box=shell(isStudent?'🃏 بطاقاتي وعلاماتي ولوحة الخدمات':'🧭 لوحة الخدمات والمفقودات — إشراف طاقم',
    (isStudent?'<h3 style="font-weight:900">🃏 بطاقاتي — مراجعة متباعدة</h3><div id="tim70-cards">جارٍ التحميل…</div>'
    +'<input id="tim70-subj" placeholder="المادة" style="'+INP+'"><input id="tim70-front" placeholder="وجه البطاقة (السؤال)" maxlength="300" style="'+INP+'">'
    +'<textarea id="tim70-back" rows="2" maxlength="600" placeholder="ظهر البطاقة (الإجابة)" style="'+INP+'"></textarea>'
    +'<button id="tim70-add" type="button" style="'+BTN+';width:100%;margin-top:8px">إضافة بطاقة ✓</button>'
    +'<h3 style="font-weight:900;margin-top:18px">🔖 علاماتي في المحاضرات</h3><div id="tim70-marks">جارٍ التحميل…</div>'
    +'<input id="tim70-mtitle" placeholder="عنوان المحاضرة" maxlength="160" style="'+INP+'">'
    +'<input id="tim70-mpage" placeholder="الصفحة / الموضع" maxlength="60" style="'+INP+'">'
    +'<input id="tim70-mnote" placeholder="ملاحظة (اختياري)" maxlength="300" style="'+INP+'">'
    +'<button id="tim70-madd" type="button" style="'+BTN+';width:100%;margin-top:8px;background:#0ea5a4">حفظ علامة ✓</button>':'')
    +'<h3 style="font-weight:900;margin-top:18px">🧭 لوحة الخدمات والمفقودات</h3>'
    +'<div style="font-size:12px;color:#64748b">للطلاب المربوطين فقط. لا تنشر رقمًا سريًا أو بيانات حساسة.</div>'
    +'<div id="tim70-board">جارٍ التحميل…</div>'
    +(isStudent?'<select id="tim70-bcat" style="'+INP+'"><option>مفقودات</option><option>وجدت شيئًا</option><option>خدمة / مساعدة</option><option>تبادل ملازم</option></select>'
    +'<textarea id="tim70-bmsg" rows="2" maxlength="400" placeholder="اكتب إعلانك بوضوح…" style="'+INP+'"></textarea>'
    +'<button id="tim70-badd" type="button" style="'+BTN+';width:100%;margin-top:8px;background:#f59e0b">نشر في اللوحة ✓</button>':'<div style="font-size:12px">كطاقم: يمكنك حذف أي إعلان مخالف 🗑️.</div>'));
  if(isStudent){loadCards(box);loadMarks(box);
    box.querySelector('#tim70-add').addEventListener('click',async function(){
      var c=creds();var r=await rpc('tim_bundle70_flash_add70',{p_reg_id:c.p_reg_id,p_code:c.p_code,p_subject:box.querySelector('#tim70-subj').value,p_front:box.querySelector('#tim70-front').value,p_back:box.querySelector('#tim70-back').value});
      if(r.ok){toast('حُفظت البطاقة في السحابة.');openCards();}else toast(failMsg(r));});
    box.querySelector('#tim70-madd').addEventListener('click',async function(){
      var c=creds();var r=await rpc('tim_bundle70_mark_add70',{p_reg_id:c.p_reg_id,p_code:c.p_code,p_title:box.querySelector('#tim70-mtitle').value,p_page:box.querySelector('#tim70-mpage').value,p_note:box.querySelector('#tim70-mnote').value});
      if(r.ok){toast('حُفظت العلامة في السحابة.');openCards();}else toast(failMsg(r));});
    box.querySelector('#tim70-badd').addEventListener('click',async function(){
      var c=creds();var r=await rpc('tim_bundle70_board_post70',{p_reg_id:c.p_reg_id,p_code:c.p_code,p_category:box.querySelector('#tim70-bcat').value,p_message:box.querySelector('#tim70-bmsg').value});
      if(r.ok){toast('نُشر إعلانك في اللوحة.');openCards();}else toast(failMsg(r));});
  }
  loadBoard(box);
}
async function loadCards(box){
  var el=box.querySelector('#tim70-cards');var c=creds();
  var r=await rpc('tim_bundle70_flash_list70',{p_reg_id:c.p_reg_id,p_code:c.p_code});
  if(!r.ok){el.innerHTML=esc(failMsg(r));return;}
  var items=(r.data&&r.data.items)||[];
  var due=items.filter(function(i){return i.due;}).length;
  el.innerHTML='<div style="font-size:13px;font-weight:800">بطاقاتك: '+items.length+' · مستحقة اليوم: '+due+'</div>'
   +items.map(function(i){
    return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px">'
     +(i.subject?'<span style="font-size:11px;color:#64748b">'+esc(i.subject)+'</span><br>':'')
     +'<strong>'+esc(i.front)+'</strong>'
     +'<div data-tim70-back="'+esc(i.id)+'" style="display:none;margin-top:6px;background:#f8fafc;border-radius:8px;padding:8px">'+esc(i.back)+'</div>'
     +'<div style="display:flex;gap:6px;margin-top:8px;flex-wrap:wrap">'
     +'<button type="button" data-tim70-flip="'+esc(i.id)+'" style="'+BTN+';background:#334155">اقلب البطاقة</button>'
     +'<button type="button" data-tim70-know="'+esc(i.id)+'" data-days="'+esc(i.interval_days||0)+'" style="'+BTN+';background:#16a34a">أعرفها ✓</button>'
     +'<button type="button" data-tim70-dont="'+esc(i.id)+'" style="'+BTN+';background:#dc2626">لا أعرفها</button>'
     +'<button type="button" data-tim70-fdel="'+esc(i.id)+'" aria-label="حذف البطاقة" style="min-width:44px;min-height:44px;border:0;background:#fff">🗑️</button></div>'
     +'<div style="font-size:11px;color:#64748b;margin-top:4px">'+(i.due?'⏰ مستحقة للمراجعة':'المراجعة القادمة: '+esc(String(i.next_review||'').slice(0,10)))+'</div></div>';
  }).join('')||'<div style="color:#64748b;font-size:13px">لا بطاقات بعد — أضف أول بطاقة.</div>';
  el.querySelectorAll('[data-tim70-flip]').forEach(function(b){b.addEventListener('click',function(){
    var d=el.querySelector('[data-tim70-back="'+b.getAttribute('data-tim70-flip')+'"]');if(d)d.style.display=d.style.display==='none'?'block':'none';});});
  function review(attr,known){el.querySelectorAll('['+attr+']').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var days=tim70NextDays70(Number(b.getAttribute('data-days')||0),known);
    var rr=await rpc('tim_bundle70_flash_review70',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute(attr),p_known:known,p_days:days});
    if(rr.ok){toast(known?'أحسنت! المراجعة بعد '+days+' أيام.':'ستراها غدًا من جديد.');openCards();}else toast(failMsg(rr));});});}
  review('data-tim70-know',true);review('data-tim70-dont',false);
  el.querySelectorAll('[data-tim70-fdel]').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var rr=await rpc('tim_bundle70_flash_delete70',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute('data-tim70-fdel')});
    if(rr.ok)openCards();else toast(failMsg(rr));});});
}
async function loadMarks(box){
  var el=box.querySelector('#tim70-marks');var c=creds();
  var r=await rpc('tim_bundle70_mark_list70',{p_reg_id:c.p_reg_id,p_code:c.p_code});
  if(!r.ok){el.innerHTML=esc(failMsg(r));return;}
  var items=(r.data&&r.data.items)||[];
  el.innerHTML=items.map(function(i){
    return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:8px;margin-top:6px;display:flex;gap:8px"><div style="flex:1">🔖 <strong>'+esc(i.title)+'</strong>'
     +(i.page?' — '+esc(i.page):'')+(i.note?'<br><span style="font-size:12px;color:#475569">'+esc(i.note)+'</span>':'')
     +'</div><button type="button" data-tim70-mdel="'+esc(i.id)+'" aria-label="حذف العلامة" style="min-width:44px;min-height:44px;border:0;background:#fff">🗑️</button></div>';
  }).join('')||'<div style="color:#64748b;font-size:13px">لا علامات بعد.</div>';
  el.querySelectorAll('[data-tim70-mdel]').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var rr=await rpc('tim_bundle70_mark_delete70',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute('data-tim70-mdel')});
    if(rr.ok)openCards();else toast(failMsg(rr));});});
}
async function loadBoard(box){
  var el=box.querySelector('#tim70-board');var c=creds();
  var r=await rpc('tim_bundle70_board_list70',{p_reg_id:c.p_reg_id,p_code:c.p_code});
  if(!r.ok){el.innerHTML=esc(failMsg(r));return;}
  var items=(r.data&&r.data.items)||[];
  el.innerHTML=items.map(function(i){
    return '<div style="border:1px solid #fde68a;background:#fffbeb;border-radius:12px;padding:10px;margin-top:6px">'
     +'<span style="font-size:11px;font-weight:900">'+esc(i.category)+'</span> · <span style="font-size:11px;color:#64748b">'+esc(i.name||'')+' · '+esc(String(i.created_at||'').slice(0,10))+'</span>'
     +'<div style="margin-top:4px">'+esc(i.message)+'</div>'
     +(i.mine||i.can_moderate?'<button type="button" data-tim70-bdel="'+esc(i.id)+'" style="min-height:44px;border:0;background:transparent;font-weight:900">🗑️ حذف</button>':'')
     +'</div>';
  }).join('')||'<div style="color:#64748b;font-size:13px">اللوحة فارغة الآن.</div>';
  el.querySelectorAll('[data-tim70-bdel]').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var rr=await rpc('tim_bundle70_board_delete70',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute('data-tim70-bdel')});
    if(rr.ok){toast('حُذف الإعلان.');openCards();}else toast(failMsg(rr));});});
}
function mount(){
  var r=role();if(!r)return;
  if(document.getElementById('tim70-btn'))return;
  var btn=document.createElement('button');btn.id='tim70-btn';btn.type='button';
  btn.textContent='🃏';btn.title='بطاقاتي ولوحة الخدمات';btn.setAttribute('aria-label','بطاقاتي وعلاماتي ولوحة الخدمات والمفقودات');
  btn.style.cssText='position:fixed;bottom:236px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#f59e0b;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openCards);document.body.appendChild(btn);
}
var timer=null;function queue(){clearTimeout(timer);timer=setTimeout(mount,300);}
function init(){mount();new MutationObserver(queue).observe(document.body,{childList:true,subtree:true});}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
window.__tim70={open:openCards,nextDays:tim70NextDays70};
})();
