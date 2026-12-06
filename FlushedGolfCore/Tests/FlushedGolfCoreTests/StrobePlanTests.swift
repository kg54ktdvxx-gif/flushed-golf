// MARK: - StrobePlanTests.swift

// FlushedGolf - The moments chosen for the multi-exposure picture (Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md)

import CoreGraphics
import Foundation
@testable import FlushedGolfCore
import Testing

struct StrobePlanTests {
    /// Club head at (0.6, 0.8), hands at (0.45, 0.6): a club 0.25 picture heights long on a square picture
    private let swing = SwingFinder.Swing(
        address: CGPoint(x: 0.6, y: 0.8),
        takeaway: .init(frameIndex: 0, time: 1.0),
        top: .init(frameIndex: 0, time: 1.8),
        impact: .init(frameIndex: 0, time: 2.1),
        peakImageSpeed: 1,
        addressHands: CGPoint(x: 0.45, y: 0.6)
    )

    /// A half circle round the hands, one mark every 1/240 s, the head slow at the top
    private func arc(seen: Bool = true) -> [StrobePlan.Mark] {
        (0 ... 360).map { step in
            let t = Double(step) / 360
            let angle = Double.pi * (0.5 + t)
            let head = CGPoint(x: 0.45 + 0.25 * cos(angle) * -1, y: 0.6 + 0.25 * sin(angle) * -1 + 0.2)
            return StrobePlan.Mark(time: 1.0 + 1.5 * t * t, head: CGPoint(x: min(max(head.x, 0.05), 0.95), y: min(max(head.y, 0.05), 0.95)), isSeen: seen)
        }
    }

    private func plan(_ marks: [StrobePlan.Mark], frameRate: Double = 240) -> Result<StrobePlan, StrobePlan.Refusal> {
        StrobePlan.make(swing: swing, marks: marks, frameRate: frameRate, aspect: 1)
    }

    @Test func copiesAreSpacedByDistanceNotTime() throws {
        let result = try plan(arc()).get()
        // The backswing 0.22 club lengths apart; the downswing, which has few frames, 0.1
        for part in [StrobePlan.Part.backswing, .downswing] {
            let copies = result.copies.filter { $0.part == part }
            let gaps = zip(copies, copies.dropFirst()).map { hypot($1.head.x - $0.head.x, $1.head.y - $0.head.y) }
            let spacing = (part == .backswing ? 0.22 : 0.1) * result.clubLength
            #expect(gaps.allSatisfy { $0 >= spacing - 1e-9 }, "never closer than the spacing")
            #expect(gaps.allSatisfy { $0 < spacing * 1.6 }, "and not much further, slow at the top or fast at the bottom")
        }
        #expect(result.copies.count >= 8)
    }

    @Test func onlySwingsFilmedAt240AreUsed() {
        #expect(plan(arc(), frameRate: 120) == .failure(.frameRate))
        #expect(plan(arc(), frameRate: 199) == .failure(.frameRate))
        // A warm phone's 240 fps clip measures a little under
        #expect((try? plan(arc(), frameRate: 228).get()) != nil)
    }

    @Test func filledInMarksAreNeverCopied() {
        #expect(plan(arc(seen: false)) == .failure(.tooFew))
    }

    @Test func aMarkThatJumpsAwayIsLeftOut() throws {
        var marks = arc()
        // The golfer's shorts: one mark far from the path
        marks[120] = .init(time: marks[120].time, head: CGPoint(x: 0.1, y: 0.1), isSeen: true)
        let result = try plan(marks).get()
        #expect(!result.copies.contains { $0.head == CGPoint(x: 0.1, y: 0.1) })
    }

    @Test func marksOnThePicturesBorderAreLeftOut() throws {
        var marks = arc()
        marks[200] = .init(time: marks[200].time, head: CGPoint(x: 0.995, y: 0.5), isSeen: true)
        let result = try plan(marks).get()
        #expect(!result.copies.contains { $0.head.x > 0.99 })
    }

    @Test func onlyFromTakeawayToTheFollowThrough() throws {
        let early = StrobePlan.Mark(time: 0.5, head: CGPoint(x: 0.6, y: 0.8), isSeen: true)
        let late = StrobePlan.Mark(time: 2.6, head: CGPoint(x: 0.2, y: 0.2), isSeen: true)
        let result = try plan([early] + arc() + [late]).get()
        #expect(result.copies.allSatisfy { $0.time >= 1.0 && $0.time <= 2.1 }, "takeaway to impact, nothing after (the owner, 2 Dec 2026)")
        #expect(result.backgroundTime == 2.1 + 0.45, "the finish is the background")
    }

