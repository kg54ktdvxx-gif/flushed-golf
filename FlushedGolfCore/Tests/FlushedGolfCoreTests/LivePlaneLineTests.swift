import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// The plane line a TV shows is taken while the golfer is still at address and must survive the swing.
///
/// Readings come thirty times a second here, as the app's looks do when the phone is hot. The
/// golfer is as at home: the club 0.30 of the picture long, the head down at the right.
final class LivePlaneLineTests: XCTestCase {
    private let head = CGPoint(x: 0.84, y: 0.72)
    private let hands = CGPoint(x: 0.49, y: 0.50)
    private let shoulder = CGPoint(x: 0.42, y: 0.30)
    private let aspect: CGFloat = 9.0 / 16.0

    /// The club's length in the picture, picture heights
    private var club: CGFloat { LivePlaneLine.apart(head, hands, aspect: aspect) }

    /// Feeds readings thirty times a second from `start` for `seconds`. `place` gives the head
    /// for each reading's number; nil for a reading with no head.
    private func feed(
        _ line: inout LivePlaneLine, from start: TimeInterval, for seconds: TimeInterval, hands: CGPoint? = nil,
        head place: (Int) -> CGPoint?
    ) {
        let count = Int((seconds * 30).rounded())
        for number in 0 ... count {
            line.update(head: place(number), hands: hands ?? self.hands, shoulder: shoulder, at: start + Double(number) / 30, aspect: aspect)
        }
    }

    /// A head that the detector reads now here, now there, about a place: `wander` club lengths
    /// either way, along the head
    private func wandering(about middle: CGPoint, by wander: CGFloat) -> (Int) -> CGPoint? {
        let step = wander * club
        return { number in
            let turn: CGFloat = [-1, 0.4, 1, -0.3, 0, 0.8, -0.7][number % 7]
            // Across is 9/16 as long as down: a step of `step` picture heights across
            return CGPoint(x: middle.x + turn * step / self.aspect, y: middle.y)
        }
    }

    // MARK: Still at address

