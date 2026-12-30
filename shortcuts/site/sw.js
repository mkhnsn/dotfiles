// Keeps the last copy of the site, so it opens without a connection. Online, the network wins.
// The version is a hash of every file, so a new build replaces the copy.
const CACHE = 'sheets-{{version}}';
const FILES = {{files}};

addEventListener('install', e => e.waitUntil((async () => {
  const cache = await caches.open(CACHE);
  await cache.addAll(FILES.map(f => new Request(f, {cache: 'reload'})));
  await skipWaiting();
})()));

addEventListener('activate', e => e.waitUntil((async () => {
  for (const name of await caches.keys()) {
    if (name.startsWith('sheets-') && name !== CACHE) await caches.delete(name);
  }
  await clients.claim();
})()));

addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || !e.request.url.startsWith(registration.scope)) return;
  e.respondWith((async () => {
    try {
      return await fetch(e.request, {cache: 'no-cache'});
    } catch (error) {
      const kept = await caches.match(e.request, {ignoreSearch: true});
      if (kept) return kept;
      if (e.request.mode === 'navigate' && !e.request.url.endsWith('/')) return Response.redirect(e.request.url + '/');
      throw error;
    }
  })());
});
