import SwiftUI

/// The home screen: where today stands, then each area of health.
///
/// Ordered the way the question is asked on opening a health app — how is today
/// going, did anything change, what are my latest readings — and written in the
/// words a person would use. It replaced a screen that led with an analyst's
/// sentence, a coverage strip and "What moved / Steady" sections: accurate, and
/// not what anyone opening a health app is asking.
///
/// Everything here is laid out from one payload the server computes
/// (`/v1/analysis/today`), the same one the dashboard's Today page draws, with
/// the same sentences (`HomeWords`). Nothing is recomputed on the phone, so the
/// two cannot disagree about a number. Every card opens the metric behind it.
struct TodayView: View {
    @EnvironmentObject private var services: AppServices
    @EnvironmentObject private var authorization: HealthAuthorization
    @EnvironmentObject private var engine: SyncEngine
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    header

                    // Onboarding covers the first run. This is the *second*
                    // case: someone who skipped it, or declined at the prompt.
                    // It cannot tell those apart — read authorisation is
                    // deliberately opaque, and an empty store looks exactly
                    // like a refused one — so it says neither.
                    if !authorization.hasRequested, !services.needsOnboarding {
                        grantAccessCard
                    }

                    // Above the figures, because when this is showing the
                    // figures below it may be days old.
                    if let banner = runningBanner {
                        // A rejected token goes straight to sign-in; everything
                        // else to Data, where the pipe is diagnosed.
                        SyncBanner(state: banner) {
                            if banner.action != nil { services.openSettings() } else { services.selectedTab = .data }
                        }
                    }

