"""Tests for the home screen.

The same discipline as the rest of the analysis layer: today is partial and is
never averaged into a typical day or a range, a target says whether it is a
goal or a habit, and anything that cannot be said honestly (a typical day from
three days, a range from two readings) is left unsaid rather than guessed.
"""

from datetime import timedelta

from django.core.cache import cache

from ingest import home, health_analysis
from ingest.models import Goal, Record

from .test_lifestyle import LifestyleTestCase


class HomeTestCase(LifestyleTestCase):
    def ring(self, slug="step_count"):
        rings = home.today_summary()["activity"]["rings"]
        return next((r for r in rings if r["metric_slug"] == slug), None)

    def vitals(self, slug, values, unit="count/min", end_offset=0):
        """One reading a day, oldest first, the last `end_offset` days before as_of."""
        for i, value in enumerate(values):
            day = self.as_of - timedelta(days=end_offset + len(values) - 1 - i)
            self.sample(day, value, slug=slug, unit=unit, aggregation="discrete")

    def vital(self, slug, group="heart"):
        return next((v for v in home.today_summary()[group] if v["metric_slug"] == slug), None)


class RingTests(HomeTestCase):
    def test_value_is_todays_partial_and_typical_excludes_today(self):
        self.fill(10, lambda i: 8_000 + 1_000 * (i % 3))  # medians of 8k/9k/10k
        self.rollup(self.today, 1_500)  # a couple of hours in

        ring = self.ring()

        self.assertEqual(ring["value"], 1_500)
        # Median of the ten complete days; had today been included it would drop.
        complete = [8_000 + 1_000 * (i % 3) for i in range(10)]
        complete.sort()
        self.assertEqual(ring["typical"], (complete[4] + complete[5]) / 2)

    def test_target_is_the_goal_when_one_exists(self):
        self.fill(10, 8_000)
        Goal.objects.create(metric_slug="step_count", target_value=10_000, cadence="daily")
        self.rollup(self.today, 5_000)

        ring = self.ring()

        self.assertEqual(ring["target"], 10_000)
        self.assertEqual(ring["target_basis"], "goal")
        self.assertEqual(ring["progress"], 0.5)

    def test_target_is_the_typical_day_without_a_goal(self):
        self.fill(10, 8_000)
        self.rollup(self.today, 4_000)

        ring = self.ring()

        self.assertEqual(ring["target"], 8_000)
        self.assertEqual(ring["target_basis"], "typical")
        self.assertIsNone(ring["goal"])
        self.assertEqual(ring["progress"], 0.5)

    def test_weekly_goal_is_not_a_daily_target(self):
        self.fill(10, 8_000)
        Goal.objects.create(metric_slug="step_count", target_value=70_000, cadence="weekly")

        self.assertEqual(self.ring()["target_basis"], "typical")

    def test_no_typical_day_from_fewer_than_seven_complete_days(self):
        self.fill(6, 8_000)
        self.rollup(self.today, 2_000)

        ring = self.ring()

        self.assertIsNone(ring["typical"])
        self.assertIsNone(ring["target"])
        self.assertIsNone(ring["target_basis"])
        self.assertIsNone(ring["progress"])
        self.assertEqual(ring["value"], 2_000)

    def test_seven_complete_days_is_enough(self):
        self.fill(7, 8_000)

        self.assertEqual(self.ring()["typical"], 8_000)

    def test_today_with_nothing_yet_is_zero_not_missing(self):
        self.fill(10, 8_000)

        ring = self.ring()

        self.assertEqual(ring["value"], 0)
        self.assertEqual(ring["progress"], 0)

    def test_week_is_seven_days_ending_today(self):
        self.fill(10, 8_000)
        self.rollup(self.today, 100)

        week = self.ring()["week"]

        self.assertEqual(len(week), 7)
        self.assertEqual(week[-1], {"date": self.today.isoformat(), "value": 100})
        self.assertEqual(week[0]["date"], (self.today - timedelta(days=6)).isoformat())

    def test_metric_with_no_data_has_no_ring(self):
        self.fill(10, 8_000)

        self.assertIsNone(self.ring("apple_exercise_time"))


