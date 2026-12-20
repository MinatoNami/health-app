<script setup>
/* Everything on record, filed under the area of health it belongs to.
 *
 * This replaces a single dropdown of sixty metric names sorted by sample
 * count. Nobody looks for "walking double support percentage (44,774)"; they
 * look under Mobility. So: pick an area, see each of its measurements as a
 * chart over the range you chose, and open one for the detail.
 *
 * The aggregation choice is still here, on the detail screen and in words.
 * Each metric opens on the one reading that makes sense for it — a day's
 * total for steps, a day's average for heart rate — and the others are a tap
 * away for the cases where the lowest or highest reading is the question.
 */
import { computed, ref, watch } from 'vue'
import { api } from '../api.js'
import { AREAS, dayLabel, hoursMinutes, num, unitFor } from '../format.js'
import ChartCard from '../components/ChartCard.vue'
import Icon from '../components/Icon.vue'

const props = defineProps({
  range: { type: Object, required: true },
  /* Where another screen asked to land: { area, metric }. */
  target: { type: Object, default: null },
})

const categories = ref([])
const area = ref('')
const metric = ref('') // slug of the open detail, '' for the area grid
const agg = ref('')
const seriesBySlug = ref({})
const detail = ref(null)
const loading = ref(false)
const error = ref('')

const current = computed(() => categories.value.find((c) => c.key === area.value))
const metrics = computed(() => current.value?.metrics ?? [])
const open = computed(() => metrics.value.find((m) => m.metric_slug === metric.value))

const AGG_WORDS = {
  sum: 'Daily total', avg: 'Daily average', min: 'Lowest of the day',
  max: 'Highest of the day', count: 'Readings per day',
}

function find(slug) {
  for (const c of categories.value) {
    if (c.metrics.some((m) => m.metric_slug === slug)) return c.key
  }
  return ''
}

function go(target) {
  if (!target || !categories.value.length) return
  const key = target.area && categories.value.some((c) => c.key === target.area)
    ? target.area
    : target.metric ? find(target.metric) : ''
  if (key) area.value = key
  metric.value = target.metric && find(target.metric) ? target.metric : ''
}

async function loadCatalog() {
  try {
    categories.value = (await api.browse()).categories
    if (props.target) go(props.target)
    if (!area.value && categories.value.length) area.value = categories.value[0].key
  } catch (e) {
    if (!e.unauthorized) error.value = e.message
  }
}

/* Only the newest request may write — switching areas or ranges quickly can
 * land an older answer last. */
let seq = 0
async function loadArea() {
  if (!current.value || metric.value) return
  const mine = ++seq
  loading.value = true
  error.value = ''
  try {
    const results = await Promise.all(
      metrics.value.map((m) =>
        api.series({ metric: m.metric_slug, agg: m.default_agg, from: props.range.from, to: props.range.to })
          .catch(() => null),
      ),
    )
    if (mine !== seq) return
    const next = {}
    metrics.value.forEach((m, i) => { if (results[i]) next[m.metric_slug] = results[i] })
    seriesBySlug.value = next
  } finally {
    if (mine === seq) loading.value = false
  }
}

async function loadDetail() {
  if (!open.value) return
  const mine = ++seq
  loading.value = true
  error.value = ''
  try {
    const result = await api.series({
      metric: metric.value, agg: agg.value || open.value.default_agg,
      from: props.range.from, to: props.range.to,
    })
    if (mine === seq) detail.value = result
  } catch (e) {
    if (mine === seq && !e.unauthorized) error.value = e.message
  } finally {
    if (mine === seq) loading.value = false
  }
}

watch(() => props.target, go)
watch(area, () => { seriesBySlug.value = {}; loadArea() })
watch(metric, (slug) => {
  detail.value = null
  agg.value = open.value?.default_agg || ''
  if (slug) loadDetail()
  else loadArea()
})
watch(agg, (value, old) => { if (metric.value && old && value !== old) loadDetail() })
watch(() => props.range, () => (metric.value ? loadDetail() : loadArea()), { deep: true })

