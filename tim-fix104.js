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
    try { if (localStorage.getItem('tim111_lang') === 'en' ||
      document.documentElement.lang === 'en') return; } catch (e) {}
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
    '#sidebar nav{padding-bottom:24px!important}'; /* Bundle106: no floating stack */
  document.head.appendChild(s);
  fixHeadings();
  try {
    new MutationObserver(fixHeadings).observe(document.body,
      { childList: true, subtree: true, characterData: true });
  } catch (e) {}
  window.__tim104 = { headings: HEADINGS, fixHeadings: fixHeadings };
})();
