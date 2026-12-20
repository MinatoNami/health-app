// Runs public/sw.js in a vm sandbox with a fake Cache Storage and fetch.
// `npm test` (node --test), no dependencies.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

const SRC = readFileSync(new URL('../public/sw.js', import.meta.url), 'utf8')
const ORIGIN = 'https://host.test'
const BASE = '/health-app/'

function res(path, { type = 'basic', redirected = false, ok = true, ct = 'text/html', url } = {}) {
  const r = {
    ok, type, redirected, url: url || ORIGIN + path,
    headers: { get: (h) => (h.toLowerCase() === 'content-type' ? ct : null) },
    path,
  }
  r.clone = () => ({ ...r })
  r.json = async () => r.body
  r.text = async () => r.html || ''
  return r
}

function setup(routes) {
  const store = new Map() // cache name -> Map(key -> response)
  const listeners = {}
  const fetched = []
  const hooks = {} // putGate: promise to await before a write; putFail: make writes throw
  const sandbox = {
    URL,
    console,
    Promise,
    self: {
      registration: { scope: `${ORIGIN}${BASE}` },
      addEventListener: (n, f) => { listeners[n] = f },
      skipWaiting: async () => {},
      clients: { claim: async () => {} },
    },
    caches: {
      open: async (name) => {
        if (!store.has(name)) store.set(name, new Map())
        const m = store.get(name)
        return {
          put: async (k, v) => {
            if (hooks.putGate) await hooks.putGate
            if (hooks.putFail) throw new Error('quota')
            m.set(String(k), v)
          },
        }
      },
      match: async (k) => {
        for (const m of store.values()) if (m.has(String(k))) return m.get(String(k))
        return undefined
      },
      keys: async () => [...store.keys()],
      delete: async (n) => store.delete(n),
    },
    fetch: async (input) => {
      const u = new URL(typeof input === 'string' ? input : input.url, ORIGIN)
      fetched.push(u.pathname)
      const r = routes(u.pathname)
      if (!r) throw new TypeError('offline')
      return r
    },
  }
  vm.createContext(sandbox)
  vm.runInContext(SRC, sandbox)

  // Dispatch an event; returns what respondWith got and every waitUntil promise.
  const dispatch = (name, init = {}) => {
    const waits = []
    let responded
    const event = {
      ...init,
      respondWith: (p) => { responded = Promise.resolve(p) },
      waitUntil: (p) => { waits.push(Promise.resolve(p)) },
    }
    listeners[name](event)
    return { responded, waits }
  }
  const request = (path, mode = 'same-origin') => ({ method: 'GET', url: ORIGIN + path, mode })
  const cached = () => [...store.values()].flatMap((m) => [...m.keys()])
  return { store, dispatch, request, cached, fetched, hooks }
}

const shell = () => res(`${BASE}index.html`)

test('encoded and canonical admin navigations are not intercepted or cached', async () => {
  const sw = setup((p) => res(p))
  for (const p of [
    `${BASE}admin/`, `${BASE}%61dmin/`, `${BASE}%2561dmin/`, `${BASE}admin%2f`,
    `${BASE}v1/export`, `${BASE}static/admin/css/base.css`, `${BASE}%2e%2e/admin/`,
  ]) {
    const { responded, waits } = sw.dispatch('fetch', { request: sw.request(p, 'navigate') })
    assert.equal(responded, undefined, p)
    assert.equal(waits.length, 0, p)
  }
  assert.deepEqual(sw.cached(), [])
})

test('an admin response served for the shell URL cannot replace the cached shell', async () => {
  // Redirected (login bounce), non-HTML, or answered from another URL.
  for (const bad of [
    res(`${BASE}index.html`, { redirected: true, url: ORIGIN + `${BASE}admin/login/` }),
    res(`${BASE}index.html`, { url: ORIGIN + `${BASE}admin/` }),
    res(`${BASE}index.html`, { ct: 'application/json' }),
    res(`${BASE}index.html`, { type: 'opaque' }),
  ]) {
    const sw = setup(() => bad)
    const { responded, waits } = sw.dispatch('fetch', { request: sw.request(BASE, 'navigate') })
    assert.equal(await responded, bad) // still shown to the user
    await Promise.all(waits)
    assert.deepEqual(sw.cached(), [])
  }
})

test('a good navigation refreshes the shell and the write is tied to the event', async () => {
  const sw = setup(() => shell())
  const { responded, waits } = sw.dispatch('fetch', { request: sw.request(BASE, 'navigate') })
  await responded
  assert.equal(waits.length, 1)
  await Promise.all(waits)
  assert.deepEqual(sw.cached(), [`${BASE}index.html`])
})

test('navigation falls back to the cached shell when offline', async () => {
  const sw = setup(() => null)
  ;(await caches_put(sw, `${BASE}index.html`, shell()))
  const { responded } = sw.dispatch('fetch', { request: sw.request(BASE, 'navigate') })
  assert.equal((await responded).path, `${BASE}index.html`)
})

async function caches_put(sw, key, r) {
  const m = sw.store.get('health-dashboard-v2') || new Map()
  sw.store.set('health-dashboard-v2', m)
  m.set(key, r)
}

