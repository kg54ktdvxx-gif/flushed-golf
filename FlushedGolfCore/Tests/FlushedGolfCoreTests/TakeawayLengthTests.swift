import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// Face-on takeaway heads that jump off their neighbours' length are dropped
/// (`ClubTrailPostProcessor.TakeawayLength`). Ratios (distance from the wrists over the address
/// length) are from the 17 Nov range clips: the face-on wedge's real heads 0.97–1.09, its heads on
/// the club's shadow 1.24 and 1.28 and part-way down the shaft 0.74 and 0.87; a face-on driver's
/// real heads drifting up to 1.24 for 25 frames running.
final class TakeawayLengthTests: XCTestCase {
    private let aspect: CGFloat = 1080.0 / 1920.0
    private let golferHeight: CGFloat = 0.35
    private let hands = CGPoint(x: 0.42, y: 0.51)
    /// Address length, golfer heights (0.149 frame heights on the clip)
    private let length: CGFloat = 0.149 / 0.35

    /// A head straight out to the left of the hands at `ratio` of the address length
    private func observation(_ frame: Int, ratio: CGFloat, confidence: Float = 0.85) -> ClubTrailPostProcessor.Observation {
        let distance = ratio * length * golferHeight // frame heights
        let position = CGPoint(x: hands.x - distance / aspect, y: hands.y)
        return ClubTrailPostProcessor.Observation(
            frameIndex: frame, timestamp: Double(frame) / 120, position: position, confidence: confidence, source: .yolo,
            headBox: CGRect(x: position.x - 0.01, y: position.y - 0.01, width: 0.02, height: 0.02),
            leftWrist: hands, leftWristConfidence: 0.9, rightWrist: hands, rightWristConfidence: 0.9
        )
    }

    private var swing: SwingFinder.Swing {
        func moment(_ frame: Int) -> SwingFinder.Moment { .init(frameIndex: frame, time: Double(frame) / 120) }
        return SwingFinder.Swing(address: .zero, takeaway: moment(83), top: moment(187), impact: moment(218), peakImageSpeed: 6)
    }

    /// Address (10–80) at the club's length, then the takeaway with the wedge's off-length frames
    private var observations: [ClubTrailPostProcessor.Observation] {
        var list = (10 ... 80).map { observation($0, ratio: 1.0) }
        list += (83 ... 117).map { observation($0, ratio: 0.97 + 0.12 * CGFloat($0 - 83) / 34) }
        list += [observation(118, ratio: 1.244, confidence: 0.75), observation(120, ratio: 1.275, confidence: 0.82),
                 observation(123, ratio: 0.737, confidence: 0.33), observation(124, ratio: 0.869, confidence: 0.59)]
        list += (125 ... 129).map { observation($0, ratio: 0.97) }
        // After toe-up (ends ~f142): real heads read short as the club turns towards the camera
        list += (149 ... 152).map { observation($0, ratio: 0.76) }
        return list
    }

    private func check(_ observations: [ClubTrailPostProcessor.Observation]) throws -> ClubTrailPostProcessor.TakeawayLength {
        try XCTUnwrap(ClubTrailPostProcessor.TakeawayLength.measuring(
            observations, swing: swing, reach: .init(golferHeight: golferHeight, aspect: aspect)
        ))
    }

    func testAddressLengthIsReadFromTheRestBeforeTheTakeaway() throws {
        XCTAssertEqual(try check(observations).addressLength, length, accuracy: 0.001)
    }

    func testShadowAndShaftHeadsAreOffLength() throws {
        XCTAssertEqual(try check(observations).offLengthFrames(in: observations), [118, 120, 123, 124])
    }

    func testRealHeadsAfterToeUpAreLeftAlone() throws {
        let check = try check(observations)
        XCTAssertLessThan(check.window.upperBound, 149.0 / 120)
        XCTAssertFalse(check.offLengthFrames(in: observations).contains { $0 >= 149 })
    }

    /// A driver's wide takeaway reads long for many frames running: real, and kept. A fixed band
    /// on the address length dropped 23 such heads.
    func testSteadyLongRunIsKept() throws {
        var list = (10 ... 80).map { observation($0, ratio: 1.0) }
        list += (83 ... 140).map { observation($0, ratio: min(1.24, 1.0 + 0.24 * CGFloat($0 - 83) / 30)) }
        XCTAssertEqual(try check(list).offLengthFrames(in: list), [])
    }

    /// A run of real heads that all read long together (15 Nov driver at full extension) is kept;
    /// one lone jump inside a steady stretch is not
    func testRunIsKeptAndLoneJumpIsNot() throws {
        var list = (10 ... 80).map { observation($0, ratio: 1.0) }
        list += (83 ... 100).map { observation($0, ratio: 1.05) }
        list += (101 ... 108).map { observation($0, ratio: 1.5) }
        list += (109 ... 116).map { observation($0, ratio: 1.3) }
        list += [observation(117, ratio: 1.6)]
        list += (118 ... 125).map { observation($0, ratio: 1.3) }
        XCTAssertEqual(try check(list).offLengthFrames(in: list), [117])
    }

    func testPostProcessorDropsThemFaceOnOnly() {
        let targets: [ClubTrailPostProcessor.Target] = []
        let faceOn = ClubTrailPostProcessor(configuration: .standard(
            minConfidence: 0.3, aspect: aspect, golferHeight: golferHeight, swing: (observations, swing), faceOn: true
        )).process(observations, targets: targets, frameRate: 120)
        XCTAssertEqual(faceOn.offTakeawayLengthFrames, [118, 120, 123, 124])

        let downTheLine = ClubTrailPostProcessor(configuration: .standard(
            minConfidence: 0.3, aspect: aspect, golferHeight: golferHeight, swing: (observations, swing), faceOn: false
        )).process(observations, targets: targets, frameRate: 120)
        XCTAssertEqual(downTheLine.offTakeawayLengthFrames, [])
    }
}
