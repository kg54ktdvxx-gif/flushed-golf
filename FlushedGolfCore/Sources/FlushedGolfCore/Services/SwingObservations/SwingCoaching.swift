// MARK: - SwingCoaching.swift

// FlushedGolf - What the observations mean: the facts in words, a likely cause, one cue, and
// drills from a fixed library
//
// Stage 6 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026). This is the coaching every swing
// shows. Until 6 Dec 2026 Apple's on-device model reworded the cause for the plane focuses
// (ObservationCoach); measured on the owner's 25 Nov range session, it stated a ball flight the app
// cannot see, and the owner chose the written cause everywhere (decision M5,
// Docs/Research/GolfKnowledge_2026-12/14_MEASUREMENT_COACH_PLAN.md §14.7). The model's code is in
// git history up to 93123bd5.
// The owner reviewed the drills and swing thoughts and approved them on 18 Nov 2026 ("Looks
// right"). Change the wording only with the owner.

import Foundation

// MARK: - SwingDrill

/// The drill library: one or two drills for each thing the app can see
public enum SwingDrill: String, CaseIterable, Identifiable, Sendable {
    case tempoTrainer, countIt, headcoverOutside, pumpDrill, headcoverInside, feetTogether

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tempoTrainer: "Tempo trainer"
        case .countIt: "Count it"
        case .headcoverOutside: "Headcover outside the ball"
        case .pumpDrill: "Pump drill"
        case .headcoverInside: "Headcover inside the ball"
        case .feetTogether: "Feet together"
        }
    }

    public var instructions: String {
        switch self {
        case .tempoTrainer:
            "Open Tempo Trainer in Settings. Every speed there is 3:1. Start back on START, reach the top on TOP and strike on HIT. Ten swings without a ball, then ten with one."
        case .countIt:
            "Say \"one, two, three\" as you swing to the top and \"hit\" on the way down. Three counts back and one down keeps the backswing about three times as long as the downswing."
        case .headcoverOutside:
            "Put a headcover on the ground just outside the ball and a little behind it, about a hand's width away. Strike the ball without touching the headcover. A club that comes down over the top hits it first."
        case .pumpDrill:
            "Swing to the top, then start down until your hands are at hip height with the club pointing behind you. Go back up to the top and swing through. Feel the club drop behind your hands as you start down, instead of pushing out towards the ball."
        case .headcoverInside:
            "Put a headcover a hand's width inside the ball and a little behind it, between the ball and your feet. Strike the ball without touching it. A club that comes from too far inside hits it first."
        case .feetTogether:
            "Hit half shots with your feet together. With no room to slide, your chest has to keep turning through the ball, which stops the club getting stuck behind you."
        }
    }

    // Drafted 1 Dec 2026 (Docs/COACH_LOOP_PLAN_2026-12-01.md, change C); the owner approves the
    // wording before it ships.

    /// The harder version, once the drill is going well
    public var progression: String {
        switch self {
        case .tempoTrainer: "hit balls to the beat, then alternate: three swings with the beat, two without it, keeping the same rhythm."
        case .countIt: "count in your head, then only on the first swing of every five."
        case .headcoverOutside: "move the headcover a little closer to the ball, then hit a longer club."
        case .pumpDrill: "one pump instead of two, then hit balls with the same feel and no pump."
        case .headcoverInside: "move the headcover a little closer to the ball, then hit a longer club."
        case .feetTogether: "widen your feet a little, then hit from your normal stance with the same turn through."
        }
    }

    /// The easier version, when the drill isn't working yet
    public var regression: String {
        switch self {
        case .tempoTrainer: "the slowest speed, no ball, half swings to the beat."
        case .countIt: "half swings with a short iron, counting out loud."
        case .headcoverOutside: "slow half swings without a ball, then slow half swings with one."
        case .pumpDrill: "pump without a ball, at half speed, and stop at hip height to check the club points behind you."
        case .headcoverInside: "slow half swings without a ball, then slow half swings with one."
        case .feetTogether: "a short iron and quarter swings."
        }
    }

    /// What to take care with
    public var safety: String {
        switch self {
        case .tempoTrainer, .countIt: "Warm up first, and stop if anything hurts."
        case .headcoverOutside, .headcoverInside: "Use a soft headcover, never anything hard, and set it where a mishit can't send it at anyone."
        case .pumpDrill: "Warm up first, and keep the pumps smooth rather than fast."
        case .feetTogether: "Your balance is narrower with your feet together: keep to half speed."
        }
    }

    /// The things this drill is for
    public var addresses: [CoachingNote.Focus] {
        CoachingNote.Focus.allCases.filter { SwingCoaching.drills(for: $0).contains(self) }
    }
}

