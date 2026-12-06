// MARK: - MeasurementCards.swift

// FlushedGolf - What each measurement means for the golfer: is it a problem, what it doesn't tell
// you, how to film it, and the evidence behind it
//
// The measurement cards of the golf research (Docs/Research/GolfKnowledge_2026-12/
// 15_MEASUREMENT_CARDS.md, deliverable 14 step 1). The owner approved this wording on 6 Dec 2026
// ("Approve all"), and asked the same day to have it in the app ("Build the cards into the app").
// Every sentence here is one of the approved sentences, word for word; MeasurementCardsTests holds
// the list. A golf coach reviews them before App Store users see them (decision M4). Change the
// wording only with the owner. The lines about the ball's flight are left out: that feature is on
// hold (the owner, 6 Dec 2026).

import Foundation

// MARK: - MeasurementCard

/// What the app says about one measurement, beside it
public struct MeasurementCard: Equatable, Sendable {
    /// Which card: one for each thing the app measures, as in the research's §15
    public enum Key: String, Sendable {
        case tempo, tempoMissing, overTheTop, downAboveBack, underShaftLine, checksMissing, clubLeftPicture, nothingStandsOut
    }

    public let key: Key
    /// "Is it a problem?", answered; shown. Nil where the app's own sentence already says it.
    public let problem: String?
    /// What it doesn't tell you; behind a tap
    public let limits: [String]
    /// How to film so it is measured; shown, where something was not measured
    public let film: String?
    /// The evidence in plain words; behind a tap
    public let evidence: String?

    /// Something to show behind the tap
    public var hasMore: Bool { !limits.isEmpty || evidence != nil }
}

// MARK: - MeasurementCards

public enum MeasurementCards {
    /// One measured line other than tempo, with its card when it has one
    public struct Line: Equatable, Sendable, Identifiable {
        public let text: String
        public let card: MeasurementCard?
        public var id: String { text }
    }

    // MARK: Which card

    /// Beside the tempo: in the usual range, quick or slow
    public static func tempo(_ observations: SwingObservations) -> MeasurementCard? {
        guard let tempo = observations.tempo else { return nil }
        let answer = tempo.band == .usual ? Words.tempoUsual : Words.tempoOutside
        return MeasurementCard(
            key: .tempo,
            problem: answer + " " + Words.tempoSteady,
            limits: [Words.tempoTiming, Words.tempoStart, Words.tempoTour, Words.tempoVideo],
            film: nil,
            evidence: Words.tempoEvidence
        )
    }

    /// The measured lines other than tempo, in the order `SwingCoaching.facts` gives them, each
    /// with its card: the track when it ran above the way back, the plane lines when over the top
    /// or under the shaft line
    public static func measuredLines(_ observations: SwingObservations) -> [Line] {
        let facts = SwingCoaching.facts(observations)
        var index = observations.tempo == nil ? 0 : 1
        var lines: [Line] = []
        if let path = observations.path, index < facts.count {
            lines.append(Line(text: facts[index], card: path.track == .above ? downAboveBack : nil))
            index += 1
        }
        if let plane = observations.plane, index < facts.count {
            let card = plane.fault == .aboveShoulderLine ? overTheTop : plane.underShaftLine ? underShaftLine : nil
            lines.append(Line(text: facts[index], card: card))
        }
        return lines
    }

    /// Why something was not measured, in the order the sheet shows them (`tempoNote`,
    /// `missingNote`, `edgeNote`), each with its card when it has one
    public static func notes(_ observations: SwingObservations) -> [Line] {
        var lines: [Line] = []
        if let tempoNote = SwingCoaching.tempoNote(observations) {
            lines.append(Line(text: tempoNote, card: tempoMissing))
        }
        if let missing = SwingCoaching.missingNote(observations) {
            lines.append(Line(text: missing, card: checksMissing(observations)))
        }
        if let edge = SwingCoaching.edgeNote(observations) {
            lines.append(Line(text: edge, card: nil))
        }
        return lines
    }

