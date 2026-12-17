/* Bundle106 owner UI: NO floating icons on the front.
   Features etc. live inside the top ☰ drawer beside the logo;
   update = small icon beside ✓/متصل; channel = small link beside ✓.
   Root files patched; this guards cached copies of older scripts. */
(function () {
  'use strict';
  function nav() { return document.querySelector('#sidebar nav'); }
  function sweep() {
    var dock = document.getElementById('tim74-dock');
    if (dock) dock.remove();
    var menu = document.getElementById('tim74-menu');
    if (menu) menu.remove();
    /* Bundle107: strip restored by owner, keep it */
    var n = nav();
    ['tim66-bar', 'tim99-clean'].forEach(function (id) {
      var el = document.getElementById(id);
      if (!el || !n) return;
      if (el.parentNode !== n) n.appendChild(el);
      if(el.style.position!=='static')el.style.position='static'; /*130 idempotent*/
      el.style.removeProperty('bottom');
      el.style.removeProperty('inset-inline-end');
      el.style.removeProperty('inset-inline-start');
      el.style.removeProperty('z-index');
    });
    var upd = document.getElementById('tim97-update-btn');
    var actions = document.getElementById('tim80-header-actions');
    var pill = document.getElementById('tim-net-pill');
    if (upd && actions && upd.parentNode !== actions) {
      upd.textContent = '🔄';
      upd.style.cssText = 'width:36px;height:36px;flex:none;display:inline-flex;align-items:center;justify-content:center;background:rgba(255,255,255,.12);color:#fff;border:1px solid rgba(255,255,255,.25);border-radius:10px;font-size:16px;cursor:pointer;padding:0';
      if (pill && pill.parentNode === actions) actions.insertBefore(upd, pill.nextSibling);
      else actions.appendChild(upd);
    }
    document.body.style.removeProperty('padding-bottom');
  }
  sweep();
  try {
    var _t130=0;new MutationObserver(function(){if(_t130)return;_t130=setTimeout(function(){_t130=0;sweep();},600);}).observe(document.body,{childList:true,subtree:true}); /*130 debounce own writes*/
  } catch (e) {}
  /*130 interval removed; observer debounced below*/
  window.__tim106 = { sweep: sweep };
})();
