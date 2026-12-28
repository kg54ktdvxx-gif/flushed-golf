// MARK: - TrainingRules.swift

// FlushedGolf - Training one thing: what a swing measured, whether it met the focus, and what the
// sessions since say to do next
//
// Docs/COACH_LOOP_PLAN_2026-12-01.md (the owner: "Yes", 1 Dec 2026). Everything here is fixed rules
// on measured figures; nothing is guessed and the on-device model has no part in it. A swing whose
// figure was not measured is "not judged", never a miss.

import Foundation

// MARK: - RepMeasure

/// What one swing measured that a focus can be judged on: small, so it can be kept with the swing's
/// saved preview and read for every swing in the library
public struct RepMeasure: Codable, Equatable, Sendable {
    /// Backswing over downswing; nil when the tempo wasn't measured
    public var tempoRatio: Double?
    /// The club the tempo is judged for (a wedge has its own band)
    public var club: SimplifiedClubCategory?
    /// Whether the plane lines were checked: the club head was seen coming down from shoulder to
    /// hand height, filmed from behind
    public var planeChecked: Bool
    /// The plane fault, where the club head mostly was outside the lines; nil between them
    public var planeFault: SwingObservations.Zone?
    /// The downswing's track against the backswing; nil when it wasn't checked
    public var track: SwingObservations.Track?
    /// Why a check from behind wasn't made, as the swing's own screen says it
    /// (`SwingCoaching.missingNote`); nil when both were made, and in a measure saved before
    /// 8 Dec 2026. The session readout counts these (`SessionReadout`).
    public var notChecked: SwingObservations.Missing?
    /// Whether the swing was filmed at 240 frames a second; nil when the rate isn't known, and
    /// in a measure saved before 8 Dec 2026. Below it the checks from behind have too few
    /// frames to go on (measured on the owner's 28 Nov 2026 session: `SessionReadout`).
    public var filmedAt240: Bool?

    public init(
        tempoRatio: Double? = nil,
        club: SimplifiedClubCategory? = nil,
        planeChecked: Bool = false,
        planeFault: SwingObservations.Zone? = nil,
        track: SwingObservations.Track? = nil,
        notChecked: SwingObservations.Missing? = nil,
        filmedAt240: Bool? = nil
    ) {
        self.tempoRatio = tempoRatio
        self.club = club
        self.planeChecked = planeChecked
        self.planeFault = planeFault
        self.track = track
        self.notChecked = notChecked
        self.filmedAt240 = filmedAt240
    }

    public init(_ observations: SwingObservations) {
        self.init(
            tempoRatio: observations.tempo?.ratio,
            club: observations.tempo?.club,
            planeChecked: observations.plane != nil,
            planeFault: observations.plane?.fault,
            track: observations.path?.track,
            notChecked: SwingCoaching.missingReason(observations),
            filmedAt240: observations.frameRate == nil ? nil : observations.filmedAt240
        )
    }
}

// MARK: - RepOutcome

public enum RepOutcome: String, Codable, Equatable, Sendable {
    /// The swing met the focus's criterion
    case met
    /// It was measured and did not
    case missed
    /// The figure the focus needs wasn't measured on this swing
    case notJudged
}

// MARK: - SessionTally

/// One practice session's reps against the focus
public struct SessionTally: Equatable, Sendable {
    public let start: Date
    public let met: Int
    public let judged: Int
    public let notJudged: Int

    public init(start: Date, met: Int, judged: Int, notJudged: Int) {
        self.start = start
        self.met = met
        self.judged = judged
        self.notJudged = notJudged
    }

    public init(start: Date, outcomes: [RepOutcome]) {
        self.init(
            start: start,
            met: outcomes.count { $0 == .met },
            judged: outcomes.count { $0 != .notJudged },
            notJudged: outcomes.count { $0 == .notJudged }
        )
    }

    public var share: Double? { judged > 0 ? Double(met) / Double(judged) : nil }
}

// MARK: - FocusProgress

/// Where the focus stands: the baseline against the latest sessions, and the next step by fixed rules
public struct FocusProgress: Equatable, Sendable {
    public enum Standing: String, Equatable, Sendable {
        /// Fewer than `minimumReps` judged since the focus was set: nothing is claimed
        case notEnough
        /// Too few judged swings before the focus to compare with
        case noBaseline
        case improving
        case steady
        case worse
    }

