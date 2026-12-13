// TRUST IN MED Bundle 111/112 — AR/EN language toggle that actually works.
// Bundle 112: bare labels left Arabic by Bundle 103/104 arabizers
// (الجدول الرئيسي، لوحة المتابعة، المعامل…) now translate too, those
// arabizers stand down in EN mode, and AR mode shows PURE Arabic
// (hybrid "(Master)/(Dashboard)/(Vault)…" suffixes stripped).
// Root cause of "language does not change": Bundle 66 translate()
// only looked at DIRECT text children of nav/header/headings, but the
// sidebar labels live inside <span class="truncate">, and its
// dictionary had ~28 phrases — so tapping EN changed almost nothing.
// Fix: walk EVERY text node (spans included), expanded exact-match
// dictionary for key chrome/UI, placeholder/title/aria-label too,
// document lang+dir switch, persisted, and switching back restores
// the original Arabic byte-for-byte. Data is never translated:
// student names, subjects, lecture titles and announcement bodies
// only change if they exactly equal a UI phrase in the dictionary.
(function () {
  'use strict';
  var DICT = {
    // Header / strip / drawer
    'المؤسس والمطور:': 'Founder & Developer:', '☁️ السحابة': '☁️ Cloud',
    'تبديل الصلاحية': 'Switch Role', 'تغيير الصلاحية': 'Change Role',
    'كيفية استخدام التطبيق': 'How to Use', '🟢 متصل': '🟢 Online',
    'متصل': 'Online', 'غير متصل': 'Offline', 'قناتي': 'My Channel',
    'طالب': 'Student', 'طالب (قراءة)': 'Student (read-only)',
    '✨ الميزات الجديدة 🚀 🌍': '✨ New Features 🚀 🌍',
    'الميزات الجديدة 🚀 🌍': 'New Features 🚀 🌍',
    'الميزات الجديدة': 'New Features', '🎓 شؤون الطلاب': '🎓 Student Affairs',
    'شؤون الطلاب': 'Student Affairs',
    '🧪 معاينة كطالب تجريبي': '🧪 Preview as a Test Student',
    'معاينة كطالب تجريبي': 'Preview as a Test Student',
    'إرسال شكوى / اقتراح لشؤون الطلاب': 'Send a Complaint / Suggestion to Student Affairs',
    'القائمة الرئيسية': 'Main Menu', 'القائمة والميزات': 'Menu & Features',
    '⬆️ أعلى القائمة الرئيسية': '⬆️ Top of Main Menu',
    'أعلى القائمة الرئيسية': 'Top of Main Menu',
    '✨ الميزات والأقسام': '✨ Features & Sections',
    'ميزات جديدة': 'New Features', '📚 دراستي': '📚 My Studies',
    'دراستي': 'My Studies', '🧭 خدماتي': '🧭 My Services',
    'خدماتي': 'My Services', '🎛️ إدارتي': '🎛️ My Admin',
    'إدارتي': 'My Admin', 'مراجع وميزات ٢': 'References & Features 2',
    'نظامي العالمي': 'My Global System', 'بطاقاتي': 'My Cards',
    'لوحة الخدمات': 'Services Board', 'مشاركة وتكاملات': 'Sharing & Integrations',
    'إشعارات': 'Notifications', 'الإشعارات': 'Notifications',
    'مركز تحكم المشرف العام': 'Super Admin Control Center',
    'الكليات والدفعات': 'Colleges & Batches',
    'صحة النظام والتدقيق': 'System Health & Audit',
    '🧹 تنظيف بيانات الاختبار': '🧹 Clean Test Data',
    'تنظيف بيانات الاختبار': 'Clean Test Data',
    'تثبيت التطبيق': 'Install App', '◐ تباين': '◐ Contrast',
    'تباين': 'Contrast', '🧭 جولة': '🧭 Tour', 'جولة': 'Tour',
    'إعدادات الوصول': 'Accessibility Settings',
    'تحديث التطبيق': 'Update App',
    '🔄 يوجد نسخة جديدة من التطبيق — اضغط هنا للتحديث الآن':
      '🔄 A new version is available — tap here to update now',
    // Sidebar groups & items
    'التنظيم والجداول': 'Organization & Schedules',
    'إضافة (دكتور / مادة)': 'Add (Doctor / Subject)',
    'الجدول الرئيسي (Master)': 'Master Schedule',
    'الجدول الرئيسي': 'Master Schedule',
    'الجدول الرئيسي الموحّد': 'Unified Master Schedule',
    'الجدول الرئيسي الموحّد – Master Schedule': 'Unified Master Schedule',
    'الإدخال السريع والتبادل': 'Quick Entry & Exchange',
    'تقدم المجموعات الـ19': '19 Groups Progress',
    'تقدم المجموعات الـ 19': '19 Groups Progress',
    'تقدم المجموعات': 'Groups Progress',
    'لوحة متابعة تقدم المجموعات الـ19 (Group Progress)': '19 Groups Progress Dashboard',
    'الموارد والإدارة': 'Resources & Admin',
    'لوحة التحكم (Dashboard)': 'Dashboard',
    'لوحة التحكم': 'Dashboard', 'لوحة المتابعة': 'Dashboard',
    'إدارة المعامل (Labs)': 'Labs', 'إدارة الدكاترة (Doctors)': 'Doctors',
    'إدارة المعامل': 'Labs Management', 'المعامل': 'Labs',
    'إدارة المعامل (Laboratories Management)': 'Laboratories Management',
    'إدارة الدكاترة': 'Doctors Management',
    'إدارة الدكاترة والمواد (Doctors Management)': 'Doctors & Subjects Management',
    'التصدير والنظام': 'Export & System',
    'الطباعة وتصدير PDF/Excel': 'Print & Export PDF/Excel',
    'الإعدادات والمزامنة': 'Settings & Sync',
    'حول التطبيق والمؤسس': 'About the App & Founder',
    'المنصة الأكاديمية المتكاملة': 'Integrated Academic Platform',
    'ملخصات وملفات الدفعة (Vault)': 'Batch Summaries & Files (Vault)',
    'ملخصات وملفات الدفعة': 'Batch Summaries & Files',
    'ملفات الدفعة': 'Batch Files',
    'منصة ملخصات وملفات الدفعة (TRUST IN MED Vault — سحابي + بدون إنترنت)':
      'Batch Summaries & Files Platform (TRUST IN MED Vault — cloud + offline)',
    'بوابة الطالب (محاضرات غداً)': 'Student Portal (Tomorrow\u2019s Lectures)',
    'بوابة الدكتور (تحضير غداً)': 'Doctor Portal (Tomorrow\u2019s Prep)',
    'الجداول الشاملة والذكية': 'Comprehensive & Smart Schedules',
    'المكتبة الأكاديمية (PDF)': 'Academic Library (PDF)',
    'التعاميم': 'Announcements', 'المستخدمون (Google)': 'Users (Google)',
    'كشوف الحضور والغياب': 'Attendance Sheets',
    'كشوفات الحضور': 'Attendance Sheets',
    'الطلاب والمجموعات A/B': 'Students & Groups A/B',
    'الطلاب والمجموعات': 'Students & Groups',
    'إدارة الطلاب والمجموعات (النظري A/B والعملي 01–19)':
      'Students & Groups Management (Theory A/B, Practical 01–19)',
    'مركز التنسيق والاعتماد': 'Coordination & Approval Center',
    'مركز التقارير الشاملة': 'Comprehensive Reports Center',
    'مركز التقارير الشاملة (Reports Center)': 'Comprehensive Reports Center',
    'الحسابات والصلاحيات': 'Accounts & Roles',
    '👁️ المظهر وسهولة القراءة (هذا الجهاز)': '👁️ Appearance & Readability (this device)',
    'المظهر وسهولة القراءة': 'Appearance & Readability',
    'الوضع الداكن': 'Dark Mode', 'خط أكبر': 'Larger Text',
    'خط أكبر (تكبير النص)': 'Larger Text',
    // Roles
    '👑 سوبر أدمن': '👑 Super Admin', 'سوبر أدمن': 'Super Admin',
    'المشرف الأعلى': 'Super Admin', 'المشرف العام': 'Super Admin',
    '🛡️ أدمن': '🛡️ Admin', 'أدمن': 'Admin', 'المشرف': 'Admin',
    'دكتور': 'Doctor', '🎓 طالب': '🎓 Student',
    'المندوب': 'Representative', 'مندوب': 'Representative',
    'مندوبة': 'Representative',
    // Login / entry
    'بوابة الدخول المحمية — TRUST IN MED': 'Protected Sign-In — TRUST IN MED',
    'التطبيق محمي برموز الدخول المعتمدة من السوبر أدمن':
      'This app is protected by access codes approved by the Super Admin',
    'رمز السوبر أدمن': 'Super Admin Code',
    'البريد الإلكتروني الشخصي للدكتور': 'Doctor\u2019s Personal Email',
    'دخول ←': 'Sign In', 'دخول': 'Sign In',
    'ادخل بإيميل Google أو بالرمز المعروف — بدون إضافة مسبقة للطلاب':
      'Sign in with Google email or the known code — no pre-adding needed for students',
    'الدخول بإيميل Google — الخيار الثاني (الطريقة المفضّلة)':
      'Sign in with Google — second option (preferred)',
    '👋 أهلاً بعودتك': '👋 Welcome Back', 'أهلاً بعودتك': 'Welcome Back',
    'مرحبا بعودتك': 'Welcome Back', 'مرحبا بعودتك 👋': 'Welcome Back 👋',
    'دخول برمزي — يفتح دورك المحفوظ من السحابة ←':
      'Sign in with my code — opens your saved role from the cloud',
    'ليس أنت؟ دخول بحساب آخر': 'Not you? Sign in with another account',
    '🔄 إعادة المحاولة — إكمال الدخول بـ Google': '🔄 Retry — complete Google sign-in',
    '🔑 عائد؟ أدخل إيميلك ورمزك الشخصي للدخول مباشرة — بدون الدخول بـ Google من جديد.':
      '🔑 Returning? Enter your email and personal code to sign in directly — no Google sign-in again.',
    '🔄 تحديث التطبيق — إذا بقيت على نسخة قديمة اضغط هنا':
      '🔄 Update the app — tap here if you are on an old version',
    'نسخة التطبيق:': 'App version:', '— أو —': '— or —',
    '🔑 الدخول بالرمز المعروف / دخول الدكتور': '🔑 Known-code sign-in / Doctor sign-in',
    'رمز الدخول السري المعروف': 'Known secret access code',
    '⏳ جاري التحقق من رموز الدخول في السحابة…': '⏳ Verifying access codes in the cloud…',
    'دخول بالرمز المعروف — يفتح دور هذا الرمز ←': 'Sign in with the known code — opens this code\u2019s role',
    '👨‍⚕️ الدخول برقم الوظيفة': '👨‍⚕️ Sign in with job number',
    'اكتب رقم الوظيفة فقط — تفتح لك مادتك مباشرة، بدون إيميل.':
      'Enter only your job number — your subject opens directly, no email.',
    'دخول برقم الوظيفة ←': 'Sign in with job number',
    '→ رجوع': 'Back', 'رجوع': 'Back', '→ رجوع لشاشة الدخول': 'Back to sign-in',
    '🔒 قفل التطبيق': '🔒 Lock App',
    'رقم القيد الخاص بك': 'Your Registration Number',
    'صفحتك الشخصية': 'My Page', 'رقم القيد الجامعي': 'University Registration Number',
    'رقم القيد': 'Registration Number',
    '🔑 لديّ رمز شخصي — الدخول برمزي فقط ←': '🔑 I have a personal code — sign in with my code only',
    'تأكيد رقم القيد وفتح صفحتي ←': 'Confirm registration number & open my page',
    '🔑 الدخول برمزي الشخصي فقط ←': '🔑 Sign in with my personal code only',
    'رقم الوظيفة الخاص بك': 'Your Job Number', 'رقم الوظيفة': 'Job Number',
    'مادتك وحدها': 'Your Subject Only', 'مادتك': 'Your Subject',
    'تأكيد رقم الوظيفة وفتح مادتي ←': 'Confirm job number & open my subject',
    'أنشئ رمز حسابك': 'Create Your Account Code',
    'رمزاً شخصياً لحسابك': 'a personal code for your account',
    'الرمز الجديد': 'New Code', 'أعد كتابة الرمز': 'Re-enter the Code',
    'حفظ الرمز وفتح صفحتي ←': 'Save code & open my page',
    'الرمز الشخصي': 'Personal Code', 'رمز الدخول': 'Access Code',
    // Common UI verbs / nouns
    'حفظ': 'Save', 'إلغاء': 'Cancel', 'حذف': 'Delete', 'تعديل': 'Edit',
    'إضافة': 'Add', 'بحث': 'Search', 'طباعة': 'Print', 'تنزيل': 'Download',
    'مشاركة': 'Share', 'إغلاق': 'Close', 'تأكيد': 'Confirm',
    'التالي': 'Next', 'السابق': 'Previous', 'إنهاء': 'Finish',
    'إنهاء ✓': 'Finish ✓', 'تخطي الجولة': 'Skip Tour',
    'تحديث': 'Refresh', 'نشر': 'Publish', 'إرسال': 'Send',
    'فتح': 'Open', 'عرض': 'View', 'التفاصيل': 'Details',
    'المحاضرات': 'Lectures', 'محاضراتي': 'My Lectures',
    'الجدول': 'Schedule', 'جدولي': 'My Schedule',
    'الحضور': 'Attendance', 'حضوري': 'My Attendance',
    'النتائج': 'Results', 'نتيجتي': 'My Result',
    'الاختبارات': 'Quizzes', 'اختباراتي': 'My Quizzes',
    'تعاميمي': 'My Announcements', 'المكتبة': 'Library',
    'الطلاب': 'Students', 'الدكاترة': 'Doctors', 'المجموعات': 'Groups',
    'المجموعة': 'Group', 'المادة': 'Subject', 'المواد': 'Subjects',
    'الاسم': 'Name', 'اليوم': 'Today', 'غداً': 'Tomorrow',
    'حاضر': 'Present', 'غائب': 'Absent', 'بلا علامة': 'Unmarked',
    'نظري': 'Theory', 'عملي': 'Practical',
    'الأولاد': 'Boys', 'البنات': 'Girls',
    'إعدادات': 'Settings', 'الإعدادات': 'Settings',
    'تقارير': 'Reports', 'التقارير': 'Reports',
    'رسائل': 'Messages', 'الرسائل': 'Messages',
    'شكوى': 'Complaint', 'اقتراح': 'Suggestion',
    'جارٍ التحميل…': 'Loading…', 'جاري التحميل…': 'Loading…',
    'لا توجد بيانات': 'No data', 'لا بيانات': 'No data',
    'آخر المستجدات': 'Latest Updates', '🆕 آخر المستجدات': '🆕 Latest Updates',
    'العد التنازلي للاختبار القادم': 'Countdown to the Next Exam',
    'راسل دكتورك / المندوب': 'Message Your Doctor / Representative',
    'بوابة الطالب الجامعي — ماذا معي اليوم وغداً؟':
      'University Student Portal — What do I have today and tomorrow?',
    'حفظ جدولي PDF للهاتف': 'Save My Schedule as PDF',
    'المجموعة العملية (01–19)': 'Practical Group (01–19)',
    'المجموعة النظرية': 'Theory Group', 'الدفعة (Batch)': 'Batch',
    'وضع القراءة فقط': 'Read-only mode',
    'يمكنك تصفح الجداول والتحديثات والطباعة فقط.':
      'You can only browse schedules, updates, and print.',
    'مسح المثال والعودة للجدول الرسمي': 'Clear example & return to official schedule',
    'وضع المثال التوضيحي المؤقت مُفعّل حالياً للتجربة فقط (وليس الجدول الرسمي).':
      'Temporary illustrative example mode is on for trying only (not the official schedule).'
  };

  // Bundle 112: Arabic mode = pure Arabic. Hybrid chrome labels keep
  // their Arabic half only; data text is untouched (exact match).
  var AR_PURE = {
    'الجدول الرئيسي (Master)': 'الجدول الرئيسي',
    'الجدول الرئيسي الموحّد – Master Schedule': 'الجدول الرئيسي الموحّد',
    'لوحة التحكم (Dashboard)': 'لوحة المتابعة',
    'إدارة المعامل (Labs)': 'إدارة المعامل',
    'إدارة المعامل (Laboratories Management)': 'إدارة المعامل',
    'إدارة الدكاترة (Doctors)': 'إدارة الدكاترة',
    'إدارة الدكاترة والمواد (Doctors Management)': 'إدارة الدكاترة والمواد',
    'لوحة متابعة تقدم المجموعات الـ19 (Group Progress)': 'لوحة متابعة تقدم المجموعات الـ19',
    'ملخصات وملفات الدفعة (Vault)': 'ملخصات وملفات الدفعة',
    'منصة ملخصات وملفات الدفعة (TRUST IN MED Vault — سحابي + بدون إنترنت)':
      'منصة ملخصات وملفات الدفعة (سحابي + بدون إنترنت)',
    'المكتبة الأكاديمية (PDF)': 'المكتبة الأكاديمية',
    'المستخدمون (Google)': 'المستخدمون',
    'الطلاب والمجموعات A/B': 'الطلاب والمجموعات',
    'مركز التقارير الشاملة (Reports Center)': 'مركز التقارير الشاملة',
    'الطباعة وتصدير PDF/Excel': 'الطباعة والتصدير',
    'الدفعة (Batch)': 'الدفعة'
  };
  function pureArabicText(text) {
    var s = String(text == null ? '' : text);
    var m = s.match(/^(\s*)([\s\S]*?)(\s*)$/);
    if (!m || !m[2]) return s;
    var core = m[2].replace(/\s+/g, ' ');
    return Object.prototype.hasOwnProperty.call(AR_PURE, core)
      ? m[1] + AR_PURE[core] + m[3] : s;
  }

  function translateCore(core) {
    if (Object.prototype.hasOwnProperty.call(DICT, core)) return DICT[core];
    // Trailing badge/count: "التعاميم 3" -> "Announcements 3"
    var m = core.match(/^(.*?)\s+(\d+)$/);
    if (m && Object.prototype.hasOwnProperty.call(DICT, m[1]))
      return DICT[m[1]] + ' ' + m[2];
    // Leading emoji/symbol prefix not in dict: "📢 التعاميم"
    m = core.match(/^([^\u0600-\u06FFA-Za-z0-9]+)\s*(.+)$/);
    if (m && Object.prototype.hasOwnProperty.call(DICT, m[2]))
      return m[1].replace(/\s+$/, '') + ' ' + DICT[m[2]];
    return null;
  }
  function translateText(text) {
    var s = String(text == null ? '' : text);
    var m = s.match(/^(\s*)([\s\S]*?)(\s*)$/);
    if (!m || !m[2]) return null;
    var core = m[2].replace(/\s+/g, ' ');
    var en = translateCore(core);
    return en == null ? null : m[1] + en + m[3];
  }

  if (typeof document === 'undefined') {
    if (typeof module !== 'undefined' && module.exports)
      module.exports = { DICT: DICT, AR_PURE: AR_PURE,
        translateText: translateText, pureArabicText: pureArabicText };
    return;
  }

  var lang = 'ar';
  try {
    var p = JSON.parse(localStorage.getItem('tim66_prefs_v1') || '{}');
    lang = (localStorage.getItem('tim111_lang') || p.lang) === 'en' ? 'en' : 'ar';
  } catch (e) {}
  var origNode = new WeakMap(), appliedNode = new WeakMap();
  var origAttr = new WeakMap(), appliedAttr = new WeakMap();
  var applying = false, observer = null;

  function persist() {
    try {
      localStorage.setItem('tim111_lang', lang);
      var p = JSON.parse(localStorage.getItem('tim66_prefs_v1') || '{}');
      p.lang = lang;
      localStorage.setItem('tim66_prefs_v1', JSON.stringify(p));
    } catch (e) {}
  }
  function skipNode(nd) {
    var el = nd.parentElement;
    if (!el) return true;
    if (el.closest('script,style,textarea,[data-tim-no-translate]')) return true;
    return false;
  }
  function applyToTree() {
    if (!document.body) return;
    var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    var nodes = [], nd;
    while ((nd = walker.nextNode())) nodes.push(nd);
    nodes.forEach(function (n) {
      if (skipNode(n)) return;
      // App re-rendered this node with new Arabic: adopt as original.
      if (appliedNode.has(n) && n.nodeValue !== appliedNode.get(n))
        origNode.set(n, n.nodeValue);
      if (!origNode.has(n)) origNode.set(n, n.nodeValue);
      var orig = origNode.get(n);
      var next = pureArabicText(orig);
      if (lang === 'en') { var en = translateText(orig); if (en != null) next = en; }
      if (n.nodeValue !== next) n.nodeValue = next;
      appliedNode.set(n, next);
    });
    document.querySelectorAll('[placeholder],[title],[aria-label]').forEach(function (el) {
      if (el.closest && el.closest('[data-tim-no-translate]')) return;
      ['placeholder', 'title', 'aria-label'].forEach(function (attr) {
        var cur = el.getAttribute(attr);
        if (cur == null) return;
        var o = origAttr.get(el) || {}, a = appliedAttr.get(el) || {};
        if (a[attr] != null && cur !== a[attr]) o[attr] = cur;
        if (o[attr] == null) o[attr] = cur;
        var next = pureArabicText(o[attr]);
        if (lang === 'en') { var en = translateText(o[attr]); if (en != null) next = en; }
        if (cur !== next) el.setAttribute(attr, next);
        o[attr] = o[attr]; a[attr] = next;
        origAttr.set(el, o); appliedAttr.set(el, a);
      });
    });
  }
  function syncButton() {
    var b = document.getElementById('tim66-lang');
    if (!b) return;
    var label = lang === 'en' ? 'العربية' : 'EN';
    if (b.textContent !== label) b.textContent = label;
    b.setAttribute('aria-pressed', lang === 'en' ? 'true' : 'false');
    b.setAttribute('aria-label', lang === 'en' ? 'Switch to Arabic' : 'Switch to English');
    b.title = lang === 'en' ? 'Switch to Arabic' : 'Switch to English';
  }
  function apply() {
    applying = true;
    if (observer) observer.disconnect();
    try {
      document.documentElement.lang = lang;
      document.documentElement.dir = lang === 'en' ? 'ltr' : 'rtl';
      if (document.body) document.body.classList.toggle('tim111-en', lang === 'en');
      applyToTree();
      syncButton();
    } finally {
      applying = false;
      if (observer && document.body)
        observer.observe(document.body, { childList: true, subtree: true, characterData: true });
    }
  }
  function setLang(next) {
    lang = next === 'en' ? 'en' : 'ar';
    persist(); apply();
    return lang;
  }
  function toggle() { return setLang(lang === 'en' ? 'ar' : 'en'); }

  // Take over the ☰-drawer toolbar button before Bundle 66's handler.
  document.addEventListener('click', function (e) {
    var b = e.target && e.target.closest && e.target.closest('#tim66-lang');
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation(); e.stopPropagation();
    toggle();
  }, true);

  var timer = null;
  function queue() {
    if (applying) return;
    clearTimeout(timer);
    timer = setTimeout(apply, 120);
  }
  function init() {
    apply();
    observer = new MutationObserver(queue);
    if (document.body)
      observer.observe(document.body, { childList: true, subtree: true, characterData: true });
  }
  if (document.readyState === 'loading')
    document.addEventListener('DOMContentLoaded', init); else init();

  window.tim111Lang = { DICT: DICT, AR_PURE: AR_PURE,
    translateText: translateText, pureArabicText: pureArabicText,
    apply: apply, setLang: setLang, toggle: toggle,
    lang: function () { return lang; } };
})();
