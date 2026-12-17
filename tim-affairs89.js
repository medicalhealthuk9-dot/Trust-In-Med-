/* Bundle89+90 student affairs Rep+SA: overview populated on tap */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
function norm104(r){r=String(r||'').trim().toLowerCase();if(/super|المشرف الأعلى|المشرف العام|سوبر/.test(r))return 'Super Admin';if(/representative|^rep$|مندوب|مندوبة/.test(r))return 'Representative';if(/admin|مشرف|أدمن/.test(r))return 'Admin';if(/doctor|دكتور/.test(r))return 'Doctor';if(/student|طالب/.test(r))return 'Student';return r;}
function allowed(){var r=norm104(role());return r==='Super Admin'||r==='Representative';}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return{ok:false,error:'missing'};var r=await b.rpc(n,a||{},12000).catch(function(){return null;});if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error};return r;}
function creds(){var b=bridge();var personal='';var actor='';try{personal=b&&b.code?b.code():'';}catch(e){}try{actor=b&&b.actorCode?b.actorCode():'';}catch(e){}return{p_reg_id:b&&b.reg?b.reg():'',p_code:actor||personal,p_personal:personal||actor};}
function fail(r){return '⚠️ لم يتم: '+(r.error==='missing'?'ينتظر تحديث الخادم (SQL #75).':r.error==='forbidden'?'شؤون الطلاب للمندوب والمشرف الأعلى فقط.':r.error==='blocked'?'أنت محظور من الإرسال، راجع شؤون الطلاب.':r.error==='rate_limited'?'تجاوزت حد الإرسال اليومي، انتظر غدًا.':'رفض الخادم ('+esc(r.error||'')+').');}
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
function sec(t,arr,kind,why){return '<section style="border:1px solid #e2e8f0;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">'+t+' ('+((arr||[]).length)+')</h3>'+((arr||[]).length?arr.map(function(x){return item(kind,x);}).join(''):'<p>'+(why||'لا شيء بعد.')+'</p>')+'</section>';}
function card(t,v,sub){return '<div style="border:1px solid #99f6e4;background:#f0fdfa;border-radius:16px;padding:12px;min-width:130px;flex:1"><div style="font-weight:900">'+t+'</div><div style="font-size:26px;font-weight:900">'+esc(v)+'</div><small>'+esc(sub||'')+'</small></div>';}
function rows(arr,fn,why){return (arr&&arr.length)?arr.map(fn).join(''):'<p>'+why+'</p>';}
function overviewHtml(d){
 var g=(d.groups||[]).map(function(x){return '<span style="display:inline-block;border:1px solid #cbd5e1;border-radius:999px;padding:4px 10px;margin:2px">عملي '+esc(x.prac)+': <b>'+esc(x.count)+'</b></span>';}).join('');
 var c=d.counts||{};
 return '<section style="border:2px solid #0f766e;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">📊 نظرة عامة على الطلاب</h3>'
 +'<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:10px">'+card('👥 طلاب نطاقك',d.students_count,'من السحابة الآن')+card('📢 التعاميم',(d.announcements||{}).count||0,'سارية لنطاقك')+card('📚 المحاضرات',(d.lectures||{}).count||0,'آخر ٧ أيام')+card('📊 النتائج',(d.results||{}).rows||0,'لـ '+((d.results||{}).students||0)+' طالبًا')+'</div>'
 +'<h4 style="font-weight:900;margin:12px 0 4px">المجموعات العملية</h4>'+(g||'<p>لا مجموعات مسجلة بعد في نطاقك.</p>')
 +'<h4 style="font-weight:900;margin:12px 0 4px">⚠️ أقل من ٧٥٪ حضورًا ('+((d.below75||[]).length)+')</h4>'+rows(d.below75,function(x){return '<div style="border-top:1px solid #e2e8f0;padding:6px 0"><b>'+esc(x.name)+'</b> · '+esc(x.reg_id)+' · عملي '+esc(x.prac)+' — حضر '+esc(x.attended)+' من '+esc(x.held)+' ('+esc(x.pct)+'٪)</div>';},'لا طالب تحت ٧٥٪ في الكشوفات المحفوظة، أو لا كشوفات بعد.')
 +'<h4 style="font-weight:900;margin:12px 0 4px">🚫 الأكثر غيابًا</h4>'+rows(d.top_absentees,function(x){return '<div style="border-top:1px solid #e2e8f0;padding:6px 0"><b>'+esc(x.name)+'</b> · '+esc(x.reg_id)+' · عملي '+esc(x.prac)+' — غاب '+esc(x.absent)+' من '+esc(x.held)+'</div>';},'لا غياب مسجل في الكشوفات المحفوظة بعد.')
 +'<h4 style="font-weight:900;margin:12px 0 4px">📢 آخر التعاميم</h4>'+rows((d.announcements||{}).recent,function(x){return '<div style="border-top:1px solid #e2e8f0;padding:6px 0">'+esc(x.title)+' <small>'+esc(String(x.at||'').slice(0,10))+'</small></div>';},'لا تعاميم سارية لنطاقك بعد.')
 +'<h4 style="font-weight:900;margin:12px 0 4px">📚 آخر المحاضرات</h4>'+rows((d.lectures||{}).recent,function(x){return '<div style="border-top:1px solid #e2e8f0;padding:6px 0">'+esc(x.subject||'')+' — '+esc(x.title||'')+' <small>'+esc(x.target||'')+'</small></div>';},'لا محاضرات منشورة لنطاقك في آخر ٧ أيام.')
 +'<p style="margin-top:10px">🛟 شكاوى: <b>'+esc(c.support||0)+'</b> · 🙋 مجهولة: <b>'+esc(c.anon||0)+'</b> · 📝 أعذار: <b>'+esc(c.excuses||0)+'</b> · ⚖️ تظلمات: <b>'+esc(c.appeals||0)+'</b> · 💡 اقتراحات: <b>'+esc(c.suggestions||0)+'</b> · 🏅 متفوقون: <b>'+esc(c.honor||0)+'</b> · 🤝 بنك بانتظار الاعتماد: <b>'+esc(c.shared||0)+'</b></p></section>';}
