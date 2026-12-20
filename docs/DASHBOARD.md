# The dashboard

Vue 3 + Vite, built by `./deploy.sh` and served as static files by nginx at
`/health-app/`. Sign in with the same account the phone uses. It was at
`/dashboard/` until the gateway took over routing; that path still redirects.

That prefix is set by `base` in `vite.config.js` and baked into every asset URL
at build time, so it has to match wherever nginx serves the files from. The API
calls do not carry it — they stay root-absolute on `/v1/`, the same routes the
phone uses.

Same-origin, session-cookie auth, CSRF token echoed on unsafe methods. There is
no build-time API host — the dashboard is served by the server it talks to.

---

## Views

Four tabs. On phones they are a fixed bar along the bottom, where a thumb
reaches; on wider screens they sit in the top bar.

| Tab | What it is |
|---|---|
| **Today** | How today is going, your latest numbers, and whether anything needs attention |
| **Browse** | Every metric, filed by area of health |
| **Ask** | The chat (formerly Insights), unchanged inside |
| **Settings** | Goals first, then where processing happens, retention, answer feedback, and "Download your data" |

**Why this shape.** The first screen used to answer "what moved against my
28-day baseline", in an analyst's vocabulary: coverage, baseline, steady. A
person opening a health app asks something else — how is today going, what are
my latest numbers, does anything need attention — and looks for a metric by
area, not in a 60-item dropdown sorted by sample count. So the first screen
answers those three questions in order, and finding a metric is a matter of
picking an area. The numbers underneath are the same; see
[ANALYSIS.md](ANALYSIS.md#the-home-screen).

### Today

- A greeting, then today's activity as three progress rings — steps, active
  energy, exercise — each against your goal if you set one and otherwise your
  usual day, with the last 7 days as bars beside it. The ring says which it is.
- Distance, flights climbed, daylight, and this week's exercise against the
  150-minute weekly guideline.
- **This week**: notable changes as plain sentences ("Resting heart rate is
  down 3 bpm this week"), plus a line for anything that stopped being tracked.
- **Heart** and **Body** cards: latest value, a sparkline with a band for your
  usual range, and the status in words (usual, above, below, still learning,
  or an old reading).
- Recent workouts.
- **Sleep**: last night, or a statement that tracking stopped and how to
  resume it.
- A link into Ask.

### Browse

Areas — Activity, Heart, Sleep, Body, Workouts, Mobility, Hearing, Nutrition,
Other — in a side list, or a row of chips on phones. Each area is a grid of
charts over the chosen range. Metrics with nothing in that range are listed by
name with when they were last recorded, so "no chart" never looks like "not
tracked". Opening a metric shows Latest, Average, Lowest and Highest and, for
non-cumulative metrics only, a choice of daily average, lowest or highest —
worded that way rather than avg/min/max. A daily total has no "lowest reading",
so cumulative metrics don't offer the choice.

The range filter appears on Browse and above the download in Settings; Today is
always today, and Ask has no date to scope.

## Ask

Three columns: the chats you have had, the one you are having, and the numbers
it is built from.

- **Sidebar** — projects (expandable, with their standing context and an
  instructions editor), then loose chats under Today / Yesterday / Previous 7
  days. Search is server-side so it reaches question bodies, not just titles.
  Row menu: rename, move to project, download as Markdown or JSON, archive,
  delete. "Load older chats" pages; "Show archived" toggles.
- **Transcript** — the conversation, with a thumb and a note under every stored
  answer, and a seam where compaction folded the earlier part.
- **Context rail** — this week against your 28-day baseline, so what the answer
  was built from stays in view while you read it.

The header carries the chat title, its project, measured context use once it
passes 50%, and **Download** / **Compact**.

Below 1180px the rail drops; below 860px the sidebar becomes a drawer. A 220px
list next to a 100px transcript is two unusable things instead of one usable one.

Everything explanatory — how the windows are chosen, where processing happens,
goals, retention — lives in Settings. It is read once; it was costing a
paragraph a day on Ask.

**Download your data** is the last section of Settings: pick metrics and a
range, see the row count, download CSV. It was a tab of its own, used rarely
enough that it was taking prime navigation space.

---

## Settings → Answer feedback

The feedback loop, as a panel: how many answers you have judged, the current
prompt version, whether rated answers survive retention, then the same tally
grouped by model and by prompt version, and the answers you marked unhelpful
with their notes.

A group appears only when there is more than one to compare — a single row
labelled "by model" is a table saying nothing.

---

## Layout

```
dashboard/src/
├── main.js               mounts App, imports the stylesheet package
├── api.js                every endpoint, one place
├── App.vue               shell: sign-in, the four tabs, the range filter
├── styles/
│   ├── index.css         @imports the rest, in cascade order
│   ├── tokens.css        design tokens, light and dark
│   ├── base.css          reset, document defaults, text utilities
│   ├── layout.css        app frame, topbar, filter row, cards, sign-in
│   ├── controls.css      buttons, chips, inputs, checkboxes
│   ├── data.css          tiles, tables, deltas, chart tooltip
│   └── chat.css          bubbles and the parts of a structured answer
├── components/
│   ├── ChatMessage.vue   one turn, with its rating controls
│   ├── ChatSidebar.vue   history, projects, search, row menus
│   ├── ContextRail.vue   the measured week beside the conversation
│   ├── ProgressRing.vue, Sparkline.vue, WeekBars.vue   today's rings, the usual-range sparkline, 7-day bars
│   ├── Icon.vue          the tab and card icons
│   ├── LineChart.vue, ColumnChart.vue, ChartCard.vue
│   └── FilterBar.vue, CoverageStrip.vue, Findings.vue
└── views/
    ├── TodayView.vue, BrowseView.vue, InsightsView.vue (the Ask tab),
    └── SettingsView.vue, ExportView.vue (shown at the bottom of Settings)
```

---

## Styling

**Shared rules live in `styles/`, split by what a rule *is*.** A component keeps
only styling nobody else could want — its own grid, its own one-off spacing.

The rule of thumb: if you find yourself copying a block from one component into
another, it belongs in the package instead. That is not tidiness. The chart
tooltip was once declared identically in `LineChart` and `ColumnChart`, and a
change to one would have silently made the two charts disagree.

The chat rules are **namespaced** — `.chat-row`, `.chat-bubble`,
`.answer-summary` — rather than lifted as-is. `.summary` is fine inside one
scoped component and a collision waiting to happen in a global sheet.

**Tokens carry the theme.** Light values on bare `:root`, dark redefined under
both `prefers-color-scheme` and `[data-theme='dark']`. Status colours are split
by job: `--status-warning` is a good amber *bar* and scores 1.79:1 as text, so
`--warning-text` is the one that clears 4.5:1. Never set a caption in a fill
colour.

**One hue per area, for marks only.** `--area-activity`, `--area-heart`,
`--area-sleep` and the rest colour rings, bars and lines so an area is
recognisable at a glance. They are never used for text, and never carry
meaning alone (see below) — status still has its own tokens.

**One accent carries interaction; everything else is ink.** Status colour is
reserved for state and stays rare, or the page reads as a traffic light. In a
metric row only the delta is tinted — colouring the delta, the coverage bar and
the confidence word turns six metrics into eighteen coloured things.

**Colour is never the only channel.** Every chart ships direct labels and a
table view; the safety banner carries words as well as a tint; a pressed thumb
is filled *and* `aria-pressed`.

---

## Charts and today

Charts measure their container's width (a `ResizeObserver`) and draw at that
size, rather than scaling a fixed 640px viewBox — which made text and strokes
shrink with the screen and left phones with unreadable axes.

Today is still running, so its point is drawn partial — a faint bar, or a
hollow end marker with "so far" — rather than hidden or drawn as a whole day.
Nightly metrics are the exception: their "today" is last night, which is over
(`NIGHTLY` in `format.js`). Units go through `unitFor` everywhere, and axis ticks
keep the decimals their step needs. Percentages arrive from the server already
converted from HealthKit's fraction — nothing here rescales them.

---

## Timezone

Every endpoint that slices by day takes `tz`, and the dashboard sends the
browser's IANA name on all of them. Without it the server falls back to
`DISPLAY_TIMEZONE` — right until you open the dashboard from another country, at
which point "yesterday" quietly becomes somebody else's and every daily total
shifts by the offset.

---

## Building

```bash
cd server/dashboard
npm install
npm run build      # ./deploy.sh does this and publishes dist/
```

---

See also: [CHAT.md](CHAT.md) for how conversations work, and
[ANALYSIS.md](ANALYSIS.md) for what the numbers mean.
