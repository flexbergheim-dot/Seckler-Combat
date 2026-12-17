// Offline-Hülle: immer zuerst das Neueste aus dem Netz, sonst aus dem Speicher
const CACHE = 'seckler-combat-v15';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (e) => e.waitUntil((async () => {
  for (const key of await caches.keys()) if (key !== CACHE) await caches.delete(key);
  await self.clients.claim();
})()));

self.addEventListener('fetch', (e) => {
  const req = e.request;
  const url = new URL(req.url);
  if (req.method !== 'GET' || url.origin !== location.origin) return;
  e.respondWith((async () => {
    try {
      // "no-cache": immer beim Server nachfragen, damit Updates sofort ankommen
      let res = await fetch(url.href, { cache: 'no-cache', credentials: 'same-origin' });
      if (res.redirected) {
        res = new Response(await res.blob(), { status: res.status, statusText: res.statusText, headers: res.headers });
      }
      if (res.ok) {
        const copy = res.clone();
        caches.open(CACHE).then((c) => c.put(req, copy)).catch(() => {});
      }
      return res;
    } catch (err) {
      const hit = await caches.match(req);
      if (hit) return hit;
      throw err;
    }
  })());
});