    /// Inside the thing to work on: for nothing standing out, and for a club cut off by the
    /// picture. The other cards sit beside their measurements.
    public static func work(_ note: CoachingNote) -> MeasurementCard? {
        switch note.focus {
        case .keep:
            MeasurementCard(key: .nothingStandsOut, problem: nil, limits: [Words.keepUnseen], film: nil, evidence: nil)
        case .clubLeftPicture:
            MeasurementCard(key: .clubLeftPicture, problem: Words.phonePlace, limits: [Words.routeUnmeasured], film: Words.filmBehind, evidence: nil)
        default:
            nil
        }
    }

    /// The first line of a tempo drill: the rhythm it trains is untested as a target
    public static func drillNote(_ drill: SwingDrill) -> String? {
        drill == .tempoTrainer || drill == .countIt ? Words.tempoDrill : nil
    }

    /// On the focus screen, under its tally
    public static let sessionNote = Words.session

    // MARK: The cards

    static let downAboveBack = MeasurementCard(
        key: .downAboveBack,
        problem: Words.trackAnswer,
        limits: [Words.trackOwnRule, Words.trackUnseen],
        film: nil,
        evidence: Words.ownRuleEvidence
    )

    static let overTheTop = MeasurementCard(
        key: .overTheTop,
        problem: Words.overTheTopAnswer + " " + Words.overTheTopLikely,
        limits: [Words.routeNotImpact, Words.planeStudy],
        film: nil,
        evidence: Words.overTheTopEvidence
    )

    static let underShaftLine = MeasurementCard(
        key: .underShaftLine,
        problem: Words.underShaftAnswer + " " + Words.underShaftBall,
        limits: [Words.routeNotImpact],
        film: nil,
        evidence: Words.coachesEvidence
    )

    static let tempoMissing = MeasurementCard(
        key: .tempoMissing,
        problem: Words.tempoMissingAnswer,
        limits: [Words.tempoUnmeasured],
        film: Words.filmStart,
        evidence: nil
    )

    /// The checks from behind not made. A club that went to the picture's edge has card 7's
    /// answer; with the club cut off, the thing to work on already says it. For too few points
    /// the film advice is the app's own line (240 frames a second, the shade), as card 6 says:
    /// such a swing was filmed from behind already, so where to put the phone is not the advice.
    static func checksMissing(_ observations: SwingObservations) -> MeasurementCard? {
        let nothingOfTheRoute = observations.path == nil && observations.plane == nil
        switch SwingCoaching.missingReason(observations) {
        case .clubLeftPicture:
            guard SwingCoaching.focus(for: observations) != .clubLeftPicture else { return nil }
            return MeasurementCard(
                key: .clubLeftPicture, problem: Words.phonePlace, limits: nothingOfTheRoute ? [Words.routeUnmeasured] : [],
                film: Words.movePhone + " " + Words.filmBehind, evidence: nil
            )
        case nil:
            return nil
        case let reason?:
            return MeasurementCard(
                key: .checksMissing, problem: Words.checksAnswer, limits: nothingOfTheRoute ? [Words.checksUnmeasured] : [],
                film: reason == .tooFewPoints ? nil : Words.filmBehind, evidence: nil
            )
        }
    }

    // MARK: The approved sentences (15_MEASUREMENT_CARDS.md; the owner, 6 Dec 2026)

