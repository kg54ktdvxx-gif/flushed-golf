// MARK: - PoseScheduleTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// `PoseSchedule`: the body pose only as often as the hands need it, a pose for the frames
// between, and the hands for those frames from the tracked ones either side.

import CoreGraphics
import CoreMedia
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Pose schedule")
struct PoseScheduleTests {
    /// Which of the frames at 240 a second the pose runs on, given where the hands are on each
    static func runs(frames: Range<Int>, hands: (Int) -> CGPoint?) -> [Int] {
        var schedule = PoseSchedule()
        var ran: [Int] = []
        for frame in frames {
            let time = Double(frame) / 240
            guard schedule.isDue(at: time) else { continue }
            schedule.ran(at: time, hands: hands(frame))
            ran.append(frame)
        }
        return ran
    }

    @Test("Moving hands: every fourth frame at 240 a second")
    func movingHands() {
        let ran = Self.runs(frames: 0 ..< 240) { CGPoint(x: 0.3 + 0.001 * CGFloat($0), y: 0.5) }
        #expect(ran == Array(stride(from: 0, to: 240, by: 4)))
    }

    @Test("Hands still for a third of a second: every sixteenth frame, and every fourth again once they move")
    func settledHands() {
        // Still for a second, then moving
        let ran = Self.runs(frames: 0 ..< 480) { frame in
            frame < 240 ? CGPoint(x: 0.4, y: 0.6) : CGPoint(x: 0.4 + 0.002 * CGFloat(frame - 240), y: 0.6)
        }
        let gaps = zip(ran, ran.dropFirst()).map { $1 - $0 }
        // Every fourth until settled (0.3 s is 72 frames), then every sixteenth
        #expect(ran.prefix(18) == Array(stride(from: 0, to: 72, by: 4)).prefix(18))
        #expect(gaps.contains(16))
        let whileStill = zip(ran, gaps).filter { $0.0 >= 100 && $0.0 < 220 }.map(\.1)
        #expect(!whileStill.isEmpty && whileStill.allSatisfy { $0 == 16 })
        // Moving again: back to every fourth within a frame or two of the first pose that sees it
        let later = zip(ran, gaps).filter { $0.0 >= 280 }.map(\.1)
        #expect(!later.isEmpty && later.allSatisfy { $0 == 4 })
    }

    @Test("With no hands to judge by it does not settle")
    func unseenHandsDoNotSettle() {
        let ran = Self.runs(frames: 0 ..< 240) { _ in nil }
        #expect(ran == Array(stride(from: 0, to: 240, by: 4)))
        var schedule = PoseSchedule()
        #expect(schedule.isDue(at: 0))
        schedule.ran(at: 0, hands: nil)
        #expect(!schedule.isSettled && !schedule.isDue(at: 0.004) && schedule.isDue(at: 1.0 / 60))
    }

    static func frame(_ index: Int, pose: Bool, wrist: Float = 0) -> FrameData {
        var data = FrameData(
            frameIndex: index, timestamp: Double(index) / 240, presentationTime: CMTime(value: CMTimeValue(index), timescale: 240),
            pixelBuffer: nil, frameRate: 240
        )
        if pose {
            data.pose = FrameKeypoints(
                frameId: data.id, frameIndex: index, timestamp: data.timestamp,
                keypoints: (0 ..< 17).map { joint in
                    Keypoint2D(position: SIMD2<Float>(0.5 + wrist, 0.1 + 0.05 * Float(joint)), confidence: joint == 9 ? 0.4 : 0.9)
                },
                boundingBox: NormalizedRect(x: 0.3 + wrist, y: 0.1, width: 0.4, height: 0.8)
            )
        }
        return data
    }

    @Test("A frame between two poses gets one on the line between them, marked as not measured")
    func fillsBetweenPoses() throws {
        var frames: [Int: FrameData] = [:]
        frames[0] = Self.frame(0, pose: true, wrist: 0)
        frames[1] = Self.frame(1, pose: false)
        frames[4] = Self.frame(4, pose: true, wrist: 0.08)
        // Too far from the next pose to be drawn (0.5 s), and nothing after the last
        frames[60] = Self.frame(60, pose: false)
        frames[124] = Self.frame(124, pose: true, wrist: 0.2)
        frames[128] = Self.frame(128, pose: false)
        let filled = PoseSchedule().fill(&frames)
        #expect(filled == 1)
        let drawn = try #require(frames[1]?.pose)
        #expect(drawn.isSmoothed && drawn.frameIndex == 1)
        #expect(abs(drawn.keypoints[0].position.x - 0.52) < 1e-5)
        #expect(abs(drawn.boundingBox.x - 0.32) < 1e-5)
        #expect(drawn.keypoints[9].confidence == 0.4 && drawn.keypoints[0].confidence == 0.9)
        #expect(frames[60]?.pose == nil && frames[128]?.pose == nil)
        #expect(frames[0]?.pose?.isSmoothed == false)
    }

    @Test("The hands on a frame between two tracked frames lie between theirs")
    func handsBetweenTrackedFrames() throws {
        let both = HandsTracker.Wrists(left: CGPoint(x: 0.4, y: 0.5), leftConfidence: 0.8, right: CGPoint(x: 0.42, y: 0.5), rightConfidence: 0.6)
        let moved = HandsTracker.Wrists(left: CGPoint(x: 0.48, y: 0.42), leftConfidence: 0.5, right: CGPoint(x: 0.5, y: 0.42), rightConfidence: 0.9)
        let oneWrist = HandsTracker.Wrists(left: nil, leftConfidence: 0, right: CGPoint(x: 0.56, y: 0.4), rightConfidence: 0.9)
        let tracked = [0: both, 4: moved, 8: oneWrist, 200: both]
        let filled = HandsTracker.filled(
            tracked, measured: [(0, 0), (4, 4.0 / 240), (8, 8.0 / 240), (200, 200.0 / 240)],
            frames: (0 ... 12).map { ($0, Double($0) / 240) } + [(100, 100.0 / 240)], within: 0.15
        )
        let between = try #require(filled[2])
        #expect(abs(between.left!.x - 0.44) < 1e-9 && abs(between.right!.y - 0.46) < 1e-9)
        #expect(between.leftConfidence == 0.5 && between.rightConfidence == 0.6)
        // Only the wrist both neighbours have
        let half = try #require(filled[6])
        #expect(half.left == nil && half.leftConfidence == 0 && abs(half.right!.x - 0.53) < 1e-9)
        // The tracked frames are untouched; a frame with tracked frames too far either side has none
        #expect(filled[4] == moved && filled[100] == nil)
        // nor one after the last tracked frame near it
        #expect(filled[12] == nil)
    }
}
