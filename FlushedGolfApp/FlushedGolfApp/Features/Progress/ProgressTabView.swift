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
                    VStack(spacing: 14) {
                        clubFilter
                        Group {
                            // What the golfer is working on, when a focus is set
                            FocusRow(refresh: swings.count)
                            WeekCard(week: week, club: filter == .all ? nil : filter.title)
                            TempoCard(points: ProgressSummary.tempoByDay(measured))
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
        filteredSwings.map { ProgressSummary.Swing(id: $0.id, date: $0.recordedAt, tempo: Self.tempo($0)) }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            // Four across while each is whole; then two rows of two; and at the largest text
            // sizes one under another, where a label may wrap. Each keeps its own width in the
            // row: in equal columns "average tempo" was cut short.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    stat(.swings)
                    Spacer(minLength: Design.Space.gap)
                    stat(.sessions)
                    Spacer(minLength: Design.Space.gap)
                    stat(.tempo)
                    Spacer(minLength: Design.Space.gap)
                    stat(.spread)
                }
                Grid(alignment: .leading, horizontalSpacing: Design.Space.gap, verticalSpacing: Design.Space.gap) {
                    GridRow {
                        stat(.swings).frame(maxWidth: .infinity, alignment: .leading)
                        stat(.sessions).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    GridRow {
                        stat(.tempo).frame(maxWidth: .infinity, alignment: .leading)
                        stat(.spread).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    ForEach(Stat.allCases, id: \.self) { stat($0, whole: false) }
                }
            }
            if let note = ProgressText.note(week) {
                Text(note)
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .designCard(raised: false)
        .accessibilityIdentifier("progress.week")
    }

    private enum Stat: CaseIterable {
        case swings, sessions, tempo, spread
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

/// Tempo by practice day, against the band typical of tour players
private struct TempoCard: View {
    let points: [ProgressSummary.TempoPoint]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tempo")
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("backswing : downswing")
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .accessibilityLabel("Backswing to downswing")
                }
                Spacer(minLength: Design.Space.gap)
                if let latest = points.last {
                    VStack(alignment: .trailing, spacing: 0) {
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
                Text("The shaded band is around 3:1, what a small study of tour professionals measured.")
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .designCard(raised: false)
        .accessibilityIdentifier("progress.tempo")
    }

    /// The line in the text's colour, as the drawing has it: the green is the band's, what to aim at
    private var chart: some View {
        let days = ProgressSummary.chartDays(points, now: .now)
        let band = ProgressSummary.tourBand
        return Chart {
            RectangleMark(yStart: .value("Low", band.lowerBound), yEnd: .value("High", band.upperBound))
                .foregroundStyle(Design.Palette.band)
            RuleMark(y: .value("Tour", (band.lowerBound + band.upperBound) / 2))
                .foregroundStyle(Design.Palette.bandLine)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 5]))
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
        .chartYScale(domain: ProgressSummary.chartTempos(points))
        .chartXScale(domain: days)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: ProgressSummary.labelStride(days))) { _ in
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
