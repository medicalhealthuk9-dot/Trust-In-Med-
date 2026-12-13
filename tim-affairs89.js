/* Bundle89 student affairs Rep+SA */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
function allowed(){var r=role();return r==='Super Admin'||r==='Representative';}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return{ok:false,error:'missing'};var r=await b.rpc(n,a||{},12000).catch(function(){return null;});if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error};return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function fail(r){return '⚠️ لم يتم: '+(r.error==='missing'?'ينتظر تحديث الخادم (SQL #74).':r.error==='forbidden'?'شؤون الطلاب للمندوب والمشرف العام فقط.':r.error==='blocked'?'أنت محظور من الإرسال، راجع شؤون الطلاب.':r.error==='rate_limited'?'تجاوزت حد الإرسال اليومي، انتظر غدًا.':'رفض الخادم ('+esc(r.error||'')+').');}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:44px';
var BTN='min-height:44px;border-radius:12px;background:#0f766e;color:#fff;font-weight:900;border:0;padding:0 14px;margin-top:8px';
function item(kind,x){
 var who=x.sender_name?('<b>'+esc(x.sender_name)+'</b> · '+esc(x.reg_id||'')+' · '+esc(x.group||'')):(x.name?esc(x.name):'');
 return '<div style="border-top:1px solid #e2e8f0;padding:10px 0">'+who+'<div>'+esc(x.message||x.question||x.body||x.reason||'')+'</div>'
 +(x.subject?'<small>'+esc(x.subject)+'</small> ':'')+'<small>الحالة: '+esc(x.status||(x.approved?'معتمد':'بانتظار'))+'</small>'
 +(x.reply?'<div>↩️ '+esc(x.reply)+'</div>':'')+(x.answer?'<div>↩️ '+esc(x.answer)+'</div>':'')
 +((kind==='support'||kind==='appeal'||kind==='suggestion')?'<input data-reply="'+kind+':'+x.id+'" placeholder="اكتب الرد للطالب" style="'+INP+'"><button data-reply-btn="'+kind+':'+x.id+'" type="button" style="'+BTN+'">إرسال الرد</button>':'')
 +(x.reg_id?'<button data-block="'+esc(x.reg_id)+'" type="button" style="'+BTN+';background:#b91c1c;margin-inline-start:6px">'+(x.blocked?'فك حظر المرسل':'🚫 حظر المرسل')+'</button>':'')
 +'</div>';}
function sec(t,arr,kind){return '<section style="border:1px solid #e2e8f0;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">'+t+' ('+((arr||[]).length)+')</h3>'+((arr||[]).length?arr.map(function(x){return item(kind,x);}).join(''):'<p>لا شيء بعد.</p>')+'</section>';}
async function open89(){
 if(!allowed())return;
 var c=creds(),old=document.getElementById('tim89-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim89-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','شؤون الطلاب');
 box.style.cssText='position:fixed;inset:0;z-index:1480;background:rgba(15,23,42,.65);display:flex;align-items:flex-start;justify-content:center;padding:12px;overflow:auto';
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:640px;width:100%;padding:18px;margin:auto"><h2 style="margin:0;font-weight:900">🎓 شؤون الطلاب</h2><p>رسائل الطلاب وشكاواهم تصل هنا للمندوب والمشرف العام، مع اسم المرسل ورقم قيده ومجموعته.</p><div data-inbox>جارٍ جلب شؤون الطلاب من السحابة…</div><button data-close type="button" style="width:100%;min-height:48px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
 document.body.appendChild(box);
 box.querySelector('[data-close]').onclick=function(){box.remove();};
 var r=await rpc('tim_bundle89_inbox89',{p_code:c.p_code});
 var el=box.querySelector('[data-inbox]');
 if(!r.ok){el.textContent=fail(r);return;}
 var d=r.data;
 el.innerHTML=sec('🛟 الشكاوى والدعم',d.support,'support')+sec('🙋 أسئلة مجهولة للدكتور',d.anon,'anon')+sec('📝 أعذار الغياب',d.excuses,'excuse')+sec('⚖️ تظلمات النتائج',d.appeals,'appeal')+sec('💡 اقتراحات الطلاب',d.suggestions,'suggestion')+sec('🏅 متفوقون',d.honor,'honor')+sec('🤝 بنك مشترك بانتظار الاعتماد',d.shared,'shared');
 box.addEventListener('click',async function(e){
  var rb=e.target.getAttribute&&e.target.getAttribute('data-reply-btn');
  var bl=e.target.getAttribute&&e.target.getAttribute('data-block');
  if(rb){var p=rb.split(':'),inp=box.querySelector('[data-reply="'+rb+'"]');var rr=await rpc('tim_bundle89_reply89',{p_code:c.p_code,p_kind:p[0],p_id:p[1],p_reply:inp?inp.value:'',p_status:'answered'});e.target.textContent=rr.ok?'✅ أُرسل الرد للطالب':fail(rr);}
  else if(bl){var un=e.target.textContent.indexOf('فك')>=0;var br=await rpc('tim_affairs_block89',{p_code:c.p_code,p_reg_id:bl,p_reason:'إساءة استخدام شؤون الطلاب',p_block:!un});e.target.textContent=br.ok?(un?'✅ فُك الحظر':'🚫 حُظر المرسل'):fail(br);}
 });
}
function ensure(){
 var btn=document.getElementById('tim89-affairs-btn');
 if(!btn){btn=document.createElement('button');btn.id='tim89-affairs-btn';btn.type='button';btn.textContent='🎓 شؤون الطلاب';
  btn.setAttribute('aria-label','شؤون الطلاب: شكاوى ورسائل الطلاب');
  btn.style.cssText='display:none;margin:8px auto;min-height:56px;padding:12px 26px;border-radius:999px;border:0;background:#0f766e;color:#fff;font-size:18px;font-weight:900;font-family:inherit;cursor:pointer;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.onclick=open89;
  var strip=document.getElementById('tim81-features-strip');
  if(strip&&strip.parentElement)strip.parentElement.insertBefore(btn,strip);
  else document.body.appendChild(btn);}
 btn.style.display=allowed()?'block':'none';btn.hidden=!allowed();
 /* student complaint entry in dock area */
 var sb=document.getElementById('tim89-complaint-btn');
 if(!sb){sb=document.createElement('button');sb.id='tim89-complaint-btn';sb.type='button';sb.textContent='🎓 إرسال شكوى / اقتراح لشؤون الطلاب';
  sb.style.cssText='display:none;margin:8px auto;min-height:48px;padding:10px 18px;border-radius:999px;border:2px solid #0f766e;background:#ecfdf5;color:#065f46;font-weight:900;font-family:inherit;cursor:pointer';
  sb.onclick=async function(){var msg=prompt('اكتب شكواك أو اقتراحك لشؤون الطلاب');if(!msg)return;var c=creds();var r=await rpc('tim_bundle89_complaint89',{p_reg_id:c.p_reg_id,p_code:c.p_code,p_kind:'شكوى',p_message:msg});sb.textContent=r.ok?'✅ وصلت شكواك لشؤون الطلاب':fail(r);};
  var strip2=document.getElementById('tim81-features-strip');
  if(strip2&&strip2.parentElement)strip2.parentElement.appendChild(sb);else document.body.appendChild(sb);}
 var isStudent=role()==='Student';sb.style.display=isStudent?'block':'none';sb.hidden=!isStudent;
}
setInterval(ensure,1500);setTimeout(ensure,600);
window.__tim89={open:open89,allowed:allowed};
})();
