// TRUST IN MED service worker — FIX 23 cell 88.
// Cache name is versioned per build (bumped with TIM_BUILD_ID on
// every ship), so asset updates can never serve stale forever.
// The CDN shell (Tailwind/Lucide/Supabase/fonts) is cached too:
// offline the app renders styled and iconed, not bare HTML.
const TIM_SW_BUILD = 'b135zoomfix01';
const CACHE_NAME = 'trustinmed-' + TIM_SW_BUILD;
const ASSETS = ['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png', './tim-app.js', './tim-boot.js', './tim-print.js', './tim-a11y66.js?v=107', './tim-push67.js?v=128', './tim-control68.js', './tim-study69.js', './tim-cards70.js', './tim-integrate71.js', './tim-roadmap75.js?v=79', './tim-batch76.js?v=79', './tim-audit77.js?v=79', './tim-global78.js?v=79', './tim-organize74.js?v=107', './tim-walk84.js?v=107', './tim-preview87.js?v=87', './tim-affairs89.js?v=104', './tim-cells94.js?v=94', './tim-cells95.js?v=95', './tim-cells96.js?v=96', './tim-update97.js?v=118', './tim-walk99.js?v=107', './tim-fix103.js?v=112', './tim-fix104.js?v=112', './tim-cells105.js?v=105', './tim-fix106.js?v=107', './tim-cells108.js?v=108', './tim-cells109.js?v=109', './tim-cells110.js?v=110', './tim-lang111.js?v=112', './tim-tenant72.js?v=79', './tim-tailwind.js', './tim-style.css', './pdf.min.js', './pdf.worker.min.js'];
const CDN_SHELL = [
  'https://fonts.googleapis.com/css2?family=Cairo:wght@400;600;700;800&family=Inter:wght@400;600;700&display=swap'
];
// A3: SRI-pinned shell scripts must be precached in CORS mode — an
// opaque cached response returned to an integrity+crossorigin
// request fails the SRI/CORS check and the script never runs.
const CDN_SHELL_CORS = [
  'https://unpkg.com/lucide@0.460.0/dist/umd/lucide.min.js',
  'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/dist/umd/supabase.min.js'
];
const CDN_HOSTS = ['unpkg.com', 'cdn.jsdelivr.net', 'cdnjs.cloudflare.com', 'fonts.googleapis.com', 'fonts.gstatic.com'];

self.addEventListener('message', e => {
  if (e.data && e.data.type === 'SKIP_WAITING') self.skipWaiting();
});

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil((async () => {
    const c = await caches.open(CACHE_NAME);
    // FIX 51: tolerant install — one missing asset never blocks
    // the worker; only ok responses enter the shell cache.
    await Promise.allSettled(ASSETS.map(u =>
      fetch(u, { cache: 'reload' }).then(res => { if (res && res.ok) return c.put(u, res); }).catch(() => {})));
    // CDN shell: best-effort precache (opaque responses cached too);
    // a CDN outage at install must never block the worker.
    await Promise.allSettled(CDN_SHELL.map(u =>
      fetch(u, { mode: 'no-cors' }).then(res => c.put(u, res)).catch(() => {})));
    await Promise.allSettled(CDN_SHELL_CORS.map(u =>
      fetch(u, { mode: 'cors' }).then(res => { if (res && res.ok) return c.put(u, res); }).catch(() => {})));
  })());
});

self.addEventListener('activate', e => {
  e.waitUntil(
    caches.keys()
      .then(keys => Promise.all(keys.filter(k => k !== CACHE_NAME).map(k => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  const isPage = req.mode === 'navigate' || req.destination === 'document' ||
    url.pathname.endsWith('/') || url.pathname.endsWith('/index.html');
  if (isPage && url.origin === self.location.origin) {
    // Network-first for the app shell so updates and security
    // fixes reach users immediately; cache = offline saved page.
    e.respondWith(
      fetch(req)
        .then(res => {
          // FIX 51: cache the shell only on an ok root/index response.
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(CACHE_NAME).then(c => c.put('./index.html', copy));
          }
          return res;
        })
        .catch(() => caches.match('./index.html'))
    );
    return;
  }
  const isScript = req.destination === 'script' || req.destination === 'style' || /\.(js|css)$/.test(url.pathname);
  if (isScript && url.origin === self.location.origin) {
    // Bundle79 network-first JS/CSS: phone sees new build immediately, cache only offline.
    e.respondWith(fetch(req).then(res=>{if(res&&res.ok){const c=res.clone();caches.open(CACHE_NAME).then(x=>x.put(req,c));}return res;}).catch(()=>caches.match(req,{ignoreSearch:true})));
    return;
  }
  const cacheable = url.origin === self.location.origin || CDN_HOSTS.indexOf(url.hostname) !== -1;
  if (!cacheable) return; // Supabase/API traffic: network only, never cached
  // Stale-while-revalidate: instant offline shell, assets refresh
  // in the background (no more cache-first-forever staleness).
  e.respondWith(caches.open(CACHE_NAME).then(async c => {
    const hit = await c.match(req);
    const refresh = fetch(req).then(res => {
      if (res && (res.ok || res.type === 'opaque')) c.put(req, res.clone());
      return res;
    }).catch(() => null);
    if (hit) { e.waitUntil(refresh); return hit; }
    const res = await refresh;
    if (res) return res;
    // Offline and uncached: honest failure, never a fake asset.
    return new Response('', { status: 504, statusText: 'offline-uncached' });
  }));
});

self.addEventListener('push', e => {
  let d = { title: 'Trust in Med', body: 'لديك تحديث جديد' };
  try { if (e.data) d = Object.assign(d, e.data.json()); } catch (err) {}
  e.waitUntil(self.registration.showNotification(d.title, { body: d.body, icon: './icon-192.png', dir: 'rtl', lang: 'ar', data: { url: d.url || './' } }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  let url=(e.notification.data&&e.notification.data.url)||'./'; try{const u=new URL(url,self.location.origin); url=u.origin===self.location.origin?u.href:self.location.origin+'/';}catch(_){url='./';}
  e.waitUntil(clients.matchAll({ type: 'window', includeUncontrolled: true }).then(cs => {
    for (const c of cs) { if ('focus' in c) return c.focus(); }
    return clients.openWindow(url);
  }));
});
