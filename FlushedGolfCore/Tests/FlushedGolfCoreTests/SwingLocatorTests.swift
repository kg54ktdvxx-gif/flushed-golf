// MARK: - SwingLocatorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The quick first look that decides which seconds of a clip are analysed on every frame.
//
// `TwoCameraLocator.lzfse` is what that look saw on 121 moments of the owner's range session of
// 15 Nov 2026, each filmed face on (iPhone 17 Pro Max) and down the line (iPhone 16 Pro Max) at
// 1080p and 240 fps, 5.5 s cut around a loud sound: the club heads it kept on every 8th frame, and
// the golfer's height from the body pose, eyes to ankles (0.18–0.46 of the picture; the phones were
// moved between clips). `swing` says whether the moment is a real full swing: the head travelled at
// least 3 golfer heights in a third of a second face on and 1.3 down the line, counting every
// detection whatever its confidence. 91 are, 30 are not (a clap, a waggle, a neighbour's shot). Made
// with `MLTraining/Scripts/two_camera_track_swings.py` and `two_camera_fixtures.py`; only numbers
// are stored, no pictures.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing locator")
struct SwingLocatorTests {
    struct Moment: Decodable {
        let name: String
        let view: String
        /// Nil when the first look saw no body
        let bodyHeight: CGFloat?
        let swing: Bool
        let samples: [[Double]]

        var locatorSamples: [SwingLocator.Sample] {
            samples.map { SwingLocator.Sample(time: $0[0], position: CGPoint(x: $0[1], y: $0[2])) }
        }
    }

    /// Both phones filmed 1080 × 1920
    static let aspect: CGFloat = 1080.0 / 1920.0

