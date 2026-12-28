// MARK: - ProgressTabView.swift

// FlushedGolf - Progress tab
//
// Shows only what the pipeline measures reliably today: the last 7 days (swings, sessions, average
// tempo and how steady it was), tempo per practice day, and the swing closest to your usual tempo.
// The older dashboards (TrendChartsView, FaultProgressionDashboardView) are built on 3D-derived
// metrics from models that were lost, so they stay out of the tab until those numbers exist again
// (Docs/RESTART_REVIEW.md §2).
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Progress
// with nothing yet", "Progress with swings"): redrawn, not rethought (plan §4). The numbers and
// their wording are ProgressSummary.swift.

import Charts
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - ProgressTabView

struct ProgressTabView: View {
    @Query(sort: \RecordedSwing.recordedAt, order: .forward)
    private var swings: [RecordedSwing]

    @Environment(\.modelContext) private var modelContext
    @State private var filter: ProgressClubFilter = .all
    @State private var previews = SwingPreviewStore()
    @Environment(\.dismiss) private var dismiss

    /// Opened over Swings from its Report Card row (20 Nov 2026: it was a tab), with a stack of
    /// its own so the swing of the week opens from it. Pushed onto Swings' stack instead, the
    /// swing's sheet came up over this screen without the swing.
    var body: some View {
        NavigationStack {
            ScrollView {
                if !swings.isEmpty {
                    VStack(spacing: Design.Space.gap) {
                        clubFilter
                        Group {
                            // What the golfer is working on, when a focus is set
                            FocusRow(refresh: swings.count)
                            WeekCard(week: week, club: filter == .all ? nil : filter.title)
                            TempoCard(
                                points: ProgressSummary.tempoByDay(measured.filter { $0.view == week.tempoView }),
                                view: week.tempoView,
                                ownBand: ProgressSummary.ownBand(measured, view: week.tempoView, now: .now)
                            )
                            if let typical {
                                TypicalSwingCard(
                                    swing: typical,
                                    number: PracticeSessionController.numberToday(of: typical, modelContext: modelContext),
                                    previews: previews
                                )
                            }
                        }
                        .padding(.horizontal, Design.Space.margin)
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
            .background(Design.Palette.ground)
            .overlay {
                if swings.isEmpty { nothingYet }
            }
            .navigationTitle("Report Card")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", symbol: .close)
                    }
                    .tint(Design.Palette.text)
                    .accessibilityIdentifier("report.close")
                }
            }
            .navigationDestination(for: RecordedSwing.self) { swing in
                SwingReviewDestination(swing: swing)
                    .id(swing.id)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    /// No swings at all: what the tab is for, and what fills it
    private var nothingYet: some View {
        DesignEmptyState(
            symbol: .progress,
            title: "Nothing to Show Yet",
            message: "Film or import a few swings. Your week and your tempo appear here."
        )
        .padding(.horizontal, Design.Space.margin)
        .accessibilityIdentifier("progress.empty")
    }

    /// One club's numbers, or every club's. Today's chips, kept: the drawing has none.
    private var clubFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Design.Space.tight) {
                ForEach(ProgressClubFilter.allCases) { option in
                    DesignChip(title: option.title, isSelected: filter == option) {
                        filter = option
                    }
                    .accessibilityIdentifier("progress.filter.\(option.rawValue)")
                }
            }
            .padding(.horizontal, Design.Space.margin)
        }
        .sensoryFeedback(.selection, trigger: filter)
    }

    // MARK: - Numbers

    private var filteredSwings: [RecordedSwing] {
        swings.filter { filter.matches($0) }
    }

    /// The swings as Progress counts them
    private var measured: [ProgressSummary.Swing] {
        filteredSwings.map {
            ProgressSummary.Swing(
                id: $0.id, date: $0.recordedAt, tempo: Self.tempo($0), view: $0.cameraView, isAnalysing: $0.isProcessing
            )
        }
    }

    private var week: ProgressSummary.Week {
        ProgressSummary.week(measured, now: .now, gap: SwingSession.gap)
    }

    private var typical: RecordedSwing? {
        guard let id = week.typical else { return nil }
        return filteredSwings.first { $0.id == id }
    }

    static func tempo(_ swing: RecordedSwing) -> Double? {
        guard let ratio = swing.decodedMetrics?.tempoRatio, ratio.isFinite, ratio > 0 else { return nil }
        return Double(ratio)
    }
}

// MARK: - ProgressClubFilter

enum ProgressClubFilter: String, CaseIterable, Identifiable {
    case all, driver, irons, wedges

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .driver: "Driver"
        case .irons: "Irons"
        case .wedges: "Wedges"
        }
    }

    func matches(_ swing: RecordedSwing) -> Bool {
        switch self {
        case .all: true
        case .driver: SwingFilter.driver.matches(swing)
        case .irons: SwingFilter.irons.matches(swing)
        case .wedges: SwingFilter.wedges.matches(swing)
        }
    }
}

// MARK: - WeekCard

