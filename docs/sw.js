const SHELL_CACHE = "ktl-shell-v1";
const RUNTIME_CACHE = "ktl-runtime-2.60.0";

self.addEventListener("install", (ev) => {
  ev.waitUntil(
    caches.open(SHELL_CACHE).then((c) => c.addAll(["./", "./index.html"])).catch(() => {})
  );
  self.skipWaiting();
});

self.addEventListener("activate", (ev) => {
  ev.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(
        keys
          .filter((k) => k !== SHELL_CACHE && k !== RUNTIME_CACHE && k !== "ktl-riv-chunks-v1")
          .map((k) => caches.delete(k))
      )
    )
  );
  self.clients.claim();
});

self.addEventListener("fetch", (ev) => {
  if (ev.request.method !== "GET") return;
  const url = new URL(ev.request.url);

  // Cache-first forever for pinned Rive WebGL2 runtime JS + WASM assets
  if (
    url.hostname === "unpkg.com" &&
    url.pathname.startsWith("/@rive-app/webgl2@2.60.0/")
  ) {
    ev.respondWith(
      caches.open(RUNTIME_CACHE).then(async (cache) => {
        const hit = await cache.match(ev.request);
        if (hit) return hit;
        const res = await fetch(ev.request);
        if (res && (res.ok || res.type === "opaque")) {
          cache.put(ev.request, res.clone()).catch(() => {});
        }
        return res;
      })
    );
    return;
  }

  // Let page's CacheStorage chunk loader handle riv-manifest.json and chunks/* directly
  if (url.origin !== self.location.origin) return;
  if (
    url.pathname.endsWith("/riv-manifest.json") ||
    url.pathname.includes("/chunks/") ||
    url.pathname.endsWith("/horror.riv")
  ) {
    return;
  }

  // Network-first for HTML shell (always gets latest code; falls back to offline cache)
  if (ev.request.mode === "navigate" || url.pathname.endsWith("/") || url.pathname.endsWith("/index.html")) {
    ev.respondWith(
      fetch(ev.request)
        .then((res) => {
          if (res && res.ok) {
            const copy = res.clone();
            caches.open(SHELL_CACHE).then((c) => c.put(ev.request, copy)).catch(() => {});
          }
          return res;
        })
        .catch(() => caches.match(ev.request).then((m) => m || caches.match("./index.html")))
    );
  }
});
