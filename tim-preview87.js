/* Bundle87: safe student preview for SA/Rep. Synthetic TEST data only.
   No network, no cloud writes, no real student identity, no auth bypass. */
(function(){'use strict';
function role(){var b=window.__tim68Bridge||window.__tim66Bridge;try{return b&&b.role?b.role():'';}catch(e){return '';}}
function allowed(){var r=role();return r==='Super Admin'||r==='Representative';}
var DATA={name:'طالب تجريبي',reg:'TEST-000',group:'نظري B · عملي 17 (تجريبي)',
 results:[['TEST-87','الكيمياء الحيوية',91],['TEST-87','علم الأمراض',88]],
 lecture:'محاضرة تجريبية — مقدمة علم الأمراض',schedule:'الأحد 08:00 — محاضرة تجريبية',
 announcement:'تعميم تجريبي: هذا مثال لما يراه الطالب فقط.',
 flash:['ما وظيفة الميتوكوندريا؟','إنتاج الطاقة ATP'],
 office:['الأحد 12:00 — دكتور تجريبي','الاثنين 13:00 — دكتور تجريبي']};
function ensureBtn(){
 var btn=document.getElementById('tim87-preview-btn');
 if(!btn){
  btn=document.createElement('button');btn.id='tim87-preview-btn';btn.type='button';
  btn.textContent='🧪 معاينة كطالب تجريبي';
  btn.setAttribute('aria-label','معاينة كطالب تجريبي ببيانات اختبار فقط');
  btn.style.cssText='display:none;margin:8px auto;min-height:48px;padding:10px 18px;border-radius:999px;border:2px dashed #7c3aed;background:#f5f3ff;color:#5b21b6;font-weight:900;font-family:inherit;cursor:pointer';
  btn.onclick=openPreview;
  var strip=document.getElementById('tim81-features-strip');
  if(strip&&strip.parentElement)strip.parentElement.insertBefore(btn,strip.nextSibling);
  else document.body.appendChild(btn);
 }
 var _d=allowed()?'block':'none';if(btn.style.display!==_d)btn.style.display=_d;if(btn.hidden===allowed())btn.hidden=!allowed(); /*130 idempotent*/
}
function openPreview(){
 if(!allowed()){var d=document.createElement('div');d.id='tim88-toast';d.textContent='🔒 معاينة الطالب التجريبي للمشرف العام والمندوب فقط.';d.style.cssText='position:fixed;bottom:150px;inset-inline:14px;z-index:1600;background:#0f172a;color:#fff;border-radius:16px;padding:14px;font-weight:900;text-align:center';document.body.appendChild(d);setTimeout(function(){d.remove();},6000);return;}
 var old=document.getElementById('tim87-preview');if(old)old.remove();
 var box=document.createElement('div');box.id='tim87-preview';box.setAttribute('role','dialog');
 box.setAttribute('aria-label','معاينة كطالب تجريبي');
 box.style.cssText='position:fixed;inset:0;z-index:1470;background:rgba(15,23,42,.65);display:flex;align-items:flex-start;justify-content:center;padding:12px;overflow:auto';
 var rows=DATA.results.map(function(r){return '<tr><td>'+r[0]+'</td><td>'+r[1]+'</td><td><b>'+r[2]+'</b></td></tr>';}).join('');
 box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:560px;width:100%;padding:18px;font-family:inherit;margin:auto">'
 +'<div style="background:#fef3c7;border:2px dashed #d97706;border-radius:12px;padding:10px;font-weight:900">🧪 وضع معاينة — بيانات تجريبية TEST فقط، ليست بيانات طالب حقيقي، ولا تُحفظ في السحابة.</div>'
 +'<h2 style="margin:12px 0 4px">👨‍🎓 '+DATA.name+'</h2><p style="color:#475569;margin:0">رقم القيد: '+DATA.reg+' · '+DATA.group+'</p>'
 +'<h3>📢 تعاميمي</h3><p>'+DATA.announcement+'</p>'
 +'<h3>🗓️ جدولي ومحاضراتي</h3><p>'+DATA.schedule+'<br>📚 '+DATA.lecture+'</p>'
 +'<h3>📊 نتيجتي</h3><table style="width:100%;border-collapse:collapse" border="1" cellpadding="8"><tr><th>الاختبار</th><th>المادة</th><th>الدرجة</th></tr>'+rows+'</table>'
 +'<button id="tim87-print" type="button" style="width:100%;min-height:48px;margin-top:10px;border:0;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900">🖨️ طباعة نتيجتي / حفظ PDF</button>'
 +'<h3>🃏 بطاقاتي</h3><button id="tim87-flash" type="button" style="width:100%;min-height:56px;border-radius:12px;border:2px solid #c4b5fd;background:#f5f3ff;font-weight:900">بطاقة: '+DATA.flash[0]+' (اضغط للإجابة)</button>'
 +'<h3>🕐 ساعة مكتبية</h3><div id="tim87-office">'+DATA.office.map(function(s,i){return '<button type="button" data-slot="'+i+'" style="display:block;width:100%;min-height:48px;margin:6px 0;border-radius:12px;border:2px solid #bae6fd;background:#f0f9ff;font-weight:900">احجز: '+s+'</button>';}).join('')+'</div><p id="tim87-office-msg" aria-live="polite"></p>'
 +'<h3>🔥 تقدمي</h3><p>سلسلة مذاكرة تجريبية: 3 أيام · هدف الأسبوع: مراجعة محاضرتين</p>'
 +'<button id="tim87-close" type="button" style="width:100%;min-height:48px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1">إغلاق المعاينة والعودة لصلاحيتي</button></div>';
 document.body.appendChild(box);
 box.querySelector('#tim87-close').onclick=function(){box.remove();};
 var flipped=false;
 box.querySelector('#tim87-flash').onclick=function(){flipped=!flipped;this.textContent=flipped?'الإجابة: '+DATA.flash[1]:'بطاقة: '+DATA.flash[0]+' (اضغط للإجابة)';};
 box.querySelectorAll('[data-slot]').forEach(function(b){b.onclick=function(){
   box.querySelector('#tim87-office-msg').textContent='✅ تم حجز تجريبي محلي: '+DATA.office[+b.dataset.slot]+' — لم يُرسل للسحابة.';
 };});
 box.querySelector('#tim87-print').onclick=function(){
   var w=window.open('','_blank');
   var doc='<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>نتيجة طالب تجريبي TEST</title></head><body style="font-family:sans-serif">'
    +'<h1>🧪 نتيجة طالب تجريبي — TEST فقط</h1><p>'+DATA.name+' · '+DATA.reg+'</p><table border="1" cellpadding="8" style="border-collapse:collapse"><tr><th>الاختبار</th><th>المادة</th><th>الدرجة</th></tr>'+rows+'</table></body></html>';
   if(w){w.document.write(doc);w.document.close();w.focus();setTimeout(function(){w.print();},300);}
   else{var a=document.createElement('a');a.href=URL.createObjectURL(new Blob([doc],{type:'text/html'}));a.download='TEST-student-result.html';a.click();}
 };
}
setTimeout(ensureBtn,600); /*130 interval removed; observer below remains*/
try{new MutationObserver(ensureBtn).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
window.__tim87={openPreview:openPreview,allowed:allowed,data:DATA};
})();
