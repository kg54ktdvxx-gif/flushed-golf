// MARK: - FocusViews.swift

// FlushedGolf - The training focus on screen: a row on Swings and in Report Card, and its own
// screen with the sessions since it was set, the next step and the drill
//
// Docs/COACH_LOOP_PLAN_2026-12-01.md, changes A and C (the owner: "Yes", 1 Dec 2026). Every figure
// is a count of the golfer's own swings, judged by `TrainingRules`; nothing is claimed under
// `FocusProgress.minimumReps` judged reps.

import Charts
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - FocusStatus

/// The focus with its sessions judged
struct FocusStatus: Equatable {
    let focus: CoachingNote.Focus
    let drill: SwingDrill?
    let setAt: Date
    let sessions: [SessionTally]
    let progress: FocusProgress

    /// Reps since the focus was set that couldn't be judged (the figure wasn't measured)
    var notJudged: Int { sessions.reduce(0) { $0 + $1.notJudged } }

    @MainActor
    static func load(_ focus: TrainingFocus, in context: ModelContext) async -> FocusStatus? {
        guard let kind = focus.focus else { return nil }
        let setAt = focus.setAt
        let descriptor = FetchDescriptor<RecordedSwing>(
            predicate: #Predicate { $0.recordedAt >= setAt },
            sortBy: [SortDescriptor(\.recordedAt)]
        )
        let swings = (try? context.fetch(descriptor)) ?? []
        let measures = await RepMeasures.load(swings, in: context)
        let sessions = TrainingFocusStore.sessions(for: focus, swings: swings, measures: measures)
        return FocusStatus(
            focus: kind,
            drill: focus.drill,
            setAt: setAt,
            sessions: sessions,
            progress: .make(baselineMet: focus.baselineMet, baselineJudged: focus.baselineJudged, sessions: sessions)
        )
    }
}

// MARK: - FocusText

enum FocusText {
    /// "7 of 10"
    static func tally(_ met: Int, _ judged: Int) -> String { "\(met) of \(judged)" }

    /// The row's second line
    static func summary(_ status: FocusStatus?) -> String {
        guard let status else { return "Working it out…" }
        let progress = status.progress
        if progress.judgedSince == 0 {
            return "No reps yet. Film with this focus and each swing counts as one."
        }
        if progress.standing == .notEnough {
            return "\(tally(progress.metSince, progress.judgedSince)) so far. Too early to tell: \(FocusProgress.minimumReps) reps needed."
        }
        return "Latest sessions: \(tally(progress.recentMet, progress.recentJudged)). \(standing(progress.standing))."
    }

    static func standing(_ standing: FocusProgress.Standing) -> String {
        switch standing {
        case .notEnough: "Too early to tell"
        case .noBaseline: "Too few swings before it to compare"
        case .improving: "Better than before you set it"
        case .steady: "About the same as before you set it"
        case .worse: "Fewer than before you set it"
        }
    }

    static func baseline(_ progress: FocusProgress) -> String {
        progress.baselineJudged == 0
            ? "No swings in the 30 days before could be judged on this."
            : "In the 30 days before: \(tally(progress.baselineMet, progress.baselineJudged))."
    }
}

// MARK: - FocusRow

/// "Working on: a smoother backswing" with where it stands; opens the focus's own screen.
/// Nothing shows when no focus is set.
struct FocusRow: View {
    /// Changes when swings are added or analysed, so the row works its figures out again
    let refresh: Int

