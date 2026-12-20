import SwiftUI

/// Everything on record, filed under the area of health it belongs to.
///
/// This replaced four fixed chart chips. Nobody looks for a measurement by its
/// HealthKit name; they look under Heart, or Mobility. So: pick an area, see its
/// measurements, open one for its history. The catalog and its grouping come
/// from the server (`/v1/analysis/browse`), the same one the dashboard's Browse
/// page draws, so the two file things in the same place.
struct BrowseView: View {
    @EnvironmentObject private var engine: SyncEngine
    @EnvironmentObject private var services: AppServices
    /// The first fetch, so "nothing yet" is not what loading looks like.
    @State private var loading = false
    @State private var area: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let catalog = engine.browse, !catalog.categories.isEmpty {
                        chips(catalog)
                        if let category = selected(catalog) {
                            metricList(category)
                        }
                    } else {
                        empty
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .background(Ink.ground)
            .scrollContentBackground(.hidden)
            .navigationTitle("Browse")
            .refreshable { await engine.refreshBrowse() }
            .task {
                guard engine.browse == nil else { return }
                loading = true
                await engine.refreshBrowse()
                loading = false
            }
            .onAppear(perform: takeRequestedArea)
            .onChange(of: services.browseArea) { _, _ in takeRequestedArea() }
            .navigationDestination(for: MetricRef.self) { MetricHistoryView(metric: $0) }
            .navigationDestination(for: HealthSnapshot.Comparison.self) { MetricDetailView(comparison: $0) }
        }
        .tint(Ink.accent)
    }

    private func takeRequestedArea() {
        guard let requested = services.browseArea else { return }
        area = requested
        services.browseArea = nil
    }

    private func selected(_ catalog: BrowseCatalog) -> BrowseCatalog.Category? {
        if let area, let match = catalog.categories.first(where: { $0.key == area }) { return match }
        return catalog.categories.first
    }

    // MARK: - Areas

    private func chips(_ catalog: BrowseCatalog) -> some View {
        let current = selected(catalog)?.key
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(catalog.categories) { category in
                    let isOn = category.key == current
                    let tint = AreaInk.color(category.key)
                    Button { area = category.key } label: {
                        HStack(spacing: 7) {
                            Image(systemName: AreaInk.symbol(category.key))
                                .scaledFont(13, weight: .semibold)
                                .foregroundStyle(tint)
                                .accessibilityHidden(true)
                            Text(category.label)
                                .scaledFont(13.5, weight: isOn ? .semibold : .medium)
                                .foregroundStyle(isOn ? Ink.primary : Ink.secondary)
                        }
                        .frame(minHeight: 36)
                        .padding(.horizontal, 14)
                        .background(isOn ? tint.opacity(0.16) : Ink.raised)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(isOn ? tint.opacity(0.7) : Ink.hairline, lineWidth: 1))
                        // Drawn at 36pt, tappable at 44.
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(category.label), \(category.metrics.count) measurements")
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    // MARK: - One area

    private func metricList(_ category: BrowseCatalog.Category) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AreaHeader(
                title: category.label,
                area: category.key,
                note: category.metrics.count == 1 ? "1 measurement" : "\(category.metrics.count) measurements"
            )
            VStack(spacing: 0) {
                ForEach(Array(category.metrics.enumerated()), id: \.element.id) { index, metric in
                    if index > 0 { Divider().overlay(Ink.divider) }
                    NavigationLink(value: MetricRef(metric, area: category.key)) {
                        row(metric)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 15)
            .cardStyle()
        }
    }

    private func row(_ metric: BrowseCatalog.Metric) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(metric.label)
                    .scaledFont(15, weight: .medium)
                    .foregroundStyle(Ink.primary)
                    .multilineTextAlignment(.leading)
                if let last = metric.lastSample {
                    Text("Last recorded \(HomeWords.dayLabel(last, inline: true))")
                        .scaledFont(12)
                        .foregroundStyle(Ink.faint)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Ink.faint)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens its history")
    }

    @ViewBuilder
    private var empty: some View {
        if loading {
            HStack(spacing: 10) {
                ProgressView().tint(Ink.muted)
                Text("Loading your measurements…")
                    .scaledFont(14)
                    .foregroundStyle(Ink.muted)
            }
            .padding(.top, 8)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(engine.isSignedIn ? "Nothing to browse yet." : "Sign in to browse your data.")
                    .scaledFont(22, weight: .semibold)
                    .foregroundStyle(Ink.secondary)
                if engine.isSignedIn {
                    Text(engine.browseError ?? "Measurements appear here once the server has some. Pull down to check again.")
                        .scaledFont(13)
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Button("Sign In") { services.openSettings() }
                        .scaledFont(14, weight: .semibold)
                        .foregroundStyle(Ink.ground)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .background(Ink.accent, in: Capsule())
                }
            }
        }
    }
}

// MARK: - One metric

/// One metric's history over a month, three months or a year: the chart, then
/// the latest, average, lowest and highest day in words.
///
/// **Gaps are drawn as gaps.** `TrendChart` breaks its line where a day has no
/// reading rather than joining across it: a line joined over two nights the
/// watch was off draws sleep that never happened.
struct MetricHistoryView: View {
    let metric: MetricRef

