// MARK: - CompareTimelineTests.swift

// FlushedGolf - Compare's shared timeline (stage 5, 18 Nov 2026)
//
// Until 18 Nov a clip whose start fell before the shared start was played from its first frame at
// once, so the two swings were apart from the first loop. These pin down where each clip is at a
// shared time and when it starts.

@testable import FlushedGolf
import XCTest

final class CompareTimelineTests: XCTestCase {
    /// This swing's impact at 2.0 s of a 4 s clip; the other's at 3.0 s of a 5 s clip
    private let lined = CompareTimeline(primaryImpact: 2.0, secondaryImpact: 3.0, primaryDuration: 4, secondaryDuration: 5)

    func testLinedUpAtImpact() {
        XCTAssertTrue(lined.isSyncedAtImpact)
        XCTAssertEqual(lined.secondaryOffset, 1.0)
        // At this swing's impact, the other is at its impact too
        XCTAssertEqual(lined.clipTime(.primary, at: 2.0), 2.0)
        XCTAssertEqual(lined.clipTime(.secondary, at: 2.0), 3.0)
    }

    func testRangeCoversBothClips() {
        // The other clip starts 1 s before this one in shared time and ends at shared 4.0
        XCTAssertEqual(lined.range.lowerBound, -1.0)
        XCTAssertEqual(lined.range.upperBound, 4.0)
        let later = CompareTimeline(primaryImpact: 3.0, secondaryImpact: 1.0, primaryDuration: 4, secondaryDuration: 6)
        XCTAssertEqual(later.range.lowerBound, 0, "the other clip starts after this one: no lead-in")
        XCTAssertEqual(later.range.upperBound, 8.0, "the other clip ends 2 s after this one's start plus its 6 s")
    }

    func testAClipThatHasNotStartedWaitsOnItsFirstFrame() {
        // At the shared start (-1.0) this clip is a second before its own start
        XCTAssertEqual(lined.clipTime(.primary, at: -1.0), -1.0)
        XCTAssertEqual(lined.shownTime(.primary, at: -1.0), 0, "shows its first frame")
        XCTAssertEqual(lined.startDelay(.primary, from: -1.0), 1.0, "starts a shared second later")
        XCTAssertEqual(lined.startDelay(.secondary, from: -1.0), 0, "the other is already running")
        XCTAssertEqual(lined.startDelay(.primary, from: 0.5), 0)
    }

    func testAClipThatHasEndedHoldsItsLastFrame() {
        let ends = CompareTimeline(primaryImpact: 1.0, secondaryImpact: 1.0, primaryDuration: 2, secondaryDuration: 5)
        XCTAssertEqual(ends.shownTime(.primary, at: 4.0), 2.0)
        XCTAssertEqual(ends.shownTime(.secondary, at: 4.0), 4.0)
    }

    func testWithoutBothImpactsTheyLineUpAtTheStart() {
        let start = CompareTimeline(primaryImpact: 2.0, secondaryImpact: nil, primaryDuration: 4, secondaryDuration: 5)
        XCTAssertFalse(start.isSyncedAtImpact)
        XCTAssertEqual(start.secondaryOffset, 0)
        XCTAssertEqual(start.range, 0 ... 5)
    }

    /// The playhead comes from the host clock both players were started on, so a loop or a slow
    /// seek can't leave it on one player's time
    func testPlayheadFromTheSharedClock() {
        XCTAssertEqual(CompareTimeline.position(from: -1.0, rate: 0.5, elapsed: 2.0), 0.0)
        XCTAssertEqual(CompareTimeline.position(from: 1.0, rate: 0.25, elapsed: -0.05), 1.0, "before the start moment it stays put")
    }

    /// Both clips reach impact at the same shared moment from any start: the delay before the later
    /// clip starts plus its own time to impact equals the other's time to impact
    func testBothReachImpactTogetherFromTheSharedStart() {
        let start = lined.range.lowerBound
        let primaryArrives = lined.startDelay(.primary, from: start) + (2.0 - lined.shownTime(.primary, at: start))
        let secondaryArrives = lined.startDelay(.secondary, from: start) + (3.0 - lined.shownTime(.secondary, at: start))
        XCTAssertEqual(primaryArrives, secondaryArrives, accuracy: 1e-9)
    }
}
