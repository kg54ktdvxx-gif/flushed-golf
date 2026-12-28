// MARK: - SessionReadoutTests.swift

// FlushedGolf - The session readout (stage 2 of the coach plan, decision C7, 8 Dec 2026): what is
// counted, that one thing only is named, why swings weren't checked, tempo as a spread within one
// view, and that every sentence is gated and word for word as the owner approved or was shown it

@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Session readout")
struct SessionReadoutTests {
    typealias Swing = SessionReadout.Swing

    /// A swing checked from behind: in the lines unless a fault is given
    static func behind(
        tempo: Double? = 3, fault: SwingObservations.Zone? = nil, track: SwingObservations.Track? = .same, plane: Bool = true
    ) -> Swing {
        .measured(RepMeasure(tempoRatio: tempo, planeChecked: plane, planeFault: fault, track: track), view: .downTheLine)
    }

    /// A swing not checked from behind, for a reason
    static func unchecked(_ reason: SwingObservations.Missing, tempo: Double? = 3, view: DetectedCameraView = .downTheLine) -> Swing {
        .measured(RepMeasure(tempoRatio: tempo, notChecked: reason), view: view)
    }

    static func read(_ swings: [Swing], focus: CoachingNote.Focus? = nil) -> SessionReadout.Result {
        SessionReadout.read(swings, focus: focus)
    }

    // MARK: What stood out

    @Test("S1: over the top is counted against the swings whose plane lines were checked")
    func overTheTop() {
        let swings = Array(repeating: Self.behind(fault: .aboveShoulderLine), count: 4) + Array(repeating: Self.behind(), count: 5)
            + [Self.behind(plane: false), Self.unchecked(.tooFewPoints)]
        let result = Self.read(swings)
        #expect(result.stoodOut?.text == "Over the top on 4 of 9 swings checked from behind.")
        #expect(result.stoodOutFocus == .overTheTop)
    }

    @Test("One thing only: with two things seen, the one that came up most; over the top on a tie")
    func oneThingOnly() {
        let top = Self.behind(fault: .aboveShoulderLine)
        let above = Self.behind(track: .above)
        #expect(Self.read([top, above, above]).stoodOutFocus == .downAboveBack)
        #expect(Self.read([top, above, above]).stoodOut?.text == "The club came down above the way it went back on 2 of 3 swings checked from behind.")
        #expect(Self.read([top, above, top, above]).stoodOutFocus == .overTheTop)
        // A swing over the top that also came down above the way back is one swing, counted once, as its own screen names it
        let both = Self.behind(fault: .aboveShoulderLine, track: .above)
        #expect(Self.read([both, both, above]).stoodOut?.text == "Over the top on 2 of 3 swings checked from behind.")
    }

    @Test("S2: nothing stood out, on the swings checked")
    func nothingStoodOut() {
        let swings = Array(repeating: Self.behind(), count: 9) + [Self.unchecked(.faceOn, view: .faceOn)]
        #expect(Self.read(swings).stoodOut?.text == "Nothing measured stood out on the 9 swings checked.")
        #expect(Self.read(swings).stoodOutFocus == nil)
        #expect(Self.read(Array(repeating: Self.behind(), count: 3)).stoodOut?.text == "Nothing measured stood out on the 3 swings checked.")
    }

    @Test("Under the shaft line and a quick tempo are not what stood out: the first is not a fault, the second has its own line")
    func notAFault() {
        let swings = [Self.behind(tempo: 1.5, fault: .belowShaftLine), Self.behind(tempo: 1.5, track: .below), Self.behind(tempo: 1.5)]
        #expect(Self.read(swings).stoodOut?.text == "Nothing measured stood out on the 3 swings checked.")
    }

    @Test("With no swing checked from behind, nothing is said to have stood out or not")
    func noneChecked() {
        let result = Self.read([Self.unchecked(.faceOn, view: .faceOn), .noSwing, .analysing])
        #expect(result.stoodOut == nil)
        #expect(result.stoodOutFocus == nil)
    }

