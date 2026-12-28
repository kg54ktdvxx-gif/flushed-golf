// MARK: - MeasurementCardsTests.swift

// FlushedGolf - The measurement cards (the owner approved the wording on 6 Dec 2026): which card
// sits beside which measurement, that every sentence the app shows is one the owner approved, and
// that an App Store build shows none a golf coach hasn't reviewed (the review gate, 7 Dec 2026)

@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Measurement cards")
struct MeasurementCardsTests {
    /// The approved sentences, word for word as the owner saw them on 6 Dec 2026
    /// (Docs/Research/GolfKnowledge_2026-12/15_MEASUREMENT_CARDS.md), plus the evidence labels in
    /// the library's plain words. Changing one here needs the owner's word.
    static let approved: Set<String> = [
        "Not by itself. The usual range, 2½:1 to 4:1 (2:1 to 3½:1 for a wedge), is the app's own yardstick, set from one golfer's swings, not a standard from a study.",
        "Not on that ground alone. The app's range is its own yardstick, not a standard, and in the one peer-reviewed study club golfers averaged about 2.2:1, which the app would call quick. No study has shown that moving your tempo toward 3:1 improves your strike or your score.",
        "Tempo is most useful for seeing whether your timing stays steady from swing to swing.",
        "Tempo describes timing. It isn't a grade, and it says nothing about where the club or the ball went.",
        "Where the start of the swing is placed changes the figure. The app's own figure repeats to about 0.4, so a few tenths between two swings may be measurement, not a change in your swing.",
        "The 3:1 figure for tour players comes from a small unreviewed study and a book.",
        "Timing from phone video at 240 frames a second agreed with 3D motion capture in the one study that checked it.",
        "It trains a steady rhythm; whether 3:1 is the right one for you hasn't been tested.",
        "Not for your swing. This is about the video: the app gives a tempo only when it sees the club start back.",
        "Nothing about your timing was measured on this swing; that is not the same as finding nothing to work on.",
        "Fit the whole swing in the picture, club head included, with the club seen at rest before it starts back. From behind, place the phone behind your hands, looking down the target line, at about hip height and about 3 metres away.",
        "It can be. Coaches widely call a club that comes down above that line over the top. The app calls it when the club head is above the line for at least half of that stretch; that half-way rule is the app's own.",
        "It makes a path across the ball at impact more likely, not certain.",
        "The app sees the club's route in the picture, not the club face or its path at impact. Filmed from behind, the in-and-out movement runs toward and away from the camera, which one camera can't measure.",
        "In one study of 52 golfers, the downswing's plane explained only about a quarter of the variation in path at impact.",
        "Not on its own. It is what the video showed: on the way down the club head was further out than on the way back, at the same heights. By itself it doesn't explain what the ball did.",
        "The measure and its threshold, a tenth of the club's length, are the app's own; no study of this comparison was found.",
        "The app sees the route in the picture. Movement toward or away from the camera isn't measured, and nor is the path at impact.",
        "Coaches disagree. Some teach that coming down under the shaft line is too far inside; others teach coming down a little under it as the aim. No study tests either view, so the app reports it as a fact, not a fault.",
        "What the ball does decides it: a straight ball or a gentle draw needs no change; a push or a hook is worth a closer look.",
        "Not for your swing. These checks need a video from behind, with the club head seen on the way down.",
        "Nothing about the club's route was measured on this swing, so the app can't say whether it came over the top.",
        "Place the phone behind your hands, looking down the target line, at about hip height and about 3 metres away, with the whole swing in the picture. Keep the same place each session, so your swings compare with each other.",
        "Not for your swing: it's about where the phone stood.",
        "Nothing about the club's route was measured on this swing.",
        "How you hit it during a session is a poor guide to what you've learned: results can dip before they improve. Look at the first swings of your next session.",
        "The app measures tempo and, from behind, the club's route. It doesn't see the club face, where the ball went, where it was struck, or your body in 3D.",
        // The app's own swing thought for a club cut off by the picture, approved before
        "Move the phone back or lower so the whole swing fits.",
        // The evidence labels
        "Evidence: the range is the app's own rule, no study found; the club golfers' figure is peer-reviewed research, limited evidence.",
        "Evidence: calling it over the top is coaches' views, no study found; what one camera can't measure is physics, moderate evidence.",
        "Evidence: the app's own rule, no study found.",
        "Evidence: coaches' views, no study found.",
    ]

