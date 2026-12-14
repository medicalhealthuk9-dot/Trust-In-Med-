// Bundle A3 — CSP + SRI + security headers (2026-12-13).
// Simulation only — never phone proof. Live header check is curl.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const crypto = require("node:crypto");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const vercel = JSON.parse(fs.readFileSync(path.join(__dirname, "vercel.json"), "utf8"));
const headers = {};
for (const rule of vercel.headers || []) for (const h of rule.headers || []) headers[h.key.toLowerCase()] = h.value;
const csp = headers["content-security-policy"] || "";
const directives = {};
for (const part of csp.split(";")) {
  const t = part.trim().split(/\s+/).filter(Boolean);
  if (t.length) directives[t[0]] = t.slice(1);
}
function extractFn(name) {
  let i = html.indexOf("function " + name + "(");
  if (i >= 6 && html.slice(i - 6, i) === "async ") i -= 6;
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
const SRI_RE = /^sha384-[A-Za-z0-9+/]{64}$/;

test("a3-1 enforced CSP present (not report-only) with locked-down core directives", () => {
  assert.ok(csp, "Content-Security-Policy header exists");
  assert.equal(headers["content-security-policy-report-only"], undefined);
  assert.deepEqual(directives["default-src"], ["'self'"]);
  assert.deepEqual(directives["object-src"], ["'none'"]);
  assert.deepEqual(directives["base-uri"], ["'self'"]);
  assert.deepEqual(directives["form-action"], ["'self'"]);
  assert.deepEqual(directives["frame-ancestors"], ["'none'"]);
  assert.deepEqual(directives["manifest-src"], ["'self'"]);
});

test("a3-2 script-src: no wildcard, no unsafe-eval, only known CDN/Google hosts, NO unsafe-inline (step 52 external app)", () => {
  const s = directives["script-src"] || [];
  assert.ok(!s.includes("*") && !s.some((x) => x.includes("*")), "no wildcard in script-src: " + s.join(" "));
  assert.ok(!s.includes("'unsafe-eval'"), "no unsafe-eval");
  // Step 52: app external same-origin; Tailwind vendored local.
  assert.ok(!s.includes("'unsafe-inline'") && s.includes("'self'"), 'step52');
  for (const h of ["https://unpkg.com", "https://cdn.jsdelivr.net",
    "https://cdnjs.cloudflare.com", "https://accounts.google.com"]) assert.ok(s.includes(h), h);
});

test("a3-3 connect-src locked to Supabase (https+wss), CDNs, GitHub API, Google — no wildcard https:", () => {
  const c = directives["connect-src"] || [];
  assert.ok(!c.includes("https:") && !c.includes("*"), "connect-src must not be open: " + c.join(" "));
  for (const h of ["'self'", "https://*.supabase.co", "wss://*.supabase.co", "https://accounts.google.com",
    "https://api.github.com", "https://raw.githubusercontent.com", "https://*.github.io",
    "https://cdn.jsdelivr.net", "https://cdnjs.cloudflare.com", "https://unpkg.com"])
    assert.ok(c.includes(h), h);
});

test("a3-4 style/font/img/media/worker/frame directives cover fonts, blob PDF viewer, pdf.js worker", () => {
  assert.ok(directives["style-src"].includes("https://fonts.googleapis.com"));
  assert.ok(directives["style-src-elem"].includes("'unsafe-inline'"), "Bundle64 split: elem unsafe-inline (Tailwind runtime)");
  assert.ok(directives["style-src-attr"].includes("'unsafe-inline'"), "Bundle64 split: attr unsafe-inline (dynamic style=)");
  assert.ok(directives["font-src"].includes("https://fonts.gstatic.com"));
  for (const d of ["img-src", "media-src"]) {
    assert.ok(directives[d].includes("data:") && directives[d].includes("blob:"), d);
  }
  const w = directives["worker-src"] || [];
  assert.ok(w.includes("'self'") && w.includes("blob:"), "same-origin + blob worker");
  for (const h of ["https://cdnjs.cloudflare.com", "https://cdn.jsdelivr.net", "https://unpkg.com"]) assert.ok(w.includes(h), h);
  const f = directives["frame-src"] || [];
  assert.ok(f.includes("blob:") && f.includes("https://accounts.google.com"), "blob PDF iframe + Google");
});

test("a3-5 companion security headers present and sane", () => {
  assert.equal(headers["x-content-type-options"], "nosniff");
  assert.equal(headers["referrer-policy"], "strict-origin-when-cross-origin");
  assert.equal(headers["x-frame-options"], "DENY");
  assert.match(headers["strict-transport-security"] || "", /max-age=\d{7,}/);
  assert.match(headers["strict-transport-security"] || "", /includeSubDomains/);
  const pp = headers["permissions-policy"] || "";
  for (const p of ["camera=(self)", "microphone=(self)", "geolocation=()", "payment=()"]) assert.ok(pp.includes(p), p);
  assert.ok(!pp.includes("fullscreen=()"), "PDF viewer fullscreen must stay allowed");
  assert.equal(headers["cross-origin-opener-policy"], "same-origin-allow-popups");
});

test("a3-6 no resource host in index.html/sw.js is missing from CSP (navigation-only hosts excluded)", () => {
  const navOnly = new Set(["schema.org", "t.me", "github.com", "vercel.com", "supabase.com",
    "app.netlify.com", "trust-in-med.vercel.app", "xxxx.supabase.co", "www.w3.org"]);
  const hosts = new Set();
  for (const src of [html, sw]) {
    for (const m of src.matchAll(/https:\/\/([a-z0-9.-]+)/gi)) hosts.add(m[1].toLowerCase());
  }
  const cspText = csp;
  for (const host of hosts) {
    if (navOnly.has(host)) continue;
    const covered = cspText.includes("https://" + host) ||
      (host.endsWith(".supabase.co") && cspText.includes("https://*.supabase.co")) ||
      (host.endsWith(".github.io") && cspText.includes("https://*.github.io"));
    assert.ok(covered, "host missing from CSP: " + host);
  }
});

test("a3-7 SRI: Lucide static tag pinned; Tailwind/fonts documented no-SRI (no CORS / UA-varying CSS)", () => {
  const lucide = html.match(/<script[^>]*unpkg\.com\/lucide@0\.460\.0[^>]*>/);
  assert.ok(lucide, "lucide tag");
  const integ = lucide[0].match(/integrity="([^"]+)"/);
  assert.ok(integ && SRI_RE.test(integ[1]), "lucide integrity sha384 format");
  assert.match(lucide[0], /crossorigin="anonymous"/);
  // Step 52: Tailwind 3.4.17 vendored same-origin (was CDN, no ACAO).
  assert.match(html, /<script src="\/tim-tailwind\.js"><\/script>/, "tailwind local");
  assert.ok(!html.includes("cdn.tailwindcss.com"), "no tailwind CDN");
  const fonts = html.match(/<link[^>]*fonts\.googleapis\.com[^>]*>/);
  assert.ok(fonts && !/integrity=/.test(fonts[0]), "fonts CSS is UA-varying, no SRI");
});

