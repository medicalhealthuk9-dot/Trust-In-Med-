// TRUST IN MED Bundle 68 — SA control centre + student feedback.
// SA controls everything shown to students from the cloud:
// per-feature visibility toggles, maintenance mode, top banner.
// Staff roles are never gated (SA must always be able to fix).
// Until SQL #61 runs, flags default all-on and SA card says so
// honestly — no fake save. New: صندوق الاقتراحات (student -> SA).
(function(){'use strict';
var KEYS=[['announcements','التعاميم'],['schedule','الجدول'],['lectures','المحاضرات والمكتبة'],['quizzes','الاختبارات التفاعلية'],['results','نتيجتي'],['attendance','ملخص الحضور'],['excuses','أعذار الغياب'],['messages','الرسائل والتنسيق']];
var flags={maintenance:false,banner:''};KEYS.forEach(function(k){flags[k[0]]=true;});
try{var c=JSON.parse(localStorage.getItem('tim68_flags')||'null');if(c)flags=Object.assign(flags,c);}catch(e){}
window.__tim68Flags=flags;
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();return (b&&b.role&&b.role())||'';}
function esc(s){return String(s==null?'':s).replace(/[&<>"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[x];});}
function toast(m){try{if(typeof showToast==='function')showToast(m,'info');}catch(e){}}
async function rpc(name,args){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
  var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
  if(!r)return{ok:false}; if(r.ok&&r.data&&typeof r.data==='object')return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind};
  return r;}
function saveCache(){try{localStorage.setItem('tim68_flags',JSON.stringify(flags));}catch(e){}window.__tim68Flags=flags;}
async function loadFlags(){var r=await rpc('tim_bundle68_flags_get68',{});
  if(r.ok&&r.data&&r.data.flags){flags=Object.assign(flags,r.data.flags);saveCache();apply();mountSA();}
  return r;}
var VIEWMAP={announcements:['announcements'],schedule:['all-schedules','master-schedule'],lectures:['library','batch-vault'],messages:['coordination'],results:[],quizzes:[],attendance:['attendance-sheets'],excuses:[]};
function apply(){
  var isStudent=role()==='Student';
  // banner for everyone when SA sets it
  var bn=document.getElementById('tim68-banner');
  if(flags.banner){if(!bn){bn=document.createElement('div');bn.id='tim68-banner';
    bn.style.cssText='position:fixed;top:0;left:0;right:0;z-index:1250;background:#b45309;color:#fff;font-weight:800;font-size:13px;text-align:center;padding:8px 12px';
    document.body.appendChild(bn);}bn.textContent='📣 '+flags.banner;bn.style.display='';}
  else if(bn)bn.style.display='none';
  // maintenance: students see honest notice, staff unaffected
  var mt=document.getElementById('tim68-maint');
  if(isStudent&&flags.maintenance){if(!mt){mt=document.createElement('div');mt.id='tim68-maint';
    mt.style.cssText='position:fixed;inset:0;z-index:1350;background:rgba(15,23,42,.92);color:#fff;display:flex;align-items:center;justify-content:center;padding:20px;text-align:center';
    mt.innerHTML='<div><div style="font-size:40px">🛠️</div><h2 style="font-size:20px;font-weight:900">النظام في صيانة مؤقتة</h2><p style="font-size:14px;line-height:1.9">المشرف العام يجري تحديثًا الآن. جلستك محفوظة — عُد بعد قليل وستجد كل شيء كما هو.</p></div>';
    document.body.appendChild(mt);}mt.style.display='flex';}
  else if(mt)mt.style.display='none';
  if(role()!=='Student')return; // staff never gated
  KEYS.forEach(function(k){(VIEWMAP[k[0]]||[]).forEach(function(v){
    document.querySelectorAll('[data-view="'+v+'"]').forEach(function(el){
      el.style.display=flags[k[0]]===false?'none':'';});});});
  var rb=document.getElementById('sp-my-results-btn');
  if(rb)rb.style.display=flags.results===false?'none':'';
  var qw=document.getElementById('tim-fix12-quiz-wrap');
  if(qw)qw.style.display=flags.quizzes===false?'none':'';
}
function mountSA(){
  if(role()!=='Super Admin')return;
  if(document.getElementById('tim68-sa-btn'))return;
  var btn=document.createElement('button');btn.id='tim68-sa-btn';btn.type='button';
  btn.textContent='🎛️';btn.title='مركز تحكم المشرف العام';btn.setAttribute('aria-label','مركز تحكم المشرف العام');
  btn.style.cssText='position:fixed;bottom:128px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#7c3aed;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openSA);document.body.appendChild(btn);
}
function openSA(){
  var old=document.getElementById('tim68-box');if(old)old.remove();
  var box=document.createElement('div');box.id='tim68-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','مركز تحكم المشرف العام');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  var rows=KEYS.map(function(k){return '<label style="display:flex;justify-content:space-between;align-items:center;padding:8px 0;border-bottom:1px solid #e2e8f0;font-size:14px;font-weight:700">'+k[1]+' <input type="checkbox" data-tim68-key="'+k[0]+'" '+(flags[k[0]]!==false?'checked':'')+' style="width:22px;height:22px"></label>';}).join('');
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:460px;width:100%;max-height:92dvh;overflow:auto;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 4px">🎛️ مركز تحكم المشرف العام</h2>'
   +'<p style="font-size:12px;color:#475569;line-height:1.8">كل ما يظهر للطالب تحت يدك سحابيًا: أوقف أي ميزة فيختفي قسمها من صفحة الطالب فورًا، والطاقم لا يتأثر أبدًا. إن لم يعمل SQL #61 بعد فلن يُحفظ شيء وسأخبرك بصراحة.</p>'
   +rows
   +'<label style="display:flex;justify-content:space-between;align-items:center;padding:10px 0;font-size:14px;font-weight:900;color:#b91c1c">🛠️ وضع الصيانة (يوقف الطلاب فقط) <input type="checkbox" id="tim68-maint-cb" '+(flags.maintenance?'checked':'')+' style="width:22px;height:22px"></label>'
   +'<label style="display:block;font-size:13px;font-weight:800;margin-top:6px">📣 شريط إعلان أعلى التطبيق</label>'
   +'<input id="tim68-banner-in" value="'+esc(flags.banner||'')+'" placeholder="اتركه فارغًا لإخفائه" style="width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:4px">'
   +'<div id="tim68-feedback" style="margin-top:14px;font-size:13px"></div>'
   +'<div style="display:flex;gap:8px;margin-top:16px"><button id="tim68-save" type="button" style="flex:1;min-height:44px;border-radius:12px;background:#5B63F6;color:#fff;font-weight:900;border:0">حفظ في السحابة ✓</button>'
   +'<button id="tim68-close" type="button" style="flex:1;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1">إغلاق</button></div></div>';
  document.body.appendChild(box);
  box.querySelector('#tim68-close').addEventListener('click',function(){box.remove();});
  box.querySelector('#tim68-save').addEventListener('click',async function(){
    var next={maintenance:box.querySelector('#tim68-maint-cb').checked,banner:box.querySelector('#tim68-banner-in').value.trim().slice(0,200)};
    box.querySelectorAll('[data-tim68-key]').forEach(function(cb){next[cb.getAttribute('data-tim68-key')]=cb.checked;});
    var b=bridge();var code=b&&b.actorCode?b.actorCode():'';
    var r=await rpc('tim_bundle68_flags_set68',{p_code:code,p_flags:next});
    if(r.ok){flags=Object.assign(flags,next);saveCache();apply();toast('✅ حُفظ التحكم في السحابة ويصل الطلاب عند فتحهم التطبيق.');box.remove();}
    else toast('⚠️ لم يُحفظ: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #61).':(r.error||'رفض الخادم.')));
  });
  loadFeedback(box);
}
async function loadFeedback(box){
  var el=box.querySelector('#tim68-feedback');if(!el)return;
  var b=bridge();var code=b&&b.actorCode?b.actorCode():'';
  var r=await rpc('tim_bundle68_feedback_list68',{p_code:code});
  if(!r.ok){el.innerHTML='<b>💬 اقتراحات الطلاب:</b> '+(r.kind==='missing'?'تنتظر SQL #61.':'تعذر التحميل.');return;}
  var items=(r.data&&r.data.items)||[];
  el.innerHTML='<b>💬 اقتراحات الطلاب ('+items.length+'):</b>'+(items.length?items.slice(0,20).map(function(i){
    return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:8px;margin-top:6px"><b>'+esc(i.name||i.reg_id)+'</b> — '+esc(i.category)+'<br>'+esc(i.message)+'<br><span style="color:#64748b;font-size:11px">'+esc(String(i.created_at||'').slice(0,16))+' • '+esc(i.status)+'</span></div>';}).join('')
    :'<div style="color:#64748b">لا اقتراحات بعد.</div>');
}
function mountFeedback(){
  if(role()!=='Student'||flags.feedback===false)return;
  if(document.getElementById('tim68-fb-btn'))return;
  var btn=document.createElement('button');btn.id='tim68-fb-btn';btn.type='button';
  btn.textContent='💬';btn.title='صندوق الاقتراحات';btn.setAttribute('aria-label','صندوق الاقتراحات');
  btn.style.cssText='position:fixed;bottom:128px;inset-inline-start:12px;width:44px;height:44px;border-radius:9999px;z-index:1100;background:#0ea5a4;color:#fff;font-size:18px;box-shadow:0 4px 14px rgba(0,0,0,.25)';
  btn.addEventListener('click',openFeedback);document.body.appendChild(btn);
}
function openFeedback(){
  var old=document.getElementById('tim68-fb-box');if(old)old.remove();
  var box=document.createElement('div');box.id='tim68-fb-box';box.setAttribute('role','dialog');box.setAttribute('aria-label','صندوق الاقتراحات');
  box.style.cssText='position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:14px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:440px;width:100%;padding:20px;text-align:right">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0 0 4px">💬 صندوق الاقتراحات</h2>'
   +'<p style="font-size:12px;color:#475569;line-height:1.8">صوتك يصل المشرف العام مباشرة في السحابة. اكتب ما ينقصك أو ما واجهته.</p>'
   +'<select id="tim68-fb-cat" style="width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px"><option>اقتراح ميزة</option><option>مشكلة واجهتني</option><option>طلب محاضرة/ملزمة</option><option>أخرى</option></select>'
   +'<textarea id="tim68-fb-msg" rows="4" maxlength="600" placeholder="اكتب هنا…" style="width:100%;padding:10px;border:1px solid #cbd5e1;border-radius:12px;margin-top:8px"></textarea>'
   +'<div style="display:flex;gap:8px;margin-top:12px"><button id="tim68-fb-send" type="button" style="flex:1;min-height:44px;border-radius:12px;background:#0ea5a4;color:#fff;font-weight:900;border:0">إرسال ✓</button>'
   +'<button id="tim68-fb-close" type="button" style="flex:1;min-height:44px;border-radius:12px;background:#fff;font-weight:900;border:2px solid #cbd5e1">إغلاق</button></div></div>';
  document.body.appendChild(box);
  box.querySelector('#tim68-fb-close').addEventListener('click',function(){box.remove();});
  box.querySelector('#tim68-fb-send').addEventListener('click',async function(){
    var msg=box.querySelector('#tim68-fb-msg').value.trim();
    if(msg.length<3){toast('اكتب رسالة أوضح أولاً.');return;}
    var b=bridge();
    var r=await rpc('tim_bundle68_feedback_submit68',{p_reg_id:b&&b.reg?b.reg():'',p_code:b&&b.code?b.code():'',p_category:box.querySelector('#tim68-fb-cat').value,p_message:msg});
    if(r.ok){toast('✅ وصل اقتراحك للمشرف العام في السحابة. شكرًا لك.');box.remove();}
    else toast('⚠️ لم يصل: '+(r.kind==='missing'?'ينتظر تحديث الخادم (SQL #61).':(r.error==='auth_required'?'سجّل دخولك كطالب مربوط برقم القيد أولاً.':'رفض الخادم.')));
  });
}
var timer=null;
function queue(){clearTimeout(timer);timer=setTimeout(function(){apply();mountSA();mountFeedback();},300);}
function init(){apply();mountSA();mountFeedback();loadFlags();
  new MutationObserver(queue).observe(document.body,{childList:true,subtree:true});
  setInterval(loadFlags,120000);}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
window.__tim68={flags:function(){return flags;},apply:apply,load:loadFlags,openSA:openSA};
})();
