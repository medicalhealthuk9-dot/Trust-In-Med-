const CACHE_NAME = 'trustinmed-v12';
const ASSETS = ['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png', './pdf.min.js', './pdf.worker.min.js'];

self.addEventListener('message', e => {
  if (e.data && e.data.type === 'SKIP_WAITING') self.skipWaiting();
});

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE_NAME).then(c => c.addAll(ASSETS)));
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
  const isPage = req.mode === 'navigate' || req.destination === 'document' ||
    req.url.endsWith('/') || req.url.endsWith('/index.html') || req.url.endsWith('index.html');
  if (isPage) {
    // Network-first for the app shell so updates and security fixes reach users immediately.
    e.respondWith(
      fetch(req)
        .then(res => {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(c => c.put('./index.html', copy));
          return res;
        })
        .catch(() => caches.match('./index.html'))
    );
    return;
  }
  // Cache-first for static assets, falling back to network — and store
  // successful same-origin responses, so the app shell's local files
  // accumulate on the device and the page can render offline.
  // OFFLINE 2026-12-07: runtime caching for local assets.
  e.respondWith(caches.match(req).then(function (r) {
    if (r) return r;
    return fetch(req).then(function (res) {
      try {
        if (req.method === "GET" && res && res.ok && new URL(req.url).origin === self.location.origin) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(function (c) { c.put(req, copy); });
        }
      } catch (e) {}
      return res;
    });
  }));
});
