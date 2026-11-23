// MARK: - SwingFinderTwoCameraTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The swing finder on a golfer seen from further back, face on and down the line.
//
// `TwoCameraFinder.lzfse` is what the finder was given on the 121 moments of the owner's range
// session of 15 Nov 2026 (see `SwingLocatorTests`): the detector's club heads on the frames
// analysed one by one, each with the middle of the wrists when the pose found them, the golfer's
// height (eyes to ankles, 0.18–0.41 of the picture) and when the strike was heard in the cut-out.
// The two phones' clips were lined up by sound, so a moment's two views share a clock to within a
// frame or two. Nothing here was labelled by hand: `swing` is the travel rule described in
// `SwingLocatorTests`, the strike sound checks impact, and the other view checks the top.
// Made with `MLTraining/Scripts/two_camera_fixtures.py`; only numbers are stored, no pictures.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing finder, two cameras")
struct SwingFinderTwoCameraTests {
    struct Moment: Decodable {
        let name: String
        let view: String
        let pair: Int
        let swing: Bool
        let golferHeight: CGFloat?
        /// When the strike was heard, seconds into the cut-out
        let sound: TimeInterval
        /// [frame, time, x, y] or [frame, time, x, y, hands x, hands y]
        let samples: [[Double]]

        var finderSamples: [SwingFinder.Sample] {
            samples.map {
                SwingFinder.Sample(
                    frameIndex: Int($0[0]),
                    time: $0[1],
                    position: CGPoint(x: $0[2], y: $0[3]),
                    hands: $0.count >= 6 ? CGPoint(x: $0[4], y: $0[5]) : nil
                )
            }
        }

        func swings(_ finder: SwingFinder = SwingFinder(), measured: Bool = true) -> [SwingFinder.Swing] {
            finder.findSwings(in: finderSamples, aspect: SwingFinderTwoCameraTests.aspect, golferHeight: measured ? golferHeight : nil)
        }
    }

    /// Both phones filmed 1080 × 1920
    static let aspect: CGFloat = 1080.0 / 1920.0

    static let moments: [Moment] = {
        guard let url = Bundle.module.url(forResource: "TwoCameraFinder", withExtension: "lzfse")
            ?? Bundle.module.url(forResource: "TwoCameraFinder", withExtension: "lzfse", subdirectory: "SwingSet"),
            let json = try? (Data(contentsOf: url) as NSData).decompressed(using: .lzfse) as Data,
            let moments = try? JSONDecoder().decode([Moment].self, from: json)
        else { return [] }
        return moments
    }()

    /// Real swings the finder does not report, by clip, with why. Both are slow backswings that
    /// began as the cut-out's every-frame stretch did, 2.5 s and more before the strike, so the
    /// 0.3 s of rest at address the finder asks for is not in what it was given.
    static let notFollowed: [String: String] = [
        "P1_S06_face_on": "the head rests for under 0.3 s after the every-frame stretch starts",
        "P3_S02_face_on": "the head is already moving back when the every-frame stretch starts",
    ]

    // MARK: - Every real swing, nothing else

    @Test("Every real swing is found, in both views", arguments: ["face_on", "down_the_line"])
    func findsEverySwing(view: String) throws {
        let real = Self.moments.filter { $0.view == view && $0.swing }
        #expect(real.count == 91)
        let missed = real.filter { $0.swings().isEmpty }.map { "\($0.name)_\($0.view)" }
        #expect(Set(missed) == Set(Self.notFollowed.keys.filter { $0.hasSuffix(view) }), "Missed \(missed.sorted())")
    }

    @Test("A clap, a waggle or a neighbour's shot is not a swing")
    func nothingElseIsASwing() {
        let found = Self.moments.filter { !$0.swing && !$0.swings().isEmpty }.map { "\($0.name) \($0.view)" }
        #expect(found.isEmpty, "\(found)")
    }

    @Test("One swing per cut-out")
    func oneSwingEach() {
        let several = Self.moments.filter { $0.swings().count > 1 }.map { "\($0.name) \($0.view)" }
        #expect(several.isEmpty, "\(several)")
    }