    enum Words {
        // Card 1: tempo measured
        static let tempoUsual = "Not by itself. The usual range, 2½:1 to 4:1 (2:1 to 3½:1 for a wedge), is the app's own yardstick, set from one golfer's swings, not a standard from a study."
        static let tempoOutside = "Not on that ground alone. The app's range is its own yardstick, not a standard, and in the one peer-reviewed study club golfers averaged about 2.2:1, which the app would call quick. No study has shown that moving your tempo toward 3:1 improves your strike or your score."
        static let tempoSteady = "Tempo is most useful for seeing whether your timing stays steady from swing to swing."
        static let tempoTiming = "Tempo describes timing. It isn't a grade, and it says nothing about where the club or the ball went."
        static let tempoStart = "Where the start of the swing is placed changes the figure. The app's own figure repeats to about 0.4, so a few tenths between two swings may be measurement, not a change in your swing."
        static let tempoTour = "The 3:1 figure for tour players comes from a small unreviewed study and a book."
        static let tempoVideo = "Timing from phone video at 240 frames a second agreed with 3D motion capture in the one study that checked it."
        static let tempoDrill = "It trains a steady rhythm; whether 3:1 is the right one for you hasn't been tested."
        static let tempoEvidence = "Evidence: the range is the app's own rule, no study found; the club golfers' figure is peer-reviewed research, limited evidence."
        // Card 2: tempo not measured
        static let tempoMissingAnswer = "Not for your swing. This is about the video: the app gives a tempo only when it sees the club start back."
        static let tempoUnmeasured = "Nothing about your timing was measured on this swing; that is not the same as finding nothing to work on."
        static let filmStart = "Fit the whole swing in the picture, club head included, with the club seen at rest before it starts back. From behind, place the phone behind your hands, looking down the target line, at about hip height and about 3 metres away."
        // Card 3: over the top
        static let overTheTopAnswer = "It can be. Coaches widely call a club that comes down above that line over the top. The app calls it when the club head is above the line for at least half of that stretch; that half-way rule is the app's own."
        static let overTheTopLikely = "It makes a path across the ball at impact more likely, not certain."
        static let routeNotImpact = "The app sees the club's route in the picture, not the club face or its path at impact. Filmed from behind, the in-and-out movement runs toward and away from the camera, which one camera can't measure."
        static let planeStudy = "In one study of 52 golfers, the downswing's plane explained only about a quarter of the variation in path at impact."
        static let overTheTopEvidence = "Evidence: calling it over the top is coaches' views, no study found; what one camera can't measure is physics, moderate evidence."
        // Card 4: coming down above the backswing
        static let trackAnswer = "Not on its own. It is what the video showed: on the way down the club head was further out than on the way back, at the same heights. By itself it doesn't explain what the ball did."
        static let trackOwnRule = "The measure and its threshold, a tenth of the club's length, are the app's own; no study of this comparison was found."
        static let trackUnseen = "The app sees the route in the picture. Movement toward or away from the camera isn't measured, and nor is the path at impact."
        static let ownRuleEvidence = "Evidence: the app's own rule, no study found."
        // Card 5: under the shaft line
        static let underShaftAnswer = "Coaches disagree. Some teach that coming down under the shaft line is too far inside; others teach coming down a little under it as the aim. No study tests either view, so the app reports it as a fact, not a fault."
        static let underShaftBall = "What the ball does decides it: a straight ball or a gentle draw needs no change; a push or a hook is worth a closer look."
        static let coachesEvidence = "Evidence: coaches' views, no study found."
        // Card 6: the checks from behind not made
        static let checksAnswer = "Not for your swing. These checks need a video from behind, with the club head seen on the way down."
        static let checksUnmeasured = "Nothing about the club's route was measured on this swing, so the app can't say whether it came over the top."
        static let filmBehind = "Place the phone behind your hands, looking down the target line, at about hip height and about 3 metres away, with the whole swing in the picture. Keep the same place each session, so your swings compare with each other."
        // Card 7: the club left the picture
        static let phonePlace = "Not for your swing: it's about where the phone stood."
        static let routeUnmeasured = "Nothing about the club's route was measured on this swing."
        /// The app's own swing thought for a club cut off by the picture (`SwingCoaching.written`)
        static let movePhone = "Move the phone back or lower so the whole swing fits."
        // Card 8: progress on the training focus
        static let session = "How you hit it during a session is a poor guide to what you've learned: results can dip before they improve. Look at the first swings of your next session."
        // Card 9: nothing stands out
        static let keepUnseen = "The app measures tempo and, from behind, the club's route. It doesn't see the club face, where the ball went, where it was struck, or your body in 3D."
    }
}
