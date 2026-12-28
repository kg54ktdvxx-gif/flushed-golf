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
    /// The view a tempo focus counts; nil for the other focuses
    let view: DetectedCameraView?
    /// A tempo focus's reps filmed another way, counted apart
    let apart: [TrainingFocusStore.ApartTally]
    /// The newest session's first five swings against the focus (W1); nil when too few of them
    /// could be judged, or there is no session yet
    var latestFirstSwings: FirstSwings.Tally?

    /// Reps since the focus was set that couldn't be judged (the figure wasn't measured)
    var notJudged: Int { sessions.reduce(0) { $0 + $1.notJudged } }

    /// W2 of the coach plan: which view a tempo focus counts, where the build may show it
    func viewNote(for audience: CoachAudience) -> String? {
        view.flatMap { TempoByView.shown(TempoByView.Words.focusCounted($0), to: audience) }
    }

    /// Whether `viewNote` shows text a golf coach hasn't reviewed yet
    func viewNoteAwaitsReview(for audience: CoachAudience) -> Bool {
        guard viewNote(for: audience) != nil, let view, let sentence = TempoByView.Words.focusCounted(view) else { return false }
        return !sentence.isReviewed
    }

    @MainActor
    static func load(_ focus: TrainingFocus, in context: ModelContext) async -> FocusStatus? {
        guard let kind = focus.focus else { return nil }
        let setAt = focus.setAt
        // The baseline's 30 days too: a tempo focus works its baseline out again for its view
        let from = setAt.addingTimeInterval(-TrainingFocusStore.baselineWindow)
        let descriptor = FetchDescriptor<RecordedSwing>(
            predicate: #Predicate { $0.recordedAt >= from },
            sortBy: [SortDescriptor(\.recordedAt)]
        )
        let swings = (try? context.fetch(descriptor)) ?? []
        let measures = await RepMeasures.load(swings, in: context)
        let tally = TrainingFocusStore.tally(for: focus, swings: swings, measures: measures)
        var latestFirst = tally.firstSwings.last ?? nil
        #if DEBUG
            // Development only (`--focus-fake-first-swings 4,5`): the first-five line with these
            // figures, for looking at it on the simulator, whose fixture session rightly has none
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--focus-fake-first-swings"), index + 1 < arguments.count {
                let figures = arguments[index + 1].split(separator: ",").compactMap { Int($0) }
                if figures.count == 2 { latestFirst = FirstSwings.Tally(start: setAt, met: figures[0], judged: figures[1]) }
            }
        #endif
        return FocusStatus(
            focus: kind,
            drill: focus.drill,
            setAt: setAt,
            sessions: tally.sessions,
            progress: .make(baselineMet: tally.baselineMet, baselineJudged: tally.baselineJudged, sessions: tally.sessions),
            view: tally.view,
            apart: tally.apart,
            latestFirstSwings: latestFirst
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
            return "No reps yet. Film with this focus: each swing the app can judge is a rep."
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

    /// "3 swings filmed face on are counted apart: 2 of 3 in range."
    static func apart(_ apart: TrainingFocusStore.ApartTally) -> String {
        "\(TempoByView.swings(apart.judged, apart.view)) \(apart.judged == 1 ? "is" : "are") counted apart: "
            + "\(tally(apart.met, apart.judged)) in range."
    }
}

// MARK: - FilmedViewLabel

/// Which way the swings counted were filmed, as a quiet label beside a card's title ("Face on"):
/// metadata, not a button, so no capsule (on iOS a filled capsule reads as a filter to tap).
/// Nothing for a view that isn't known.
struct FilmedViewLabel: View {
    let view: DetectedCameraView

    static func text(_ view: DetectedCameraView) -> String? {
        switch view {
        case .downTheLine: "From behind"
        case .faceOn: "Face on"
        case .unknown: nil
        }
    }