    // MARK: - Impact against the strike sound

    /// Sound takes about 3 ms a metre to reach the phone, and each view's impact is called a
    /// steady few frames before the sound; what matters is that no swing is far from the others
    /// filmed from the same place.
    @Test("Impact is within 15 ms of where the strike sound puts it, for every swing of a setup")
    func impactAgreesWithTheSound() {
        for view in ["face_on", "down_the_line"] {
            for pair in 1 ... 8 {
                let lags = Self.moments
                    .filter { $0.view == view && $0.pair == pair && $0.swing }
                    .compactMap { moment in moment.swings().last.map { (moment.name, $0.impact.time - moment.sound) } }
                guard lags.count >= 3 else { continue }
                let middle = lags.map(\.1).sorted()[lags.count / 2]
                #expect((-0.045 ... 0.010).contains(middle), "pair \(pair) \(view): impact \(Int(middle * 1000)) ms from the sound")
                for (name, lag) in lags {
                    #expect(abs(lag - middle) <= 0.015, "\(name) \(view): \(Int((lag - middle) * 1000)) ms from its setup's usual")
                }
            }
        }
    }

    // MARK: - The limits before 15 Nov 2026, broken on purpose

    @Test("Measured against the picture, the smallest golfer's wedge swings are too slow to count")
    func pictureLimitsMissTheSmallGolfer() {
        let real = Self.moments.filter { $0.view == "face_on" && $0.pair == 6 && $0.swing }
        let measured = real.count(where: { !$0.swings().isEmpty })
        let assumed = real.count(where: { !$0.swings(measured: false).isEmpty })
        #expect(assumed < measured, "\(assumed) with the golfer assumed a third of the picture, \(measured) measured")
    }

    @Test("Without the path between samples, swings whose head was lost at the ball are missed")
    func samplesAloneMissLostImpacts() {
        var configuration = SwingFinder.Configuration()
        configuration.maxPathGap = 0
        let samplesOnly = SwingFinder(configuration: configuration)
        let real = Self.moments.filter { $0.swing }
        let withPath = real.count(where: { !$0.swings().isEmpty })
        let without = real.count(where: { !$0.swings(samplesOnly).isEmpty })
        #expect(without < withPath, "\(without) from samples alone, \(withPath) with the path between them")
    }

    // MARK: - Reach, on the same clips

    /// Heads further from the hands than 1.2 times the swing's own club, per clip of a real swing.
    /// The fixture's samples are the trail stage's heads (the detector's, above the floor); the
    /// middle of the wrists stands in for both.
    static func beyondReach(view: String, pairs: ClosedRange<Int>) -> Int {
        moments.filter { $0.view == view && $0.swing && pairs.contains($0.pair) }.reduce(0) { total, moment in
            guard let swing = moment.swings().last, let golfer = moment.golferHeight else { return total }
            let heads = moment.finderSamples.map { sample in
                ClubTrailPostProcessor.Observation(
                    frameIndex: sample.frameIndex, timestamp: sample.time, position: sample.position,
                    confidence: 0.8, source: .yolo, headBox: .zero,
                    leftWrist: sample.hands, leftWristConfidence: sample.hands == nil ? 0 : 1
                )
            }
            let reach = ClubTrailPostProcessor.Reach(golferHeight: golfer, aspect: aspect)
                .measuring(heads, backswing: swing.takeaway.time ... swing.top.time, minConfidence: 0)
            let window = (swing.takeaway.time - 0.5) ... (swing.impact.time + 1.0)
            return total + heads.count(where: { window.contains($0.timestamp) && (reach.reach(of: $0) ?? 0) > reach.maxReach })
        }
    }

    @Test("The club-length limit drops nothing down the line or where nothing stands behind the golfer")
    func reachKeepsRealHeads() {
        #expect(Self.beyondReach(view: "down_the_line", pairs: 1 ... 8) == 0)
        // Face-on setups 1–3: trees behind, no pole in the club's way
        #expect(Self.beyondReach(view: "face_on", pairs: 1 ... 3) == 0)
    }