/// The last 7 days in four numbers, and what they rest on
private struct WeekCard: View {
    let week: ProgressSummary.Week
    /// The club the numbers are for, when a chip narrows them
    let club: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 7 Days")
                    .font(Design.TextStyle.headline)
                    .foregroundStyle(Design.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Design.Space.gap)
                if let club {
                    Text(club)
                        .font(Design.TextStyle.note.weight(.semibold))
                        .foregroundStyle(Design.Palette.secondText)
                }
            }
            // In a row while each is whole; then two to a row; and at the largest text sizes one
            // under another, where a label may wrap. Each keeps its own width in the row: in equal
            // columns "average tempo" was cut short.
            let stats = shownStats
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(stats.enumerated()), id: \.element) { index, item in
                        if index > 0 { Spacer(minLength: Design.Space.gap) }
                        stat(item)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: Design.Space.gap, verticalSpacing: Design.Space.gap) {
                    ForEach(Array(stride(from: 0, to: stats.count, by: 2)), id: \.self) { first in
                        GridRow {
                            ForEach(stats[first ..< min(first + 2, stats.count)], id: \.self) { item in
                                stat(item).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    ForEach(stats, id: \.self) { stat($0, whole: false) }
                }
            }
            // The facts under the figures, one to a row with its symbol, across a hairline
            let facts = ProgressText.facts(week)
            if !facts.isEmpty {
                DesignHairline()
                    .padding(.vertical, 2)
                VStack(alignment: .leading, spacing: Design.Space.tight) {
                    ForEach(facts, id: \.text) { fact in
                        Label {
                            Text(fact.text)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            if let symbol = Self.symbol(fact.kind) {
                                Image(symbol: symbol)
                            }
                        }
                    }
                }
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.secondText)
                // At the accessibility sizes the symbols took a quarter of the row: words only
                .labelStyle(FactLabelStyle(symbols: !typeSize.isAccessibilitySize))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("progress.week.facts")
            }
        }
        .designCard(raised: false)
        .accessibilityIdentifier("progress.week")
    }

    /// A fact's symbol beside its words, or the words alone
    private struct FactLabelStyle: LabelStyle {
        let symbols: Bool

        func makeBody(configuration: Configuration) -> some View {
            if symbols {
                DefaultLabelStyle().makeBody(configuration: configuration)
            } else {
                configuration.title
            }
        }
    }

    private static func symbol(_ kind: ProgressText.Fact.Kind) -> Design.Symbol? {
        switch kind {
        case .view: .cameraView
        case .notMeasured: .notFound
        case .analysing: .info
        case .meaning: .info
        case .empty: nil
        }
    }

    private enum Stat: CaseIterable {
        case swings, sessions, tempo, spread
    }

    /// "Swing to swing" only once it can be told: until 8 Dec 2026 it stood as a bare dash
    private var shownStats: [Stat] {
        Stat.allCases.filter { $0 != .spread || ProgressSummary.showsSpread(week) }
    }

    private func words(_ stat: Stat) -> (value: String, label: String) {
        switch stat {
        case .swings: ("\(week.swings)", ProgressText.swings(week.swings))
        case .sessions: ("\(week.sessions)", ProgressText.sessions(week.sessions))
        case .tempo: (ProgressText.tempo(week.averageTempo), "average tempo")
        case .spread: (ProgressText.spread(week.spread), "swing to swing")
        }
    }

    /// A number over what it counts. `whole`: on one line at its own width, for a row; otherwise
    /// it takes the width it is given and its label may wrap.
    @ViewBuilder
    private func stat(_ stat: Stat, whole: Bool = true) -> some View {
        let (value, label) = words(stat)
        let block = VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(Design.TextStyle.title)
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
                .lineLimit(1)
            Text(label)
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
                .lineLimit(whole ? 1 : nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value == ProgressText.none ? "\(label): none yet" : "\(value) \(label)")
        if whole {
            block.fixedSize()
        } else {
            block.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - TempoCard

/// Tempo by practice day, of the swings filmed one way. Where the build may show W3 (the owner's
/// builds until a golf coach reviews it), the band is the golfer's own usual for that view
/// (decision C6, 7 Dec 2026); otherwise there is no band, only a line at 3:1 (25 Dec 2026).
private struct TempoCard: View {
    let points: [ProgressSummary.TempoPoint]
    let view: DetectedCameraView
    /// The golfer's own usual for `view`; nil with too few swings
    let ownBand: ClosedRange<Double>?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// W3, where it is shown with the golfer's own band
    private var ownCaption: String? {
        ownBand == nil ? nil : TempoByView.shown(TempoByView.Words.band(view), to: CoachPreview.audience)
    }

    /// The golfer's own band where the build may show it; nil: the line at 3:1
    private var shownBand: ClosedRange<Double>? { ownCaption == nil ? nil : ownBand }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            // The latest figure beside the title; under it at the accessibility sizes, where beside
            // it "backswing" broke over two lines
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Design.Space.tight))
                : AnyLayout(HStackLayout(alignment: .top))
            header {
                // The view as a quiet label under the title rather than on the end of the subtitle
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tempo")
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("backswing : downswing")
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .accessibilityLabel("Backswing to downswing")
                    if FilmedViewLabel.text(view) != nil {
                        FilmedViewLabel(view: view)
                            .padding(.top, 4)
                            .accessibilityIdentifier("progress.tempo.view")
                    }
                }
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: Design.Space.gap)
                }
                if let latest = points.last {
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                        Text(ProgressText.tempo(latest.ratio))
                            .font(Design.TextStyle.title)
                            .monospacedDigit()
                            .foregroundStyle(Design.Palette.text)
                        Text(ProgressText.day(latest.day))
                            .font(Design.TextStyle.note)
                            .foregroundStyle(Design.Palette.secondText)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ProgressText.latestSpoken(latest))
                    .accessibilityIdentifier("progress.tempo.latest")
                }
            }

            if points.isEmpty {
                Text("Tempo appears once a swing is found in a video.")
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                chart
                Text(ownCaption ?? "The dashed line is 3:1, about what a small study of tour professionals measured.")
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("progress.tempo.band")
                // The owner's builds: W3 hasn't been reviewed by a golf coach yet
                CoachPreviewNote(shows: ownCaption != nil && TempoByView.Words.band(view)?.isReviewed == false)
            }
        }
        .designCard(raised: false)
        .accessibilityIdentifier("progress.tempo")
    }

    /// The line in the text's colour, as the drawing has it: the green is the band's, what to aim at
    private var chart: some View {
        let days = ProgressSummary.chartDays(points, now: .now)
        let band = shownBand ?? ProgressSummary.aroundTour
        return Chart {
            if let shownBand {
                RectangleMark(yStart: .value("Low", shownBand.lowerBound), yEnd: .value("High", shownBand.upperBound))
                    .foregroundStyle(Design.Palette.band)
                RuleMark(y: .value("Middle", (shownBand.lowerBound + shownBand.upperBound) / 2))
                    .foregroundStyle(Design.Palette.bandLine)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 5]))
            } else {
                RuleMark(y: .value("Tour", ProgressSummary.tourTempo))
                    .foregroundStyle(Design.Palette.secondText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 5]))
            }
            ForEach(points) { point in
                LineMark(x: .value("Day", point.day, unit: .day), y: .value("Tempo", point.ratio))
                    .foregroundStyle(Design.Palette.text)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                PointMark(x: .value("Day", point.day, unit: .day), y: .value("Tempo", point.ratio))
                    .symbol {
                        Circle()
                            .fill(Design.Palette.ground)
                            .overlay(Circle().strokeBorder(Design.Palette.text, lineWidth: 2.5))
                            .frame(width: 11, height: 11)
                    }
            }
        }
        .chartYScale(domain: ProgressSummary.chartTempos(points, band: band))
        .chartXScale(domain: days)
        .chartYAxis {
            // Whole tempos only, as the dates are written: until 8 Dec 2026 the side had no scale
            AxisMarks(position: .trailing, values: ProgressSummary.chartTempoLabels(points, band: band, halves: !typeSize.isAccessibilitySize)) { value in
                AxisValueLabel {
                    if let ratio = value.as(Double.self) { Text(SwingText.tempo(ratio)) }
                }
                .font(Design.TextStyle.label)
                .foregroundStyle(Design.Palette.secondText)
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: ProgressSummary.labelStride(days, labels: typeSize.isAccessibilitySize ? 2 : 4))) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(Design.TextStyle.label)
                    .foregroundStyle(Design.Palette.secondText)
            }
        }
        .frame(height: 120)
        .accessibilityLabel("Tempo by practice day")
    }
}

