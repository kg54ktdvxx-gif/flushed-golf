// MARK: - LivePlaneLineReplayTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The live plane line on clips the phone filmed, through the code that runs live: each frame is
// read as it was stored (lying on its side, as the camera delivers it), looked at by the pose
// check and the club finder at the rate the app looks, and handed to `LivePlaneLine`.
//
// The clips are the owner's and stay outside git; where they are missing these tests are skipped.

import AVFoundation
import CoreVideo
import XCTest

@testable import FlushedGolfCore

final class LivePlaneLineReplayTests: XCTestCase {
    struct Look {
        var time: TimeInterval
        var head: CGPoint?
        var hands: CGPoint?
        /// The line held once this look had been taken in
        var held: LivePlaneLine.Line?
    }

    struct Replay {
        var looks: [Look] = []
        var aspect: CGFloat = 9.0 / 16.0

        /// When a line was first held, seconds into the clip; nil if never
        var firstHeldAt: TimeInterval? { looks.first { $0.held != nil }?.time }

        /// The line held at a moment
        func line(at time: TimeInterval) -> LivePlaneLine.Line? { looks.last { $0.time <= time }?.held }

        /// How far the head's readings lay from their middle over the half second before a
        /// moment, in lengths of the club: the furthest, and the furthest of the nearest nine
        /// tenths. Nil when a look in that half second had no head or hands.
        func scatter(before time: TimeInterval) -> (furthest: CGFloat, mostWithin: CGFloat)? {
            // A whole half second: the clip must reach back that far
            guard let earliest = looks.first?.time, earliest <= time - LivePlaneLine.stillFor else { return nil }
            let window = looks.filter { $0.time > time - LivePlaneLine.stillFor && $0.time <= time }
            let heads = window.compactMap(\.head), hands = window.compactMap(\.hands)
            guard window.count >= LivePlaneLine.fewestReadings, heads.count == window.count, hands.count == window.count else { return nil }
            let middle = LivePlaneLine.middle(of: heads)
            let length = LivePlaneLine.apart(middle, LivePlaneLine.middle(of: hands), aspect: aspect)
            guard length > 0 else { return nil }
            let away = heads.map { LivePlaneLine.apart($0, middle, aspect: aspect) / length }.sorted()
            return (away[away.count - 1], away[Int(0.9 * Double(away.count - 1))])
        }
    }

    static let repository = KeptOutsideGit.root

    /// Plays a clip through the live pose check, club finder and plane line until `end` seconds.
    /// The app looks at the golfer sixty times a second while a session waits for a swing, and
    /// six times a second before one starts.
    static func replay(_ clip: URL, until end: TimeInterval, looksASecond: Double = 60) async throws -> Replay {
        let asset = AVURLAsset(url: clip)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(videoTracks.first)
        let transform = try await track.load(.preferredTransform)
        try XCTSkipUnless(
            VideoOrientation.detect(from: transform) == LiveClubFinder.cameraFrameOrientation,
            "\(clip.lastPathComponent) was not filmed with the phone upright"
        )
        let rate = try await Double(track.load(.nominalFrameRate))
        let stride = max(1, Int((rate / looksASecond).rounded()))

        let reader = try AVAssetReader(asset: asset)
        // The pixel format the app's camera delivers
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())

