/* Same-origin API client using the session cookie.
 *
 * `credentials: 'include'` on every call, and the CSRF token echoed on unsafe
 * methods — Django rejects an unsafe session-authenticated request without it.
 *
 * Calls go to <base>/v1/... rather than /v1/..., where <base> is wherever this
 * build is mounted. That is what lets the session cookie be scoped to this app
 * instead of to "/", where a path-routing gateway would send it to every other
 * application on the origin. /v1 still answers at the root for the iOS app,
 * which uses a bearer token and no cookie.
 */

// Vite bakes this from `base` in vite.config.js. Trailing slash trimmed so the
// paths below can keep their leading one and stay readable as routes.
const API_BASE = import.meta.env.BASE_URL.replace(/\/$/, '')

function cookie(name) {
  return document.cookie
    .split('; ')
    .find((row) => row.startsWith(name + '='))
    ?.split('=')[1]
}

async function request(path, options = {}) {
  const headers = { ...(options.headers || {}) }
  if (options.method && options.method !== 'GET') {
    headers['Content-Type'] = 'application/json'
    const token = cookie('csrftoken')
    if (token) headers['X-CSRFToken'] = token
  }

  const response = await fetch(API_BASE + path, { credentials: 'include', ...options, headers })
  if (!response.ok) {
    let detail = `HTTP ${response.status}`
    try {
      detail = (await response.json()).detail || detail
    } catch {
      /* non-JSON error body — the status is enough */
    }
    // DRF answers a missing session with 403, not 401, so a 403 alone does not
    // mean "signed out": a CSRF rejection is a 403 too, and reporting that as
    // "Not signed in" sent people to a password that was never the problem.
    if (response.status === 401 || (response.status === 403 && SIGNED_OUT.test(detail))) {
      const error = new Error('Not signed in')
      error.unauthorized = true
      // Any view can be the one to notice an expired session; the app shell is
      // the one that shows the sign-in form. The login call itself is excluded:
      // a wrong password is not a session ending.
      if (path !== '/v1/auth/session') window.dispatchEvent(new Event(SIGNED_OUT_EVENT))
      throw error
    }
    throw new Error(detail)
  }
  return response.json()
}

const SIGNED_OUT = /credentials were not provided|not authenticated|invalid token/i
export const SIGNED_OUT_EVENT = 'health:signed-out'

const qs = (params) =>
  Object.entries(params)
    .filter(([, v]) => v !== undefined && v !== null && v !== '')
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
    .join('&')

/* Where this browser thinks it is, as an IANA name.
 *
 * Sent on everything that slices data by day. Without it the server falls back
 * to DISPLAY_TIMEZONE, which is a fixed guess — right until you open the
 * dashboard from another country, at which point "yesterday" quietly means
 * somebody else's yesterday and every daily total shifts by the offset. The
 * phone has always sent this; the dashboard never did.
 */
const tz = () => {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || ''
  } catch {
    return ''
  }
}

/* Query string with the timezone attached, unless the caller set one. */
const tzq = (params = {}) => qs({ tz: tz(), ...params })