    var body: some View {
        if let text = Self.text(view) {
            Label {
                Text(text)
            } icon: {
                Image(symbol: .cameraView)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Design.Palette.secondText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Filmed \(text.lowercased())")
        }
    }
}

// MARK: - FoldedNotes

/// Notes behind a tap under a card's figures ("About these counts"): the reasons, not the
/// figures. The whole row is the button, at least 44 points tall.
struct FoldedNotes: View {
    let title: String
    /// Each note with its accessibility identifier
    let notes: [(text: String, id: String)]
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Design.Palette.text)
                    Spacer(minLength: 0)
                    Image(symbol: .down)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Design.Palette.secondText)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: Design.Space.target)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(notes, id: \.id) { note in
                        Text(note.text)
                            .accessibilityIdentifier(note.id)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var status: FocusStatus?
    @State private var confirmStop = false

    /// Whether the status was handed in, and so isn't loaded from the library
    private let statusGiven: Bool

    /// `status`: shown as it is, with nothing loaded; the snapshot tests draw the screen from one
    /// they made. Without it the focus's own is loaded from the library.
    init(focus: TrainingFocus, status: FocusStatus? = nil) {
        self.focus = focus
        statusGiven = status != nil
        _status = State(initialValue: status)
    }

    /// At the accessibility text sizes things go one under another instead of side by side
    private var stacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Cards 12 apart, 20 under the heading (the owner, 7 Dec 2026: "very busy")
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    if let kind = focus.focus {
                        heading(kind)
                            .padding(.bottom, Design.Space.tight)
                    }
                    if let status {
                        progressCard(status)
                        nextStepCard(status)
                        if let drill = status.drill { drillCard(drill) }
                        // The owner's builds: this screen shows advice a golf coach hasn't reviewed yet
                        CoachPreviewNote(
                            shows: MeasurementCards.focusAwaitsReview(drills: [status.drill].compactMap(\.self), for: CoachPreview.audience)
                                || status.viewNoteAwaitsReview(for: CoachPreview.audience)
                                || FirstSwings.awaitsReview(status.latestFirstSwings, for: CoachPreview.audience)
                        )
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                    Button("Stop Working on This", role: .destructive) { confirmStop = true }
                        .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                        .padding(.top, Design.Space.tight)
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
        .task { if !statusGiven { status = await FocusStatus.load(focus, in: modelContext) } }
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

    /// What counted: the sentence, the sessions' chart, the before-and-since figures as two tiles,
    /// any reps kept apart, and the reasons behind "About these counts"
    private func progressCard(_ status: FocusStatus) -> some View {
        let progress = status.progress
        // The reasons, not the figures: which view is counted (W2) and why a session misleads
        let notes = [
            status.viewNote(for: CoachPreview.audience).map { (text: $0, id: "focus.viewNote") },
            MeasurementCards.sessionNote(for: CoachPreview.audience).map { (text: $0, id: "focus.sessionNote") },
        ].compactMap(\.self)
        return VStack(alignment: .leading, spacing: Design.Space.gap) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Design.Space.gap) {
                    progressTitle
                    Spacer(minLength: 0)
                    if let view = status.view { FilmedViewLabel(view: view) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    progressTitle
                    if let view = status.view { FilmedViewLabel(view: view) }
                }
            }
            Text(FocusText.summary(status))
                .font(.body)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("focus.summary")
            if !status.sessions.isEmpty {
                chart(status)
            }
            tiles(progress, sessions: status.sessions.count)
            // W1: what the start of the latest session showed, where the build may say it
            if let first = FirstSwings.shown(status.latestFirstSwings, to: CoachPreview.audience) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(FirstSwings.Words.heading)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(first)
                        .font(.subheadline)
                        .foregroundStyle(Design.Palette.secondText)
                        .accessibilityIdentifier("focus.firstSwings")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            // Facts that come up now and then: reps of the other view, swings not judged
            if !status.apart.isEmpty || status.notJudged > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(status.apart, id: \.view) { apart in
                        Text(FocusText.apart(apart))
                            .accessibilityIdentifier("focus.apart")
                    }
                    if status.notJudged > 0 {
                        Text("\(status.notJudged == 1 ? "1 swing" : "\(status.notJudged) swings") couldn't be judged: the figure wasn't measured. They don't count either way.")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !notes.isEmpty {
                // The fold's row is 44 points tall, so its words sit 12 under the hairline
                VStack(alignment: .leading, spacing: 0) {
                    DesignHairline()
                    FoldedNotes(title: "About these counts", notes: notes)
                }
            }
        }
        .designCard(raised: false)
        .accessibilityIdentifier("focus.progress")
    }

    private var progressTitle: some View {
        Text("Reps that counted")
            .font(Design.TextStyle.headline)
            .foregroundStyle(Design.Palette.text)
            .accessibilityAddTraits(.isHeader)
    }

    /// The 30 days before and since it was set, side by side; one under the other at the
    /// accessibility text sizes. Each reads as its sentence.
    private func tiles(_ progress: FocusProgress, sessions: Int) -> some View {
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Design.Space.tight))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        let since = progress.judgedSince > 0
            ? "Since you set it: \(FocusText.tally(progress.metSince, progress.judgedSince)) in \(sessions == 1 ? "1 session" : "\(sessions) sessions")."
            : "Since you set it: no reps yet."
        return layout {
            FocusTile(
                label: "30 days before",
                value: progress.baselineJudged == 0 ? "–" : FocusText.tally(progress.baselineMet, progress.baselineJudged),
                detail: progress.baselineJudged == 0 ? "none could be judged" : nil
            )
            .accessibilityLabel(FocusText.baseline(progress))
            FocusTile(
                label: "Since you set it",
                value: progress.judgedSince == 0 ? "–" : FocusText.tally(progress.metSince, progress.judgedSince),
                detail: progress.judgedSince == 0 ? nil : (sessions == 1 ? "in 1 session" : "in \(sessions) sessions")
            )
            .accessibilityLabel(since)
        }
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
        // The chart's own labels stop growing at the largest ordinary size: at the accessibility
        // sizes the counts over the bars ran into each other and the bars were squeezed flat
        // (seen in the snapshot pictures, 9 Dec 2026). The figures are in the text around it.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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

    /// The drill: what to do, how to make it harder or easier, then the care line and, for a tempo
    /// drill, its note, quieter across a hairline
    private func drillCard(_ drill: SwingDrill) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            Text(drill.title)
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Text(drill.instructions)
                .font(.subheadline)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Text("Harder:").bold()) \(drill.progression)")
                Text("\(Text("Easier:").bold()) \(drill.regression)")
            }
            .font(.subheadline)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
            DesignHairline()
            VStack(alignment: .leading, spacing: 6) {
                Text(drill.safety)
                if let note = MeasurementCards.drillNote(drill, for: CoachPreview.audience) {
                    Text(note)
                }
            }
            .font(Design.TextStyle.note)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .designCard(raised: false)
        .accessibilityIdentifier("focus.drill")
    }
}

// MARK: - FocusTile

/// A figure on the focus screen: what it counts over its value, "4 of 6"
private struct FocusTile: View {
    let label: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Design.Palette.secondText)
            Text(value)
                .font(Design.TextStyle.title)
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.secondText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Design.Space.gap)
        .padding(.vertical, 10)
        .background(Design.Palette.raised, in: RoundedRectangle(cornerRadius: Design.Radius.note, style: .continuous))
        .accessibilityElement(children: .ignore)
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
