// TRUST IN MED Bundle 64 — international infra (lazy split).
// Loaded ONLY when Super Admin opens Settings (tim64EnsureInfra
// in tim-app.js); students/doctors never download it.
// 1) Error monitoring complete surface: SA trends/alerts over
//    tim_c5_error_log via SQL #57 tim64_errors_trends.
// 2) Scheduled cloud backup metadata + restore drill log:
//    schedule due-tracking, server snapshot metadata (counts +
//    checksum, NO data/secrets), drill record. Honest: without
//    pg_cron there is no server cron — due state + in-app alert;
//    SQL #57 tries pg_cron when the extension exists.
// 3) Style CSP honesty: style-src-elem narrowed, but
//    'unsafe-inline' remains for style-src-attr (113 dynamic
//    style= in app) and Tailwind Play runtime <style> injection.
//    Full removal needs compiled static Tailwind CSS — labelled,
//    not faked.
(function () {
  'use strict';
  var B = function () { return window.__tim64Bridge || {}; };
  var esc = function (s) { return B().esc ? B().esc(String(s == null ? '' : s)) : String(s == null ? '' : s); };
  var state = { err: null, errFetched: false, errFetching: false,
    bk: null, bkFetched: false, bkFetching: false, msg: '' };

  function tim64ErrorAlert(d) {
    if (!d || d.ok !== true) return { kind: 'unknown', text: 'حالة الأخطاء غير معروفة بعد — لا حكم قبل وصول البيانات.' };
    var h24 = Number(d.last_24h) || 0, prev = Number(d.prev_24h) || 0;
    if (h24 >= 20) return { kind: 'alert', text: '🚨 تنبيه: ' + h24 + ' خطأ في آخر 24 ساعة — راجع الأعلى تكراراً بالأسفل فوراً.' };
    if (h24 >= 5 && h24 > prev * 2) return { kind: 'warn', text: '⚠️ الأخطاء تتزايد: ' + h24 + ' اليوم مقابل ' + prev + ' أمس.' };
    if (h24 > 0) return { kind: 'warn', text: '⚠️ ' + h24 + ' خطأ في آخر 24 ساعة — تحت السيطرة، راجعها عند فراغك.' };
    return { kind: 'ok', text: '✅ لا أخطاء مسجلة في آخر 24 ساعة.' };
  }
  function tim64ErrorTrends(d) {
    var days = (d && Array.isArray(d.by_day)) ? d.by_day : [];
    var max = 1; days.forEach(function (x) { max = Math.max(max, Number(x.n) || 0); });
    return days.map(function (x) {
      return { day: String(x.day || ''), n: Number(x.n) || 0,
        pct: Math.round(((Number(x.n) || 0) / max) * 100) };
    });
  }
  function tim64BackupDue(sched, lastSnapshotAt, nowMs) {
    var now = Number(nowMs) || Date.now();
    if (!sched || sched.enabled !== true)
      return { state: 'off', text: 'الجدولة متوقفة — فعّلها ليُتابع الاستحقاق ويُنبَّه عند التأخر.' };
    var every = sched.cadence === 'weekly' ? 7 * 86400000 : 86400000;
    var last = Date.parse(lastSnapshotAt || '');
    if (!isFinite(last)) return { state: 'due', text: '⏰ مستحقة الآن — لا لقطة مجدولة بعد. خذ لقطة الآن.' };
    var dueAt = last + every;
    if (now >= dueAt) return { state: 'overdue', dueAt: dueAt,
      text: '🚨 متأخرة: كان موعدها ' + new Date(dueAt).toLocaleString('ar') + ' — خذ لقطة الآن وصدّر نسخة كاملة.' };
    return { state: 'ok', dueAt: dueAt,
      text: '✅ القادمة: ' + new Date(dueAt).toLocaleString('ar') + (sched.cron ? ' (pg_cron مفعّل خادمياً)' : ' (تنبيه داخل التطبيق — لا cron خادمي)') };
  }

  async function rpc(name, args) {
    var b = B(); if (!b.rpc) return { ok: false, kind: 'missing' };
    var r = await b.rpc(name, Object.assign({ p_code: b.code ? b.code() : '' }, args || {}), 20000);
    if (!r.ok) return r;
    if (!r.data || r.data.ok !== true)
      return { ok: false, kind: 'rejected', error: (r.data && r.data.error) || 'refused' };
    return { ok: true, data: r.data };
  }
  function rerender(id, html) {
    var el = document.getElementById(id);
    if (el) { el.innerHTML = html; bind(); }
  }
  async function fetchErr(force) {
    if (state.errFetching || (state.errFetched && !force)) return;
    state.errFetching = true;
    var r = await rpc('tim64_errors_trends', {});
    state.err = r.ok ? r.data : (r.kind === 'missing' ? { missing: true } : { offline: true, error: r.error });
    state.errFetched = true; state.errFetching = false;
    rerender('tim64-errors', errInner());
  }
  async function fetchBk(force) {
    if (state.bkFetching || (state.bkFetched && !force)) return;
    state.bkFetching = true;
    var r = await rpc('tim64_backup_status64', {});
    state.bk = r.ok ? r.data : (r.kind === 'missing' ? { missing: true } : { offline: true, error: r.error });
    state.bkFetched = true; state.bkFetching = false;
    rerender('tim64-backup', bkInner());
  }
  function errInner() {
    var head = '<div class="flex flex-wrap items-center justify-between gap-2">'
      + '<h3 class="text-sm font-extrabold text-[#5B63F6]">📈 مراقبة الأخطاء — اتجاهات وتنبيهات (السوبر أدمن)</h3>'
      + '<button id="tim64-err-refresh" type="button" class="text-[11px] font-bold bg-[#5B63F6] text-white px-3 py-1.5 rounded-lg">↻ تحديث</button></div>';
    var d = state.err;
    if (!d) return head + '<p class="text-xs text-slate-500">جارٍ جلب اتجاهات الأخطاء من السحابة…</p>';
    if (d.missing) return head + '<p class="text-xs font-bold text-amber-800 bg-amber-50 border border-amber-200 rounded-xl px-3 py-2">مراقبة الأخطاء غير مهيأة بعد — يلزم تشغيل SQL #57 (tim_bundle64_infra.sql). لا أرقام وهمية قبلها.</p>';
    if (d.offline) return head + '<p class="text-xs font-bold text-amber-800 bg-amber-50 border border-amber-200 rounded-xl px-3 py-2">تعذّر جلب الأخطاء: ' + esc(d.error || 'لا اتصال') + '</p>';
    var a = tim64ErrorAlert(d);
    var bars = tim64ErrorTrends(d).map(function (x) {
      return '<div class="flex items-center gap-2 text-[11px]"><span class="w-20 font-en" dir="ltr">' + esc(x.day) + '</span>'
        + '<span class="flex-1 bg-slate-100 rounded-full h-3 overflow-hidden"><span class="block h-3 bg-rose-400 rounded-full" style="width:' + x.pct + '%"></span></span>'
        + '<strong class="w-8 text-left">' + x.n + '</strong></div>';
    }).join('');
    var top = (Array.isArray(d.top) ? d.top : []).map(function (t) {
      return '<div class="flex justify-between gap-2 bg-white border border-slate-200 rounded-lg px-3 py-1.5 text-xs">'
        + '<span class="break-words">' + esc(t.message) + '</span><strong>×' + (Number(t.n) || 0) + '</strong></div>';
    }).join('') || '<p class="text-xs text-slate-500">لا أخطاء في آخر 7 أيام.</p>';
    var builds = (Array.isArray(d.by_build) ? d.by_build : []).map(function (t) {
      return '<span class="bg-slate-100 rounded-lg px-2 py-1 text-[11px] font-en" dir="ltr">' + esc(t.build || '؟') + ': ' + (Number(t.n) || 0) + '</span>';
    }).join(' ');
    return head
      + '<p class="text-xs font-extrabold ' + (a.kind === 'ok' ? 'text-emerald-700' : a.kind === 'alert' ? 'text-rose-700' : 'text-amber-800') + '">' + esc(a.text) + '</p>'
      + '<div class="grid grid-cols-3 gap-2 text-center">'
      + [['آخر 24 ساعة', d.last_24h], ['اليوم السابق', d.prev_24h], ['آخر 7 أيام', d.last_7d]].map(function (c) {
          return '<div class="rounded-xl border border-slate-200 bg-white px-2 py-2"><div class="text-[10.5px] font-bold text-slate-500">' + c[0] + '</div><div class="text-base font-extrabold">' + (Number(c[1]) || 0) + '</div></div>';
        }).join('') + '</div>'
      + '<div class="space-y-1"><div class="text-xs font-extrabold text-slate-700">الاتجاه اليومي (7 أيام)</div>' + (bars || '<p class="text-xs text-slate-500">لا بيانات.</p>') + '</div>'
      + '<div class="space-y-1"><div class="text-xs font-extrabold text-slate-700">الأعلى تكراراً</div>' + top + '</div>'
      + (builds ? '<div class="flex flex-wrap gap-1 items-center"><span class="text-[11px] font-bold text-slate-500">حسب النسخة:</span>' + builds + '</div>' : '')
      + '<p class="text-[10px] text-slate-400">الأخطاء تُسجَّل من أجهزة المستخدمين بعد تنظيف الأرقام الطويلة والرموز — بلا بيانات شخصية.</p>';
  }
  function bkInner() {
    var head = '<h3 class="text-sm font-extrabold text-[#5B63F6]">🗓️ النسخ المجدول وتجربة الاستعادة — السوبر أدمن</h3>';
    var d = state.bk;
    if (!d) return head + '<p class="text-xs text-slate-500">جارٍ جلب حالة الجدولة من السحابة…</p>';
    if (d.missing) return head + '<p class="text-xs font-bold text-amber-800 bg-amber-50 border border-amber-200 rounded-xl px-3 py-2">الجدولة غير مهيأة بعد — يلزم تشغيل SQL #57 (tim_bundle64_infra.sql).</p>';
    if (d.offline) return head + '<p class="text-xs font-bold text-amber-800 bg-amber-50 border border-amber-200 rounded-xl px-3 py-2">تعذّر جلب الحالة: ' + esc(d.error || 'لا اتصال') + '</p>';
    var sched = d.schedule || {};
    var due = tim64BackupDue(sched, d.last_snapshot_at);
    var snaps = (Array.isArray(d.snapshots) ? d.snapshots : []).map(function (s) {
      return '<div class="flex flex-wrap justify-between gap-2 bg-white border border-slate-200 rounded-lg px-3 py-1.5 text-xs">'
        + '<span>' + esc(B().fmt ? B().fmt(s.at) : s.at) + ' · ' + esc(s.kind || '') + '</span>'
        + '<span class="font-en" dir="ltr">' + esc(String(s.checksum || '').slice(0, 12)) + '</span></div>';
    }).join('') || '<p class="text-xs text-slate-500">لا لقطات بعد.</p>';
    return head
      + '<p class="text-[11px] text-slate-500 leading-relaxed">اللقطة المجدولة <strong>بيانات وصفية فقط</strong> (أعداد الجداول + بصمة) تثبت حالة السحابة لحظتها — ليست ملف استعادة. ملف الاستعادة الكامل هو «تصدير نسخة سحابية» أعلاه، وتجربة الاستعادة الجافة تفحصه بلا كتابة. '
      + (sched.cron ? 'pg_cron مفعّل: اللقطات تُؤخذ خادمياً في موعدها.' : 'لا cron خادمي متاح: الجدولة تتابع الاستحقاق وتنبّهك هنا، واللقطة تؤخذ بضغطة أو عند فتحك الإعدادات وهي مستحقة.') + '</p>'
      + '<p class="text-xs font-extrabold ' + (due.state === 'ok' ? 'text-emerald-700' : due.state === 'off' ? 'text-slate-600' : 'text-rose-700') + '">' + esc(due.text) + '</p>'
      + '<div class="flex flex-wrap gap-2 items-center">'
      + '<select id="tim64-cadence" class="text-xs border border-slate-300 rounded-lg px-2 py-2 bg-white">'
      + '<option value="daily"' + (sched.cadence !== 'weekly' ? ' selected' : '') + '>يومياً</option>'
      + '<option value="weekly"' + (sched.cadence === 'weekly' ? ' selected' : '') + '>أسبوعياً</option></select>'
      + '<label class="text-xs font-bold flex items-center gap-1"><input id="tim64-enabled" type="checkbox"' + (sched.enabled ? ' checked' : '') + ' /> مفعّلة</label>'
      + '<button id="tim64-sched-save" type="button" class="text-xs font-extrabold bg-[#5B63F6] text-white px-4 py-2 rounded-lg">حفظ الجدولة في السحابة</button>'
      + '<button id="tim64-snap-now" type="button" class="text-xs font-bold bg-white border border-slate-300 px-3 py-2 rounded-lg">📸 لقطة الآن</button>'
      + '<button id="tim64-drill" type="button" class="text-xs font-bold bg-white border border-slate-300 px-3 py-2 rounded-lg">🧪 تسجيل تجربة استعادة</button></div>'
      + '<p class="text-[11px] text-slate-600">آخر لقطة: <strong>' + esc(d.last_snapshot_at && B().fmt ? B().fmt(d.last_snapshot_at) : 'لا يوجد بعد')
      + '</strong> · آخر تجربة استعادة مسجلة: <strong>' + esc(d.last_drill_at && B().fmt ? B().fmt(d.last_drill_at) : 'لا يوجد بعد') + '</strong></p>'
      + '<div class="space-y-1"><div class="text-xs font-extrabold text-slate-700">أحدث اللقطات</div>' + snaps + '</div>'
      + (state.msg ? '<p class="text-xs font-bold text-slate-700 bg-amber-50 border border-amber-200 rounded-xl px-3 py-2">' + esc(state.msg) + '</p>' : '');
  }
  function html() {
    if (!B().role || B().role() !== 'Super Admin') return '';
    return '<section id="tim64-errors" dir="rtl" class="tim-gloss-card rounded-2xl border border-slate-200 p-4 mb-4 space-y-3">' + errInner() + '</section>'
      + '<section id="tim64-backup" dir="rtl" class="tim-gloss-card rounded-2xl border border-slate-200 p-4 mb-4 space-y-3">' + bkInner() + '</section>';
  }
  function bind() {
    try {
      if (!B().role || B().role() !== 'Super Admin') return;
      var r = document.getElementById('tim64-err-refresh');
      if (r && !r.dataset.tim64) { r.dataset.tim64 = '1'; r.addEventListener('click', function () { fetchErr(true); }); }
      var save = document.getElementById('tim64-sched-save');
      if (save && !save.dataset.tim64) { save.dataset.tim64 = '1'; save.addEventListener('click', async function () {
        var cad = (document.getElementById('tim64-cadence') || {}).value || 'daily';
        var en = !!(document.getElementById('tim64-enabled') || {}).checked;
        var res = await rpc('tim64_backup_schedule_set', { p_cadence: cad, p_enabled: en });
        state.msg = res.ok ? '✅ حُفظت الجدولة في السحابة وتحققت.' : 'تعذّر الحفظ: ' + (res.error || 'يلزم SQL #57');
        state.bkFetched = false; fetchBk(true); rerender('tim64-backup', bkInner());
      }); }
      var snap = document.getElementById('tim64-snap-now');
      if (snap && !snap.dataset.tim64) { snap.dataset.tim64 = '1'; snap.addEventListener('click', async function () {
        var res = await rpc('tim64_backup_snapshot', { p_kind: 'manual' });
        state.msg = res.ok ? '✅ أُخذت لقطة البيانات الوصفية في السحابة.' : 'تعذّرت اللقطة: ' + (res.error || 'يلزم SQL #57');
        state.bkFetched = false; fetchBk(true); rerender('tim64-backup', bkInner());
      }); }
      var drill = document.getElementById('tim64-drill');
      if (drill && !drill.dataset.tim64) { drill.dataset.tim64 = '1'; drill.addEventListener('click', async function () {
        var res = await rpc('tim64_restore_drill_log', { p_note: 'تجربة استعادة جافة من بطاقة النسخ أعلاه' });
        state.msg = res.ok ? '✅ سُجّلت تجربة الاستعادة في السحابة (تجربة جافة — لا كتابة في جداول التطبيق). شغّل فحص الملف من بطاقة النسخ أعلاه لإتمامها.' : 'تعذّر التسجيل: ' + (res.error || 'يلزم SQL #57');
        state.bkFetched = false; fetchBk(true); rerender('tim64-backup', bkInner());
      }); }
      if (document.getElementById('tim64-errors')) fetchErr(false);
      if (document.getElementById('tim64-backup')) fetchBk(false);
    } catch (e) {}
  }
  window.tim64Infra = { html: html, bind: bind,
    tim64ErrorAlert: tim64ErrorAlert, tim64ErrorTrends: tim64ErrorTrends,
    tim64BackupDue: tim64BackupDue };
})();