    private func tempo(_ ratio: Double) -> SwingObservations.Tempo {
        SwingObservations.Tempo(ratio: ratio, backswing: 0.75, downswing: 0.75 / ratio)
    }

    /// A card's sentences, each on its own: a shown answer can hold two approved sentences
    private func sentences(_ card: MeasurementCard?) -> [String] {
        guard let card else { return [] }
        return [card.problem, card.film, card.evidence].compactMap(\.self) + card.limits
    }

    /// Every card that can be shown, on swings of every kind
    private var everySwing: [SwingObservations] {
        var swings: [SwingObservations] = []
        for ratio in [2.0, 3.0, 4.5] {
            swings.append(SwingObservations(tempo: tempo(ratio)))
        }
        for track in [SwingObservations.Track.above, .same, .below] {
            for zone in [SwingObservations.Zone.aboveShoulderLine, .betweenLines, .belowShaftLine] {
                for share in [0.4, 0.8] {
                    swings.append(SwingObservations(
                        tempo: tempo(3), path: .init(track: track, offset: track == .above ? 0.2 : 0),
                        plane: .init(zone: zone, share: share)
                    ))
                }
            }
        }
        for missing in [SwingObservations.Missing.faceOn, .viewUnknown, .noHands, .noShoulder, .tooFewPoints, .clubLeftPicture] {
            swings.append(SwingObservations(tempo: tempo(3), pathMissing: missing, planeMissing: missing))
            swings.append(SwingObservations(path: .init(track: .same, offset: 0), planeMissing: missing, startNotSeen: true))
        }
        swings.append(SwingObservations(pathMissing: .clubLeftPicture, planeMissing: .clubLeftPicture, leaving: .cutOff([.left])))
        swings.append(SwingObservations(
            tempo: tempo(3), path: .init(track: .same, offset: 0), planeMissing: .clubLeftPicture, leaving: .toTheEdge([.right])
        ))
        return swings
    }

    @Test("Every sentence the app shows is one the owner approved")
    func onlyApprovedSentences() {
        var shown: [String] = []
        for observations in everySwing {
            shown += sentences(MeasurementCards.tempo(observations, for: .owner))
            shown += MeasurementCards.measuredLines(observations, for: .owner).flatMap { sentences($0.card) }
            shown += MeasurementCards.notes(observations, for: .owner).flatMap { sentences($0.card) }
            shown += sentences(MeasurementCards.work(SwingCoaching.written(for: observations), for: .owner))
        }
        shown += SwingDrill.allCases.compactMap { MeasurementCards.drillNote($0, for: .owner) }
        shown += [MeasurementCards.sessionNote(for: .owner)].compactMap(\.self)
        // A shown answer may join approved sentences with one space: split it where they meet
        let pieces = shown.flatMap(Self.split)
        for piece in pieces {
            #expect(Self.approved.contains(piece), "not approved: \(piece)")
        }
        #expect(!shown.isEmpty)
    }

