/* Bundle109: sidebar scroll-up fix + cells51-60. No floating UI. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
/* Sidebar: whole aside is ONE scroll container (nav no nested scroll),
   no scroll-anchoring jumps from dynamic appends, top button in drawer. */
function sidebar(){
 var sb=document.getElementById('sidebar');if(!sb||sb.dataset.tim109)return;sb.dataset.tim109='1';
 var nav=sb.querySelector('nav');
 var b=document.createElement('button');b.id='tim109-top';b.type='button';
 b.textContent='⬆️ أعلى القائمة الرئيسية';
 b.style.cssText='display:block;width:calc(100% - 24px);margin:12px;min-height:44px;padding:10px;border-radius:12px;border:1px solid #c7d2fe;background:#eef2ff;font-weight:900;cursor:pointer;font-family:inherit';
 b.onclick=function(){sb.scrollTo({top:0,behavior:'smooth'});if(nav)nav.scrollTop=0;};
 sb.appendChild(b);
}
function style(){
 if(document.getElementById('tim109-style'))return;
 var s=document.createElement('style');s.id='tim109-style';
 s.textContent='#sidebar{overflow-y:auto!important;overflow-x:hidden;-webkit-overflow-scrolling:touch;overscroll-behavior:contain;touch-action:pan-y;overflow-anchor:none;scrollbar-gutter:stable}'
 +'#sidebar nav{overflow:visible!important;flex:none!important;min-height:auto!important;overflow-anchor:none}'
 +'#sidebar *{overflow-anchor:none}';
 document.head.appendChild(s);
}
/* 51-54 E2 shared-code entry: honest weak-code hint, never reveals code */
function codeHints(){
 document.querySelectorAll('input[type="password"]').forEach(function(inp){
  if(inp.dataset.tim109)return;inp.dataset.tim109='1';
  var hint=document.createElement('div');hint.className='tim109-hint';
  hint.style.cssText='font-size:11px;color:#b45309;font-weight:700;margin-top:4px;text-align:start';
  inp.parentNode.insertBefore(hint,inp.nextSibling);
  inp.addEventListener('input',function(){
   var v=inp.value||'';
   hint.textContent=!v?'':(v.length<8?'⚠️ رمز قصير — الرموز القوية 8 خانات فأكثر (لا تشارك رمزك مع أحد)':'✓ طول الرمز مناسب — لا تشاركه مع أحد');
  });
 });
}
/* 55 E5 return gate wording consistent */
function gateWording(){
 var g=document.getElementById('tim74-gate');
 if(g&&!g.dataset.tim109){g.dataset.tim109='1';
  var h=g.querySelector('h2');if(h)h.textContent='مرحبا بعودتك 👋';}
}
/* 56-58 R1 results preview: duplicate reg / score range warnings on tables */
function resultsCheck(){
 document.querySelectorAll('table').forEach(function(t){
  if(t.dataset.tim109r||t.rows.length<2)return;
  var txt=t.textContent||'';
  if(!/2712\d{4}/.test(txt))return;
  t.dataset.tim109r='1';
  var seen={},dup=0,bad=0;
  Array.prototype.forEach.call(t.rows,function(tr){
   var cells=Array.prototype.map.call(tr.cells,function(c){return c.textContent.trim();});
   cells.forEach(function(c){
    if(/^2712\d{4}$/.test(c)){if(seen[c])dup++;seen[c]=1;}
    var n=Number(c);if(c!==''&&isFinite(n)&&n>100&&!/^2712/.test(c))bad++;
   });
  });
  var note=document.createElement('div');
  note.style.cssText='margin:6px 0;padding:8px;border-radius:10px;font-weight:800;font-size:12px;background:'+((dup||bad)?'#fef3c7':'#dcfce7');
  note.textContent=(dup||bad)
   ?'⚠️ فحص المعاينة: '+(dup?dup+' رقم قيد مكرر ':'')+(bad?bad+' درجة فوق 100 ':'')+'— راجع قبل الحفظ'
   :'✓ فحص المعاينة: لا تكرار في أرقام القيد ولا درجات فوق 100';
  t.parentNode.insertBefore(note,t);
 });
}
/* 59 what's-new student: honest refresh; 60 tenant label SA in drawer */
function drawerExtras(){
 var host=document.getElementById('tim106-features')||document.querySelector('#sidebar nav');
 if(!host)return;
 if(role()==='Student'&&!document.getElementById('tim109-whatsnew')){
  var b=document.createElement('button');b.id='tim109-whatsnew';b.type='button';
  b.textContent='🆕 آخر المستجدات — تحديث الآن';
  b.style.cssText='display:block;width:100%;min-height:44px;margin:8px 0;padding:10px;border-radius:12px;border:1px solid #c7d2fe;background:#eef2ff;font-weight:900;cursor:pointer;font-family:inherit';
  b.onclick=function(){location.reload();};host.appendChild(b);
 }
 if(role()==='Super Admin'&&!document.getElementById('tim109-tenant')){
  var d=document.createElement('div');d.id='tim109-tenant';
  d.style.cssText='margin:8px 0;padding:10px;border-radius:12px;background:#f8fafc;border:1px solid #e5e7eb;font-size:12px;font-weight:700';
  d.textContent='🏛️ عزل الدفعات: المحتوى بلا دفعة = الدفعة 11؛ فحص السحابة في SQL #89 قبل أي دفعة ثانية.';
  host.appendChild(d);
 }
}
function tick(){style();sidebar();codeHints();gateWording();resultsCheck();drawerExtras();}
try{new MutationObserver(tick).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
tick();
window.__timCells109={tick:tick};
})();
