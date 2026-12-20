<script setup>
/* The last seven days as bars, today last and drawn lighter because it is
 * still running. A line marks the target so "did I get there" is answered by
 * whether the bar crosses it, not by reading a number. */
import { computed } from 'vue'

const props = defineProps({
  days: { type: Array, default: () => [] }, // [{ date, value }]
  target: { type: Number, default: null },
  color: { type: String, default: 'var(--accent)' },
})

const max = computed(() => Math.max(props.target ?? 0, ...props.days.map((d) => d.value ?? 0), 1) * 1.08)
const letter = (iso) => new Date(iso + 'T12:00:00').toLocaleDateString(undefined, { weekday: 'narrow' })
</script>

<template>
  <div class="week" aria-hidden="true">
    <div class="week-plot">
      <div v-if="target" class="week-target" :style="{ bottom: (target / max) * 100 + '%' }" />
      <div v-for="(d, i) in days" :key="d.date" class="week-col">
        <div
          class="week-bar"
          :class="{ today: i === days.length - 1, met: target && d.value >= target }"
          :style="{ height: Math.max(d.value ? 4 : 0, ((d.value ?? 0) / max) * 100) + '%', background: color }"
        />
      </div>
    </div>
    <div class="week-days">
      <span v-for="(d, i) in days" :key="d.date" :class="{ today: i === days.length - 1 }">{{ letter(d.date) }}</span>
    </div>
  </div>
</template>

<style scoped>
.week { width: 100%; }
.week-plot { position: relative; display: flex; gap: 4px; height: 36px; align-items: flex-end; }
.week-col { flex: 1; height: 100%; display: flex; align-items: flex-end; }
.week-bar { width: 100%; border-radius: 3px 3px 1px 1px; opacity: 0.4; }
.week-bar.met { opacity: 0.9; }
.week-bar.today { opacity: 0.4; outline: 1.5px solid var(--text-secondary); outline-offset: 1px; }
.week-bar.today.met { opacity: 0.9; }
.week-target { position: absolute; left: 0; right: 0; border-top: 1.5px dashed var(--axis); }
.week-days { display: flex; gap: 4px; margin-top: 5px; }
.week-days span { flex: 1; text-align: center; font-size: 10px; color: var(--text-muted); }
.week-days span.today { color: var(--text-primary); font-weight: 700; }
</style>