export const api = {
  async ensureCsrf() {
    await request('/v1/auth/csrf')
  },
  me: () => request('/v1/auth/me'),
  async login(username, password) {
    await api.ensureCsrf()
    return request('/v1/auth/session', {
      method: 'POST',
      body: JSON.stringify({ username, password }),
    })
  },
  logout: () => request('/v1/auth/session/logout', { method: 'POST' }),

  overview: (params) => request(`/v1/analytics/overview?${tzq(params)}`),
  metrics: () => request('/v1/analytics/metrics'),
  series: (params) => request(`/v1/analytics/series?${tzq(params)}`),
  exportSummary: (params) => request(`/v1/export/summary?${tzq(params)}`),

  // Deterministic analysis. Same inputs, same numbers, no model involved —
  // which is why these load instantly and the ask below does not.
  snapshot: (params = {}) => request(`/v1/analysis/snapshot?${tzq(params)}`),
  quality: (params = {}) => request(`/v1/analysis/quality?${tzq(params)}`),
  sleepDetail: (params = {}) => request(`/v1/analysis/sleep?${tzq(params)}`),
  // Found in your own record, and never shown until now. All three are
  // deterministic, pre-registered and corrected for how many questions were
  // asked — the server has computed them on every request for months and the
  // browser has never made one.
  correlations: (params = {}) => request(`/v1/analysis/correlations?${tzq(params)}`),
  patterns: (params = {}) => request(`/v1/analysis/patterns?${tzq(params)}`),
  anomalies: (params = {}) => request(`/v1/analysis/anomalies?${tzq(params)}`),
  // The home screen in one payload: today so far, the week's highlights, and
  // the latest reading in each area. And the catalog grouped by area.
  today: (params = {}) => request(`/v1/analysis/today?${tzq(params)}`),
  browse: () => request('/v1/analysis/browse'),
  lifestyle: (params = {}) => request(`/v1/analysis/lifestyle?${tzq(params)}`),
  goals: () => request('/v1/analysis/goals'),
  saveGoal: (body) =>
    request('/v1/analysis/goals', { method: 'POST', body: JSON.stringify(body) }),
  deleteGoal: (id) => request(`/v1/analysis/goals/${id}`, { method: 'DELETE' }),

  // Model-backed. Slow by nature: a local model works through this for tens of
  // seconds, so callers must show that something is happening.
  insightStatus: () => request('/v1/insights/status'),
  // The same deterministic brief the phone shows at 08:00. Written in advance
  // and cheap, so it is not "model-backed" in the sense the rest of this block
  // is — no model runs to serve it.
  dailyBrief: (params = {}) => request(`/v1/insights/daily?${tzq(params)}`),
  // `session_id` puts the question in a conversation, which is what makes the
  // server replay that chat's earlier turns. Only their summaries — the figures
  // are re-read from the snapshot every time, so the model cannot cite its own
  // earlier prose back as a measurement.
  ask: (body) =>
    request('/v1/insights/ask', { method: 'POST', body: JSON.stringify({ tz: tz(), ...body }) }),
  // Where an in-flight answer has got to. Polled while the ask above is still
  // open, which is why it is a separate request rather than part of that one.
  insightProgress: (key) => request(`/v1/insights/progress/${encodeURIComponent(key)}`),
  weeklyReview: (body = {}) =>
    request('/v1/insights/weekly', {
      method: 'POST',
      body: JSON.stringify({ tz: tz(), ...body }),
    }),
  // Reading stored questions moved to chatMessages below — same rows, with the
  // conversation, tools, safety verdict and feedback attached. This is the
  // delete-everything action, which has no equivalent there.
  forgetInsights: () => request('/v1/insights/history', { method: 'DELETE' }),

  // How the answers are doing, grouped by the model and prompt version that
  // produced them. Counts alone say something went wrong; the notes say what.
  chatFeedback: (params = {}) => request(`/v1/chat/feedback?${qs(params)}`),

  // Conversations. The list endpoint is deliberately separate from the
  // transcript one: the sidebar reloads on every new chat and must not drag a
  // month of message bodies with it.
  chatProjects: () => request('/v1/chat/projects'),
  createChatProject: (body) =>
    request('/v1/chat/projects', { method: 'POST', body: JSON.stringify(body) }),
  updateChatProject: (id, body) =>
    request(`/v1/chat/projects/${id}`, { method: 'PATCH', body: JSON.stringify(body) }),
  deleteChatProject: (id) => request(`/v1/chat/projects/${id}`, { method: 'DELETE' }),

  chatSessions: (params = {}) => request(`/v1/chat/sessions?${qs(params)}`),
  createChatSession: (body = {}) =>
    request('/v1/chat/sessions', { method: 'POST', body: JSON.stringify(body) }),
  chatSession: (id) => request(`/v1/chat/sessions/${id}`),
  updateChatSession: (id, body) =>
    request(`/v1/chat/sessions/${id}`, { method: 'PATCH', body: JSON.stringify(body) }),
  deleteChatSession: (id) => request(`/v1/chat/sessions/${id}`, { method: 'DELETE' }),
  // Folds older turns into a written summary so a long chat keeps its thread
  // instead of losing its opening to the turn cap. Affects what is sent to the
  // model; the transcript is never rewritten. Slow — it runs the model.
  compactChatSession: (id) =>
    request(`/v1/chat/sessions/${id}/compact`, { method: 'POST', body: '{}' }),

  // What you thought of one answer. `rating` is 1, -1, or null to clear; the
  // note is the half worth having, because "used the wrong sleep window" is
  // something you can act on and a bare thumbs-down is not.
  rateMessage: (turnId, body) =>
    request(`/v1/chat/messages/${turnId}/feedback`, {
      method: 'POST',
      body: JSON.stringify(body),
    }),

  // A URL rather than a fetch, for the same reason the CSV export is: handing
  // it to the browser as a normal download lets it name and save the file.
  //
  // API_BASE by hand, because this is one of the two calls that does not go
  // through `request()` and so does not get it for free. See exportUrl.
  chatExportUrl: (id, format = 'md') => `${API_BASE}/v1/chat/sessions/${id}/export.${format}`,

  // Flat across every conversation, oldest first, with the safety verdict, the
  // tools that ran and the model that answered attached to each turn. This is
  // the one to read from a script when scoring answers.
  chatMessages: (params = {}) => request(`/v1/chat/messages?${qs(params)}`),

  // Deliberately a URL rather than a fetch: handing it to the browser as a
  // normal download lets it stream to disk. Fetching it would buffer the whole
  // CSV in memory, which for a multi-year export is hundreds of megabytes.
  //
  // API_BASE has to be applied by hand here. `request()` prepends it for every
  // other call, and these two build a URL for the browser instead of fetching —
  // so when the base moved to /health-app they were left pointing at the origin
  // root. That path still answers (it is where the phone's bearer-token calls
  // go), but the session cookie is scoped to /health-app and is therefore not
  // sent to it: the request arrived unauthenticated, and the browser dutifully
  // saved the 403 body under whatever name it could invent. A download that
  // produces a text file full of JSON is this, every time.
  exportUrl: (params) => `${API_BASE}/v1/export/records.csv?${tzq(params)}`,
}