// MARK: - CoachingNote

public struct CoachingNote: Equatable, Sendable {
    /// The one thing to work on, chosen from the observations in this order
    public enum Focus: String, Codable, CaseIterable, Equatable, Sendable {
        /// The club was cut off by the picture's edge during the swing
        /// (`ClubInFrame.Leaving.cutOff`): nothing about its path can be said, and the thing to
        /// change is where the phone stands
        case clubLeftPicture
        /// The downswing above the shoulder line
        case overTheTop
        /// The downswing below the shaft line. Not chosen since 1 Dec 2026 (the owner: coming down
        /// under the shaft line is not a fault); kept so a focus stored with it still reads
        case fromInside
        /// The downswing above the backswing, inside the lines or without them
        case downAboveBack
        case tempoQuick
        case tempoSlow
        /// Nothing measured stands out
        case keep
    }

    public let focus: Focus
    public let cause: String
    public let cue: String
    public let drills: [SwingDrill]

    public init(focus: Focus, cause: String, cue: String, drills: [SwingDrill]) {
        self.focus = focus
        self.cause = cause
        self.cue = cue
        self.drills = drills
    }
}

// MARK: - SwingCoaching

public enum SwingCoaching {
    /// The one thing to work on: over the top first, then the downswing above the backswing, then
    /// tempo. Coming down under the shaft line is not a thing to work on (1 Dec 2026).
    public static func focus(for observations: SwingObservations) -> CoachingNote.Focus {
        // Before anything about the swing: with the club cut off by the picture there is no path.
        // (A head that went to the edge and came back still has one: its checks stand.)
        if let leaving = observations.leaving, !leaving.hasPath { return .clubLeftPicture }
        // Only where the club head mostly was: a zone that held under half is not called
        if observations.plane?.fault == .aboveShoulderLine { return .overTheTop }
        if observations.path?.track == .above { return .downAboveBack }
        switch observations.tempo?.band {
        case .quickBackswing: return .tempoQuick
        case .slowBackswing: return .tempoSlow
        default: return .keep
        }
    }

    public static func drills(for focus: CoachingNote.Focus) -> [SwingDrill] {
        switch focus {
        case .overTheTop: [.headcoverOutside, .pumpDrill]
        case .downAboveBack: [.pumpDrill, .headcoverOutside]
        case .fromInside: [.headcoverInside, .feetTogether]
        case .tempoQuick, .tempoSlow: [.tempoTrainer, .countIt]
        case .keep, .clubLeftPicture: []
        }
    }

    /// "The club head left the picture on the left": the side it was at longest
    public static func leftPictureSentence(_ sides: [ClubInFrame.Side]) -> String {
        "The club head left the picture" + (sides.first.map { " " + $0.place } ?? "")
    }

    /// The same for a head that went to the picture's edge and came back, its path drawn up to
    /// the edge and from it: "The club head went to the edge of the picture on the right"
    public static func toTheEdgeSentence(_ sides: [ClubInFrame.Side]) -> String {
        "The club head went to the edge of the picture" + (sides.first.map { " " + $0.place } ?? "")
    }

    /// What is said of a leaving, by its kind
    static func sentence(for leaving: ClubInFrame.Leaving?) -> String {
        switch leaving {
        case let .toTheEdge(sides): toTheEdgeSentence(sides)
        case let .cutOff(sides): leftPictureSentence(sides)
        case nil: leftPictureSentence([])
        }
    }

