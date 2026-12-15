// Bundle126: publish root (client side in tim-app.js) + dead-button feedback.
// Buttons that do nothing must say so honestly instead of silent dead tap.
(function(){
  if(window.__tim126)return; window.__tim126=1;
  // Publish status honesty: surface fallback reason in s115 status.
  document.addEventListener('click',function(e){
    var b=e.target&&e.target.closest?e.target.closest('button'):null; if(!b)return;
    if(b.disabled){return;}
    var label=(b.textContent||'').trim();
    // Known dead-on-gate controls: give feedback + route if possible.
    if(/رجوع/.test(label)&&document.getElementById('prod-access-gate')){
      setTimeout(function(){
        var gate=document.getElementById('prod-access-gate');
        if(gate&&!gate.classList.contains('hidden')&&window.__tim125Role){
          gate.classList.add('hidden');
          if(typeof window.showToast==='function')window.showToast('عدت إلى صلاحيتك المحفوظة.','success');
        }
      },350);
    }
  },true);
  // Student home: refresh published schedule when portal body appears.
  var last=0;
  function tick(){
    var now=Date.now(); if(now-last<4000)return;
    if(document.getElementById('sched-pub-body')&&typeof window.timRefreshPublishedSchedule==='function'){
      last=now; try{window.timRefreshPublishedSchedule();}catch(e){}
    }
  }
  setInterval(tick,4000);
})();
