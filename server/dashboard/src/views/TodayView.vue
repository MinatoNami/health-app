<script setup>
/* The home screen: where today stands, then each area of health.
 *
 * Ordered the way the question is asked on opening a health app — how is today
 * going, did anything change, what are my latest readings — and written in the
 * words a person would use. Everything here is laid out from one payload the
 * server computes (`/v1/analysis/today`); nothing is recalculated in the
 * browser, so the phone and this page cannot disagree about a number.
 *
 * Every card opens the metric behind it, so the page is also the way in to
 * the detail rather than a summary that dead-ends.
 */
import { computed, onMounted, ref } from 'vue'
import { api } from '../api.js'
import { AREAS, dayLabel, duration, hoursMinutes, num } from '../format.js'
import Icon from '../components/Icon.vue'
import ProgressRing from '../components/ProgressRing.vue'
import Sparkline from '../components/Sparkline.vue'
import WeekBars from '../components/WeekBars.vue'

const props = defineProps({ user: { type: Object, default: null } })
const emit = defineEmits(['open', 'ask', 'goals'])

const data = ref(null)
const lifestyle = ref(null)
const error = ref('')
const loading = ref(true)

async function load(fresh = false) {
  try {
    data.value = await api.today(fresh ? { fresh: 1 } : {})
    error.value = ''
  } catch (e) {
    if (!e.unauthorized) error.value = e.message
  } finally {
    loading.value = false
  }
  api.lifestyle().then((l) => { lifestyle.value = l }).catch(() => {})
}
onMounted(() => load())

const greeting = computed(() => {
  const h = new Date().getHours()
  const part = h < 5 ? 'Good evening' : h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'
  return part
})
const dateLine = computed(() =>
  new Date().toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' }),
)

const rings = computed(() => data.value?.activity?.rings ?? [])
const also = computed(() => data.value?.activity?.also ?? [])
const RING_COLORS = {
  step_count: 'var(--area-activity)',
  active_energy_burned: 'var(--area-heart)',
  apple_exercise_time: 'var(--area-workouts)',
}

/* What the ring is measured against, said in full. A goal is something the
 * person chose; a usual day is only what they tend to do, and calling that a
 * goal would put a target on a habit nobody set. */
function targetLine(r) {
  if (!r.target) return 'Learning your usual day'
  const of = `${num(r.target)} ${r.unit}`
  return r.target_basis === 'goal' ? `Goal ${of}` : `Usual day ${of}`
}
function ringNote(r) {
  if (!r.target) return ''
  if (r.progress >= 1) return r.target_basis === 'goal' ? 'Goal reached' : 'Past your usual day'
  const left = Math.max(0, r.target - r.value)
  return `${num(left)} to go`
}

/* A reading outside the usual range is not automatically bad news: a resting
 * heart rate below usual is the direction people train for. The tint follows
 * what the direction means for that metric, and stays neutral when it means
 * nothing either way. */
function statusOf(v) {
  if (v.stale) return { text: `Last measured ${dayLabel(v.date, true)}`, tone: 'muted' }
  if (v.status === 'learning' || v.usual_low == null) return { text: 'Learning your usual range', tone: 'muted' }
  if (v.status === 'usual') return { text: 'In your usual range', tone: 'ok' }
  const better =
    (v.status === 'below' && v.direction === 'lower_better') ||
    (v.status === 'above' && v.direction === 'higher_better')
  const worse =
    (v.status === 'above' && v.direction === 'lower_better') ||
    (v.status === 'below' && v.direction === 'higher_better')
  const word = v.status === 'below' ? 'Lower than usual' : 'Higher than usual'
  return { text: word, tone: better ? 'good' : worse ? 'attention' : 'muted' }
}
function usualLine(v) {
  if (v.usual_low == null) return ''
  if (v.usual_low === v.usual_high) return `Usually around ${num(v.usual_low, v.decimals)}`
  return `Usually ${num(v.usual_low, v.decimals)}–${num(v.usual_high, v.decimals)}`
}
function monthChange(v) {
  if (v.change_30d == null || Math.abs(v.change_30d) < 10 ** -v.decimals) return 'No change in 30 days'
  const sign = v.change_30d > 0 ? '+' : '−'
  const unit = v.unit === '%' ? '%' : v.unit ? ` ${v.unit}` : ''
  return `${sign}${num(Math.abs(v.change_30d), v.decimals)}${unit} in 30 days`
}