class DistanceTests(HomeTestCase):
    def distance(self, unit, value):
        self.fill(10, value, slug="distance_walking_running")
        Record.objects.filter(metric_slug="distance_walking_running").update(unit=unit)
        also = home.today_summary()["activity"]["also"]
        return next(e for e in also if e["metric_slug"] == "distance_walking_running")

    def test_metres_are_scaled_to_kilometres(self):
        entry = self.distance("m", 5_000)

        self.assertEqual(entry["unit"], "km")
        self.assertEqual(entry["typical"], 5.0)

    def test_kilometres_are_left_alone(self):
        entry = self.distance("km", 5.0)

        self.assertEqual(entry["typical"], 5.0)


class VitalTests(HomeTestCase):
    def test_status_usual_when_inside_the_range(self):
        self.vitals("resting_heart_rate", [58 + (i % 5) for i in range(20)] + [60])

        vital = self.vital("resting_heart_rate")

        self.assertEqual(vital["status"], "usual")
        self.assertEqual(vital["value"], 60)
        self.assertIsNotNone(vital["usual_low"])
        self.assertLessEqual(vital["usual_low"], 60)
        self.assertGreaterEqual(vital["usual_high"], 60)

    def test_status_above_and_below(self):
        base = [58 + (i % 5) for i in range(20)]
        self.vitals("resting_heart_rate", base + [80])
        self.assertEqual(self.vital("resting_heart_rate")["status"], "above")

        Record.objects.all().delete()
        self.vitals("resting_heart_rate", base + [40])
        self.assertEqual(self.vital("resting_heart_rate")["status"], "below")

    def test_range_excludes_the_latest_reading(self):
        """A reading must not widen the range it is judged against."""
        self.vitals("resting_heart_rate", [60] * 20 + [90])

        vital = self.vital("resting_heart_rate")

        self.assertEqual((vital["usual_low"], vital["usual_high"]), (60, 60))
        self.assertEqual(vital["status"], "above")

    def test_learning_with_too_few_readings(self):
        self.vitals("resting_heart_rate", [58, 60, 59, 61])

        vital = self.vital("resting_heart_rate")

        self.assertEqual(vital["status"], "learning")
        self.assertIsNone(vital["usual_low"])
        self.assertIsNone(vital["usual_high"])

    def test_stale_when_latest_is_older_than_two_weeks(self):
        self.vitals("resting_heart_rate", [60] * 10, end_offset=20)

        vital = self.vital("resting_heart_rate")

        self.assertTrue(vital["stale"])
        self.assertGreater(vital["days_ago"], 14)

    def test_fresh_reading_is_not_stale(self):
        self.vitals("resting_heart_rate", [60] * 10)

        self.assertFalse(self.vital("resting_heart_rate")["stale"])

    def test_percent_metrics_come_out_as_percentages(self):
        self.vitals("oxygen_saturation", [0.97] * 10, unit="%")

        vital = self.vital("oxygen_saturation")

        self.assertEqual(vital["value"], 97)
        self.assertEqual(vital["usual_low"], 97)

    def test_body_group_and_missing_metrics(self):
        self.vitals("body_mass", [70.0 + i * 0.1 for i in range(10)], unit="kg")

        summary = home.today_summary()

        self.assertEqual([v["metric_slug"] for v in summary["body"]], ["body_mass"])
        self.assertEqual(summary["heart"], [])