loadCatalog()

/* The area grid shows what was recorded in the range first, and names what was
 * not rather than drawing a row of empty charts. */
const withData = computed(() => metrics.value.filter((m) => seriesBySlug.value[m.metric_slug]?.points?.length))
const without = computed(() => metrics.value.filter((m) => !seriesBySlug.value[m.metric_slug]?.points?.length))

/* The readings worth offering. A day's total is the only sensible view of
 * something that adds up — the "lowest" step sample of a day is a number about
 * the pedometer, not the person — so those get no choice at all. */
const aggOptions = computed(() =>
  !open.value || open.value.cumulative
    ? []
    : ['avg', 'min', 'max'].filter((a) => open.value.allowed_aggs.includes(a)),
)

const isSleep = computed(() => metric.value === 'sleep_analysis')
const unit = computed(() => (open.value ? unitFor(open.value.metric_slug, open.value.unit) : ''))
const stats = computed(() => {
  const pts = (detail.value?.points ?? []).filter((p) => p.value != null)
  if (!pts.length) return null
  const values = pts.map((p) => p.value)
  const decimals = Math.max(...values) < 10 ? 2 : Math.max(...values) < 100 ? 1 : 0
  const show = (v) => (isSleep.value ? hoursMinutes(v) : num(v, decimals))
  const last = pts[pts.length - 1]
  return [
    { label: 'Latest', value: show(last.value), sub: dayLabel(last.date) },
    { label: 'Average', value: show(values.reduce((a, b) => a + b, 0) / values.length), sub: `over ${pts.length} days` },
    { label: 'Lowest', value: show(Math.min(...values)), sub: dayLabel(pts[values.indexOf(Math.min(...values))].date) },
    { label: 'Highest', value: show(Math.max(...values)), sub: dayLabel(pts[values.indexOf(Math.max(...values))].date) },
  ]
})
</script>

<template>
  <div class="browse">
    <nav class="areas" aria-label="Areas of health">
      <button
        v-for="c in categories" :key="c.key" class="area"
        :class="{ active: c.key === area }" :aria-current="c.key === area ? 'page' : undefined"
        @click="area = c.key; metric = ''"
      >
        <span class="area-icon" :style="{ color: AREAS[c.key]?.color }"><Icon :name="AREAS[c.key]?.icon || 'other'" :size="18" /></span>
        <span class="area-name">{{ c.label }}</span>
        <span class="area-count">{{ c.metrics.length }}</span>
      </button>
    </nav>

    <div class="content">
      <slot name="filters" />
      <p v-if="error" class="error">{{ error }}</p>

      <!-- ── One metric ───────────────────────────────────────────────── -->
      <template v-if="open">
        <button class="back" @click="metric = ''"><Icon name="back" :size="16" /> {{ current?.label }}</button>
        <h2 class="title">{{ open.label }}</h2>

        <div v-if="stats" class="stats">
          <div v-for="s in stats" :key="s.label" class="card stat">
            <span class="stat-label">{{ s.label }}</span>
            <span class="stat-value">{{ s.value }}<small v-if="unit && !isSleep"> {{ unit }}</small></span>
            <span class="stat-sub">{{ s.sub }}</span>
          </div>
        </div>

        <div v-if="aggOptions.length > 1" class="aggs" role="group" aria-label="What each day shows">
          <span class="muted">Each day shows</span>
          <button
            v-for="option in aggOptions" :key="option" class="chip"
            :class="{ active: agg === option }" :aria-pressed="agg === option"
            @click="agg = option"
          >{{ AGG_WORDS[option] || option }}</button>
        </div>

        <ChartCard
          v-if="detail" :series="detail" :title="open.label" :unit="open.unit"
          :cumulative="(agg || open.default_agg) === 'sum'" :refreshing="loading" :height="300"
        />
        <p class="muted since">
          Recorded since {{ dayLabel(open.first_sample) }} · most recently {{ dayLabel(open.last_sample, true) }}
        </p>
      </template>

      <!-- ── One area ─────────────────────────────────────────────────── -->
      <template v-else-if="current">
        <h2 class="title">{{ current.label }}</h2>
        <div v-if="loading && !withData.length" class="card empty">Loading…</div>
        <div class="grid" :class="{ refreshing: loading && withData.length }">
          <div
            v-for="m in withData" :key="m.metric_slug" class="chart-link"
            role="link" tabindex="0" :aria-label="`Open ${m.label}`"
            @click="metric = m.metric_slug" @keydown.enter="metric = m.metric_slug"
          >
            <ChartCard
              :series="seriesBySlug[m.metric_slug]" :title="m.label" :unit="m.unit"
              :cumulative="m.default_agg === 'sum'"
            />
          </div>
        </div>
        <div v-if="!loading && without.length" class="card none">
          <strong>Nothing recorded in this range</strong>
          <ul>
            <li v-for="m in without" :key="m.metric_slug">
              <button class="linkbtn" @click="metric = m.metric_slug">{{ m.label }}</button>
              <span class="muted"> — last recorded {{ dayLabel(m.last_sample, true) }}</span>
            </li>
          </ul>
        </div>
      </template>
    </div>
  </div>
