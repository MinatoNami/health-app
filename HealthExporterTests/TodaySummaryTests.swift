import SwiftUI
import XCTest
@testable import HealthExporter

/// The home screen's payloads and the words the phone chooses for them.
///
/// The decoding cases are shaped like the real user's data: strong daytime
/// activity, heart and weight, runs and walks, no food logged and no watch in
/// bed for five weeks — so sleep arrives as "stopped" with no nights, and
/// several fields arrive as `null`.
final class TodaySummaryTests: XCTestCase {

    private let payload = """
    {
      "date": "2026-12-21", "generated_at": "2026-12-21T09:30:00+08:00",
      "timezone": "Asia/Singapore", "cached": false,
      "note": "Today is still running.",
      "activity": {
        "rings": [
          {"metric_slug": "step_count", "label": "Steps", "unit": "steps", "value": 4210,
           "typical": 9300, "goal": null, "target": 9300, "target_basis": "typical", "progress": 0.453,
           "week": [{"date": "2026-12-15", "value": 10230}, {"date": "2026-12-16", "value": null},
                    {"date": "2026-12-17", "value": 8800}, {"date": "2026-12-18", "value": 12000},
                    {"date": "2026-12-19", "value": 9500}, {"date": "2026-12-20", "value": 7000},
                    {"date": "2026-12-21", "value": 4210}]},
          {"metric_slug": "apple_exercise_time", "label": "Exercise", "unit": "min", "value": 45,
           "typical": 32, "goal": 30, "target": 30, "target_basis": "goal", "progress": 1.5, "week": []},
          {"metric_slug": "active_energy_burned", "label": "Active energy", "unit": "kcal", "value": 120,
           "typical": null, "goal": null, "target": null, "target_basis": null, "progress": null}
        ],
        "also": [
          {"metric_slug": "distance_walking_running", "label": "Distance", "unit": "km", "value": 3.2,
           "typical": 7.1, "goal": null, "target": 7.1, "target_basis": "typical", "progress": 0.45, "week": []}
        ]
      },
      "highlights": [
        {"metric_slug": "apple_exercise_time", "tone": "good", "direction": "up",
         "title": "Exercise minutes are up 30% this week",
         "detail": "Averaging 42 min a day over the last 7 days, compared with 32 over the four weeks before.",
         "change_pct": 30.2}
      ],
      "heart": [
        {"metric_slug": "resting_heart_rate", "label": "Resting heart rate", "unit": "bpm", "decimals": 0,
         "direction": "lower_better", "value": 56, "date": "2026-12-20", "days_ago": 1, "stale": false,
         "usual_low": 58, "usual_high": 62, "status": "below", "change_30d": -2,
         "spark": [{"date": "2026-12-19", "value": 58.0}, {"date": "2026-12-20", "value": 56.0}]},
        {"metric_slug": "vo2_max", "label": "Cardio fitness", "unit": "VO₂ max", "decimals": 1,
         "direction": "higher_better", "value": 44.2, "date": "2026-12-01", "days_ago": 20, "stale": true,
         "usual_low": null, "usual_high": null, "status": "learning", "change_30d": null, "spark": null}
      ],
      "body": [
        {"metric_slug": "body_mass", "label": "Weight", "unit": "kg", "decimals": 1, "direction": "neutral",
         "value": 72.4, "date": "2026-11-28", "days_ago": 23, "stale": true, "usual_low": null,
         "usual_high": null, "status": "learning", "change_30d": -0.6, "spark": []}
      ],
      "sleep": {"status": "stopped", "last_recorded": "2026-11-14", "days_since": 37,
                "last_night": null, "average_hours": null, "nights": []},
      "workouts": {
        "this_week": {"count": 3, "minutes": 142.5},
        "last_28_days": {"count": 11, "minutes": 520, "per_week": 2.75},
        "by_activity": [{"activity": "running", "sessions": 6, "minutes": 300}],
        "recent": [
          {"started_at": "2026-12-18T18:00:00.123456+08:00", "activity": "running", "minutes": 42.3,
           "active_energy_kcal_estimated": 410.0, "distance_km": 7.21, "source": "Apple Watch"},
          {"started_at": "2026-12-17T07:10:00+08:00", "activity": "walking", "minutes": 30,
           "active_energy_kcal_estimated": null, "distance_km": null, "source": "Apple Watch"}
        ]
      },
      "stopped": [
        {"metric_slug": "sleep_analysis", "label": "Sleep", "last_recorded": "2026-11-14", "days_since": 37,
         "hint": "Wear your watch to bed to pick it back up."},
        {"metric_slug": "body_mass", "label": "Weight", "last_recorded": "2026-11-28", "days_since": 23,
         "hint": "Step on the scale to pick it back up."}
      ]
    }
    """

