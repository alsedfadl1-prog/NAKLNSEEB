// Nassib Internal Transport Offline Cache & Background Sync Service Worker (v10)
const CACHE_NAME = 'nassib-transport-cache-v10';
const CORE_URLS = [
  './',
  './index.html',
  './manifest.json',
  './icon-192.png',
  './icon-512.png'
];
const CDN_PRECACHE_URLS = [
  'https://cdn.tailwindcss.com/3.4.17',
  'https://cdn.jsdelivr.net/npm/lucide@0.460.0/dist/umd/lucide.min.js',
  'https://cdn.jsdelivr.net/npm/html2canvas@1.4.1/dist/html2canvas.min.js',
  'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2',
  'https://fonts.googleapis.com/css2?family=Cairo:wght@400;600;700;800;900&display=swap'
];

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    await Promise.allSettled(CORE_URLS.map(u => cache.add(u)));
    await Promise.allSettled(CDN_PRECACHE_URLS.map(async (u) => {
      try {
        const res = await fetch(u, { mode: 'cors' });
        if (res && res.ok) { await cache.put(u, res); return; }
      } catch (e) {}
      try {
        const opaqueRes = await fetch(new Request(u, { mode: 'no-cors' }));
        if (opaqueRes) await cache.put(u, opaqueRes);
      } catch (e) {}
    }));
  })());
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
  if (url.hostname.includes('supabase.co') || url.hostname.includes('onesignal.com')) return;

  // Navigation requests (app shell): Cache-First with silent background refresh (instant in Airplane Mode!)
  if (req.mode === 'navigate' || url.pathname.endsWith('/') || url.pathname.endsWith('/index.html')) {
    event.respondWith((async () => {
      const cache = await caches.open(CACHE_NAME);
      const cached = (await cache.match('./index.html', { ignoreSearch: true }))
        || (await cache.match('./', { ignoreSearch: true }))
        || (await cache.match(req, { ignoreSearch: true }));
      const netPromise = fetch(req).then((res) => {
        if (res && res.ok) {
          cache.put('./index.html', res.clone()).catch(() => {});
          cache.put('./', res.clone()).catch(() => {});
        }
        return res;
      }).catch(() => cached);
      return cached || netPromise;
    })());
    return;
  }

  // Static & CDN assets (Tailwind, Lucide, html2canvas, Supabase SDK, Google Fonts): Cache-First + opaque support
  event.respondWith((async () => {
    const cache = await caches.open(CACHE_NAME);
    const cached = await cache.match(req, { ignoreSearch: false }) || await cache.match(req.url);
    const netPromise = fetch(req).then((res) => {
      if (res && (res.ok || res.type === 'opaque')) {
        cache.put(req, res.clone()).catch(() => {});
      }
      return res;
    }).catch(() => cached);
    return cached || netPromise;
  })());
});

// ===== TRUE BACKGROUND SYNC (Runs even when the app is completely closed!) =====
const BG_SYNC_DB_NAME = 'nassib_bg_sync_db';
const BG_SYNC_DB_VER = 1;

function openBgSyncDbSw() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open(BG_SYNC_DB_NAME, BG_SYNC_DB_VER);
    req.onupgradeneeded = (ev) => {
      const db = ev.target.result;
      if (!db.objectStoreNames.contains('meta')) db.createObjectStore('meta', { keyPath: 'key' });
      if (!db.objectStoreNames.contains('trips')) db.createObjectStore('trips', { keyPath: 'id' });
      if (!db.objectStoreNames.contains('synced')) db.createObjectStore('synced', { keyPath: 'id' });
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

function idbGetAll(db, storeName) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(storeName, 'readonly');
    const req = tx.objectStore(storeName).getAll();
    req.onsuccess = () => resolve(req.result || []);
    req.onerror = () => reject(req.error);
  });
}

function idbGet(db, storeName, key) {
  return new Promise((resolve, reject) => {
    const tx = db.transaction(storeName, 'readonly');
    const req = tx.objectStore(storeName).get(key);
    req.onsuccess = () => resolve(req.result || null);
    req.onerror = () => reject(req.error);
  });
}

async function runBackgroundTripSync() {
  const db = await openBgSyncDbSw();
  const auth = await idbGet(db, 'meta', 'auth');
  const queued = await idbGetAll(db, 'trips');
  if (!queued.length || !auth || !auth.url || !auth.apikey || !auth.accessToken) return;

  let syncedAny = false;
  let failedAny = false;
  for (const item of queued) {
    if (!item || !item.payload) continue;
    const payload = Object.assign({}, item.payload);
    if (!payload.driver_id && auth.uid) payload.driver_id = auth.uid;
    try {
      const res = await fetch(`${auth.url}/rest/v1/trips?on_conflict=id`, {
        method: 'POST',
        headers: {
          'apikey': auth.apikey,
          'Authorization': `Bearer ${auth.accessToken}`,
          'Content-Type': 'application/json',
          'Prefer': 'resolution=merge-duplicates,return=minimal'
        },
        body: JSON.stringify(payload)
      });
      if (res.ok) {
        const tx = db.transaction(['trips', 'synced'], 'readwrite');
        tx.objectStore('trips').delete(item.id);
        tx.objectStore('synced').put({ id: item.id, syncedAt: Date.now() });
        syncedAny = true;
      } else {
        failedAny = true;
      }
    } catch (e) {
      failedAny = true;
    }
  }
  if (syncedAny) {
    const allClients = await self.clients.matchAll({ includeUncontrolled: true });
    allClients.forEach((c) => {
      try { c.postMessage({ type: 'NASSIB_BG_SYNC_DONE' }); } catch (e) {}
    });
  }
  if (failedAny) throw new Error('bg_sync_retry');
}

self.addEventListener('sync', (event) => {
  if (event.tag === 'nassib-bg-sync') {
    event.waitUntil(runBackgroundTripSync());
  }
});
