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
    /// What the swing showed, in one sentence: the measurement behind the thing to work on. What
    /// tour professionals measured is said once, in the tempo card (25 Dec 2026: it was in bold on
    /// every row of Swings).
    /// `offOwn`: the line under it is the tip against the golfer's own usual tempo.
    nonisolated static func finding(_ observations: SwingObservations, focus: CoachingNote.Focus, offOwn: Bool = false) -> String {
        if offOwn, focus == .keep, let tempo = observations.tempo { return offOwnFinding(tempo.ratio) }
        let facts = SwingCoaching.facts(observations)
        let tempoLine = observations.tempo.map { "Tempo about \($0.written): \($0.verdict.lowercased())." }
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

    /// "Tempo about 2½:1.": without "in the usual range", which means the app's range, over a tip that
    /// says "than your usual"
    nonisolated static func offOwnFinding(_ ratio: Double) -> String { "Tempo about \(SwingObservations.Tempo.written(ratio))." }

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
                        // Three for the longest tip at the largest size here, which comes under a
                        // finding of one line: five in all, the room the sheet leaves
                        .lineLimit(3)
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
    /// This swing's tempo against the golfer's own swings; nil with no tempo, or before it is read
    var againstOwn: TempoAgainstOwn?
    /// Takes the golfer's answer when the camera view wasn't recognised; nil while the swing is
    /// being analysed, when the two answers can't be tapped
    var onChooseView: ((DetectedCameraView) -> Void)?
    let onOpenTempoTrainer: () -> Void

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
    private var written: CoachingNote { SwingCoaching.written(for: observations, ownCue: againstOwn?.cue) }

    /// Whether the thing to work on is the tip against the golfer's own usual
    private var worksOnOwn: Bool { written.focus == .keep && againstOwn?.cue != nil }

    // The layout (the owner, 7 Dec 2026: "very busy, cramped together"): sections 24 apart, cards 12
    // apart, a label 4 above its text; four text levels (a card's title, its main sentence in full
    // white, what supports it in grey, fine print only in the footer); the reasoning behind a tap
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                    .padding(.top, Design.Space.tight)
                    .accessibilityIdentifier("review.findings.call")
            }

            // The verdict first, then the measurements it came from (the owner, 24 Nov 2026)
            // No heading over it: with the sheet's title and the cue that made three headings in a
            // row (the critique of 7 Dec 2026); the word is a label over the cue, in the card
            VStack(alignment: .leading, spacing: Design.Space.gap) {
                workCard
                drillsCard
            }
            .padding(.top, Design.Space.margin)

            FindingsSection("Measured") {
                if let tempo = observations.tempo {
                    tempoCard(tempo)
                }
                if let againstOwn, againstOwn.sentence != nil || againstOwn.barsCaption != nil {
                    ownCard(againstOwn)
                }
                measured
            }
            .padding(.top, Design.Space.page)

            footer
                .padding(.top, Design.Space.page)
        }
    }

    /// The sheet's foot, plain like a footer in Settings: how it was filmed, whose advice it is,
    /// and in the owner's builds that a golf coach hasn't reviewed it yet. No badge beside "the
    /// app's own advice": a seal reads as checked, right above the line saying it isn't.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let seen = seenLine {
                    Text(seen)
                        .accessibilityIdentifier("review.findings.seen")
                }
                Text("The app's own advice for what was measured.")
                    .accessibilityIdentifier("review.findings.advice")
            }
            .font(.footnote)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            // The owner's builds: this sheet shows advice a golf coach hasn't reviewed yet (its own
            // inset and colour)
            CoachPreviewNote(
                shows: MeasurementCards.sheetAwaitsReview(observations, for: CoachPreview.audience)
                    || againstOwn?.faceOnNoteAwaitsReview(for: CoachPreview.audience) == true
            )
        }
    }

    // MARK: Against your own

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
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            if let sentence = own.sentence {
                Text(sentence)
                    .font(.body)
                    .foregroundStyle(Design.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = own.faceOnNote(for: CoachPreview.audience) {
                Text(note)
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.findings.ownView")
            }
            // Said once: at the top when it is the thing to work on
            if !worksOnOwn, let cue = own.cue {
                Text(cue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Design.Palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.findings.ownCue")
            }
            if own.today.count >= 2 {
                // Each of today's swings by its tempo; this one in the accent; its caption a
                // label's distance below
                let ratios = own.today.map(\.ratio)
                let low = (ratios.min() ?? 1) - 0.5, high = (ratios.max() ?? 4) + 0.2
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(own.today, id: \.id) { sample in
                            Capsule()
                                .fill(sample.id == own.this.id ? Design.Palette.accent : Design.Palette.secondText.opacity(0.45))
                                .frame(maxWidth: 10)
                                .frame(height: max(4, 36 * (sample.ratio - low) / max(high - low, 0.1)))
                        }
                    }
                    .frame(height: 36, alignment: .bottom)
                    .accessibilityHidden(true)
                    if let caption = own.barsCaption {
                        Text(caption)
                            .font(.footnote)
                            .foregroundStyle(Design.Palette.secondText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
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
        return VStack(alignment: .leading, spacing: 14) {
            if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    number
                    stackedBar("Back", share: bars.back, seconds: tempo.backswing, color: Design.Palette.pathBack)
                    stackedBar("Down", share: bars.down, seconds: tempo.downswing, color: Design.Palette.pathDown)
                }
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
            // owner asked for this part to read more easily), with what it is measured against
            VStack(alignment: .leading, spacing: 4) {
                Text(tempo.verdict)
                    .font(.headline)
                    .foregroundStyle(tempo.band == .usual ? Design.Palette.accent : Design.Palette.impact)
                Text("A small study of tour professionals measured about 3:1.")
                    .font(.subheadline)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(
            format: "Tempo about %@, %@. Backswing %.2f seconds, downswing %.2f seconds. A small study of tour professionals measured about 3 to 1.",
            SwingObservations.Tempo.spoken(tempo.ratio), tempo.verdict.lowercased(), tempo.backswing, tempo.downswing
        ))
        // Is it a problem, under the verdict (the measurement cards, 6 Dec 2026)
        .measurementCard(MeasurementCards.tempo(observations, for: CoachPreview.audience), divided: true)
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
        let others = MeasurementCards.measuredLines(observations, for: CoachPreview.audience)
        // Why there is no tempo; why a check from behind is missing; and that the path has a gap
        // where the club head went to the picture's edge (not said twice: `edgeNote`)
        let notes = MeasurementCards.notes(observations, for: CoachPreview.audience)
        if !others.isEmpty || !notes.isEmpty {
            // One item to a row, a hairline between: what was measured, then why anything wasn't
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(others.enumerated()), id: \.element.id) { index, line in
                    if index > 0 { itemDivider }
                    let text = Text(line.text)
                        .font(.body)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .measurementCard(line.card)
                    // At the accessibility sizes a label's icon column grows with the text and
                    // squeezes the words into half the card (7 Dec 2026): the words alone there
                    if stacked {
                        text
                    } else {
                        Label {
                            text
                        } icon: {
                            Circle()
                                .fill(Design.Palette.accent)
                                .frame(width: 6, height: 6)
                        }
                    }
                }
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, missing in
                    if index > 0 || !others.isEmpty { itemDivider }
                    // What happened, then what to do about it (its last sentence) a step quieter
                    let parts = ImportCards.parts(of: missing.text)
                    let words = VStack(alignment: .leading, spacing: 4) {
                        Text(parts.main)
                            .font(.body)
                            .foregroundStyle(Design.Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let tip = parts.tip {
                            Text(tip)
                                .font(.subheadline)
                                .foregroundStyle(Design.Palette.secondText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if missing.asksCameraView {
                            viewAnswers
                        }
                    }
                    .measurementCard(missing.card)
                    if stacked {
                        words
                    } else {
                        Label {
                            words
                        } icon: {
                            Image(symbol: .info)
                                .foregroundStyle(Design.Palette.secondText)
                        }
                    }
                }
            }
            .designCard()
        }
    }

    /// The two answers to "which camera view was it?", under the line that asks. The swing is
    /// analysed again with the answer (7 Dec 2026: the line used to send the golfer to Swings).
    private var viewAnswers: some View {
        let answers = Group {
            Button("From Behind") { onChooseView?(.downTheLine) }
                .accessibilityIdentifier("review.view.fromBehind")
            Button("Face On") { onChooseView?(.faceOn) }
                .accessibilityIdentifier("review.view.faceOn")
        }
        return Group {
            if onChooseView == nil {
                // Being analysed, with the answer or from Analyse Again: say so where they tapped
                HStack(spacing: Design.Space.tight) {
                    ProgressView()
                    Text("Analysing this swing again…")
                        .font(.subheadline)
                        .foregroundStyle(Design.Palette.secondText)
                }
                .frame(minHeight: 34)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("review.view.analysing")
            } else {
                // Side by side; one under the other where the text is too large for that
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Design.Space.tight) { answers }
                    VStack(alignment: .leading, spacing: Design.Space.tight) { answers }
                }
                .buttonStyle(DesignCapsuleButtonStyle(kind: .onSurface, compact: true))
            }
        }
        .padding(.top, 6)
    }

    /// Between two items of a card
    private var itemDivider: some View {
        DesignHairline()
            .padding(.vertical, Design.Space.gap)
    }

    // MARK: Work on

    /// The one thing to work on: the frame it is about beside the cue, why under them across the
    /// card's width (beside the frame, five lines of figures ran in a narrow column), and the
    /// button that makes it the focus
    private var workCard: some View {
        let sideBySide = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return VStack(alignment: .leading, spacing: Design.Space.gap) {
            // The label and the cue centred against the frame: at its top, a one-line cue left
            // the rest of the frame's height empty beside it
            sideBySide {
                still
                VStack(alignment: .leading, spacing: 4) {
                    Text(written.focus == .keep && !worksOnOwn ? "Verdict" : written.focus == .clubLeftPicture ? "Filming" : "Work On")
                        .font(Design.TextStyle.label.weight(.semibold))
                        .foregroundStyle(Design.Palette.secondText)
                        .accessibilityIdentifier("review.findings.kind")
                    Text(written.cue)
                        .font(.headline)
                        .foregroundStyle(Design.Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(written.cause)
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
                // Nothing standing out, or a club cut off by the picture: their cards sit here;
                // the others beside their measurements
                .measurementCard(MeasurementCards.work(written, for: CoachPreview.audience))

            if TrainingRules.isTrainable(written.focus) {
                focusRow(drill: written.drills.first)
                    .padding(.top, 4)
            }
        }
        .designCard()
    }

    /// The drills for it, a card of their own: each a row, and the note on the tempo drills once
    /// at the foot rather than under each (it was shown twice)
    @ViewBuilder
    private var drillsCard: some View {
        let drills = written.drills
        if !drills.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Drills")
                    .font(.headline)
                    .foregroundStyle(Design.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                ForEach(drills) { drill in
                    itemDivider
                    drillRow(drill)
                }
                // A tempo drill's note: the rhythm it trains is untested as a target
                if let note = drills.lazy.compactMap({ MeasurementCards.drillNote($0, for: CoachPreview.audience) }).first {
                    itemDivider
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("review.drills.note")
                }
            }
            .designCard()
        }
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
            .accessibilityIdentifier("review.focus.current")
        } else {
            Button {
                if active == nil { makeFocus(drill: drill) } else { confirmReplace = true }
            } label: {
                // The card's one action, across its width
                Group {
                    if settingFocus {
                        ProgressView()
                    } else {
                        Text(active == nil ? "Make This My Focus" : "Make This My Focus Instead")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(DesignCapsuleButtonStyle())
            .disabled(settingFocus)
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
                        // The frame doesn't grow with the text, so its tag doesn't either: at the
                        // largest size "Top" was cut to "T…" (seen 7 Dec 2026)
                        .dynamicTypeSize(...DynamicTypeSize.large)
                }
                .accessibilityHidden(true)
        }
    }

    private func drillRow(_ drill: SwingDrill) -> some View {
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Design.Space.gap))
        return row {
            VStack(alignment: .leading, spacing: 4) {
                Text(drill.title)
                    .font(.body)
                    .foregroundStyle(Design.Palette.text)
                Text(drill.instructions)
                    .font(.subheadline)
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
        .accessibilityElement(children: .contain)
    }
}

// MARK: - FindingsSection

/// A section of the findings: its heading 8 above its cards, the cards 12 apart
private struct FindingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.tight) {
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Design.Space.gap) {
                content
            }
        }
    }
}

