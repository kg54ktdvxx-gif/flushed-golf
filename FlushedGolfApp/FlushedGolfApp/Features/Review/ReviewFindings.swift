// MARK: - ReviewFindings.swift

// FlushedGolf - What the swing showed, inside the review screen's sheet: one line at rest, then
// the tempo as bars, the other measurements, and the one thing to work on with its drills
//
// R2 of Docs/REDESIGN_PLAN_2026-11-19.md. What is measured and what is said are unchanged:
// SwingObservations and SwingCoaching (FlushedGolfCore). The owner approved
// that wording on 18 Nov 2026, so every sentence here comes from there. The one new line is the
// resting summary, which is the tempo fact cut down to its two numbers.

import AVFoundation
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - ReviewRest

/// What the resting sheet has to say about a swing
enum ReviewRest: Equatable {
    /// A swing was found: its findings
    case findings
    /// The swing is being analysed
    case analysing
    /// The saved analysis is still being read. Nothing is known yet, so nothing is said.
    case reading
    /// The analysis has been read and holds no swing
    case noSwing
    /// The analysis failed (`RecordedSwing.analysisFailure`, kept since 1 Dec 2026)
    case failed

    nonisolated static func state(foundSwing: Bool, isProcessing: Bool, hasReadAnalysis: Bool, failed: Bool = false) -> ReviewRest {
        if foundSwing { return .findings }
        if isProcessing { return .analysing }
        if failed { return .failed }
        return hasReadAnalysis ? .noSwing : .reading
    }
}

// MARK: - ReviewSummary

/// The resting sheet's two lines
enum ReviewSummary {
    /// What the swing showed, in one sentence: the measurement behind the thing to work on
    nonisolated static func finding(_ observations: SwingObservations, focus: CoachingNote.Focus) -> String {
        let facts = SwingCoaching.facts(observations)
        let tempoLine = observations.tempo.map { "Tempo about \($0.written): \($0.verdict.lowercased()). A small study of tour professionals measured about 3:1." }
        // `facts` holds, in order, a sentence for tempo, track and plane, each only when measured
        let trackFact: String? = observations.path == nil ? nil : facts[observations.tempo == nil ? 0 : 1]
        let planeFact: String? = observations.plane == nil ? nil : facts.last
        switch focus {
        case .clubLeftPicture: return SwingCoaching.leftPictureSentence(observations.leaving?.sides ?? []) + ", so its path isn't drawn."
        case .overTheTop, .fromInside: return planeFact ?? trackFact ?? tempoLine ?? ""
        case .downAboveBack: return trackFact ?? tempoLine ?? ""
        case .tempoQuick, .tempoSlow, .keep: return tempoLine ?? trackFact ?? planeFact ?? SwingCoaching.tempoNote(observations) ?? ""
        }
    }

    /// "Work on: keep the backswing moving to the top."
    nonisolated static func action(cue: String, focus: CoachingNote.Focus) -> String {
        // Where the phone stands is not something to work on in the swing
        guard focus != .keep, focus != .clubLeftPicture, let first = cue.first else { return cue }
        return "Work on: " + first.lowercased() + cue.dropFirst()
    }
}

// MARK: - ReviewText

enum ReviewText {
    /// While "Analyse Again" runs, above what the earlier analysis showed
    nonisolated static let analysingAgain = "Analysing this swing again. What is shown is from the earlier analysis."
    /// When it could not be done
    nonisolated static let analyseAgainFailed = "This swing couldn't be analysed again. Its earlier analysis is kept."

    /// What the golfer said of the swing before seeing it, in a practice session with "call it
    /// first" on; nil when they weren't asked or didn't answer
    nonisolated static func call(_ feelCall: String?) -> String? {
        switch feelCall {
        case "good": "Before you saw it, you called this one good."
        case "not": "Before you saw it, you called this one not good."
        default: nil
        }
    }
}

// MARK: - ReviewStills

/// Two frames of the swing for the findings: the top, and part of the way down
@MainActor
@Observable
final class ReviewStills {
    private(set) var top: UIImage?
    private(set) var comingDown: UIImage?
    @ObservationIgnored private var loadedKey: String?

