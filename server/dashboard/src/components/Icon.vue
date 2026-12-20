<script setup>
/* The handful of glyphs the app uses, drawn on one 24px grid with one stroke
 * so they read as a set. Decorative everywhere: each sits beside its word. */
defineProps({ name: { type: String, required: true }, size: { type: Number, default: 20 } })

const PATHS = {
  today: 'M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6l1.4 1.4M17 17l1.4 1.4M5.6 18.4 7 17M17 7l1.4-1.4M12 8a4 4 0 1 0 0 8 4 4 0 0 0 0-8z',
  browse: 'M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z',
  ask: 'M4 5h16v11H9l-5 4z',
  settings: 'M4 7h10M18 7h2M4 12h4M12 12h8M4 17h12M20 17h0M16 5v4M10 10v4M18 15v4',
  activity: 'M12 3c1 3 4 4.5 4 8.5a4 4 0 0 1-8 0c0-1.5.6-2.6 1.5-3.5C9.8 9.5 11 7 12 3zM8 14a4 4 0 0 0 8 0',
  heart: 'M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z',
  sleep: 'M20 14.5A8 8 0 0 1 9.5 4 8 8 0 1 0 20 14.5z',
  body: 'M5 4h14v16H5zM9 8h6M12 8v3',
  workouts: 'M14 5a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3zM7 21l3-6 3 2v4M10 15l1-6 4 1 2 3M11 9 7 10l-1 3',
  mobility: 'M13 5a1.5 1.5 0 1 0 0-3 1.5 1.5 0 0 0 0 3zM10 21l2-6-2-3 1-5 4 3 3 1M11 7l-3 2-1 3M14 15l2 6',
  hearing: 'M8 10a4 4 0 1 1 8 0c0 3-3 3.5-3 6a2.5 2.5 0 0 1-5 0M4 10a8 8 0 0 1 2.3-5.6M20 10a8 8 0 0 0-2.3-5.6',
  nutrition: 'M12 7c-2-2-6-1.5-6 3 0 4 3 9 6 9s6-5 6-9c0-4.5-4-5-6-3zM12 7c0-2 1-3.5 3-4',
  other: 'M5 12h.01M12 12h.01M19 12h.01',
  up: 'M6 15l6-6 6 6',
  down: 'M6 9l6 6 6-6',
  right: 'M9 6l6 6-6 6',
  back: 'M15 6l-6 6 6 6',
  alert: 'M12 4 3 20h18zM12 10v5M12 17.5v.5',
}
</script>

<template>
  <svg
    :width="size" :height="size" viewBox="0 0 24 24" fill="none" stroke="currentColor"
    stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"
  >
    <path :d="PATHS[name] || PATHS.other" />
  </svg>
</template>