const sleep = computed(() => data.value?.sleep ?? null)
const workouts = computed(() => data.value?.workouts ?? null)
const stopped = computed(() => (data.value?.stopped ?? []).filter((s) => s.metric_slug !== 'sleep_analysis' || !sleep.value))
const exerciseWeek = computed(() => lifestyle.value?.activity ?? null)

const ACTIVITY_ICONS = { running: 'workouts', walking: 'mobility', hiking: 'mobility' }
const workoutIcon = (w) => ACTIVITY_ICONS[(w.activity || '').toLowerCase()] || 'workouts'
const titleCase = (s) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : 'Workout')
function workoutWhen(w) {
  const d = new Date(w.started_at)
  return `${dayLabel(w.started_at)} · ${d.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' })}`
}
function sinceText(days) {
  if (days < 14) return `${days} days`
  if (days < 60) return `${Math.round(days / 7)} weeks`
  return `${Math.round(days / 30)} months`
}
</script>

<template>
  <div class="today">
    <header class="hello">
      <div>
        <h2>{{ greeting }}<template v-if="user?.username">, {{ user.username }}</template></h2>
        <p class="hello-sub">{{ dateLine }}</p>
      </div>
      <button class="chip" @click="load(true)">Refresh</button>
    </header>

    <p v-if="error" class="error">{{ error }}</p>
    <div v-if="loading && !data" class="card empty">Loading your day…</div>

    <template v-if="data">
      <!-- ── Today's activity ─────────────────────────────────────────── -->
      <section v-if="rings.length" class="card activity" aria-labelledby="h-activity">
        <div class="sec-head">
          <span class="area-dot" :style="{ color: AREAS.activity.color }"><Icon name="activity" :size="18" /></span>
          <h3 id="h-activity">Today's activity</h3>
          <span class="sec-note">so far today</span>
          <span class="spacer" />
          <button class="linkbtn" @click="emit('goals')">Set goals</button>
        </div>

        <div class="rings">
          <button
            v-for="r in rings" :key="r.metric_slug" class="ring-card"
            @click="emit('open', { area: 'activity', metric: r.metric_slug })"
          >
            <ProgressRing
              :progress="r.progress" :color="RING_COLORS[r.metric_slug]"
              :label="`${r.label}: ${num(r.value)} ${r.unit}. ${targetLine(r)}.`"
            >
              <span class="ring-value">{{ num(r.value) }}</span>
              <span class="ring-unit">{{ r.unit }}</span>
            </ProgressRing>
            <div class="ring-text">
              <div class="ring-label">{{ r.label }}</div>
              <div class="ring-target">{{ targetLine(r) }}</div>
              <div class="ring-note">{{ ringNote(r) }}</div>
              <WeekBars :days="r.week" :target="r.target" :color="RING_COLORS[r.metric_slug]" />
            </div>
          </button>
        </div>

        <div v-if="also.length || exerciseWeek" class="also">
          <button
            v-for="a in also" :key="a.metric_slug" class="also-item"
            @click="emit('open', { area: 'activity', metric: a.metric_slug })"
          >
            <span class="also-label">{{ a.label }}</span>
            <span class="also-value">{{ num(a.value, a.unit === 'km' ? 1 : 0) }}<small>{{ a.unit }}</small></span>
            <span v-if="a.typical != null" class="also-sub">usually {{ num(a.typical, a.unit === 'km' ? 1 : 0) }}</span>
          </button>
          <div v-if="exerciseWeek" class="also-item static">
            <span class="also-label">Exercise this week</span>
            <span class="also-value">{{ num(exerciseWeek.current.minutes) }}<small>min</small></span>
            <span class="also-sub">
              {{ exerciseWeek.current.minutes >= 150 ? 'Meets' : 'Below' }} the 150 min weekly guideline
            </span>
          </div>
        </div>
      </section>

      <!-- ── What changed this week ───────────────────────────────────── -->
      <section v-if="data.highlights.length || stopped.length" aria-labelledby="h-highlights">
        <div class="sec-head loose">
          <h3 id="h-highlights">This week</h3>
          <span class="sec-note">compared with your previous four weeks</span>
        </div>
        <div class="highlights">
          <button
            v-for="h in data.highlights" :key="h.metric_slug" class="card highlight"
            @click="emit('open', { metric: h.metric_slug })"
          >
            <span class="hl-icon" :class="h.tone"><Icon :name="h.direction" :size="18" /></span>
            <span class="hl-body">
              <span class="hl-title">{{ h.title }}</span>
              <span class="hl-detail">{{ h.detail }}</span>
            </span>
          </button>
          <div v-for="s in stopped" :key="s.metric_slug" class="card highlight static">
            <span class="hl-icon attention"><Icon name="alert" :size="18" /></span>
            <span class="hl-body">
              <span class="hl-title">{{ s.label }} hasn't been recorded for {{ sinceText(s.days_since) }}</span>
              <span class="hl-detail">Last recorded {{ dayLabel(s.last_recorded, true) }}. {{ s.hint }}</span>
            </span>
          </div>
        </div>
      </section>
      <section v-else class="card quiet">
        <strong>A steady week.</strong> Nothing has changed much compared with your previous four weeks.
      </section>

      <!-- ── Heart ─────────────────────────────────────────────────────── -->
      <section v-if="data.heart.length" aria-labelledby="h-heart">
        <div class="sec-head loose">
          <span class="area-dot" :style="{ color: AREAS.heart.color }"><Icon name="heart" :size="18" /></span>
          <h3 id="h-heart">Heart</h3>
          <span class="spacer" />
          <button class="linkbtn" @click="emit('open', { area: 'heart' })">Show all</button>
        </div>
        <div class="vitals">
          <button
            v-for="v in data.heart" :key="v.metric_slug" class="card vital"
            @click="emit('open', { area: 'heart', metric: v.metric_slug })"
          >
            <span class="vital-label">{{ v.label }}</span>
            <span class="vital-value">{{ num(v.value, v.decimals) }}<small>{{ v.unit }}</small></span>
            <Sparkline :points="v.spark" :low="v.usual_low" :high="v.usual_high" :color="AREAS.heart.color" />
            <span class="vital-status" :class="statusOf(v).tone">{{ statusOf(v).text }}</span>
            <span class="vital-sub">{{ usualLine(v) }}<template v-if="usualLine(v) && !v.stale"> · </template><template v-if="!v.stale">{{ dayLabel(v.date) }}</template></span>
          </button>
        </div>
      </section>

      <!-- ── Body ──────────────────────────────────────────────────────── -->
      <section v-if="data.body.length" aria-labelledby="h-body">
        <div class="sec-head loose">
          <span class="area-dot" :style="{ color: AREAS.body.color }"><Icon name="body" :size="18" /></span>
          <h3 id="h-body">Body</h3>
          <span class="spacer" />
          <button class="linkbtn" @click="emit('open', { area: 'body' })">Show all</button>
        </div>
        <div class="vitals">
          <button
            v-for="v in data.body" :key="v.metric_slug" class="card vital"
            @click="emit('open', { area: 'body', metric: v.metric_slug })"
          >
            <span class="vital-label">{{ v.label }}</span>
            <span class="vital-value">{{ num(v.value, v.decimals) }}<small>{{ v.unit }}</small></span>
            <Sparkline :points="v.spark" :color="AREAS.body.color" />
            <span class="vital-status muted">{{ monthChange(v) }}</span>
            <span class="vital-sub">Measured {{ dayLabel(v.date, true) }}</span>
          </button>
        </div>
      </section>

      <div class="pair">
        <!-- ── Workouts ────────────────────────────────────────────────── -->
        <section v-if="workouts" class="card" aria-labelledby="h-workouts">
          <div class="sec-head">
            <span class="area-dot" :style="{ color: AREAS.workouts.color }"><Icon name="workouts" :size="18" /></span>
            <h3 id="h-workouts">Workouts</h3>
            <span class="spacer" />
            <span class="sec-note">
              {{ workouts.this_week.count }} this week · {{ duration(workouts.this_week.minutes) }}
            </span>
          </div>
          <ul v-if="workouts.recent.length" class="workouts">
            <li v-for="w in workouts.recent.slice(0, 5)" :key="w.started_at">
              <span class="w-icon" :style="{ color: AREAS.workouts.color }"><Icon :name="workoutIcon(w)" :size="18" /></span>
              <span class="w-main">
                <span class="w-name">{{ titleCase(w.activity) }}</span>
                <span class="w-when">{{ workoutWhen(w) }}</span>
              </span>
              <span class="w-stats">
                <span>{{ duration(w.minutes) }}</span>
                <span v-if="w.distance_km != null">{{ num(w.distance_km, 1) }} km</span>
                <span v-if="w.active_energy_kcal_estimated != null">{{ num(w.active_energy_kcal_estimated) }} kcal</span>
              </span>
            </li>
          </ul>
          <p v-else class="muted">No workouts in the last four weeks.</p>
          <p v-if="workouts.last_28_days.count" class="foot">
            {{ workouts.last_28_days.count }} workouts in the last four weeks, about
            {{ num(workouts.last_28_days.per_week, 1) }} a week.
          </p>
        </section>

        <!-- ── Sleep ───────────────────────────────────────────────────── -->
        <section v-if="sleep" class="card" aria-labelledby="h-sleep">
          <div class="sec-head">
            <span class="area-dot" :style="{ color: AREAS.sleep.color }"><Icon name="sleep" :size="18" /></span>
            <h3 id="h-sleep">Sleep</h3>
            <span class="spacer" />
            <button class="linkbtn" @click="emit('open', { area: 'sleep', metric: 'sleep_analysis' })">History</button>
          </div>
          <template v-if="sleep.status === 'recent' && sleep.last_night">
            <div class="sleep-main">
              <span class="vital-value">{{ hoursMinutes(sleep.last_night.hours) }}</span>
              <span class="vital-sub">{{ sleep.last_night.is_last_night ? 'Last night' : dayLabel(sleep.last_night.date) }}</span>
            </div>
            <WeekBars :days="sleep.nights" :color="AREAS.sleep.color" />
            <p v-if="sleep.average_hours" class="foot">Averaging {{ hoursMinutes(sleep.average_hours) }} a night this week.</p>
          </template>
          <div v-else class="sleep-off">
            <p class="sleep-off-title">No sleep tracked for {{ sinceText(sleep.days_since) }}</p>
            <p class="muted">
              Your last recorded night was {{ dayLabel(sleep.last_recorded, true) }}. Wear your watch to bed and
              your nights, sleep stages and overnight heart rate will show up here again.
            </p>
          </div>
        </section>
      </div>

      <button class="card ask" @click="emit('ask')">
        <span class="area-dot"><Icon name="ask" :size="18" /></span>
        <span class="ask-text">
          <strong>Ask about your health</strong>
          <span class="muted">Questions answered from your own data — "How has my running changed this month?"</span>
        </span>
        <Icon name="right" :size="18" />
      </button>
    </template>
  </div>