// MARK: - TypicalSwingCard

/// The swing closest to the week's average tempo, as its tile; opens it
private struct TypicalSwingCard: View {
    let swing: RecordedSwing
    let number: Int
    let previews: SwingPreviewStore

    var body: some View {
        NavigationLink(value: swing) {
            HStack(spacing: 14) {
                SwingTile(swing: swing, number: number, previews: previews)
                    .frame(width: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Swing of the Week")
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                    Text(ProgressText.typical(number: number, recordedAt: swing.recordedAt))
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.secondText)
                    // Why this one. Kept from before the redesign: the drawing leaves it out.
                    Text("Closest to your average tempo")
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(symbol: .forward)
                    .font(Design.TextStyle.note.weight(.semibold))
                    .foregroundStyle(Design.Palette.secondText)
                    .accessibilityHidden(true)
            }
            .designCard(raised: false, padding: Design.Space.gap)
            .contentShape(RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous))
            // One thing to VoiceOver, as the button it is
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the swing")
        .accessibilityIdentifier("progress.typical")
    }

    private var spoken: String {
        var text = "Swing of the week: " + ProgressText.typical(number: number, recordedAt: swing.recordedAt)
        if let tempo = ProgressTabView.tempo(swing) { text += ", " + SwingText.tempoSpoken(tempo) }
        return text + ", closest to your average tempo"
    }
}