class HighlightTests(HomeTestCase):
    def test_resting_heart_rate_drop_is_good_news(self):
        self.fill(7, 52, slug="resting_heart_rate", rollups=False)
        self.fill(28, lambda i: 60 + (i % 2) * 2, slug="resting_heart_rate", offset=7, rollups=False)

        highlights = home.today_summary()["highlights"]
        hr = next(h for h in highlights if h["metric_slug"] == "resting_heart_rate")

        self.assertEqual(hr["tone"], "good")
        self.assertEqual(hr["direction"], "down")
        self.assertEqual(hr["title"], "Resting heart rate is down 9 bpm this week")

    def test_steady_metrics_get_no_highlight(self):
        self.fill(7, 8_000)
        self.fill(28, 8_000, offset=7)

        self.assertEqual(home.today_summary()["highlights"], [])

    def test_thin_data_gets_no_highlight(self):
        self.fill(2, 20_000)
        self.fill(28, 8_000, offset=7)

        self.assertEqual(home.today_summary()["highlights"], [])

    def test_fewer_steps_is_attention(self):
        self.fill(7, 4_000)
        self.fill(28, lambda i: 9_000 + (i % 2) * 200, offset=7)

        step = next(h for h in home.today_summary()["highlights"] if h["metric_slug"] == "step_count")

        self.assertEqual(step["tone"], "attention")
        self.assertEqual(step["direction"], "down")
        self.assertIn("Steps are down", step["title"])
        self.assertIn("%", step["title"])


class SleepTests(HomeTestCase):
    def test_stopped_when_last_night_is_weeks_old(self):
        for i in range(5):
            self.night(self.today - timedelta(days=25 + i))

        sleep = home.today_summary()["sleep"]

        self.assertEqual(sleep["status"], "stopped")
        self.assertEqual(sleep["days_since"], 25)
        self.assertIsNone(sleep["last_night"])

    def test_recent_with_last_night_when_it_ended_today(self):
        for i in range(5):
            self.night(self.today - timedelta(days=i), hours=7)

        sleep = home.today_summary()["sleep"]

        self.assertEqual(sleep["status"], "recent")
        self.assertEqual(sleep["last_night"]["date"], self.today.isoformat())
        self.assertEqual(sleep["last_night"]["hours"], 7)
        self.assertTrue(sleep["last_night"]["is_last_night"])
        self.assertEqual(len(sleep["nights"]), 7)

    def test_no_sleep_data_is_none(self):
        self.assertIsNone(home.today_summary()["sleep"])


class StoppedTests(HomeTestCase):
    def stopped(self):
        return {s["metric_slug"]: s for s in home.today_summary()["stopped"]}

    def test_sleep_is_flagged_after_four_days(self):
        self.night(self.today - timedelta(days=4))

        self.assertIn("sleep_analysis", self.stopped())
        self.assertEqual(self.stopped()["sleep_analysis"]["days_since"], 4)

    def test_sleep_is_not_flagged_at_three_days(self):
        self.night(self.today - timedelta(days=3))

        self.assertNotIn("sleep_analysis", self.stopped())

    def test_weight_needs_three_weeks(self):
        self.sample(self.today - timedelta(days=20), 70, slug="body_mass", unit="kg", aggregation="discrete")
        self.assertNotIn("body_mass", self.stopped())

        Record.objects.filter(metric_slug="body_mass").delete()
        self.sample(self.today - timedelta(days=21), 70, slug="body_mass", unit="kg", aggregation="discrete")
        self.assertIn("body_mass", self.stopped())

    def test_carries_a_hint(self):
        self.night(self.today - timedelta(days=10))

        self.assertTrue(self.stopped()["sleep_analysis"]["hint"])


class CategoryTests(HomeTestCase):
    def test_every_category_has_a_representative(self):
        expected = {
            "step_count": "activity",
            "basal_energy_burned": "activity",
            "distance_walking_running": "activity",
            "walking_heart_rate_average": "heart",
            "resting_heart_rate": "heart",
            "oxygen_saturation": "heart",
            "sleep_analysis": "sleep",
            "body_mass": "body",
            "lean_body_mass": "body",
            "running_power": "workouts",
            "workout": "workouts",
            "walking_speed": "mobility",
            "apple_walking_steadiness": "mobility",
            "headphone_audio_exposure": "hearing",
            "dietary_protein": "nutrition",
            "some_future_metric": "other",
        }
        for slug, category in expected.items():
            with self.subTest(slug=slug):
                self.assertEqual(home.category_for(slug), category)


