// Bundle 62 learning: mixed quiz types + mixed prac/theo scope,
// question bank reuse, in-PDF search (scoped). Failing-first.
const fs = require('fs'); const assert = require('assert');
const app = fs.readFileSync(__dirname + '/tim-app.js', 'utf8');
const sql = fs.existsSync(__dirname + '/tim_bundle62_learning.sql')
  ? fs.readFileSync(__dirname + '/tim_bundle62_learning.sql', 'utf8') : '';
let n = 0; function t(name, fn) { try { fn(); n++; console.log('ok', name); } catch (e) { console.log('FAIL', name, e.message); process.exitCode = 1; } }
function extract(name) {
  const i = app.indexOf('function ' + name + '('); assert(i >= 0, name + ' missing');
  let d = 0, j = app.indexOf('{', i);
  for (let k = j; k < app.length; k++) { if (app[k] === '{') d++; if (app[k] === '}' && --d === 0) return app.slice(i, k + 1); }
  throw new Error('unbalanced ' + name);
}
function pure(name) { return eval('(' + extract(name).replace(new RegExp('^function ' + name), 'function') + ')'); }

t('mixed scope canon: prac+theo tokens canonical, invalid refused', () => {
  const f = pure('timBundle62ScopeCanon62');
  assert.deepStrictEqual(f('mixed', 'tB,p09,p5,p5'), { ok: true, kind: 'mixed', value: 'p5,p9,tB', tokens: ['p5', 'p9', 'tB'] });
  assert.strictEqual(f('mixed', 'p5').ok, true);
  assert.strictEqual(f('mixed', 'x1').ok, false);
  assert.strictEqual(f('mixed', '').ok, false);
  assert.strictEqual(f('mixed', 'p20').ok, false);
});
t('mixed scope in rep gender: every token own gender', () => {
    const f = eval('(function(){' + extract('timBundle62ScopeCanon62') + ' return ' + extract('timBundle62ScopeInRep62').replace(/^function timBundle62ScopeInRep62/, 'function') + ';})()');
  assert.strictEqual(f('p10,p17,tB', 'boys'), true);
  assert.strictEqual(f('p10,tA', 'boys'), false);
  assert.strictEqual(f('p1,tA', 'girls'), true);
  assert.strictEqual(f('p10,tB', ''), false);
});
t('question types valid: mcq/tf/multi, traps refused', () => {
  const f = pure('timBundle62QuestionValid62');
  assert.strictEqual(f({ type: 'mcq', q: 'x', choices: ['a','b','c','d'], answer: 2 }).ok, true);
  assert.strictEqual(f({ type: 'tf', q: 'x', choices: ['صح','خطأ'], answer: 0 }).ok, true);
  assert.strictEqual(f({ type: 'tf', q: 'x', choices: ['a','b','c','d'], answer: 0 }).ok, false);
  assert.strictEqual(f({ type: 'multi', q: 'x', choices: ['a','b','c','d'], answers: [0,2] }).ok, true);
  assert.strictEqual(f({ type: 'multi', q: 'x', choices: ['a','b','c','d'], answers: [] }).ok, false);
  assert.strictEqual(f({ type: 'multi', q: 'x', choices: ['a','b','c','d'], answers: [0,1,2,3] }).ok, false);
  assert.strictEqual(f({ q: 'x', choices: ['a','b','c','d'], answer: 1 }).ok, true); // legacy = mcq
});
t('grading: multi exact set only, tf/mcq single', () => {
  const f = pure('timBundle62Grade62');
  assert.strictEqual(f({ type: 'multi', answers: [0,2] }, [2,0]), true);
  assert.strictEqual(f({ type: 'multi', answers: [0,2] }, [0]), false);
  assert.strictEqual(f({ type: 'multi', answers: [0,2] }, [0,1,2]), false);
  assert.strictEqual(f({ type: 'tf', answer: 1 }, 1), true);
  assert.strictEqual(f({ answer: 3 }, 2), false);
});
t('pdf snippet: finds term with context, case-insensitive, absent empty', () => {
  const f = pure('timBundle62PdfSnippet62');
  const s = f('The Heart pumps blood. heart failure is common.', 'HEART', 20);
  assert(s && s.toLowerCase().includes('heart'));
  assert.strictEqual(f('abc', 'zzz', 20), '');
  assert.strictEqual(f('', 'a', 20), '');
});
t('quiz UI: type select, mixed scope allowed, bank save/list/insert', () => {
  assert(app.includes('data-fix12-cq-type'));
  assert(app.includes('tim_bundle62_bank_save62'));
  assert(app.includes('tim_bundle62_bank_list62'));
  assert(app.includes('data-bundle62-bank-insert'));
  assert(!app.includes('خلط عملي مع نظري مرفوض'));
});
t('student UI: multi checkboxes, answers array submit', () => {
  assert(app.includes('"checkbox" : "radio"') && app.includes('name="tim-fix12-q-'));
  assert(app.includes('answers'));
});
t('pdf search UI scoped to visible library files only', () => {
  assert(app.includes('tim-c3-pdf-q'));
  assert(app.includes('timBundle62PdfSearch62'));
  assert(app.includes('timLfOwnGroupItems'));
});
t('SQL55: mixed scope + types + bank table/RPCs + bogus refusals', () => {
  assert(sql.includes('tim_question_bank'));
  ['tim_bundle62_bank_save62','tim_bundle62_bank_list62','tim_bundle62_bank_delete62']
    .forEach(fn => assert(sql.includes('function public.' + fn), fn));
  assert(sql.includes("'mixed'"));
  assert(sql.includes('bogus'));
  assert(/coalesce\(/.test(sql));
});
console.log(n + ' tests');