    func load(url: URL, top topTime: TimeInterval, impact: TimeInterval) async {
        let key = "\(url.path)|\(topTime)|\(impact)"
        guard loadedKey != key else { return }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 480)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.01, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.01, preferredTimescale: 600)

        var found: [UIImage?] = []
        for seconds in [topTime, topTime + (impact - topTime) * 0.6] {
            guard !Task.isCancelled else { return }
            if let (image, _) = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) {
                found.append(UIImage(cgImage: image))
            } else {
                found.append(nil)
            }
        }
        top = found[0]
        comingDown = found[1]
        if found.contains(where: { $0 != nil }) { loadedKey = key }
    }
}

// MARK: - ReviewSummaryRow

/// At rest: the finding and what to work on. Tapping it pulls the sheet up.
struct ReviewSummaryRow: View {
    let finding: String
    let action: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Design.Space.gap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(finding)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Design.Palette.text)
                        .lineLimit(3)
                    Text(action)
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.secondText)
                        .lineLimit(2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(symbol: .up)
                    .font(Design.TextStyle.body.weight(.semibold))
                    .foregroundStyle(Design.Palette.secondText)
            }
            .frame(minHeight: Design.Space.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The resting sheet shares the screen with the video: its line grows to the first
        // accessibility size and holds. Pulled up, the findings grow all the way.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHint("Shows what this swing showed")
        .accessibilityIdentifier("review.summary")
    }
}

// MARK: - ReviewFindingsContent

/// Pulled up: the tempo, the other measurements, and what to work on
struct ReviewFindingsContent: View {
    let observations: SwingObservations
    let stills: ReviewStills
    /// What the golfer said of the swing before seeing it ("good" or "not"); nil when not asked
    var feelCall: String?
    /// The swing itself: its frame rate, and the golfer's other swings to set it against
    var swing: RecordedSwing?
    let onOpenTempoTrainer: () -> Void

    @State private var againstOwn: TempoAgainstOwn?
    /// The training focus, if one is set (Docs/COACH_LOOP_PLAN_2026-12-01.md, change A)
    @Query(filter: #Predicate<TrainingFocus> { $0.endedAt == nil }, sort: \TrainingFocus.setAt, order: .reverse)
    private var activeFocuses: [TrainingFocus]
    @State private var settingFocus = false
    @State private var confirmReplace = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.modelContext) private var modelContext

    /// At the accessibility text sizes things go one under another instead of side by side
    private var stacked: Bool { typeSize.isAccessibilitySize }

    /// The app's own coaching, the same for every swing since 6 Dec 2026: Apple's on-device model
    /// no longer rewords the cause (decision M5; SwingCoaching's header)
    private var written: CoachingNote { SwingCoaching.written(for: observations) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What This Swing Showed")
                .font(.title2.bold())
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("review.findings.title")

            // Feel against real: what the golfer said before seeing it, above what was measured
            if let call = ReviewText.call(feelCall) {
                Text(call)
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.findings.call")
            }

            // The verdict first, then the measurements it came from (the owner, 24 Nov 2026)
            Text(written.focus == .keep ? "Verdict" : written.focus == .clubLeftPicture ? "Filming" : "Work On")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            workCard

            Text("Measured")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Design.Palette.text)
                .padding(.top, Design.Space.gap)
                .accessibilityAddTraits(.isHeader)
            if let tempo = observations.tempo {
                tempoCard(tempo)
            }
            if let againstOwn, againstOwn.sentence != nil || againstOwn.place != nil {
                ownCard(againstOwn)
            }
            measured
            if let seen = seenLine {
                Text(seen)
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("review.findings.seen")
            }