// MARK: - Coach preview

/// Which of the coach's text this build shows (Docs/COACH_PLAN_2026-12-07.md, stage 0; decision
/// C2, the owner, 7 Dec 2026). The owner's builds are compiled with COACH_PREVIEW: Debug, set in
/// the project, and the phone's Release build, set on its command line
/// (`Scripts/sign_and_install_device.sh` refuses an app without it). An App Store archive has
/// neither: it shows only what a golf coach has reviewed, and the preview line is not in its
/// binary (`Scripts/check_coach_preview.sh store`).
enum CoachPreview {
    #if COACH_PREVIEW
    static let audience = CoachAudience.owner
    /// P1 of the plan's wording: under advice a golf coach hasn't reviewed yet
    static let footnote: String? = "Preview: this advice hasn't been reviewed by a golf coach yet."
    #else
    static let audience = CoachAudience.everyone
    static let footnote: String? = nil
    #endif

    /// Whether the build offers the screens made only of the coach's sentences: the session
    /// readout and "Where the Advice Comes From". None of those sentences has been reviewed by a
    /// golf coach yet, so an App Store build would open a readout with nothing in it (seen 9 Dec
    /// 2026, before 1.0.8). Make this true for everyone when the review is in (coach plan stage 5).
    static var offersCoachScreens: Bool { audience == .owner }
}

