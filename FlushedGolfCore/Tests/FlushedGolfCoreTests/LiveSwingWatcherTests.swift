import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// The decision that a swing has been made (`LiveSwingWatcher`), on drawn-up movements. The real
/// swings are in `LiveSwingReplayTests`; these run anywhere and say which rule broke.
final class LiveSwingWatcherTests: XCTestCase {
    /// A golfer whose hips are at `hip` and shoulders `size` above: hands at `height` body lengths
    /// above the hips
    private func pose(height: CGFloat, size: CGFloat = 0.06, hip: CGFloat = 0.5, across: CGFloat = 0.5) -> LivePose {
        LivePose(wrists: [CGPoint(x: across, y: hip - height * size)], shoulderY: hip - size, hipY: hip)
    }

    /// Hand heights over time, 60 looks a second: address, backswing, top, downswing,
    /// follow-through, finish
    private func swing(startingAt start: Double = 0, address: Double = 1.0, finishHeight: CGFloat = 1.4) -> [(time: Double, height: CGFloat)] {
        var samples: [(Double, CGFloat)] = []
        var time = start
        func add(_ seconds: Double, from: CGFloat, to: CGFloat) {
            let count = max(1, Int((seconds * 60).rounded()))
            for step in 0 ..< count {
                samples.append((time, from + (to - from) * CGFloat(step) / CGFloat(count)))
                time += 1.0 / 60
            }
        }
        add(address, from: -0.3, to: -0.3) // address
        add(0.8, from: -0.3, to: 1.4) // backswing
        add(0.15, from: 1.4, to: 1.4) // top
        add(0.25, from: 1.4, to: -0.3) // downswing
        add(0.25, from: -0.3, to: finishHeight) // follow-through
        add(2.0, from: finishHeight, to: finishHeight) // finish, held
        return samples
    }

    private func events(for samples: [(time: Double, height: CGFloat)], size: CGFloat = 0.06, watcher: inout LiveSwingWatcher) -> [(time: Double, event: LiveSwingWatcher.Event)] {
        var result: [(Double, LiveSwingWatcher.Event)] = []
        for sample in samples {
            let event = watcher.frame(pose: pose(height: sample.height, size: size), timestamp: sample.time)
            if event != .nothing { result.append((sample.time, event)) }
        }
        return result
    }

    func testASwingIsStartedConfirmedAndFinished() throws {
        var watcher = LiveSwingWatcher()
        let found = events(for: swing(), watcher: &watcher)
        XCTAssertEqual(found.count, 3)
        guard found.count == 3 else { return }

        // Noticed in the downswing, which ends (impact) at 1.0 + 0.8 + 0.15 + 0.25 = 2.2 s
        guard case let .started(from) = found[0].event else { return XCTFail("Expected a start, got \(found[0].event)") }
        XCTAssertEqual(found[0].time, 2.2, accuracy: 0.12)
        // The file begins about a second before the hands left address (at 1.0 s). The first part
        // of a backswing is slow and low, so "left address" is noticed a little after it began.
        XCTAssertLessThanOrEqual(from, 1.0 - 0.7)
        XCTAssertGreaterThanOrEqual(from, 1.0 - 1.25)
        XCTAssertEqual(found[1].event, .confirmed)
        XCTAssertEqual(found[2].event, .finished)
        // It ends 1.6 s after it was noticed
        XCTAssertEqual(found[2].time - found[0].time, 1.6, accuracy: 0.03)
        XCTAssertFalse(watcher.isRecording)
    }

    /// The same swing by a golfer who fills the picture and one far away: the same answer
    func testTheGolfersSizeInThePictureDoesNotMatter() {
        for size in [0.03, 0.06, 0.12, 0.22] as [CGFloat] {
            var watcher = LiveSwingWatcher()
            let found = events(for: swing(), size: size, watcher: &watcher)
            XCTAssertEqual(found.map(\.event).filter { $0 == .confirmed }.count, 1, "size \(size)")
            XCTAssertEqual(found.last?.event, .finished, "size \(size)")
        }
    }

    func testTwoSwingsInARowAreBothFound() {
        var watcher = LiveSwingWatcher()
        let found = events(for: swing() + swing(startingAt: 6), watcher: &watcher)
        XCTAssertEqual(found.map(\.event).filter { $0 == .confirmed }.count, 2)
        XCTAssertEqual(found.map(\.event).filter { $0 == .finished }.count, 2)
    }

