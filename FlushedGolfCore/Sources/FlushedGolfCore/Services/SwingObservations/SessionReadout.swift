// MARK: - SessionReadout.swift

// FlushedGolf - What one session showed, counted from its own swings
//
// Stage 2 of Docs/COACH_PLAN_2026-12-07.md (decision C7, the owner, 8 Dec 2026: "Yes"). At End
// in Film, and from a session's header on Swings, the golfer reads one sheet: the one thing that
// stood out, what wasn't checked and why, tempo as a spread, the focus's tally, one line for
// next time. Everything is counted by fixed rules from what each swing already stores
// (`RepMeasure`); nothing new is stored.
//
// The sentences are coach text: each is a `CoachSentence`, shown to App Store users only once a
// golf coach has reviewed it (`CoachReview.swift`). The counts of swings and the focus's tally
// are facts and are not gated.

import Foundation

public enum SessionReadout {
    // MARK: What goes in

    /// One swing of the session, as far as its analysis has got
    public enum Swing: Equatable, Sendable {
        /// Not analysed yet (Eco Mode analyses after the session)
        case analysing
        /// Analysed, and no swing was found in the video
        case noSwing
        case measured(RepMeasure, view: DetectedCameraView)
    }

    /// Why a swing wasn't checked from behind
    public enum Reason: String, CaseIterable, Sendable {
        case faceOn, viewUnknown, noHands, noShoulder, tooFewPoints, clubLeftPicture, noSwing
        /// `tooFewPoints` on a swing filmed below 240 frames a second. On the owner's session
        /// of 28 Nov 2026 the phone's heat brought the camera down to 60 and 120: the head was
        /// seen on nine frames in ten of the way down, and crossed where each check looks in
        /// one or two frames of the four a check needs (8 Dec 2026).
        case tooFewFrames
        /// The order that settles a tie: the reasons the golfer can do most about first
        static let order: [Reason] = [.tooFewFrames, .tooFewPoints, .clubLeftPicture, .faceOn, .viewUnknown, .noHands, .noShoulder, .noSwing]

        init(_ missing: SwingObservations.Missing) {
            switch missing {
            case .faceOn: self = .faceOn
            case .viewUnknown: self = .viewUnknown
            case .noHands: self = .noHands
            case .noShoulder: self = .noShoulder
            case .tooFewPoints: self = .tooFewPoints
            case .clubLeftPicture: self = .clubLeftPicture
            }
        }
    }

    // MARK: What comes out

    public struct Tally: Equatable, Sendable {
        public let met: Int
        public let judged: Int
    }

    public struct Result: Equatable, Sendable {
        /// Every swing of the session
        public let swings: Int
        /// Swings whose analysis has finished
        public let analysed: Int
        /// S1 or S2: the one thing that stood out, or that nothing did; nil when no swing was
        /// checked from behind
        public let stoodOut: CoachSentence?
        /// The thing S1 names; nil for S2
        public let stoodOutFocus: CoachingNote.Focus?
        /// S3: how many swings weren't checked from behind, and the commonest reason
        public let notChecked: CoachSentence?
        /// The card's "How to film" line that answers S3's reason
        public let howToFilm: CoachSentence?
        /// S4: tempo as a spread, within one camera view
        public let tempo: CoachSentence?
        /// The session's reps against the focus; nil with no focus, or fewer than `fewestCounted` judged
        public let focus: Tally?
        /// S5 or S6; nil when S6 would repeat the line on filming above it, which ends with the
        /// same advice
        public let nextTime: CoachSentence?
        /// S7; nil when every swing is analysed
        public let stillAnalysing: CoachSentence?

        /// The sentences in the order the sheet shows them, where a build for `audience` may
        /// show them
        public func sentences(for audience: CoachAudience) -> [CoachSentence] {
            [stoodOut, notChecked, howToFilm, tempo, nextTime, stillAnalysing]
                .compactMap { $0 }
                .filter { $0.isShown(to: audience) }
        }
    }

    // MARK: The rules

    /// The fewest swings a count is made from before the readout speaks of it: what stood out
    /// (the swings that check was made on) and the focus's tally (the swings it was judged on).
    /// On the owner's 70-swing session of 28 Nov 2026 two swings were checked from behind, and
    /// one of them became the headline (their decision, 8 Dec 2026).
    public static let fewestCounted = 3

