<script setup>
import { ref, onMounted } from 'vue'
import { api, SIGNED_OUT_EVENT } from './api.js'
import TodayView from './views/TodayView.vue'
import BrowseView from './views/BrowseView.vue'
import ExportView from './views/ExportView.vue'
import InsightsView from './views/InsightsView.vue'
import SettingsView from './views/SettingsView.vue'
import FilterBar from './components/FilterBar.vue'
import Icon from './components/Icon.vue'

const user = ref(null)
const checking = ref(true)
const username = ref('')
const password = ref('')
const loginError = ref('')
const signingIn = ref(false)

/* Four places, named for what a person does there: see today, look something
 * up, ask a question, change a setting. Export used to be a tab of its own;
 * it is plumbing, and lives under Settings with the rest of it. */
const TABS = [
  { key: 'today', label: 'Today', icon: 'today' },
  { key: 'browse', label: 'Browse', icon: 'browse' },
  { key: 'ask', label: 'Ask', icon: 'ask' },
  { key: 'settings', label: 'Settings', icon: 'settings' },
]
const tab = ref('today')
/* Where Today asked Browse to land — an area, a metric, or both. */
const browseTarget = ref(null)
const error = ref('')

function openMetric(target) {
  browseTarget.value = { ...target }
  tab.value = 'browse'
  window.scrollTo({ top: 0 })
}

const preset = ref(30)

// The local calendar date, not `toISOString()`'s UTC one: in Singapore that
// is yesterday until 08:00, so every morning the default range ended a day
// early and today's data was missing from Overview, Explore and Export.
function localIsoDate(d) {
  const pad = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
}

function isoDaysAgo(days) {
  const d = new Date()
  d.setDate(d.getDate() - (days - 1))
  return localIsoDate(d)
}

const range = ref({ from: isoDaysAgo(30), to: localIsoDate(new Date()) })

function applyPreset(days) {
  // `null` arrives when a date input is edited by hand: the preset is cleared
  // but the range the user typed must survive it.
  if (days === null) {
    preset.value = null
    return
  }
  preset.value = days
  range.value = { from: isoDaysAgo(days), to: localIsoDate(new Date()) }
}

async function signIn() {
  signingIn.value = true
  loginError.value = ''
  try {
    user.value = await api.login(username.value, password.value)
    password.value = ''
  } catch (e) {
    loginError.value = e.unauthorized ? 'Invalid username or password' : e.message
  } finally {
    signingIn.value = false
  }
}

async function signOut() {
  try { await api.logout() } catch { /* signing out locally regardless */ }
  user.value = null
}

onMounted(async () => {
  // Only Overview used to notice an expired session; every other view showed
  // "Not signed in" as an error and waited for a reload.
  window.addEventListener(SIGNED_OUT_EVENT, () => { user.value = null })
  try {
    const me = await api.me()
    if (me.authenticated) user.value = me
  } catch { /* not signed in */ } finally {
    checking.value = false
  }
})
</script>

<template>
  <div v-if="checking" class="login-wrap"><p class="muted">Loading…</p></div>

  <div v-else-if="!user" class="login-wrap">
    <div class="login">
      <div class="card">
        <h1>Health</h1>
        <p class="card-sub">Sign in with your server account.</p>
        <form @submit.prevent="signIn">
          <label class="field">
            <span>Username</span>
            <input v-model="username" type="text" autocomplete="username" autocapitalize="none" />
          </label>
          <label class="field">
            <span>Password</span>
            <input v-model="password" type="password" autocomplete="current-password" />
          </label>
          <button class="btn" type="submit" :disabled="signingIn || !username || !password" style="width: 100%">
            {{ signingIn ? 'Signing in…' : 'Sign in' }}
          </button>
          <p v-if="loginError" class="error">{{ loginError }}</p>
        </form>
      </div>
    </div>
  </div>

  <div v-else class="app" :class="{ wide: tab === 'ask' }">
    <header class="topbar">
      <h1>Health</h1>
      <!-- One set of tabs, placed twice by CSS: along the top on a wide
           screen, fixed to the bottom on a phone, where a thumb reaches. -->
      <nav class="nav" aria-label="Main">
        <button
          v-for="t in TABS" :key="t.key"
          :class="{ active: tab === t.key }" :aria-current="tab === t.key ? 'page' : undefined"
          @click="tab = t.key"
        >
          <Icon :name="t.icon" :size="20" />
          <span>{{ t.label }}</span>
        </button>
      </nav>
      <span class="spacer" />
      <span class="muted who">{{ user.username }}</span>
      <button class="linkbtn" @click="signOut">Sign out</button>
    </header>

    <p v-if="error" class="error">{{ error }}</p>

    <TodayView
      v-if="tab === 'today'" :user="user"
      @open="openMetric" @ask="tab = 'ask'" @goals="tab = 'settings'"
    />
    <BrowseView v-else-if="tab === 'browse'" :range="range" :target="browseTarget">
      <template #filters>
        <FilterBar :preset="preset" :range="range" @preset="applyPreset" @range="range = $event" />
      </template>
    </BrowseView>
    <InsightsView v-else-if="tab === 'ask'" />
    <template v-else>
      <SettingsView />
      <!-- Downloading your records is a setting-shaped task: done rarely, and
           by someone who came looking for it. -->
      <h2 class="section-title">Download your data</h2>
      <FilterBar :preset="preset" :range="range" @preset="applyPreset" @range="range = $event" />
      <ExportView :range="range" />
    </template>
  </div>
</template>
