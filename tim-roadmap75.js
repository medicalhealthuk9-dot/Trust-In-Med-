// TRUST IN MED Bundle 75 — 50-feature roadmap batch 1 (6 built).
// ساعات مكتبية وحجز · سلسلة حضوري وشارات · كشف درجاتي ·
// بطاقات من بنك الأسئلة · عدّاد الاختبار وخطة تلقائية · سؤال مجهول للدكتور
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
async function rpc(name,args){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
 var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
 if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function fail(r){return '⚠️ لم يتم: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #67).':(r.error==='auth_required'?'سجّل دخولك كطالب مربوط برقم القيد أولاً.':(r.error==='slot_full'?'الموعد ممتلئ.':(r.error==='rate_limited'?'حد يومي: انتظر غدًا.':'رفض الخادم ('+esc(r.error||'')+').'))));}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:44px';
var BTN='min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:0 14px;margin-top:8px';
function shell(body){var old=document.getElementById('tim75-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim75-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','ميزات جديدة');
 box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:520px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
 +'<h2 style="font-size:18px;font-weight:900;margin:0 0 8px">✨ ميزات جديدة — دفعة الخمسين الأولى</h2>'+body
 +'<button data-c type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
 document.body.appendChild(box);box.querySelector('[data-c]').addEventListener('click',function(){box.remove();});return box;}
function sec(t,inner){return '<section style="border:1px solid #e2e8f0;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">'+t+'</h3>'+inner+'</section>';}
async function open75(){
 var box=shell(
  sec('🕐 ساعات مكتبية وحجز موعد','<div data-office>جارٍ التحميل…</div>')
 +sec('🔥 سلسلة حضوري وشارات','<div data-streak>جارٍ التحميل…</div>')
 +sec('🎓 كشف درجاتي التراكمي','<div data-transcript>جارٍ التحميل…</div>')
 +sec('🃏 بطاقات من بنك الأسئلة','<input data-bank-subj placeholder="المادة (فارغ = الكل)" style="'+INP+'"><button data-bank type="button" style="'+BTN+'">إنشاء بطاقاتي تلقائيًا</button><div data-bank-out></div>')
 +sec('⏳ عدّاد الاختبار وخطة تلقائية','<input data-exam-subj placeholder="المادة" style="'+INP+'"><input data-exam-date type="date" style="'+INP+'"><button data-exam type="button" style="'+BTN+'">احسب الخطة</button><div data-exam-out></div>')
 +sec('❓ سؤال مجهول للدكتور','<input data-anon-subj placeholder="المادة" style="'+INP+'"><textarea data-anon-q placeholder="سؤالك دون اسمك" style="'+INP+'"></textarea><button data-anon type="button" style="'+BTN+'">إرسال مجهول</button><div data-anon-list>جارٍ التحميل…</div>'));
 var c=creds();
 var off=await rpc('tim_bundle75_office_list75',c);
 var od=box.querySelector('[data-office]');
 if(!off.ok)od.textContent=fail(off);
 else if(!off.data.items.length)od.textContent='لا مواعيد مكتبية منشورة بعد.';
 else{od.innerHTML=off.data.items.map(function(s){return '<div style="margin-top:8px">'+esc(s.doctor)+' — '+esc(s.subject)+' · '+esc(new Date(s.slot_at).toLocaleString('ar'))+' ('+s.booked+'/'+s.capacity+') '
   +(s.mine?'✅ محجوز لك':'<button data-book="'+s.id+'" type="button" style="'+BTN+'">احجز</button>')+'</div>';}).join('');
  od.querySelectorAll('[data-book]').forEach(function(b){b.addEventListener('click',async function(){
   var r=await rpc('tim_bundle75_office_book75',Object.assign({},c,{p_slot:b.getAttribute('data-book')}));
   b.textContent=r.ok&&r.data.verified?'✅ تم الحجز':fail(r);});});}
 var st=await rpc('tim_bundle75_streak75',c);
 box.querySelector('[data-streak]').textContent=st.ok?('حضرت '+st.data.present+' محاضرة في '+st.data.present_days+' يوم · غبت '+st.data.absent+' · شارتك: '+st.data.badge):fail(st);
 var tr=await rpc('tim_bundle75_transcript75',c);
 box.querySelector('[data-transcript]').innerHTML=tr.ok?(
   (tr.data.items.length?tr.data.items.map(function(i){return '<div>'+esc(i.subject||i.exam)+': '+esc(i.result)+(i.score!=null?' ('+i.score+')':'')+'</div>';}).join('')
    +'<b>المعدل: '+(tr.data.average==null?'لا درجات رقمية بعد':tr.data.average)+' · مواد: '+tr.data.subjects+'</b>'
    :'لا نتائج منشورة لك بعد.')):esc(fail(tr));
 box.querySelector('[data-bank]').addEventListener('click',async function(){
  var r=await rpc('tim_bundle75_flash_from_bank75',Object.assign({},c,{p_subject:box.querySelector('[data-bank-subj]').value}));
  box.querySelector('[data-bank-out]').textContent=r.ok?('✅ أُضيفت '+r.data.added+' بطاقة إلى بطاقاتي.'):fail(r);});
 box.querySelector('[data-exam]').addEventListener('click',async function(){
  var r=await rpc('tim_bundle75_exam_plan75',Object.assign({},c,{p_subject:box.querySelector('[data-exam-subj]').value,p_date:box.querySelector('[data-exam-date]').value||null}));
  box.querySelector('[data-exam-out]').textContent=r.ok?('⏳ باقي '+r.data.days_left+' يوم على '+r.data.subject+' — خطتك: '+r.data.plan):fail(r);});
 var al=await rpc('tim_bundle75_anon_list75',c);
 box.querySelector('[data-anon-list]').innerHTML=al.ok?(al.data.items.length?al.data.items.map(function(q){
   return '<div style="margin-top:8px"><b>'+esc(q.subject)+'</b> '+esc(q.question)+(q.answer?'<br>💬 '+esc(q.answered_by)+': '+esc(q.answer):'<br>⏳ بانتظار جواب الدكتور')+'</div>';}).join(''):'لا أسئلة بعد.'):esc(fail(al));
 box.querySelector('[data-anon]').addEventListener('click',async function(){
  var r=await rpc('tim_bundle75_anon_ask75',Object.assign({},c,{p_subject:box.querySelector('[data-anon-subj]').value,p_q:box.querySelector('[data-anon-q]').value}));
  if(r.ok&&r.data.verified)open75();else box.querySelector('[data-anon-list]').textContent=fail(r);});
}
function mount(){if(document.getElementById('tim75-btn'))return;
 var b=document.createElement('button');b.id='tim75-btn';b.type='button';b.textContent='✨ ميزات جديدة';
 b.setAttribute('aria-label','ميزات جديدة');
 b.style.cssText='position:fixed;bottom:150px;left:14px;z-index:1300;min-height:44px;border-radius:999px;background:#0f766e;color:#fff;font-weight:900;border:0;padding:0 16px;box-shadow:0 8px 24px rgba(0,0,0,.25)';
 b.addEventListener('click',open75);document.body.appendChild(b);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount);else mount();
window.__tim75Open=open75;
})();