async function open89(){
 if(!allowed())return;
 var c=creds(),old=document.getElementById('tim89-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim89-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','شؤون الطلاب');
 box.style.cssText='position:fixed;inset:0;z-index:1480;background:rgba(15,23,42,.65);display:flex;align-items:flex-start;justify-content:center;padding:12px;overflow:auto';
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:640px;width:100%;padding:18px;margin:auto"><h2 style="margin:0;font-weight:900">🎓 شؤون الطلاب</h2><p>كل شيء حول طلاب نطاقك يظهر هنا فورًا: العدد والمجموعات والحضور والتعاميم والمحاضرات والنتائج والشكاوى، مع اسم المرسل ورقم قيده ومجموعته.</p><div style="display:flex;gap:6px"><input data-search placeholder="ابحث عن طالب بالاسم أو رقم القيد" style="'+INP+';flex:1"><button data-search-btn type="button" style="'+BTN+'">بحث</button></div><div data-search-out></div><div data-overview>جارٍ جلب نظرة عامة على الطلاب من السحابة…</div><div data-inbox>جارٍ جلب شكاوى ورسائل الطلاب من السحابة…</div><button data-close type="button" style="width:100%;min-height:48px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
 document.body.appendChild(box);
 box.querySelector('[data-close]').onclick=function(){box.remove();};
 var both=await Promise.all([rpc('tim_bundle90_overview90',{p_code:c.p_code,p_query:''}),rpc('tim_bundle89_inbox89',{p_code:c.p_code})]);
 var ov=both[0],r=both[1];
 var oel=box.querySelector('[data-overview]');
 oel.innerHTML=ov.ok?overviewHtml(ov.data):'<p>'+fail(ov)+'</p>';
 var el=box.querySelector('[data-inbox]');
 if(!r.ok){el.textContent=(!ov.ok&&fail(ov)===fail(r))?'':fail(r);}
 else{var d=r.data;
 el.innerHTML=sec('🛟 الشكاوى والدعم',d.support,'support','لا شكاوى بعد — عندما يرسل طالب شكوى تظهر هنا باسمه ورقم قيده ومجموعته.')+sec('🙋 أسئلة مجهولة للدكتور',d.anon,'anon','لا أسئلة مجهولة بعد.')+sec('📝 أعذار الغياب',d.excuses,'excuse','لا أعذار غياب بعد.')+sec('⚖️ تظلمات النتائج',d.appeals,'appeal','لا تظلمات نتائج بعد.')+sec('💡 اقتراحات الطلاب',d.suggestions,'suggestion','لا اقتراحات بعد.')+sec('🏅 متفوقون',d.honor,'honor','لا ترشيحات متفوقين بعد.')+sec('🤝 بنك مشترك بانتظار الاعتماد',d.shared,'shared','لا أسئلة مشتركة بانتظار الاعتماد.');}
 box.querySelector('[data-search-btn]').onclick=async function(){var q=box.querySelector('[data-search]').value;var out=box.querySelector('[data-search-out]');out.textContent='جارٍ البحث…';var sr=await rpc('tim_bundle90_overview90',{p_code:c.p_code,p_query:q});if(!sr.ok){out.textContent=fail(sr);return;}var arr=sr.data.search_results||[];out.innerHTML=arr.length?arr.map(function(x){return '<div style="border:1px solid #99f6e4;border-radius:12px;padding:8px;margin-top:6px"><b>'+esc(x.name)+'</b> · '+esc(x.reg_id)+' · نظري '+esc(x.theo||'')+' · عملي '+esc(x.prac||'')+'</div>';}).join(''):'<p>لا طالب بهذا الاسم أو الرقم في نطاقك.</p>';};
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
 var _d=allowed()?'block':'none';if(btn.style.display!==_d)btn.style.display=_d;if(btn.hidden===allowed())btn.hidden=!allowed(); /*130 idempotent*/
 /* student complaint entry in dock area */
 var sb=document.getElementById('tim89-complaint-btn');
 if(!sb){sb=document.createElement('button');sb.id='tim89-complaint-btn';sb.type='button';sb.textContent='🎓 إرسال شكوى / اقتراح لشؤون الطلاب';
  sb.style.cssText='display:none;margin:8px auto;min-height:48px;padding:10px 18px;border-radius:999px;border:2px solid #0f766e;background:#ecfdf5;color:#065f46;font-weight:900;font-family:inherit;cursor:pointer';
  sb.onclick=function(){var f=document.getElementById('tim93-complaint-form');if(f){f.remove();return;}f=document.createElement('div');f.id='tim93-complaint-form';f.style.cssText='max-width:520px;margin:8px auto;background:#fff;border:2px solid #0f766e;border-radius:16px;padding:14px';f.innerHTML='<b>🎓 شكوى / اقتراح لشؤون الطلاب</b><textarea data-msg rows="4" placeholder="اكتب شكواك أو اقتراحك" style="'+INP+'"></textarea><div data-out role="status"></div><button data-send type="button" style="'+BTN+'">إرسال لشؤون الطلاب</button>';sb.parentElement.insertBefore(f,sb.nextSibling);f.querySelector('[data-send]').onclick=async function(){var msg=f.querySelector('[data-msg]').value.trim();var out=f.querySelector('[data-out]');if(msg.length<5){out.textContent='⚠️ اكتب رسالة كافية أولًا.';return;}out.textContent='جارٍ الإرسال…';var c=creds();var r=await rpc('tim_bundle89_complaint89',{p_reg_id:c.p_reg_id,p_code:c.p_personal,p_kind:'شكوى',p_message:msg});out.textContent=r.ok?'✅ وصلت شكواك لشؤون الطلاب':fail(r);if(r.ok)f.querySelector('[data-msg]').value='';};};
  var strip2=document.getElementById('tim81-features-strip');
  if(strip2&&strip2.parentElement)strip2.parentElement.appendChild(sb);else document.body.appendChild(sb);}
 var isStudent=norm104(role())==='Student';var _d2=isStudent?'block':'none';if(sb.style.display!==_d2)sb.style.display=_d2;if(sb.hidden===isStudent)sb.hidden=!isStudent; /*130*/
}
setTimeout(ensure,600);try{var _t130=0;new MutationObserver(function(){if(_t130)return;_t130=setTimeout(function(){_t130=0;ensure();},900);}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){} /*130 no interval repaint*/
window.__tim89={open:open89,allowed:allowed,norm104:norm104};
})();
