// Bundle133 منظّم الكشوف الذكي tests — chaotic real-shaped sheets,
// human scenarios per role. Logic + wiring, not phone proof.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const src = (f) => fs.readFileSync(path.join(__dirname, f), "utf8");
const w = {};
global.window = w;
global.document = { documentElement: { lang: "ar" }, readyState: "complete",
  getElementById: () => null, addEventListener: () => {} };
eval(src("tim-fix133.js"));
const T = w.tim133;

test("messy student sheet: reversed columns, Arabic digits, extra spaces, title row", () => {
  const rows = [
    ["كشف طلاب الدفعة 11 — كلية الطب", "", "", "", ""],
    ["المجموعة العملية", "الجنس", "اسم الطالب", "رقم القيد", "النظري"],
    ["مجموعة ١٧", "أولاد", "  محمد   صادق  منيف ", "٢٧١٢٠٠٣٤", "نظري B"],
    ["3", "بنات", "فاطمة الزهراء", "27120010", "A"],
    ["", "", "", "", ""],
    ["المجموعة العملية", "الجنس", "اسم الطالب", "رقم القيد", "النظري"],
  ];
  const r = T.organize(rows, {});
  assert.equal(r.type, "students");
  assert.equal(r.rows.length, 2);
  const m = r.rows.find((x) => x.reg_id === "27120034");
  assert.equal(m.name, "محمد صادق منيف");
  assert.equal(m.theory, "B"); assert.equal(m.prac, "17"); assert.equal(m.gender, "boys");
  assert.equal(r.stats.blocks, 0);
});

test("duplicate reg for two students blocks both, never silently saves", () => {
  const r = T.organize([
    ["رقم القيد", "الاسم", "النظري", "العملي", "الجنس"],
    ["27121194", "أحمد الأول", "B", "12", "أولاد"],
    ["27121194", "خالد الثاني", "B", "13", "أولاد"],
    ["27120001", "سالم", "B", "12", "أولاد"],
  ], {});
  const dup = r.issues.find((x) => x.code === "dup_reg");
  assert.ok(dup && dup.severity === "block" && dup.lines.length === 2);
  assert.equal(r.rows.filter((x) => x._dupBlock).length, 2);
});

test("problems: no reg, no name, bad group, gender contradiction", () => {
  const r = T.organize([
    ["الاسم", "رقم القيد", "النظري", "العملي", "الجنس"],
    ["بلا رقم", "", "B", "12", "أولاد"],
    ["", "27120002", "B", "12", "أولاد"],
    ["مجموعة غلط", "27120003", "B", "99", "أولاد"],
    ["تناقض", "27120004", "A", "3", "أولاد"],
  ], {});
  const codes = r.issues.map((x) => x.code);
  for (const c of ["no_reg", "no_name", "bad_prac", "gender_theory"])
    assert.ok(codes.includes(c), c);
});

test("compare vs cloud: new/update/unchanged/absent, absent never deleted", () => {
  const existing = [
    { reg_id: "1", name: "قديم", theo_group: "B", prac_group: "12", batch_id72: "b1" },
    { reg_id: "2", name: "ثابت", theo_group: "B", prac_group: "12", batch_id72: "b1" },
    { reg_id: "3", name: "غائب", theo_group: "B", prac_group: "12", batch_id72: "b1" },
  ];
  const r = T.organize([
    ["رقم القيد", "الاسم", "النظري", "العملي"],
    ["1", "جديد الاسم", "B", "17"],
    ["2", "ثابت", "B", "12"],
    ["4", "طالب جديد", "B", "12"],
  ], { existing, scopeBatchId: "b1" });
  assert.equal(r.stats.update, 1);
  assert.equal(r.stats.unchanged, 1);
  assert.equal(r.stats.fresh, 1);
  assert.equal(r.stats.absent, 1);
  assert.ok(r.rows.find((x) => x.reg_id === "1")._diffs.length >= 1);
});

test("same reg in another university/batch is blocked, not overwritten", () => {
  const r = T.organize([
    ["رقم القيد", "الاسم", "النظري", "العملي"],
    ["27120034", "طالب جامعة أخرى", "B", "17"],
  ], { existing: [{ reg_id: "27120034", name: "محمد", batch_id72: "other-uni" }],
       scopeBatchId: "b1" });
  assert.ok(r.issues.some((x) => x.code === "other_scope" && x.severity === "block"));
});

