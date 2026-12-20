import Foundation

/// An array the server may leave out or send as `null`, decoded as empty.
///
/// The home payloads are new and still settling; a list that goes missing for
/// one release should cost that list, not the whole screen.
@propertyWrapper
struct DefaultEmpty<Element: Codable & Equatable>: Codable, Equatable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element] = []) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        wrappedValue = container.decodeNil() ? [] : try container.decode([Element].self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    func decode<T>(_ type: DefaultEmpty<T>.Type, forKey key: Key) throws -> DefaultEmpty<T> {
        try decodeIfPresent(type, forKey: key) ?? DefaultEmpty()
    }
}

/// `/v1/analysis/today` — the home screen, computed on the server.
///
/// Today so far against a target, the week's notable changes as sentences, the
/// latest heart and body readings against the person's own usual range, and
/// sleep and workouts. The dashboard renders the same payload, so the phone and
/// the browser say the same sentences about the same numbers. Nothing here is
/// recomputed on the device; the phone only chooses words for what it is sent.
struct TodaySummary: Codable, Equatable {
    struct DayValue: Codable, Equatable, Hashable {
        var date: String
        var value: Double?
    }

    struct Entry: Codable, Equatable, Identifiable {
        var metricSlug: String
        var label: String
        var unit: String?
        var value: Double?
        var typical: Double?
        var goal: Double?
        var target: Double?
        /// "goal" when the person set it, "typical" when it is their usual day.
        var targetBasis: String?
        /// value / target; may exceed 1.
        var progress: Double?
        /// Seven days, today last.
        @DefaultEmpty var week: [DayValue]

        var id: String { metricSlug }

        enum CodingKeys: String, CodingKey {
            case metricSlug = "metric_slug"
            case label, unit, value, typical, goal, target, progress, week
            case targetBasis = "target_basis"
        }
    }

    struct Activity: Codable, Equatable {
        @DefaultEmpty var rings: [Entry]
        @DefaultEmpty var also: [Entry]
    }

    struct Highlight: Codable, Equatable, Identifiable {
        var metricSlug: String
        /// "good", "attention" or "neutral".
        var tone: String?
        /// "up" or "down".
        var direction: String?
        var title: String
        var detail: String?
        var changePct: Double?

        var id: String { metricSlug }

        enum CodingKeys: String, CodingKey {
            case metricSlug = "metric_slug"
            case tone, direction, title, detail
            case changePct = "change_pct"
        }
    }

    struct Vital: Codable, Equatable, Identifiable {
        var metricSlug: String
        var label: String
        var unit: String?
        var decimals: Int?
        /// "higher_better", "lower_better" or "neutral".
        var direction: String?
        var value: Double?
        var date: String?
        var daysAgo: Int?
        var stale: Bool?
        var usualLow: Double?
        var usualHigh: Double?
        /// "usual", "above", "below" or "learning".
        var status: String?
        var change30d: Double?
        @DefaultEmpty var spark: [DayValue]

        var id: String { metricSlug }
        var places: Int { decimals ?? 0 }

        enum CodingKeys: String, CodingKey {
            case metricSlug = "metric_slug"
            case label, unit, decimals, direction, value, date, stale, status, spark
            case daysAgo = "days_ago"
            case usualLow = "usual_low"
            case usualHigh = "usual_high"
            case change30d = "change_30d"
        }
    }

    struct Sleep: Codable, Equatable {
        struct Night: Codable, Equatable {
            var date: String?
            var hours: Double?
            var isLastNight: Bool?

            enum CodingKeys: String, CodingKey {
                case date, hours
                case isLastNight = "is_last_night"
            }
        }

        /// "recent" or "stopped".
        var status: String?
        var lastRecorded: String?
        var daysSince: Int?
        var lastNight: Night?
        var averageHours: Double?
        @DefaultEmpty var nights: [DayValue]

        var isRecent: Bool { status == "recent" && lastNight != nil }

        enum CodingKeys: String, CodingKey {
            case status, nights
            case lastRecorded = "last_recorded"
            case daysSince = "days_since"
            case lastNight = "last_night"
            case averageHours = "average_hours"
        }
    }