    @Test("A count made from fewer than three swings is not spoken of: neither what stood out, nor that nothing did, nor the focus's tally")
    func tooFewToSpeakOf() {
        // The owner's session of 28 Nov 2026: 70 swings, the track checked on two, above on one
        let session = [Self.behind(track: .above, plane: false), Self.behind(track: .below, plane: false)]
            + Array(repeating: Self.unchecked(.tooFewPoints), count: 68)
        let result = Self.read(session, focus: .downAboveBack)
        #expect(result.stoodOut == nil)
        #expect(result.stoodOutFocus == nil)
        #expect(result.focus == nil)
        #expect(Self.read([Self.behind(), Self.behind()]).stoodOut == nil)
        // Over the top on the one swing whose plane was checked, the track on four: the fault is
        // not named from one swing, and "nothing stood out" would be untrue
        let thin = [Self.behind(fault: .aboveShoulderLine)] + Array(repeating: Self.behind(plane: false), count: 4)
        #expect(Self.read(thin).stoodOut == nil)
        // Three is enough
        let three = [Self.behind(fault: .aboveShoulderLine), Self.behind(), Self.behind()]
        #expect(Self.read(three).stoodOut?.text.contains("1 of 3") == true)
        #expect(Self.read(three, focus: .overTheTop).focus == SessionReadout.Tally(met: 2, judged: 3))
    }