test("results sheet detected, unmatched + bad score blocked", () => {
  const existing = [{ reg_id: "10", name: "أ", batch_id72: "b1" }];
  const r = T.organize([
    ["الدرجة", "المادة", "رقم القيد", "الاسم"],
    ["٨٥", "الفارما", "10", "أ"],
    ["120", "الفارما", "10", "أ"],
    ["70", "الفارما", "999", "غريب"],
  ], { existing, scopeBatchId: "b1" });
  assert.equal(r.type, "results");
  assert.ok(r.issues.some((x) => x.code === "bad_score"));
  assert.ok(r.issues.some((x) => x.code === "unmatched"));
});

test("wide results: one column per subject", () => {
  const r = T.organize([
    ["رقم القيد", "الاسم", "الفارما", "الباثولوجي"],
    ["10", "أحمد", "85", "90"],
  ], { existing: [{ reg_id: "10", name: "أحمد", batch_id72: "b1" }], scopeBatchId: "b1" });
  assert.equal(r.type, "results");
  assert.equal(r.rows.length, 2);
  assert.deepEqual(r.rows.map((x) => x.subject).sort(), ["الباثولوجي", "الفارما"]);
});

test("attendance sheet detected, present/absent normalized", () => {
  const r = T.organize([
    ["رقم القيد", "الاسم", "الحضور"],
    ["10", "أحمد", "حاضر"],
    ["11", "خالد", "غائب"],
    ["12", "سالم", "ربما"],
  ], { existing: [{ reg_id: "10" }, { reg_id: "11" }, { reg_id: "12" }] });
  assert.equal(r.type, "attendance");
  assert.equal(r.rows[0].present, "present");
  assert.ok(r.issues.some((x) => x.code === "no_present"));
});

test("doctors sheet detected by job number/subject", () => {
  const r = T.organize([
    ["اسم الدكتور", "المادة", "رقم الوظيفة"],
    ["د. خالد المؤيد", "الميكروبيولوجي", "555"],
  ], {});
  assert.equal(r.type, "doctors");
  assert.equal(r.rows[0].job, "555");
});

test("paste free text in any order + CSV paste", () => {
  const free = T.withPasteHeader(T.parsePaste("27120034 محمد صادق B 17\nفاطمة 27120010 A 3"));
  const r = T.organize(free, {});
  assert.equal(r.rows.length, 2);
  assert.equal(r.rows.find((x) => x.reg_id === "27120034").prac, "17");
  const csv = T.organize(T.parseDelimited("رقم القيد;الاسم;النظري;العملي\n5;سالم;B;12"), {});
  assert.equal(csv.rows[0].name, "سالم");
});

test("permissions per role: student never, doctor attendance only", () => {
  assert.equal(T.canImport("Student", "students"), false);
  assert.equal(T.canImport("Doctor", "students"), false);
  assert.equal(T.canImport("Doctor", "attendance"), true);
  assert.equal(T.canImport("Representative", "students"), true);
  assert.equal(T.canImport("Representative", "doctors"), false);
  assert.equal(T.canImport("Admin", "doctors"), true);
  assert.equal(T.canImport("Super Admin", "doctors"), true);
  assert.equal(T.canImport("", "students"), false);
});

test("exports: group sheet, blank attendance, reg list", () => {
  const rows = [{ reg_id: "1", name: "أحمد, علي", theory: "B", prac: "17", gender: "boys" }];
  assert.ok(T.exportCsv(rows, "groups").includes('"أحمد, علي"'));
  assert.ok(T.exportCsv(rows, "attendance-blank").includes("حاضر/غائب"));
  assert.ok(T.exportCsv(rows, "regs").includes("رقم القيد"));
});

test("wiring: index loads 133, strip opens organizer, honest OCR/SQL notes", () => {
  const html = src("index.html"), js = src("tim-fix133.js"), s132 = src("tim-fix132.js");
  assert.ok(html.indexOf("tim-fix133.js?v=133") > html.indexOf("tim-fix132.js"));
  assert.ok(s132.includes("act:'organizer'") && s132.includes("__tim133"));
  assert.ok(js.includes("OCR") && js.includes("غير متاحة"));
  assert.ok(js.includes("SQL #133"));
  assert.ok(js.includes("tim_bundle133_import_students"));
  assert.ok(js.includes("tim_save_results") && js.includes("tim_rep_save_attendance"));
  assert.ok(!/position:fixed[^"]*tim133-quick/.test(js));
});

test("SQL133: scoped, rep gender, cross-scope reject, snapshot undo, audit", () => {
  const sql = src("tim_bundle133_roster.sql");
  for (const s of ["tim_bundle133_import_students", "tim_bundle133_undo_import",
    "tim_roster_imports133", "rep_scope", "batch_without_university",
    "snapshot", "verify_failed", "ROSTER_IMPORT133"])
    assert.ok(sql.includes(s), s);
  assert.ok(!/delete from public\.tim_students\s*;/i.test(sql));
});
