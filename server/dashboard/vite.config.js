import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import { readdirSync, statSync } from 'node:fs'
import { join, relative, sep } from 'node:path'

// Writes precache.json: the build's hashed assets plus everything in public/
// except the worker itself. public/sw.js is copied verbatim, so it learns what
// to precache from this file at install time rather than from a baked-in list.
function precacheManifest() {
  let publicDir = ''
  const walk = (dir) => readdirSync(dir).flatMap((n) => {
    const p = join(dir, n)
    return statSync(p).isDirectory() ? walk(p) : [relative(publicDir, p).split(sep).join('/')]
  })
  return {
    name: 'precache-manifest',
    configResolved(c) { publicDir = c.publicDir },
    generateBundle(_, bundle) {
      const files = [
        ...Object.keys(bundle).filter((f) => f.startsWith('assets/')),
        ...(publicDir ? walk(publicDir) : []).filter((f) => f !== 'sw.js'),
      ]
      this.emitFile({ type: 'asset', fileName: 'precache.json', source: JSON.stringify(files) })
    },
  }
}

export default defineConfig({
  plugins: [vue(), precacheManifest()],
  // Served under /health-app/, straight off disk from /var/www/health-dashboard,
  // so every asset URL has to be prefixed. src/api.js reads this back at runtime
  // as import.meta.env.BASE_URL and calls <base>/v1/... — the API answers at both
  // the root and the prefix, and the dashboard uses the prefixed one so its
  // session cookie can be scoped to this app rather than to the whole origin.
  base: '/health-app/',
  build: { outDir: 'dist', emptyOutDir: true },
  server: {
    // `npm run dev` against the real server; same-origin in production so no
    // CORS config is needed there.
    //
    // Overridable so the dashboard can be driven against a throwaway local
    // server with seeded data — `secure: false` because the tailnet host's
    // certificate is self-signed and pinned by the app, not by a CA.
    proxy: {
      // Matches what api.js now asks for. The upstream serves these routes at
      // the root, so the prefix comes off on the way out — dev and production
      // agree on the URL the browser sees, which is the half that decides
      // whether the cookie is sent.
      '/health-app/v1': {
        target: process.env.DASHBOARD_API || 'https://alena-server.tail03bec9.ts.net',
        changeOrigin: true,
        secure: false,
        rewrite: (path) => path.replace(/^\/health-app/, ''),
      },
    },
  },
})