    struct Workouts: Codable, Equatable {
        struct Tally: Codable, Equatable {
            var count: Int?
            var minutes: Double?
            var perWeek: Double?

            enum CodingKeys: String, CodingKey {
                case count, minutes
                case perWeek = "per_week"
            }
        }

        struct ByActivity: Codable, Equatable {
            var activity: String?
            var sessions: Int?
            var minutes: Double?
        }

        struct Session: Codable, Equatable {
            var startedAt: String?
            var activity: String?
            var minutes: Double?
            var activeEnergyKcalEstimated: Double?
            var distanceKm: Double?
            var source: String?

            enum CodingKeys: String, CodingKey {
                case activity, minutes, source
                case startedAt = "started_at"
                case activeEnergyKcalEstimated = "active_energy_kcal_estimated"
                case distanceKm = "distance_km"
            }
        }

        var thisWeek: Tally?
        var last28Days: Tally?
        @DefaultEmpty var byActivity: [ByActivity]
        @DefaultEmpty var recent: [Session]

        enum CodingKeys: String, CodingKey {
            case recent
            case thisWeek = "this_week"
            case last28Days = "last_28_days"
            case byActivity = "by_activity"
        }
    }

    struct Stopped: Codable, Equatable, Identifiable {
        var metricSlug: String
        var label: String
        var lastRecorded: String?
        var daysSince: Int?
        var hint: String?

        var id: String { metricSlug }

        enum CodingKeys: String, CodingKey {
            case metricSlug = "metric_slug"
            case label, hint
            case lastRecorded = "last_recorded"
            case daysSince = "days_since"
        }
    }

    var date: String?
    var generatedAt: String?
    var timezone: String?
    var note: String?
    var cached: Bool?
    var activity: Activity?
    @DefaultEmpty var highlights: [Highlight]
    @DefaultEmpty var heart: [Vital]
    @DefaultEmpty var body: [Vital]
    var sleep: Sleep?
    var workouts: Workouts?
    @DefaultEmpty var stopped: [Stopped]

    enum CodingKeys: String, CodingKey {
        case date, timezone, note, cached, activity, highlights, heart, body, sleep, workouts, stopped
        case generatedAt = "generated_at"
    }

    var rings: [Entry] { activity?.rings ?? [] }
    var also: [Entry] { activity?.also ?? [] }

    /// Tracking that stopped, minus sleep whenever the Sleep card is there to
    /// say it in full — the same statement twice on one screen is noise.
    var stoppedToShow: [Stopped] {
        stopped.filter { $0.metricSlug != "sleep_analysis" || sleep == nil }
    }
}

/// `/v1/analysis/browse` — every metric on record, filed under an area of health.
struct BrowseCatalog: Codable, Equatable {
    struct Metric: Codable, Equatable, Identifiable, Hashable {
        var metricSlug: String
        var label: String
        var count: Int?
        var unit: String?
        var aggregation: String?
        var kind: String?
        var cumulative: Bool?
        var defaultAgg: String?
        var allowedAggs: [String]?
        var firstSample: String?
        var lastSample: String?

        var id: String { metricSlug }

        enum CodingKeys: String, CodingKey {
            case metricSlug = "metric_slug"
            case label, count, unit, aggregation, kind, cumulative
            case defaultAgg = "default_agg"
            case allowedAggs = "allowed_aggs"
            case firstSample = "first_sample"
            case lastSample = "last_sample"
        }
    }

    struct Category: Codable, Equatable, Identifiable {
        var key: String
        var label: String
        @DefaultEmpty var metrics: [Metric]

        var id: String { key }
    }

    @DefaultEmpty var categories: [Category]

    func metric(_ slug: String) -> Metric? {
        for category in categories {
            if let found = category.metrics.first(where: { $0.metricSlug == slug }) { return found }
        }
        return nil
    }

    func area(of slug: String) -> String? {
        categories.first { $0.metrics.contains { $0.metricSlug == slug } }?.key
    }
}