</template>

<style scoped>
.browse { display: grid; grid-template-columns: 210px minmax(0, 1fr); gap: 24px; align-items: start; }

.areas { display: flex; flex-direction: column; gap: 2px; position: sticky; top: 16px; }
.area {
  display: flex; align-items: center; gap: 10px; padding: 8px 10px;
  background: none; border: 0; border-radius: 10px; font: inherit; font-size: 14px;
  color: var(--text-secondary); text-align: left;
}
.area:hover { background: var(--surface-1); color: var(--text-primary); }
.area.active { background: var(--surface-1); color: var(--text-primary); font-weight: 650; box-shadow: 0 0 0 1px var(--border); }
.area-icon {
  width: 28px; height: 28px; border-radius: 8px; display: grid; place-items: center; flex: none;
  background: color-mix(in srgb, currentColor 13%, transparent);
}
.area-name { flex: 1; }
.area-count { font-size: 12px; color: var(--text-muted); font-weight: 400; }

.title { font-size: 24px; font-weight: 700; letter-spacing: -0.02em; margin: 0 0 14px; }
.back {
  display: inline-flex; align-items: center; gap: 4px; background: none; border: 0; padding: 0;
  font: inherit; font-size: 13px; color: var(--text-secondary); margin-bottom: 8px;
}
.back:hover { color: var(--text-primary); }

.chart-link { cursor: pointer; border-radius: var(--radius); min-width: 0; }
.chart-link:hover :deep(.card) { border-color: var(--axis); }
.chart-link:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }

.stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 12px; margin-bottom: 14px; }
.stat { display: flex; flex-direction: column; gap: 2px; padding: 12px 16px; }
.stat-label { font-size: 12px; color: var(--text-muted); }
.stat-value { font-size: 24px; font-weight: 700; letter-spacing: -0.02em; }
.stat-value small { font-size: 12px; font-weight: 500; color: var(--text-secondary); letter-spacing: 0; }
.stat-sub { font-size: 12px; color: var(--text-muted); }

.aggs { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; margin-bottom: 14px; }
.since { margin-top: 10px; }

.none { margin-top: 16px; font-size: 14px; }
.none ul { margin: 8px 0 0; padding-left: 18px; line-height: 1.8; }
.none .linkbtn { font-size: 13px; }

@media (max-width: 860px) {
  .browse { grid-template-columns: minmax(0, 1fr); gap: 14px; }
  .areas { flex-direction: row; overflow-x: auto; position: static; scrollbar-width: none; padding-bottom: 2px; }
  .area { flex: none; padding: 6px 12px 6px 6px; border-radius: 999px; box-shadow: 0 0 0 1px var(--border); }
  .area-count { display: none; }
}
</style>
