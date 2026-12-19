// Service worker for the installable dashboard.
//
// It exists so the dashboard can be installed as an app and opens to its own
// shell when the tailnet is unreachable. It caches the app shell only — never
// health data. Every API and admin request goes straight to the network and is
// never written to Cache Storage, so signing out or revoking a token leaves
// nothing readable behind on disk.
//
// Copied verbatim from public/ into the build, so it cannot read Vite's base:
// the scope it was registered with (/health-app/) is the source of truth.

const VERSION = 'v1'
const CACHE = `health-dashboard-${VERSION}`
const SCOPE = new URL(self.registration.scope)
const BASE = SCOPE.pathname // "/health-app/"
const SHELL = `${BASE}index.html`

// Paths under the scope that must never be served from, or stored in, a cache.
const NETWORK_ONLY = [`${BASE}v1/`, `${BASE}admin/`, `${BASE}static/`]

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => cache.addAll([SHELL, `${BASE}favicon.svg`, `${BASE}manifest.json`]))
      .then(() => self.skipWaiting()),
  )
})

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys.filter((k) => k.startsWith('health-dashboard-') && k !== CACHE).map((k) => caches.delete(k)),
      ))
      .then(() => self.clients.claim()),
  )
})

self.addEventListener('fetch', (event) => {
  const req = event.request
  if (req.method !== 'GET') return
  const url = new URL(req.url)
  if (url.origin !== SCOPE.origin || !url.pathname.startsWith(BASE)) return
  if (NETWORK_ONLY.some((p) => url.pathname.startsWith(p))) return

  // Pages: always try the network so a redeploy shows up on the next open,
  // and fall back to the cached shell only when the server can't be reached.
  if (req.mode === 'navigate') {
    event.respondWith(
      fetch(req)
        .then((res) => {
          if (res.ok) {
            const copy = res.clone()
            caches.open(CACHE).then((c) => c.put(SHELL, copy))
          }
          return res
        })
        .catch(() => caches.match(SHELL)),
    )
    return
  }

  // Hashed build output never changes under the same name: cache first.
  if (url.pathname.startsWith(`${BASE}assets/`)) {
    event.respondWith(
      caches.match(req).then((hit) => hit || fetch(req).then((res) => {
        if (res.ok) {
          const copy = res.clone()
          caches.open(CACHE).then((c) => c.put(req, copy))
        }
        return res
      })),
    )
    return
  }

  // Icons, favicon, manifest: serve the cached copy, refresh it behind.
  event.respondWith(
    caches.match(req).then((hit) => {
      const net = fetch(req).then((res) => {
        if (res.ok) {
          const copy = res.clone()
          caches.open(CACHE).then((c) => c.put(req, copy))
        }
        return res
      })
      if (!hit) return net
      net.catch(() => {}) // offline: the cached copy is enough
      return hit
    }),
  )
})