    /// The session's readout. `focus` is the golfer's training focus, if one is set.
    public static func read(_ swings: [Swing], focus: CoachingNote.Focus?) -> Result {
        var measures: [(measure: RepMeasure, view: DetectedCameraView)] = []
        var analysing = 0
        var reasons: [Reason: Int] = [:]
        var unchecked = 0
        var unexplained = 0
        /// Of each reason's swings, those filmed from behind
        var reasonsBehind: [Reason: Int] = [:]
        for swing in swings {
            switch swing {
            case .analysing:
                analysing += 1
            case .noSwing:
                unchecked += 1
                reasons[.noSwing, default: 0] += 1
            case let .measured(measure, view):
                measures.append((measure, view))
                if !measure.planeChecked, measure.track == nil {
                    unchecked += 1
                    if let missing = measure.notChecked {
                        let reason: Reason = missing == .tooFewPoints && measure.filmedAt240 == false ? .tooFewFrames : Reason(missing)
                        reasons[reason, default: 0] += 1
                        if view == .downTheLine { reasonsBehind[reason, default: 0] += 1 }
                    } else {
                        unexplained += 1
                    }
                }
            }
        }

        // The one thing that stood out: each swing's own thing to work on from behind, in the
        // order its own screen chooses it (`SwingCoaching.focus`), then the one that came up
        // most. Each is counted against the swings that check was made on, and said only of
        // `fewestCounted` or more: a thing seen on fewer is neither named nor denied.
        let planeChecked = measures.count { $0.measure.planeChecked }
        let trackChecked = measures.count { $0.measure.track != nil }
        let overTheTop = measures.count { $0.measure.planeFault == .aboveShoulderLine }
        let aboveBack = measures.count { $0.measure.planeFault != .aboveShoulderLine && $0.measure.track == .above }
        let checked = measures.count { $0.measure.planeChecked || $0.measure.track != nil }
        var stoodOut: CoachSentence?
        var stoodOutFocus: CoachingNote.Focus?
        if overTheTop > 0, overTheTop >= aboveBack {
            if planeChecked >= fewestCounted {
                stoodOut = Words.overTheTop(overTheTop, of: planeChecked)
                stoodOutFocus = .overTheTop
            }
        } else if aboveBack > 0 {
            if trackChecked >= fewestCounted {
                stoodOut = Words.aboveBack(aboveBack, of: trackChecked)
                stoodOutFocus = .downAboveBack
            }
        } else if checked >= fewestCounted {
            stoodOut = Words.nothingStoodOut(checked)
        }

        // What wasn't checked: the commonest reason, a tie settled by `Reason.order`
        var notChecked: CoachSentence?
        var howToFilm: CoachSentence?
        if unchecked > 0 {
            var reason: Reason?
            var most = 0
            for candidate in Reason.order where (reasons[candidate] ?? 0) > most {
                reason = candidate
                most = reasons[candidate] ?? 0
            }
            // More swings with no reason stored than with any one reason: none is named
            if unexplained > most { reason = nil }
            notChecked = Words.notChecked(unchecked, reason: reason, shared: most == unchecked)
            howToFilm = reason.flatMap(Words.howToFilm)
            // Most of those swings were already filmed from behind: telling the golfer to film
            // from behind answers nothing. Why the club head or the body went unseen on them is
            // not measured, so nothing is said in its place (the owner's decision, 8 Dec 2026).
            if let reason, howToFilm == MeasurementCards.Words.filmBehind, 2 * (reasonsBehind[reason] ?? 0) > most {
                howToFilm = nil
            }
        }

        // Tempo as a spread: within the session's main view, the half-point step that holds
        // the most swings
        var tempo: CoachSentence?
        let timed = measures.filter { $0.measure.tempoRatio != nil }
        if let view = TempoByView.mainView(timed.map(\.view)) ?? (timed.isEmpty ? nil : .unknown) {
            let halves = timed.filter { $0.view == view }.compactMap { $0.measure.tempoRatio }.map { SwingObservations.Tempo.halves(in: $0) }.sorted()
            if halves.count >= 2 {
                let median = halves[halves.count / 2]
                var best = (low: halves[0], count: 0)
                for low in Set(halves).flatMap({ [$0 - 1, $0] }).sorted() {
                    let count = halves.count { $0 == low || $0 == low + 1 }
                    let holdsMedian = median == low || median == low + 1
                    let bestHoldsMedian = median == best.low || median == best.low + 1
                    if count > best.count || (count == best.count && holdsMedian && !bestHoldsMedian) {
                        best = (low, count)
                    }
                }
                // A step that starts below every swing says the same with a wider range: move it up
                if !halves.contains(best.low) { best.low += 1 }
                let mixed = Set(timed.map(\.view)).count > 1
                tempo = Words.tempo(best.count, of: halves.count, lowHalves: best.low, view: mixed ? view : nil)
            }
        }

        var tally: Tally?
        if let focus {
            let outcomes = measures.map { TrainingRules.judge(focus, $0.measure) }.filter { $0 != .notJudged }
            if outcomes.count >= fewestCounted { tally = Tally(met: outcomes.count { $0 == .met }, judged: outcomes.count) }
        }

        return Result(
            swings: swings.count,
            analysed: swings.count - analysing,
            stoodOut: stoodOut,
            stoodOutFocus: stoodOutFocus,
            notChecked: notChecked,
            howToFilm: howToFilm,
            tempo: tempo,
            focus: tally,
            nextTime: focus != nil && focus != .keep ? Words.nextWithFocus
                : howToFilm == MeasurementCards.Words.filmBehind ? nil : Words.nextWithoutFocus,
            stillAnalysing: analysing > 0 ? Words.stillAnalysing(analysing) : nil
        )
    }

