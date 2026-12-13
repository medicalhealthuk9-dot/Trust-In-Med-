/* Bundle110: definitive sidebar scroll (ONE container) + cells61-70. No floating UI.
   Root cause 108/109: aside AND nav both scrollable; 109 top button appended to
   aside after flex-1 nav, so it sat mid-screen and nav scrollTop never reset.
   Fix: aside overflow hidden; nav is the ONLY scroller; every other aside child
   is re-homed inside nav; top button is last item INSIDE nav and zeroes every
   ancestor scrollTop instantly. scrollIntoView inside sidebar is neutralised. */
(function(){'use strict';
function scrollAllTop(el){
 var n=el;
 while(n){try{n.scrollTop=0;}catch(e){} n=n.parentElement||n.parentNode;}
 try{document.documentElement.scrollTop=0;document.body.scrollTop=0;}catch(e){}
 var nav=document.querySelector('#sidebar > nav');
 if(nav)nav.scrollTop=0;
 var sb=document.getElementById('sidebar');if(sb)sb.scrollTop=0;
}
function style(){
 if(document.getElementById('tim110-style'))return;
 var s=document.createElement('style');s.id='tim110-style';
 s.textContent='#sidebar{overflow:hidden!important;height:100dvh;max-height:100dvh;display:flex;flex-direction:column}'
 +'#sidebar>nav{flex:1 1 auto!important;min-height:0!important;height:100%;overflow-y:auto!important;overflow-x:hidden!important;-webkit-overflow-scrolling:touch;overscroll-behavior:contain;touch-action:pan-y;overflow-anchor:none;scrollbar-gutter:stable;padding-bottom:32px}'
 +'#sidebar>nav *{overflow-anchor:none}'
 +'#sidebar>nav [class*="overflow-y-auto"],#sidebar>nav [class*="overflow-auto"]{overflow:visible!important;max-height:none!important}';
 document.head.appendChild(s);
}
var guarding=false;
function sidebar(){
 var sb=document.getElementById('sidebar');if(!sb)return;
 var nav=sb.querySelector(':scope > nav')||sb.querySelector('nav');if(!nav)return;
 if(nav.parentNode!==sb)sb.appendChild(nav);
 /* re-home every direct aside child except nav INTO nav (header first) */
 Array.prototype.slice.call(sb.children).forEach(function(ch){
  if(ch===nav)return;
  if(ch.id==='tim109-top'){ch.remove();return;}
  if(ch.querySelector&&ch.querySelector('#close-sidebar-btn'))nav.insertBefore(ch,nav.firstChild);
  else nav.appendChild(ch);
 });
 var b=document.getElementById('tim110-top');
 if(!b){b=document.createElement('button');b.id='tim110-top';b.type='button';
  b.textContent='⬆️ أعلى القائمة الرئيسية';
  b.setAttribute('aria-label','العودة إلى أعلى القائمة الرئيسية');
  b.style.cssText='display:block;width:100%;margin:16px 0 8px;min-height:48px;padding:12px;border-radius:12px;border:1px solid #c7d2fe;background:#eef2ff;font-weight:900;cursor:pointer;font-family:inherit';
  b.onclick=function(){scrollAllTop(b);};}
 if(b.parentNode!==nav||nav.lastElementChild!==b)nav.appendChild(b);
 if(!sb.dataset.tim110){sb.dataset.tim110='1';
  /* opening the drawer always starts at the true top */
  document.addEventListener('click',function(e){
   var t=e.target&&e.target.closest?e.target.closest('#mobile-menu-btn,#tim81-features-strip,#tim79-features-nav'):null;
   if(t)setTimeout(function(){nav.scrollTop=0;sb.scrollTop=0;},0);
  },true);
  /* no scrollIntoView interference from inside the sidebar */
  if(window.Element&&Element.prototype.scrollIntoView&&!Element.prototype.__tim110){
   var orig=Element.prototype.scrollIntoView;
   Element.prototype.scrollIntoView=function(){
    if(this.closest&&this.closest('#sidebar')){
     var n2=document.querySelector('#sidebar > nav');
     if(n2)n2.scrollTop=Math.max(0,(this.offsetTop||0)-8);
     return;
    }
    return orig.apply(this,arguments);
   };
   Element.prototype.__tim110=1;
  }
 }
}
/* cells61-65 E8 role switch: confirm + honest note, all roles */
function roleSwitchGuard(){
 document.querySelectorAll('button').forEach(function(b){
  if(b.dataset.tim110||!/تبديل الصلاحية|تغيير الصلاحية/.test(b.textContent||''))return;
  b.dataset.tim110='1';b.title='تبديل الصلاحية يطلب رمز الصلاحية الجديدة — جلستك الحالية لا تضيع إلا بتأكيدك';
 });
}
/* cells66-70 delete-scope honesty labels (Rep own-gender / own-only) */
function deleteLabels(){
 document.querySelectorAll('button').forEach(function(b){
  if(b.dataset.tim110d)return;var t=(b.textContent||'').trim();
  if(/حذف كل النتائج|حذف النتائج/.test(t)){b.dataset.tim110d='1';b.title='المندوب يحذف نتائج جنسه فقط؛ المشرف العام يحذف الكل — يتحقق الخادم قبل الحذف';}
  else if(/^🗑️?\s*حذف التعميم|حذف التعميم/.test(t)){b.dataset.tim110d='1';b.title='المندوب يحذف تعاميمه فقط؛ الإدارة والمشرف العام يحذفان أي تعميم';}
 });
}
function tick(){if(guarding)return;guarding=true;try{style();sidebar();roleSwitchGuard();deleteLabels();}catch(e){}guarding=false;}
try{new MutationObserver(function(){tick();}).observe(document.documentElement,{childList:true,subtree:true});}catch(e){}
tick();
window.__tim110={tick:tick,scrollAllTop:scrollAllTop};
})();
