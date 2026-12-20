"""The home screen: today so far, then each area of health in plain terms.

Everything else in the analysis layer answers "what changed against my
baseline", which is the right question for an insight and the wrong one for the
first screen. Somebody opening a health app wants to know where today stands,
what their latest readings are, and whether anything needs their attention —
in that order, in words they would use themselves.

So this module is a *presentation* of numbers the rest of the layer already
computes, not a second analysis:

- **Activity** — today so far for the three things a watch counts all day,
  each against a target. The target is the person's own goal where they set
  one and otherwise their typical day, so the ring means something from the
  first launch instead of waiting on a settings screen.
- **Highlights** — the same notable changes the morning brief ranks, written as
  sentences. Phrased here so the phone and the dashboard say the same thing.
- **Heart and body** — the latest reading, when it was taken, and the range of
  the person's own recent readings to judge it by.
- **Sleep and workouts** — the last night and the recent sessions, or a plain
  statement that tracking stopped and when.

Today is partial and is labelled as today everywhere it appears. It is never
averaged into anything: the typical day and every range are built from
complete days only, the rule the rest of the layer is organised around.
"""

import statistics
from datetime import date, datetime, timedelta

from . import analytics, health_analysis
from .models import Goal

# Complete days behind a "typical day" and a usual range.
TYPICAL_DAYS = 28
# Fewer than this and a range is whatever those few days happened to be.
MIN_TYPICAL_DAYS = 7
# How far back a latest reading may reach before the card says it is old.
VITAL_LOOKBACK_DAYS = 120
STALE_AFTER_DAYS = 14
SPARK_DAYS = 30

# (slug, label, daily aggregation, unit to print, scale, decimals)
RINGS = [
    ("step_count", "Steps", "sum", "steps", 1.0, 0),
    ("active_energy_burned", "Active energy", "sum", "kcal", 1.0, 0),
    ("apple_exercise_time", "Exercise", "sum", "min", 1.0, 0),
]
ALSO_TODAY = [
    ("distance_walking_running", "Distance", "sum", "km", 0.001, 1),
    ("flights_climbed", "Flights climbed", "sum", "floors", 1.0, 0),
    ("time_in_daylight", "Daylight", "sum", "min", 1.0, 0),
]

# (slug, label, unit to print, decimals, direction)
HEART = [
    ("resting_heart_rate", "Resting heart rate", "BPM", 0, "lower_better"),
    ("heart_rate_variability_sdnn", "Heart rate variability", "ms", 0, "higher_better"),
    ("walking_heart_rate_average", "Walking heart rate", "BPM", 0, "lower_better"),
    ("oxygen_saturation", "Blood oxygen", "%", 0, "neutral"),
    ("vo2_max", "Cardio fitness", "VO₂ max", 1, "higher_better"),
]
BODY = [
    ("body_mass", "Weight", "kg", 1, "neutral"),
    ("body_fat_percentage", "Body fat", "%", 1, "neutral"),
    ("lean_body_mass", "Lean mass", "kg", 1, "neutral"),
    ("body_mass_index", "BMI", "", 1, "neutral"),
]

# What a highlight may be written about, and how its change is best said: a
# daily total moves in percent ("steps up 30%"), a reading in its own unit
# ("resting heart rate down 3 bpm") — nobody thinks of their pulse in percent.
HIGHLIGHTS = [
    ("step_count", "Steps", "are", "pct"),
    ("apple_exercise_time", "Exercise minutes", "are", "pct"),
    ("active_energy_burned", "Active energy", "is", "pct"),
    ("resting_heart_rate", "Resting heart rate", "is", "abs"),
    ("heart_rate_variability_sdnn", "Heart rate variability", "is", "abs"),
    ("sleep_analysis", "Sleep", "is", "pct"),
    ("body_mass", "Weight", "is", "abs"),
    ("vo2_max", "Cardio fitness", "is", "abs"),
]

# Tracking that stopped is worth one line on the home screen; these are the
# areas a person would notice missing.
WATCHED = [
    ("sleep_analysis", "Sleep", "Wear your watch to bed to pick it back up."),
    ("body_mass", "Weight", "Step on the scale to pick it back up."),
    ("resting_heart_rate", "Resting heart rate", "Check that your watch is syncing."),
    ("step_count", "Steps", "Check that your phone is syncing."),
]
STOPPED_AFTER_DAYS = {"body_mass": 21}
DEFAULT_STOPPED_AFTER = 4


def _number(value: float, decimals: int = 0) -> str:
    if decimals == 0:
        return f"{round(value):,}"
    return f"{value:,.{decimals}f}"