    private func decode() throws -> TodaySummary {
        try JSONDecoder().decode(TodaySummary.self, from: Data(payload.utf8))
    }

    private func day(_ iso: String) -> Date { HomeWords.parseDay(iso)! }

    // MARK: - Decoding

    func testTodayDecodesWithNulls() throws {
        let today = try decode()
        XCTAssertEqual(today.rings.map(\.metricSlug), ["step_count", "apple_exercise_time", "active_energy_burned"])
        XCTAssertEqual(today.rings[0].week.count, 7)
        XCTAssertNil(today.rings[0].week[1].value)
        XCTAssertNil(today.rings[2].target)
        XCTAssertTrue(today.rings[2].week.isEmpty, "a missing week decodes as empty")
        XCTAssertEqual(today.also.first?.value, 3.2)
        XCTAssertEqual(today.highlights.first?.tone, "good")
        XCTAssertTrue(today.heart[1].spark.isEmpty, "a null spark decodes as empty")
        XCTAssertEqual(today.heart[1].places, 1)
        XCTAssertEqual(today.sleep?.status, "stopped")
        XCTAssertFalse(today.sleep?.isRecent ?? true)
        XCTAssertEqual(today.workouts?.recent.count, 2)
        XCTAssertNil(today.workouts?.recent[1].distanceKm)
        XCTAssertEqual(today.workouts?.last28Days?.perWeek, 2.75)
    }

    func testMinimalTodayDecodes() throws {
        // What a server with no data at all sends back.
        let json = #"{"date": "2026-12-21", "activity": {"rings": [], "also": []}, "highlights": [], "heart": [], "body": [], "sleep": null, "workouts": null, "stopped": []}"#
        let today = try JSONDecoder().decode(TodaySummary.self, from: Data(json.utf8))
        XCTAssertTrue(today.rings.isEmpty)
        XCTAssertNil(today.sleep)

        let bare = try JSONDecoder().decode(TodaySummary.self, from: Data("{}".utf8))
        XCTAssertTrue(bare.heart.isEmpty)
        XCTAssertTrue(bare.stopped.isEmpty)
    }

    func testTodaySurvivesTheOfflineCache() throws {
        let today = try decode()
        let data = try JSONEncoder().encode(today)
        XCTAssertEqual(try JSONDecoder().decode(TodaySummary.self, from: data), today)
    }

    func testSleepIsNotRepeatedAsStoppedWhenItHasItsOwnCard() throws {
        let today = try decode()
        XCTAssertEqual(today.stoppedToShow.map(\.metricSlug), ["body_mass"])
    }

