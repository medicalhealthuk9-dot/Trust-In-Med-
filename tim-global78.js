// Bundle78 global: tenant feed, homework, pomodoro, goals, progress, notes,
// dictionary/calculators/labs, groups, digital ID, CV, seat/appeal/warning.
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function esc(s){return String(s==null?'':s).replace(/[&<>\"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};var r=await b.rpc(n,a||{},12000).catch(function(){return null;});if(!r)return{ok:false};if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};return r;}
function creds(){var b=bridge();return{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():''};}
function fail(r){return '⚠️ لم يتم: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #70).':(r.error==='forbidden'?'صلاحيتك لا تسمح.':r.error==='rate_limited'?'تجاوزت الحد اليومي.':'رفض الخادم ('+esc(r.error||'')+').'));}
var INP='width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:44px';
var BTN='min-height:44px;border-radius:12px;background:#0f766e;color:#fff;font-weight:900;border:0;padding:0 14px;margin-top:8px';
function sec(t,i){return '<section style="border:1px solid #e2e8f0;border-radius:16px;padding:12px;margin-top:12px"><h3 style="margin:0;font-weight:900">'+t+'</h3>'+i+'</section>';}
var timer=null,left=1500;
function open78(){var c=creds();var old=document.getElementById('tim78-box');if(old)old.remove();
var box=document.createElement('div');box.id='tim78-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','نظامي العالمي');
box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:600px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right"><h2 style="font-size:18px;font-weight:900;margin:0">🌍 نظامي العالمي</h2>'
+sec('🏛️ دفعتي فقط (عزل الكليات)','<div data-tenant>جارٍ…</div>')
+sec('🪪 هوية رقمية وسيرتي وقاعة الاختبار','<div data-my>جارٍ…</div><button data-cv type="button" style="'+BTN+'">طباعة سيرتي CV</button>')
+sec('📝 واجباتي وتذكيرها','<input data-hw placeholder="واجب جديد" style="'+INP+'"><input data-hw-due type="date" style="'+INP+'"><button data-hw-add type="button" style="'+BTN+'">حفظ الواجب</button><div data-hw-out></div>')
+sec('🍅 بومودورو','<div data-pomo style="font-size:28px;font-weight:900">25:00</div><button data-pomo-start type="button" style="'+BTN+'">ابدأ تركيز</button> <button data-pomo-stop type="button" style="'+BTN+'">إيقاف</button>')
+sec('🎯 أهداف أسبوعية وتقدمي','<input data-goal placeholder="هدف هذا الأسبوع" style="'+INP+'"><button data-goal-add type="button" style="'+BTN+'">حفظ الهدف</button><div data-goal-out></div><div data-progress></div>')
+sec('🖍️ تظليل PDF وملخص وسؤال محاضرة','<select data-note-kind style="'+INP+'"><option value="highlight">تظليل</option><option value="summary">ملخص محاضرة</option><option value="question">سؤال محاضرة</option></select><input data-note-title placeholder="المحاضرة/المادة" style="'+INP+'"><textarea data-note placeholder="نص التظليل أو الملخص" style="'+INP+'"></textarea><button data-note-add type="button" style="'+BTN+'">حفظ</button><div data-note-out></div>')
+sec('🎙️ بحث صوتي','<button data-voice type="button" style="'+BTN+'">ابحث بصوتك</button><div data-voice-out>إن لم يدعم متصفحك الصوت سنخبرك بصدق.</div>')
+sec('📖 قاموس وحاسبات وقيم مخبرية','<p style="font-size:13px;line-height:1.9">BMI = الوزن/(الطول بالمتر)² · MAP=(SBP+2DBP)/3 · Hb طبيعي تقريبًا 13–17 ذكر، 12–15 أنثى · سكر صائم 70–99 · كرياتينين 0.7–1.3. مرجع تعليمي لا يغني عن الطبيب.</p><input data-w placeholder="الوزن كجم" type="number" style="'+INP+'"><input data-h placeholder="الطول متر" type="number" step="0.01" style="'+INP+'"><button data-bmi type="button" style="'+BTN+'">احسب BMI</button><div data-bmi-out></div>')
+sec('👥 مجموعات مذاكرة وتحدي ومرشد','<input data-group placeholder="اسم المجموعة" style="'+INP+'"><input data-mentor placeholder="المرشد" style="'+INP+'"><button data-group-add type="button" style="'+BTN+'">إنشاء/عرض</button><div data-group-out></div>')
+sec('📣 تظلم نتيجة وإنذار مبكر','<input data-ap-subj placeholder="المادة" style="'+INP+'"><textarea data-ap placeholder="سبب التظلم" style="'+INP+'"></textarea><button data-ap-send type="button" style="'+BTN+'">إرسال التظلم</button><div data-ap-out></div>')
+sec('🛠️ تعيين قاعة/مقعد (إدارة)','<input data-seat-reg placeholder="رقم القيد" style="'+INP+'"><input data-seat-exam placeholder="الاختبار" style="'+INP+'"><input data-seat-room placeholder="القاعة" style="'+INP+'"><input data-seat-no placeholder="المقعد" style="'+INP+'"><button data-seat-save type="button" style="'+BTN+'">حفظ المقعد</button><div data-seat-out></div>')
+'<button data-c type="button" style="width:100%;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1;margin-top:14px">إغلاق</button></div>';
document.body.appendChild(box);box.querySelector('[data-c]').addEventListener('click',function(){box.remove();});
function v(s){var e=box.querySelector(s);return e?e.value.trim():'';}
(async function(){
 var t=await rpc('tim_bundle78_tenant_feed78',c);box.querySelector('[data-tenant]').innerHTML=t.ok?('محاضرات دفعتي '+t.data.lectures+' · تعاميم '+t.data.announcements+' · جدول '+t.data.schedule+' · نتائجي '+t.data.results+' · اختبارات '+t.data.quizzes+' · كشوف '+t.data.sheets+'<br>محاضرات دفعات أخرى لا تظهر لي: '+t.data.other_batch_lectures):fail(t);
 var m=await rpc('tim_bundle78_my78',c);box.querySelector('[data-my]').innerHTML=m.ok?(esc(m.data.name||'')+' · '+esc(c.p_reg_id)+' · '+esc(m.data.batch||'')+'<br>قاعة '+(esc(m.data.seat.room||'—'))+' مقعد '+esc(m.data.seat.seat||'—')+'<br>'+esc(m.data.early_warning)):fail(m);
 var g=await rpc('tim_bundle78_goal78',Object.assign({},c,{p_title:''}));if(g.ok)box.querySelector('[data-goal-out]').innerHTML=g.data.items.map(function(x){return '• '+esc(x.title);}).join('<br>');
})();
box.addEventListener('click',async function(e){
 if(e.target.hasAttribute('data-hw-add')){var r=await rpc('tim_bundle78_homework78',Object.assign({},c,{p_title:v('[data-hw]'),p_due:v('[data-hw-due]')||null}));box.querySelector('[data-hw-out]').innerHTML=r.ok?r.data.items.map(function(x){return '• '+esc(x.title)+' '+(x.due||'');}).join('<br>'):fail(r);}
 else if(e.target.hasAttribute('data-goal-add')){var r2=await rpc('tim_bundle78_goal78',Object.assign({},c,{p_title:v('[data-goal]')}));box.querySelector('[data-goal-out]').innerHTML=r2.ok?r2.data.items.map(function(x){return '• '+esc(x.title);}).join('<br>'):fail(r2);}
 else if(e.target.hasAttribute('data-note-add')){var r3=await rpc('tim_bundle78_note78',Object.assign({},c,{p_kind:v('[data-note-kind]'),p_title:v('[data-note-title]'),p_body:v('[data-note]')}));box.querySelector('[data-note-out]').innerHTML=r3.ok?r3.data.items.map(function(x){return '• '+esc(x.title)+': '+esc(x.body);}).join('<br>'):fail(r3);}
 else if(e.target.hasAttribute('data-group-add')){var r4=await rpc('tim_bundle78_group78',Object.assign({},c,{p_name:v('[data-group]'),p_mentor:v('[data-mentor]')}));box.querySelector('[data-group-out]').innerHTML=r4.ok?r4.data.items.map(function(x){return '• '+esc(x.name)+' ('+x.members+') مرشد: '+esc(x.mentor);}).join('<br>'):fail(r4);}
 else if(e.target.hasAttribute('data-ap-send')){var r5=await rpc('tim_bundle78_appeal78',Object.assign({},c,{p_subject:v('[data-ap-subj]'),p_body:v('[data-ap]')}));box.querySelector('[data-ap-out]').textContent=r5.ok?'✅ وصل تظلمك للإدارة':fail(r5);}
 else if(e.target.hasAttribute('data-seat-save')){var r6=await rpc('tim_bundle78_seat78',{p_code:c.p_code,p_reg_id:v('[data-seat-reg]'),p_exam:v('[data-seat-exam]'),p_room:v('[data-seat-room]'),p_seat:v('[data-seat-no]')});box.querySelector('[data-seat-out]').textContent=r6.ok?'✅ حُفظ المقعد ويصل الطالب':fail(r6);}
 else if(e.target.hasAttribute('data-bmi')){var w=parseFloat(v('[data-w]')),h=parseFloat(v('[data-h]'));box.querySelector('[data-bmi-out]').textContent=(w>0&&h>0)?'BMI = '+(w/(h*h)).toFixed(1):'أدخل وزنًا وطولًا صحيحين';}
 else if(e.target.hasAttribute('data-pomo-start')){clearInterval(timer);timer=setInterval(function(){left=Math.max(0,left-1);var mm=String(Math.floor(left/60)).padStart(2,'0'),ss=String(left%60).padStart(2,'0');box.querySelector('[data-pomo]').textContent=mm+':'+ss;if(!left)clearInterval(timer);},1000);}
 else if(e.target.hasAttribute('data-pomo-stop')){clearInterval(timer);left=1500;box.querySelector('[data-pomo]').textContent='25:00';}
 else if(e.target.hasAttribute('data-voice')){var SR=window.SpeechRecognition||window.webkitSpeechRecognition;if(!SR){box.querySelector('[data-voice-out]').textContent='متصفحك لا يدعم البحث الصوتي.';}else{var rec=new SR();rec.lang='ar-SA';rec.onresult=function(ev){box.querySelector('[data-voice-out]').textContent='سمعت: '+ev.results[0][0].transcript;};rec.start();}}
 else if(e.target.hasAttribute('data-cv')){window.print();}
});}
function mount(){if(document.getElementById('tim78-btn'))return;var b=document.createElement('button');b.id='tim78-btn';b.type='button';b.textContent='🌍 نظامي العالمي';b.setAttribute('aria-label','نظامي العالمي');b.style.cssText='position:fixed;bottom:260px;left:14px;z-index:1190;min-height:44px;border-radius:999px;background:#0369a1;color:#fff;font-weight:900;border:0;padding:0 16px';b.addEventListener('click',open78);document.body.appendChild(b);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount);else mount();
window.__tim78={open:open78};})();
