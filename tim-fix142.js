/* Bundle142 rep/doctor follow-up: announcement readers, attendance,
   struggling students. Real RPC rows only; no data = said plainly. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){try{return bridge().role()||'';}catch(e){return '';}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
function L(a,e){return en()?e:a;}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
function struggling142(rows){return (rows||[]).filter(function(x){
 var p=parseFloat(x.percent!=null?x.percent:x.attendance_percent);
 return (!isNaN(p)&&p<75)||x.below75===true;});}
window.tim142Struggling=struggling142;
async function rpc(name,args){var b=bridge();if(!b)return null;
 var r=await b.rpc(name,args||{},15000).catch(function(){return null;});
 return r&&r.ok?r.data:null;}
async function open142(){var old=document.getElementById('tim142-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim142-box';box.setAttribute('role','dialog');
 box.style.cssText='position:fixed;inset:0;z-index:1470;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:12px';
 box.innerHTML='<div dir="'+(en()?'ltr':'rtl')+'" style="background:#fff;color:#0f172a;border-radius:20px;max-width:640px;width:100%;max-height:94dvh;overflow:auto;padding:18px">'
 +'<div style="display:flex;justify-content:space-between;align-items:center"><h2 style="margin:0;font-weight:900">📈 '+L('لوحة المتابعة','Follow-up board')+'</h2>'
 +'<button id="tim142-close" type="button" style="min-width:44px;min-height:44px;border-radius:12px;border:2px solid #cbd5e1;background:#fff;font-weight:900">✕ '+L('إغلاق','Close')+'</button></div>'
 +'<div id="tim142-body" style="margin-top:12px">'+L('جارٍ تحميل المتابعة من السحابة…','Loading follow-up from cloud…')+'</div></div>';
 document.body.appendChild(box);box.querySelector('#tim142-close').onclick=function(){box.remove();};
 box.addEventListener('click',function(e){if(e.target===box)box.remove();});
 var b=bridge(),code=(b&&b.actorCode&&b.actorCode())||(b&&b.code?b.code():'');
 var all=await Promise.all([rpc('tim_b5_ann_receipts',{p_code:code}),
   rpc('tim_bundle90_overview90',{p_code:code,p_query:''})]);
 var body=box.querySelector('#tim142-body');if(!body)return;
 var receipts=(all[0]&&(all[0].receipts||all[0].items||all[0].announcements))||[];
 var ov=all[1]||{};var below=ov.below75||ov.below_75||struggling142(ov.students||[]);
 var absent=ov.top_absentees||[];
 function list(arr,fn,empty){return arr&&arr.length?arr.slice(0,40).map(fn).join(''):'<p>'+empty+'</p>';}
 body.innerHTML='<h3 style="font-weight:900">👁️ '+L('قرّاء الإعلانات','Announcement readers')+'</h3>'
  +list(receipts,function(x){return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px"><b>'+esc(x.title||'')+'</b><br>'
    +L('قرأ: ','Read: ')+esc(x.read_count!=null?x.read_count:(x.readers?x.readers.length:''))+' / '+esc(x.eligible!=null?x.eligible:'')
    +(x.readers&&x.readers.length?'<br>'+esc(x.readers.map(function(r){return r.name||r;}).join('، ')):'')+'</div>';},
    L('لا بيانات قراءة بعد — لا أرقام وهمية.','No read data yet — no invented numbers.'))
  +'<h3 style="font-weight:900;margin-top:16px">⚠️ '+L('متعثرون: حضور أقل من 75٪','Struggling: attendance below 75%')+' ('+below.length+')</h3>'
  +list(below,function(x){return '<div style="border:1px solid #fecdd3;border-radius:12px;padding:10px;margin-top:6px"><b>'+esc(x.name||'')+'</b> · '+esc(x.reg_id||'')+' · '+esc(x.percent!=null?x.percent+'٪':'')+'</div>';},
    L('لا طالب تحت 75٪ في البيانات الحالية، أو لا بيانات حضور بعد.','No student below 75% in current data, or no attendance data yet.'))
  +'<h3 style="font-weight:900;margin-top:16px">📋 '+L('الأكثر غيابًا','Most absent')+'</h3>'
  +list(absent,function(x){return '<div style="border:1px solid #e2e8f0;border-radius:12px;padding:10px;margin-top:6px"><b>'+esc(x.name||'')+'</b> · '+esc(x.absent!=null?x.absent:(x.absences||''))+'</div>';},
    L('لا بيانات غياب بعد.','No absence data yet.'));}
function mount(){var strip=document.getElementById('tim132-quick');
 if(!strip||document.getElementById('tim142-btn'))return;
 if(['Representative','Admin','Super Admin','Doctor'].indexOf(role())<0)return;
 var b=document.createElement('button');b.id='tim142-btn';b.type='button';
 b.textContent='📈 '+L('المتابعة','Follow-up');
 b.style.cssText='flex:1 0 auto;min-width:70px;min-height:52px;border-radius:14px;border:2px solid #7c3aed;background:#f5f3ff;font-weight:900;cursor:pointer';
 b.onclick=open142;strip.appendChild(b);}
var tries=0;(function boot(){mount();if(++tries<20)setTimeout(boot,500);})();
document.addEventListener('click',function(){setTimeout(mount,400);},true);
window.__tim142={open:open142};
})();