    @Test("It drops the heads on the pole behind the far face-on setups")
    func reachDropsThePole() {
        // 6–8: a floodlight pole stands where the follow-through passes. Under the 1.4 ceiling
        // alone most of these stayed.
        let dropped = Self.beyondReach(view: "face_on", pairs: 6 ... 8)
        #expect(dropped >= 500, "\(dropped)")
    }

    // MARK: - The rules themselves

    /// A club head on a circle about the hands, 240 frames a second: at rest at the bottom (the
    /// address) for a second, back and up over 0.95 s, down in 0.25 s gathering speed all the way,
    /// and through.
    struct Arc {
        var radius: CGFloat = 0.25
        /// How long the head sits still at the top of the backswing, seconds
        var pauseAtTop: TimeInterval = 0
        /// Seconds the follow-through takes; it starts from rest when `followStartsSlow`
        var followDuration: TimeInterval = 0.4
        var followStartsSlow = false
        /// Seconds the takeaway creeps back at `creepSpeed` (frame heights a second) before the
        /// backswing proper; the takeaway is still at 1.0 s
        var creep: TimeInterval = 0
        var creepSpeed: Double = 0.08
        /// Each sample moved up to this far (frame heights), the same way on every run: the
        /// detector's own scatter on a still head is about this, a pixel or so of a 1920-px picture
        var jitter: CGFloat = 0

        static let centre = CGPoint(x: 0.5, y: 0.3)
        static let turn: Double = 3.5
        var backswingEnd: TimeInterval { 1.95 - pauseAtTop }
        static let impact: TimeInterval = 2.2

        func angle(at time: TimeInterval) -> Double {
            if time <= 1.0 { return 0 }
            let crept = -creepSpeed / Double(radius) * creep
            if time <= 1.0 + creep { return crept * (time - 1.0) / creep }
            if time <= backswingEnd {
                let u = (time - 1.0 - creep) / (backswingEnd - 1.0 - creep)
                return crept + (-Self.turn - crept) * (3 * u * u - 2 * u * u * u)
            }
            if time <= 1.95 { return -Self.turn }
            if time <= Self.impact {
                let u = (time - 1.95) / 0.25
                return -Self.turn * (1 - u * u)
            }
            let u = min(1, (time - Self.impact) / followDuration)
            return Self.turn * (followStartsSlow ? 3 * u * u - 2 * u * u * u : 1 - (1 - u) * (1 - u))
        }

