/* 天枢 Nexus Service Worker：只缓存应用外壳，不缓存任何 API 数据；静态资源网络优先。 */
const CACHE = 'nexus-shell-v4';
const SHELL = [
  './',
  'static/styles.css',
  'static/app.js',
  'manifest.webmanifest',
  'static/icons/icon-192.png',
  'static/icons/icon-512.png',
  'static/icons/apple-touch-icon.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(SHELL)).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;
  // API、SSE 与健康检查一律走网络，不缓存
  if (url.pathname.includes('/api/') || url.pathname.endsWith('/healthz')) return;

  // 网络优先：保证前端更新即时生效；离线时回退到缓存的应用外壳
  event.respondWith(
    fetch(req).then((res) => {
      if (res && res.status === 200 && res.type === 'basic') {
        const copy = res.clone();
        caches.open(CACHE).then((cache) => cache.put(req, copy)).catch(() => {});
      }
      return res;
    }).catch(() => {
      if (req.mode === 'navigate') return caches.match('./').then((r) => r || Response.error());
      return caches.match(req).then((r) => r || Response.error());
    })
  );
});
