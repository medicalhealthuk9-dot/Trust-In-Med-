/* Bundle139 practical drawer/tables/attendance on phones. */
(function(){'use strict';
function role(){try{var b=window.__tim68Bridge||window.__tim66Bridge;return (b&&b.role&&b.role())||'';}catch(e){return '';}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
var css='@media(max-width:700px){table{display:block;overflow-x:auto;-webkit-overflow-scrolling:touch;max-width:100%}table td:first-child,table th:first-child{position:sticky;inset-inline-start:0;background:#fff;z-index:2;min-width:110px}table td,table th{font-size:13px!important;color:#1e293b!important;padding:8px!important}button,input,select,textarea{min-height:44px}.text-slate-400,.text-slate-500{color:#334155!important;font-size:12px!important}#sidebar nav button{text-align:start}}';
function mount(){if(!document.getElementById('tim139-css')){var s=document.createElement('style');s.id='tim139-css';s.textContent=css;document.head.appendChild(s);}
 var nav=document.querySelector('#sidebar nav');if(nav&&!document.getElementById('tim139-search')){
  var inp=document.createElement('input');inp.id='tim139-search';inp.type='search';
  inp.placeholder=en()?'Search tools…':'ابحث في الأدوات…';inp.setAttribute('aria-label',inp.placeholder);
  inp.style.cssText='width:100%;min-height:44px;border:2px solid #cbd5e1;border-radius:12px;padding:8px 12px;margin:8px 0;font-size:16px;box-sizing:border-box';
  inp.addEventListener('input',function(){var q=inp.value.trim().toLowerCase();
   nav.querySelectorAll('button').forEach(function(b){if(b.id==='tim139-search')return;
    b.style.display=(!q||b.textContent.toLowerCase().indexOf(q)>-1)?'':'none';});});
  nav.insertBefore(inp,nav.firstChild);}
 /* Dangerous TEST cleanup: Super Admin only, never normal drawer. */
 var clean=document.getElementById('tim99-clean');
 if(clean)clean.style.display=(role()==='Super Admin')?'':'none';
 /* Developer/SQL notes hidden from students/doctors. */
 if(role()==='Student'||role()==='Doctor'){
  document.querySelectorAll('#sidebar p,#sidebar small').forEach(function(e){
   if(/SQL|ينتظر تحديث الخادم|شغّل ملف/.test(e.textContent||''))e.style.display='none';});}
}
var tries=0;(function boot(){mount();if(++tries<15)setTimeout(boot,500);})();
document.addEventListener('click',function(){setTimeout(mount,300);},true);
window.__tim139={mount:mount};
})();