        func samples(losing lost: [ClosedRange<TimeInterval>] = []) -> [SwingFinder.Sample] {
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            func scatter() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return jitter * (CGFloat(seed >> 11) / CGFloat(1 << 53) * 2 - 1)
            }
            return (0 ... 624).compactMap { frame in
                let time = Double(frame) / 240
                let dx = scatter(), dy = scatter()
                guard !lost.contains(where: { $0.contains(time) }) else { return nil }
                let angle = angle(at: time)
                return SwingFinder.Sample(
                    frameIndex: frame,
                    time: time,
                    position: CGPoint(
                        x: Self.centre.x + (radius * CGFloat(sin(angle)) + dx) / SwingFinderTwoCameraTests.aspect,
                        y: Self.centre.y + radius * CGFloat(cos(angle)) + dy
                    )
                )
            }
        }
    }

    @Test("A plain swing: takeaway at the end of the rest, impact back at the ball")
    func plainSwing() throws {
        let swing = try #require(SwingFinder().findMainSwing(in: Arc().samples(), aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 1.0) <= 0.05)
        #expect(abs(swing.impact.time - Arc.impact) <= 0.01)
        #expect(abs(swing.top.time - 1.95) <= 0.05)
    }

    @Test("A takeaway that creeps back slowly starts when the creep starts, through the detector's scatter")
    func slowCreepIsTheTakeaway() throws {
        // A third of a second creeping back at 0.08 frame heights a second, with a pixel's
        // scatter on every sample. Frame to frame that scatter reads as fast as the creep, so the
        // speed rule used until 19 Nov 2026 took the creep for rest and the takeaway for 1.34 s
        let arc = Arc(creep: 0.33, jitter: 0.0005)
        let swing = try #require(SwingFinder().findMainSwing(in: arc.samples(), aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 1.0) <= 0.06, "takeaway at \(swing.takeaway.time)")
        #expect(abs(swing.top.time - 1.95) <= 0.05)
        #expect(abs(swing.impact.time - Arc.impact) <= 0.01)
    }

    @Test("A still head with the detector's scatter is still: the takeaway is not read early")
    func scatterAtRestIsNotATakeaway() throws {
        let swing = try #require(SwingFinder().findMainSwing(in: Arc(jitter: 0.0005).samples(), aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 1.0) <= 0.05, "takeaway at \(swing.takeaway.time)")
    }

    // MARK: The start of the backswing not seen

    /// On a swing filmed indoors on 22 Nov 2026 the detector was on something else for a quarter
    /// of a second just as the club started back. The takeaway was read at the last still moment
    /// before that, 0.2 s early, and the tempo came out 3½:1 for a swing of about 2.7:1.
    @Test("The head not found as the swing starts: the start was not seen, and there is no tempo")
    func startNotSeen() throws {
        // Lost from 0.15 s before the club moves until 0.1 s after: found again, it has left its place
        let swing = try #require(SwingFinder().findMainSwing(in: Arc().samples(losing: [0.85 ... 1.10]), aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 0.85) <= 0.01, "the last moment it was seen at rest, \(swing.takeaway.time)")
        #expect(abs((swing.startUnseenUntil ?? 0) - 1.10) <= 0.01, "found again at \(swing.startUnseenUntil ?? 0)")
        #expect(!swing.startWasSeen)
        #expect(swing.tempoRatio == 0 && swing.timedBackswing == nil, "no tempo, no backswing time")
        #expect(swing.backswingDuration > 1.0, "the longest the backswing can have been")
        #expect(abs(swing.top.time - 1.95) <= 0.05)
        #expect(abs(swing.impact.time - Arc.impact) <= 0.01, "the rest of the swing is found as before")
        #expect(swing.with(impact: swing.impact).startUnseenUntil == swing.startUnseenUntil, "kept when impact is taken from the sound")
        // What reads the swing's timing gets none of the backswing's
        let metrics = SwingMetrics(phases: SwingPhases(address: 10, top: 20, impact: 30), totalDuration: 0).withSwingTiming(from: swing)
        #expect(metrics.tempoRatio == 0 && metrics.backswingDuration == 0)
        #expect(abs(metrics.downswingDuration - swing.downswingDuration) < 1e-9)
    }

    @Test("The head not found for a while at rest, and found where it was: it was at rest until then")
    func lostAtRestAndFoundWhereItWas() throws {
        // Lost for a quarter of a second, until the moment the club starts back. Until 23 Nov
        // 2026 the takeaway was the last still moment before the head was lost: 0.24 s early.
        let samples = Arc().samples(losing: [0.76 ... 1.0])
        let swing = try #require(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 1.0) <= 0.02, "takeaway at \(swing.takeaway.time)")
        #expect(swing.startWasSeen)
        #expect(swing.tempoRatio > 0)
        // As it was read before: with no limit on how long the head may go unfound
        var asBefore = SwingFinder.Configuration()
        asBefore.longestUnseenStart = .infinity
        let before = try #require(SwingFinder(configuration: asBefore).findMainSwing(in: samples, aspect: Self.aspect))
        #expect(abs(before.takeaway.time - 0.76) <= 0.02, "takeaway at \(before.takeaway.time)")
    }

    @Test("The head lost for under a tenth of a second as the swing starts: the start counts as seen")
    func brieflyLostAtTheStart() throws {
        let swing = try #require(SwingFinder().findMainSwing(in: Arc().samples(losing: [0.95 ... 1.03]), aspect: Self.aspect))
        #expect(swing.startWasSeen)
        #expect(abs(swing.takeaway.time - 1.0) <= 0.06, "takeaway at \(swing.takeaway.time)")
        // And a swing seen throughout is as it was
        #expect(try #require(SwingFinder().findMainSwing(in: Arc().samples(), aspect: Self.aspect)).startWasSeen)
    }

    @Test("A swing stored before 23 Nov 2026 reads as it did, and one whose start was seen is stored as before")
    func storedSwingsKeepTheirStart() throws {
        let stored = #"{"address":[0.8,0.75],"takeaway":{"frameIndex":40,"time":0.5},"top":{"frameIndex":150,"time":1.5},"#
            + #""impact":{"frameIndex":200,"time":1.8},"peakImageSpeed":5}"#
        let swing = try JSONDecoder().decode(SwingFinder.Swing.self, from: Data(stored.utf8))
        #expect(swing.startWasSeen)
        #expect(abs(swing.tempoRatio - 1.0 / 0.3) < 1e-9)
        let written = String(decoding: try JSONEncoder().encode(swing), as: UTF8.self)
        #expect(!written.contains("startUnseenUntil"), "nothing new is written for a swing whose start was seen")

        let unseen = SwingFinder.Swing(
            address: swing.address, takeaway: swing.takeaway, top: swing.top, impact: swing.impact, peakImageSpeed: 5, startUnseenUntil: 0.7
        )
        let back = try JSONDecoder().decode(SwingFinder.Swing.self, from: JSONEncoder().encode(unseen))
        #expect(back == unseen)
        #expect(back.startUnseenUntil == 0.7 && back.tempoRatio == 0)
    }

    @Test("A pause at the top of the backswing is not taken for the address")
    func pauseAtTheTopIsNotTheAddress() throws {
        // Down the line the head hardly moves in the picture at the top. Before 15 Nov 2026 the
        // last still moment before the top was the takeaway wherever the head was, so the address
        // became the top, the head never came back to it, and there was no swing.
        let swing = try #require(SwingFinder().findMainSwing(in: Arc(pauseAtTop: 0.15).samples(), aspect: Self.aspect))
        #expect(abs(swing.takeaway.time - 1.0) <= 0.05, "takeaway at \(swing.takeaway.time)")
        #expect(abs(swing.address.y - (Arc.centre.y + 0.25)) <= 0.01, "address at \(swing.address)")
        #expect(abs(swing.impact.time - Arc.impact) <= 0.01)
    }

    @Test("The head lost for a few frames at the ball: impact is where the path between samples passes it")
    func headLostAtTheBall() throws {
        // Ten frames gone around impact: the samples either side are 0.14 and 0.09 from the ball
        let samples = Arc().samples(losing: [2.18 ... 2.22])
        let swing = try #require(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect))
        #expect(abs(swing.impact.time - Arc.impact) <= 0.025)

        var configuration = SwingFinder.Configuration()
        configuration.maxPathGap = 0
        #expect(SwingFinder(configuration: configuration).findMainSwing(in: samples, aspect: Self.aspect) == nil)
    }

    @Test("A faster follow-through does not hide a downswing whose fastest part was lost")
    func fasterFollowThroughDoesNotHideTheDownswing() throws {
        // The head is lost for the last 0.07 s down to the ball, so the fastest thing left is the
        // middle of the follow-through, which never returns to the address. Before 15 Nov 2026 that
        // failed peak also kept every other peak within a second from being tried.
        let arc = Arc(followDuration: 0.25, followStartsSlow: true)
        let samples = arc.samples(losing: [2.131 ... 2.199])
        let swing = try #require(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect))
        #expect(abs(swing.impact.time - Arc.impact) <= 0.01)
        #expect(SwingFinder().findSwings(in: samples, aspect: Self.aspect).count == 1)
    }

    @Test("A small golfer's swing counts when the golfer is measured, and not against the picture")
    func smallGolfer() {
        // Half the size: the downswing peaks at 3.5 picture heights a second
        let samples = Arc(radius: 0.125).samples()
        #expect(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect, golferHeight: 0.17) != nil)
        #expect(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect) == nil)
    }

    @Test("Carrying the club past fast is not a swing: no rest, no return")
    func noRestNoSwing() {
        // The downswing and follow-through alone
        let samples = Arc().samples(losing: [0 ... 1.9])
        #expect(SwingFinder().findMainSwing(in: samples, aspect: Self.aspect) == nil)
    }
}