    /// A slow, deliberate backswing (the owner's "slow" tempo swings) still counts
    func testASlowBackswingStillCounts() {
        var samples: [(time: Double, height: CGFloat)] = []
        var time = 0.0
        func add(_ seconds: Double, from: CGFloat, to: CGFloat) {
            let count = Int((seconds * 60).rounded())
            for step in 0 ..< count {
                samples.append((time, from + (to - from) * CGFloat(step) / CGFloat(count)))
                time += 1.0 / 60
            }
        }
        add(0.5, from: -0.3, to: -0.3)
        add(2.2, from: -0.3, to: 1.4)
        add(0.3, from: 1.4, to: 1.4)
        add(0.3, from: 1.4, to: -0.3)
        add(0.3, from: -0.3, to: 1.3)
        add(2.0, from: 1.3, to: 1.3)
        var watcher = LiveSwingWatcher()
        XCTAssertEqual(events(for: samples, watcher: &watcher).map(\.event).last, .finished)
    }

    /// A gentle swing with no ball, as made at home: the downswing takes over half a second and
    /// the follow-through comes up slowly. It is still a swing.
    func testAGentlePracticeSwingCounts() {
        var samples: [(time: Double, height: CGFloat)] = []
        var time = 0.0
        func add(_ seconds: Double, from: CGFloat, to: CGFloat) {
            let count = Int((seconds * 60).rounded())
            for step in 0 ..< count {
                samples.append((time, from + (to - from) * CGFloat(step) / CGFloat(count)))
                time += 1.0 / 60
            }
        }
        add(0.6, from: -0.3, to: -0.3)
        add(1.4, from: -0.3, to: 1.3)
        add(0.3, from: 1.3, to: 1.3)
        add(0.9, from: 1.3, to: -0.3) // 0.56 s from "high" to "low"
        add(0.8, from: -0.3, to: 1.2)
        add(2.0, from: 1.2, to: 1.2)
        var watcher = LiveSwingWatcher()
        XCTAssertEqual(events(for: samples, watcher: &watcher).map(\.event).last, .finished)
    }

    /// The same movement in slow motion (a rehearsal) is not saved
    func testASlowMotionRehearsalIsNotASwing() {
        var samples: [(time: Double, height: CGFloat)] = []
        var time = 0.0
        func add(_ seconds: Double, from: CGFloat, to: CGFloat) {
            let count = Int((seconds * 60).rounded())
            for step in 0 ..< count {
                samples.append((time, from + (to - from) * CGFloat(step) / CGFloat(count)))
                time += 1.0 / 60
            }
        }
        add(0.6, from: -0.3, to: -0.3)
        add(2.5, from: -0.3, to: 1.3)
        add(0.5, from: 1.3, to: 1.3)
        add(3.0, from: 1.3, to: -0.3)
        add(3.0, from: -0.3, to: 1.2)
        var watcher = LiveSwingWatcher()
        XCTAssertTrue(events(for: samples, watcher: &watcher).isEmpty)
    }

    /// Hands down and up again with no follow-through (a chop at the ground, a stop at the ball):
    /// the recording is thrown away
    func testNoFollowThroughIsThrownAway() {
        var watcher = LiveSwingWatcher()
        let found = events(for: swing(finishHeight: 0.1), watcher: &watcher)
        XCTAssertEqual(found.count, 2)
        if case .started = found.first?.event {} else { XCTFail("Expected a start") }
        XCTAssertEqual(found.last?.event, .cancelled)
        XCTAssertFalse(watcher.isRecording)
    }

    /// Lifting the club to the shoulder and dropping it, with no address before: nothing
    func testALiftWithNoAddressIsNotASwing() {
        var samples: [(time: Double, height: CGFloat)] = []
        // Walking in with the hands at chest height, then they drop and come back up
        for step in 0 ..< 60 { samples.append((Double(step) / 60, 1.2)) }
        for step in 0 ..< 12 { samples.append((1 + Double(step) / 60, 1.2 - 1.5 * CGFloat(step) / 12)) }
        for step in 0 ..< 12 { samples.append((1.2 + Double(step) / 60, -0.3 + 1.6 * CGFloat(step) / 12)) }
        for step in 0 ..< 60 { samples.append((1.4 + Double(step) / 60, 1.3)) }
        var watcher = LiveSwingWatcher()
        XCTAssertTrue(events(for: samples, watcher: &watcher).isEmpty)
    }