def _series(slug: str, agg: str, start_day: date, end_day: date, tz_name, scale=1.0) -> dict:
    """Daily values keyed by day, both ends inclusive."""
    start, end = health_analysis._bounds(start_day, end_day, tz_name)
    if slug == "sleep_analysis":
        payload = analytics.sleep_hours(start, end, tz_name)
    else:
        payload = analytics.daily_series(slug, start, end, agg, tz_name=tz_name)
    return {
        date.fromisoformat(p["date"]): p["value"] * scale
        for p in payload["points"]
        if p["value"] is not None
    }


def _usual_range(values: list[float]) -> tuple[float, float] | None:
    """The middle of the person's own recent readings.

    The 10th to 90th percentile rather than min to max: one odd night should
    not widen "usual" until nothing can fall outside it.
    """
    if len(values) < MIN_TYPICAL_DAYS:
        return None
    cuts = statistics.quantiles(values, n=10, method="inclusive")
    return cuts[0], cuts[-1]


def _goals() -> dict[str, float]:
    return {
        goal.metric_slug: goal.target_value
        for goal in Goal.objects.filter(active=True, cadence=Goal.Cadence.DAILY)
    }


def _activity(today: date, tz_name) -> dict:
    goals = _goals()
    first = today - timedelta(days=TYPICAL_DAYS)

    def entry(slug, label, agg, unit, scale, decimals):
        if slug == "distance_walking_running":
            # Metres from HealthKit by default, kilometres where the phone was
            # told to prefer them. Read from the rows rather than assumed.
            stored = (
                analytics.live_records()
                .filter(metric_slug=slug)
                .order_by("-start")
                .values_list("unit", flat=True)
                .first()
            )
            scale = 1.0 if stored == "km" else 0.001
        series = _series(slug, agg, first, today, tz_name, scale)
        if not series:
            return None
        complete = [v for d, v in series.items() if d < today]
        typical = statistics.median(complete) if len(complete) >= MIN_TYPICAL_DAYS else None
        goal = goals.get(slug)
        target = goal or typical
        value = series.get(today, 0.0)
        return {
            "metric_slug": slug,
            "label": label,
            "unit": unit,
            "value": round(value, decimals),
            "typical": round(typical, decimals) if typical is not None else None,
            "goal": goal,
            "target": round(target, decimals) if target else None,
            # Which of the two the target is, so the screen can say "of your
            # goal" or "of your usual day" and never present a habit as an aim.
            "target_basis": "goal" if goal else ("typical" if typical is not None else None),
            "progress": round(min(value / target, 9.99), 3) if target else None,
            "week": [
                {
                    "date": (today - timedelta(days=back)).isoformat(),
                    "value": round(series[today - timedelta(days=back)], decimals)
                    if (today - timedelta(days=back)) in series
                    else None,
                }
                for back in range(6, -1, -1)
            ],
        }

    rings = [e for e in (entry(*spec) for spec in RINGS) if e]
    also = [e for e in (entry(*spec) for spec in ALSO_TODAY) if e]
    return {"rings": rings, "also": also}


def _vital(slug, label, unit, decimals, direction, today: date, tz_name) -> dict | None:
    series = _series(slug, "avg", today - timedelta(days=VITAL_LOOKBACK_DAYS), today, tz_name)
    if not series:
        return None
    days = sorted(series)
    latest_day = days[-1]
    latest = series[latest_day]

    # The range is the readings *before* the latest one, so a reading is never
    # judged against a range it helped to set.
    window_start = latest_day - timedelta(days=TYPICAL_DAYS * 2)
    earlier = [series[d] for d in days[:-1] if d >= window_start]
    usual = _usual_range(earlier)

    status = "learning"
    if usual:
        low, high = usual
        # Half a display unit of slack: 58.4 against a range ending at 58 is
        # the same number once both are printed.
        slack = 0.5 * 10**-decimals
        status = "below" if latest < low - slack else "above" if latest > high + slack else "usual"

    # Against the reading closest to a month earlier, for the things people
    # follow as a direction rather than a level.
    month_ago = latest_day - timedelta(days=30)
    past = [d for d in days if d <= month_ago]
    change = latest - series[past[-1]] if past and (month_ago - past[-1]).days <= 14 else None

    spark_from = today - timedelta(days=SPARK_DAYS * (3 if slug in {"vo2_max"} else 1) - 1)
    return {
        "metric_slug": slug,
        "label": label,
        "unit": unit,
        "decimals": decimals,
        "direction": direction,
        "value": round(latest, decimals),
        "date": latest_day.isoformat(),
        "days_ago": (today - latest_day).days,
        "stale": (today - latest_day).days > STALE_AFTER_DAYS,
        "usual_low": round(usual[0], decimals) if usual else None,
        "usual_high": round(usual[1], decimals) if usual else None,
        "status": status,
        "change_30d": round(change, decimals) if change is not None else None,
        "spark": [
            {"date": d.isoformat(), "value": round(series[d], max(decimals, 1))}
            for d in days
            if d >= spark_from
        ],
    }


