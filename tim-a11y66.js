// TRUST IN MED Bundle 66 — accessibility & expansion.
// WCAG pass over the live DOM (the app re-renders constantly, so a
// MutationObserver re-applies): skip link, landmarks, aria-live
// toasts, labels for unlabelled inputs, icon-only button names,
// 44px targets (CSS), high-contrast mode, optional English for
// KEY CHROME ONLY (exact-match dictionary; student/lecture data
// is never translated), and a per-role onboarding tour.
// Prefs: device-local always; students also sync to cloud via
// SQL #59 tim_bundle66_a11y_prefs66 (own proof server-side).
// Honest limits: full WCAG audit needs assistive-tech testing on
// a real device; English covers menus/headings, not all content.
(function () {
  'use strict';
  var KEY = 'tim66_prefs_v1';
  var prefs = { contrast: false, lang: 'ar', tourDone: {} };
  try { var s = JSON.parse(localStorage.getItem(KEY) || '{}');
    if (s && typeof s === 'object') prefs = Object.assign(prefs, s); } catch (e) {}

  function tim66TourSteps(role) {
    var common = [
      { title: 'أهلاً بك في Trust in Med', body: 'هذا نظام الدفعة 11 الكامل: جدولك ومحاضراتك وحضورك ونتائجك في مكان واحد. جلستك محفوظة — لن يُطلب رمزك كل مرة.' },
      { title: 'القائمة الرئيسية', body: 'من القائمة الجانبية تصل لكل قسم. الزر الذي تراه فقط هو ما تسمح به صلاحيتك — لا أزرار ميتة.' }];
    var byRole = {
      'Student': [
        { title: 'صفحتك الشخصية', body: 'جدول مجموعتك أنت فقط، ومحاضرات مجموعتك، وملخص حضورك لكل مادة مع تنبيه قبل كسر ٧٥٪.' },
        { title: 'نتيجتك واختباراتك', body: 'نتيجتك تظهر لك وحدك ويمكنك طباعتها PDF. الاختبارات التفاعلية تفتح لحسابك المسجل فقط ونتيجتك محفوظة.' },
        { title: 'عذر الغياب', body: 'إذا غبت لسبب، قدّم عذراً من صفحتك وسيصلك قرار الاعتماد أو الرفض مع ملاحظة.' }],
      'Doctor': [
        { title: 'مادتك ومجموعاتك', body: 'ترى مادتك والمجموعات المسندة إليك فقط — نظري A/B أو عملي مجموعاتك.' },
        { title: 'رفع المحاضرة', body: 'ارفع PDF المحاضرة واختر المجموعات المستلمة؛ تصل كل مجموعة محاضرتها فقط.' },
        { title: 'كشف الحضور السريع', body: 'زر ⚡ يجعل الكل حاضراً بتاريخ اليوم ثم علّم الغائبين فقط، واحفظ — يُقفل الكشف بعد الرفع.' }],
      'Representative': [
        { title: 'نطاقك', body: 'أنت مندوب جنسك فقط: الأولاد نظري B وعملي ١٠–١٩، البنات نظري A وعملي ١–٩. لا ترى خارج نطاقك.' },
        { title: 'الحضور والتفاصيل', body: 'افتح كشف الحضور، اضغط «التفاصيل» بجانب أي طالب لترى حضوره لكل مادة وتعدّله — يصل الطالب فوراً.' },
        { title: 'التعاميم والأعذار', body: 'انشر تعميماً لنطاقك أو جدوله لوقت لاحق، وراجع أعذار الغياب واعتمدها أو ارفضها.' }],
      'Admin': [
        { title: 'إدارة الدفعة', body: 'الجداول والمحاضرات والحضور والنتائج لكل الدفعة، مع تقارير الجامعة الرسمية.' },
        { title: 'الحسابات', body: 'ترقّي الطالب لمندوب وتدير حسابات Google ضمن حدودك — السوبر أدمن وحده فوقك.' },
        { title: 'تقرير العمادة', body: 'من النتائج والاختبارات يخرج تقرير أضعف المواد والأسئلة وما يحتاجه الطلاب للتقوية.' }],
      'Super Admin': [
        { title: 'السيطرة الكاملة', body: 'كل الصلاحيات والإعدادات لك وحدك، وكل إجراء حساس مسجل في سجل التدقيق.' },
        { title: 'الأمان أولاً', body: 'دوّر الرموز الأربعة الضعيفة من معالج التدوير — أكبر خطر باقٍ على النظام.' },
        { title: 'صحة النظام', body: 'لوحة الصحة ومراقبة الأخطاء والنسخ المجدول وتمرين الاستعادة في الإعدادات.' }]
    };
    return common.concat(byRole[role] || byRole['Student']);
  }

  var DICT = {
    'القائمة الرئيسية': 'Main Menu', 'التنظيم والجداول': 'Schedules',
    'الجدول الرئيسي (Master)': 'Master Schedule',
    'إضافة (دكتور / مادة)': 'Add (Doctor / Subject)',
    'تقدم المجموعات الـ19': '19 Groups Progress',
    'لوحة التحكم (Dashboard)': 'Dashboard',
    'إدارة المعامل (Labs)': 'Labs', 'إدارة الدكاترة (Doctors)': 'Doctors',
    'الطباعة وتصدير PDF/Excel': 'Print & Export PDF/Excel',
    'الإعدادات والمزامنة': 'Settings & Sync',
    'حول التطبيق والمؤسس': 'About', 'الموارد والإدارة': 'Resources & Admin',
    'التعاميم': 'Announcements', 'المستخدمون (Google)': 'Users (Google)',
    'كشوف الحضور والغياب': 'Attendance Sheets',
    'كشوفات الحضور': 'Attendance Sheets',
    'الطلاب والمجموعات A/B': 'Students & Groups A/B',
    'مركز التقارير الشاملة': 'Reports Center',
    'الحسابات والصلاحيات': 'Accounts & Roles',
    'التصدير والنظام': 'Export & System',
    'تبديل الصلاحية': 'Switch Role', 'تغيير الصلاحية': 'Change Role',
    'كيفية استخدام التطبيق': 'How to Use', 'الوضع الداكن': 'Dark Mode',
    'خط أكبر': 'Larger Text', 'صفحتك الشخصية': 'My Page',
    'مادتك وحدها': 'My Subject', 'رجوع': 'Back', 'دخول ←': 'Sign In'
  };
  function tim66TranslateKey(text) {
    var k = String(text == null ? '' : text).trim();
    return Object.prototype.hasOwnProperty.call(DICT, k) ? DICT[k] : null;
  }
  var ICONS = { '✕': 'إغلاق', '×': 'إغلاق', '🔄': 'تحديث', '🗑️': 'حذف',
    '🗑': 'حذف', '✏️': 'تعديل', '➕': 'إضافة', '🔍': 'بحث', '⬇️': 'تنزيل',
    '🖨️': 'طباعة', '📤': 'مشاركة', '←': 'رجوع', '→': 'التالي', '☰': 'القائمة' };
  function tim66IconLabel(text) {
    var k = String(text == null ? '' : text).trim();
    return Object.prototype.hasOwnProperty.call(ICONS, k) ? ICONS[k] : null;
  }
  function tim66Contrast(a, b) {
    function lum(hex) {
      var c = [1, 3, 5].map(function (i) {
        var v = parseInt(hex.substr(i, 2), 16) / 255;
        return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
      });
      return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
    }
    var l1 = lum(a), l2 = lum(b);
    return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
  }

  function save() {
    try { localStorage.setItem(KEY, JSON.stringify(prefs)); } catch (e) {}
    var b = window.__tim66Bridge;
    if (b && b.rpc && b.reg && b.reg() && b.code && b.code()) {
      b.rpc('tim_bundle66_a11y_prefs66',
        { p_reg_id: b.reg(), p_code: b.code(), p_prefs: prefs }, 10000)
        .catch(function () {});
    }
  }
  function applyPrefs() {
    document.body.classList.toggle('tim66-contrast', !!prefs.contrast);
    document.documentElement.lang = prefs.lang === 'en' ? 'en' : 'ar';
    // dir stays rtl: English is key-chrome only, content stays Arabic.
    translate();
  }
  function translate() {
    document.querySelectorAll('nav button, nav div, header button, h1, h2, h3')
      .forEach(function (el) {
        if (el.children.length && el.querySelector('button,input,select')) return;
        el.childNodes.forEach(function (nd) {
          if (nd.nodeType !== 3) return;
          if (nd.__tim66orig == null) nd.__tim66orig = nd.nodeValue;
          var en = tim66TranslateKey(nd.__tim66orig);
          nd.nodeValue = (prefs.lang === 'en' && en) ? ' ' + en + ' ' : nd.__tim66orig;
        });
      });
  }
  function enhance() {
    if (!document.getElementById('tim66-skip')) {
      var sk = document.createElement('a');
      sk.id = 'tim66-skip'; sk.href = '#main-content';
      sk.textContent = 'تخطَّ إلى المحتوى الرئيسي';
      sk.className = 'tim66-skip';
      sk.addEventListener('click', function () {
        var m = document.getElementById('main-content');
        if (m) { m.setAttribute('tabindex', '-1'); m.focus(); }
      });
      document.body.insertBefore(sk, document.body.firstChild);
    }
    var toast = document.getElementById('toast-container');
    if (toast && !toast.getAttribute('aria-live')) {
      toast.setAttribute('aria-live', 'polite');
      toast.setAttribute('role', 'status');
    }
    var main = document.getElementById('main-content');
    if (main && !main.getAttribute('aria-label'))
      main.setAttribute('aria-label', 'المحتوى الرئيسي');
    document.querySelectorAll('input,select,textarea').forEach(function (el) {
      if (el.getAttribute('aria-label') || el.id && document.querySelector('label[for="' + el.id + '"]')) return;
      var lab = el.closest('label');
      var name = (lab && lab.textContent.trim()) || el.placeholder || el.title || '';
      if (name) el.setAttribute('aria-label', name.replace(/\s+/g, ' ').slice(0, 80));
    });
    document.querySelectorAll('button').forEach(function (el) {
      if (el.getAttribute('aria-label')) return;
      var lab = tim66IconLabel(el.textContent);
      if (lab) el.setAttribute('aria-label', lab);
      else if (!el.textContent.trim() && el.title)
        el.setAttribute('aria-label', el.title);
    });
    document.querySelectorAll('img:not([alt])').forEach(function (el) {
      el.setAttribute('alt', '');
    });
    mountBar();
    if (prefs.lang === 'en') translate();
  }
  function role() {
    var b = window.__tim66Bridge;
    return (b && b.role && b.role()) || 'Student';
  }
  function mountBar() {
    if (document.getElementById('tim66-bar')) return;
    var bar = document.createElement('div');
    bar.id = 'tim66-bar'; bar.setAttribute('role', 'toolbar');
    bar.setAttribute('aria-label', 'إعدادات الوصول');
    bar.style.cssText = 'position:fixed;bottom:10px;inset-inline-start:10px;z-index:1300;display:flex;gap:6px';
    function btn(id, label, fn) {
      var x = document.createElement('button');
      x.id = id; x.type = 'button'; x.textContent = label;
      x.setAttribute('aria-label', label);
      x.style.cssText = 'min-width:44px;min-height:44px;border-radius:999px;border:2px solid #5B63F6;background:#fff;color:#1e293b;font-weight:800;font-size:12px;padding:6px 10px;box-shadow:0 2px 10px rgba(0,0,0,.2)';
      x.addEventListener('click', fn); bar.appendChild(x); return x;
    }
    btn('tim66-contrast', '◐ تباين', function () {
      prefs.contrast = !prefs.contrast; save(); applyPrefs();
    });
    btn('tim66-lang', prefs.lang === 'en' ? 'العربية' : 'EN', function () {
      prefs.lang = prefs.lang === 'en' ? 'ar' : 'en'; save(); applyPrefs();
      var l = document.getElementById('tim66-lang');
      if (l) l.textContent = prefs.lang === 'en' ? 'العربية' : 'EN';
    });
    btn('tim66-tour', '🧭 جولة', function () { startTour(); });
    document.body.appendChild(bar);
  }
  function startTour() {
    var steps = tim66TourSteps(role()), i = 0;
    var old = document.getElementById('tim66-tour-box');
    if (old) old.remove();
    var box = document.createElement('div');
    box.id = 'tim66-tour-box'; box.setAttribute('role', 'dialog');
    box.setAttribute('aria-modal', 'true'); box.setAttribute('aria-label', 'جولة تعريفية');
    box.style.cssText = 'position:fixed;inset:0;z-index:1400;background:rgba(15,23,42,.6);display:flex;align-items:center;justify-content:center;padding:16px';
    function draw() {
      var s = steps[i];
      box.innerHTML = '';
      var card = document.createElement('div');
      card.style.cssText = 'background:#fff;color:#0f172a;border-radius:20px;max-width:420px;width:100%;padding:22px;text-align:right';
      var h = document.createElement('h2'); h.textContent = s.title;
      h.style.cssText = 'font-size:18px;font-weight:900;margin:0 0 8px';
      var p = document.createElement('p'); p.textContent = s.body;
      p.style.cssText = 'font-size:14px;line-height:1.9;margin:0 0 6px';
      var c = document.createElement('p');
      c.textContent = 'خطوة ' + (i + 1) + ' من ' + steps.length + ' — صلاحيتك: ' + role();
      c.style.cssText = 'font-size:11px;color:#475569;font-weight:700';
      var row = document.createElement('div');
      row.style.cssText = 'display:flex;gap:8px;margin-top:14px';
      function b(label, fn, primary) {
        var x = document.createElement('button'); x.type = 'button';
        x.textContent = label;
        x.style.cssText = 'flex:1;min-height:44px;border-radius:12px;font-weight:900;border:2px solid #5B63F6;' +
          (primary ? 'background:#5B63F6;color:#fff' : 'background:#fff;color:#334155');
        x.addEventListener('click', fn); row.appendChild(x); return x;
      }
      if (i > 0) b('السابق', function () { i--; draw(); });
      if (i < steps.length - 1) b('التالي', function () { i++; draw(); }, true);
      else b('إنهاء ✓', finish, true);
      b('تخطي الجولة', finish);
      card.appendChild(h); card.appendChild(p); card.appendChild(c); card.appendChild(row);
      box.appendChild(card);
      var first = row.querySelector('button'); if (first) first.focus();
    }
    function finish() {
      prefs.tourDone[role()] = true; save(); box.remove();
      var t = document.getElementById('tim66-tour'); if (t) t.focus();
    }
    box.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') finish();
    });
    document.body.appendChild(box); draw();
  }
  function maybeAutoTour() {
    var b = window.__tim66Bridge;
    if (!b || !b.role || !b.role()) return; // only after sign-in
    if (prefs.tourDone[role()]) return;
    if (document.getElementById('tim66-tour-box')) return;
    prefs.tourDone[role()] = true; save(); // mark first: never nag twice
    startTour();
  }
  var timer = null;
  function queue() { clearTimeout(timer); timer = setTimeout(function () {
    enhance(); maybeAutoTour();
  }, 250); }
  function init() {
    applyPrefs(); enhance();
    new MutationObserver(queue).observe(document.body,
      { childList: true, subtree: true });
  }
  if (document.readyState === 'loading')
    document.addEventListener('DOMContentLoaded', init); else init();
  window.tim66A11y = { steps: tim66TourSteps, contrast: tim66Contrast,
    tour: startTour, prefs: function () { return prefs; } };
})();
