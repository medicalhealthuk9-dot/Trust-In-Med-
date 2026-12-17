// Bundle 77 deep audit: system health, storage 10GB, staff queues, organization.
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};var r=await b.rpc(n,a||{},12000).catch(function(){return null;});if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function fail(r){return '⚠️ لم يتم: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #69).':(r.error==='forbidden'?'صلاحيتك لا تسمح.':'رفض الخادم ('+esc(r.error||'')+').'));}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:44px';
var BTN='min-height:44px;border-radius:12px;background:#0f766e;color:#fff;font-weight:900;border:0;padding:0 14px;margin-top:8px';
function sec(t,i){return '<section style="border:1px solid #e2e8f0;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">'+t+'</h3>'+i+'</section>';}
function shell(body){var old=document.getElementById('tim77-box');if(old)old.remove();var box=document.createElement('div');box.id='tim77-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','مركز صحة النظام');
box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:580px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right"><h2 style="font-size:18px;font-weight:900;margin:0">🩺 مركز صحة النظام والتدقيق</h2><p style="font-size:12px">نظام عالمي مترابط: طالب · مندوب · دكتور · أدمن · مشرف عام. التخزين النصي خفيف ضمن حد 10GB، والملفات الثقيلة محروسة.</p>'+body+'<button data-c type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
document.body.appendChild(box);box.querySelector('[data-c]').addEventListener('click',function(){box.remove();});return box;}
function val(box,s){var e=box.querySelector(s);return e?e.value.trim():'';}
async function open77(){
 var c=creds();
 var box=shell(
 sec('📊 صحة السحابة والتخزين (أدمن/مشرف)','<div data-health>جارٍ…</div>')
+sec('🕐 نشر ساعات مكتبية (دكتور/إدارة)','<input data-of-name placeholder="اسم الدكتور" style="'+INP+'"><input data-of-subj placeholder="المادة" style="'+INP+'"><input data-of-when type="datetime-local" style="'+INP+'"><input data-of-cap type="number" value="5" style="'+INP+'"><button data-of-add type="button" style="'+BTN+'">نشر موعد</button><div data-of-out></div>')
+sec('✍️ طابور المقالي للتصحيح','<div data-essays>جارٍ…</div>')
+sec('🛟 تذاكر الدعم والرد','<div data-support>جارٍ…</div><div data-my-support></div>')
+sec('🏛️ ترقية الدفعة (مشرف عام)','<div data-batches>تظهر الدفعات في صحة السحابة أعلاه.</div><input data-from placeholder="معرّف الدفعة الحالية" style="'+INP+'"><input data-to placeholder="معرّف الدفعة الجديدة" style="'+INP+'"><button data-promote type="button" style="'+BTN+'">ترقية الدفعة</button><div data-promote-out></div>')
+sec('🧭 خريطة النظام','<p style="font-size:12px;line-height:1.9">محاضرة لكل مجموعة · ملزمة للجميع · جدول لكل مجموعة · حضور يصل الطالب · نتيجة للطالب وحده · اختبار يُصحح خادميًا · مرجع برابط خفيف · كل نشر/حذف يصل سحابيًا. عزل الكليات: البيانات القديمة رُبطت بالدفعة 11، وقبل دخول دفعة ثانية يجب تفعيل ترشيح القراءات لكل دفعة.</p>'));
 var h=await rpc('tim_bundle77_health77',{p_code:c.p_code});
 var hel=box.querySelector('[data-health]');
 if(h.ok){var d=h.data,mb=(d.db_bytes/1048576).toFixed(1),pct=(d.db_bytes/d.limit_bytes*100).toFixed(3);
  hel.innerHTML='قاعدة البيانات: <b>'+mb+' MB</b> من 10GB ('+pct+'%)<br>طلاب '+d.students+' · محاضرات '+d.lectures+' · تعاميم '+d.announcements+' · كشوف '+d.sheets+' · نتائج '+d.results+' · اختبارات '+d.quizzes+' · مراجع '+d.refs+'<br>دعم مفتوح '+d.support_open+' · مقالي بلا تصحيح '+d.essays_unmarked+' · بنك بانتظار اعتماد '+d.shared_pending+'<br>بلا دفعة: محاضرات '+d.null_batch_lectures+' · تعاميم '+d.null_batch_ann+' · طلاب '+d.null_batch_students+'<br>كليات '+d.colleges+' · دفعات '+d.batches+'<br>'+(d.batches_list||[]).map(function(b){return esc(b.college)+' / '+esc(b.batch)+' <code>'+esc(b.id)+'</code>';}).join('<br>');
 }else hel.textContent=fail(h);
 var eq=await rpc('tim_bundle77_essay_queue77',{p_code:c.p_code});
 var eel=box.querySelector('[data-essays]');
 if(eq.ok)eel.innerHTML=eq.data.items.length?eq.data.items.map(function(e){return '<div style="border-top:1px solid #eee;padding:8px 0"><b>'+esc(e.subject)+'</b> '+esc(e.prompt)+'<br>'+esc(e.body)+'<br><input data-score="'+esc(e.id)+'" type="number" min="0" max="100" placeholder="الدرجة" style="'+INP+'"><input data-rubric="'+esc(e.id)+'" placeholder="روبرك: محتوى/تنظيم/دقة" style="'+INP+'"><button data-mark="'+esc(e.id)+'" type="button" style="'+BTN+'">حفظ التصحيح</button></div>';}).join(''):'لا مقالي بانتظار التصحيح.';
 else eel.textContent=fail(eq);
 var sl=await rpc('tim_bundle77_support_list77',{p_code:c.p_code});
 var sel=box.querySelector('[data-support]');
 if(sl.ok)sel.innerHTML=sl.data.items.length?sl.data.items.map(function(s){return '<div style="border-top:1px solid #eee;padding:8px 0">'+esc(s.message)+' — '+esc(s.status)+(s.reply?'<br>الرد: '+esc(s.reply):'<br><input data-reply="'+esc(s.id)+'" placeholder="ردك" style="'+INP+'"><button data-reply-btn="'+esc(s.id)+'" type="button" style="'+BTN+'">إرسال الرد</button>')+'</div>';}).join(''):'لا تذاكر.';
 else sel.textContent=fail(sl);
 var mine=await rpc('tim_bundle77_my_support77',c);
 if(mine.ok&&mine.data.items.length)box.querySelector('[data-my-support]').innerHTML='<b>تذاكري:</b><br>'+mine.data.items.map(function(s){return esc(s.message)+' ← '+(s.reply?esc(s.reply):'بانتظار الرد');}).join('<br>');
 box.addEventListener('click',async function(e){
  if(e.target.hasAttribute('data-of-add')){var when=val(box,'[data-of-when]');var r=await rpc('tim_bundle75_office_add75',{p_code:c.p_code,p_doctor:val(box,'[data-of-name]'),p_subject:val(box,'[data-of-subj]'),p_starts:when?new Date(when).toISOString():null,p_capacity:parseInt(val(box,'[data-of-cap]'),10)||5});box.querySelector('[data-of-out]').textContent=r.ok?'✅ نُشر الموعد ويصل الطلاب':'⚠️ '+fail(r);}
  else if(e.target.hasAttribute('data-mark')){var id=e.target.getAttribute('data-mark');var r2=await rpc('tim_bundle76_essay_mark76',{p_code:c.p_code,p_id:id,p_score:parseInt(val(box,'[data-score="'+id+'"]'),10),p_rubric:val(box,'[data-rubric="'+id+'"]')});e.target.textContent=r2.ok?'✅ حُفظ التصحيح':fail(r2);}
  else if(e.target.hasAttribute('data-reply-btn')){var id2=e.target.getAttribute('data-reply-btn');var r3=await rpc('tim_bundle77_support_reply77',{p_code:c.p_code,p_id:id2,p_reply:val(box,'[data-reply="'+id2+'"]')});e.target.textContent=r3.ok?'✅ أُرسل الرد للطالب':fail(r3);}
  else if(e.target.hasAttribute('data-promote')){if(!confirm('ترقية كل طلاب الدفعة؟'))return;var r4=await rpc('tim_bundle76_admin76',{p_code:c.p_code,p_action:'promote',p_data:{from_batch:val(box,'[data-from]'),to_batch:val(box,'[data-to]')}});box.querySelector('[data-promote-out]').textContent=r4.ok?'✅ رُقّي '+r4.data.promoted+' طالبًا':fail(r4);}
 });
}
function role79(){var b=window.__tim68Bridge||window.__tim66Bridge;try{return (b&&b.role&&b.role())||'';}catch(e){return '';}}
function mount(){if(role79()!=='Super Admin'&&role79()!=='Admin'&&role79()!=='Representative'){var o=document.getElementById('tim77-btn');if(o)o.remove();return;}if(document.getElementById('tim77-btn'))return;var b=document.createElement('button');b.id='tim77-btn';b.type='button';b.textContent='🩺 صحة النظام';b.setAttribute('aria-label','مركز صحة النظام');
b.style.cssText='position:fixed;bottom:206px;left:14px;z-index:1190;min-height:44px;border-radius:999px;background:#7c3aed;color:#fff;font-weight:900;border:0;padding:0 16px;box-shadow:0 8px 24px rgba(0,0,0,.25)';
b.addEventListener('click',open77);document.body.appendChild(b);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount);else mount();try{var _t130=0;new MutationObserver(function(){if(_t130)return;_t130=setTimeout(function(){_t130=0;mount();},900);}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){} /*130*/
window.__tim77={open:open77};
})();