        let poseService = VisionPose2DService()
        let detector = YOLOPoseClubDetectionService()
        let tracing = ProcessInfo.processInfo.environment["FG_PLANE_TRACE"] != nil
        var line = LivePlaneLine()
        var result = Replay()
        var index = 0
        var first: TimeInterval?
        while let sample = output.copyNextSampleBuffer() {
            defer { index += 1 }
            let stamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if first == nil { first = stamp }
            let time = stamp - (first ?? stamp)
            guard time <= end else { break }
            guard index % stride == 0, let frame = CMSampleBufferGetImageBuffer(sample) else { continue }

            let body = await poseService.lookAtBody(
                in: frame, orientation: LiveClubFinder.cameraFrameOrientation.toCGImagePropertyOrientation, timestamp: time
            )
            let club = await LiveClubFinder.reading(of: frame, frameIndex: index, timestamp: time, using: detector)
            line.update(club: club, body: body.keypoints, isLeftHanded: false)

            let wrists = [body.keypoints?.leftWrist, body.keypoints?.rightWrist].compactMap(\.self)
                .filter { $0.confidence >= LivePlaneLine.minJointConfidence }
            let hands = wrists.isEmpty ? nil : CGPoint(
                x: wrists.map { CGFloat($0.x) }.reduce(0, +) / CGFloat(wrists.count),
                y: wrists.map { CGFloat($0.y) }.reduce(0, +) / CGFloat(wrists.count)
            )
            result.aspect = club.aspect
            result.looks.append(Look(time: time, head: club.head, hands: hands, held: line.held))
            // FG_PLANE_TRACE=1: every look, to see what keeps a line from being taken
            if tracing {
                let head = club.head.map { String(format: "(%.3f, %.3f) %.2f", $0.x, $0.y, club.confidence) } ?? "none"
                let at = hands.map { String(format: "(%.3f, %.3f)", $0.x, $0.y) } ?? "none"
                print("trace \(clip.lastPathComponent.suffix(14)) \(String(format: "%.3f", time)) head \(head) hands \(at) held \(line.held == nil ? "no" : "yes")")
            }
        }
        return result
    }

    private static func describe(_ line: LivePlaneLine.Line?) -> String {
        line.map { String(format: "head (%.3f, %.3f), hands (%.3f, %.3f)", $0.head.x, $0.head.y, $0.hands.x, $0.hands.y) } ?? "no line"
    }

    /// The angle between two lines from head through hands, degrees
    private static func degreesBetween(_ a: LivePlaneLine.Line, head: CGPoint, hands: CGPoint, aspect: CGFloat) -> Double {
        let one = atan2(Double(a.hands.y - a.head.y), Double((a.hands.x - a.head.x) * aspect))
        let other = atan2(Double(hands.y - head.y), Double((hands.x - head.x) * aspect))
        var between = abs(one - other) * 180 / .pi
        if between > 180 { between = 360 - between }
        return between
    }

    // MARK: At home, in front of a TV

    /// The seven swings of the owner's first practice in front of a TV (22 Nov 2026), where the
    /// live line never appeared. Each clip begins some two seconds before the downswing; the
    /// line has to be taken while the club rests at address, before the swing starts.
    func testTheLineIsTakenAtAddressOnTheSwingsFilmedAtHome() async throws {
        let folder = Self.repository.appendingPathComponent("TestResults/phone-2026-11-22-tv-session/Documents")
        let clips = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("auto_swing_") && $0.pathExtension == "mov" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipUnless(clips.count == 7, "The clips of 22 Nov 2026 are not on this Mac")
        try XCTSkipUnless(YOLOPoseClubDetectionService.isKeypointModelAvailable, "The club model is not built")

        var taken: [Int] = []
        for (number, clip) in clips.enumerated() {
            // Up to the downswing, which the app noticed 2.05 to 2.4 s into these clips: from
            // then on a swing is being filmed and the club is not looked for
            let replay = try await Self.replay(clip, until: 2.0)
            let line = replay.line(at: 2.0)
            let stillest = replay.looks.compactMap { replay.scatter(before: $0.time)?.furthest }.min()
            print(
                "live plane line, home swing \(number + 1): \(replay.looks.count) looks, head in \(replay.looks.count(where: { $0.head != nil })); "
                    + (replay.firstHeldAt.map { String(format: "taken at %.2f s, ", $0) } ?? "NOT taken, ") + Self.describe(line)
                    + (stillest.map { String(format: "; stillest half second %.3f club lengths", Double($0)) } ?? "; no half second with a head throughout")
            )
            guard let line else { continue }
            taken.append(number + 1)
            // The club rests on the floor at the picture's lower right with the hands above it:
            // the analysis of these clips has the resting head at (0.77 to 0.87, 0.70 to 0.75)
            XCTAssertEqual(line.head.x, 0.82, accuracy: 0.07, clip.lastPathComponent)
            XCTAssertEqual(line.head.y, 0.725, accuracy: 0.045, clip.lastPathComponent)
            XCTAssertEqual(line.hands.x, 0.49, accuracy: 0.05, clip.lastPathComponent)
            XCTAssertEqual(line.hands.y, 0.51, accuracy: 0.05, clip.lastPathComponent)
        }
        print("live plane line: taken on home swings \(taken) of 7")
        // The first four. On the last three (filmed at 120 frames a second, the phone hot) the
        // detector is unsure of the resting head (0.26 to 0.54) and its mark hops between the
        // head and the shaft: no line is taken from that, by `LiveClubFinder.minHeadConfidence`.
        // Before the frames were stood upright (22 Nov 2026) no line was taken on any; with the
        // rule that measured stillness in shares of the picture, on two.
        for swing in 1 ... 4 {
            XCTAssertTrue(taken.contains(swing), "No line on swing \(swing)")
        }

        // While a session waits for a swing the app looks fifteen times a second (25 Dec 2026)
        var takenWaiting: [Int] = []
        for (number, clip) in clips.enumerated() {
            let replay = try await Self.replay(clip, until: 2.0, looksASecond: LiveSwingWatcher.LookRate.waiting)
            if replay.line(at: 2.0) != nil { takenWaiting.append(number + 1) }
            print("live plane line at fifteen looks a second, home swing \(number + 1): \(replay.looks.count) looks; " + Self.describe(replay.line(at: 2.0)))
        }
        for swing in 1 ... 4 {
            XCTAssertTrue(takenWaiting.contains(swing), "No line on swing \(swing) at fifteen looks a second")
        }

        // Before a session starts the app looks six times a second, not sixty: the same swings
        // must give a line then too (they could not, for two hours on 22 Nov 2026)
        var takenSlowly: [Int] = []
        for (number, clip) in clips.enumerated() where number < 4 {
            let replay = try await Self.replay(clip, until: 2.0, looksASecond: 6)
            if replay.line(at: 2.0) != nil { takenSlowly.append(number + 1) }
            print("live plane line at six looks a second, home swing \(number + 1): \(replay.looks.count) looks; " + Self.describe(replay.line(at: 2.0)))
        }
        // Swings 1, 3 and 4 on 22 Nov 2026. Swing 2 gives none in the second of address its clip
        // holds: six looks, with the golfer still settling the club.
        XCTAssertTrue(takenSlowly.contains(3) && takenSlowly.contains(4), "At six looks a second: \(takenSlowly)")
    }

    // MARK: At the range, from behind

    /// The nine swings filmed from behind at the range on 17 Nov 2026, the golfer a third of the
    /// picture tall, as the live recorder cut them (`LiveSwingReplayTests` saves the cuts: some
    /// two and a half seconds before the downswing to a second and a half after). For each: the
    /// cut's frames, when the analysis of the cut has the club starting back, and where it has
    /// the head and the hands at address (`TestResults/audit-2026-11-22/mv4`, 22 Nov 2026).
    private static let rangeSwings: [(clip: String, frames: Int, takeaway: TimeInterval, head: CGPoint, hands: CGPoint)] = [
        ("20261117-173752_dtl_driver_1920x1080_240fps_Auto", 912, 1.00, CGPoint(x: 0.631, y: 0.618), CGPoint(x: 0.445, y: 0.512)),
        ("20261117-173818_dtl_driver_1920x1080_240fps_1-2000", 924, 1.02, CGPoint(x: 0.627, y: 0.618), CGPoint(x: 0.436, y: 0.514)),
        ("20261117-173844_dtl_driver_3840x2160_120fps_1-2000", 478, 1.18, CGPoint(x: 0.630, y: 0.618), CGPoint(x: 0.437, y: 0.513)),
        ("20261117-173920_dtl_7iron_1920x1080_240fps_Auto", 921, 1.17, CGPoint(x: 0.619, y: 0.617), CGPoint(x: 0.501, y: 0.520)),
        ("20261117-173946_dtl_7iron_1920x1080_240fps_1-2000", 992, 1.55, CGPoint(x: 0.621, y: 0.617), CGPoint(x: 0.501, y: 0.523)),
        ("20261117-174012_dtl_7iron_3840x2160_120fps_1-2000", 455, 1.21, CGPoint(x: 0.624, y: 0.620), CGPoint(x: 0.498, y: 0.521)),
        ("20261117-174049_dtl_wedge_1920x1080_240fps_Auto", 898, 1.07, CGPoint(x: 0.664, y: 0.619), CGPoint(x: 0.564, y: 0.525)),
        ("20261117-174115_dtl_wedge_1920x1080_240fps_1-2000", 969, 1.46, CGPoint(x: 0.665, y: 0.621), CGPoint(x: 0.559, y: 0.522)),
        ("20261117-174140_dtl_wedge_3840x2160_120fps_1-2000", 425, 0.99, CGPoint(x: 0.654, y: 0.623), CGPoint(x: 0.548, y: 0.525))
    ]

    /// At the range the golfer is smaller in the picture and the club shorter in it: the rule
    /// has to work there as at home, and the line it takes has to be the one the analysis draws
    /// on the recorded swing.
    func testTheLineIsTakenAtAddressOnTheRangeSwingsFromBehind() async throws {
        let folder = Self.repository.appendingPathComponent("TestResults/live-replay/saved")
        try XCTSkipUnless(
            Self.rangeSwings.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.clip + ".mov").path) },
            "The range swings as the live recorder cut them are not on this Mac (LiveSwingReplayTests saves them)"
        )
        try XCTSkipUnless(YOLOPoseClubDetectionService.isKeypointModelAvailable, "The club model is not built")

        var taken = 0
        for swing in Self.rangeSwings {
            // The times and places above are of these very cuts: one cut otherwise is another clip
            let cut = AVURLAsset(url: folder.appendingPathComponent(swing.clip + ".mov"))
            let cutTracks = try await cut.loadTracks(withMediaType: .video)
            let cutTrack = try XCTUnwrap(cutTracks.first)
            let length = try await cutTrack.load(.timeRange).duration.seconds
            let rate = try await Double(cutTrack.load(.nominalFrameRate))
            try XCTSkipUnless(abs(length * rate - Double(swing.frames)) < 3, "\(swing.clip) has been cut afresh: its address and takeaway need reading again")
            // To a third of a second after the club starts back: the line must be there by the
            // takeaway and still be there, unchanged, once the club is moving
            let replay = try await Self.replay(folder.appendingPathComponent(swing.clip + ".mov"), until: swing.takeaway + 0.35)
            let line = replay.line(at: swing.takeaway)
            let after = replay.line(at: swing.takeaway + 0.35)
            let club = LivePlaneLine.apart(swing.head, swing.hands, aspect: replay.aspect)
            let scatter = replay.scatter(before: swing.takeaway)
            var words = "live plane line, \(swing.clip.dropFirst(16).prefix(22)): \(replay.looks.count) looks, head in \(replay.looks.count(where: { $0.head != nil })); "
            words += (replay.firstHeldAt.map { String(format: "taken at %.2f s, ", $0) } ?? "NOT taken, ") + Self.describe(line)
            if let scatter { words += String(format: "; before the takeaway the head read %.3f club lengths from its middle at most", Double(scatter.furthest)) }
            if let line {
                let off = LivePlaneLine.apart(line.head, swing.head, aspect: replay.aspect) / club
                let turned = Self.degreesBetween(line, head: swing.head, hands: swing.hands, aspect: replay.aspect)
                words += String(format: "; against the analysis: foot %.2f club lengths off, %.1f degrees", Double(off), turned)
                taken += 1
                // On 22 Nov 2026: the foot 0.02 club lengths off at most, the line 0.6 degrees
                XCTAssertLessThan(off, 0.06, "\(swing.clip): the line's foot is not where the analysis has the resting head")
                XCTAssertLessThan(turned, 2, "\(swing.clip): the line is not the one the analysis draws")
            }
            if let line, let after {
                // Once the club is moving the line stays where it was taken
                let moved = LivePlaneLine.apart(after.head, line.head, aspect: replay.aspect) / club
                let turned = Self.degreesBetween(after, head: line.head, hands: line.hands, aspect: replay.aspect)
                words += String(format: "; a third of a second into the takeaway: foot moved %.3f club lengths, %.1f degrees", Double(moved), turned)
                // On 22 Nov 2026: 0.011 club lengths and 0.5 degrees at most
                XCTAssertLessThan(moved, 0.04, "\(swing.clip): the line's foot moved with the club")
                XCTAssertLessThan(turned, 1.5, "\(swing.clip): the line turned with the club")
            }
            print(words)
            XCTAssertNotNil(line, "\(swing.clip): no line by the takeaway")
            XCTAssertNotNil(after, "\(swing.clip): the line was lost once the club was moving")
        }
        print("live plane line: taken on \(taken) of \(Self.rangeSwings.count) range swings from behind")

        // And at the rates while a session waits (fifteen, twelve on a warm phone in Eco Mode)
        for rate in [LiveSwingWatcher.LookRate.waiting, LiveSwingWatcher.LookRate.waitingWarm] {
            var takenWaiting = 0
            for swing in Self.rangeSwings {
                let replay = try await Self.replay(folder.appendingPathComponent(swing.clip + ".mov"), until: swing.takeaway, looksASecond: rate)
                guard let line = replay.line(at: swing.takeaway) else { continue }
                takenWaiting += 1
                let club = LivePlaneLine.apart(swing.head, swing.hands, aspect: replay.aspect)
                let off = LivePlaneLine.apart(line.head, swing.head, aspect: replay.aspect) / club
                XCTAssertLessThan(off, 0.06, "\(swing.clip) at \(rate) looks a second")
            }
            print("live plane line at \(rate) looks a second: taken on \(takenWaiting) of \(Self.rangeSwings.count) range swings from behind")
            XCTAssertEqual(takenWaiting, Self.rangeSwings.count, "At \(rate) looks a second")
        }

        // And at the six looks a second of before a session starts
        var takenSlowly = 0
        for swing in Self.rangeSwings {
            let replay = try await Self.replay(folder.appendingPathComponent(swing.clip + ".mov"), until: swing.takeaway, looksASecond: 6)
            if let line = replay.line(at: swing.takeaway) {
                takenSlowly += 1
                let club = LivePlaneLine.apart(swing.head, swing.hands, aspect: replay.aspect)
                XCTAssertLessThan(LivePlaneLine.apart(line.head, swing.head, aspect: replay.aspect) / club, 0.06, swing.clip)
            }
        }
        print("live plane line at six looks a second: taken on \(takenSlowly) of \(Self.rangeSwings.count) range swings from behind")
        XCTAssertGreaterThanOrEqual(takenSlowly, 8, "At six looks a second")
    }
}