    func testBrowseDecodesAndFindsAMetric() throws {
        let json = """
        {"categories": [
          {"key": "activity", "label": "Activity", "metrics": [
            {"metric_slug": "step_count", "label": "Steps", "count": 4000, "unit": "count",
             "aggregation": "cumulative", "kind": "quantity", "cumulative": true, "default_agg": "sum",
             "allowed_aggs": ["count", "sum"], "first_sample": "2025-01-02T00:00:00+00:00",
             "last_sample": "2026-12-21T08:00:00+00:00"}]},
          {"key": "heart", "label": "Heart", "metrics": [
            {"metric_slug": "resting_heart_rate", "label": "Resting heart rate", "unit": "count/min",
             "cumulative": false, "default_agg": "avg", "first_sample": null, "last_sample": null}]}
        ]}
        """
        let catalog = try JSONDecoder().decode(BrowseCatalog.self, from: Data(json.utf8))
        XCTAssertEqual(catalog.categories.map(\.key), ["activity", "heart"])
        XCTAssertEqual(catalog.area(of: "resting_heart_rate"), "heart")

        let ref = MetricRef.resolve(
            slug: "step_count", label: "Steps", catalog: catalog,
            fallbackUnit: "steps", cumulative: true, area: nil
        )
        XCTAssertEqual(ref.unit, "count", "the catalog's stored unit wins over the card's display unit")
        XCTAssertEqual(ref.agg, "sum")
        XCTAssertEqual(ref.area, "activity")

        let guess = MetricRef.resolve(
            slug: "distance_walking_running", label: "Distance", catalog: nil,
            fallbackUnit: "km", cumulative: true, area: "activity"
        )
        XCTAssertNil(guess.unit, "distance's stored unit is unknown without the catalog")
    }

    func testSeriesDropsNullDaysAndScales() throws {
        let json = """
        {"metric_slug": "distance_walking_running", "aggregation": "sum", "points": [
          {"date": "2026-12-19", "value": 5000, "source": "rollup"},
          {"date": "2026-12-20", "value": null},
          {"date": "2026-12-21", "value": 2500, "source": "raw_sum"}],
         "may_double_count": true}
        """
        let response = try JSONDecoder().decode(SeriesResponse.self, from: Data(json.utf8))
        let series = response.series(slug: "distance_walking_running", unit: "km", cumulative: true, scale: 0.001)
        XCTAssertEqual(series.points.map(\.value), [5, 2.5])
        XCTAssertTrue(series.points[1].isEstimated)
        XCTAssertTrue(series.mayDoubleCount)
    }

    // MARK: - Words

    func testRingWords() throws {
        let rings = try decode().rings
        XCTAssertEqual(HomeWords.targetLine(rings[0]), "Usual day 9,300 steps")
        XCTAssertEqual(HomeWords.ringNote(rings[0]), "5,090 to go")
        XCTAssertEqual(HomeWords.targetLine(rings[1]), "Goal 30 min")
        XCTAssertEqual(HomeWords.ringNote(rings[1]), "Goal reached")
        XCTAssertEqual(HomeWords.targetLine(rings[2]), "Learning your usual day")
        XCTAssertEqual(HomeWords.ringNote(rings[2]), "")
    }

    func testHeartStatusFollowsWhatTheDirectionMeans() throws {
        let today = try decode()
        let now = day("2026-12-21")
        var resting = today.heart[0]

        // Below usual, for a metric where lower is better: good news.
        XCTAssertEqual(HomeWords.status(resting, today: now).text, "Lower than usual")
        XCTAssertEqual(HomeWords.status(resting, today: now).tone, .good)
        XCTAssertEqual(HomeWords.vitalSub(resting, today: now), "Usually 58–62 · Yesterday")

        resting.status = "above"
        XCTAssertEqual(HomeWords.status(resting, today: now).tone, .attention)
        resting.status = "usual"
        XCTAssertEqual(HomeWords.status(resting, today: now).text, "In your usual range")
        resting.direction = "neutral"
        resting.status = "above"
        XCTAssertEqual(HomeWords.status(resting, today: now).tone, .muted)

        let stale = today.heart[1]
        XCTAssertTrue(HomeWords.status(stale, today: now).text.hasPrefix("Last measured "))
        XCTAssertEqual(HomeWords.status(stale, today: now).tone, .muted)
    }

    func testBodyIsDescribedAsAMonthsChange() throws {
        var weight = try decode().body[0]
        XCTAssertEqual(HomeWords.monthChange(weight), "−0.6 kg in 30 days")
        weight.change30d = 0.01
        XCTAssertEqual(HomeWords.monthChange(weight), "No change in 30 days")
        weight.change30d = nil
        XCTAssertEqual(HomeWords.monthChange(weight), "No change in 30 days")
    }