    @Test func noHandsNoPicture() {
        let handless = SwingFinder.Swing(address: swing.address, takeaway: swing.takeaway, top: swing.top, impact: swing.impact, peakImageSpeed: 1)
        #expect(StrobePlan.make(swing: handless, marks: arc(), frameRate: 240, aspect: 1) == .failure(.noClubLength))
    }

    /// An import whose pose missed the hands: the grip at address stands in (2 Dec 2026)
    @Test func theGripAtAddressStandsInForTheHands() throws {
        let handless = SwingFinder.Swing(address: swing.address, takeaway: swing.takeaway, top: swing.top, impact: swing.impact, peakImageSpeed: 1)
        let still = (0 ..< 6).map { StrobePlan.Mark(time: 0.75 + Double($0) * 0.04, head: swing.address, isSeen: true, grip: CGPoint(x: 0.45, y: 0.6)) }
        let result = try StrobePlan.make(swing: handless, marks: still + arc(), frameRate: 240, aspect: 1).get()
        #expect(abs(result.clubLength - 0.25) < 1e-9, "the same length as from the hands")
    }

    @Test func copiesKnowWhichPartOfTheSwingTheyAreFrom() throws {
        let result = try plan(arc()).get()
        #expect(result.copies.allSatisfy { ($0.time < 1.8) == ($0.part == .backswing) })
        #expect(result.copies.contains { $0.part == .downswing })
        #expect(result.stamps.isEmpty, "nothing hidden, nothing stamped")
    }

    /// A swing with a real downswing's speed: up a line slowly to the top at 1.8 s, then down it to
    /// impact at 2.1 s, a mark every 1/240 s; marks between `from` and `to` filled in, as behind
    /// the golfer's arms
    private func arcHidden(from: Double, to: Double) -> [StrobePlan.Mark] {
        let bottom = CGPoint(x: 0.6, y: 0.8), top = CGPoint(x: 0.25, y: 0.15)
        return (0 ... 264).map { step in
            let time = 1.0 + Double(step) / 240
            let share = time <= 1.8 ? (time - 1.0) / 0.8 : 1 - (time - 1.8) / 0.3
            // The downswing a little to the side of the backswing, as from behind
            let side = time > 1.8 ? 0.06 : 0
            let head = CGPoint(x: bottom.x + (top.x - bottom.x) * share + side, y: bottom.y + (top.y - bottom.y) * share)
            return StrobePlan.Mark(time: time, head: head, isSeen: !(time > from && time < to))
        }
    }

    @Test func aShortHiddenStretchOfTheDownswingGetsStandIns() throws {
        let result = try plan(arcHidden(from: 1.9, to: 1.95)).get()
        #expect(!result.stamps.isEmpty)
        for stamp in result.stamps {
            #expect(stamp.part == .downswing)
            #expect(stamp.from.part == .downswing, "a stand-in is a real downswing head")
            #expect(abs(stamp.rotation) < .pi)
        }
        #expect(!result.copies.contains { $0.time > 1.9 && $0.time < 1.95 }, "no real copy where the head was hidden")
    }

    @Test func aLongHiddenStretchIsLeftEmpty() throws {
        let result = try plan(arcHidden(from: 1.84, to: 2.0)).get()
        #expect(result.stamps.isEmpty, "0.15 s is longer than the longest stamped gap")
    }

    /// Both halves of the swing are filled (the owner, 2 Dec 2026: "add extra images to fill in the gaps")
    @Test func aHiddenStretchOfTheBackswingGetsBackswingStandIns() throws {
        let result = try plan(arcHidden(from: 1.3, to: 1.42)).get()
        #expect(!result.stamps.isEmpty)
        for stamp in result.stamps {
            #expect(stamp.part == .backswing)
            #expect(stamp.from.part == .backswing, "made from a real backswing head")
        }
    }

    /// The shadow test is for heads down by the ground only: the plan says where the hands were
    /// (6 Dec 2026: against a pale sky a grey head was taken for a shadow)
    @Test func thePlanKnowsTheHandsHeight() throws {
        let result = try plan(arc()).get()
        #expect(abs(result.handsHeight - 0.6) < 1e-9)
    }

    @Test func theAppsLookIsEveryFrameButNoPileUp() {
        let review = StrobePlan.Configuration.review
        #expect(review.spacing == 0.03 && review.downswingSpacing == 0.03)
    }

    @Test func theCropIsSizedFromTheClub() throws {
        let result = try plan(arc()).get()
        #expect(abs(result.clubLength - 0.25) < 1e-9)
        #expect(abs(result.cropHalfHeight - 0.16 * 0.25) < 1e-9)
    }
}
