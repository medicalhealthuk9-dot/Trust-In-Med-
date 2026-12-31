/* Bundle131 multi-university phase 1 — التطبيق لكل الجامعات.
   Scope chip (static, in header flow, never floating/covering):
   🌍 university • college • batch for the signed-in user.
   Panel: Super Admin manages universities>colleges>batches (+terms,
   groups, student assignment, full provision). Student/Rep/Doctor/
   Admin see only their own scope; adding is SA-only in UI and server.
   Fallback before SQL #131 runs: existing tenant72 RPCs keep college/
   batch management working and the panel says honestly that the
   university layer waits for the server update. No dead buttons. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();return (b&&b.role&&b.role())||'';}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');}catch(e){}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
async function rpc(name,args){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
  var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
  if(!r)return{ok:false};
  if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};
  return r;}
/* Pure logic (tested): who may add university/college/batch. */
function canManage131(r){return r==='Super Admin';}
function scopeLabel131(s){
  if(!s)return '';
  var parts=[s.university,s.college,s.batch].filter(Boolean);
  return parts.join(' • ');
}
function treeCount131(universities){
  var c=0,b=0;(universities||[]).forEach(function(u){
    (u.colleges||[]).forEach(function(col){c++;b+=(col.batches||[]).length;});});
  return{universities:(universities||[]).length,colleges:c,batches:b};
}
window.tim131CanManage=canManage131;
window.tim131ScopeLabel=scopeLabel131;
window.tim131TreeCount=treeCount131;

var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:44px;box-sizing:border-box';
var BTN='min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:0 14px;width:100%;margin-top:8px;cursor:pointer';
var myScope=null;

async function loadScope(){
  var c=creds();
  var r=await rpc('tim_bundle131_my_scope131',c);
  if(r.ok){myScope=r.data;return myScope;}
  if(r.kind==='missing'||r.error==='auth_required'){
    var m=await rpc('tim_bundle72_my_tenant72',c);
    if(m.ok){myScope={university:'جامعة 21 سبتمبر',college:m.data.college,batch:m.data.batch};return myScope;}
  }
  if(role()==='Super Admin'){myScope={university:'كل الجامعات',college:'',batch:''};return myScope;}
  myScope=null;return null;
}
function paintChip(){
  var chip=document.getElementById('tim131-scope-chip');
  if(!chip)return;
  var label=scopeLabel131(myScope);
  chip.textContent=label?('🌍 '+label):(en()?'🌍 Universities':'🌍 الجامعات');
  chip.title=en()?'My university scope':'نطاق جامعتي';
}
async function refreshChip(){await loadScope();paintChip();}

function failMsg(r){
  if(r&&r.error==='forbidden')return '🔒 إضافة جامعة أو كلية أو دفعة للمشرف العام فقط.';
  if(r&&r.error==='college_in_other_university')return '⚠️ هذه الكلية منسوبة لجامعة أخرى — لم تُنقل ولم تُدمج.';
  if(r&&r.error==='batch_without_university')return '⚠️ هذه الدفعة بلا جامعة منسوبة بعد — انسب كليتها لجامعة أولًا.';
  if(r&&r.error==='student_not_found')return '⚠️ لم يُوجد طالب برقم القيد هذا.';
  if(r&&r.kind==='missing')return '⚠️ طبقة الجامعات تنتظر تحديث الخادم (SQL #131).';
  return '⚠️ لم يتم: رفض الخادم'+(r&&r.error?' ('+esc(r.error)+')':'')+'.';
}

