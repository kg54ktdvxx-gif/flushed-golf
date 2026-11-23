// MARK: - MotionHeadFinderTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The club head from what moves in the picture (`MotionHeadFinder`): a drawn club swinging over a
// background that does not move. The numbers on real footage are in
// Docs/SWING_TRACKING_REPORT_2026-11-15.md, "Motion follower".

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Motion head finder")
struct MotionHeadFinderTests {
    static let width = 320
    static let height = 400
    static let clubLength = 120.0
    static let hands = CGPoint(x: 160, y: 210)
    static let frames = 0 ..< 90

    /// Where the head is on frame `frame`: a steady sweep of a twentieth of a club length a frame
    static func angle(_ frame: Int) -> Double { -2.6 + 0.05 * Double(frame) }

    /// The club's far end, the point the detector marks
    static func tip(_ frame: Int) -> CGPoint {
        let reach = clubLength + 6
        return CGPoint(x: Double(hands.x) + reach * cos(angle(frame)), y: Double(hands.y) + reach * sin(angle(frame)))
    }

    /// A background with some texture, the same on every frame
    static let background: [UInt8] = {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0 ..< height {
            for x in 0 ..< width {
                pixels[y * width + x] = UInt8(110 + 25 * sin(Double(x) / 9) * cos(Double(y) / 13))
            }
        }
        return pixels
    }()

    /// One frame: the background (moved sideways by `pan` pixels), a bright shaft, a dark head, and
    /// optionally a head-sized patch that blinks on and off two thirds of a club from the hands
    static func picture(_ frame: Int, pan: Int = 0, blinking: Bool = false) -> [UInt8] {
        var pixels = background
        if pan != 0 {
            for y in 0 ..< height {
                for x in 0 ..< width {
                    pixels[y * width + x] = background[y * width + (x + pan * frame + 4 * width) % width]
                }
            }
        }
        let direction = (cos(angle(frame)), sin(angle(frame)))
        for step in stride(from: 8.0, through: clubLength, by: 0.5) {
            let x = Int(Double(hands.x) + step * direction.0), y = Int(Double(hands.y) + step * direction.1)
            for dy in 0 ... 1 { for dx in 0 ... 1 where x + dx < width && y + dy < height && x >= 0 && y >= 0 { pixels[(y + dy) * width + x + dx] = 230 } }
        }
        let head = (Double(hands.x) + clubLength * direction.0, Double(hands.y) + clubLength * direction.1)
        for y in max(0, Int(head.1) - 7) ... min(height - 1, Int(head.1) + 7) {
            for x in max(0, Int(head.0) - 7) ... min(width - 1, Int(head.0) + 7) where hypot(Double(x) - head.0, Double(y) - head.1) <= 6 {
                pixels[y * width + x] = 15
            }
        }
        if blinking, (frame / 4) % 2 == 0 {
            for y in 259 ..< 271 { for x in 209 ..< 221 { pixels[y * width + x] = 20 } }
        }
        return pixels
    }

    struct Scene {
        var candidates: [Int: [MotionHeadFinder.Candidate]] = [:]
        var support: [Int: Double] = [:]
        /// What is changing under each of the detector's other proposals on a frame
        var otherSupport: [Int: [Double]] = [:]
        var changed: [Double] = []
    }

    /// Runs the extractor over the drawn swing; `detector` gives the detector's head per frame,
    /// `others` its other proposals
    static func look(
        pan: Int = 0, blinking: Bool = false, detector: (Int) -> CGPoint? = { _ in nil }, others: (Int) -> [CGPoint] = { _ in [] }
    ) -> Scene {
        let finder = MotionHeadFinder(clubLength: clubLength)
        let extractor = MotionHeadFinder.Extractor(width: width, height: height, finder: finder)
        for frame in frames { extractor.add(picture(frame, pan: pan, blinking: blinking), at: frame) }
        var scene = Scene()
        for frame in frames {
            guard let findings = extractor.findings(at: frame, hand: hands, detector: detector(frame), others: others(frame)) else { continue }
            scene.candidates[frame] = findings.candidates
            if let support = findings.support { scene.support[frame] = support }
            if !findings.otherSupport.isEmpty { scene.otherSupport[frame] = findings.otherSupport }
            if let changed = findings.changedShare { scene.changed.append(changed) }
        }
        return scene
    }