    /// The app's own coaching for these observations. `ownCue` is the tip against the golfer's own
    /// usual tempo: where nothing measured stands out, it is the thing to work on, in place of
    /// "Keep this one." (25 Dec 2026: the sheet said to keep a swing and, below, what to change in it).
    public static func written(for observations: SwingObservations, ownCue: String? = nil) -> CoachingNote {
        let focus = focus(for: observations)
        let cause: String
        let cue: String
        switch focus {
        case .clubLeftPicture:
            cause = leftPictureSentence(observations.leaving?.sides ?? [])
                + " during the swing, so the app could not follow it. Its path isn't drawn and its track wasn't checked."
            cue = "Move the phone back or lower so the whole swing fits."
        case .overTheTop:
            // Reworded 5 Dec 2026 (the owner's decision D5, Docs/COACH_WORDING_2026-12-01.md §8): no source
            // was found for the cause, and the app sees the route in the picture, not the path at impact
            // Mirrored for a left-handed golfer (6 Dec 2026: the same words for both hands sent a
            // left-hander's ball the wrong way; §15.3 of the golf research)
            cause = observations.isLeftHanded
                ? "The club came down above the line from the ball through your shoulder. If it also comes across the ball at impact, the ball starts right, curves left, or both."
                : "The club came down above the line from the ball through your shoulder. If it also comes across the ball at impact, the ball starts left, curves right, or both."
            cue = "Start down with the hips; let the club drop."
        case .fromInside:
            cause = "The club stayed below the line from the ball through your hands on the way down, so it came at the ball from well inside. That tends to push the ball right, or hook it."
            cue = "Keep your chest turning through the ball."
        case .downAboveBack:
            // Reworded 5 Dec 2026 (D5): no source for "left alone, that becomes an over-the-top move"
            cause = "The club came down above the way it went back: further out than on the way up."
            cue = "Feel the club drop behind your hands."
        case .tempoQuick:
            cause = tempoComparison(observations.tempo) + " So the backswing was quick or short, or the downswing slow to get going."
            cue = "Smooth back, then let it go."
        case .tempoSlow:
            cause = tempoComparison(observations.tempo) + " So the backswing was slow and long, or the downswing started in a rush."
            cue = "Keep the backswing moving to the top."
        case .keep:
            if observations.tempo == nil {
                // No tempo to call usual: say what was measured, if anything was
                let why = tempoNote(observations) ?? "The tempo wasn't measured."
                cause = observations.path == nil && observations.plane == nil
                    ? why
                    : "Nothing measured here stands out: " + checkedClause(observations) + ". " + why
                cue = observations.path == nil && observations.plane == nil ? "Nothing to work on from this one." : "Keep this one."
            } else if observations.path == nil, observations.plane == nil {
                // Filmed from behind, the track goes unchecked when too little of the way down was
                // seen, or the club left the picture; asking for a video from behind there was wrong
                // (found 24 Nov 2026, kept for 1.0.2 on the owner's word of 25 Nov)
                let tempo = ownCue == nil ? "Your tempo is in the usual range." : "Your tempo is in the app's range, but not near your own usual."
                switch observations.pathMissing {
                case .viewUnknown:
                    // It may well have been filmed from behind: ask, don't send them to film again
                    // (7 Dec 2026)
                    cause = tempo + " Tell the app the camera view, below, and it can check the club's track as well."
                case .faceOn, nil:
                    cause = tempo + " Film from behind and the app can check the club's track as well."
                default:
                    cause = tempo + " The club head wasn't seen in enough frames to check its track."
                }
                cue = ownCue ?? "Keep this one."
            } else if let ownCue {
                cause = "Nothing else measured here stands out: " + checkedClause(observations) + "."
                cue = ownCue
            } else {
                // Only what was checked: until 25 Nov 2026 it named the track when only the plane
                // lines had been checked
                cause = "Nothing measured here stands out: tempo in the usual range and " + checkedClause(observations) + ". Star it as a swing to compare against."
                cue = "Keep this one."
            }
        }
        return CoachingNote(focus: focus, cause: cause, cue: cue, drills: drills(for: focus))
    }

    /// What was checked from behind and found ordinary, as a clause
    static func checkedClause(_ observations: SwingObservations) -> String {
        // Under the shaft line is said as it is: not a fault, but not "between the lines" either
        let lines = observations.plane?.underShaftLine == true ? "under the shaft line" : "between the plane lines"
        return switch (observations.path != nil, observations.plane != nil) {
        case (true, true): "the club coming down on its own track, " + lines
        case (true, false): "the club coming down on its own track"
        case (false, true): "the club coming down " + lines
        case (false, false): "nothing else checked"
        }
    }

    /// What 3:1 would have meant for this golfer, from either end: "A 3:1 tempo with your 0.70 s
    /// backswing would have a 0.23 s downswing; yours took 0.29 s. Or, with your downswing, a 0.87 s
    /// backswing." Which end to change can't be measured, so both are given.
    static func tempoComparison(_ tempo: SwingObservations.Tempo?) -> String {
        guard let tempo else { return "" }
        return String(
            format: "A 3:1 tempo with your %.2f s backswing would have a %.2f s downswing; yours took %.2f s. Or, with your downswing, a %.2f s backswing.",
            tempo.backswing, tempo.backswing / 3, tempo.downswing, tempo.downswing * 3
        )
    }