async function open131(){
  var old=document.getElementById('tim131-box');if(old)old.remove();
  var isSA=canManage131(role());
  var box=document.createElement('div');box.id='tim131-box';
  box.setAttribute('role','dialog');box.setAttribute('aria-label','الجامعات والكليات والدفعات');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:520px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 8px">🌍 الجامعات والكليات والدفعات</h2>'
   +'<div style="font-size:13px;color:#475569">Trust in Med منصة لطلاب كل الجامعات: جامعة، ثم كلية، ثم دفعة، ثم مستوى ومجموعة. كل طالب يرى جدول وإعلانات ومحاضرات نطاقه فقط، والدفعة 11 هي الجامعة الأولى ببياناتها كما هي دون أي كسر.</div>'
   +'<div id="tim131-mine" style="margin-top:10px;font-weight:900">جارٍ تحميل نطاقك…</div>'
   +'<div id="tim131-tree" style="margin-top:12px"></div>'
   +(isSA
     ?'<h3 style="font-weight:900;margin-top:16px">🎛️ إدارة المشرف العام</h3>'
      +'<input id="tim131-uni" placeholder="اسم جامعة جديدة (مثال: جامعة صنعاء)" maxlength="120" style="'+INP+'">'
      +'<button id="tim131-uni-add" type="button" style="'+BTN+'">إضافة جامعة ✓</button>'
      +'<select id="tim131-uni-sel" style="'+INP+'" aria-label="اختر الجامعة"></select>'
      +'<input id="tim131-college" placeholder="اسم كلية داخل الجامعة المختارة" maxlength="120" style="'+INP+'">'
      +'<button id="tim131-college-add" type="button" style="'+BTN+';background:#7c3aed">إضافة كلية في الجامعة ✓</button>'
      +'<select id="tim131-college-sel" style="'+INP+'" aria-label="اختر الكلية"></select>'
      +'<input id="tim131-batch" placeholder="اسم دفعة جديدة (مثال: الدفعة 12)" maxlength="80" style="'+INP+'">'
      +'<button id="tim131-batch-add" type="button" style="'+BTN+';background:#0ea5a4">إضافة دفعة ✓</button>'
      +'<h3 style="font-weight:900;margin-top:16px">🏛️ إنشاء جامعة بنظام كامل</h3>'
      +'<div style="font-size:12px;color:#475569">جامعة + كلية + أول دفعة + إعدادات كل الأقسام، معزولة عن باقي الجامعات من اليوم الأول.</div>'
      +'<input id="tim131-p-uni" placeholder="الجامعة" maxlength="120" style="'+INP+'">'
      +'<input id="tim131-p-college" placeholder="الكلية" maxlength="120" style="'+INP+'">'
      +'<input id="tim131-p-batch" placeholder="أول دفعة (مثال: الدفعة 1)" maxlength="80" style="'+INP+'">'
      +'<button id="tim131-provision" type="button" style="'+BTN+';background:#b45309">إنشاء بنظام كامل 🏛️</button>'
      +'<h3 style="font-weight:900;margin-top:16px">🎓 نسبة طالب لنطاقه</h3>'
      +'<input id="tim131-reg" placeholder="رقم قيد الطالب" maxlength="20" style="'+INP+'">'
      +'<select id="tim131-batch-sel" style="'+INP+'" aria-label="اختر الدفعة"></select>'
      +'<input id="tim131-theory" placeholder="مجموعة نظرية (مثال: B)" maxlength="10" style="'+INP+'">'
      +'<input id="tim131-prac" placeholder="مجموعة عملية (مثال: 17)" maxlength="10" style="'+INP+'">'
      +'<button id="tim131-assign" type="button" style="'+BTN+';background:#f59e0b">نسبة الطالب ✓</button>'
     :'<div style="font-size:12px;color:#475569;margin-top:12px">🔒 إضافة جامعة أو كلية أو دفعة للمشرف العام فقط — محجوبة عن الطالب والمندوب والدكتور والأدمن. أنت ترى نطاقك أعلاه، وجدولك وإعلاناتك ومحاضراتك تأتي منه فقط.</div>')
   +'<div id="tim131-out" style="margin-top:10px;font-weight:900"></div>'
   +'<button data-tim131-close type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px;cursor:pointer">إغلاق</button></div>';
  document.body.appendChild(box);
  box.querySelector('[data-tim131-close]').addEventListener('click',function(){box.remove();});
  var out=function(m){var e=box.querySelector('#tim131-out');if(e)e.textContent=m;};
  await loadScope();
  var mine=box.querySelector('#tim131-mine');
  mine.textContent=myScope?('🌍 نطاقك: '+scopeLabel131(myScope))
    :'سجّل دخولك لترى نطاق جامعتك وكليتك ودفعتك.';
  paintChip();
  var code=creds().p_code;
  var tree=box.querySelector('#tim131-tree');
  var r=isSA?await rpc('tim_bundle131_list131',{p_code:code}):{ok:false};
  if(isSA&&r.ok){
    var unis=r.data.universities||[];
    var counts=treeCount131(unis);
    tree.innerHTML='<div style="font-size:13px;font-weight:900">'+counts.universities+' جامعة • '
      +counts.colleges+' كلية • '+counts.batches+' دفعة</div>'
      +unis.map(function(u){
        return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px"><strong>🌍 '+esc(u.name)+'</strong>'
         +(u.colleges||[]).map(function(c){
            return '<div style="font-size:13px;margin-top:4px">🏛️ '+esc(c.name)
             +(c.batches||[]).map(function(b){
                return '<div style="font-size:12px;color:#475569;margin-inline-start:14px">🎓 '+esc(b.name)
                 +((b.terms||[]).length?' • '+b.terms.map(function(t){return esc(t.name)+(t.is_current?' (حالي)':'');}).join('، '):'')
                 +((b.groups||[]).length?' • '+b.groups.length+' مجموعة':'')
                 +'</div>';}).join('')+'</div>';}).join('')
         +'</div>';}).join('')
      +((r.data.unassigned_colleges||[]).length
        ?'<div style="font-size:12px;color:#b45309;margin-top:6px">⚠️ كليات بلا جامعة منسوبة بعد: '
          +r.data.unassigned_colleges.map(function(c){return esc(c.name);}).join('، ')+'</div>':'');
    box.querySelector('#tim131-uni-sel').innerHTML=unis.map(function(u){
      return '<option value="'+esc(u.id)+'">'+esc(u.name)+'</option>';}).join('');
    var colleges=[],batches=[];
    unis.forEach(function(u){(u.colleges||[]).forEach(function(c){
      colleges.push({id:c.id,label:u.name+' — '+c.name});
      (c.batches||[]).forEach(function(b){batches.push({id:b.id,label:u.name+' — '+c.name+' — '+b.name});});});});
    box.querySelector('#tim131-college-sel').innerHTML=colleges.map(function(c){
      return '<option value="'+esc(c.id)+'">'+esc(c.label)+'</option>';}).join('');
    box.querySelector('#tim131-batch-sel').innerHTML=batches.map(function(b){
      return '<option value="'+esc(b.id)+'">'+esc(b.label)+'</option>';}).join('');
  }else if(isSA){
    /* Pre-SQL131 fallback: college/batch layer still works (tenant72). */
    var r72=await rpc('tim_bundle72_list72',{p_code:code});
    if(r72.ok){
      var cols=r72.data.colleges||[];
      tree.innerHTML='<div style="font-size:12px;color:#b45309">⚠️ طبقة الجامعات تنتظر تحديث الخادم (SQL #131) — الكليات والدفعات الحالية تعمل كما هي:</div>'
        +cols.map(function(c){return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px"><strong>🏛️ '+esc(c.name)+'</strong>'
          +(c.batches||[]).map(function(b){return '<div style="font-size:13px;margin-top:4px">🎓 '+esc(b.name)+'</div>';}).join('')+'</div>';}).join('');
      box.querySelector('#tim131-college-sel').innerHTML=cols.map(function(c){
        return '<option value="'+esc(c.id)+'">'+esc(c.name)+'</option>';}).join('');
      var bs=[];cols.forEach(function(c){(c.batches||[]).forEach(function(b){
        bs.push({id:b.id,label:c.name+' — '+b.name});});});
      box.querySelector('#tim131-batch-sel').innerHTML=bs.map(function(b){
        return '<option value="'+esc(b.id)+'">'+esc(b.label)+'</option>';}).join('');
    }else{
      tree.innerHTML='<div style="font-size:13px">'+esc(failMsg(r))+'</div>';
    }
  }
  if(!isSA)return;
  var val=function(s){var e=box.querySelector(s);return e?e.value.trim():'';};
  box.querySelector('#tim131-uni-add').addEventListener('click',async function(){
    var rr=await rpc('tim_bundle131_university_add131',{p_code:code,p_name:val('#tim131-uni'),p_name_en:null});
    if(rr.ok&&rr.data.verified){toast('أُضيفت الجامعة في السحابة ✓');open131();refreshChip();}
    else out(failMsg(rr));});
  box.querySelector('#tim131-college-add').addEventListener('click',async function(){
    var uni=val('#tim131-uni-sel'),name=val('#tim131-college');
    var rr=uni?await rpc('tim_bundle131_college_add131',{p_code:code,p_university:uni,p_name:name})
              :{ok:false,kind:'missing'};
    if(!rr.ok&&rr.kind==='missing'){
      rr=await rpc('tim_bundle72_college_add72',{p_code:code,p_name:name});}
    if(rr.ok){toast('أُضيفت الكلية في السحابة ✓');open131();}
    else out(failMsg(rr));});
  box.querySelector('#tim131-batch-add').addEventListener('click',async function(){
    var rr=await rpc('tim_bundle72_batch_add72',{p_code:code,p_college:val('#tim131-college-sel'),p_name:val('#tim131-batch')});
    if(rr.ok){toast('أُضيفت الدفعة في السحابة ✓');open131();}
    else out(failMsg(rr));});
  box.querySelector('#tim131-provision').addEventListener('click',async function(){
    var rr=await rpc('tim_bundle131_provision131',{p_code:code,
      p_university:val('#tim131-p-uni'),p_college:val('#tim131-p-college'),p_batch:val('#tim131-p-batch')});
    if(rr.ok&&rr.data.verified){toast('أُنشئت الجامعة بنظام كامل في السحابة ✓');open131();refreshChip();}
    else out(failMsg(rr));});
  box.querySelector('#tim131-assign').addEventListener('click',async function(){
    var rr=await rpc('tim_bundle131_assign131',{p_code:code,p_reg_id:val('#tim131-reg'),
      p_batch:val('#tim131-batch-sel'),p_theory:val('#tim131-theory')||null,p_practical:val('#tim131-prac')||null});
    if(!rr.ok&&rr.kind==='missing'){
      rr=await rpc('tim_bundle72_assign72',{p_code:code,p_reg_id:val('#tim131-reg'),p_batch:val('#tim131-batch-sel')});}
    if(rr.ok){toast('نُسب الطالب لنطاقه ✓');out('✅ نُسب الطالب لنطاقه في السحابة.');}
    else out(failMsg(rr));});
}
window.__tim131={open:open131,refresh:refreshChip};

function mount(){
  if(document.getElementById('tim131-scope-chip'))return;
  var row=document.getElementById('tim80-header-row');
  if(!row)return;
  var chip=document.createElement('button');
  chip.id='tim131-scope-chip';chip.type='button';
  chip.setAttribute('aria-label','نطاق جامعتي');
  chip.style.cssText='min-height:44px;border-radius:999px;background:rgba(255,255,255,.14);color:#fff;'
    +'border:1px solid rgba(255,255,255,.35);font-weight:900;font-size:12px;padding:0 14px;cursor:pointer;'
    +'max-width:100%;white-space:normal;text-align:center';
  chip.textContent='🌍 الجامعات';
  chip.addEventListener('click',open131);
  row.appendChild(chip);
  refreshChip();
}
var timer=null;function queue(){clearTimeout(timer);timer=setTimeout(mount,300);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',queue);else queue();
new MutationObserver(queue).observe(document.documentElement,{childList:true,subtree:true});
})();
