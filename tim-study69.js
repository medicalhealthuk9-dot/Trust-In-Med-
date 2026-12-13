// TRUST IN MED Bundle 69 — student study system.
// 📚 خطة مذاكرتي (cloud tasks, own proof) · 📝 ملاحظاتي (cloud
// personal notes, own only) · 🧮 حاسبة التقدير (local estimate,
// labelled). Until SQL #62 runs, cloud features refuse honestly.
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
function failMsg(r){return '⚠️ لم يتم: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #62).':(r.error==='auth_required'?'سجّل دخولك كطالب مربوط برقم القيد أولاً.':'رفض الخادم.'));}
function tim69Grade69(p){p=Number(p);if(isNaN(p))return'—';if(p>=90)return'ممتاز';if(p>=80)return'جيد جدًا';if(p>=70)return'جيد';if(p>=60)return'مقبول';if(p>=50)return'ضعيف';return'راسب';}
window.__tim69Grade=tim69Grade69;
function shell(id,title,body){
  var old=document.getElementById(id);if(old)old.remove();
  var box=document.createElement('div');box.id=id;box.setAttribute('role','dialog');box.setAttribute('aria-label',title);
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:480px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 8px">'+title+'</h2>'+body
   +'<button data-tim69-close type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
  document.body.appendChild(box);
  box.querySelector('[data-tim69-close]').addEventListener('click',function(){box.remove();});
  return box;
}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px';
var BTN='min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:0 16px';
async function openStudy(){
  var box=shell('tim69-box','📚 خطة مذاكرتي',
    '<div id="tim69-progress" style="font-size:13px;font-weight:800"></div><div id="tim69-list" style="margin-top:8px">جارٍ التحميل من السحابة…</div>'
    +'<input id="tim69-subject" placeholder="المادة" style="'+INP+'">'
    +'<input id="tim69-title" placeholder="المهمة (مثال: مراجعة محاضرة القلب)" maxlength="200" style="'+INP+'">'
    +'<input id="tim69-due" type="date" style="'+INP+'">'
    +'<button id="tim69-add" type="button" style="'+BTN+';width:100%;margin-top:10px">إضافة مهمة ✓</button>'
    +'<h3 style="font-size:15px;font-weight:900;margin:18px 0 4px">📝 ملاحظاتي</h3>'
    +'<div id="tim69-notes">جارٍ التحميل…</div>'
    +'<textarea id="tim69-note" rows="3" maxlength="1000" placeholder="ملاحظة شخصية لا يراها غيرك…" style="'+INP+'"></textarea>'
    +'<button id="tim69-note-save" type="button" style="'+BTN+';width:100%;margin-top:8px;background:#0ea5a4">حفظ ملاحظة ✓</button>'
    +'<h3 style="font-size:15px;font-weight:900;margin:18px 0 4px">🧮 حاسبة التقدير</h3>'
    +'<p style="font-size:12px;color:#475569">تقدير تقريبي محلي: اكتب درجاتك مفصولة بفواصل (مثال: 80, 90, 70).</p>'
    +'<input id="tim69-grades" placeholder="80, 90, 70" style="'+INP+'">'
    +'<button id="tim69-calc" type="button" style="'+BTN+';width:100%;margin-top:8px;background:#b45309">احسب تقديري</button>'
    +'<div id="tim69-result" style="font-size:15px;font-weight:900;margin-top:8px"></div>');
  box.querySelector('#tim69-calc').addEventListener('click',function(){
    var nums=box.querySelector('#tim69-grades').value.split(/[,\s،]+/).map(Number).filter(function(n){return !isNaN(n)&&n>=0&&n<=100;});
    var el=box.querySelector('#tim69-result');
    if(!nums.length){el.textContent='اكتب درجات صحيحة بين ٠ و١٠٠.';return;}
    var avg=nums.reduce(function(a,b){return a+b;},0)/nums.length;
    el.textContent='متوسطك التقريبي: '+avg.toFixed(1)+'% — '+tim69Grade69(avg)+' ('+nums.length+' مادة)';
  });
  box.querySelector('#tim69-add').addEventListener('click',async function(){
    var title=box.querySelector('#tim69-title').value.trim();
    if(title.length<2){toast('اكتب المهمة أولاً.');return;}
    var c=creds();
    var r=await rpc('tim_bundle69_task_add69',{p_reg_id:c.p_reg_id,p_code:c.p_code,
      p_subject:box.querySelector('#tim69-subject').value.trim().slice(0,80),p_title:title,
      p_due:box.querySelector('#tim69-due').value||null});
    if(r.ok){toast('✅ حُفظت المهمة في السحابة.');openStudy();}else toast(failMsg(r));
  });
  box.querySelector('#tim69-note-save').addEventListener('click',async function(){
    var msg=box.querySelector('#tim69-note').value.trim();
    if(msg.length<2){toast('اكتب الملاحظة أولاً.');return;}
    var c=creds();
    var r=await rpc('tim_bundle69_note_save69',{p_reg_id:c.p_reg_id,p_code:c.p_code,p_message:msg});
    if(r.ok){toast('✅ حُفظت ملاحظتك في السحابة.');openStudy();}else toast(failMsg(r));
  });
  loadTasks(box);loadNotes(box);
}
async function loadTasks(box){
  var el=box.querySelector('#tim69-list');var c=creds();
  var r=await rpc('tim_bundle69_task_list69',{p_reg_id:c.p_reg_id,p_code:c.p_code});
  if(!r.ok){el.innerHTML=esc(failMsg(r));return;}
  var items=(r.data&&r.data.items)||[];
  var done=items.filter(function(i){return i.done;}).length;
  box.querySelector('#tim69-progress').textContent=items.length?('أنجزت '+done+' من '+items.length+' مهمة ('+Math.round(done*100/items.length)+'٪)'):'لا مهام بعد — أضف أول مهمة.';
  var today=new Date().toISOString().slice(0,10);
  el.innerHTML=items.map(function(i){
    var overdue=!i.done&&i.due_date&&String(i.due_date).slice(0,10)<today;
    return '<div style="border:1px solid '+(overdue?'#fca5a5':'#e2e8f0')+';border-radius:12px;padding:8px;margin-top:6px;display:flex;gap:8px;align-items:center">'
     +'<input type="checkbox" data-tim69-toggle="'+esc(i.id)+'" '+(i.done?'checked':'')+' style="width:22px;height:22px" aria-label="إنجاز المهمة">'
     +'<div style="flex:1"><b style="'+(i.done?'text-decoration:line-through;color:#64748b':'')+'">'+esc(i.title)+'</b>'
     +(i.subject?'<br><span style="font-size:12px;color:#475569">'+esc(i.subject)+'</span>':'')
     +(i.due_date?'<br><span style="font-size:12px;color:'+(overdue?'#b91c1c':'#475569')+'">'+(overdue?'⏰ متأخرة — ':'📅 ')+esc(String(i.due_date).slice(0,10))+'</span>':'')
     +'</div><button type="button" data-tim69-del="'+esc(i.id)+'" aria-label="حذف المهمة" style="min-width:44px;min-height:44px;border:0;background:#fff;font-size:16px">🗑️</button></div>';
  }).join('')||'<div style="color:#64748b;font-size:13px">لا مهام.</div>';
  el.querySelectorAll('[data-tim69-toggle]').forEach(function(cb){cb.addEventListener('change',async function(){
    var cc=creds();var rr=await rpc('tim_bundle69_task_toggle69',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:cb.getAttribute('data-tim69-toggle'),p_done:cb.checked});
    if(rr.ok)openStudy();else{toast(failMsg(rr));cb.checked=!cb.checked;}});});
  el.querySelectorAll('[data-tim69-del]').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var rr=await rpc('tim_bundle69_task_delete69',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute('data-tim69-del')});
    if(rr.ok){toast('حُذفت المهمة من السحابة.');openStudy();}else toast(failMsg(rr));});});
}
async function loadNotes(box){
  var el=box.querySelector('#tim69-notes');var c=creds();
  var r=await rpc('tim_bundle69_note_list69',{p_reg_id:c.p_reg_id,p_code:c.p_code});
  if(!r.ok){el.innerHTML=esc(failMsg(r));return;}
  var items=(r.data&&r.data.items)||[];
  el.innerHTML=items.map(function(i){
    return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:8px;margin-top:6px;display:flex;gap:8px"><div style="flex:1">'+esc(i.message)
     +'<br><span style="color:#64748b;font-size:11px">'+esc(String(i.created_at||'').slice(0,16))+'</span></div>'
     +'<button type="button" data-tim69-ndel="'+esc(i.id)+'" aria-label="حذف الملاحظة" style="min-width:44px;min-height:44px;border:0;background:#fff;font-size:16px">🗑️</button></div>';
  }).join('')||'<div style="color:#64748b;font-size:13px">لا ملاحظات بعد.</div>';
  el.querySelectorAll('[data-tim69-ndel]').forEach(function(b){b.addEventListener('click',async function(){
    var cc=creds();var rr=await rpc('tim_bundle69_note_delete69',{p_reg_id:cc.p_reg_id,p_code:cc.p_code,p_id:b.getAttribute('data-tim69-ndel')});
    if(rr.ok)openStudy();else toast(failMsg(rr));});});
}
function mount(){
  if(role()!=='Student')return;
  if(document.getElementById('tim69-btn'))return;
  var btn=document.createElement('button');btn.id='tim69-btn';btn.type='button';
  btn.textContent='📚';btn.title='خطة مذاكرتي وملاحظاتي';btn.setAttribute('aria-label','خطة مذاكرتي وملاحظاتي');
  btn.style.cssText='position:fixed;bottom:184px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#5B63F6;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openStudy);document.body.appendChild(btn);
}
var timer=null;
function queue(){clearTimeout(timer);timer=setTimeout(mount,300);}
function init(){mount();new MutationObserver(queue).observe(document.body,{childList:true,subtree:true});}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
window.__tim69={open:openStudy,grade:tim69Grade69};
})();