    public enum NextStep: String, Equatable, Sendable {
        case keepGoing
        /// Three counted sessions running at `moveOnShare` or better: try the drill's harder version
        case moveOn
        /// Three counted sessions running under `stepBackShare`: try the easier version or the other drill
        case stepBack
        /// Five counted sessions with no change: look at the focus again
        case rethink
    }

    // The rules. First estimates (1 Dec 2026), to be judged on the owner's own sessions.
    /// Judged reps since the focus was set before any standing or step is given
    public static let minimumReps = 20
    /// Judged reps a session needs to count towards a step
    public static let countedSessionReps = 5
    /// Judged swings before the focus needed for a baseline
    public static let minimumBaseline = 5
    public static let moveOnShare = 0.8
    public static let stepBackShare = 0.4
    /// A change in share, latest sessions against the baseline, that is called a change
    public static let change = 0.15
    /// Sessions, and the spread of their shares, that make a plateau
    public static let plateauSessions = 5
    public static let plateauSpread = 0.1

    public let baselineMet: Int
    public let baselineJudged: Int
    /// The counted sessions since the focus was set, oldest first
    public let counted: [SessionTally]
    /// Every judged rep since the focus was set
    public let judgedSince: Int
    public let metSince: Int
    /// The latest three counted sessions together
    public let recentMet: Int
    public let recentJudged: Int
    public let standing: Standing
    public let nextStep: NextStep

    public var baselineShare: Double? { baselineJudged > 0 ? Double(baselineMet) / Double(baselineJudged) : nil }
    public var recentShare: Double? { recentJudged > 0 ? Double(recentMet) / Double(recentJudged) : nil }

    public static func make(baselineMet: Int, baselineJudged: Int, sessions: [SessionTally]) -> FocusProgress {
        let ordered = sessions.sorted { $0.start < $1.start }
        let counted = ordered.filter { $0.judged >= countedSessionReps }
        let judgedSince = ordered.reduce(0) { $0 + $1.judged }
        let metSince = ordered.reduce(0) { $0 + $1.met }
        let recent = counted.suffix(3)
        let recentMet = recent.reduce(0) { $0 + $1.met }
        let recentJudged = recent.reduce(0) { $0 + $1.judged }

        let standing: Standing
        let nextStep: NextStep
        if judgedSince < minimumReps || recentJudged == 0 {
            standing = .notEnough
            nextStep = .keepGoing
        } else {
            let recentShare = Double(recentMet) / Double(recentJudged)
            if baselineJudged < minimumBaseline {
                standing = .noBaseline
            } else {
                let difference = recentShare - Double(baselineMet) / Double(baselineJudged)
                standing = difference >= change ? .improving : difference <= -change ? .worse : .steady
            }
            let shares = counted.compactMap(\.share)
            let lastThree = shares.suffix(3)
            if lastThree.count == 3, lastThree.allSatisfy({ $0 >= moveOnShare }) {
                nextStep = .moveOn
            } else if lastThree.count == 3, lastThree.allSatisfy({ $0 < stepBackShare }) {
                nextStep = .stepBack
            } else if shares.count >= plateauSessions,
                      let high = shares.suffix(plateauSessions).max(), let low = shares.suffix(plateauSessions).min(),
                      high - low <= plateauSpread {
                nextStep = .rethink
            } else {
                nextStep = .keepGoing
            }
        }
        return FocusProgress(
            baselineMet: baselineMet, baselineJudged: baselineJudged, counted: counted,
            judgedSince: judgedSince, metSince: metSince, recentMet: recentMet, recentJudged: recentJudged,
            standing: standing, nextStep: nextStep
        )
    }
}

// MARK: - TrainingRules

public enum TrainingRules {
    /// The focuses that can be trained: each has a figure that a swing either meets or doesn't.
    /// Keep and a club that left the picture have none.
    public static func isTrainable(_ focus: CoachingNote.Focus) -> Bool {
        switch focus {
        case .tempoQuick, .tempoSlow, .overTheTop, .downAboveBack: true
        // Under the shaft line is not a fault (1 Dec 2026)
        case .fromInside, .keep, .clubLeftPicture: false
        }
    }