    @Query(filter: #Predicate<TrainingFocus> { $0.endedAt == nil }, sort: \TrainingFocus.setAt, order: .reverse)
    private var active: [TrainingFocus]
    @Environment(\.modelContext) private var modelContext
    @State private var status: FocusStatus?
    @State private var showDetail = false

    var body: some View {
        if let focus = active.first, let kind = focus.focus {
            Button {
                showDetail = true
            } label: {
                DesignGroup(raised: false) {
                    DesignRow(title: "Working on: " + TrainingRules.title(kind).lowercased(), subtitle: FocusText.summary(status), symbol: .check) {
                        DesignRowValue()
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("focus.row")
            .task(id: "\(focus.id)-\(refresh)") {
                status = await FocusStatus.load(focus, in: modelContext)
            }
            .sheet(isPresented: $showDetail) {
                FocusDetailView(focus: focus)
            }
        }
    }
}

// MARK: - FocusDetailView

struct FocusDetailView: View {
    let focus: TrainingFocus

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var status: FocusStatus?
    @State private var confirmStop = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let kind = focus.focus {
                        heading(kind)
                    }
                    if let status {
                        progressCard(status)
                        nextStepCard(status)
                        if let drill = status.drill { drillCard(drill) }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                    Button("Stop Working on This", role: .destructive) { confirmStop = true }
                        .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                        .padding(.top, 8)
                        .accessibilityIdentifier("focus.stop")
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.bottom, 24)
            }
            .background(Design.Palette.ground)
            .navigationTitle("Your Focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Close", symbol: .close)
                    }
                    .tint(Design.Palette.text)
                    .accessibilityIdentifier("focus.close")
                }
            }
            .confirmationDialog("Stop working on this?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop", role: .destructive) {
                    TrainingFocusStore.stop(in: modelContext)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your swings stay as they are. Set a new focus from any swing's \"one thing to work on\".")
            }
        }
        .environment(\.colorScheme, .dark)
        .task { status = await FocusStatus.load(focus, in: modelContext) }
    }

    private func heading(_ kind: CoachingNote.Focus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(TrainingRules.title(kind))
                .font(.title2.bold())
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Text(TrainingRules.criterion(kind))
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
            Text("Since \(focus.setAt.formatted(date: .abbreviated, time: .omitted))")
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
        }
        .padding(.top, 8)
    }

    private func progressCard(_ status: FocusStatus) -> some View {
        let progress = status.progress
        return VStack(alignment: .leading, spacing: 10) {
            Text("Reps that counted")
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Text(FocusText.summary(status))
                .font(.body)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("focus.summary")
            if !status.sessions.isEmpty {
                chart(status)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(FocusText.baseline(progress))
                if progress.judgedSince > 0 {
                    Text("Since you set it: \(FocusText.tally(progress.metSince, progress.judgedSince)) in \(status.sessions.count == 1 ? "1 session" : "\(status.sessions.count) sessions").")
                }
                if status.notJudged > 0 {
                    Text("\(status.notJudged == 1 ? "1 swing" : "\(status.notJudged) swings") couldn't be judged: the figure wasn't measured. They don't count either way.")
                }
                // The measurement cards (the owner's wording, 6 Dec 2026): a session's results mislead
                Text(MeasurementCards.sessionNote)
                    .accessibilityIdentifier("focus.sessionNote")
            }
            .font(Design.TextStyle.note)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .designCard(raised: false)
        .accessibilityIdentifier("focus.progress")
    }

    /// Each session's share of reps that counted, with its count; the dashed line is the 30 days before
    private func chart(_ status: FocusStatus) -> some View {
        Chart {
            if let baseline = status.progress.baselineShare, status.progress.baselineJudged >= FocusProgress.minimumBaseline {
                RuleMark(y: .value("Before", baseline * 100))
                    .foregroundStyle(Design.Palette.secondText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 5]))
            }
            ForEach(Array(status.sessions.enumerated()), id: \.offset) { index, session in
                if let share = session.share {
                    BarMark(x: .value("Session", "\(index + 1)"), y: .value("Counted", share * 100))
                        .foregroundStyle(session.judged >= FocusProgress.countedSessionReps ? Design.Palette.accent : Design.Palette.accent.opacity(0.4))
                        .annotation(position: .top) {
                            Text(FocusText.tally(session.met, session.judged))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(Design.Palette.secondText)
                        }
                }
            }
        }
        .chartYScale(domain: 0 ... 110)
        .chartYAxis {
            AxisMarks(values: [0, 50, 100]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
            }
        }
        .frame(height: 160)
        .accessibilityLabel("Reps that counted in each session since you set this focus")
    }

    private func nextStepCard(_ status: FocusStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Next")
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Text(TrainingRules.nextStepSentence(status.progress.nextStep, drill: status.drill))
                .font(.body)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("focus.next")
            // The owner's decision D6 (5 Dec 2026): no study sets these thresholds
            Text("These steps are the app's own rules of thumb, not research.")
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .designCard(raised: false)
    }

    private func drillCard(_ drill: SwingDrill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(drill.title)
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            if let note = MeasurementCards.drillNote(drill) {
                Text(note)
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(drill.instructions)
                .font(.body)
                .foregroundStyle(Design.Palette.text.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            Group {
                Text("Harder: ").bold() + Text(drill.progression)
                Text("Easier: ").bold() + Text(drill.regression)
                Text(drill.safety)
            }
            .font(.subheadline)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .designCard(raised: false)
        .accessibilityIdentifier("focus.drill")
    }
}

// MARK: - FocusPickerView

/// Settings › Focus: choose the one thing to work on, or none. The drill is the first the app
/// offers for it; a swing's own card may offer another order.
struct FocusPickerView: View {
    @Query(filter: #Predicate<TrainingFocus> { $0.endedAt == nil }, sort: \TrainingFocus.setAt, order: .reverse)
    private var active: [TrainingFocus]
    @Environment(\.modelContext) private var modelContext
    @State private var setting: CoachingNote.Focus?

    private static let choices = CoachingNote.Focus.allCases.filter(TrainingRules.isTrainable)

    var body: some View {
        List {
            Section {
                ForEach(Self.choices, id: \.self) { focus in
                    Button {
                        choose(focus)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TrainingRules.title(focus))
                                    .foregroundStyle(Design.Palette.text)
                                Text(TrainingRules.criterion(focus))
                                    .font(.footnote)
                                    .foregroundStyle(Design.Palette.secondText)
                            }
                            Spacer()
                            if setting == focus {
                                ProgressView()
                            } else if active.first?.focus == focus {
                                Image(symbol: .check).foregroundStyle(Design.Palette.accent)
                            }
                        }
                    }
                    .disabled(setting != nil)
                    .accessibilityIdentifier("focus.choice.\(focus.rawValue)")
                }
            } footer: {
                Text("Each swing you film or import is judged against your focus. The checks from behind need a video filmed from behind.")
            }
            Section {
                Button {
                    TrainingFocusStore.stop(in: modelContext)
                } label: {
                    HStack {
                        Text("None").foregroundStyle(Design.Palette.text)
                        Spacer()
                        if active.isEmpty { Image(symbol: .check).foregroundStyle(Design.Palette.accent) }
                    }
                }
                .accessibilityIdentifier("focus.choice.none")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Design.Palette.ground)
        .navigationTitle("Focus")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ focus: CoachingNote.Focus) {
        guard active.first?.focus != focus else { return }
        setting = focus
        Task {
            await TrainingFocusStore.set(focus, drill: SwingCoaching.drills(for: focus).first, in: modelContext)
            setting = nil
        }
    }
}