</template>

<style scoped>
.today { display: flex; flex-direction: column; gap: 22px; }

.hello { display: flex; align-items: flex-end; gap: 12px; }
.hello > div { flex: 1; }
.hello h2 { font-size: 28px; font-weight: 700; letter-spacing: -0.025em; margin: 0; }
.hello-sub { margin: 4px 0 0; color: var(--text-secondary); font-size: 14px; }

.sec-head { display: flex; align-items: center; gap: 9px; margin-bottom: 14px; }
.sec-head.loose { margin-bottom: 10px; }
.sec-head h3 { white-space: nowrap; font-size: 17px; font-weight: 650; letter-spacing: -0.01em; margin: 0; }
.sec-note { white-space: nowrap; font-size: 12px; color: var(--text-muted); }
.area-dot {
  width: 30px; height: 30px; border-radius: 9px; flex: none;
  display: grid; place-items: center; color: var(--text-secondary);
  background: color-mix(in srgb, currentColor 13%, transparent);
}

button.card, .ring-card, .also-item { font: inherit; color: inherit; text-align: left; cursor: pointer; }
button.card:hover, .ring-card:hover, button.also-item:hover { border-color: var(--axis); }
button:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }

/* Activity */
.activity { padding: 20px; }
.rings { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 14px; }
.ring-card {
  display: flex; align-items: center; gap: 16px; min-width: 0;
  background: none; border: 1px solid transparent; border-radius: 12px; padding: 8px;
}
.ring-value { font-size: 21px; font-weight: 700; letter-spacing: -0.02em; }
.ring-unit { font-size: 11px; color: var(--text-muted); }
.ring-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ring-label { font-size: 15px; font-weight: 650; }
.ring-target { font-size: 12px; color: var(--text-secondary); }
.ring-note { font-size: 12px; color: var(--text-muted); margin-bottom: 8px; min-height: 1.2em; }

