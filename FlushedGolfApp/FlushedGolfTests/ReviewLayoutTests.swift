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
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus), "Tempo about 4½:1: slow backswing.")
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
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus), "Tempo about 3½:1: in the usual range.")
        XCTAssertEqual(ReviewSummary.finding(observations, focus: note.focus, offOwn: true), "Tempo about 3½:1.", "no \"usual\" over a tip about the golfer's own usual")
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
        XCTAssertEqual(ReviewLayout.sheetTop(reported: 8), 8, "fully up on the Duo's inner screen held sideways")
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
        // Strobe Effect only for swings filmed at 240 fps, a warm phone's 225 included (2 Dec 2026)
        XCTAssertTrue(ReviewStrobe.isAvailable(frameRate: 240, hasSwing: true))
        XCTAssertTrue(ReviewStrobe.isAvailable(frameRate: 225, hasSwing: true))
        XCTAssertFalse(ReviewStrobe.isAvailable(frameRate: 120, hasSwing: true), "no tool, no export below 240 fps")
        XCTAssertFalse(ReviewStrobe.isAvailable(frameRate: 60, hasSwing: true))
        XCTAssertFalse(ReviewStrobe.isAvailable(frameRate: 240, hasSwing: false), "nothing to draw without a swing")
        // A failed analysis says so, until it is analysed again (audit A8, 1 Dec 2026)
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: false, hasReadAnalysis: true, failed: true), .failed)
        XCTAssertEqual(ReviewRest.state(foundSwing: false, isProcessing: true, hasReadAnalysis: true, failed: true), .analysing, "analysing again")
    }

    /// The swing's own screen says how the golfer called it, when they did
    func testTheCallIsSaidOnTheSwingsScreen() {
        XCTAssertEqual(ReviewText.call("good"), "Before you saw it, you called this one good.")
        XCTAssertEqual(ReviewText.call("not"), "Before you saw it, you called this one not good.")
        XCTAssertNil(ReviewText.call(nil))
        XCTAssertNil(ReviewText.call("something else"))
    }

    // MARK: Scrubbing (no snap, 28 Nov 2026)

    /// A finger 4 points from a mark lands under the finger, not on the mark: the frames beside a
    /// mark can be reached by dragging
    func testScrubbingNearAMarkDoesNotSnapToIt() {
        let width: CGFloat = 400
        let impact: CGFloat = 0.6
        let fraction = ReviewTimeline.scrubFraction(x: width * impact - 4, width: width)
        XCTAssertEqual(fraction ?? 0, Double((width * impact - 4) / width), accuracy: 1e-9)
        XCTAssertNotEqual(fraction ?? 0, Double(impact), accuracy: 1e-6)
    }

    func testScrubbingStaysWithinTheStrip() {
        XCTAssertEqual(ReviewTimeline.scrubFraction(x: -20, width: 300), 0)
        XCTAssertEqual(ReviewTimeline.scrubFraction(x: 320, width: 300), 1)
        XCTAssertNil(ReviewTimeline.scrubFraction(x: 10, width: 0))
    }

    // MARK: The plane lines' names (28 Nov 2026)

    private let picture = CGRect(x: 0, y: 0, width: 402, height: 715)
    private let nameSize = CGSize(width: 110, height: 20)

    /// The shaft line runs up and off the top of the picture: its name sits just inside, wholly in
    /// the picture
    func testTheShaftNameSitsInsideWhereTheLineLeavesThePicture() throws {
        let ball = CGPoint(x: 250, y: 600), farEnd = CGPoint(x: -300, y: -500)
        let box = try XCTUnwrap(AddressShaftLineView.labelBox(size: nameSize, lineFrom: ball, to: farEnd, in: picture))
        XCTAssertTrue(picture.contains(box), "\(box)")
        let tip = try XCTUnwrap(AddressShaftLineView.visibleEnd(from: ball, to: farEnd, in: picture, inset: 6))
        XCTAssertLessThan(hypot(box.midX - tip.x, box.midY - tip.y), 100, "beside the line's visible end")
    }

    /// The two names never sit on each other, even when the lines end close together
    func testTheTwoNamesNeverOverlap() {
        let ball = CGPoint(x: 300, y: 620)
        for shoulders in [CGPoint(x: 40, y: -150), CGPoint(x: -150, y: 60), CGPoint(x: -190, y: 90)] {
            let boxes = AddressShaftLineView.labelBoxes(
                shaftSize: nameSize, shoulderSize: CGSize(width: 80, height: 20), start: ball,
                shaftEnd: CGPoint(x: -200, y: 100), shoulderEnd: shoulders, in: picture
            )
            XCTAssertNotNil(boxes.shaft)
            if let a = boxes.shaft, let b = boxes.shoulders { XCTAssertFalse(a.intersects(b), "\(a) \(b)") }
        }
    }

    /// Where a line ends inside the picture, its name sits just past the end, not on the line
    func testANameSitsJustPastItsLinesEnd() throws {
        let ball = CGPoint(x: 280, y: 600), end = CGPoint(x: 200, y: 200)
        let box = try XCTUnwrap(AddressShaftLineView.labelBox(size: nameSize, lineFrom: ball, to: end, in: picture))
        XCTAssertLessThan(box.maxY, end.y + 1, "above the line's top end")
        XCTAssertFalse(box.insetBy(dx: 2, dy: 2).contains(end))
    }

    /// A left-handed golfer from behind: the lines run up to the right, and the names stay inside
    func testALeftHandersNamesStayInside() throws {
        let ball = CGPoint(x: 150, y: 620)
        for end in [CGPoint(x: 700, y: 50), CGPoint(x: 330, y: -120)] {
            let box = try XCTUnwrap(AddressShaftLineView.labelBox(size: nameSize, lineFrom: ball, to: end, in: picture))
            XCTAssertTrue(picture.contains(box), "\(box)")
        }
    }

    /// A line too short in the picture to hold its name gets none
    func testAShortLineGetsNoName() {
        XCTAssertNil(AddressShaftLineView.labelBox(size: nameSize, lineFrom: CGPoint(x: 200, y: 400), to: CGPoint(x: 230, y: 380), in: picture))
    }

    // MARK: Zoom (28 Nov 2026)

    private let videoSize = CGSize(width: 402, height: 715)

    func testZoomStaysBetweenOneAndFourTimes() {
        let big = ReviewZoom.pinched(from: ReviewZoom(), by: 10, anchor: CGPoint(x: 200, y: 300), in: videoSize)
        XCTAssertEqual(big.scale, ReviewZoom.maxScale)
        let small = ReviewZoom.pinched(from: big, by: 0.01, anchor: CGPoint(x: 200, y: 300), in: videoSize)
        XCTAssertEqual(small.scale, 1)
        XCTAssertEqual(small.offset, .zero)
    }

    /// The point of the picture between the fingers stays between them
    func testAPinchKeepsItsPointStill() {
        let anchor = CGPoint(x: 120, y: 500)
        let zoom = ReviewZoom.pinched(from: ReviewZoom(), by: 2.5, anchor: anchor, in: videoSize)
        let rect = zoom.rect(in: videoSize)
        // The anchor's share of the picture, before and after
        XCTAssertEqual((anchor.x - rect.minX) / rect.width, anchor.x / videoSize.width, accuracy: 1e-6)
        XCTAssertEqual((anchor.y - rect.minY) / rect.height, anchor.y / videoSize.height, accuracy: 1e-6)
    }

    /// Panning never leaves a gap at an edge
    func testAPanStopsAtTheEdges() {
        let zoom = ReviewZoom.pinched(from: ReviewZoom(), by: 2, anchor: CGPoint(x: 200, y: 350), in: videoSize)
        let far = ReviewZoom.panned(from: zoom, by: CGSize(width: 5000, height: -5000), in: videoSize)
        let rect = far.rect(in: videoSize)
        XCTAssertEqual(rect.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(rect.maxY, videoSize.height, accuracy: 1e-9)
        XCTAssertTrue(rect.contains(CGRect(origin: .zero, size: videoSize)))
    }

    /// A drawing made while zoomed lands on the same spot of the picture at 1× (drawings are kept in
    /// shares of the rect the video is drawn into)
    func testADrawingMadeZoomedSitsInTheSamePlaceAtOneTimes() {
        let zoom = ReviewZoom.pinched(from: ReviewZoom(), by: 3, anchor: CGPoint(x: 300, y: 200), in: videoSize)
        let rect = zoom.rect(in: videoSize)
        let touch = CGPoint(x: 150, y: 400)
        let stored = touch.normalized(in: rect)
        // The touch's point of the picture, worked out by hand from the zoom
        let picture = CGPoint(x: (touch.x - rect.minX) / zoom.scale, y: (touch.y - rect.minY) / zoom.scale)
        let atOne = stored.denormalized(in: CGRect(origin: .zero, size: videoSize))
        XCTAssertEqual(atOne.x, picture.x, accuracy: 1e-6)
        XCTAssertEqual(atOne.y, picture.y, accuracy: 1e-6)
    }

    func testTheZoomLabel() {
        XCTAssertEqual(ReviewZoom(scale: 2).label, "2×")
        XCTAssertEqual(ReviewZoom(scale: 2.43).label, "2.4×")
        XCTAssertFalse(ReviewZoom(scale: 1.01).isZoomed)
        XCTAssertTrue(ReviewZoom(scale: 1.1).isZoomed)
    }

    // MARK: Swiping between swings (28 Nov 2026)

    func testASidewaysSwipeMovesAlongTheList() {
        XCTAssertEqual(ReviewSwipe.of(translation: CGSize(width: -120, height: 10), startX: 300), .next)
        XCTAssertEqual(ReviewSwipe.of(translation: CGSize(width: 120, height: -10), startX: 100), .previous)
    }

    func testShortOrUpAndDownDragsAreNotSwipes() {
        XCTAssertNil(ReviewSwipe.of(translation: CGSize(width: -40, height: 0), startX: 300))
        XCTAssertNil(ReviewSwipe.of(translation: CGSize(width: -100, height: 90), startX: 300))
    }

    /// A right swipe from the left edge is the system's Back: the review leaves it alone
    func testARightSwipeFromTheEdgeIsLeftToBack() {
        XCTAssertNil(ReviewSwipe.of(translation: CGSize(width: 200, height: 0), startX: 10))
        XCTAssertEqual(ReviewSwipe.of(translation: CGSize(width: -200, height: 0), startX: 10), .next)
    }

    func testTheSwipesTargetsAndEnds() {
        let order = [UUID(), UUID(), UUID()]
        XCTAssertEqual(ReviewSwipe.next.target(from: order[1], in: order), order[2])
        XCTAssertEqual(ReviewSwipe.previous.target(from: order[1], in: order), order[0])
        XCTAssertNil(ReviewSwipe.next.target(from: order[2], in: order))
        XCTAssertNil(ReviewSwipe.previous.target(from: order[0], in: order))
        XCTAssertNil(ReviewSwipe.next.target(from: UUID(), in: order), "a swing no longer listed goes nowhere")
    }
}
