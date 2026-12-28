// MARK: - MotionHeadStageTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The pipeline's motion stage (`MotionHeadStage`) on a drawn swing fed through a frame source: it
// reads the swing's frames again, finds the head the detector missed, drops the detector's head on
// something still, and switches itself off when the camera moves or the clip is not slow motion.

import CoreGraphics
import CoreMedia
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import Testing

/// The drawn swing of `MotionHeadFinderTests` as a clip at 240 frames a second
struct DrawnClip: FrameSource {
    var pan = 0

    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        try await frames(in: CMTimeRange(start: .zero, duration: CMTime(value: 1000, timescale: 1)))
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        let wanted = MotionHeadFinderTests.frames.filter { range.containsTime(CMTime(value: CMTimeValue($0), timescale: 240)) }
        let pan = pan
        return AsyncThrowingStream<VideoFrame, any Error> { continuation in
            for (place, frame) in wanted.enumerated() {
                // As the asset reader does: numbered from the start of what was asked for
                continuation.yield(VideoFrame(
                    id: place, timestamp: CMTime(value: CMTimeValue(frame), timescale: 240),
                    pixelBuffer: Self.buffer(MotionHeadFinderTests.picture(frame, pan: pan))
                ))
            }
            continuation.finish()
        }
    }

    static func buffer(_ gray: [UInt8]) -> CVPixelBuffer {
        let width = MotionHeadFinderTests.width, height = MotionHeadFinderTests.height
        var made: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let level = gray[y * width + x]
                let at = base + y * rowBytes + x * 4
                at[0] = level; at[1] = level; at[2] = level; at[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }
}

@Suite("Motion head stage")
struct MotionHeadStageTests {
    typealias Scene = MotionHeadFinderTests
    static let size = CGSize(width: Scene.width, height: Scene.height)

    static func display(_ pixel: CGPoint) -> CGPoint { CGPoint(x: pixel.x / size.width, y: pixel.y / size.height) }

    /// The clip as the main pass would have left it: wrists on every frame, the detector's head on
    /// the first and last twelve, and from frame 30 to 60 on a spot where nothing moves
    static let post = CGPoint(x: 70, y: 120)
    static func analysed(withPost: Bool) -> [MotionHeadStage.Frame] {
        Scene.frames.map { frame in
            var head: (position: CGPoint, confidence: Float)?
            if frame < 12 || frame >= 78 { head = (display(Scene.tip(frame)), 0.9) }
            if withPost, (30 ..< 60).contains(frame) { head = (display(post), 0.9) }
            return MotionHeadStage.Frame(index: frame, timestamp: Double(frame) / 240, wrists: [display(Scene.hands)], head: head)
        }
    }

    /// Top and impact placed so the stretch looked at covers the whole drawn clip
    static let swing = SwingFinder.Swing(
        address: .zero,
        takeaway: .init(frameIndex: 0, time: 0), top: .init(frameIndex: 72, time: 0.3),
        impact: .init(frameIndex: 72, time: 0.3), peakImageSpeed: 5
    )
    static let clubLength = CGFloat(Scene.clubLength) / size.height

    static func run(_ clip: DrawnClip = DrawnClip(), withPost: Bool = true, frameRate: Double = 240) async throws -> MotionHeadStage.Output {
        try await MotionHeadStage().run(
            source: clip, frames: analysed(withPost: withPost), swing: swing, clubLength: clubLength, before: MotionHeadStage.before,
            frameRate: frameRate, displayOrientation: .portrait
        )
    }

    @Test("Finds the head the detector missed and drops its head on something still")
    func refinesTheClubPath() async throws {
        let output = try await Self.run()
        #expect(output.summary.skipped == nil)
        #expect(output.summary.changedShare < 0.05)
        // Heads for the frames the detector had none or the wrong one, on the club
        let apart = (12 ..< 78).compactMap { frame -> Double? in
            guard let sighting = output.sightings[frame] else { return nil }
            let tip = Scene.tip(frame)
            return hypot(Double(sighting.position.x * Self.size.width - tip.x), Double(sighting.position.y * Self.size.height - tip.y))
        }
        #expect(apart.count >= 55, "\(apart.count) of 66 frames seen")
        #expect(apart.allSatisfy { $0 <= 0.08 * Scene.clubLength }, "furthest from the head: \(apart.max() ?? 0) px")
        // The post is dropped; the detector's real heads are not
        #expect((30 ..< 60).filter { output.rejected.contains($0) }.count >= 26)
        #expect(output.rejected.isDisjoint(with: Set(0 ..< 12).union(78 ..< 90)))
        #expect(output.summary.rejected == output.rejected.count)
        #expect(output.summary.seen + output.summary.still == output.sightings.count)
    }