    @Test("Swings already filmed from behind are not answered with how to film from behind")
    func noFilmingAdviceFromBehind() {
        let behind = Array(repeating: Self.unchecked(.tooFewPoints), count: 5)
        #expect(Self.read(behind).notChecked != nil)
        #expect(Self.read(behind).howToFilm == nil)
        #expect(Self.read(behind).nextTime?.text == "Film from the same place next time, so your swings compare with each other.")
        #expect(Self.read([Self.unchecked(.noHands), Self.unchecked(.noHands)]).howToFilm == nil)
        // Filmed face on, the line stands; and the club leaving the picture keeps its own line
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)]).howToFilm == MeasurementCards.Words.filmBehind)
        #expect(Self.read([Self.unchecked(.noHands, view: .unknown), Self.unchecked(.noHands, view: .unknown), Self.unchecked(.noHands)]).howToFilm == MeasurementCards.Words.filmBehind)
        #expect(Self.read(Array(repeating: Self.unchecked(.clubLeftPicture), count: 2)).howToFilm == MeasurementCards.Words.movePhone)
    }

    @Test("Swings filmed below 240 frames a second that had too little to check are counted as that, with no line on filming")
    func tooFewFrames() {
        func swing(at240: Bool?) -> Swing {
            .measured(RepMeasure(tempoRatio: 3, notChecked: .tooFewPoints, filmedAt240: at240), view: .downTheLine)
        }
        let hot = Self.read(Array(repeating: swing(at240: false), count: 4))
        #expect(hot.notChecked?.text == "4 swings weren't checked from behind: they were filmed at fewer than 240 frames a second, too few to check.")
        #expect(hot.notChecked?.review == .draft)
        #expect(hot.howToFilm == nil)
        #expect(Self.read([swing(at240: false)]).notChecked?.text == "1 swing wasn't checked from behind: it was filmed at fewer than 240 frames a second, too few to check.")
        // At 240, and where the rate isn't known, the reason stays the head not being seen
        #expect(Self.read([swing(at240: true)]).notChecked?.text == "1 swing wasn't checked from behind: the club head wasn't seen on enough of the way down.")
        #expect(Self.read([swing(at240: nil)]).notChecked?.text == "1 swing wasn't checked from behind: the club head wasn't seen on enough of the way down.")
        // Another reason on a swing filmed below 240 is not changed
        let faceOn = Swing.measured(RepMeasure(notChecked: .faceOn, filmedAt240: false), view: .faceOn)
        #expect(Self.read([faceOn]).notChecked?.text == "1 swing wasn't checked from behind: it was filmed face on.")
    }

    // MARK: What wasn't checked

    @Test("S3: the swings not checked from behind, with their reason and the card's line on filming")
    func notChecked() {
        let swings = Array(repeating: Self.unchecked(.tooFewPoints), count: 3) + Array(repeating: Self.behind(), count: 6)
        let result = Self.read(swings)
        #expect(result.notChecked?.text == "3 swings weren't checked from behind: the club head wasn't seen on enough of the way down.")
        #expect(result.howToFilm == nil)
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)]).howToFilm == MeasurementCards.Words.filmBehind)
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)]).notChecked?.text == "1 swing wasn't checked from behind: it was filmed face on.")
        #expect(Self.read([Self.behind()]).notChecked == nil)
        #expect(Self.read([Self.behind()]).howToFilm == nil)
    }

    @Test("With more than one reason the commonest is named as the commonest; a video with no swing found is counted")
    func theCommonestReason() {
        let swings: [Swing] = [Self.unchecked(.clubLeftPicture), Self.unchecked(.clubLeftPicture), .noSwing, Self.behind()]
        let result = Self.read(swings)
        #expect(result.notChecked?.text == "3 swings weren't checked from behind, most often because the club head left the picture.")
        #expect(result.howToFilm == MeasurementCards.Words.movePhone)
        let none = Self.read([.noSwing, .noSwing])
        #expect(none.notChecked?.text == "2 swings weren't checked from behind: no swing was found in the video.")
        #expect(none.howToFilm == MeasurementCards.Words.filmStart)
    }

    @Test("A swing checked for its track but not its plane was checked from behind")
    func halfChecked() {
        #expect(Self.read([Self.behind(plane: false)]).notChecked == nil)
    }

    @Test("A measure saved without its reason is counted, and no reason is made up")
    func noReasonStored() {
        let old = Swing.measured(RepMeasure(tempoRatio: 3), view: .downTheLine)
        #expect(Self.read([old, old]).notChecked?.text == "2 swings weren't checked from behind.")
        #expect(Self.read([old, old]).howToFilm == nil)
    }

    // MARK: Tempo

    @Test("S4: tempo as the half-point step that holds the most swings")
    func tempoSpread() {
        let ratios: [Double] = [3.0, 3.1, 2.9, 3.4, 3.5, 3.6, 3.2, 3.0, 2.4, 4.2]
        let result = Self.read(ratios.map { Self.behind(tempo: $0) })
        #expect(result.tempo?.text == "Tempo: 8 of 10 swings between 3:1 and 3½:1.")
        #expect(Self.read([Self.behind(tempo: 3), Self.behind(tempo: 3)]).tempo?.text == "Tempo: 2 of 2 swings between 3:1 and 3½:1.")
    }

    @Test("One tempo is not a spread, and a swing with no tempo is not counted")
    func tempoNeedsTwo() {
        #expect(Self.read([Self.behind(tempo: 3), Self.behind(tempo: nil)]).tempo == nil)
        #expect(Self.read([Self.behind(tempo: 3), Self.behind(tempo: 3.1), Self.behind(tempo: nil)]).tempo?.text == "Tempo: 2 of 2 swings between 3:1 and 3½:1.")
    }

    @Test("Filmed from both views, tempo is counted in the view with more swings, and the view is named")
    func tempoOneView() {
        let faceOn = Self.unchecked(.faceOn, tempo: 5, view: .faceOn)
        let swings = [Self.behind(tempo: 3), Self.behind(tempo: 3.4), Self.behind(tempo: 3.1), faceOn, faceOn]
        #expect(Self.read(swings).tempo?.text == "Tempo: 3 of 3 swings filmed from behind between 3:1 and 3½:1.")
    }

    // MARK: The focus, next time, still analysing

    @Test("The focus's tally counts the swings it could be judged on; none without a focus")
    func focusTally() {
        let swings = Array(repeating: Self.behind(), count: 7) + Array(repeating: Self.behind(fault: .aboveShoulderLine), count: 2) + [Self.unchecked(.tooFewPoints)]
        #expect(Self.read(swings, focus: .overTheTop).focus == SessionReadout.Tally(met: 7, judged: 9))
        #expect(Self.read(swings).focus == nil)
        #expect(Self.read([Self.unchecked(.tooFewPoints, tempo: nil)], focus: .overTheTop).focus == nil)
    }

    @Test("S5 and S6: the line for next time, by whether a focus is set")
    func nextTime() {
        #expect(Self.read([Self.behind()], focus: .tempoQuick).nextTime?.text
            == "Next session, start with five swings on your focus before anything else: the first swings show what has stuck.")
        #expect(Self.read([Self.behind()]).nextTime?.text == "Film from the same place next time, so your swings compare with each other.")
        // The card's line on filming from behind ends with the same advice: it is not said twice
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)]).howToFilm == MeasurementCards.Words.filmBehind)
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)]).nextTime == nil)
        #expect(Self.read([Self.unchecked(.faceOn, view: .faceOn)], focus: .overTheTop).nextTime != nil)
        // A view that wasn't recognised is answered on the swing's own screen, not by filming differently
        #expect(Self.read([Self.unchecked(.viewUnknown)]).howToFilm == nil)
        #expect(Self.read([Self.unchecked(.viewUnknown)]).nextTime != nil)
    }

    @Test("S7: swings still being analysed are counted and are in no other count")
    func stillAnalysing() {
        let result = Self.read([.analysing, .analysing, Self.behind(), Self.behind(), Self.behind()])
        #expect(result.stillAnalysing?.text == "2 swings are still being analysed. This fills in as they finish.")
        #expect(result.swings == 5)
        #expect(result.analysed == 3)
        #expect(result.stoodOut?.text == "Nothing measured stood out on the 3 swings checked.")
        #expect(result.notChecked == nil)
        #expect(Self.read([.analysing]).stillAnalysing?.text == "1 swing is still being analysed. This fills in as it finishes.")
        #expect(Self.read([Self.behind()]).stillAnalysing == nil)
    }

    // MARK: The gate and the limits

    /// Every kind of session: each swing kind alone, in pairs, and with and without a focus
    static var sessions: [(swings: [Swing], focus: CoachingNote.Focus?)] {
        var kinds: [Swing] = [.analysing, .noSwing, behind(), behind(fault: .aboveShoulderLine), behind(track: .above), behind(tempo: nil, plane: false)]
        for reason in [SwingObservations.Missing.faceOn, .viewUnknown, .noHands, .noShoulder, .tooFewPoints, .clubLeftPicture] {
            kinds.append(unchecked(reason, view: reason == .faceOn ? .faceOn : .downTheLine))
        }
        kinds.append(.measured(RepMeasure(tempoRatio: 3), view: .unknown))
        var sessions: [(swings: [Swing], focus: CoachingNote.Focus?)] = []
        for focus in [nil, CoachingNote.Focus.overTheTop, .tempoQuick] {
            for first in kinds {
                sessions.append(([first], focus))
                for second in kinds { sessions.append(([first, first, second], focus)) }
            }
        }
        return sessions
    }

    @Test("App Store builds show none of it until a golf coach has reviewed it; the owner's builds show all")
    func theSentencesAreGated() {
        for session in Self.sessions {
            let result = SessionReadout.read(session.swings, focus: session.focus)
            #expect(result.sentences(for: .everyone).isEmpty)
            #expect(!result.sentences(for: .owner).isEmpty)
        }
    }

    @Test("No sentence promises a result or a time, names the ball or the face, or gives a figure the app didn't count")
    func theLimits() {
        let banned = ["will fix", "will cure", "guarantee", "in two weeks", "in a week", "ball", "club face", "clubface", "the face", "slice", "hook", "pain", "injur"]
        var seen: Set<String> = []
        for session in Self.sessions {
            let result = SessionReadout.read(session.swings, focus: session.focus)
            // The cards' own lines on filming were approved with the cards and are checked there
            for sentence in result.sentences(for: .owner) where sentence != result.howToFilm {
                seen.insert(sentence.text)
                for word in banned {
                    #expect(!sentence.text.lowercased().contains(word), "\(sentence.text)")
                }
            }
        }
        // Each form came up: the approved seven and the drafts
        #expect(seen.contains { $0.hasPrefix("Over the top on ") })
        #expect(seen.contains { $0.hasPrefix("The club came down above") })
        #expect(seen.contains { $0.hasPrefix("Nothing measured stood out") })
        #expect(seen.contains { $0.contains("most often because") })
        #expect(seen.contains { $0.hasPrefix("Tempo: ") })
    }

    @Test("Which forms the owner approved on 8 Dec 2026, and which are drafts they have yet to read")
    func approvedAndDrafts() {
        let approved = CoachSentence.Review.approvedByOwner("8 Dec 2026")
        #expect(SessionReadout.Words.overTheTop(4, of: 9).review == approved)
        #expect(SessionReadout.Words.nothingStoodOut(9).review == approved)
        #expect(SessionReadout.Words.notChecked(3, reason: .tooFewPoints, shared: true).review == approved)
        #expect(SessionReadout.Words.tempo(8, of: 10, lowHalves: 6, view: nil).review == approved)
        #expect(SessionReadout.Words.nextWithFocus.review == approved)
        #expect(SessionReadout.Words.nextWithoutFocus.review == approved)
        #expect(SessionReadout.Words.stillAnalysing(2).review == approved)

        #expect(SessionReadout.Words.aboveBack(2, of: 3).review == .draft)
        #expect(SessionReadout.Words.notChecked(3, reason: .faceOn, shared: true).review == .draft)
        #expect(SessionReadout.Words.notChecked(3, reason: .tooFewPoints, shared: false).review == .draft)
        #expect(SessionReadout.Words.notChecked(3, reason: nil, shared: false).review == .draft)
        #expect(SessionReadout.Words.tempo(3, of: 3, lowHalves: 6, view: .downTheLine).review == .draft)
    }

    @Test("A measure saved before the reason was stored still reads, and the reason is saved and read back")
    func theMeasureIsReadBack() throws {
        let old = #"{"tempoRatio":3,"planeChecked":false}"#
        #expect(try JSONDecoder().decode(RepMeasure.self, from: Data(old.utf8)).notChecked == nil)
        let measure = RepMeasure(tempoRatio: 3, notChecked: .clubLeftPicture)
        #expect(try JSONDecoder().decode(RepMeasure.self, from: JSONEncoder().encode(measure)) == measure)
    }
}
