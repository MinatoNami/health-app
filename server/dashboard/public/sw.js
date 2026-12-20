// Service worker for the installable dashboard.
//
// It exists so the dashboard can be installed as an app and opens to its own
// shell when the tailnet is unreachable. It caches the app shell only — never
// health data. Only an allowlist of shell URLs (the page, hashed build output,
// icons and the manifest) is ever read from or written to Cache Storage; every
// other request, including the API and admin and any encoded spelling of them,
// goes straight to the network. Signing out or revoking a token therefore
// leaves nothing readable behind on disk.
//
// Copied verbatim from public/ into the build, so it cannot read Vite's base:
// the scope it was registered with (/health-app/) is the source of truth.

const VERSION = 'v2'
const CACHE = `health-dashboard-${VERSION}`
const SCOPE = new URL(self.registration.scope)
const BASE = SCOPE.pathname // "/health-app/"
const SHELL = `${BASE}index.html`

// What may be cached, matched against the raw (still percent-encoded) path. The
// character classes exclude "%" and "/" on purpose: nginx decodes the path
// before routing, so /health-app/%61dmin/ reaches Django, and it must not match
// here. Anything that matches nothing is not intercepted at all.
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
const ASSET_RE = new RegExp(`^${escapeRe(BASE)}assets/[A-Za-z0-9._-]+$`)
const STATIC_RE = new RegExp(
  `^${escapeRe(BASE)}(favicon\\.svg|manifest\\.json|apple-touch-icon\\.png|icons/[A-Za-z0-9._-]+\\.png)$`,
)

// The cache key for a path, or null when the path must never be cached.
function keyFor(pathname) {
  if (pathname === BASE || pathname === SHELL) return SHELL
  if (ASSET_RE.test(pathname) || STATIC_RE.test(pathname)) return pathname
  return null
}

// A response is stored only if it is a plain, same-origin 200 for the URL that
// was asked for: no redirect (a login bounce would otherwise be stored as the
// shell), and the shell must really be HTML.
function storable(res, key) {
  if (!res.ok || res.redirected || res.type !== 'basic') return false
  if (keyFor(new URL(res.url).pathname) !== key) return false
  const isHtml = (res.headers.get('content-type') || '').includes('text/html')
  // Only the shell is HTML. A SPA fallback (a missing /assets/ file answered with
  // index.html at the same URL) must not be stored as a script or icon.
  return key === SHELL ? isHtml : !isHtml
}

function put(key, res) {
  return caches.open(CACHE).then((c) => c.put(key, res))
}

// Fetch, and store a good response. The write is tied to the event so the
// worker is not stopped before it lands; a failed write never breaks the page.
function fetchAndStore(event, req, key) {
  return fetch(req).then((res) => {
    if (storable(res, key)) event.waitUntil(put(key, res.clone()).catch(() => {}))
    return res
  })
}

self.addEventListener('install', (event) => {
  // The worker registers after the page has loaded, so the page's own scripts
  // and styles never pass through fetch(); precache.json (written by the build)
  // names them so a first visit is fully usable offline.
  event.waitUntil((async () => {
    // Fetch the shell first and bind the list to it: during a deploy the HTML
    // and precache.json can come from different builds, and activating with a
    // shell whose entry assets are not cached would open blank offline.
    const shellRes = await fetch(SHELL, { cache: 'reload' })
    if (!storable(shellRes, SHELL)) throw new Error(`not cacheable: ${SHELL}`)
    const html = await shellRes.clone().text()
    const list = await fetch(`${BASE}precache.json`, { cache: 'reload' }).then((r) => {
      if (!r.ok) throw new Error(`precache.json: ${r.status}`)
      return r.json()
    })
    const keys = new Set()
    for (const f of list) {
      const key = keyFor(`${BASE}${f}`)
      if (key && key !== SHELL) keys.add(key)
    }
    // Every asset the shell references must be in the list; otherwise the two
    // are from different builds. Fail so the install is retried.
    const refs = html.match(new RegExp(`${escapeRe(BASE)}assets/[A-Za-z0-9._-]+`, 'g')) || []
    for (const ref of refs) {
      if (!keys.has(ref)) throw new Error(`shell/precache mismatch: ${ref}`)
    }
    const cache = await caches.open(CACHE)
    await Promise.all([...keys].map(async (key) => {
      const res = await fetch(key, { cache: 'reload' })
      if (!storable(res, key)) throw new Error(`not cacheable: ${key}`)
      await cache.put(key, res)
    }))
    await cache.put(SHELL, shellRes)
    await self.skipWaiting()
  })())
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
  if (url.origin !== SCOPE.origin) return
  const key = keyFor(url.pathname)
  if (!key) return // not on the allowlist: the browser handles it, nothing is cached

  // Pages: always try the network so a redeploy shows up on the next open,
  // and fall back to the cached shell only when the server can't be reached.
  if (req.mode === 'navigate') {
    event.respondWith(fetchAndStore(event, req, key).catch(() => caches.match(SHELL)))
    return
  }

  // Hashed build output never changes under the same name: cache first.
  if (ASSET_RE.test(url.pathname)) {
    event.respondWith(caches.match(key).then((hit) => hit || fetchAndStore(event, req, key)))
    return
  }

  // Icons, favicon, manifest: serve the cached copy, refresh it behind.
  event.respondWith(caches.match(key).then((hit) => {
    const net = fetchAndStore(event, req, key)
    if (!hit) return net
    event.waitUntil(net.catch(() => {})) // offline: the cached copy is enough
    return hit
  }))
})