    @Test("Where the detector's other proposal is the head and its most confident is on the post, that one is taken")
    func takesAnotherProposal() async throws {
        // As `refinesTheClubPath`, with the real head as the detector's second proposal on the post's frames
        var analysed = Self.analysed(withPost: true)
        for frame in 30 ..< 60 { analysed[frame].alternates = [(Self.display(Scene.tip(frame)), 0.3)] }
        let output = try await MotionHeadStage().run(
            source: DrawnClip(), frames: analysed, swing: Self.swing, clubLength: Self.clubLength,
            before: MotionHeadStage.before, frameRate: 240, displayOrientation: .portrait
        )
        #expect(output.summary.skipped == nil)
        let taken = (30 ..< 60).filter { output.taken[$0] == 0 }
        #expect(taken.count >= 26, "\(taken.count) of 30 frames take the real head")
        #expect(output.summary.taken == output.taken.count)
        // Taken, so not dropped; and what was changing under each is kept for the diagnostics
        #expect(output.rejected.isDisjoint(with: Set(output.taken.keys)))
        // The path holds the heads it took and the ones it was sure of, and none it dropped
        #expect(output.held.isSuperset(of: Set(output.taken.keys)) && output.held.contains(8) && output.held.contains(80))
        #expect(output.held.isDisjoint(with: output.rejected))
        for frame in taken {
            let support = try #require(output.support[frame])
            #expect(support.count == 2 && support[0] < 0.03 && support[1] >= 0.03, "frame \(frame): \(support)")
        }
        // Without the other proposals the same frames are dropped, as before
        let before = try await Self.run()
        #expect(before.taken.isEmpty && before.rejected.isSuperset(of: taken))
    }

    @Test("With the models run on every fourth frame the path still has the head on the frames between")
    func worksFromEveryFourthFrame() async throws {
        // The detector's head on the frames it ran on in the first and last twenty (the very first and
        // last have no neighbour to show what is changing under them, so cannot be sure)
        let analysed = Scene.frames.filter { $0 % 4 == 0 }.map { frame in
            MotionHeadStage.Frame(
                index: frame, timestamp: Double(frame) / 240, wrists: [Self.display(Scene.hands)],
                head: frame < 20 || frame >= 70 ? (Self.display(Scene.tip(frame)), 0.9) : nil
            )
        }
        let output = try await MotionHeadStage().run(
            source: DrawnClip(), frames: analysed, swing: Self.swing, clubLength: Self.clubLength,
            before: MotionHeadStage.before, frameRate: 240, displayOrientation: .portrait
        )
        #expect(output.summary.skipped == nil, "\(output.summary.skipped ?? "")")
        let between = (17 ..< 72).filter { $0 % 4 != 0 }
        let apart = between.compactMap { frame -> Double? in
            guard let sighting = output.sightings[frame] else { return nil }
            let tip = Scene.tip(frame)
            return hypot(Double(sighting.position.x * Self.size.width - tip.x), Double(sighting.position.y * Self.size.height - tip.y))
        }
        #expect(apart.count >= between.count * 8 / 10, "\(apart.count) of \(between.count) frames the models skipped have a head")
        #expect(apart.allSatisfy { $0 <= 0.08 * Scene.clubLength })
        // And each of those frames has its time, for the path's point there
        #expect(between.allSatisfy { frame in output.times[frame].map { abs($0 - Double(frame) / 240) < 1e-6 } ?? false })
        // Models run too rarely to say where the hands are: it stands down
        let rare = Self.analysed(withPost: false).filter { $0.index % 12 == 0 }
        let stoodDown = try await MotionHeadStage().run(
            source: DrawnClip(), frames: rare, swing: Self.swing, clubLength: Self.clubLength,
            before: MotionHeadStage.before, frameRate: 240, displayOrientation: .portrait
        )
        #expect(stoodDown.summary.skipped != nil && stoodDown.sightings.isEmpty)
    }