            Label {
                Text("The app's own advice for what was measured.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(symbol: .writtenByApp)
            }
            .font(.footnote)
            .foregroundStyle(Design.Palette.secondText)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review.findings.advice")
        }
        .task(id: swing?.id) { againstOwn = makeAgainstOwn() }
    }

    // MARK: Against your own

    /// This swing's tempo set against the golfer's own swings, read from the library
    private func makeAgainstOwn() -> TempoAgainstOwn? {
        guard let swing, let tempo = observations.tempo else { return nil }
        let this = TempoAgainstOwn.Sample(
            id: swing.id, recordedAt: swing.recordedAt, ratio: tempo.ratio, backswing: tempo.backswing, downswing: tempo.downswing
        )
        let since = swing.recordedAt.addingTimeInterval(-TempoAgainstOwn.window)
        let end = swing.recordedAt.addingTimeInterval(24 * 60 * 60)
        let descriptor = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.recordedAt >= since && $0.recordedAt <= end })
        let others = ((try? modelContext.fetch(descriptor)) ?? []).compactMap(TempoAgainstOwn.Sample.init)
        return TempoAgainstOwn.make(this: this, others: others)
    }

    /// The frame rate and how much of the way down the club head was seen, in one line
    private var seenLine: String? {
        var parts: [String] = []
        if let rate = swing?.frameRate, rate > 0 { parts.append("Filmed at \(Self.nominalRate(rate)) fps") }
        if let seen = observations.downswingSeen {
            parts.append("club head seen on \(Int((seen * 100).rounded()))% of the way down")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A clip's measured rate as the camera's setting: 237 is 240 (the average frame time runs a
    /// little long); a rate far from every setting is given as measured
    static func nominalRate(_ rate: Double) -> Int {
        let settings: [Double] = [24, 25, 30, 60, 120, 240]
        if let near = settings.min(by: { abs($0 - rate) < abs($1 - rate) }), abs(near - rate) <= near * 0.05 { return Int(near) }
        return Int(rate.rounded())
    }

    /// The sentence against the golfer's usual, and today's swings with this one marked
    private func ownCard(_ own: TempoAgainstOwn) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sentence = own.sentence {
                Text(sentence)
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let cue = own.cue {
                Text(cue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Design.Palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.findings.ownCue")
            }
            if own.today.count >= 2 {
                // Each of today's swings by its tempo; this one in the accent
                let ratios = own.today.map(\.ratio)
                let low = (ratios.min() ?? 1) - 0.5, high = (ratios.max() ?? 4) + 0.2
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(own.today, id: \.id) { sample in
                        Capsule()
                            .fill(sample.id == own.this.id ? Design.Palette.accent : Design.Palette.secondText.opacity(0.45))
                            .frame(maxWidth: 10)
                            .frame(height: max(4, 36 * (sample.ratio - low) / max(high - low, 0.1)))
                    }
                }
                .frame(height: 36, alignment: .bottom)
                .accessibilityHidden(true)
                if let place = own.place {
                    Text(place + " · bars are each swing's tempo")
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.secondText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .designCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("review.findings.own")
    }

    // MARK: Tempo

    private func tempoCard(_ tempo: SwingObservations.Tempo) -> some View {
        let bars = ReviewLayout.tempoBars(back: tempo.backswing, down: tempo.downswing)
        let number = VStack(alignment: .leading, spacing: 0) {
            Text(tempo.written)
                .font(.largeTitle.bold())
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
            Text("Tempo")
                .font(.footnote)
                .foregroundStyle(Design.Palette.secondText)
                // On its own line at the largest sizes it wraps; forced onto one it made the
                // whole panel wider than the screen
                .fixedSize(horizontal: !stacked, vertical: true)
        }
        .fixedSize(horizontal: !stacked, vertical: true)
        return VStack(alignment: .leading, spacing: 8) {
            if stacked {
                number
                stackedBar("Back", share: bars.back, seconds: tempo.backswing, color: Design.Palette.pathBack)
                stackedBar("Down", share: bars.down, seconds: tempo.downswing, color: Design.Palette.pathDown)
            } else {
                HStack(alignment: .center, spacing: 18) {
                    number
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                        bar("Back", share: bars.back, seconds: tempo.backswing, color: Design.Palette.pathBack)
                        bar("Down", share: bars.down, seconds: tempo.downswing, color: Design.Palette.pathDown)
                    }
                }
            }
            // The verdict on a line of its own, in the colour of what it means (24 Nov 2026: the
            // owner asked for this part to read more easily)
            Text(tempo.verdict)
                .font(.headline)
                .foregroundStyle(tempo.band == .usual ? Design.Palette.accent : Design.Palette.impact)
                .padding(.top, 4)
            Text("A small study of tour professionals measured about 3:1.")
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(
            format: "Tempo about %@, %@. Backswing %.2f seconds, downswing %.2f seconds. A small study of tour professionals measured about 3 to 1.",
            SwingObservations.Tempo.spoken(tempo.ratio), tempo.verdict.lowercased(), tempo.backswing, tempo.downswing
        ))
        // Is it a problem, under the verdict (the measurement cards, 6 Dec 2026)
        .measurementCard(MeasurementCards.tempo(observations))
        .designCard()
    }

    private func bar(_ label: String, share: CGFloat, seconds: TimeInterval, color: Color) -> some View {
        GridRow {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
            GeometryReader { geo in
                Capsule()
                    .fill(color)
                    .frame(width: max(10, geo.size.width * share), height: 10)
            }
            .frame(height: 10)
            Text(String(format: "%.2f s", seconds))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
                .gridColumnAlignment(.trailing)
        }
    }

    /// A bar under its name and time, for the accessibility text sizes
    private func stackedBar(_ label: String, share: CGFloat, seconds: TimeInterval, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .foregroundStyle(Design.Palette.secondText)
                Spacer(minLength: 8)
                Text(String(format: "%.2f s", seconds))
                    .monospacedDigit()
                    .foregroundStyle(Design.Palette.text)
            }
            .font(.footnote)
            GeometryReader { geo in
                Capsule()
                    .fill(color)
                    .frame(width: max(10, geo.size.width * share), height: 10)
            }
            .frame(height: 10)
        }
    }

    // MARK: Measured

    /// The measurements other than tempo, each in the app's own sentence, and why any is missing:
    /// or, for a club head that went to the picture's edge and came back, that its path has a gap.
    /// Each with its measurement card where it has one (6 Dec 2026).
    @ViewBuilder
    private var measured: some View {
        let others = MeasurementCards.measuredLines(observations)
        // Why there is no tempo; why a check from behind is missing; and that the path has a gap
        // where the club head went to the picture's edge (not said twice: `edgeNote`)
        let notes = MeasurementCards.notes(observations)
        if !others.isEmpty || !notes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(others) { line in
                    Label {
                        Text(line.text)
                            .font(.subheadline)
                            .foregroundStyle(Design.Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .measurementCard(line.card)
                    } icon: {
                        Circle()
                            .fill(Design.Palette.accent)
                            .frame(width: 6, height: 6)
                    }
                }
                ForEach(notes) { missing in
                    // What happened, then what to do about it (its last sentence) a step quieter
                    let parts = ImportCards.parts(of: missing.text)
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(parts.main)
                                .font(.subheadline)
                                .foregroundStyle(Design.Palette.text.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                            if let tip = parts.tip {
                                Text(tip)
                                    .font(.footnote)
                                    .foregroundStyle(Design.Palette.secondText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .measurementCard(missing.card)
                    } icon: {
                        Image(symbol: .info)
                            .foregroundStyle(Design.Palette.secondText)
                    }
                }
            }
            .designCard()
        }
    }

    // MARK: Work on

    private var workCard: some View {
        let sideBySide = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return VStack(alignment: .leading, spacing: 0) {
            sideBySide {
                still
                VStack(alignment: .leading, spacing: 4) {
                    Text(written.cue)
                        .font(.headline)
                        .foregroundStyle(Design.Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(written.cause)
                        .font(.body)
                        .foregroundStyle(Design.Palette.text.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        // Nothing standing out, or a club cut off by the picture: their cards
                        // sit here; the others beside their measurements
                        .measurementCard(MeasurementCards.work(written))
                }
            }
            .padding(.bottom, written.drills.isEmpty ? 0 : 12)

            ForEach(written.drills) { drill in
                DesignHairline()
                drillRow(drill)
            }

            if TrainingRules.isTrainable(written.focus) {
                DesignHairline()
                focusRow(drill: written.drills.first)
            }
        }
        .designCard()
    }

    /// Makes this swing's one thing to work on the training focus, or says it already is
    @ViewBuilder
    private func focusRow(drill: SwingDrill?) -> some View {
        let active = activeFocuses.first
        if active?.focus == written.focus, let active {
            Label {
                Text("Your focus since \(active.setAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.secondText)
            } icon: {
                Image(symbol: .check)
                    .foregroundStyle(Design.Palette.accent)
            }
            .padding(.top, 12)
            .accessibilityIdentifier("review.focus.current")
        } else {
            Button {
                if active == nil { makeFocus(drill: drill) } else { confirmReplace = true }
            } label: {
                if settingFocus {
                    ProgressView()
                } else {
                    Text(active == nil ? "Make This My Focus" : "Make This My Focus Instead")
                }
            }
            .buttonStyle(DesignCapsuleButtonStyle(compact: true))
            .disabled(settingFocus)
            .padding(.top, 12)
            .accessibilityIdentifier("review.focus.make")
            .confirmationDialog(
                "Replace your focus?",
                isPresented: $confirmReplace,
                titleVisibility: .visible
            ) {
                Button("Work on \(TrainingRules.title(written.focus).lowercased()) instead") { makeFocus(drill: drill) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You're working on \(active.flatMap(\.focus).map(TrainingRules.title)?.lowercased() ?? "something else"). Its sessions stay in your history.")
            }
        }
    }

    private func makeFocus(drill: SwingDrill?) {
        settingFocus = true
        let focus = written.focus
        Task {
            await TrainingFocusStore.set(focus, drill: drill, in: modelContext)
            settingFocus = false
        }
    }

    /// The frame that goes with the thing to work on: the top for tempo, part of the way down
    /// for the club's track
    @ViewBuilder
    private var still: some View {
        let tempoFocus = [.tempoQuick, .tempoSlow, .keep, .clubLeftPicture].contains(written.focus)
        if let image = tempoFocus ? stills.top : stills.comingDown {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .accessibilityHidden(true)
                .frame(width: 78, height: 104)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    DesignTag(text: tempoFocus ? "Top" : "Coming down", tint: tempoFocus ? Design.Palette.top : Design.Palette.impact)
                        .padding(6)
                }
                .accessibilityHidden(true)
        }
    }

    private func drillRow(_ drill: SwingDrill) -> some View {
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Design.Space.gap))
        return row {
            VStack(alignment: .leading, spacing: 2) {
                Text(drill.title)
                    .font(.body)
                    .foregroundStyle(Design.Palette.text)
                // A tempo drill's first line: the rhythm it trains is untested as a target
                if let note = MeasurementCards.drillNote(drill) {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(drill.instructions)
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if drill == .tempoTrainer {
                Button("Open", action: onOpenTempoTrainer)
                    .buttonStyle(DesignCapsuleButtonStyle(compact: true))
                    .accessibilityLabel("Open the Tempo trainer")
                    .accessibilityIdentifier("review.openTempo")
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Measurement cards

/// One measurement card under what it is about (Docs/Research/GolfKnowledge_2026-12/
/// 15_MEASUREMENT_CARDS.md, the owner's wording of 6 Dec 2026): "Is it a problem?" answered and,
/// where something wasn't measured, how to film it, both shown; what it doesn't tell you and the
/// evidence behind "More about this". The words are FlushedGolfCore's `MeasurementCards`.
struct MeasurementCardView: View {
    let card: MeasurementCard
    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = card.problem {
                part("Is it a problem?", problem)
                    .accessibilityIdentifier("review.card.\(card.key.rawValue)")
            }
            if let film = card.film {
                part("How to film", film)
                    .accessibilityIdentifier("review.card.\(card.key.rawValue).film")
            }
            if card.hasMore {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { more.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(more ? "Less" : "More about this")
                        Image(symbol: .down)
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(more ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Design.Palette.accent)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(more ? "Less about this" : "More about this")
                .accessibilityIdentifier("review.card.\(card.key.rawValue).more")
                if more {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(card.limits, id: \.self) { line in
                            Text(line)
                        }
                        if let evidence = card.evidence {
                            Text(evidence)
                                .italic()
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("review.card.\(card.key.rawValue).limits")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private func part(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Design.Palette.secondText)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Design.Palette.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// This view with its measurement card under it, when it has one
    func measurementCard(_ card: MeasurementCard?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            self
            if let card {
                MeasurementCardView(card: card)
            }
        }
    }
}

// MARK: - TempoAgainstOwn


/// This swing's tempo against the golfer's own: what makes the card about this swing (the owner,
/// 25 Nov 2026: "the analysis card appears to provide similar information across multiple
/// videos"). The tempo and its two times are measured on every swing found, and they differ
/// from swing to swing; the checks from behind are now made only where the club head was seen.
struct TempoAgainstOwn: Equatable {
    /// One swing's tempo: the ratio and its backswing and downswing times
    struct Sample: Equatable {
        let id: UUID
        let recordedAt: Date
        let ratio: Double
        let backswing: TimeInterval
        let downswing: TimeInterval
    }

    /// The golfer's usual: the middle of their swings over the last `window`
    struct Usual: Equatable {
        let ratio: Double
        let backswing: TimeInterval
        let downswing: TimeInterval
        let count: Int
    }

    let this: Sample
    /// Fewer than `minimumForUsual` earlier swings: nil
    let usual: Usual?
    /// The swings of this swing's day, this one among them, in the order they were made
    let today: [Sample]

    /// How far back "usual" looks
    static let window: TimeInterval = 30 * 24 * 60 * 60
    /// Fewer swings than this say nothing of a usual
    static let minimumForUsual = 5
    /// Times closer than this are "the same": the swing is timed to about a frame or two
    static let sameWithin: TimeInterval = 0.03

    static func make(this: Sample, others: [Sample], calendar: Calendar = .current) -> TempoAgainstOwn {
        let earlier = others.filter {
            $0.id != this.id && $0.recordedAt <= this.recordedAt && this.recordedAt.timeIntervalSince($0.recordedAt) <= window
        }
        let usual: Usual? = earlier.count >= minimumForUsual ? Usual(
            ratio: median(earlier.map(\.ratio)),
            backswing: median(earlier.map(\.backswing)),
            downswing: median(earlier.map(\.downswing)),
            count: earlier.count
        ) : nil
        let today = (others.filter { $0.id != this.id && calendar.isDate($0.recordedAt, inSameDayAs: this.recordedAt) } + [this])
            .sorted { $0.recordedAt < $1.recordedAt }
        return TempoAgainstOwn(this: this, usual: usual, today: today)
    }

    /// "Against your usual 2½:1 (24 swings, last 30 days): 0.06 s quicker back, the same coming down."
    var sentence: String? {
        guard let usual else { return nil }
        func change(_ now: TimeInterval, _ then: TimeInterval, _ part: String) -> String {
            let difference = now - then
            if abs(difference) < Self.sameWithin { return "the same \(part)" }
            return String(format: "%.2f s %@ %@", abs(difference), difference < 0 ? "quicker" : "slower", part)
        }
        return "Against your usual \(SwingText.tempo(usual.ratio)) (\(usual.count) swings, last 30 days): "
            + change(this.backswing, usual.backswing, "back") + ", "
            + change(this.downswing, usual.downswing, "coming down") + "."
    }

    /// This swing's tempo is off the golfer's own by this much or more: half a point, the
    /// figure's own step
    static let offOwn = 0.5

    /// A tip when this swing's tempo is well off the golfer's own; nil when it is near it or there
    /// is no usual yet. The verdict above keeps to the measured rules, as on the Swings list.
    var cue: String? {
        guard let usual, abs(this.ratio - usual.ratio) >= Self.offOwn else { return nil }
        return this.ratio < usual.ratio
            ? "A quicker backswing than your usual: smooth back, then let it go."
            : "A slower backswing than your usual: keep it moving to the top."
    }

    /// "Swing 12 of 61 today"
    var place: String? {
        guard today.count >= 2, let index = today.firstIndex(where: { $0.id == this.id }) else { return nil }
        return "Swing \(index + 1) of \(today.count) today"
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

extension TempoAgainstOwn.Sample {
    /// A saved swing's tempo, from its stored measurements; nil when it has none
    init?(_ swing: RecordedSwing) {
        guard let metrics = swing.decodedMetrics, metrics.tempoRatio.isFinite, metrics.tempoRatio > 0,
              metrics.backswingDuration > 0, metrics.downswingDuration > 0 else { return nil }
        self.init(
            id: swing.id, recordedAt: swing.recordedAt, ratio: Double(metrics.tempoRatio),
            backswing: metrics.backswingDuration, downswing: metrics.downswingDuration
        )
    }
}