.also {
  display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 4px;
  margin-top: 16px; padding-top: 14px; border-top: 1px solid var(--gridline);
}
.also-item {
  display: flex; flex-direction: column; gap: 1px; padding: 6px 8px;
  background: none; border: 1px solid transparent; border-radius: 10px;
}
.also-item.static { cursor: default; }
.also-label { font-size: 12px; color: var(--text-muted); }
.also-value { font-size: 19px; font-weight: 650; letter-spacing: -0.015em; }
.also-value small { margin-left: 2px; font-size: 12px; font-weight: 500; color: var(--text-secondary); }
.also-sub { font-size: 11px; color: var(--text-muted); }

/* Highlights */
.highlights { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 12px; }
.highlight { display: flex; gap: 12px; align-items: flex-start; padding: 14px 16px; }
.highlight.static { cursor: default; }
.hl-icon {
  width: 30px; height: 30px; border-radius: 50%; flex: none; display: grid; place-items: center;
  background: var(--gridline); color: var(--text-secondary);
}
.hl-icon.good { background: color-mix(in srgb, var(--status-good) 16%, transparent); color: var(--success-text); }
.hl-icon.attention { background: color-mix(in srgb, var(--status-warning) 22%, transparent); color: var(--warning-text); }
.hl-body { display: flex; flex-direction: column; gap: 3px; min-width: 0; }
.hl-title { font-size: 15px; font-weight: 650; line-height: 1.3; }
.hl-detail { font-size: 13px; color: var(--text-secondary); line-height: 1.45; }
.quiet { font-size: 14px; color: var(--text-secondary); }
.quiet strong { color: var(--text-primary); }