    /// The tracking puts a hand in the wrong place for one look: not a top, not a downswing
    func testOneWrongLookIsNotASwing() {
        var samples: [(time: Double, height: CGFloat)] = []
        for step in 0 ..< 240 { samples.append((Double(step) / 60, -0.2)) }
        samples[120].height = 1.3 // one look high, in the middle of standing at address
        samples[180].height = 1.3
        samples[181].height = 1.3
        var watcher = LiveSwingWatcher()
        XCTAssertTrue(events(for: samples, watcher: &watcher).isEmpty)
    }

    /// Bent right over to tee a ball: those looks are ignored, whatever the hands seem to do
    func testBendingOverIsIgnored() {
        var watcher = LiveSwingWatcher()
        // Learn the golfer's size standing
        for step in 0 ..< 60 { _ = watcher.frame(pose: pose(height: -0.2), timestamp: Double(step) / 60) }
        var found: [LiveSwingWatcher.Event] = []
        // Now the shoulders are at hip height, and the hands appear to do a whole swing
        for sample in swing(startingAt: 1) {
            let bent = LivePose(wrists: [CGPoint(x: 0.5, y: 0.5 - sample.height * 0.06)], shoulderY: 0.49, hipY: 0.5)
            let event = watcher.frame(pose: bent, timestamp: sample.time)
            if event != .nothing { found.append(event) }
        }
        XCTAssertTrue(found.isEmpty)
    }

    /// The golfer walks out of the picture after impact: the recording still ends on time
    func testARecordingEndsOnTimeWithNobodyInThePicture() {
        var watcher = LiveSwingWatcher()
        var found: [(Double, LiveSwingWatcher.Event)] = []
        for sample in swing() {
            let gone = found.contains { $0.1 == .confirmed }
            let event = watcher.frame(pose: gone ? nil : pose(height: sample.height), timestamp: sample.time)
            if event != .nothing { found.append((sample.time, event)) }
        }
        XCTAssertEqual(found.last?.1, .finished)
    }

    func testAddressIsReportedForTheScreen() {
        var watcher = LiveSwingWatcher()
        XCTAssertFalse(watcher.isInAddress)
        for step in 0 ..< 30 { _ = watcher.frame(pose: pose(height: -0.3), timestamp: Double(step) / 60) }
        XCTAssertTrue(watcher.isInAddress)
        _ = watcher.frame(pose: pose(height: 0.9), timestamp: 0.52)
        XCTAssertFalse(watcher.isInAddress)
    }

    // MARK: Out of sight

    /// Nobody in the picture for five seconds: out of sight, said once; back in: said once
    func testTheGolferGoingOutOfSightIsSaidOnce() {
        var sight = GolferSight(patience: 5)
        var changes: [(Double, Bool)] = []
        func look(_ saw: Bool, _ time: Double) {
            if let change = sight.look(sawBody: saw, at: time) { changes.append((time, change)) }
        }
        for step in 0 ..< 120 { look(true, Double(step) / 60) } // two seconds in the picture
        for step in 120 ..< 600 { look(false, Double(step) / 60) } // then gone for eight
        for step in 600 ..< 660 { look(true, Double(step) / 60) } // and back
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.first?.1, true)
        XCTAssertEqual(changes.first?.0 ?? 0, 2 + 5, accuracy: 0.05)
        XCTAssertEqual(changes.last?.1, false)
        XCTAssertFalse(sight.isOutOfSight)
    }

    /// A look or two with no body (the tracking loses a golfer mid-swing) is not "out of sight"
    func testAMomentWithoutABodyIsNotOutOfSight() {
        var sight = GolferSight(patience: 5)
        var changes = 0
        for step in 0 ..< 600 {
            let saw = step % 60 != 0 // one look a second finds nobody
            if sight.look(sawBody: saw, at: Double(step) / 60) != nil { changes += 1 }
        }
        XCTAssertEqual(changes, 0)
    }

    /// Never in the picture at all: out of sight after the same wait, counted from the first look
    func testNeverSeenIsOutOfSightAfterTheWait() {
        var sight = GolferSight(patience: 5)
        var at: Double?
        for step in 0 ..< 600 where at == nil {
            if sight.look(sawBody: false, at: 100 + Double(step) / 60) == true { at = 100 + Double(step) / 60 }
        }
        XCTAssertEqual(at ?? 0, 105, accuracy: 0.05)
    }
}