/// The preview line, in the owner's builds, at the foot of a screen that shows advice a golf
/// coach hasn't reviewed yet
struct CoachPreviewNote: View {
    let shows: Bool

    var body: some View {
        if shows, let footnote = CoachPreview.footnote {
            Text(footnote)
                .font(.footnote)
                .foregroundStyle(Design.Palette.top)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("coach.preview")
        }
    }
}

// MARK: - Measurement cards

/// One measurement card under what it is about (Docs/Research/GolfKnowledge_2026-12/
/// 15_MEASUREMENT_CARDS.md, the owner's wording of 6 Dec 2026). The words are FlushedGolfCore's
/// `MeasurementCards`.
///
/// The answer shows and the reasoning folds (the owner, 7 Dec 2026: the screens were "very busy"):
/// "Is it a problem?" and, where something wasn't measured, "How to film" each keep their first
/// sentence on show, the answer and the thing to do. One tap on the whole fold, a button at
/// least 44 points tall, opens the rest of each, then what the measurement doesn't tell you and
/// its evidence. Where there is nothing more, nothing folds.
struct MeasurementCardView: View {
    let card: MeasurementCard
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A part of the card: its heading, its first sentence, and the sentences after it
    private struct Part: Identifiable {
        let title: String
        let lead: String
        let rest: String?
        var id: String { title }
    }