/* Vital cards */
.vitals { display: grid; grid-template-columns: repeat(auto-fill, minmax(175px, 1fr)); gap: 12px; }
.vital { display: flex; flex-direction: column; gap: 3px; padding: 14px 16px; min-width: 0; }
.vital-label { font-size: 13px; color: var(--text-secondary); font-weight: 500; }
.vital-value { font-size: 28px; font-weight: 700; letter-spacing: -0.025em; line-height: 1.15; }
.vital-value small { margin-left: 2px; font-size: 13px; font-weight: 500; color: var(--text-secondary); letter-spacing: 0; }
.vital .spark, .vital .spark-empty { margin: 6px 0 8px; }
.vital-status { font-size: 13px; font-weight: 600; }
.vital-status.ok { color: var(--text-primary); }
.vital-status.good { color: var(--success-text); }
.vital-status.attention { color: var(--warning-text); }
.vital-status.muted { color: var(--text-secondary); font-size: 13px; }
.vital-sub { font-size: 12px; color: var(--text-muted); }

/* Workouts and sleep */
.pair { display: grid; grid-template-columns: repeat(auto-fit, minmax(320px, 1fr)); gap: 16px; align-items: start; }
.pair .card { padding: 18px 20px; }
.workouts { list-style: none; margin: 0; padding: 0; }
.workouts li { display: flex; align-items: center; gap: 12px; padding: 10px 0; border-top: 1px solid var(--gridline); }
.workouts li:first-child { border-top: 0; padding-top: 0; }
.w-icon {
  width: 34px; height: 34px; border-radius: 50%; flex: none; display: grid; place-items: center;
  background: color-mix(in srgb, currentColor 13%, transparent);
}
.w-main { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.w-name { font-size: 14px; font-weight: 600; }
.w-when { font-size: 12px; color: var(--text-muted); }
.w-stats { display: flex; gap: 12px; font-size: 13px; color: var(--text-secondary); font-variant-numeric: tabular-nums; flex-wrap: wrap; justify-content: flex-end; }
.w-stats span:first-child { color: var(--text-primary); font-weight: 600; }
.foot { font-size: 12px; color: var(--text-muted); margin: 12px 0 0; }

.sleep-main { display: flex; align-items: baseline; gap: 10px; margin-bottom: 12px; }
.sleep-off-title { font-size: 16px; font-weight: 650; margin: 0 0 6px; }
.sleep-off .muted { font-size: 13px; line-height: 1.5; margin: 0; }

.ask { display: flex; align-items: center; gap: 12px; padding: 14px 18px; width: 100%; }
.ask-text { flex: 1; display: flex; flex-direction: column; gap: 2px; font-size: 14px; }

@media (max-width: 860px) {
  .rings { grid-template-columns: 1fr; gap: 6px; }
  .hello h2 { font-size: 24px; }
  .activity .sec-note { display: none; }
  .vitals { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
  .vital { padding: 12px 13px; }
  .vital-value { font-size: 24px; }
  .activity { padding: 16px 14px; }
}
</style>