    static func moments() throws -> [Moment] {
        let url = try #require(
            Bundle.module.url(forResource: "TwoCameraLocator", withExtension: "lzfse")
                ?? Bundle.module.url(forResource: "TwoCameraLocator", withExtension: "lzfse", subdirectory: "SwingSet"),
            "Missing the two-camera fixture"
        )
        let json = try (Data(contentsOf: url) as NSData).decompressed(using: .lzfse) as Data
        return try JSONDecoder().decode([Moment].self, from: json)
    }

    // MARK: - Real swings from further back

    @Test("Every real swing gets a window, in both views, at every camera distance", arguments: ["face_on", "down_the_line"])
    func findsEverySwing(view: String) throws {
        let moments = try Self.moments().filter { $0.view == view && $0.swing }
        #expect(moments.count == 91)
        let missed = moments.filter {
            SwingLocator().windows(in: $0.locatorSamples, aspect: Self.aspect, bodyHeight: $0.bodyHeight).isEmpty
        }
        #expect(missed.isEmpty, "No window for \(missed.map(\.name))")
    }

    @Test("A window holds the swing: from 1.8 s before the strike (the address) to 1 s after it (the finish)")
    func windowHoldsTheStrike() throws {
        // Every cut-out has its loud sound 3.5 s in. The peak of travel is usually just after it,
        // but 0.8 s before it on two driver swings down the line (P4_S08, P4_S10), where the
        // first look saw only the backswing.
        for moment in try Self.moments() where moment.swing {
            let windows = SwingLocator().windows(in: moment.locatorSamples, aspect: Self.aspect, bodyHeight: moment.bodyHeight)
            #expect(
                windows.contains { $0.lowerBound <= 1.7 && $0.upperBound >= 4.5 },
                "\(moment.name) \(moment.view): \(windows)"
            )
        }
    }

    @Test("Few other moments are let through: 3 of 30 face on, none down the line")
    func fewOtherMomentsPass() throws {
        let others = try Self.moments().filter { !$0.swing }
        func passed(_ view: String) -> [String] {
            others.filter { $0.view == view }
                .filter { !SwingLocator().windows(in: $0.locatorSamples, aspect: Self.aspect, bodyHeight: $0.bodyHeight).isEmpty }
                .map(\.name)
        }
        #expect(passed("face_on").count <= 3, "\(passed("face_on"))")
        #expect(passed("down_the_line").isEmpty, "\(passed("down_the_line"))")
    }

    @Test("The limit that measured against the picture missed most of these swings")
    func pictureHeightLimitMissedThem() throws {
        // Break the rule on purpose: the limit before 15 Nov 2026 was 0.75 of the picture's height
        var old = SwingLocator()
        old.configuration.minTravel = 0.75
        old.configuration.assumedBodyHeight = 1
        old.configuration.minShareOfStrongest = 0
        func found(_ view: String) throws -> Int {
            try Self.moments().filter { $0.view == view && $0.swing }
                .count(where: { !old.windows(in: $0.locatorSamples, aspect: Self.aspect).isEmpty })
        }
        // 75 and 22 of the 91
        #expect(try found("face_on") < 80)
        #expect(try found("down_the_line") < 25)
    }

    // MARK: - The rule itself

    /// A head moving straight down the picture at a steady speed for `duration` seconds from `start`
    static func sweep(from start: TimeInterval, length: CGFloat, duration: TimeInterval = 0.3) -> [SwingLocator.Sample] {
        stride(from: 0.0, through: duration, by: 1.0 / 30).map {
            SwingLocator.Sample(time: start + $0, position: CGPoint(x: 0.5, y: 0.2 + length * CGFloat($0 / duration)))
        }
    }

    @Test("The same travel is a swing for a small golfer and not for one who fills the picture")
    func travelIsMeasuredAgainstTheGolfer() {
        let samples = Self.sweep(from: 2, length: 0.35)
        #expect(SwingLocator().candidates(in: samples, aspect: Self.aspect, bodyHeight: 0.2).count == 1)
        #expect(SwingLocator().candidates(in: samples, aspect: Self.aspect, bodyHeight: 0.4).isEmpty)
    }

    @Test("With no body seen the golfer is taken to be a third of the picture")
    func assumedHeight() {
        #expect(SwingLocator().candidates(in: Self.sweep(from: 2, length: 0.40), aspect: Self.aspect).count == 1)
        #expect(SwingLocator().candidates(in: Self.sweep(from: 2, length: 0.30), aspect: Self.aspect).isEmpty)
    }

    @Test("A waggle beside a full swing is dropped; a practice swing is kept")
    func secondMomentIsJudgedAgainstTheStrongest() {
        let swing = Self.sweep(from: 10, length: 0.6)
        let waggle = Self.sweep(from: 4, length: 0.28)
        let practice = Self.sweep(from: 4, length: 0.55)
        let locator = SwingLocator()
        // On its own the waggle is over the limit for this golfer (a quarter of the picture tall)
        #expect(locator.candidates(in: waggle, aspect: Self.aspect, bodyHeight: 0.25).count == 1)
        #expect(locator.candidates(in: waggle + swing, aspect: Self.aspect, bodyHeight: 0.25).map(\.time).allSatisfy { $0 > 9 })
        #expect(locator.candidates(in: practice + swing, aspect: Self.aspect, bodyHeight: 0.25).count == 2)
    }

    @Test("The golfer's height is the median over the frames, or nothing when it cannot be trusted")
    func bodyHeight() {
        #expect(SwingLocator.bodyHeight(from: [0.44, 0.45, 0.12, 0.46, 0.45]) == 0.45)
        #expect(SwingLocator.bodyHeight(from: [0.45, 0.46]) == nil)
        #expect(SwingLocator.bodyHeight(from: [0.02, 0.03, 0.02]) == nil)
        #expect(SwingLocator.bodyHeight(from: [1.4, 1.5, 1.6]) == nil)
        #expect(SwingLocator.bodyHeight(from: []) == nil)
    }

    @Test("One frame's height is eyes to ankles, not the pose's padded box")
    func golferHeightOfOnePose() {
        func pose(head: Float?, ankles: Float?) -> FrameKeypoints {
            var keypoints = [Keypoint2D](repeating: Keypoint2D(x: 0.5, y: 0.5, confidence: 0), count: 17)
            if let head {
                keypoints[KeypointIndex.leftEye.rawValue] = Keypoint2D(x: 0.49, y: head, confidence: 0.9)
                keypoints[KeypointIndex.rightEye.rawValue] = Keypoint2D(x: 0.51, y: head, confidence: 0.9)
                // An unsure point elsewhere is not counted
                keypoints[KeypointIndex.nose.rawValue] = Keypoint2D(x: 0.5, y: 0.9, confidence: 0.1)
            }
            if let ankles {
                keypoints[KeypointIndex.leftAnkle.rawValue] = Keypoint2D(x: 0.45, y: ankles, confidence: 0.8)
                keypoints[KeypointIndex.rightAnkle.rawValue] = Keypoint2D(x: 0.55, y: ankles, confidence: 0.8)
            }
            return FrameKeypoints(
                frameId: UUID(), frameIndex: 0, timestamp: 0, keypoints: keypoints,
                boundingBox: NormalizedRect(x: 0.3, y: 0.2, width: 0.4, height: 0.5), clubKeypoints: nil, isSmoothed: false
            )
        }
        let height = SwingLocator.golferHeight(of: pose(head: 0.3, ankles: 0.5))
        #expect(abs((height ?? 0) - 0.2) < 0.0001)
        #expect(SwingLocator.golferHeight(of: pose(head: nil, ankles: 0.5)) == nil)
        #expect(SwingLocator.golferHeight(of: pose(head: 0.3, ankles: nil)) == nil)
    }
}
