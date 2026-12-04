// Nassib Internal Transport Offline Cache Service Worker (v3)
const CACHE_NAME = 'nassib-transport-cache-v7';
const CORE_URLS = ['./', './index.html', './manifest.json', './icon-192.png', './icon-512.png'];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(CORE_URLS)).catch(() => {})
  );
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE_NAME).map((k) => caches.delete(k)))
    )
  );
  self.clients.claim();
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  // Never cache live Supabase API or OneSignal calls
  if (url.hostname.includes('supabase.co') || url.hostname.includes('onesignal.com')) return;

  // For main HTML navigation: Cache-First with silent background refresh (opens instantly even in Airplane Mode!)
  if (req.mode === 'navigate' || url.pathname.endsWith('/') || url.pathname.endsWith('/index.html')) {
    event.respondWith(
      caches.match('./index.html').then((cached) => {
        const netUpdate = fetch(req).then((res) => {
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(CACHE_NAME).then((c) => c.put('./index.html', copy)).catch(() => {});
          }
          return res;
        }).catch(() => cached);
        return cached || netUpdate;
      })
    );
    return;
  }

  // For CDN assets (Supabase JS, Tailwind, Lucide, Fonts): cache-first with background refresh
  event.respondWith(
    caches.match(req).then((cached) => {
      const net = fetch(req).then((res) => {
        if (res && res.ok) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then((c) => c.put(req, copy)).catch(() => {});
        }
        return res;
      }).catch(() => cached);
      return cached || net;
    })
  );
});
