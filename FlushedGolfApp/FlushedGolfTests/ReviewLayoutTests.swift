// MARK: - ReviewLayoutTests.swift

// FlushedGolf - The redesigned review screen's arithmetic (redesign R2, 19 Nov 2026): where the
// video sits for a sheet height, the tempo bars, the path's parts, and the resting summary.

import CoreGraphics
@testable import FlushedGolf
@testable import FlushedGolfCore
import XCTest

final class ReviewLayoutTests: XCTestCase {
    /// iPhone 18 Pro, in points
    private let phone = CGSize(width: 402, height: 874)
    /// The home indicator's strip, which a sheet's height sits above
    private let bottomInset: CGFloat = 34
    private var restTop: CGFloat { phone.height - ReviewLayout.restSheetHeight - bottomInset }
    private let portrait: CGFloat = 9.0 / 16.0

    // MARK: The video

    func testAPortraitSwingFillsTheWidthAtRest() {
        let frame = ReviewLayout.videoFrame(container: phone, sheetTop: restTop, restTop: restTop, aspect: portrait)
        XCTAssertEqual(frame.width, phone.width, accuracy: 0.01)
        XCTAssertEqual(frame.minX, 0, accuracy: 0.01)
        XCTAssertEqual(frame.minY, 0, accuracy: 0.01)
        let share = (frame.width * frame.height) / (phone.width * phone.height)
        XCTAssertGreaterThanOrEqual(share, 0.75, "the plan's target: at least 75% of the screen")
    }

    func testTheSameOnTheSmallerPhones() {
        for size in [CGSize(width: 393, height: 852), CGSize(width: 390, height: 844)] {
            let rest = size.height - ReviewLayout.restSheetHeight - bottomInset
            let frame = ReviewLayout.videoFrame(container: size, sheetTop: rest, restTop: rest, aspect: portrait)
            XCTAssertEqual(frame.width, size.width, accuracy: 1, "\(size)")
        }
    }

    func testTheVideoStaysWholeAboveARaisedSheet() {
        let half = phone.height / 2
        let frame = ReviewLayout.videoFrame(container: phone, sheetTop: half, restTop: restTop, aspect: portrait)
        XCTAssertLessThanOrEqual(frame.maxY, half - ReviewLayout.gap + 0.01, "nothing of the swing under the sheet")
        XCTAssertEqual(frame.width / frame.height, portrait, accuracy: 0.001, "its shape is kept")
        XCTAssertEqual(frame.midX, phone.width / 2, accuracy: 0.01, "centred")
    }

    func testTheVideoShrinksSmoothlyAsTheSheetRises() {
        var last = CGFloat.greatestFiniteMagnitude
        for top in stride(from: restTop, through: 200, by: -4) {
            let height = ReviewLayout.videoFrame(container: phone, sheetTop: top, restTop: restTop, aspect: portrait).height
            XCTAssertLessThanOrEqual(height, last + 0.01, "never grows on the way up")
            XCTAssertLessThan(last == .greatestFiniteMagnitude ? 0 : last - height, 12, "no jump at \(top)")
            last = height
        }
    }

    func testAVeryHighSheetLeavesAVideoToWatch() {
        let frame = ReviewLayout.videoFrame(container: phone, sheetTop: 40, restTop: restTop, aspect: portrait)
        XCTAssertEqual(frame.height, ReviewLayout.minimumVideoHeight, accuracy: 0.01)
    }

    func testALandscapeVideoSitsInTheMiddleOfTheSpace() {
        let frame = ReviewLayout.videoFrame(container: phone, sheetTop: restTop, restTop: restTop, aspect: 16.0 / 9.0)
        XCTAssertEqual(frame.width, phone.width, accuracy: 0.01)
        XCTAssertGreaterThan(frame.minY, 100)
        XCTAssertLessThan(frame.maxY, restTop)
    }

    func testNothingToLayOutGivesNoFrame() {
        XCTAssertEqual(ReviewLayout.videoFrame(container: .zero, sheetTop: 0, restTop: 0, aspect: portrait), .zero)
        XCTAssertEqual(ReviewLayout.videoFrame(container: phone, sheetTop: restTop, restTop: restTop, aspect: 0), .zero)
    }

    // MARK: Tempo bars and the path

    func testTempoBarsAreSharesOfTheLonger() {
        let bars = ReviewLayout.tempoBars(back: 1.01, down: 0.28)
        XCTAssertEqual(bars.back, 1, accuracy: 0.0001)
        XCTAssertEqual(bars.down, 0.28 / 1.01, accuracy: 0.0001)
        let none = ReviewLayout.tempoBars(back: 0, down: 0)
        XCTAssertEqual(none.back, 0)
        XCTAssertEqual(none.down, 0)
    }

    func testThePathIsBackThenDownThenAfter() {
        XCTAssertEqual(ReviewLayout.pathPart(time: 1.0, top: 2.0, impact: 2.3), .back)
        XCTAssertEqual(ReviewLayout.pathPart(time: 2.0, top: 2.0, impact: 2.3), .back, "the top itself is the end of the way back")
        XCTAssertEqual(ReviewLayout.pathPart(time: 2.1, top: 2.0, impact: 2.3), .down)
        XCTAssertEqual(ReviewLayout.pathPart(time: 2.3, top: 2.0, impact: 2.3), .down, "impact is the end of the way down")
        XCTAssertEqual(ReviewLayout.pathPart(time: 2.4, top: 2.0, impact: 2.3), .after)
    }