/// `/v1/analytics/series` — one metric's daily points, as the dashboard reads them.
///
/// Decoded leniently and converted to the `ServerStatus.Series` the existing
/// chart already draws: a day the server sends as `null` is a day with no
/// reading and is dropped, never drawn as zero.
struct SeriesResponse: Decodable {
    struct Point: Decodable {
        var date: String
        var value: Double?
        var source: String?
    }

    var metricSlug: String?
    var aggregation: String?
    var points: [Point]?
    var mayDoubleCount: Bool?

    enum CodingKeys: String, CodingKey {
        case metricSlug = "metric_slug"
        case aggregation, points
        case mayDoubleCount = "may_double_count"
    }

    /// `scale` converts on the way in — metres to kilometres for distance —
    /// the one unit the phone respells rather than merely relabels.
    func series(slug: String, unit: String?, cumulative: Bool, scale: Double = 1) -> ServerStatus.Series {
        ServerStatus.Series(
            metricSlug: metricSlug ?? slug,
            points: (points ?? []).compactMap { p in
                p.value.map { ServerStatus.Series.Point(date: p.date, value: $0 * scale, source: p.source) }
            },
            unit: unit,
            cumulative: cumulative,
            mayDoubleCount: mayDoubleCount ?? false
        )
    }
}

// MARK: - Words

/// How the home screen says things — the same sentences the dashboard's
/// `TodayView.vue` uses, so the phone and the web agree word for word.
///
/// Wording only. Every number arrives computed; these choose how to say it.
enum HomeWords {
    enum Tone: Equatable { case muted, ok, good, attention }