    func testSinceAndStoppedWords() throws {
        XCTAssertEqual(HomeWords.sinceText(5), "5 days")
        XCTAssertEqual(HomeWords.sinceText(23), "3 weeks")
        XCTAssertEqual(HomeWords.sinceText(37), "5 weeks")
        XCTAssertEqual(HomeWords.sinceText(90), "3 months")

        let today = try decode()
        let weight = try XCTUnwrap(today.stoppedToShow.first)
        XCTAssertEqual(HomeWords.stoppedTitle(weight), "Weight hasn't been recorded for 3 weeks")
        XCTAssertTrue(HomeWords.stoppedDetail(weight).hasSuffix(". Step on the scale to pick it back up."))

        let sleep = try XCTUnwrap(today.sleep)
        XCTAssertEqual(HomeWords.sleepStoppedTitle(sleep), "No sleep tracked for 5 weeks")
        XCTAssertTrue(HomeWords.sleepStoppedDetail(sleep).hasPrefix("Your last recorded night was "))
    }

    func testWorkoutWords() throws {
        let workouts = try XCTUnwrap(try decode().workouts)
        XCTAssertEqual(HomeWords.workoutsFooter(workouts), "11 workouts in the last four weeks, about 2.8 a week.")
        XCTAssertEqual(HomeWords.duration(42.3), "42 min")
        XCTAssertEqual(HomeWords.duration(142.5), "2h 23m")
        XCTAssertEqual(HomeWords.titleCase("running"), "Running")
        XCTAssertEqual(HomeWords.titleCase(nil), "Workout")
        XCTAssertEqual(HomeWords.hoursMinutes(7.8), "7h 48m")
    }

    func testDayLabels() {
        let now = day("2026-12-21")
        XCTAssertEqual(HomeWords.dayLabel("2026-12-21", today: now), "Today")
        XCTAssertEqual(HomeWords.dayLabel("2026-12-20", inline: true, today: now), "yesterday")
        XCTAssertEqual(HomeWords.dayLabel("2026-12-18T18:00:00+08:00", today: now),
                       day("2026-12-18").formatted(.dateTime.weekday(.wide)))
        XCTAssertEqual(HomeWords.dayLabel("2026-11-14", today: now),
                       day("2026-11-14").formatted(.dateTime.month(.abbreviated).day()))
        XCTAssertEqual(HomeWords.dayLabel(nil, today: now), "")
    }

    // MARK: - Rendering

    /// Draws the home screen's cards at a phone's width to a PNG, so a restyle
    /// can be looked at without a signed-in device. Not a pixel assertion —
    /// only a guard against a card that collapsed or ran away vertically.
    @MainActor
    func testTodayCardsRender() throws {
        let today = try decode()
        let now = Date()
        let view = VStack(alignment: .leading, spacing: 14) {
            ForEach(today.rings) { RingRow(entry: $0) }
            HStack { ForEach(today.also) { AlsoItem(entry: $0) } }
            ForEach(today.highlights) {
                HighlightCard(icon: "arrow.up", tone: $0.tone ?? "neutral", title: $0.title, detail: $0.detail ?? "", showsChevron: true)
            }
            ForEach(today.stoppedToShow) {
                HighlightCard(icon: "exclamationmark", tone: "attention", title: HomeWords.stoppedTitle($0), detail: HomeWords.stoppedDetail($0), showsChevron: false)
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(today.heart) { VitalCard(vital: $0, area: "heart") }
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(today.body) { VitalCard(vital: $0, area: "body") }
            }
            ForEach(Array((today.workouts?.recent ?? []).enumerated()), id: \.offset) { WorkoutRow(session: $0.element) }
            Text(now.formatted()).hidden()
        }
        let renderer = ImageRenderer(
            content: view
                .frame(width: 350)
                .padding(20)
                .background(Ink.ground)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage, "the cards rendered nothing")
        let base = ProcessInfo.processInfo.environment["INSIGHTS_RENDER_DIR"] ?? NSTemporaryDirectory()
        let directory = URL(fileURLWithPath: base)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("TodayCards.png"))
        XCTAssertGreaterThan(image.size.height, 400)
        XCTAssertLessThan(image.size.height, 4000)
    }
}