    @Test("Started earlier before the top it finds the heads there; face on it starts earlier than from behind")
    func startsEarlierWhenAsked() async throws {
        // The top at frame 72: 0.1 s before it is frame 48, 0.2 s frame 24. The post is under frames 30 to 60.
        func seen(_ before: TimeInterval) async throws -> MotionHeadStage.Output {
            try await MotionHeadStage().run(
                source: DrawnClip(), frames: Self.analysed(withPost: true), swing: Self.swing, clubLength: Self.clubLength,
                before: before, frameRate: 240, displayOrientation: .portrait
            )
        }
        let late = try await seen(0.1), early = try await seen(0.2)
        #expect(late.sightings.keys.allSatisfy { $0 >= 48 } && late.rejected.allSatisfy { $0 >= 48 })
        #expect((30 ..< 48).filter { early.sightings[$0] != nil && early.rejected.contains($0) }.count >= 15)
        #expect(MotionHeadStage.before(.faceOn, frameRate: 240) == 0.6 && MotionHeadStage.before(.faceOn, frameRate: 119.9) == 0.6)
        #expect(MotionHeadStage.before(.faceOn, frameRate: 60) == 0.4, "earlier made the drivers' path worse below slow motion")
        #expect(MotionHeadStage.before(.downTheLine, frameRate: 240) == 0.4 && MotionHeadStage.before(.unknown, frameRate: 240) == 0.4)
    }

    @Test("Does nothing when the camera moves, and says so")
    func standsDownOnAMovingCamera() async throws {
        let output = try await Self.run(DrawnClip(pan: 3))
        #expect(output.sightings.isEmpty && output.rejected.isEmpty)
        #expect(output.summary.skipped?.contains("camera is moving") == true, "\(output.summary.skipped ?? "not skipped")")
    }

    @Test("Does nothing on a clip of fewer than 20 frames a second")
    func standsDownBelowTwentyFrames() async throws {
        let output = try await Self.run(frameRate: 15)
        #expect(output.sightings.isEmpty && output.rejected.isEmpty)
        #expect(output.summary.skipped != nil)
    }

    @Test("Display coordinates map to the stored picture and back, whichever way up it is stored")
    func geometryRoundTrips() {
        for orientation in [VideoOrientation.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight] {
            for shrink in [1.0, 1.4, 2.0] {
                var geometry = MotionHeadStage.Geometry(bufferWidth: 1920, bufferHeight: 1080, orientation: orientation)
                geometry.crop = (200, 100, 800, 600)
                geometry.small = (Int(800 / shrink), Int(600 / shrink))
                let point = CGPoint(x: 0.31, y: 0.62)
                let back = geometry.display(geometry.pixel(point))
                #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9, "\(orientation) at 1/\(shrink)")
            }
        }
        // A clip filmed upright is stored on its side: its shown height is the stored width
        #expect(MotionHeadStage.Geometry(bufferWidth: 1920, bufferHeight: 1080, orientation: .landscapeLeft).displayHeight == 1920)
        #expect(MotionHeadStage.Geometry(bufferWidth: 1920, bufferHeight: 1080, orientation: .portrait).displayHeight == 1080)
    }

    @Test("A grey cut-out of a colour picture, at full and half size")
    func greyCutOut() throws {
        let picture = Scene.picture(40)
        let buffer = DrawnClip.buffer(picture)
        let crop = (x: 40, y: 60, width: 200, height: 160)
        let full = try #require(MotionHeadStage.gray(buffer, crop: crop))
        #expect(full.count == 200 * 160)
        // Grey in, the same grey out (to rounding)
        for (x, y) in [(0, 0), (57, 91), (199, 159)] {
            #expect(abs(Int(full[y * 200 + x]) - Int(picture[(y + 60) * Scene.width + x + 40])) <= 1)
        }
        let half = try #require(MotionHeadStage.gray(buffer, crop: crop, size: (100, 80)))
        #expect(half.count == 100 * 80)
    }
}