    // MARK: Words

    /// S1–S7 of the plan's §5: approved by the owner on 8 Dec 2026 as drafted. The forms the
    /// drafts did not cover (the second thing to work on, the other reasons, a session filmed
    /// from both views) are drafts until the owner has read them.
    public enum Words {
        static let approved = CoachSentence.Review.approvedByOwner("8 Dec 2026")

        static func swings(_ count: Int) -> String { count == 1 ? "swing" : "swings" }

        /// S1
        static func overTheTop(_ count: Int, of checked: Int) -> CoachSentence {
            CoachSentence("Over the top on \(count) of \(checked) \(swings(checked)) checked from behind.", approved)
        }

        /// S1, for the other thing seen from behind
        static func aboveBack(_ count: Int, of checked: Int) -> CoachSentence {
            CoachSentence("The club came down above the way it went back on \(count) of \(checked) \(swings(checked)) checked from behind.", .draft)
        }

        /// S2
        static func nothingStoodOut(_ checked: Int) -> CoachSentence {
            CoachSentence("Nothing measured stood out on the \(checked) \(swings(checked)) checked.", approved)
        }

        /// S3. `shared`: every unchecked swing has this reason; otherwise it is the commonest.
        static func notChecked(_ count: Int, reason: Reason?, shared: Bool) -> CoachSentence {
            let start = count == 1 ? "1 swing wasn't checked from behind" : "\(count) swings weren't checked from behind"
            guard let reason else { return CoachSentence(start + ".", .draft) }
            let why = because(reason, one: count == 1)
            return shared
                ? CoachSentence("\(start): \(why).", reason == .tooFewPoints ? approved : .draft)
                : CoachSentence("\(start), most often because \(why).", .draft)
        }

        static func because(_ reason: Reason, one: Bool) -> String {
            switch reason {
            case .tooFewPoints: "the club head wasn't seen on enough of the way down"
            case .tooFewFrames: one
                ? "it was filmed at fewer than 240 frames a second, too few to check"
                : "they were filmed at fewer than 240 frames a second, too few to check"
            case .clubLeftPicture: "the club head left the picture"
            case .faceOn: one ? "it was filmed face on" : "they were filmed face on"
            case .viewUnknown: "the camera view wasn't recognised"
            case .noHands: "your hands weren't found at address"
            case .noShoulder: "your shoulder wasn't found at address"
            case .noSwing: "no swing was found in the video"
            }
        }

        /// The cards' own "How to film" lines (approved 6 Dec 2026), by what went unseen
        /// None for a view that wasn't recognised: the swing's own screen asks which it was,
        /// and filming differently is not the answer.
        static func howToFilm(_ reason: Reason) -> CoachSentence? {
            switch reason {
            case .clubLeftPicture: MeasurementCards.Words.movePhone
            case .noSwing: MeasurementCards.Words.filmStart
            case .tooFewPoints, .faceOn, .noHands, .noShoulder: MeasurementCards.Words.filmBehind
            // Too few frames: the phone's heat lowers the camera's rate, and an imported video
            // has the rate it was filmed at. The readout cannot tell which, so it advises neither.
            case .viewUnknown, .tooFewFrames: nil
            }
        }

        /// S4. `view`: named only when the session was filmed from more than one.
        static func tempo(_ count: Int, of timed: Int, lowHalves: Int, view: DetectedCameraView?) -> CoachSentence {
            let low = SwingObservations.Tempo.written(Double(lowHalves) / 2)
            let high = SwingObservations.Tempo.written(Double(lowHalves + 1) / 2)
            let filmed = view.map { " " + TempoByView.filmed($0) } ?? ""
            return CoachSentence("Tempo: \(count) of \(timed) \(swings(timed))\(filmed) between \(low) and \(high).", view == nil ? approved : .draft)
        }

        /// S5
        static let nextWithFocus = CoachSentence(
            "Next session, start with five swings on your focus before anything else: the first swings show what has stuck.", approved
        )
        /// S6
        static let nextWithoutFocus = CoachSentence(
            "Film from the same place next time, so your swings compare with each other.", approved
        )

        /// S7
        static func stillAnalysing(_ count: Int) -> CoachSentence {
            CoachSentence(
                count == 1 ? "1 swing is still being analysed. This fills in as it finishes."
                    : "\(count) swings are still being analysed. This fills in as they finish.",
                approved
            )
        }
    }
}