def _sleep(today: date, tz_name) -> dict | None:
    seen = health_analysis.last_recorded("sleep_analysis")
    if not seen:
        return None
    last_day = seen.astimezone(analytics.zone(tz_name)).date()
    days_since = max(0, (today - last_day).days)

    nights = _series("sleep_analysis", "sum", today - timedelta(days=TYPICAL_DAYS), today, tz_name)
    recent = days_since <= 2 and bool(nights)
    payload = {
        "status": "recent" if recent else "stopped",
        "last_recorded": last_day.isoformat(),
        "days_since": days_since,
        "last_night": None,
        "average_hours": None,
        "nights": [],
    }
    if recent:
        latest = max(nights)
        week = [v for d, v in nights.items() if d > today - timedelta(days=7)]
        payload["last_night"] = {
            "date": latest.isoformat(),
            "hours": round(nights[latest], 2),
            "is_last_night": latest == today,
        }
        payload["average_hours"] = round(statistics.fmean(week), 2) if week else None
        payload["nights"] = [
            {
                "date": (today - timedelta(days=back)).isoformat(),
                "value": round(nights[today - timedelta(days=back)], 2)
                if (today - timedelta(days=back)) in nights
                else None,
            }
            for back in range(6, -1, -1)
        ]
    return payload


def _workouts(today: date, tz_name) -> dict:
    month = health_analysis.workouts(days=TYPICAL_DAYS, as_of=today, tz_name=tz_name, limit=6)
    week = health_analysis.workouts(days=7, as_of=today, tz_name=tz_name, limit=0)
    return {
        "this_week": {"count": week["total_workouts"], "minutes": week["total_minutes"]},
        "last_28_days": {
            "count": month["total_workouts"],
            "minutes": month["total_minutes"],
            "per_week": month["per_week"],
        },
        "by_activity": month["by_activity"],
        "recent": month["recent"],
    }


def _tone(direction: str, delta: float) -> str:
    if direction == "higher_better":
        return "good" if delta > 0 else "attention"
    if direction == "lower_better":
        return "good" if delta < 0 else "attention"
    return "neutral"


def _highlights(tz_name) -> list[dict]:
    present = set(health_analysis.available_metrics())
    out = []
    for slug, label, verb, style in HIGHLIGHTS:
        if slug not in present:
            continue
        c = health_analysis.compare_to_baseline(slug, tz_name=tz_name)
        if (
            c["significance"] != "notable"
            or c["confidence"] in ("insufficient", "low")
            or c["change"] is None
            or c["change_pct"] is None
        ):
            continue
        spec = health_analysis.METRICS[slug]
        # Printed to the precision a person reads it at. The analysis keeps a
        # decimal on HRV; "51.0 ms against 41.4" is a lab report, not a sentence.
        decimals = 0 if slug == "heart_rate_variability_sdnn" else spec.decimals
        unit = analytics.spoken_unit(slug, spec.unit)
        up = c["change"] > 0
        current, baseline = c["current"]["value"], c["baseline"]["value"]

        if slug == "sleep_analysis":
            minutes = abs(round(c["change"] * 60))
            size = f"{minutes} min a night"
            now, before = _hours(current), _hours(baseline)
        elif style == "pct":
            size = f"{abs(c['change_pct']):.0f}%"
            now = f"{_number(current, decimals)} {unit}".strip()
            before = _number(baseline, decimals)
        else:
            size = f"{_number(abs(c['change']), decimals)} {unit}".strip()
            now = f"{_number(current, decimals)} {unit}".strip()
            before = _number(baseline, decimals)

        per_day = " a day" if spec.daily == "sum" and slug != "sleep_analysis" else ""
        out.append(
            {
                "metric_slug": slug,
                "tone": _tone(spec.direction, c["change"]),
                "direction": "up" if up else "down",
                "title": f"{label} {verb} {'up' if up else 'down'} {size} this week",
                "detail": (
                    f"Averaging {now}{per_day} over the last 7 days, "
                    f"compared with {before} over the four weeks before."
                ),
                "change_pct": c["change_pct"],
            }
        )
    out.sort(key=lambda h: -abs(h["change_pct"]))
    return out[:4]


def _hours(hours: float) -> str:
    total = round(hours * 60)
    return f"{total // 60}h {total % 60:02d}m"


