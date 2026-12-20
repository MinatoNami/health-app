<script setup>
/* A small line for "which way has this been going" — no axes, no numbers.
 *
 * Positioned by date so a gap in the readings looks like a gap, and with the
 * usual range drawn as a band behind it when there is one: the band is what
 * turns a wiggle into "normal for you" at a glance. The value itself is always
 * printed beside the chart, never left to be read off it.
 */
import { computed } from 'vue'

const props = defineProps({
  points: { type: Array, default: () => [] }, // [{ date, value }]
  low: { type: Number, default: null },
  high: { type: Number, default: null },
  color: { type: String, default: 'var(--accent)' },
  height: { type: Number, default: 40 },
})

const W = 200
const PAD = 5

const geo = computed(() => {
  const pts = props.points.filter((p) => p.value != null)
  if (pts.length < 2) return null
  const t = (p) => new Date(p.date + 'T00:00:00').getTime()
  const values = pts.map((p) => p.value)
  if (props.low != null) values.push(props.low, props.high)
  let min = Math.min(...values)
  let max = Math.max(...values)
  if (min === max) { min -= 1; max += 1 }
  const t0 = t(pts[0])
  const span = t(pts[pts.length - 1]) - t0 || 1
  const x = (p) => PAD + ((t(p) - t0) / span) * (W - PAD * 2)
  const y = (v) => PAD + (1 - (v - min) / (max - min)) * (props.height - PAD * 2)
  const line = pts.map((p, i) => `${i ? 'L' : 'M'}${x(p).toFixed(1)},${y(p.value).toFixed(1)}`).join(' ')
  const last = pts[pts.length - 1]
  return {
    line,
    end: { x: x(last), y: y(last.value) },
    band: props.low != null ? { y: y(props.high), h: Math.max(2, y(props.low) - y(props.high)) } : null,
  }
})
</script>

<template>
  <svg v-if="geo" class="spark" :viewBox="`0 0 ${W} ${height}`" preserveAspectRatio="none" aria-hidden="true">
    <rect v-if="geo.band" x="0" :y="geo.band.y" :width="W" :height="geo.band.h" :fill="color" opacity="0.1" rx="3" />
    <path :d="geo.line" fill="none" :stroke="color" stroke-width="2" stroke-linejoin="round" stroke-linecap="round" vector-effect="non-scaling-stroke" />
    <circle :cx="geo.end.x" :cy="geo.end.y" r="3.5" :fill="color" stroke="var(--surface-1)" stroke-width="2" vector-effect="non-scaling-stroke" />
  </svg>
  <div v-else class="spark-empty" :style="{ height: height + 'px' }" />
</template>

<style scoped>
.spark { width: 100%; display: block; overflow: visible; }
</style>