    func testNoLineUntilTheHeadHasBeenStillLongEnough() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.4) { _ in self.head }
        XCTAssertNil(line.held, "0.4 s of stillness is a pause, not an address")
        feed(&line, from: 0.4 + 1.0 / 30, for: 0.15) { _ in self.head }
        XCTAssertEqual(line.held, LivePlaneLine.Line(head: head, hands: hands, shoulder: shoulder))
    }

    /// The detector's mark on a resting head wanders: 0.045 of the club's length either way at
    /// home (22 Nov 2026). That is still, and the line is drawn from the middle of the readings,
    /// not from wherever the last one fell.
    func testAHeadTheDetectorReadsNowHereNowThereIsStillAtRest() throws {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.7, head: wandering(about: head, by: 0.045))
        let held = try XCTUnwrap(line.held, "A resting head read within 0.045 club lengths must give a line")
        XCTAssertEqual(held.head.x, head.x, accuracy: 0.012)
        XCTAssertEqual(held.head.y, head.y, accuracy: 0.0001)
        XCTAssertEqual(held.hands, hands)

        // The rule this replaced asked for 0.015 of the picture from the first reading: with the
        // golfer this near the camera, 0.05 of the club's length, less than the wander above
        XCTAssertLessThan(0.015 / club, 0.045 * 2)
    }

    /// The same golfer further from the camera is the same address: everything half the size
    func testTheRuleIsTheSameForAGolferFurtherAway() {
        var near = LivePlaneLine()
        feed(&near, from: 0, for: 0.7, head: wandering(about: head, by: 0.05))
        XCTAssertNotNil(near.held)

        func halved(_ point: CGPoint) -> CGPoint { CGPoint(x: 0.5 + (point.x - 0.5) / 2, y: 0.5 + (point.y - 0.5) / 2) }
        var far = LivePlaneLine()
        let place = wandering(about: head, by: 0.05)
        for number in 0 ... 21 {
            far.update(head: place(number).map(halved), hands: halved(hands), shoulder: halved(shoulder), at: Double(number) / 30, aspect: aspect)
        }
        XCTAssertNotNil(far.held, "Half the size in the picture, the same wander in club lengths is as still")

        // And a head moving a tenth of the club's length is moving at either size
        var moving = LivePlaneLine()
        for number in 0 ... 21 {
            moving.update(
                head: wandering(about: head, by: 0.1)(number).map(halved), hands: halved(hands), shoulder: nil, at: Double(number) / 30, aspect: aspect
            )
        }
        XCTAssertNil(moving.held)
    }

    func testAWaggleIsNotAnAddress() {
        var line = LivePlaneLine()
        // The head swings a fifth of the club's length back and forth, three times a second
        feed(&line, from: 0, for: 1.5) { number in
            CGPoint(x: self.head.x - 0.2 * self.club / self.aspect * abs(sin(Double(number) / 30 * 3 * .pi)), y: self.head.y)
        }
        XCTAssertNil(line.held, "a club that is waggling is not at rest")
        // …then it settles
        feed(&line, from: 1.5 + 1.0 / 30, for: 0.6) { _ in self.head }
        XCTAssertEqual(line.held?.head, head)
    }

    /// One reading in ten may be astray: the detector's mark hops to the shaft for a frame
    func testAMarkThatHopsForAFrameDoesNotStopTheLine() {
        let onTheShaft = CGPoint(x: 0.66, y: 0.61)
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.7) { number in number == 9 ? onTheShaft : self.head }
        XCTAssertEqual(line.held?.head, head, "One hop in half a second: the head has not moved, and the line is not drawn towards the hop")

        // Exactly one in ten, at sixty looks a second: three of the thirty readings of a half second
        var sixty = LivePlaneLine()
        for number in 0 ... 29 {
            sixty.update(
                head: [5, 14, 23].contains(number) ? onTheShaft : head, hands: hands, shoulder: nil, at: Double(number) / 58, aspect: aspect
            )
        }
        XCTAssertEqual(sixty.held?.head, head, "three hops in thirty readings are one in ten")
        var four = LivePlaneLine()
        for number in 0 ... 29 {
            four.update(
                head: [5, 14, 20, 23].contains(number) ? onTheShaft : head, hands: hands, shoulder: nil, at: Double(number) / 58, aspect: aspect
            )
        }
        XCTAssertNil(four.held, "four in thirty are more than one in ten")

        var hopping = LivePlaneLine()
        feed(&hopping, from: 0, for: 0.7) { number in number.isMultiple(of: 3) ? onTheShaft : self.head }
        XCTAssertNil(hopping.held, "A mark that hops every third reading says nothing sure about the head")
    }

    /// Across and down are measured in one unit: the picture is 9/16 as wide as it is high
    func testAcrossAndDownAreMeasuredAlike() {
        // 0.05 of the club's length either way, down the picture
        var down = LivePlaneLine()
        feed(&down, from: 0, for: 0.7) { number in
            CGPoint(x: self.head.x, y: self.head.y + [-1, 0.4, 1, -0.3, 0, 0.8, -0.7][number % 7] * 0.05 * self.club)
        }
        XCTAssertNotNil(down.held)
        // The same distance across is 16/9 as much of the picture's width
        var across = LivePlaneLine()
        feed(&across, from: 0, for: 0.7, head: wandering(about: head, by: 0.05))
        XCTAssertNotNil(across.held)
        // …and 0.05 of the picture's width is not 0.05 of its height: nearly a tenth of the club
        var further = LivePlaneLine()
        feed(&further, from: 0, for: 0.7) { number in
            CGPoint(x: self.head.x + [-1, 0.4, 1, -0.3, 0, 0.8, -0.7][number % 7] * 0.05, y: self.head.y)
        }
        XCTAssertNil(further.held)
    }

    // MARK: What ends a rest

    func testAFrameWithNoHeadEndsTheRest() {
        var line = LivePlaneLine()
        // A third of a second seen, the head lost for a look, a third of a second seen
        feed(&line, from: 0, for: 0.7) { number in number == 10 ? nil : self.head }
        XCTAssertNil(line.held, "a head that went and came back has to rest again")
        feed(&line, from: 0.7 + 1.0 / 30, for: 0.2) { _ in self.head }
        XCTAssertNotNil(line.held)
    }

    func testAGapInTheLooksEndsTheRest() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.3) { _ in self.head }
        // Nothing for 0.6 s: what the head did meanwhile is not known
        feed(&line, from: 0.9, for: 0.3) { _ in self.head }
        XCTAssertNil(line.held)
        feed(&line, from: 1.2 + 1.0 / 30, for: 0.25) { _ in self.head }
        XCTAssertNotNil(line.held)
    }

    /// Before a session starts the app looks at the picture six times a second. The first rule
    /// of 22 Nov 2026 asked for five readings in the half second and could take no line then.
    func testSixLooksASecondAreEnough() {
        var line = LivePlaneLine()
        for number in 0 ... 2 {
            line.update(head: head, hands: hands, shoulder: shoulder, at: Double(number) / 6, aspect: aspect)
        }
        XCTAssertNil(line.held, "a third of a second is not yet a rest")
        line.update(head: head, hands: hands, shoulder: shoulder, at: 3.0 / 6, aspect: aspect)
        XCTAssertEqual(line.held, LivePlaneLine.Line(head: head, hands: hands, shoulder: shoulder), "half a second at six looks a second")

        // One look missed (a third of a second between two) does not end the rest
        var missed = LivePlaneLine()
        for number in [0, 1, 3, 4] {
            missed.update(head: head, hands: hands, shoulder: nil, at: Double(number) / 6, aspect: aspect)
        }
        XCTAssertNotNil(missed.held)

        // Looks half a second apart say too little about what the head did between them
        var sparse = LivePlaneLine()
        for number in 0 ... 6 {
            sparse.update(head: head, hands: hands, shoulder: nil, at: Double(number) * 0.5, aspect: aspect)
        }
        XCTAssertNil(sparse.held)
    }

    /// The club is looked for on several frames at once, and a look can end after a later one.
    /// It must not end the rest (it may hold no head) nor be counted out of place.
    func testAReadingThatComesLateIsPassedOver() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.4) { _ in self.head }
        // A frame from 0.05 s back, on which the detector found nothing, ends only now
        line.update(head: nil, hands: nil, shoulder: nil, at: 0.35, aspect: aspect)
        // …and one from 0.03 s back with the head somewhere else
        line.update(head: CGPoint(x: 0.2, y: 0.9), hands: hands, shoulder: nil, at: 0.37, aspect: aspect)
        feed(&line, from: 0.4 + 1.0 / 30, for: 0.1) { _ in self.head }
        XCTAssertEqual(line.held?.head, head, "the rest went on through the late readings")

        // In time order, the same reading with no head does end the rest
        var inOrder = LivePlaneLine()
        feed(&inOrder, from: 0, for: 0.4) { _ in self.head }
        inOrder.update(head: nil, hands: nil, shoulder: nil, at: 0.4 + 1.0 / 30, aspect: aspect)
        feed(&inOrder, from: 0.4 + 2.0 / 30, for: 0.1) { _ in self.head }
        XCTAssertNil(inOrder.held)
    }

    func testAClubHeldUpIsNotAnAddress() {
        var line = LivePlaneLine()
        // Level with the hands, out in front
        feed(&line, from: 0, for: 1.0) { _ in CGPoint(x: 0.85, y: 0.50) }
        XCTAssertNil(line.held, "a still club level with the hands is not on the ground")
        // Pointing down a little, not yet half the club's length below the hands
        feed(&line, from: 2, for: 1.0) { _ in CGPoint(x: 0.90, y: 0.58) }
        XCTAssertNil(line.held)
    }

    // MARK: Holding the line

    func testTheLineIsKeptThroughTheSwing() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.6) { _ in self.head }
        let atAddress = line.held
        XCTAssertNotNil(atAddress)
        // The club goes up: head above the hands, then lost, then moving fast back to the ball
        feed(&line, from: 1.0, for: 0.3, hands: CGPoint(x: 0.40, y: 0.35)) { _ in CGPoint(x: 0.2, y: 0.2) }
        feed(&line, from: 1.4, for: 0.2) { _ in nil }
        feed(&line, from: 1.7, for: 0.2) { number in CGPoint(x: 0.5 + 0.04 * CGFloat(number), y: 0.5 + 0.03 * CGFloat(number)) }
        XCTAssertEqual(line.held, atAddress, "the line set at address must stay up through the swing")
    }

    func testANewAddressReplacesTheLine() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.6) { _ in self.head }
        let moved = CGPoint(x: 0.78, y: 0.74)
        feed(&line, from: 5.0, for: 0.6) { _ in moved }
        XCTAssertEqual(line.held?.head, moved)
    }

    func testClearingForgetsTheLineAndTheRest() {
        var line = LivePlaneLine()
        feed(&line, from: 0, for: 0.6) { _ in self.head }
        line.clear()
        XCTAssertNil(line.held)
        line.update(head: head, hands: hands, shoulder: nil, at: 0.65, aspect: aspect)
        XCTAssertNil(line.held, "the rest before the clearing does not count")
    }

    // MARK: From the club finder and the pose check

    func testWithoutABodyThereIsNoLine() {
        var line = LivePlaneLine()
        for number in 0 ... 20 {
            let reading = LiveClubFinder.Reading(frameIndex: number, timestamp: Double(number) / 30, head: head, confidence: 0.9, aspect: aspect)
            line.update(club: reading, body: nil, isLeftHanded: false)
        }
        XCTAssertNil(line.held, "no body, no hands: no line")
    }
}