                    if let today = engine.today {
                        if isStalled { stalledNote }
                        if engine.snapshot.map(isBuildingBaseline) == true { buildingNote }
                        if !today.rings.isEmpty { activitySection(today) }
                        highlightsSection(today)
                        if !today.heart.isEmpty { vitalsSection(today.heart, title: "Heart", area: "heart") }
                        if !today.body.isEmpty { vitalsSection(today.body, title: "Body", area: "body") }
                        if let workouts = today.workouts { workoutsSection(workouts) }
                        if let sleep = today.sleep { sleepSection(sleep) }
                    } else if engine.todayUnsupported {
                        updateServerCard
                        if let snapshot = engine.snapshot, !recorded(snapshot).isEmpty {
                            lastSevenDays(snapshot)
                        }
                    } else {
                        placeholder
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(Ink.ground)
            .scrollContentBackground(.hidden)
            // A deliberate pull skips the server's minute-long cache.
            .refreshable { await engine.refreshSnapshot(fresh: true) }
            .safeAreaInset(edge: .bottom) { askBar }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { syncButton } }
            .navigationDestination(for: MetricRef.self) { MetricHistoryView(metric: $0) }
            .navigationDestination(for: HealthSnapshot.Comparison.self) { comparison in
                MetricDetailView(comparison: comparison)
            }
        }
        .tint(Ink.accent)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .scaledFont(13, weight: .medium)
                    .foregroundStyle(Ink.faint)
                Spacer()
                syncState
            }
            Text(greeting)
                .scaledFont(28, weight: .bold)
                .kerning(-0.6)
                .foregroundStyle(Ink.primary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 5 { return "Good evening" }
        if hour < 12 { return "Good morning" }
        if hour < 18 { return "Good afternoon" }
        return "Good evening"
    }

    private var syncState: some View {
        HStack(spacing: 6) {
            Circle()
                // Green means "something arrived", not "a token exists".
                .fill(engine.settings.lastFullSyncAt == nil ? Ink.faint : Ink.measured)
                .frame(width: 6, height: 6)
            Text(lastSyncedLabel)
                .figureFont(12, weight: .regular)
                .foregroundStyle(Ink.faint)
        }
        .accessibilityElement(children: .combine)
    }

    private var lastSyncedLabel: String {
        guard let at = engine.settings.lastFullSyncAt else { return "not synced" }
        return "synced " + DataView.moment(at)
    }

    private var syncButton: some View {
        Button {
            Task { await engine.syncAll(reason: "manual") }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .disabled(engine.phase.isRunning)
        .accessibilityLabel("Sync now")
    }

    // MARK: - Notes above the figures

    /// True while there is data but no baseline to compare against yet.
    private func isBuildingBaseline(_ snapshot: HealthSnapshot) -> Bool {
        !snapshot.metrics.isEmpty && snapshot.metrics.allSatisfy { !$0.isUsable }
    }

    private var buildingNote: some View {
        note(
            icon: "hourglass",
            title: "Still learning your usual days",
            detail: "Today's numbers are real from the start. Usual ranges and week-on-week changes appear once there are a few weeks of data to compare against."
        )
    }

    private var stalledNote: some View {
        note(
            icon: "icloud.slash",
            title: "These figures may be out of date",
            detail: "Nothing new has reached your server recently, so today's numbers stop where the last upload did."
        )
    }

    private var updateServerCard: some View {
        note(
            icon: "arrow.up.circle",
            title: "Your server needs an update",
            detail: "This screen needs a newer server to show today's activity, heart and body readings. Your week's figures from the current server are below."
        )
    }

    private func note(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .scaledFont(16)
                .foregroundStyle(Ink.muted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                Text(detail)
                    .scaledFont(13)
                    .foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .cardStyle()
        .accessibilityElement(children: .combine)
    }

    /// True when delivery is broken rather than merely quiet.
    private var isStalled: Bool {
        guard let banner = runningBanner else { return false }
        switch banner {
        case .failed, .stale, .uploadingOff: return true
        case .locked, .running: return false
        }
    }

    /// Whatever the sync layer wants said, if anything. Nil on an ordinary day.
    private var runningBanner: SyncBanner.State? {
        SyncBanner.state(
            phase: engine.phase,
            lastSyncedAt: engine.settings.lastFullSyncAt,
            pendingBatches: engine.pendingBatches,
            uploadEnabled: engine.settings.sink.enabled
        )
    }

    private func ref(_ slug: String, _ label: String, unit: String?, cumulative: Bool, area: String?) -> MetricRef {
        MetricRef.resolve(
            slug: slug, label: label, catalog: engine.browse,
            fallbackUnit: unit, cumulative: cumulative, area: area
        )
    }

    // MARK: - Today's activity

    private func activitySection(_ today: TodaySummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AreaHeader(title: "Today's activity", area: "activity", note: "So far today")

            VStack(spacing: 0) {
                ForEach(Array(today.rings.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider().overlay(Ink.divider) }
                    NavigationLink(value: ref(entry.metricSlug, entry.label, unit: entry.unit, cumulative: true, area: "activity")) {
                        RingRow(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            }

            let exercise = engine.lifestyle?.activity
            if !today.also.isEmpty || exercise != nil {
                Divider().overlay(Ink.divider)
                LazyVGrid(columns: alsoColumns, alignment: .leading, spacing: 8) {
                    ForEach(today.also) { entry in
                        NavigationLink(value: ref(entry.metricSlug, entry.label, unit: entry.unit, cumulative: true, area: "activity")) {
                            AlsoItem(entry: entry)
                        }
                        .buttonStyle(.plain)
                    }
                    if let exercise {
                        ExerciseWeekItem(minutes: exercise.current.minutes)
                    }
                }
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var alsoColumns: [GridItem] {
        let count = typeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: count)
    }

    // MARK: - This week

    @ViewBuilder
    private func highlightsSection(_ today: TodaySummary) -> some View {
        let stopped = today.stoppedToShow
        if today.highlights.isEmpty, stopped.isEmpty {
            (Text(HomeWords.steadyTitle).fontWeight(.semibold).foregroundColor(Ink.primary)
                + Text(" " + HomeWords.steadyDetail).foregroundColor(Ink.secondary))
                .scaledFont(14)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .cardStyle()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                AreaHeader(title: "This week", note: "Compared with your previous four weeks")
                ForEach(today.highlights) { highlight in
                    NavigationLink(value: ref(highlight.metricSlug, highlightLabel(highlight.metricSlug), unit: nil, cumulative: isCumulative(highlight.metricSlug), area: nil)) {
                        HighlightCard(
                            icon: highlight.direction == "down" ? "arrow.down" : "arrow.up",
                            tone: highlight.tone ?? "neutral",
                            title: highlight.title,
                            detail: highlight.detail ?? "",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(.plain)
                }
                ForEach(stopped) { item in
                    HighlightCard(
                        icon: "exclamationmark",
                        tone: "attention",
                        title: HomeWords.stoppedTitle(item),
                        detail: HomeWords.stoppedDetail(item),
                        showsChevron: false
                    )
                }
            }
        }
    }

    /// The name a history screen opened from a highlight is titled with.
    private func highlightLabel(_ slug: String) -> String {
        engine.browse?.metric(slug)?.label ?? MetricName.display(slug)
    }

    private func isCumulative(_ slug: String) -> Bool {
        ["step_count", "apple_exercise_time", "active_energy_burned", "sleep_analysis"].contains(slug)
    }

    // MARK: - Heart and body

    private func vitalsSection(_ vitals: [TodaySummary.Vital], title: String, area: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AreaHeader(title: title, area: area, actionLabel: "Show all") {
                services.browse(area: area)
            }
            LazyVGrid(columns: vitalColumns, spacing: 10) {
                ForEach(vitals) { vital in
                    NavigationLink(value: ref(vital.metricSlug, vital.label, unit: vital.unit, cumulative: false, area: area)) {
                        VitalCard(vital: vital, area: area)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var vitalColumns: [GridItem] {
        let count = typeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: count)
    }

    // MARK: - Workouts

    private func workoutsSection(_ workouts: TodaySummary.Workouts) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AreaHeader(title: "Workouts", area: "workouts", note: thisWeekLine(workouts))

            if workouts.recent.isEmpty {
                Text("No workouts in the last four weeks.")
                    .scaledFont(13.5)
                    .foregroundStyle(Ink.muted)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(workouts.recent.prefix(5).enumerated()), id: \.offset) { index, session in
                        if index > 0 { Divider().overlay(Ink.divider) }
                        WorkoutRow(session: session)
                    }
                }
            }
            if let footer = HomeWords.workoutsFooter(workouts) {
                Text(footer)
                    .scaledFont(12)
                    .foregroundStyle(Ink.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private func thisWeekLine(_ workouts: TodaySummary.Workouts) -> String {
        let count = workouts.thisWeek?.count ?? 0
        return "\(count) this week · \(HomeWords.duration(workouts.thisWeek?.minutes ?? 0))"
    }

    // MARK: - Sleep

    private func sleepSection(_ sleep: TodaySummary.Sleep) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AreaHeader(title: "Sleep", area: "sleep")
                NavigationLink(value: ref("sleep_analysis", "Sleep", unit: "h", cumulative: true, area: "sleep")) {
                    Text("History")
                        .scaledFont(13.5, weight: .medium)
                        .foregroundStyle(Ink.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }

            if sleep.isRecent, let night = sleep.lastNight {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(HomeWords.hoursMinutes(night.hours))
                        .figureFont(28, weight: .bold)
                        .foregroundStyle(Ink.primary)
                    Text(night.isLastNight == true ? "Last night" : HomeWords.dayLabel(night.date))
                        .scaledFont(13)
                        .foregroundStyle(Ink.muted)
                }
                .accessibilityElement(children: .combine)
                if !sleep.nights.isEmpty {
                    WeekBars(days: sleep.nights, color: AreaInk.sleep)
                }
                if let average = sleep.averageHours, average > 0 {
                    Text("Averaging \(HomeWords.hoursMinutes(average)) a night this week.")
                        .scaledFont(12)
                        .foregroundStyle(Ink.faint)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(HomeWords.sleepStoppedTitle(sleep))
                        .scaledFont(16, weight: .semibold)
                        .foregroundStyle(Ink.primary)
                    Text(HomeWords.sleepStoppedDetail(sleep))
                        .scaledFont(13)
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16)
        .cardStyle()
    }

    // MARK: - Older server

    private func recorded(_ snapshot: HealthSnapshot) -> [HealthSnapshot.Comparison] {
        snapshot.metrics.filter { $0.current.validDays > 0 }
    }

    /// What a server without the home screen can still say: each metric's
    /// average over the last seven days, opening its detail.
    private func lastSevenDays(_ snapshot: HealthSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            AreaHeader(title: "Last 7 days", note: "Daily averages")
            VStack(spacing: 0) {
                ForEach(Array(recorded(snapshot).enumerated()), id: \.element.id) { index, metric in
                    if index > 0 { Divider().overlay(Ink.divider) }
                    NavigationLink(value: metric) {
                        HStack {
                            Text(MetricStyle.shortLabel(metric.metricSlug, fallback: metric.label))
                                .scaledFont(14)
                                .foregroundStyle(Ink.secondary)
                            Spacer()
                            Text(MetricFormat.value(metric.current.value, slug: metric.metricSlug))
                                .figureFont(14)
                                .foregroundStyle(Ink.primary)
                            Text(MetricStyle.unit(metric.unit, slug: metric.metricSlug))
                                .scaledFont(11.5)
                                .foregroundStyle(Ink.faint)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 15)
            .cardStyle()
        }
    }

    // MARK: - Other states

    private var grantAccessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Grant Health access to begin")
                .scaledFont(16, weight: .semibold)
                .foregroundStyle(Ink.primary)
            Text("You'll be asked once per data type, ever. Choose the groups first — afterwards, changing your mind means a trip to Settings.")
                .scaledFont(13)
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Request Health Access") {
                Task { await authorization.requestAuthorization() }
            }
            .scaledFont(14, weight: .semibold)
            .foregroundStyle(Ink.ground)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(Ink.accent, in: Capsule())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardStyle()
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(engine.isSignedIn ? "No reading yet." : "Sign in to see your day.")
                .scaledFont(22, weight: .semibold)
                .foregroundStyle(Ink.secondary)
            if engine.isSignedIn {
                Text("Your day appears here once the server answers. Pull down to check again.")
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
            if let error = engine.snapshotError {
                Text(error)
                    .scaledFont(13)
                    .foregroundStyle(Ink.absentInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var askBar: some View {
        Button {
            services.selectedTab = .insights
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .scaledFont(15)
                    .foregroundStyle(Ink.accent)
                // Not disabled while the baseline builds. The server answers
                // a thin week honestly — that is what the confidence grades are
                // for.
                Text(engine.snapshot.map(isBuildingBaseline) == true
                     ? "Ask — answers will say how thin the data is"
                     : "Ask about your health data")
                    .scaledFont(14)
                    .foregroundStyle(Ink.faint)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 48)
            .padding(.horizontal, 15)
            .background(Ink.field)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(Ink.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .background(Ink.ground)
    }
}

// MARK: - Pieces

/// One activity ring with what it is measured against and the last week.
struct RingRow: View {
    let entry: TodaySummary.Entry

    private var color: Color { AreaInk.ring(entry.metricSlug) }

    var body: some View {
        HStack(spacing: 16) {
            ProgressRing(progress: entry.progress, color: color) {
                VStack(spacing: 0) {
                    Text(HomeWords.num(entry.value))
                        .figureFont(15, weight: .bold)
                        .foregroundStyle(Ink.primary)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    if let unit = entry.unit, !unit.isEmpty {
                        Text(unit)
                            .scaledFont(10)
                            .foregroundStyle(Ink.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.label)
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                Text(HomeWords.targetLine(entry))
                    .scaledFont(12)
                    .foregroundStyle(Ink.secondary)
                Text(HomeWords.ringNote(entry))
                    .scaledFont(12)
                    .foregroundStyle(Ink.muted)
                    .padding(.bottom, 4)
                if !entry.week.isEmpty {
                    WeekBars(days: entry.week, target: entry.target, color: color, height: 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Ink.faint)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens its history")
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        let unit = entry.unit.map { " \($0)" } ?? ""
        let note = HomeWords.ringNote(entry)
        return "\(entry.label): \(HomeWords.num(entry.value))\(unit) so far today. \(HomeWords.targetLine(entry))." + (note.isEmpty ? "" : " \(note).")
    }
}

/// Distance, flights, daylight: a value and what a usual day looks like.
struct AlsoItem: View {
    let entry: TodaySummary.Entry

    private var decimals: Int { entry.unit == "km" ? 1 : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.label)
                .scaledFont(12)
                .foregroundStyle(Ink.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(HomeWords.num(entry.value, decimals))
                    .figureFont(18)
                    .foregroundStyle(Ink.primary)
                if let unit = entry.unit, !unit.isEmpty {
                    Text(unit)
                        .scaledFont(12)
                        .foregroundStyle(Ink.secondary)
                }
            }
            if let typical = entry.typical {
                Text("usually \(HomeWords.num(typical, decimals))")
                    .scaledFont(11)
                    .foregroundStyle(Ink.faint)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens its history")
    }
}

/// The week's exercise minutes against the 150-minute guideline, from the
/// lifestyle signals. Said as a fact either way.
private struct ExerciseWeekItem: View {
    let minutes: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Exercise this week")
                .scaledFont(12)
                .foregroundStyle(Ink.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(HomeWords.num(Double(minutes)))
                    .figureFont(18)
                    .foregroundStyle(Ink.primary)
                Text("min")
                    .scaledFont(12)
                    .foregroundStyle(Ink.secondary)
            }
            Text("\(minutes >= 150 ? "Meets" : "Below") the 150 min weekly guideline")
                .scaledFont(11)
                .foregroundStyle(Ink.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A change this week, or a measurement that stopped arriving. The tone tints
/// the icon only — never red, and never the words.
struct HighlightCard: View {
    let icon: String
    let tone: String
    let title: String
    let detail: String
    let showsChevron: Bool

    private var foreground: Color {
        switch tone {
        case "good": return Ink.measured
        case "attention": return Ink.absentInk
        default: return Ink.muted
        }
    }

    private var wash: Color {
        switch tone {
        case "good": return Ink.measured.opacity(0.16)
        case "attention": return Ink.absent.opacity(0.22)
        default: return Ink.hairline
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .scaledFont(14, weight: .bold)
                .foregroundStyle(foreground)
                .frame(width: 30, height: 30)
                .background(wash, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .scaledFont(15, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail)
                        .scaledFont(13)
                        .foregroundStyle(Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .scaledFont(12, weight: .semibold)
                    .foregroundStyle(Ink.faint)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The latest heart or body reading, a month of them as a line, and what it
/// means in words: against the usual range for heart, as a 30-day change for
/// body — weight is followed as a direction, not judged against a band.
struct VitalCard: View {
    let vital: TodaySummary.Vital
    let area: String

    private var isHeart: Bool { area == "heart" }

    private var statusText: String {
        isHeart ? HomeWords.status(vital).text : HomeWords.monthChange(vital)
    }

    private var statusColor: Color {
        guard isHeart else { return Ink.secondary }
        switch HomeWords.status(vital).tone {
        case .ok: return Ink.primary
        case .good: return Ink.measured
        case .attention: return Ink.absentInk
        case .muted: return Ink.secondary
        }
    }

    private var sub: String {
        if isHeart { return HomeWords.vitalSub(vital) }
        return "Measured \(HomeWords.dayLabel(vital.date, inline: true))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(vital.label)
                .scaledFont(13, weight: .medium)
                .foregroundStyle(Ink.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(HomeWords.num(vital.value, vital.places))
                    .figureFont(24, weight: .bold)
                    .foregroundStyle(Ink.primary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let unit = vital.unit, !unit.isEmpty {
                    Text(unit)
                        .scaledFont(12.5)
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                }
            }
            Sparkline(
                points: vital.spark,
                low: isHeart ? vital.usualLow : nil,
                high: isHeart ? vital.usualHigh : nil,
                color: AreaInk.color(area)
            )
            .padding(.vertical, 5)
            Text(statusText)
                .scaledFont(13, weight: .semibold)
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)
            if !sub.isEmpty {
                Text(sub)
                    .scaledFont(11.5)
                    .foregroundStyle(Ink.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardStyle()
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Opens its history")
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        let unit = vital.unit.map { " \($0)" } ?? ""
        let parts = ["\(vital.label), \(HomeWords.num(vital.value, vital.places))\(unit)", statusText, sub]
        return parts.filter { !$0.isEmpty }.joined(separator: ". ") + "."
    }
}

/// One recent session: what, when, and how long, far and hard.
struct WorkoutRow: View {
    let session: TodaySummary.Workouts.Session

    private var symbol: String {
        switch (session.activity ?? "").lowercased() {
        case "running": return "figure.run"
        case "walking": return "figure.walk"
        case "hiking": return "figure.hiking"
        case "cycling": return "figure.outdoor.cycle"
        case "swimming": return "figure.pool.swim"
        default: return "figure.mixed.cardio"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .scaledFont(15, weight: .semibold)
                .foregroundStyle(AreaInk.workouts)
                .frame(width: 34, height: 34)
                .background(AreaInk.workouts.opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(HomeWords.titleCase(session.activity))
                    .scaledFont(14, weight: .semibold)
                    .foregroundStyle(Ink.primary)
                Text(HomeWords.workoutWhen(session.startedAt))
                    .scaledFont(12)
                    .foregroundStyle(Ink.faint)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(HomeWords.duration(session.minutes))
                    .figureFont(13.5)
                    .foregroundStyle(Ink.primary)
                let extras = [
                    session.distanceKm.map { "\(HomeWords.num($0, 1)) km" },
                    session.activeEnergyKcalEstimated.map { "\(HomeWords.num($0)) kcal" },
                ].compactMap { $0 }
                if !extras.isEmpty {
                    Text(extras.joined(separator: " · "))
                        .figureFont(11.5, weight: .regular)
                        .foregroundStyle(Ink.muted)
                }
            }
        }
        .frame(minHeight: 52)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