class BrowseTests(HomeTestCase):
    def test_characteristics_and_workouts_are_omitted(self):
        self.fill(3, 8_000)
        self.sample(self.today, 1, slug="blood_type", kind=Record.Kind.CHARACTERISTIC, aggregation="")
        self.sample(self.today, 1, slug="workout", kind=Record.Kind.WORKOUT, aggregation="")

        slugs = {m["metric_slug"] for c in home.browse()["categories"] for m in c["metrics"]}

        self.assertIn("step_count", slugs)
        self.assertNotIn("blood_type", slugs)
        self.assertNotIn("workout", slugs)

    def test_sleep_is_exposed_as_hours_with_only_sum(self):
        self.night(self.today, hours=7)

        sleep = next(
            m for c in home.browse()["categories"] for m in c["metrics"]
            if m["metric_slug"] == "sleep_analysis"
        )

        self.assertEqual(sleep["unit"], "h")
        self.assertEqual(sleep["allowed_aggs"], ["sum"])
        self.assertEqual(sleep["default_agg"], "sum")

    def test_empty_categories_are_dropped_and_metrics_sorted(self):
        self.fill(3, 8_000)
        self.fill(3, 10, slug="flights_climbed")

        categories = home.browse()["categories"]

        self.assertEqual([c["key"] for c in categories], ["activity"])
        labels = [m["label"] for m in categories[0]["metrics"]]
        self.assertEqual(labels, sorted(labels))


class EndpointTests(HomeTestCase):
    def get(self, path, authed=True):
        return self.client.get(path, headers=self.auth() if authed else {})

    def test_endpoints_require_auth(self):
        for path in ("/v1/analysis/today", "/v1/analysis/browse"):
            with self.subTest(path=path):
                self.assertIn(self.get(path, authed=False).status_code, (401, 403))

    def test_endpoints_return_200_when_authenticated(self):
        self.fill(10, 8_000)

        today = self.get("/v1/analysis/today")
        browse = self.get("/v1/analysis/browse")

        self.assertEqual(today.status_code, 200)
        self.assertEqual(today.json()["date"], self.today.isoformat())
        self.assertEqual(browse.status_code, 200)
        self.assertEqual(browse.json()["categories"][0]["key"], "activity")

    def test_today_is_cached_and_fresh_bypasses_it(self):
        self.fill(10, 8_000)
        self.assertFalse(self.get("/v1/analysis/today").json()["cached"])
        self.assertTrue(self.get("/v1/analysis/today").json()["cached"])
        self.assertFalse(self.get("/v1/analysis/today?fresh=1").json()["cached"])

    def test_saving_a_goal_changes_the_next_response(self):
        self.fill(10, 8_000)
        first = self.get("/v1/analysis/today").json()
        self.assertEqual(first["activity"]["rings"][0]["target_basis"], "typical")

        saved = self.client.post(
            "/v1/analysis/goals",
            data={"metric_slug": "step_count", "target_value": 12_000},
            content_type="application/json",
            headers=self.auth(),
        )
        self.assertEqual(saved.status_code, 200)

        second = self.get("/v1/analysis/today").json()
        ring = second["activity"]["rings"][0]
        self.assertEqual((ring["target_basis"], ring["target"]), ("goal", 12_000))
        self.assertFalse(second["cached"])

    def test_deleting_a_goal_changes_the_next_response(self):
        self.fill(10, 8_000)
        goal = Goal.objects.create(metric_slug="step_count", target_value=12_000)
        self.assertEqual(self.get("/v1/analysis/today").json()["activity"]["rings"][0]["target"], 12_000)

        deleted = self.client.delete(f"/v1/analysis/goals/{goal.id}", headers=self.auth())
        self.assertEqual(deleted.status_code, 200)

        ring = self.get("/v1/analysis/today").json()["activity"]["rings"][0]
        self.assertEqual(ring["target_basis"], "typical")

    def test_series_for_sleep_returns_hours(self):
        self.night(self.as_of, hours=7.5)
        day = self.as_of.isoformat()

        body = self.get(f"/v1/analytics/series?metric=sleep_analysis&from={day}&to={day}").json()

        self.assertEqual(body["points"], [{"date": day, "value": 7.5, "source": body["points"][0]["source"]}])