    // MARK: - The facts in words

    /// One sentence for each measurement, for the sheet
    public static func facts(_ observations: SwingObservations) -> [String] {
        var lines: [String] = []
        if let tempo = observations.tempo {
            lines.append(String(
                format: "Backswing %.2f s, downswing %.2f s: a tempo of about %@. A small study of tour professionals measured about 3:1.",
                tempo.backswing, tempo.downswing, tempo.written
            ))
        }
        if let path = observations.path {
            let amount = String(format: "%.1f", abs(path.offset))
            switch path.track {
            case .above: lines.append("On the way down the club head ran above the way it went back, by about \(amount) club lengths.")
            case .below: lines.append("On the way down the club head ran below the way it went back, by about \(amount) club lengths.")
            case .same: lines.append("On the way down the club head came back along the track it went up.")
            }
        }
        if let plane = observations.plane {
            let share = Int((plane.share * 100).rounded())
            switch plane.zone {
            case .aboveShoulderLine: lines.append("Coming down from shoulder to hand height, the club head was above the line from the ball through your shoulder (\(share)% of the way).")
            case .betweenLines: lines.append("Coming down from shoulder to hand height, the club head stayed between the line through your hands and the line through your shoulder (\(share)% of the way).")
            case .belowShaftLine: lines.append("Coming down from shoulder to hand height, the club head was below the line from the ball through your hands (\(share)% of the way).")
            }
        }
        return lines
    }

    /// Why there is no tempo, when the swing's start was not seen; one sentence
    public static func tempoNote(_ observations: SwingObservations) -> String? {
        observations.tempo == nil && observations.startNotSeen
            ? "The club head wasn't seen as the swing started, so its tempo wasn't measured."
            : nil
    }

    /// Why the checks from behind are missing, if they are; one sentence
    public static func missingNote(_ observations: SwingObservations) -> String? {
        switch missingReason(observations) {
        case .faceOn: "The club's track and the plane lines need a video from behind."
        // The review asks under this line and takes the answer there (7 Dec 2026: until then it
        // sent the golfer back to Swings to touch and hold the swing)
        case .viewUnknown: "The camera view wasn't recognised. Which was it?"
        case .noHands: "Neither your hands nor the club's grip were found at address, so the club's track and the plane lines couldn't be measured."
        case .noShoulder: "Your shoulder wasn't found at address, so the plane lines couldn't be checked."
        case .tooFewPoints:
            // The plane alone, when the track was checked
            // Most often the head moved too fast to be seen in enough frames (25 Nov 2026)
            observations.path != nil
                ? "The club head wasn't seen on enough of the way down from shoulder to hand height to check the plane lines."
                : "The club head wasn't seen in enough frames, on the way back or on the way down, to check its track. "
                    + (observations.filmedAt240
                        ? "Film with the phone in the shade, to see more of it."
                        : "Film at 240 frames a second, with the phone in the shade, to see more of it.")
        case .clubLeftPicture:
            sentence(for: observations.leaving) + " during the swing, so "
                + (observations.path != nil ? "the plane lines weren't checked."
                    : observations.plane != nil ? "its track wasn't checked."
                    : "its track and the plane lines weren't checked.")
        case nil: nil
        }
    }

    /// The reason `missingNote` speaks of. The shoulder matters only to the plane lines. With no
    /// track either, why the track is missing is the thing to say (until 23 Nov 2026 nothing was
    /// said then).
    static func missingReason(_ observations: SwingObservations) -> SwingObservations.Missing? {
        observations.planeMissing == .noShoulder && observations.path == nil
            ? observations.pathMissing ?? .noShoulder
            : observations.planeMissing ?? observations.pathMissing
    }

    /// That the club head went to the picture's edge and came back, where the path has a gap for
    /// it; nil when it stayed in, and when `missingNote` already says it left
    public static func edgeNote(_ observations: SwingObservations) -> String? {
        guard case let .toTheEdge(sides)? = observations.leaving,
              observations.pathMissing != .clubLeftPicture, observations.planeMissing != .clubLeftPicture else { return nil }
        return toTheEdgeSentence(sides) + ", so its path has a gap there."
    }
}