    @EnvironmentObject private var engine: SyncEngine
    @EnvironmentObject private var services: AppServices

    @State private var days = 30
    @State private var series: ServerStatus.Series?
    @State private var loading = false
    @State private var error: String?

    private var isSleep: Bool { metric.slug == "sleep_analysis" }
    /// Distance is stored in metres; nobody reads a run in them.
    private var scale: Double {
        metric.slug.hasPrefix("distance_") && metric.unit == "m" ? 0.001 : 1
    }
    private var rawUnit: String? { scale == 1 ? metric.unit : "km" }
    private var unit: String { MetricStyle.unit(rawUnit ?? "", slug: metric.slug) }
    private var tint: Color { AreaInk.color(metric.area ?? "other") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Range", selection: $days) {
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("1 year").tag(365)
                }
                .pickerStyle(.segmented)

                chartCard
                if let series, !series.points.isEmpty { stats(series) }

                Text("Days with no reading are left out rather than drawn as zero.")
                    .scaledFont(12.5)
                    .foregroundStyle(Ink.faint)
                    .fixedSize(horizontal: false, vertical: true)

                if let since = sinceLine {
                    Text(since)
                        .scaledFont(12.5)
                        .foregroundStyle(Ink.faint)
                }

                if let comparison = engine.snapshot?.metrics.first(where: { $0.metricSlug == metric.slug }) {
                    NavigationLink(value: comparison) {
                        linkRow(icon: "calendar", text: "This week against your previous four weeks")
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    services.ask("How has my \(metric.label.lowercased()) changed recently?")
                } label: {
                    linkRow(icon: "sparkles", text: "Ask about your \(metric.label.lowercased())")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 30)
        }
        .background(Ink.ground)
        .scrollContentBackground(.hidden)
        .navigationTitle(metric.label)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        switch await engine.fetchSeries(metric: metric.slug, agg: metric.agg, days: days) {
        case .success(let response):
            series = response.series(slug: metric.slug, unit: rawUnit, cumulative: metric.cumulative, scale: scale)
            error = nil
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }

    @ViewBuilder
    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let series {
                TrendChart(
                    title: metric.label,
                    series: series,
                    style: metric.cumulative ? .bars : .line,
                    height: 200,
                    showsAxes: true,
                    tint: tint
                )
                .opacity(loading ? 0.5 : 1)
            } else if loading {
                HStack(spacing: 10) {
                    ProgressView().tint(Ink.muted)
                    Text("Loading…").scaledFont(14).foregroundStyle(Ink.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
            }
            if let error {
                Text(error)
                    .scaledFont(12.5)
                    .foregroundStyle(Ink.absentInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Stats

    private struct Stat: Identifiable {
        var label: String
        var value: String
        var sub: String
        var id: String { label }
    }

    private func statList(_ series: ServerStatus.Series) -> [Stat] {
        let points = series.points
        guard let last = points.last,
              let lowest = points.min(by: { $0.value < $1.value }),
              let highest = points.max(by: { $0.value < $1.value }) else { return [] }
        let values = points.map(\.value)
        let top = values.max() ?? 0
        let decimals = top < 10 ? 2 : top < 100 ? 1 : 0
        let show: (Double) -> String = { isSleep ? HomeWords.hoursMinutes($0) : HomeWords.num($0, decimals) }
        let average = values.reduce(0, +) / Double(values.count)
        let dayNoun = isSleep ? "nights" : "days"
        return [
            Stat(label: "Latest", value: show(last.value), sub: HomeWords.dayLabel(last.date)),
            Stat(label: "Average", value: show(average), sub: "over \(values.count) \(dayNoun)"),
            Stat(label: "Lowest", value: show(lowest.value), sub: HomeWords.dayLabel(lowest.date)),
            Stat(label: "Highest", value: show(highest.value), sub: HomeWords.dayLabel(highest.date)),
        ]
    }

    private func stats(_ series: ServerStatus.Series) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(statList(series)) { stat in
                VStack(alignment: .leading, spacing: 3) {
                    Text(stat.label)
                        .scaledFont(12.5)
                        .foregroundStyle(Ink.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(stat.value)
                            .figureFont(20)
                            .foregroundStyle(Ink.primary)
                            .minimumScaleFactor(0.7)
                            .lineLimit(1)
                        if !isSleep, !unit.isEmpty {
                            Text(unit)
                                .scaledFont(12)
                                .foregroundStyle(Ink.muted)
                        }
                    }
                    Text(stat.sub)
                        .scaledFont(11.5)
                        .foregroundStyle(Ink.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .cardStyle()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var sinceLine: String? {
        guard let first = metric.firstSample else { return nil }
        var out = "Recorded since \(HomeWords.dayLabel(first, inline: true))"
        if let last = metric.lastSample { out += " · most recently \(HomeWords.dayLabel(last, inline: true))" }
        return out
    }

    private func linkRow(icon: String, text: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .scaledFont(16)
                .foregroundStyle(Ink.accent)
                .accessibilityHidden(true)
            Text(text)
                .scaledFont(14)
                .foregroundStyle(Ink.primary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Ink.faint)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 16)
        .background(Ink.raised)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Ink.hairline, lineWidth: 1)
        )
    }
}
