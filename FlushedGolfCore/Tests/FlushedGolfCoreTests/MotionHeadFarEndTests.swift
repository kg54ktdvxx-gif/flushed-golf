// MARK: - MotionHeadFarEndTests.swift

// FlushedGolf - The detector's point is the club's far end (2 Dec 2026)
//
// On the driver swing of 2 Dec the detector's mark slid down the shaft for 0.07 s in the late
// backswing while the blurred head swung on, and the motion stage took the marks as sure. The
// motion stage saw the head further out on the same line from the hands
// (TestResults/seen-only-path-2026-12-02, beyond.py).

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Motion head finder: the club's far end")
struct MotionHeadFarEndTests {
    private typealias Scene = MotionHeadFinderTests

    private let finder = MotionHeadFinder(clubLength: 100)
    private let hand = CGPoint(x: 0, y: 0)

    private func candidate(_ x: Double, _ y: Double, density: Double = 0.9) -> MotionHeadFinder.Candidate {
        .init(position: CGPoint(x: x, y: y), density: density, shaft: 0.5)
    }

    @Test("A dense place further out on the line from the hands puts the mark on the shaft")
    func furtherOutOnTheSameLine() {
        let head = CGPoint(x: 60, y: 0)
        #expect(finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(100, 3)]))
        // 0.15 club lengths further is enough; less is not
        #expect(finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(75, 0)]))
        #expect(!finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(74, 0)]))
    }

    @Test("Not off the line, not nearer the hands, not a faint place")
    func onlyWhereTheClubGoesOn() {
        let head = CGPoint(x: 60, y: 0)
        // 6 degrees off the line
        let off = 100 * Double.pi / 180 * 6
        #expect(!finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(100 * cos(off / 100), off)]))
        #expect(!finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(30, 0)]))
        #expect(!finder.isOnTheShaft(head: head, hand: hand, candidates: [candidate(100, 0, density: 0.79)]))
        #expect(!finder.isOnTheShaft(head: head, hand: hand, candidates: []))
    }

    /// The drawn swing of `MotionHeadFinderTests`: the detector sure of the head all along, except
    /// frames 30 to 44, where its mark is 60% of the way from the hands to the head
    @Test("Sure marks on the shaft are dropped and the path takes the head further out")
    func thePathTakesTheHead() {
        let slid = 30 ... 44
        func mark(_ frame: Int) -> CGPoint {
            let tip = Scene.tip(frame)
            guard slid.contains(frame) else { return tip }
            return CGPoint(x: Scene.hands.x + 0.6 * (tip.x - Scene.hands.x), y: Scene.hands.y + 0.6 * (tip.y - Scene.hands.y))
        }
        let scene = Scene.look(detector: mark)
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in Scene.frames {
            heads[frame] = .init(position: mark(frame), confidence: 0.8, withinReach: true, support: scene.support[frame])
        }
        let finder = MotionHeadFinder(clubLength: Scene.clubLength)
        // As before: the marks on the shaft are taken as sure
        let before = finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        #expect(!before.sure.isDisjoint(with: Set(slid)), "without the rule the shaft marks are sure")

        let onTheShaft = Set(Scene.frames.filter { frame in
            finder.isOnTheShaft(head: mark(frame), hand: Scene.hands, candidates: scene.candidates[frame] ?? [])
        })
        #expect(onTheShaft.count >= 13, "\(onTheShaft.count) of 15 slid frames found")
        #expect(onTheShaft.isSubset(of: Set(slid)), "no right mark is taken for the shaft: \(onTheShaft.subtracting(slid).sorted())")

        let path = finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: heads, onTheShaft: onTheShaft)
        #expect(path.sure.isDisjoint(with: onTheShaft))
        #expect(onTheShaft.isSubset(of: path.contradicted), "the shaft marks are dropped")
        let onTheHead = onTheShaft.compactMap { frame in path.sightings[frame].map { Scene.apart($0.position, Scene.tip(frame)) } }
        #expect(onTheHead.count >= onTheShaft.count - 1, "\(onTheHead.count) of \(onTheShaft.count) seen by the path")
        #expect(onTheHead.allSatisfy { $0 <= 0.08 * Scene.clubLength }, "furthest from the head: \(onTheHead.max() ?? 0) px")
    }
}
