// Bundle 61 communication: unread badges (ann+msg+lectures),
// messaging block/report, announcement scheduling. Failing-first.
const fs = require('fs'); const assert = require('assert');
const app = fs.readFileSync(__dirname + '/tim-app.js', 'utf8');
const idx = fs.readFileSync(__dirname + '/index.html', 'utf8');
const sql = fs.existsSync(__dirname + '/tim_bundle61_communication.sql')
  ? fs.readFileSync(__dirname + '/tim_bundle61_communication.sql', 'utf8') : '';
let n = 0; function t(name, fn) { try { fn(); n++; console.log('ok', name); } catch (e) { console.log('FAIL', name, e.message); process.exitCode = 1; } }
function extract(name) {
  const i = app.indexOf('function ' + name + '('); assert(i >= 0, name + ' missing');
  let d = 0, j = app.indexOf('{', i);
  for (let k = j; k < app.length; k++) { if (app[k] === '{') d++; if (app[k] === '}' && --d === 0) return app.slice(i, k + 1); }
  throw new Error('unbalanced ' + name);
}
t('pure unread: baseline seeds, new counts, seen clears', () => {
  const f = eval('(' + extract('timBundle61Unread61').replace(/^function timBundle61Unread61/, 'function') + ')');
  assert.strictEqual(f([{id:'a'},{id:'b'}], null), 0); // first observation = baseline, no flood
  assert.strictEqual(f([{id:'a'},{id:'b'},{id:'c'}], ['a','b']), 1);
  assert.strictEqual(f([{id:'a'}], ['a']), 0);
  assert.strictEqual(f([], ['a']), 0);
});
t('pure msg unread: mine never, server unread wins', () => {
  const f = eval('(' + extract('timBundle61MsgUnread61').replace(/^function timBundle61MsgUnread61/, 'function') + ')');
  const msgs = [
    {sender_kind:'doctor',sender_ref:'D',unread:true},
    {sender_kind:'doctor',sender_ref:'D',unread:false,read_at:null},
    {sender_kind:'student',sender_ref:'1',unread:true},
    {sender_kind:'rep',sender_ref:'rep',read_at:null}];
  assert.strictEqual(f(msgs, 'student', '1'), 2);
});
t('Aden local time converts UTC+3, invalid refused', () => {
  const f = eval('(' + extract('timBundle61AdenToIso61').replace(/^function timBundle61AdenToIso61/, 'function') + ')');
  assert.strictEqual(f('2026-12-14T09:00'), '2026-12-14T06:00:00.000Z');
  assert.strictEqual(f(''), null); assert.strictEqual(f('junk'), null);
});
t('badges in sidebar: library + portals + dashboard, ann kept', () => {
  ['tim-ann-badge84','tim-lib-badge61','tim-msg-badge61-student','tim-msg-badge61-doctor','tim-msg-badge61-dash']
    .forEach(id => assert(idx.includes('id="' + id + '"'), id));
  assert(app.includes('timBundle61BadgeSync61'));
  assert(app.includes('bundle61Seen')); // per-identity persisted seen
  assert(app.includes('timBundle61Identity61'));
});
t('lecture badge scoped: student own, rep gender, scopeless none', () => {
  assert(app.includes('timBundle61VisibleLectures61'));
  assert(app.includes('timLfOwnGroupItems'));
  assert(app.includes('timFix23TargetLabelInRepScope23'));
});
t('block UI + RPC + honest missing-SQL degrade', () => {
  assert(app.includes('tim_bundle61_block61'));
  assert(app.includes('tim_bundle61_blocks61'));
  assert(app.includes('data-bundle61-block'));
  assert(app.includes('SQL #54'));
  assert(app.includes('blocked')); // error text mapping
});
t('report path intact (existing server queue)', () => {
  assert(app.includes('tim_report_message23'));
  assert(app.includes('tim_list_message_reports23'));
  assert(app.includes('tim_resolve_message_report23'));
});
t('scheduling UI: datetime, Aden label, scheduled panel + cancel', () => {
  assert(app.includes('tim-ann-publish61'));
  assert(app.includes('Asia/Aden') || app.includes('بتوقيت اليمن'));
  assert(app.includes('tim_bundle61_schedule_announcement61'));
  assert(app.includes('tim_bundle61_rep_schedule_announcement61'));
  assert(app.includes('tim_bundle61_list_scheduled61'));
  assert(app.includes('tim_bundle61_cancel_scheduled61'));
  assert(app.includes('data-bundle61-cancel-sched'));
});
t('client hides future announcements (defence in depth)', () => {
  assert(app.includes('publish_at'));
  assert(/publish_at[\s\S]{0,200}Date\.now/.test(app));
});
t('SQL54: publish_at + due filter on all three list RPCs', () => {
  assert(sql.includes('add column if not exists publish_at'));
  ['tim_list_announcements','tim_rep_list_announcements','tim_list_my_announcements']
    .forEach(fn => assert(sql.includes('function public.' + fn), fn));
  assert((sql.match(/coalesce\(a\.publish_at/g) || []).length >= 3);
});
t('SQL54: schedule/list/cancel scoped, NULL-gate bogus refusals', () => {
  ['tim_bundle61_schedule_announcement61','tim_bundle61_rep_schedule_announcement61',
   'tim_bundle61_list_scheduled61','tim_bundle61_cancel_scheduled61']
    .forEach(fn => assert(sql.includes(fn), fn));
  assert(sql.includes("coalesce(v_role, '')"));
  assert(sql.includes('rep_scope'));
  assert(/bogus/.test(sql) && /null/.test(sql));
});
t('SQL54: block table + trigger stops both ways + RPCs', () => {
  assert(sql.includes('tim_message_blocks'));
  assert(sql.includes('create trigger'));
  assert(sql.includes('tim_bundle61_block61'));
  assert(sql.includes('tim_bundle61_blocks61'));
  assert(sql.includes("raise exception 'blocked'") || sql.includes('raise exception using message = \'blocked\''));
  assert(sql.includes('enable row level security'));
});
console.log(n + '/12');