    static func num(_ value: Double?, _ decimals: Int = 0) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(decimals)))
    }

    /// What a ring is measured against, said in full. A goal is something the
    /// person chose; a usual day is only what they tend to do.
    static func targetLine(_ entry: TodaySummary.Entry) -> String {
        guard let target = entry.target, target > 0 else { return "Learning your usual day" }
        let of = [num(target), entry.unit ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return entry.targetBasis == "goal" ? "Goal \(of)" : "Usual day \(of)"
    }

    static func ringNote(_ entry: TodaySummary.Entry) -> String {
        guard let target = entry.target, target > 0 else { return "" }
        if (entry.progress ?? 0) >= 1 {
            return entry.targetBasis == "goal" ? "Goal reached" : "Past your usual day"
        }
        let left = max(0, target - (entry.value ?? 0))
        return "\(num(left)) to go"
    }

    /// A reading outside the usual range is not automatically bad news: a
    /// resting heart rate below usual is what people train for. The tone
    /// follows what the direction means for that metric.
    static func status(_ v: TodaySummary.Vital, today: Date = Date()) -> (text: String, tone: Tone) {
        if v.stale == true {
            return ("Last measured \(dayLabel(v.date, inline: true, today: today))", .muted)
        }
        if v.status == "learning" || v.usualLow == nil { return ("Learning your usual range", .muted) }
        if v.status == "usual" { return ("In your usual range", .ok) }
        let better = (v.status == "below" && v.direction == "lower_better")
            || (v.status == "above" && v.direction == "higher_better")
        let worse = (v.status == "above" && v.direction == "lower_better")
            || (v.status == "below" && v.direction == "higher_better")
        let word = v.status == "below" ? "Lower than usual" : "Higher than usual"
        return (word, better ? .good : worse ? .attention : .muted)
    }

    static func usualLine(_ v: TodaySummary.Vital) -> String {
        guard let low = v.usualLow else { return "" }
        let high = v.usualHigh ?? low
        if low == high { return "Usually around \(num(low, v.places))" }
        return "Usually \(num(low, v.places))–\(num(high, v.places))"
    }

    /// "Usually 58–62 · Yesterday", without the day when the reading is old
    /// (the status line already says when it was).
    static func vitalSub(_ v: TodaySummary.Vital, today: Date = Date()) -> String {
        var parts: [String] = []
        let usual = usualLine(v)
        if !usual.isEmpty { parts.append(usual) }
        if v.stale != true, v.date != nil { parts.append(dayLabel(v.date, today: today)) }
        return parts.joined(separator: " · ")
    }

    static func monthChange(_ v: TodaySummary.Vital) -> String {
        guard let change = v.change30d, abs(change) >= pow(10, -Double(v.places)) else {
            return "No change in 30 days"
        }
        let sign = change > 0 ? "+" : "−"
        let unit = v.unit ?? ""
        let suffix = unit == "%" ? "%" : unit.isEmpty ? "" : " \(unit)"
        return "\(sign)\(num(abs(change), v.places))\(suffix) in 30 days"
    }

    static func sinceText(_ days: Int?) -> String {
        guard let days else { return "a while" }
        if days < 14 { return "\(days) days" }
        if days < 60 { return "\(Int((Double(days) / 7).rounded())) weeks" }
        return "\(Int((Double(days) / 30).rounded())) months"
    }

    static func stoppedTitle(_ s: TodaySummary.Stopped) -> String {
        "\(s.label) hasn't been recorded for \(sinceText(s.daysSince))"
    }

    static func stoppedDetail(_ s: TodaySummary.Stopped, today: Date = Date()) -> String {
        var out = ""
        if let last = s.lastRecorded { out = "Last recorded \(dayLabel(last, inline: true, today: today))." }
        if let hint = s.hint, !hint.isEmpty { out += out.isEmpty ? hint : " \(hint)" }
        return out
    }

    static func sleepStoppedTitle(_ s: TodaySummary.Sleep) -> String {
        "No sleep tracked for \(sinceText(s.daysSince))"
    }

    static func sleepStoppedDetail(_ s: TodaySummary.Sleep, today: Date = Date()) -> String {
        let night = s.lastRecorded.map { "Your last recorded night was \(dayLabel($0, inline: true, today: today)). " } ?? ""
        return night + "Wear your watch to bed and your nights, sleep stages and overnight heart rate will show up here again."
    }

    static func workoutsFooter(_ w: TodaySummary.Workouts) -> String? {
        guard let month = w.last28Days, let count = month.count, count > 0 else { return nil }
        let noun = count == 1 ? "workout" : "workouts"
        return "\(count) \(noun) in the last four weeks, about \(num(month.perWeek ?? 0, 1)) a week."
    }

    static let steadyTitle = "A steady week."
    static let steadyDetail = "Nothing has changed much compared with your previous four weeks."

    /// Minutes as a duration: "45 min", "1h 20m".
    static func duration(_ minutes: Double?) -> String {
        guard let minutes else { return "—" }
        let m = Int(minutes.rounded())
        return m < 60 ? "\(m) min" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
    }

    /// Hours as a person says them: "7h 48m".
    static func hoursMinutes(_ hours: Double?) -> String {
        guard let hours else { return "—" }
        let total = Int((hours * 60).rounded())
        return "\(total / 60)h \(String(format: "%02d", total % 60))m"
    }

    static func titleCase(_ s: String?) -> String {
        guard let s, let first = s.first else { return "Workout" }
        return first.uppercased() + s.dropFirst()
    }

    /// When a reading is from, the way a person says it. A date is only
    /// spelled out once "yesterday" stops being true.
    static func dayLabel(_ iso: String?, inline: Bool = false, today: Date = Date()) -> String {
        guard let iso, let day = parseDay(iso) else { return "" }
        let calendar = Calendar.current
        let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: day).day.map { -$0 } ?? 0
        if ago == 0 { return inline ? "today" : "Today" }
        if ago == 1 { return inline ? "yesterday" : "Yesterday" }
        if ago > 1, ago < 7 { return day.formatted(.dateTime.weekday(.wide)) }
        if calendar.component(.year, from: day) != calendar.component(.year, from: today) {
            return day.formatted(.dateTime.month(.abbreviated).day().year())
        }
        return day.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "Thursday · 6:00 PM".
    static func workoutWhen(_ startedAt: String?, today: Date = Date()) -> String {
        guard let startedAt else { return "" }
        let day = dayLabel(startedAt, today: today)
        guard let moment = Timestamps.parse(startedAt) else { return day }
        return "\(day) · \(moment.formatted(.dateTime.hour().minute()))"
    }

    /// The first ten characters as a local calendar day. The server sends days
    /// on the phone's own clock (it is passed `tz`), so no conversion.
    static func parseDay(_ iso: String) -> Date? {
        dayParser.date(from: String(iso.prefix(10)))
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
