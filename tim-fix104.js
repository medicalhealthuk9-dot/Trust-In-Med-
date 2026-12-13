/* Bundle104: sidebar headings Arabic, floating stack opposite sidebar.
   Sidebar sits at inline-start (right in RTL); every floating control
   moves to inline-end so none covers sidebar items, the channel link,
   or the footer. Root files patched too; this guards cached copies. */
(function () {
  'use strict';
  var HEADINGS = {
    'SCHEDULES': 'التنظيم والجداول', 'Schedules': 'التنظيم والجداول',
    'RESOURCES & ADMIN': 'الموارد والإدارة', 'Resources & Admin': 'الموارد والإدارة',
    'EXPORT & SYSTEM': 'التصدير والنظام', 'Export & System': 'التصدير والنظام'
  };
  function fixHeadings() {
    var nav = document.querySelector('#sidebar nav');
    if (!nav) return;
    nav.querySelectorAll('div').forEach(function (el) {
      if (el.children.length) return;
      var t = (el.textContent || '').trim();
      if (HEADINGS[t]) el.textContent = HEADINGS[t];
    });
  }
  var s = document.createElement('style');
  s.id = 'tim104-safe';
  s.textContent =
    '#tim74-dock{inset-inline-end:18px!important;inset-inline-start:auto!important;bottom:76px!important}' +
    '#tim74-menu{inset-inline-end:18px!important;inset-inline-start:auto!important;bottom:142px!important;max-height:calc(100dvh - 160px)!important}' +
    '#tim97-update-btn{inset-inline-end:12px!important;inset-inline-start:auto!important;bottom:140px!important}' +
    '#tim99-clean{inset-inline-end:12px!important;inset-inline-start:auto!important;bottom:calc(env(safe-area-inset-bottom,0px) + 204px)!important}' +
    '#tim66-bar{inset-inline-end:10px!important;inset-inline-start:auto!important;bottom:10px!important}' +
    '#sidebar nav{padding-bottom:150px!important}';
  document.head.appendChild(s);
  fixHeadings();
  try {
    new MutationObserver(fixHeadings).observe(document.body,
      { childList: true, subtree: true, characterData: true });
  } catch (e) {}
  window.__tim104 = { headings: HEADINGS, fixHeadings: fixHeadings };
})();