test("a3-8 dynamic SRI: loadScriptOnce applies integrity+crossorigin; Supabase/xlsx call sites pass pins", () => {
  const fn = extractFn("loadScriptOnce");
  assert.match(fn, /integrity/);
  assert.match(fn, /crossOrigin\s*=\s*["']anonymous["']/);
  const pins = html.match(/TIM_SRI_A3\s*=\s*\{[^}]+\}/);
  assert.ok(pins, "TIM_SRI_A3 pins object");
  for (const key of ["supabase", "xlsx", "pdf", "worker"]) {
    const m = pins[0].match(new RegExp(key + "\\s*:\\s*\"(sha384-[^\"]+)\""));
    assert.ok(m && SRI_RE.test(m[1]), key + " pin format");
  }
  assert.equal((html.match(/loadScriptOnce\("https:\/\/cdn\.jsdelivr\.net\/npm\/@supabase[^)]*TIM_SRI_A3\.supabase/g) || []).length, 2);
  assert.match(html, /loadScriptOnce\("https:\/\/cdn\.jsdelivr\.net\/npm\/xlsx[^)]*TIM_SRI_A3\.xlsx/);
});

test("a3-9 fetch-and-eval loaders hash-verify pdf.js/worker/xlsx text before eval (cache + network)", () => {
  assert.match(extractFn("timLfLoadPdfText86"), /timA3VerifyTextHash/);
  assert.match(html, /timA3VerifyTextHash\([^)]*TIM_SRI_A3\.xlsx/);
  assert.match(html, /timA3VerifyTextHash\([^)]*kind === "worker" \? TIM_SRI_A3\.worker : TIM_SRI_A3\.pdf/);
});

test("a3-10 timA3VerifyTextHash: true for matching, false for tampered, false without SubtleCrypto (Fix 51 fail-closed)", async () => {
  const text = "hello trust in med";
  const good = "sha384-" + crypto.createHash("sha384").update(text, "utf8").digest("base64");
  const ctx = { console, TextEncoder, crypto: crypto.webcrypto, btoa: (s) => Buffer.from(s, "binary").toString("base64") };
  vm.createContext(ctx);
  vm.runInContext(extractFn("timA3VerifyTextHash"), ctx);
  assert.equal(await ctx.timA3VerifyTextHash(text, good), true);
  assert.equal(await ctx.timA3VerifyTextHash(text + "x", good), false);
  const ctx2 = { console, TextEncoder, crypto: {}, btoa: ctx.btoa };
  vm.createContext(ctx2);
  vm.runInContext(extractFn("timA3VerifyTextHash"), ctx2);
  assert.equal(await ctx2.timA3VerifyTextHash(text, good), false, "no subtle -> false (Fix 51 fail-closed)");
});

test("a3-11 SW precaches SRI shell in CORS mode (opaque cache would fail SRI) and build ids match", () => {
  assert.match(sw, /CDN_SHELL_CORS/);
  assert.match(sw, /mode:\s*'cors'/);
  assert.ok(sw.includes("lucide@0.460.0") && sw.includes("supabase-js@2.45.4"));
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"), "sw build == app build");
});