def _stopped(today: date, tz_name) -> list[dict]:
    tz = analytics.zone(tz_name)
    out = []
    for slug, label, hint in WATCHED:
        seen = health_analysis.last_recorded(slug)
        if not seen:
            continue
        last_day = seen.astimezone(tz).date()
        days_since = (today - last_day).days
        if days_since >= STOPPED_AFTER_DAYS.get(slug, DEFAULT_STOPPED_AFTER):
            out.append(
                {
                    "metric_slug": slug,
                    "label": label,
                    "last_recorded": last_day.isoformat(),
                    "days_since": days_since,
                    "hint": hint,
                }
            )
    return out


def today_summary(tz_name: str | None = None) -> dict:
    tz = analytics.zone(tz_name)
    now = datetime.now(tz)
    today = now.date()

    def vitals(specs):
        return [v for v in (_vital(*spec, today, tz_name) for spec in specs) if v]

    return {
        "date": today.isoformat(),
        "generated_at": now.isoformat(),
        "timezone": str(tz),
        "activity": _activity(today, tz_name),
        "highlights": _highlights(tz_name),
        "heart": vitals(HEART),
        "body": vitals(BODY),
        "sleep": _sleep(today, tz_name),
        "workouts": _workouts(today, tz_name),
        "stopped": _stopped(today, tz_name),
        "note": (
            "Today is still running. Typical days and usual ranges are built from "
            "complete days only."
        ),
    }


# --------------------------------------------------------------------------
# Browsing: every metric, filed under the area of health it belongs to
# --------------------------------------------------------------------------

CATEGORIES = [
    ("activity", "Activity"),
    ("heart", "Heart"),
    ("sleep", "Sleep"),
    ("body", "Body"),
    ("workouts", "Workouts"),
    ("mobility", "Mobility"),
    ("hearing", "Hearing"),
    ("nutrition", "Nutrition"),
    ("other", "Other"),
]

_EXACT = {
    "step_count": "activity",
    "flights_climbed": "activity",
    "time_in_daylight": "activity",
    "physical_effort": "activity",
    "apple_exercise_time": "activity",
    "apple_stand_time": "activity",
    "apple_stand_hour": "activity",
    "apple_move_time": "activity",
    "walking_heart_rate_average": "heart",
    "oxygen_saturation": "heart",
    "respiratory_rate": "heart",
    "vo2_max": "heart",
    "low_cardio_fitness_event": "heart",
    "lean_body_mass": "body",
    "height": "body",
    "waist_circumference": "body",
    "workout": "workouts",
    "estimated_workout_effort_score": "workouts",
    "workout_effort_score": "workouts",
    "six_minute_walk_test_distance": "mobility",
    "apple_walking_steadiness": "mobility",
    "environmental_sound_reduction": "hearing",
}
_PREFIXES = [
    ("dietary_", "nutrition"),
    ("running_", "workouts"),
    ("cycling_", "workouts"),
    ("swimming_", "workouts"),
    ("distance_", "activity"),
    ("walking_", "mobility"),
    ("stair_", "mobility"),
    ("heart_", "heart"),
    ("resting_heart", "heart"),
    ("high_heart", "heart"),
    ("low_heart", "heart"),
    ("irregular_heart", "heart"),
    ("blood_pressure", "heart"),
    ("body_", "body"),
    ("sleep", "sleep"),
    ("apple_sleeping_", "sleep"),
]
_SUFFIXES = [
    ("_energy_burned", "activity"),
    ("_audio_exposure", "hearing"),
    ("_audio_exposure_event", "hearing"),
]


def category_for(slug: str) -> str:
    """The area of health a metric is filed under."""
    if slug in _EXACT:
        return _EXACT[slug]
    for prefix, category in _PREFIXES:
        if slug.startswith(prefix):
            return category
    for suffix, category in _SUFFIXES:
        if slug.endswith(suffix):
            return category
    return "other"


def browse() -> dict:
    """The metric catalog, grouped the way a person looks for things.

    Characteristics (date of birth, blood type) are facts about the person
    rather than measurements over time, so there is nothing to chart and they
    are left out.
    """
    groups: dict[str, list] = {key: [] for key, _ in CATEGORIES}
    for metric in analytics.metric_catalog():
        # Nor is there a daily number to chart for a workout or an event: a
        # workout is a session with its own list, and a category sample's value
        # is a code, not a quantity.
        if metric["kind"] in ("characteristic", "workout", "category"):
            continue
        if metric["metric_slug"] == "sleep_analysis":
            # Hours asleep per night, summed from stage intervals — the stored
            # value is a stage code, so no other aggregation means anything.
            metric = {**metric, "unit": "h", "cumulative": True, "default_agg": "sum", "allowed_aggs": ["sum"]}
        groups[category_for(metric["metric_slug"])].append(metric)
    return {
        "categories": [
            {
                "key": key,
                "label": label,
                "metrics": sorted(groups[key], key=lambda m: m["label"]),
            }
            for key, label in CATEGORIES
            if groups[key]
        ]
    }
