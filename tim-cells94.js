// Bundle94 first-10 cells: E8 role switch x5 (in-switch Rep Google proof)
(function(){'use strict';
function inject(){
 var modal=document.getElementById('tim-role-switch-rep');
 if(!modal||document.getElementById('tim94-rep-google'))return;
 var b=document.createElement('button');b.id='tim94-rep-google';b.type='button';
 b.textContent='🤝 دخول المندوب بـ Google الآن (داخل التبديل)';
 b.style.cssText='display:block;width:100%;margin-top:8px;background:#059669;color:#fff;border:0;border-radius:12px;padding:12px;font-weight:900;font-family:inherit;cursor:pointer';
 b.onclick=async function(){
   try{
     var cfg=window.__timGoogleCfg||{};
     var url=cfg.supabaseUrl||'https://jezkxfmrwfebevwrfnal.supabase.co';
     var key=cfg.anonKey||'';
     if(window.supabase&&key){var c=window.supabase.createClient(url,key);
       await c.auth.signInWithOAuth({provider:'google',options:{redirectTo:location.href.split('#')[0],queryParams:{prompt:'select_account'}}});return;}
   }catch(e){}
   var g=document.getElementById('tim-google-signin-btn');
   if(g){g.click();return;}
   b.textContent='افتح دخول Google من شاشة الدخول ثم عد — لا رمز للمندوب';
 };
 modal.parentNode.insertBefore(b,modal.nextSibling);
}
new MutationObserver(inject).observe(document.documentElement,{childList:true,subtree:true});
document.addEventListener('DOMContentLoaded',inject);
window.__timCells94={inject:inject};
})();
