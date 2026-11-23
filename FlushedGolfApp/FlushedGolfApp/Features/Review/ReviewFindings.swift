// MARK: - ReviewFindings.swift

// FlushedGolf - What the swing showed, inside the review screen's sheet: one line at rest, then
// the tempo as bars, the other measurements, and the one thing to work on with its drills
//
// R2 of Docs/REDESIGN_PLAN_2026-11-19.md. What is measured and what is said are unchanged:
// SwingObservations, SwingCoaching and ObservationCoach (FlushedGolfCore). The owner approved
// that wording on 18 Nov 2026, so every sentence here comes from there. The one new line is the
// resting summary, which is the tempo fact cut down to its two numbers.

import AVFoundation
import FlushedGolfCore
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

    nonisolated static func state(foundSwing: Bool, isProcessing: Bool, hasReadAnalysis: Bool) -> ReviewRest {
        if foundSwing { return .findings }
        if isProcessing { return .analysing }
        return hasReadAnalysis ? .noSwing : .reading
    }
}

// MARK: - ReviewSummary

/// The resting sheet's two lines
enum ReviewSummary {
    /// What the swing showed, in one sentence: the measurement behind the thing to work on
    nonisolated static func finding(_ observations: SwingObservations, focus: CoachingNote.Focus) -> String {
        let facts = SwingCoaching.facts(observations)
        let tempoLine = observations.tempo.map { "Tempo about \($0.written): \($0.verdict.lowercased()). Tour players average about 3:1." }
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
    /// The sheet is above its resting height. The coaching is written then, not for every swing
    /// that is opened.
    let isOpen: Bool
    /// What the golfer said of the swing before seeing it ("good" or "not"); nil when not asked
    var feelCall: String?
    let onOpenTempoTrainer: () -> Void

    @State private var note: CoachingNote?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At the accessibility text sizes things go one under another instead of side by side
    private var stacked: Bool { typeSize.isAccessibilitySize }

    /// The app's own coaching: there at once, and what the on-device model's falls back to
    private var written: CoachingNote { SwingCoaching.written(for: observations) }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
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

            if let tempo = observations.tempo {
                tempoCard(tempo)
            }
            measured

            Text(written.focus == .keep ? "Keep" : written.focus == .clubLeftPicture ? "Filming" : "Work On")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Design.Palette.text)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            workCard

            Text((note ?? written).source == .onDeviceModel
                ? "The cause is written for this swing by Apple Intelligence on this iPhone, from the measurements above. The swing thought and drills are the app's own."
                : "The app's own advice for what was measured.")
                .font(.footnote)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task(id: isOpen) {
            guard isOpen, note == nil else { return }
            note = await ObservationCoach.coach(observations)
        }
    }

    // MARK: Tempo

    private func tempoCard(_ tempo: SwingObservations.Tempo) -> some View {
        let bars = ReviewLayout.tempoBars(back: tempo.backswing, down: tempo.downswing)
        let number = VStack(alignment: .leading, spacing: 0) {
            Text(tempo.written)
                .font(.largeTitle.bold())
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
            Text("Tempo · " + tempo.verdict.lowercased())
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
            Text("Tour players average about 3:1.")
                .font(.subheadline)
                .foregroundStyle(Design.Palette.secondText)
        }
        .designCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(
            format: "Tempo about %@, %@. Backswing %.2f seconds, downswing %.2f seconds. Tour players average about 3 to 1.",
            SwingObservations.Tempo.spoken(tempo.ratio), tempo.verdict.lowercased(), tempo.backswing, tempo.downswing
        ))
    }

    private func bar(_ label: String, share: CGFloat, seconds: TimeInterval, color: Color) -> some View {
        GridRow {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Design.Palette.secondText)
            GeometryReader { geo in
                Capsule()
                    .fill(color)
                    .frame(width: max(10, geo.size.width * share), height: 10)
            }
            .frame(height: 10)
            Text(String(format: "%.2f s", seconds))
                .font(.footnote)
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
    /// or, for a club head that went to the picture's edge and came back, that its path has a gap
    @ViewBuilder
    private var measured: some View {
        let others = Array(SwingCoaching.facts(observations).dropFirst(observations.tempo == nil ? 0 : 1))
        // Why there is no tempo; why a check from behind is missing; and that the path has a gap
        // where the club head went to the picture's edge (not said twice: `edgeNote`)
        let notes = [SwingCoaching.tempoNote(observations), SwingCoaching.missingNote(observations), SwingCoaching.edgeNote(observations)]
            .compactMap(\.self)
        if !others.isEmpty || !notes.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(others, id: \.self) { line in
                    Label {
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(Design.Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Circle()
                            .fill(Design.Palette.accent)
                            .frame(width: 6, height: 6)
                    }
                }
                ForEach(notes, id: \.self) { missing in
                    Text(missing)
                        .font(.footnote)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .designCard()
        }
    }

    // MARK: Work on

    private var workCard: some View {
        let shown = note ?? written
        let sideBySide = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return VStack(alignment: .leading, spacing: 0) {
            sideBySide {
                still
                VStack(alignment: .leading, spacing: 4) {
                    Text(shown.cue)
                        .font(.headline)
                        .foregroundStyle(Design.Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                    if note != nil || !isOpen {
                        Text(shown.cause)
                            .font(.subheadline)
                            .foregroundStyle(Design.Palette.secondText)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Writing the coaching…")
                                .font(.subheadline)
                                .foregroundStyle(Design.Palette.secondText)
                        }
                    }
                }
            }
            .padding(.bottom, shown.drills.isEmpty ? 0 : 12)

            ForEach(shown.drills) { drill in
                DesignHairline()
                drillRow(drill)
            }
        }
        .designCard()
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
