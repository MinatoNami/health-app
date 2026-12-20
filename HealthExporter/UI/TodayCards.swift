import Charts
import SwiftUI

/// A metric to open, with what is needed to chart it.
///
/// Built from the Browse catalog where it is loaded, so the unit and the daily
/// aggregation are the server's own; otherwise from what the card that was
/// tapped already knows.
struct MetricRef: Hashable {
    var slug: String
    var label: String
    /// The stored (raw) unit, as the series endpoint returns values in it.
    var unit: String?
    var agg: String?
    var cumulative: Bool
    var area: String?
    var firstSample: String?
    var lastSample: String?

    init(_ metric: BrowseCatalog.Metric, area: String? = nil, label: String? = nil) {
        slug = metric.metricSlug
        self.label = label ?? metric.label
        unit = metric.unit
        agg = metric.defaultAgg
        cumulative = metric.cumulative ?? (metric.defaultAgg == "sum")
        self.area = area
        firstSample = metric.firstSample
        lastSample = metric.lastSample
    }

    init(slug: String, label: String, unit: String?, cumulative: Bool, area: String?) {
        self.slug = slug
        self.label = label
        self.unit = unit
        agg = cumulative ? "sum" : "avg"
        self.cumulative = cumulative
        self.area = area
    }

    /// The catalog's description of `slug` under the card's own label, or a
    /// best guess when the catalog has not loaded.
    static func resolve(
        slug: String, label: String, catalog: BrowseCatalog?,
        fallbackUnit: String?, cumulative: Bool, area: String?
    ) -> MetricRef {
        if let metric = catalog?.metric(slug) {
            return MetricRef(metric, area: catalog?.area(of: slug) ?? area, label: label)
        }
        // Distance is stored in metres or kilometres depending on the phone,
        // so without the catalog the unit is not known and is left off.
        let unit = slug.hasPrefix("distance_") ? nil : fallbackUnit
        return MetricRef(slug: slug, label: label, unit: unit, cumulative: cumulative, area: area)
    }
}

// MARK: - Section header

/// An area's glyph in its colour, the section's name, and an optional action.
struct AreaHeader: View {
    let title: String
    var area: String?
    var note: String?
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let area {
                AreaBadge(area: area)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(17, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note)
                        .scaledFont(12)
                        .foregroundStyle(Ink.faint)
                }
            }
            Spacer(minLength: 8)
            if let actionLabel, let action {
                Button(actionLabel, action: action)
                    .scaledFont(13.5, weight: .medium)
                    .foregroundStyle(Ink.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }
}