    /// Whether one swing met the focus. Tempo: in the usual band for the club, judged on the
    /// figure as written. From behind: the club head kept out of the fault, only where it was
    /// checked.
    public static func judge(_ focus: CoachingNote.Focus, _ measure: RepMeasure) -> RepOutcome {
        switch focus {
        case .tempoQuick, .tempoSlow:
            guard let ratio = measure.tempoRatio else { return .notJudged }
            let tempo = SwingObservations.Tempo(ratio: ratio, backswing: 0, downswing: 0, club: measure.club)
            return tempo.band == .usual ? .met : .missed
        case .overTheTop:
            guard measure.planeChecked else { return .notJudged }
            return measure.planeFault == .aboveShoulderLine ? .missed : .met
        case .fromInside:
            // Not a fault since 1 Dec 2026, so nothing to judge a rep on
            return .notJudged
        case .downAboveBack:
            guard let track = measure.track else { return .notJudged }
            return track == .above ? .missed : .met
        case .keep, .clubLeftPicture:
            return .notJudged
        }
    }

    // MARK: Words (drafted 1 Dec 2026; the owner approves them before they ship)

    /// What the golfer is working on, as a title
    public static func title(_ focus: CoachingNote.Focus) -> String {
        switch focus {
        case .tempoQuick: "A smoother backswing"
        case .tempoSlow: "Keeping the backswing moving"
        case .overTheTop: "Dropping the club, not over the top"
        case .fromInside: "Turning through, not stuck inside"
        case .downAboveBack: "Down on the way it went back"
        case .keep: "Keep this swing"
        case .clubLeftPicture: "The whole swing in the picture"
        }
    }

    /// What makes a rep count
    public static func criterion(_ focus: CoachingNote.Focus) -> String {
        switch focus {
        case .tempoQuick, .tempoSlow:
            "A rep counts when its tempo is in the app's own range: 2½:1 to 4:1 (a wedge 2:1 to 3½:1)."
        case .overTheTop:
            "Filmed from behind, a rep counts when the club comes down without running above the line through your shoulder."
        case .fromInside:
            "Filmed from behind, a rep counts when the club comes down without running below the line through your hands."
        case .downAboveBack:
            "Filmed from behind, a rep counts when the club comes down on or under the way it went back."
        case .keep, .clubLeftPicture:
            ""
        }
    }

    /// What the voice says of a rep in a session: "In range." "Over the top." "Not seen."
    public static func spokenOutcome(_ focus: CoachingNote.Focus, _ outcome: RepOutcome, measure: RepMeasure) -> String {
        switch outcome {
        case .notJudged:
            return "Not seen."
        case .met:
            switch focus {
            case .tempoQuick, .tempoSlow: return "In range."
            case .overTheTop, .fromInside: return "In the lines."
            default: return "On track."
            }
        case .missed:
            switch focus {
            case .tempoQuick, .tempoSlow:
                guard let ratio = measure.tempoRatio else { return "Missed." }
                let band = SwingObservations.Tempo(ratio: ratio, backswing: 0, downswing: 0, club: measure.club).band
                return band == .quickBackswing ? "Quick." : "Slow."
            case .overTheTop: return "Over the top."
            case .fromInside: return "From inside."
            default: return "Above the way back."
            }
        }
    }

    /// The next step in words, with the drill's own harder or easier version
    public static func nextStepSentence(_ step: FocusProgress.NextStep, drill: SwingDrill?) -> String {
        switch step {
        case .keepGoing:
            return drill.map { "Keep going with \($0.title.lowercased())." } ?? "Keep going."
        case .moveOn:
            return "In three sessions running, 8 reps in 10 or more counted. "
                + (drill.map { "Try the harder version: \($0.progression)" } ?? "Try a harder version of the drill.")
        case .stepBack:
            return "In three sessions running, fewer than 4 reps in 10 counted. "
                + (drill.map { "Try the easier version: \($0.regression)" } ?? "Try an easier version of the drill.")
        case .rethink:
            return "Five sessions with no change. Look at this focus again: try the other drill, or film a few swings to see what the app finds now."
        }
    }
}