    static func apart(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

    @Test("A moving head is listed at its far end; nothing else scores higher")
    func findsTheMovingHead() throws {
        let scene = Self.look()
        var hits = 0
        for frame in 30 ..< 60 {
            let best = try #require(scene.candidates[frame]?.first, "no candidate on frame \(frame)")
            if Self.apart(best.position, Self.tip(frame)) <= 0.06 * Self.clubLength { hits += 1 }
            #expect(best.shaft > 0.3, "frame \(frame): shaft \(best.shaft)")
        }
        #expect(hits >= 28, "\(hits) of 30 frames with the best candidate on the head")
    }

    @Test("On a still camera only the club changes; on a moving one most of the picture does")
    func tellsAStillCameraFromAMovingOne() {
        let still = Self.look().changed.sorted()
        let moving = Self.look(pan: 3).changed.sorted()
        #expect(still[still.count / 2] < 0.05, "still camera: \(still[still.count / 2])")
        #expect(moving[moving.count / 2] > 0.25, "moving camera: \(moving[moving.count / 2])")
    }

    @Test("The path crosses a stretch the detector missed, on the head")
    func bridgesTheDetectorsGap() {
        // The detector has the head for the first and last twelve frames and nothing between
        let seen: (Int) -> CGPoint? = { $0 < 12 || $0 >= 78 ? Self.tip($0) : nil }
        let scene = Self.look(blinking: true, detector: seen)
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in Self.frames {
            if let point = seen(frame) {
                heads[frame] = .init(position: point, confidence: 0.9, withinReach: true, support: scene.support[frame])
            }
        }
        let finder = MotionHeadFinder(clubLength: Self.clubLength)
        let path = finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        #expect(path.sure.contains(8) && path.sure.contains(80))
        let between = (12 ..< 78).compactMap { frame in path.sightings[frame].map { Self.apart($0.position, Self.tip(frame)) } }
        #expect(between.count >= 55, "\(between.count) of 66 missed frames seen")
        #expect(between.allSatisfy { $0 <= 0.08 * Self.clubLength }, "furthest from the head: \(between.max() ?? 0) px")
        // The patch that blinks is in the same place all along: never the head
        #expect(path.sightings.values.allSatisfy { Self.apart($0.position, CGPoint(x: 215, y: 265)) > 25 })
    }

    @Test("A confident detector head on something still is not sure, and is contradicted by the path")
    func rejectsAHeadOnSomethingStill() {
        // From frame 30 to 60 the detector points at one spot within the club's reach where nothing moves
        let post = CGPoint(x: 70, y: 120)
        let seen: (Int) -> CGPoint? = { frame in
            if frame < 12 || frame >= 78 { return Self.tip(frame) }
            return (30 ..< 60).contains(frame) ? post : nil
        }
        let scene = Self.look(detector: seen)
        for frame in 35 ..< 55 { #expect((scene.support[frame] ?? 1) < 0.03, "frame \(frame): support \(scene.support[frame] ?? -1)") }
        #expect((scene.support[5] ?? 0) > 0.03)

        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in Self.frames {
            if let point = seen(frame) {
                heads[frame] = .init(position: point, confidence: 0.9, withinReach: true, support: scene.support[frame])
            }
        }
        let finder = MotionHeadFinder(clubLength: Self.clubLength)
        let path = finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        #expect(path.sure.isDisjoint(with: Set(30 ..< 60)))
        let contradicted = (30 ..< 60).filter { path.contradicted.contains($0) }.count
        #expect(contradicted >= 26, "\(contradicted) of 30 frames on the post contradicted")
        // And none of the detector's real heads is
        #expect(path.contradicted.isDisjoint(with: Set(0 ..< 12).union(78 ..< 90)))

        // Break the rule on purpose: tell it something is changing under the post, and the post
        // becomes a place the path may hold on to
        var trusting = heads
        for frame in 30 ..< 60 { trusting[frame]?.support = 0.5 }
        #expect(!finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: trusting).sure.isDisjoint(with: Set(30 ..< 60)))
    }

    @Test("A detector head on something still is dropped across a stretch the path passed over at rest")
    func rejectsAStillHeadWhileTheClubIsAtRest() {
        // The path has the club at one place before and after twenty quiet frames (the top of the
        // backswing); the detector points somewhere else all through them, with nothing changing there
        let finder = MotionHeadFinder(clubLength: 100)
        let rest = CGPoint(x: 200, y: 100), post = CGPoint(x: 240, y: 60)
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in 0 ..< 10 { heads[frame] = .init(position: CGPoint(x: 200 - 3 * CGFloat(10 - frame), y: 100), confidence: 0.9, withinReach: true, support: 0.5) }
        for frame in 10 ..< 30 { heads[frame] = .init(position: post, confidence: 0.9, withinReach: true, support: 0) }
        for frame in 30 ..< 40 { heads[frame] = .init(position: CGPoint(x: 200, y: 100 + 3 * CGFloat(frame - 29)), confidence: 0.9, withinReach: true, support: 0.5) }
        _ = rest
        let path = finder.track(frames: 0 ... 39, candidates: [:], heads: heads)
        #expect(path.sure.contains(9) && path.sure.contains(30))
        #expect((10 ..< 30).allSatisfy { path.contradicted.contains($0) }, "\((10 ..< 30).filter { path.contradicted.contains($0) }.count) of 20 dropped")
        // A still head where the club was left is not dropped: it may well be the club at rest
        var resting = heads
        for frame in 10 ..< 30 { resting[frame] = .init(position: CGPoint(x: 201, y: 101), confidence: 0.9, withinReach: true, support: 0) }
        #expect(finder.track(frames: 0 ... 39, candidates: [:], heads: resting).contradicted.isEmpty)
    }

    @Test("The detector need not have run on every frame: heads four frames apart still hold the path")
    func holdsOnToSparseDetectorFrames() {
        // The detector ran on every fourth frame only, and has the head near the start and the end
        let seen: (Int) -> CGPoint? = { ($0 < 16 || $0 >= 74) && $0 % 4 == 0 ? Self.tip($0) : nil }
        let scene = Self.look(detector: seen)
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in Self.frames {
            if let point = seen(frame) { heads[frame] = .init(position: point, confidence: 0.9, withinReach: true, support: scene.support[frame]) }
        }
        let finder = MotionHeadFinder(clubLength: Self.clubLength)
        let path = finder.track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        #expect(path.sure.contains(8) && path.sure.contains(76), "sure: \(path.sure.sorted())")
        // Every frame between the detector's, not only the long gap in the middle, gets the head from the picture
        let between = (1 ..< 88).filter { $0 % 4 != 0 || (16 ..< 74).contains($0) }
        let apart = between.compactMap { frame in path.sightings[frame].map { Self.apart($0.position, Self.tip(frame)) } }
        #expect(apart.count >= between.count * 8 / 10, "\(apart.count) of \(between.count) frames seen")
        #expect(apart.allSatisfy { $0 <= 0.08 * Self.clubLength }, "furthest from the head: \(apart.max() ?? 0) px")
        // Further apart than the limit and they are no longer neighbours: nothing to hold on to
        var strict = MotionHeadFinder.Configuration()
        strict.anchorMaxGap = 2
        #expect(MotionHeadFinder(clubLength: Self.clubLength, configuration: strict).track(frames: 0 ... 89, candidates: scene.candidates, heads: heads).sure.isEmpty)
    }

    @Test("With no sure frame to hold on to there is no path")
    func needsSomewhereToStart() {
        let scene = Self.look()
        let path = MotionHeadFinder(clubLength: Self.clubLength).track(frames: 0 ... 89, candidates: scene.candidates, heads: [:])
        #expect(path.sightings.isEmpty && path.sure.isEmpty && path.contradicted.isEmpty)
    }

    @Test("From one sure end the path runs on while it keeps seeing the head")
    func runsOnFromOneEnd() {
        let seen: (Int) -> CGPoint? = { $0 < 12 ? Self.tip($0) : nil }
        let scene = Self.look(detector: seen)
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in 0 ..< 12 { heads[frame] = .init(position: Self.tip(frame), confidence: 0.9, withinReach: true, support: scene.support[frame]) }
        let path = MotionHeadFinder(clubLength: Self.clubLength).track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        let onward = (12 ..< 80).compactMap { frame in path.sightings[frame].map { Self.apart($0.position, Self.tip(frame)) } }
        #expect(onward.count >= 55, "\(onward.count) frames after the last sure one")
        #expect(onward.allSatisfy { $0 <= 0.08 * Self.clubLength })
    }

    // MARK: - The detector's other proposals

    /// The club comes to rest, stays twenty frames and leaves (the top of the backswing). All
    /// through them the detector's most confident head is on a lamp, 58 px away.
    static let lamp = CGPoint(x: 240, y: 60)
    static func restWithALamp() -> [Int: MotionHeadFinder.Head] {
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in 0 ..< 10 { heads[frame] = .init(position: CGPoint(x: 200 - 3 * CGFloat(10 - frame), y: 100), confidence: 0.9, withinReach: true, support: 0.5) }
        for frame in 10 ..< 30 { heads[frame] = .init(position: lamp, confidence: 0.9, withinReach: true, support: 0) }
        for frame in 30 ..< 40 { heads[frame] = .init(position: CGPoint(x: 200, y: 100 + 3 * CGFloat(frame - 29)), confidence: 0.9, withinReach: true, support: 0.5) }
        return heads
    }

    /// One other proposal on each of the twenty frames
    static func proposed(_ point: CGPoint, changing: Double, withinReach: Bool = true) -> [Int: [MotionHeadFinder.Head]] {
        Dictionary(uniqueKeysWithValues: (10 ..< 30).map {
            ($0, [MotionHeadFinder.Head(position: point, confidence: 0.25, withinReach: withinReach, support: changing)])
        })
    }

    @Test("Where the detector's most confident head is on a lamp, its other proposal where the club rests is the head")
    func takesTheProposalWhereTheClubRests() {
        let finder = MotionHeadFinder(clubLength: 100)
        // The real head, proposed second and faintly, a few pixels from where the path left the club
        let path = finder.track(
            frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: Self.proposed(CGPoint(x: 204, y: 105), changing: 0.4)
        )
        #expect((10 ..< 30).allSatisfy { path.taken[$0] == 0 }, "\(path.taken.count) of 20 taken")
        // Replaced, not dropped
        #expect(path.contradicted.isEmpty)
        // The path holds those heads, as it does the ones it was sure of
        #expect(path.held.isSuperset(of: Set(10 ..< 30)) && path.held.contains(5) && path.held.contains(35))

        // Break the rule on purpose: the same proposal somewhere the club is not. None is taken,
        // and the lamp is dropped as it was before there were other proposals.
        let elsewhere = finder.track(
            frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: Self.proposed(CGPoint(x: 150, y: 180), changing: 0.4)
        )
        #expect(elsewhere.taken.isEmpty)
        #expect((10 ..< 30).allSatisfy { elsewhere.contradicted.contains($0) })
        #expect(elsewhere.held.isDisjoint(with: Set(10 ..< 30)))
    }

    @Test("The path waits through a rest of forty frames at the top; held to thirty it has to go by way of the lamp")
    func waitsThroughALongRest() {
        // As above, with the club at rest for forty frames (a sixth of a second) and the detector on the lamp all through
        var heads: [Int: MotionHeadFinder.Head] = [:]
        for frame in 0 ..< 10 { heads[frame] = .init(position: CGPoint(x: 200 - 3 * CGFloat(10 - frame), y: 100), confidence: 0.9, withinReach: true, support: 0.5) }
        for frame in 10 ..< 50 { heads[frame] = .init(position: Self.lamp, confidence: 0.9, withinReach: true, support: 0) }
        for frame in 50 ..< 60 { heads[frame] = .init(position: CGPoint(x: 200, y: 100 + 3 * CGFloat(frame - 49)), confidence: 0.9, withinReach: true, support: 0.5) }
        let path = MotionHeadFinder(clubLength: 100).track(frames: 0 ... 59, candidates: [:], heads: heads)
        #expect((10 ..< 50).allSatisfy { path.contradicted.contains($0) }, "\((10 ..< 50).filter { path.contradicted.contains($0) }.count) of 40 dropped")
        #expect(path.sightings.isEmpty)

        // The limit as it was until 22 Nov 2026: the only way across is through the lamp
        var short = MotionHeadFinder.Configuration()
        short.slowSkip = 30
        let before = MotionHeadFinder(clubLength: 100, configuration: short).track(frames: 0 ... 59, candidates: [:], heads: heads)
        #expect(before.sightings.values.contains { Self.apart($0.position, Self.lamp) < 1 })
        #expect(!(10 ..< 50).allSatisfy { before.contradicted.contains($0) })
    }

    @Test("With nothing changing under it, another proposal is the head only right where the club rests")
    func aStillProposalMustBeWhereTheClubRests() {
        let finder = MotionHeadFinder(clubLength: 100)
        // The club rests between (197, 100) and (200, 103). A proposal on that line, nothing changing: the head at rest
        let onIt = finder.track(
            frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: Self.proposed(CGPoint(x: 199, y: 103), changing: 0)
        )
        #expect((10 ..< 30).allSatisfy { onIt.taken[$0] == 0 })
        // Ten pixels off it (more than `stillReach`, 6 px): something else that does not move
        let beside = CGPoint(x: 208, y: 108)
        let off = finder.track(frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: Self.proposed(beside, changing: 0))
        #expect(off.taken.isEmpty)
        #expect((10 ..< 30).allSatisfy { off.contradicted.contains($0) })
        // The same place with the picture changing under it is near enough (within 0.15 of the club's length)
        let moving = finder.track(frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: Self.proposed(beside, changing: 0.4))
        #expect((10 ..< 30).allSatisfy { moving.taken[$0] == 0 })
    }

    @Test("Of two proposals that fit, the nearer to where the path has the club; one out of the hands' reach, never")
    func choosesBetweenProposals() {
        let finder = MotionHeadFinder(clubLength: 100)
        var two: [Int: [MotionHeadFinder.Head]] = [:]
        for frame in 10 ..< 30 {
            two[frame] = [
                .init(position: CGPoint(x: 210, y: 110), confidence: 0.4, withinReach: true, support: 0.4),
                .init(position: CGPoint(x: 200, y: 102), confidence: 0.2, withinReach: true, support: 0.4),
            ]
        }
        let path = finder.track(frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(), alternates: two)
        #expect((10 ..< 30).allSatisfy { path.taken[$0] == 1 })

        let outOfReach = finder.track(
            frames: 0 ... 39, candidates: [:], heads: Self.restWithALamp(),
            alternates: Self.proposed(CGPoint(x: 204, y: 105), changing: 0.4, withinReach: false)
        )
        #expect(outOfReach.taken.isEmpty)
    }

    @Test("Where its most confident head is where the path has the club, the other proposals are left alone")
    func leavesAHeadThatFitsAlone() {
        let finder = MotionHeadFinder(clubLength: 100)
        var resting = Self.restWithALamp()
        for frame in 10 ..< 30 { resting[frame] = .init(position: CGPoint(x: 201, y: 101), confidence: 0.9, withinReach: true, support: 0) }
        let path = finder.track(frames: 0 ... 39, candidates: [:], heads: resting, alternates: Self.proposed(CGPoint(x: 204, y: 105), changing: 0.4))
        #expect(path.taken.isEmpty && path.contradicted.isEmpty)
    }

    @Test("A most confident head on something that moves gives way to the proposal where the club rests, and stays when there is none")
    func aMovingRivalGivesWay() {
        // For six frames of the rest the detector's most confident is a cap, well away. A cap
        // moves a little: the picture changes under it, so on its own it is not dropped (and it
        // is too far off, for too short a time, for the path to go there).
        let finder = MotionHeadFinder(clubLength: 100)
        var onACap = Self.restWithALamp()
        for frame in 10 ..< 30 { onACap[frame] = nil }
        for frame in 16 ..< 22 { onACap[frame] = .init(position: CGPoint(x: 300, y: 180), confidence: 0.45, withinReach: true, support: 0.4) }
        let alone = finder.track(frames: 0 ... 39, candidates: [:], heads: onACap)
        #expect(alone.contradicted.isEmpty && alone.taken.isEmpty && alone.sightings.isEmpty)

        let real = Self.proposed(CGPoint(x: 204, y: 105), changing: 0.4).filter { (16 ..< 22).contains($0.key) }
        let path = finder.track(frames: 0 ... 39, candidates: [:], heads: onACap, alternates: real)
        #expect((16 ..< 22).allSatisfy { path.taken[$0] == 0 }, "\(path.taken.keys.sorted())")
        #expect(path.contradicted.isEmpty)
    }

    @Test("Where the path saw the club moving, the proposal on it is the head and the one on the post is not")
    func takesTheProposalThePathSawMoving() {
        // From frame 30 to 60 the detector's most confident is a post where nothing moves, and its
        // other proposal is the real head
        let post = CGPoint(x: 70, y: 120)
        let seen: (Int) -> CGPoint? = { frame in
            if frame < 12 || frame >= 78 { return Self.tip(frame) }
            return (30 ..< 60).contains(frame) ? post : nil
        }
        let scene = Self.look(detector: seen, others: { (30 ..< 60).contains($0) ? [Self.tip($0)] : [] })
        // What the picture says about the two: nothing changes under the post, the head's place does
        for frame in 35 ..< 55 {
            #expect((scene.support[frame] ?? 1) < 0.03)
            #expect((scene.otherSupport[frame]?.first ?? 0) >= 0.03, "frame \(frame): \(scene.otherSupport[frame]?.first ?? -1) under the real head")
        }
        var heads: [Int: MotionHeadFinder.Head] = [:], alternates: [Int: [MotionHeadFinder.Head]] = [:]
        for frame in Self.frames {
            if let point = seen(frame) { heads[frame] = .init(position: point, confidence: 0.9, withinReach: true, support: scene.support[frame]) }
            if (30 ..< 60).contains(frame) {
                alternates[frame] = [.init(position: Self.tip(frame), confidence: 0.3, withinReach: true, support: scene.otherSupport[frame]?.first)]
            }
        }
        let path = MotionHeadFinder(clubLength: Self.clubLength).track(frames: 0 ... 89, candidates: scene.candidates, heads: heads, alternates: alternates)
        let taken = (30 ..< 60).filter { path.taken[$0] == 0 }.count
        #expect(taken >= 26, "\(taken) of 30 frames take the real head")
        #expect(path.contradicted.isDisjoint(with: Set(path.taken.keys)))
        // The other proposals took no part in finding the path: it is the one found without them
        let without = MotionHeadFinder(clubLength: Self.clubLength).track(frames: 0 ... 89, candidates: scene.candidates, heads: heads)
        #expect(path.sightings.keys.sorted() == without.sightings.keys.sorted())
        #expect(path.sightings.allSatisfy { frame, sighting in without.sightings[frame].map { Self.apart($0.position, sighting.position) < 1e-9 } ?? false })
        #expect(path.contradicted.union(path.taken.keys) == without.contradicted)
    }
}