/// An area's icon on a faint wash of its own colour.
struct AreaBadge: View {
    let area: String
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: AreaInk.symbol(area))
            .scaledFont(size * 0.5, weight: .semibold)
            .foregroundStyle(AreaInk.color(area))
            .frame(width: size, height: size)
            .background(AreaInk.color(area).opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Ring

/// Progress toward a target. Never more than one lap: past the target the
/// ring is simply full, and the words beside it say by how much.
struct ProgressRing<Content: View>: View {
    let progress: Double?
    let color: Color
    var size: CGFloat = 76
    var lineWidth: CGFloat = 9
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress ?? 0, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            content
                .padding(lineWidth + 2)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Week bars

/// The last seven days as bars, today last and outlined because it is still
/// running. A dashed line marks the target, so "did I get there" is answered by
/// whether a bar crosses it. A day with nothing recorded has no bar at all.
struct WeekBars: View {
    let days: [TodaySummary.DayValue]
    var target: Double?
    let color: Color
    var height: CGFloat = 34

    private var ceiling: Double {
        max(target ?? 0, days.compactMap(\.value).max() ?? 0, 1) * 1.08
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    bar(day, isToday: index == days.count - 1)
                }
            }
            .frame(height: height)
            .overlay(alignment: .bottom) {
                if let target, target > 0 {
                    DashedLine()
                        .stroke(Ink.muted, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                        .frame(height: 1)
                        .offset(y: -CGFloat(target / ceiling) * height)
                }
            }

            HStack(spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    let isToday = index == days.count - 1
                    Text(letter(day.date))
                        .scaledFont(10, weight: isToday ? .bold : .regular)
                        .foregroundStyle(isToday ? Ink.primary : Ink.faint)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func bar(_ day: TodaySummary.DayValue, isToday: Bool) -> some View {
        let value = day.value ?? 0
        let met = (target ?? 0) > 0 && value >= (target ?? 0)
        let floor: CGFloat = day.value == nil ? 0 : (isToday || value > 0 ? 3 : 0)
        let h = max(floor, CGFloat(value / ceiling) * height)
        return RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(color.opacity(met ? 0.9 : 0.4))
            .frame(height: h)
            .overlay {
                if isToday, h > 0 {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .stroke(Ink.secondary, lineWidth: 1)
                        .padding(-1.5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    private func letter(_ iso: String) -> String {
        guard let day = HomeWords.parseDay(iso) else { return "" }
        return day.formatted(.dateTime.weekday(.narrow))
    }
}

private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

// MARK: - Sparkline

/// Recent readings as a line, with the usual range as a faint band behind it
/// where there is one. A gap of more than a day breaks the line, as on every
/// other chart here: a line joined across days nobody measured draws readings
/// that never happened.
struct Sparkline: View {
    private struct Mark: Identifiable {
        var id: Int
        var day: Date
        var value: Double
        var run: Int
        var isLoner: Bool
    }

    private let marks: [Mark]
    private let low: Double?
    private let high: Double?
    private let color: Color
    private let domain: ClosedRange<Double>
    private let height: CGFloat

    init(points: [TodaySummary.DayValue], low: Double? = nil, high: Double? = nil, color: Color, height: CGFloat = 34) {
        self.color = color
        self.height = height
        self.low = low
        self.high = high

        var raw: [(Date, Double)] = []
        for point in points {
            if let value = point.value, let day = HomeWords.parseDay(point.date) { raw.append((day, value)) }
        }
        raw.sort { $0.0 < $1.0 }
        var runs: [Int] = []
        var run = 0
        for (index, item) in raw.enumerated() {
            if index > 0, item.0.timeIntervalSince(raw[index - 1].0) > 36 * 3600 { run += 1 }
            runs.append(run)
        }
        var sizes: [Int: Int] = [:]
        for r in runs { sizes[r, default: 0] += 1 }
        marks = raw.enumerated().map { index, item in
            Mark(id: index, day: item.0, value: item.1, run: runs[index], isLoner: sizes[runs[index]] == 1)
        }

        var values = raw.map(\.1)
        if let low, let high { values += [low, high] }
        let lo = values.min() ?? 0
        let hi = values.max() ?? 1
        let pad = hi > lo ? (hi - lo) * 0.15 : max(abs(lo) * 0.05, 0.5)
        domain = (lo - pad)...(hi + pad)
    }

    var body: some View {
        if marks.isEmpty {
            Color.clear.frame(height: height)
        } else {
            Chart {
                if let low, let high, let first = marks.first?.day, let last = marks.last?.day, first < last {
                    RectangleMark(
                        xStart: .value("From", first),
                        xEnd: .value("To", last),
                        yStart: .value("Usual low", low),
                        yEnd: .value("Usual high", high)
                    )
                    .foregroundStyle(color.opacity(0.13))
                }
                ForEach(marks) { mark in
                    LineMark(
                        x: .value("Day", mark.day),
                        y: .value("Value", mark.value),
                        series: .value("Run", mark.run)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)

                    if mark.isLoner || mark.id == marks.count - 1 {
                        PointMark(x: .value("Day", mark.day), y: .value("Value", mark.value))
                            .foregroundStyle(color)
                            .symbolSize(mark.id == marks.count - 1 ? 22 : 12)
                    }
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartYScale(domain: domain)
            .chartPlotStyle { $0.clipped() }
            .frame(height: height)
            .accessibilityHidden(true)
        }
    }
}
