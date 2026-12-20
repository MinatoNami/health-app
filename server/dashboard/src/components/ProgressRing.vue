<script setup>
/* One ring: how far today has got towards a target.
 *
 * A full turn is the target. Past it the ring stays full and says so with a
 * tick rather than lapping itself — a second lap reads as a different chart.
 */
import { computed } from 'vue'

const props = defineProps({
  progress: { type: Number, default: null }, // 0–1+, null when there is no target yet
  size: { type: Number, default: 112 },
  stroke: { type: Number, default: 10 },
  color: { type: String, default: 'var(--accent)' },
  label: { type: String, default: '' },
})

const r = computed(() => (props.size - props.stroke) / 2)
const c = computed(() => 2 * Math.PI * r.value)
const shown = computed(() => Math.max(0, Math.min(1, props.progress ?? 0)))
const done = computed(() => (props.progress ?? 0) >= 1)
</script>

<template>
  <div class="ring" :style="{ width: size + 'px', height: size + 'px' }">
    <svg :width="size" :height="size" :viewBox="`0 0 ${size} ${size}`" role="img" :aria-label="label">
      <circle :cx="size / 2" :cy="size / 2" :r="r" fill="none" :stroke="color" :stroke-width="stroke" opacity="0.16" />
      <circle
        v-if="shown > 0"
        :cx="size / 2" :cy="size / 2" :r="r" fill="none"
        :stroke="color" :stroke-width="stroke" stroke-linecap="round"
        :stroke-dasharray="`${c * shown} ${c}`"
        :transform="`rotate(-90 ${size / 2} ${size / 2})`"
        class="arc"
      />
    </svg>
    <div class="ring-center">
      <slot />
      <span v-if="done" class="ring-done" :style="{ color }" aria-hidden="true">✓</span>
    </div>
  </div>
</template>

<style scoped>
.ring { position: relative; flex: none; }
.ring svg { display: block; }
.arc { transition: stroke-dasharray 500ms ease; }
.ring-center {
  position: absolute; inset: 0; display: flex; flex-direction: column;
  align-items: center; justify-content: center; text-align: center; line-height: 1.15;
}
.ring-done { font-size: 13px; font-weight: 700; margin-top: 2px; }
@media (prefers-reduced-motion: reduce) { .arc { transition: none; } }
</style>