    private var parts: [Part] {
        var parts: [Part] = []
        if let problem = card.problem {
            let split = Self.lead(of: problem)
            parts.append(Part(title: "Is it a problem?", lead: split.lead, rest: split.rest))
        }
        if let film = card.film {
            let split = Self.lead(of: film)
            parts.append(Part(title: "How to film", lead: split.lead, rest: split.rest))
        }
        return parts
    }

    private var folds: Bool { card.hasMore || parts.contains { $0.rest != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if folds {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { open.toggle() }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        shown
                        Image(symbol: .down)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Design.Palette.secondText)
                            .rotationEffect(.degrees(open ? 180 : 0))
                            .padding(.top, 3)
                            .accessibilityHidden(true)
                    }
                    // A one-line fold centred in its 44 points; a taller one is its own height
                    .frame(minHeight: Design.Space.target, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Expanded" : "Collapsed")
                .accessibilityHint(open ? "Hides the reasons" : "Shows the reasons")
                .accessibilityIdentifier("review.card.\(card.key.rawValue).more")
                if open, card.hasMore {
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
            } else {
                shown
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("review.card.\(card.key.rawValue)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Each part's heading over its first sentence, or over the whole of it when open
    private var shown: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 4) {
                    Text(part.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Design.Palette.text)
                    Text(open ? [part.lead, part.rest].compactMap(\.self).joined(separator: " ") : part.lead)
                        .font(.subheadline)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // A card with nothing but its limits: what to open
            if parts.isEmpty {
                Text("More about this")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Design.Palette.text)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The first sentence of a card's text and what follows it: "Not on that ground alone." and the
    /// reasons. A sentence ends at a full stop followed by a space, so "2.2:1" stays whole.
    static func lead(of text: String) -> (lead: String, rest: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let end = trimmed.range(of: ". ") else { return (trimmed, nil) }
        let rest = trimmed[end.upperBound...].trimmingCharacters(in: .whitespaces)
        return (String(trimmed[..<end.lowerBound]) + ".", rest.isEmpty ? nil : rest)
    }
}

extension View {
    /// This view with its measurement card under it, when it has one: across a hairline where the
    /// view above is a measurement drawn rather than written (the tempo's bars)
    func measurementCard(_ card: MeasurementCard?, divided: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            self
            if let card {
                if divided {
                    DesignHairline()
                        .padding(.vertical, Design.Space.gap)
                }
                MeasurementCardView(card: card)
                    .padding(.top, divided ? 0 : 10)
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
    /// One swing's tempo: the ratio and its backswing and downswing times, and the camera's view
    struct Sample: Equatable {
        let id: UUID
        let recordedAt: Date
        let ratio: Double
        let backswing: TimeInterval
        let downswing: TimeInterval
        let view: DetectedCameraView
        /// A wedge's tempo runs lower (`SwingObservations.Tempo` has a band of its own for it)
        var isWedge = false
    }

    /// The golfer's usual: the middle of their swings over the last `window`, filmed the same way,
    /// wedges against wedges and the other clubs against the other clubs
    struct Usual: Equatable {
        let ratio: Double
        let backswing: TimeInterval
        let downswing: TimeInterval
        let count: Int
        /// Whether swings filmed the same way were left out for their club
        var leavesOutClubs = false
    }

    let this: Sample
    /// Fewer than `minimumForUsual` earlier swings filmed the same way: nil
    let usual: Usual?
    /// The swings of this swing's day filmed the same way, this one among them, in the order they
    /// were made
    let today: [Sample]
    /// Whether swings were filmed another way on this swing's day: they are left out of `today`
    let todayHasOtherViews: Bool

    /// How far back "usual" looks
    static let window: TimeInterval = 30 * 24 * 60 * 60
    /// Fewer swings than this say nothing of a usual
    static let minimumForUsual = 5
    /// Times closer than this are "the same": the swing is timed to about a frame or two
    static let sameWithin: TimeInterval = 0.03

    /// Only swings filmed the same way count: face on, the same swing reads a higher tempo than
    /// from behind (decision C4, 7 Dec 2026; `TempoByView`)
    static func make(this: Sample, others: [Sample], calendar: Calendar = .current) -> TempoAgainstOwn {
        let ofTheDay = others.filter { $0.id != this.id && calendar.isDate($0.recordedAt, inSameDayAs: this.recordedAt) }
        let others = others.filter { $0.view == this.view }
        let earlierOfAllClubs = others.filter {
            $0.id != this.id && $0.recordedAt <= this.recordedAt && this.recordedAt.timeIntervalSince($0.recordedAt) <= window
        }
        // Until 25 Dec 2026 the clubs were mixed: an ordinary wedge was told its backswing was quick
        let earlier = earlierOfAllClubs.filter { $0.isWedge == this.isWedge }
        let usual: Usual? = earlier.count >= minimumForUsual ? Usual(
            ratio: median(earlier.map(\.ratio)),
            backswing: median(earlier.map(\.backswing)),
            downswing: median(earlier.map(\.downswing)),
            count: earlier.count,
            leavesOutClubs: earlier.count < earlierOfAllClubs.count
        ) : nil
        let today = (others.filter { $0.id != this.id && calendar.isDate($0.recordedAt, inSameDayAs: this.recordedAt) } + [this])
            .sorted { $0.recordedAt < $1.recordedAt }
        return TempoAgainstOwn(this: this, usual: usual, today: today, todayHasOtherViews: ofTheDay.contains { $0.view != this.view })
    }

    /// "Against your usual 2½:1 (24 swings filmed from behind, last 30 days): 0.06 s quicker back,
    /// the same coming down." (V3 of the coach plan: 1.0.7's measured line, with the view)
    var sentence: String? {
        guard let usual else { return nil }
        func change(_ now: TimeInterval, _ then: TimeInterval, _ part: String) -> String {
            let difference = now - then
            if abs(difference) < Self.sameWithin { return "the same \(part)" }
            return String(format: "%.2f s %@ %@", abs(difference), difference < 0 ? "quicker" : "slower", part)
        }
        let clubs = !usual.leavesOutClubs ? "" : this.isWedge ? ", wedges only" : ", without wedges"
        return "Against your usual \(SwingText.tempo(usual.ratio)) (\(TempoByView.swings(usual.count, this.view))\(clubs), last 30 days): "
            + change(this.backswing, usual.backswing, "back") + ", "
            + change(this.downswing, usual.downswing, "coming down") + "."
    }

    /// This swing's tempo is off the golfer's own by this much or more: half a point, the
    /// figure's own step
    static let offOwn = 0.5

    /// Whether a tempo is off the usual. With room for rounding: the review has the ratio in double
    /// precision and a saved swing in single, and at exactly half a point they disagreed.
    static func isOffOwn(_ ratio: Double, usual: Double) -> Bool { abs(ratio - usual) >= offOwn - 0.0001 }

    /// A tip when this swing's tempo is well off the golfer's own; nil when it is near it or there
    /// is no usual yet. The verdict above keeps to the measured rules, as on the Swings list.
    ///
    /// It names the part that moved the ratio more, and only one that `sentence` calls quicker or
    /// slower: nil where both are "the same". Until 25 Dec 2026 it always named the backswing.
    var cue: String? {
        guard let usual, Self.isOffOwn(this.ratio, usual: usual.ratio) else { return nil }
        let isLower = this.ratio < usual.ratio
        // How far each part moved the ratio the way it went; 0 where it is "the same" or went the
        // other way. A lower ratio is a quicker backswing or a slower downswing.
        func moved(_ now: TimeInterval, _ then: TimeInterval, quicker: Bool) -> Double {
            let difference = quicker ? then - now : now - then
            guard difference >= Self.sameWithin, now > 0, then > 0 else { return 0 }
            return abs(log(now / then))
        }
        let back = moved(this.backswing, usual.backswing, quicker: isLower)
        let down = moved(this.downswing, usual.downswing, quicker: !isLower)
        guard max(back, down) > 0 else { return nil }
        if isLower {
            return (back >= down ? "A quicker backswing" : "A slower downswing") + " than your usual: smooth back, then let it go."
        }
        return back >= down
            ? "A slower backswing than your usual: keep it moving to the top."
            : "A quicker downswing than your usual: keep the backswing moving to the top."
    }

    /// V1, for a swing filmed face on that has a usual: why it is compared only with face-on
    /// swings. Coach text, so only where the build's audience may read it.
    func faceOnNote(for audience: CoachAudience) -> String? {
        guard usual != nil, this.view == .faceOn else { return nil }
        return TempoByView.shown(TempoByView.Words.faceOnUsual, to: audience)
    }

    /// Whether `faceOnNote` shows text a golf coach hasn't reviewed yet
    func faceOnNoteAwaitsReview(for audience: CoachAudience) -> Bool {
        faceOnNote(for: audience) != nil && !TempoByView.Words.faceOnUsual.isReviewed
    }

    /// What the bars under the card are; nil with one swing that day. Until 25 Dec 2026 it said
    /// "Swing 3 of 3 today" on a screen titled Swing 6: only swings with a tempo filmed the same way
    /// are counted here, and the day may be long past.
    var barsCaption: String? {
        guard today.count >= 2 else { return nil }
        let filmed = todayHasOtherViews ? " \(TempoByView.filmed(this.view))" : ""
        return "Each bar is the tempo of a swing\(filmed) that day. This swing is green."
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

extension TempoAgainstOwn {
    /// A swing's tempo, as its review measured it, set against the golfer's swings in the library
    @MainActor
    static func load(_ swing: RecordedSwing, tempo: SwingObservations.Tempo, in modelContext: ModelContext) -> TempoAgainstOwn {
        let this = Sample(
            id: swing.id, recordedAt: swing.recordedAt, ratio: tempo.ratio, backswing: tempo.backswing, downswing: tempo.downswing,
            view: swing.cameraView, isWedge: Sample.isWedge(swing.club)
        )
        let since = swing.recordedAt.addingTimeInterval(-window)
        let end = swing.recordedAt.addingTimeInterval(24 * 60 * 60)
        let descriptor = FetchDescriptor<RecordedSwing>(predicate: #Predicate { $0.recordedAt >= since && $0.recordedAt <= end })
        return make(this: this, others: ((try? modelContext.fetch(descriptor)) ?? []).compactMap(Sample.init))
    }
}

extension TempoAgainstOwn.Sample {
    /// A saved swing's tempo, from its stored measurements; nil when it has none
    init?(_ swing: RecordedSwing) {
        guard let metrics = swing.decodedMetrics, metrics.tempoRatio.isFinite, metrics.tempoRatio > 0,
              metrics.backswingDuration > 0, metrics.downswingDuration > 0 else { return nil }
        self.init(
            id: swing.id, recordedAt: swing.recordedAt, ratio: Double(metrics.tempoRatio),
            backswing: metrics.backswingDuration, downswing: metrics.downswingDuration, view: swing.cameraView,
            isWedge: Self.isWedge(swing.club)
        )
    }

    static func isWedge(_ club: String?) -> Bool {
        club.flatMap(SimplifiedClubCategory.init(rawValue:)) == .wedges
    }
}

// MARK: - OwnTempos

/// Every measured tempo in the library, read once for a whole list: a row whose swing has nothing
/// else to work on asks it for the tip its review gives
struct OwnTempos {
    private var samples: [TempoAgainstOwn.Sample] = []
    private var positions: [UUID: Int] = [:]

    init() {}

    init(_ library: [RecordedSwing]) {
        samples = library.compactMap(TempoAgainstOwn.Sample.init)
        positions = Dictionary(samples.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func cue(for swing: RecordedSwing) -> String? {
        positions[swing.id].flatMap { TempoAgainstOwn.make(this: samples[$0], others: samples).cue }
    }
}