    // MARK: The resting summary

    private let slowTempo = SwingObservations.Tempo(ratio: 4.4, backswing: 1.10, downswing: 0.25)

    func testTempoSwingsRestOnTheTempo() {
        let observations = SwingObservations(tempo: slowTempo)
        let note = SwingCoaching.written(for: observations)
        XCTAssertEqual(note.focus, .tempoSlow)
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus), "Tempo about 4½:1: slow backswing. Tour players average about 3:1.")
        XCTAssertEqual(ReviewSummary.action(cue: note.cue, focus: note.focus), "Work on: keep the backswing moving to the top.")
    }

    func testATrackFindingRestsOnTheAppsOwnSentence() {
        let observations = SwingObservations(tempo: slowTempo, path: .init(track: .above, offset: 0.5))
        let note = SwingCoaching.written(for: observations)
        XCTAssertEqual(note.focus, .downAboveBack)
        let finding = ReviewSummary.finding(observations, focus: note.focus)
        XCTAssertEqual(finding, SwingCoaching.facts(observations)[1], "the track's sentence, word for word")
        XCTAssertTrue(finding.contains("above the way it went back"))
    }

    func testAPlaneFindingComesFirst() {
        let observations = SwingObservations(
            tempo: slowTempo, path: .init(track: .above, offset: 0.5), plane: .init(zone: .aboveShoulderLine, share: 0.8)
        )
        let note = SwingCoaching.written(for: observations)
        XCTAssertEqual(note.focus, .overTheTop)
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus), SwingCoaching.facts(observations).last)
    }

    /// A 3.6:1 is inside what the measurement can tell apart from 3:1, so it is not coached
    /// (it was "Work on: keep the backswing moving" until 20 Nov 2026)
    func testATempoInTheUsualRangeIsNotCoached() {
        let observations = SwingObservations(tempo: .init(ratio: 3.6, backswing: 1.01, downswing: 0.28))
        let note = SwingCoaching.written(for: observations)
        XCTAssertEqual(note.focus, .keep)
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus), "Tempo about 3½:1: in the usual range. Tour players average about 3:1.")
    }

    func testNothingStandingOutIsNotWorkOn() {
        let observations = SwingObservations(tempo: .init(ratio: 3.0, backswing: 0.9, downswing: 0.3))
        let note = SwingCoaching.written(for: observations)
        XCTAssertEqual(note.focus, .keep)
        XCTAssertEqual(ReviewSummary.action(cue: note.cue, focus: note.focus), note.cue)
    }

    func testATrackWithoutTempoStillFindsItsSentence() {
        let observations = SwingObservations(path: .init(track: .below, offset: -0.3))
        XCTAssertEqual(ReviewSummary.finding(observations, focus: .keep), SwingCoaching.facts(observations)[0])
    }

    // MARK: The sheet's reported top

    /// A sheet whose presentation was refused reports the top of the screen; the video must not
    /// shrink to fit above a sheet that isn't there (found 19 Nov 2026, opening a clip straight
    /// from an import)
    func testASheetThatIsNotOnTheScreenDoesNotMoveTheVideo() {
        XCTAssertNil(ReviewLayout.sheetTop(reported: nil))
        XCTAssertNil(ReviewLayout.sheetTop(reported: 0))
        XCTAssertNil(ReviewLayout.sheetTop(reported: -40))
        XCTAssertEqual(ReviewLayout.sheetTop(reported: 72), 72, "fully up, under the status bar")
        XCTAssertEqual(ReviewLayout.sheetTop(reported: 690), 690, "at rest")
    }

    /// A swing's saved analysis is read a moment after its screen opens. Until it has been, the
    /// sheet must not say "No swing was found": it said so of every swing for that moment
    /// (found 19 Nov 2026, on a slow simulator).
    func testTheSheetSaysNoSwingOnlyOnceTheAnalysisIsRead() {
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: false, hasReadAnalysis: false), .reading)
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: false, hasReadAnalysis: true), .noSwing)
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: true, hasReadAnalysis: false), .analysing)
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: true, hasReadAnalysis: true), .analysing)
        XCTAssertEqual(ReviewRest.state(foundSwing: true, isProcessing: false, hasReadAnalysis: true), .findings)
        XCTAssertEqual(ReviewRest.state(foundSwing: true, isProcessing: true, hasReadAnalysis: true), .findings, "analysed again: its findings stay")
    }

    /// The swing's own screen says how the golfer called it, when they did
    func testTheCallIsSaidOnTheSwingsScreen() {
        XCTAssertEqual(ReviewText.call("good"), "Before you saw it, you called this one good.")
        XCTAssertEqual(ReviewText.call("not"), "Before you saw it, you called this one not good.")
        XCTAssertNil(ReviewText.call(nil))
        XCTAssertNil(ReviewText.call("something else"))
    }
}