test('a cached icon is served at once and the refresh keeps the event alive until written', async () => {
  const path = `${BASE}icons/icon-192.png`
  const fresh = res(path, { ct: 'image/png' })
  fresh.tag = 'fresh'
  const sw = setup(() => fresh)
  const old = res(path, { ct: 'image/png' })
  old.tag = 'old'
  await caches_put(sw, path, old)
  let release
  sw.hooks.putGate = new Promise((r) => { release = r }) // delay the cache write
  const { responded, waits } = sw.dispatch('fetch', { request: sw.request(path) })
  assert.equal((await responded).tag, 'old')
  assert.ok(waits.length >= 1, 'refresh is registered with waitUntil')
  let settled = false
  const all = Promise.all(waits).then(() => { settled = true })
  await new Promise((r) => setTimeout(r, 10))
  assert.equal(settled, false, 'event stays alive while the write is pending')
  assert.equal(sw.store.get('health-dashboard-v2').get(path).tag, 'old')
  release()
  await all
  assert.equal(sw.store.get('health-dashboard-v2').get(path).tag, 'fresh')
})

test('an asset write is tied to the event, and a failed write neither rejects nor breaks the page', async () => {
  const path = `${BASE}assets/index-abc123.js`
  const sw = setup(() => res(path, { ct: 'text/javascript' }))
  let release
  sw.hooks.putGate = new Promise((r) => { release = r })
  const { responded, waits } = sw.dispatch('fetch', { request: sw.request(path) })
  assert.equal((await responded).path, path)
  assert.equal(waits.length, 1)
  release()
  await Promise.all(waits)
  assert.deepEqual(sw.cached(), [path])

  const bad = setup(() => res(path, { ct: 'text/javascript' }))
  bad.hooks.putFail = true
  const r2 = bad.dispatch('fetch', { request: bad.request(path) })
  assert.equal((await r2.responded).path, path)
  await assert.doesNotReject(Promise.all(r2.waits))
})

test('install precaches the shell, assets and icons from precache.json, and nothing else', async () => {
  const list = ['assets/index-abc.js', 'assets/index-abc.css', 'icons/icon-192.png',
    'favicon.svg', 'manifest.json', 'admin/x', '%61dmin/x', 'assets/a/b.js']
  const sw = setup((p) => {
    if (p === `${BASE}precache.json`) { const r = res(p, { ct: 'application/json' }); r.body = list; return r }
    return res(p, { ct: p.endsWith('index.html') ? 'text/html' : 'text/plain' })
  })
  const { waits } = sw.dispatch('install')
  await Promise.all(waits)
  assert.deepEqual(sw.cached().sort(), [
    `${BASE}assets/index-abc.css`, `${BASE}assets/index-abc.js`, `${BASE}favicon.svg`,
    `${BASE}icons/icon-192.png`, `${BASE}index.html`, `${BASE}manifest.json`,
  ])
})

test('install rejects when the shell references assets the precache list lacks (mixed deploy)', async () => {
  const sw = setup((p) => {
    if (p === `${BASE}precache.json`) { const r = res(p); r.body = ['assets/index-old.js']; return r }
    const r = res(p, { ct: p.endsWith('index.html') ? 'text/html' : 'text/plain' })
    if (p.endsWith('index.html')) r.html = `<script src="${BASE}assets/index-new.js"></script>`
    return r
  })
  const { waits } = sw.dispatch('install')
  await assert.rejects(Promise.all(waits), /mismatch/)
  assert.deepEqual(sw.cached(), [])
})

test('install succeeds when every asset the shell references is listed', async () => {
  const sw = setup((p) => {
    if (p === `${BASE}precache.json`) { const r = res(p); r.body = ['assets/index-new.js']; return r }
    const r = res(p, { ct: p.endsWith('index.html') ? 'text/html' : 'text/plain' })
    if (p.endsWith('index.html')) r.html = `<script src="${BASE}assets/index-new.js"></script>`
    return r
  })
  const { waits } = sw.dispatch('install')
  await Promise.all(waits)
  assert.deepEqual(sw.cached().sort(), [`${BASE}assets/index-new.js`, `${BASE}index.html`])
})

test('install rejects when a listed asset is answered with the HTML fallback at its own URL', async () => {
  const sw = setup((p) => {
    if (p === `${BASE}precache.json`) { const r = res(p); r.body = ['assets/index-new.js']; return r }
    const r = res(p) // 200 text/html for every path, as vite preview does for a missing file
    if (p.endsWith('index.html')) r.html = `<script src="${BASE}assets/index-new.js"></script>`
    return r
  })
  const { waits } = sw.dispatch('install')
  await assert.rejects(Promise.all(waits), /not cacheable/)
  assert.deepEqual(sw.cached(), [])
})

test('a runtime asset request answered with HTML is returned but never cached', async () => {
  const path = `${BASE}assets/gone.js`
  const sw = setup(() => res(path)) // text/html
  const { responded, waits } = sw.dispatch('fetch', { request: sw.request(path, 'no-cors') })
  await responded
  await Promise.all(waits)
  assert.deepEqual(sw.cached(), [])
})

test('install fails (and retries later) if a precached file is missing', async () => {
  const sw = setup((p) => {
    if (p === `${BASE}precache.json`) { const r = res(p); r.body = ['assets/x.js']; return r }
    if (p.endsWith('x.js')) return res(p, { ok: false })
    return shell()
  })
  const { waits } = sw.dispatch('install')
  await assert.rejects(Promise.all(waits))
})

test('activate drops caches from older versions', async () => {
  const sw = setup(() => null)
  sw.store.set('health-dashboard-v1', new Map([['x', 1]]))
  sw.store.set('health-dashboard-v2', new Map())
  const { waits } = sw.dispatch('activate')
  await Promise.all(waits)
  assert.deepEqual([...sw.store.keys()], ['health-dashboard-v2'])
})