    /// An answer made of approved sentences joined by spaces, back into those sentences; what is
    /// left over stays, and fails
    static func split(_ text: String) -> [String] {
        var rest = text
        var found: [String] = []
        while !rest.isEmpty {
            guard let first = approved.filter({ rest.hasPrefix($0) }).max(by: { $0.count < $1.count }) else { return found + [rest] }
            found.append(first)
            rest = String(rest.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        }
        return found
    }

    @Test("Tempo: the answer follows the band, and the rest is behind the tap")
    func tempoCard() throws {
        let usual = try #require(MeasurementCards.tempo(SwingObservations(tempo: tempo(3)), for: .owner))
        #expect(usual.problem?.hasPrefix("Not by itself.") == true)
        #expect(usual.problem?.hasSuffix("from swing to swing.") == true)
        #expect(usual.limits.count == 4)
        #expect(usual.evidence != nil)
        let quick = try #require(MeasurementCards.tempo(SwingObservations(tempo: tempo(2)), for: .owner))
        #expect(quick.problem?.hasPrefix("Not on that ground alone.") == true)
        let slow = try #require(MeasurementCards.tempo(SwingObservations(tempo: tempo(4.5)), for: .owner))
        #expect(slow.problem?.hasPrefix("Not on that ground alone.") == true)
        #expect(MeasurementCards.tempo(SwingObservations(), for: .owner) == nil, "no tempo, no tempo card")
    }

    @Test("The checks from behind: each card beside its own line, only where it applies")
    func behindCards() {
        let over = SwingObservations(
            tempo: tempo(3), path: .init(track: .above, offset: 0.2), plane: .init(zone: .aboveShoulderLine, share: 0.8)
        )
        let lines = MeasurementCards.measuredLines(over, for: .owner)
        #expect(lines.map(\.text) == Array(SwingCoaching.facts(over).dropFirst()), "the same lines as the sheet showed")
        #expect(lines.map { $0.card?.key } == [.downAboveBack, .overTheTop])

        // Above the line for under half the way is not called over the top, so it has no card
        let notCalled = SwingObservations(plane: .init(zone: .aboveShoulderLine, share: 0.4))
        #expect(MeasurementCards.measuredLines(notCalled, for: .owner).map { $0.card?.key } == [nil])
        // Under the shaft line for at least half the way: a fact with its own card
        let under = SwingObservations(path: .init(track: .same, offset: 0), plane: .init(zone: .belowShaftLine, share: 0.6))
        #expect(MeasurementCards.measuredLines(under, for: .owner).map { $0.card?.key } == [nil, .underShaftLine])
        #expect(MeasurementCards.measuredLines(SwingObservations(plane: .init(zone: .belowShaftLine, share: 0.45)), for: .owner).map { $0.card?.key } == [nil])
        #expect(MeasurementCards.measuredLines(SwingObservations(plane: .init(zone: .betweenLines, share: 0.9)), for: .owner).map { $0.card?.key } == [nil])
    }

    @Test("What wasn't measured: why, and how to film it")
    func missingCards() throws {
        // Filmed face on: no route at all, so it says so
        let faceOn = SwingObservations(tempo: tempo(3), pathMissing: .faceOn, planeMissing: .faceOn)
        let note = try #require(MeasurementCards.notes(faceOn, for: .owner).first)
        #expect(note.text == SwingCoaching.missingNote(faceOn))
        #expect(note.card?.key == .checksMissing)
        #expect(note.card?.film?.hasPrefix("Place the phone behind your hands") == true)
        #expect(note.card?.limits == [MeasurementCards.Words.checksUnmeasured.text])
        #expect(note.card?.problem != nil && !note.asksCameraView)

        // The view wasn't recognised: the line asks which it was, with no "Is it a problem?" under it
        let unknown = SwingObservations(tempo: tempo(3), pathMissing: .viewUnknown, planeMissing: .viewUnknown)
        let asks = try #require(MeasurementCards.notes(unknown, for: .owner).first)
        #expect(asks.asksCameraView)
        #expect(asks.card?.problem == nil)
        #expect(asks.card?.film?.hasPrefix("Place the phone behind your hands") == true)

        // Too few points: filmed from behind already, so the film advice is the app's own line, not where to put the phone
        let tooFew = SwingObservations(tempo: tempo(3), pathMissing: .tooFewPoints, planeMissing: .tooFewPoints)
        let tooFewNote = try #require(MeasurementCards.notes(tooFew, for: .owner).first)
        #expect(tooFewNote.card?.key == .checksMissing)
        #expect(tooFewNote.card?.film == nil)
        #expect(tooFewNote.text.contains("240 frames a second"))
        let tooFewPlane = SwingObservations(tempo: tempo(3), path: .init(track: .same, offset: 0), planeMissing: .tooFewPoints)
        #expect(MeasurementCards.notes(tooFewPlane, for: .owner).first?.card?.film == nil)

        // The track was measured and only the plane lines weren't: it never says nothing of the route was
        let noShoulder = SwingObservations(tempo: tempo(3), path: .init(track: .same, offset: 0), planeMissing: .noShoulder)
        #expect(MeasurementCards.notes(noShoulder, for: .owner).first?.card?.limits == [])

        // No tempo because the start wasn't seen
        let unseen = SwingObservations(path: .init(track: .same, offset: 0), startNotSeen: true)
        let tempoNote = try #require(MeasurementCards.notes(unseen, for: .owner).first)
        #expect(tempoNote.card?.key == .tempoMissing)
        #expect(tempoNote.card?.film?.hasPrefix("Fit the whole swing in the picture") == true)

        // Everything measured: no notes at all
        #expect(MeasurementCards.notes(SwingObservations(tempo: tempo(3)), for: .owner).isEmpty)
    }

    @Test("The club and the picture: cut off in the thing to work on, gone to the edge beside its note")
    func pictureCards() throws {
        let cutOff = SwingObservations(pathMissing: .clubLeftPicture, planeMissing: .clubLeftPicture, leaving: .cutOff([.left]))
        let written = SwingCoaching.written(for: cutOff)
        #expect(written.focus == .clubLeftPicture)
        let work = try #require(MeasurementCards.work(written, for: .owner))
        #expect(work.key == .clubLeftPicture)
        #expect(work.problem == MeasurementCards.Words.phonePlace.text)
        #expect(MeasurementCards.notes(cutOff, for: .owner).allSatisfy { $0.card == nil }, "not said twice")

        let edge = SwingObservations(
            tempo: tempo(3), path: .init(track: .same, offset: 0), planeMissing: .clubLeftPicture, leaving: .toTheEdge([.right])
        )
        let card = try #require(MeasurementCards.notes(edge, for: .owner).compactMap(\.card).first)
        #expect(card.key == .clubLeftPicture)
        #expect(card.limits.isEmpty, "the track was measured")
        #expect(card.film?.hasPrefix("Move the phone back or lower") == true)
    }

    @Test("Nothing stands out: what the app can't see, behind the tap")
    func keepCard() throws {
        let keep = SwingCoaching.written(for: SwingObservations(tempo: tempo(3), path: .init(track: .same, offset: 0)))
        #expect(keep.focus == .keep)
        let card = try #require(MeasurementCards.work(keep, for: .owner))
        #expect(card.problem == nil, "the app's own sentence already says it")
        #expect(card.limits == [MeasurementCards.Words.keepUnseen.text])
        let over = SwingCoaching.written(for: SwingObservations(plane: .init(zone: .aboveShoulderLine, share: 0.8)))
        #expect(MeasurementCards.work(over, for: .owner) == nil, "the other cards sit beside their measurements")
    }

    @Test("Only the tempo drills carry the untested-target line")
    func drillNotes() {
        #expect(MeasurementCards.drillNote(.tempoTrainer, for: .owner) == MeasurementCards.Words.tempoDrill.text)
        #expect(MeasurementCards.drillNote(.countIt, for: .owner) == MeasurementCards.Words.tempoDrill.text)
        for drill in [SwingDrill.headcoverOutside, .pumpDrill, .headcoverInside, .feetTogether] {
            #expect(MeasurementCards.drillNote(drill, for: .owner) == nil)
        }
    }

    // MARK: - The review gate (Docs/COACH_PLAN_2026-12-07.md, stage 0; the owner, 7 Dec 2026)

    /// Every card and line from here that a build for `audience` shows, on swings of every kind
    private func everything(for audience: CoachAudience) -> (cards: [MeasurementCard], lines: [String]) {
        var cards: [MeasurementCard] = []
        for observations in everySwing {
            cards += [MeasurementCards.tempo(observations, for: audience)].compactMap(\.self)
            cards += MeasurementCards.measuredLines(observations, for: audience).compactMap(\.card)
            cards += MeasurementCards.notes(observations, for: audience).compactMap(\.card)
            cards += [MeasurementCards.work(SwingCoaching.written(for: observations), for: audience)].compactMap(\.self)
        }
        let lines = SwingDrill.allCases.compactMap { MeasurementCards.drillNote($0, for: audience) }
            + [MeasurementCards.sessionNote(for: audience)].compactMap(\.self)
        return (cards, lines)
    }

    @Test("An App Store build shows no sentence a golf coach hasn't reviewed, and keeps 1.0.7's lines")
    func appStoreShowsOnlyReviewed() {
        let reviewed = Set(MeasurementCards.Words.all.filter(\.isReviewed).map(\.text))
        let (cards, lines) = everything(for: .everyone)
        for piece in (cards.flatMap(sentences) + lines).flatMap(Self.split) {
            #expect(reviewed.contains(piece), "shown to App Store users before a coach's review: \(piece)")
        }
        #expect(cards.allSatisfy { !$0.awaitingReview })
        #expect(!MeasurementCards.focusAwaitsReview(drills: SwingDrill.allCases, for: .everyone))
        for observations in everySwing {
            #expect(!MeasurementCards.sheetAwaitsReview(observations, for: .everyone))
            // The measured lines and the notes are the app's own, on the App Store since 1.0.7: only their cards go
            #expect(MeasurementCards.measuredLines(observations, for: .everyone).map(\.text)
                == MeasurementCards.measuredLines(observations, for: .owner).map(\.text))
            #expect(MeasurementCards.notes(observations, for: .everyone).map(\.text)
                == MeasurementCards.notes(observations, for: .owner).map(\.text))
        }
    }

    @Test("The owner's builds show every card, each marked as awaiting the review")
    func ownerSeesThePreview() {
        let (cards, lines) = everything(for: .owner)
        #expect(Set(cards.map(\.key)).count == 8, "every kind of card")
        #expect(!lines.isEmpty)
        #expect(cards.allSatisfy { $0.awaitingReview }, "nothing is reviewed yet")
        #expect(MeasurementCards.focusAwaitsReview(drills: [], for: .owner), "the session note")
        for observations in everySwing {
            let written = SwingCoaching.written(for: observations)
            let shows = MeasurementCards.tempo(observations, for: .owner) != nil
                || MeasurementCards.work(written, for: .owner) != nil
                || MeasurementCards.measuredLines(observations, for: .owner).contains { $0.card != nil }
                || MeasurementCards.notes(observations, for: .owner).contains { $0.card != nil }
                || written.drills.contains { MeasurementCards.drillNote($0, for: .owner) != nil }
            #expect(MeasurementCards.sheetAwaitsReview(observations, for: .owner) == shows)
        }
    }

    @Test("Every sentence is one the owner approved, and none claims a review before the register exists")
    func reviewState() {
        let texts = MeasurementCards.Words.all.map(\.text)
        #expect(Set(texts) == Self.approved, "the app's sentences and the approved list differ")
        #expect(texts.count == Set(texts).count)
        // The coach's review writes a register: reviewer, date, verdict and reason for each sentence
        // (the plan's stage 5). Until it exists no sentence may claim a review; when the first does,
        // check its entry against the register here.
        #expect(MeasurementCards.Words.all.allSatisfy { !$0.isReviewed })
    }

    @Test("A reviewed sentence reaches everyone; one only approved reaches the owner's builds")
    func sentenceGate() {
        let approved = CoachSentence("approved", .approvedByOwner("6 Dec 2026"))
        let reviewed = CoachSentence("reviewed", .reviewedByCoach("register entry"))
        #expect(approved.isShown(to: .owner))
        #expect(!approved.isShown(to: .everyone))
        #expect(reviewed.isShown(to: .owner))
        #expect(reviewed.isShown(to: .everyone))
    }
}
