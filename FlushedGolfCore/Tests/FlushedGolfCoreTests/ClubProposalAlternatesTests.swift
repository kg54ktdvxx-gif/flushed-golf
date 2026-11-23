// MARK: - ClubProposalAlternatesTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Which of the keypoint model's other proposals are kept beside a frame's detection
// (`YOLOPostProcessor.alternates`), for the motion stage to decide between (`MotionHeadStage`).

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club proposal alternates")
struct ClubProposalAlternatesTests {
    typealias Proposal = YOLOPostProcessor.PoseDetection

    /// A club from a grip to a head, with a box around the two
    static func club(grip: CGPoint, head: CGPoint, confidence: Float, headConfidence: Float = 0.9) -> Proposal {
        let box = CGRect(
            x: min(grip.x, head.x) - 0.01, y: min(grip.y, head.y) - 0.01,
            width: abs(grip.x - head.x) + 0.02, height: abs(grip.y - head.y) + 0.02
        )
        let middle = CGPoint(x: (grip.x + head.x) / 2, y: (grip.y + head.y) / 2)
        return Proposal(confidence: confidence, classIndex: 0, bbox: box, keypoints: [
            (Float(grip.x), Float(grip.y), 0.9), (Float(middle.x), Float(middle.y), 0.9),
            (Float(head.x), Float(head.y), headConfidence)
        ])
    }

    static let hands = CGPoint(x: 0.5, y: 0.5)
    static let processor = YOLOPostProcessor(confidenceThreshold: 0.2, iouThreshold: 0.45)

    @Test("A second club from the same hands to somewhere else is kept")
    func aRivalIsKept() {
        let best = Self.club(grip: Self.hands, head: CGPoint(x: 0.7, y: 0.6), confidence: 0.5)
        let real = Self.club(grip: Self.hands, head: CGPoint(x: 0.52, y: 0.45), confidence: 0.3)
        let kept = Self.processor.alternates(to: best, among: [real], headIndex: 2)
        #expect(kept.count == 1)
        #expect(kept.first?.confidence == 0.3)
    }

    @Test("The same club again is not: an overlapping box, or a head at the same place")
    func theSameClubAgain() {
        let best = Self.club(grip: Self.hands, head: CGPoint(x: 0.7, y: 0.6), confidence: 0.5)
        let nudged = Self.club(grip: CGPoint(x: 0.505, y: 0.5), head: CGPoint(x: 0.705, y: 0.605), confidence: 0.45)
        let sameHead = Self.club(grip: CGPoint(x: 0.3, y: 0.9), head: CGPoint(x: 0.706, y: 0.604), confidence: 0.4)
        #expect(Self.processor.alternates(to: best, among: [nudged, sameHead], headIndex: 2).isEmpty)
    }

    @Test("The most confident first, three at most, and none without a head")
    func orderAndLimits() {
        let best = Self.club(grip: Self.hands, head: CGPoint(x: 0.7, y: 0.6), confidence: 0.6)
        let others = [
            Self.club(grip: Self.hands, head: CGPoint(x: 0.2, y: 0.2), confidence: 0.16),
            Self.club(grip: Self.hands, head: CGPoint(x: 0.3, y: 0.8), confidence: 0.4),
            Self.club(grip: Self.hands, head: CGPoint(x: 0.8, y: 0.2), confidence: 0.5, headConfidence: 0.1),
            Self.club(grip: Self.hands, head: CGPoint(x: 0.5, y: 0.1), confidence: 0.3),
            Self.club(grip: Self.hands, head: CGPoint(x: 0.9, y: 0.9), confidence: 0.2)
        ]
        let kept = Self.processor.alternates(to: best, among: others, headIndex: 2)
        #expect(kept.map(\.confidence) == [0.4, 0.3, 0.2])
    }

    @Test("Two of the same other club count once")
    func duplicatesAmongTheOthers() {
        let best = Self.club(grip: Self.hands, head: CGPoint(x: 0.7, y: 0.6), confidence: 0.6)
        let one = Self.club(grip: Self.hands, head: CGPoint(x: 0.52, y: 0.4), confidence: 0.35)
        let again = Self.club(grip: Self.hands, head: CGPoint(x: 0.523, y: 0.402), confidence: 0.3)
        let kept = Self.processor.alternates(to: best, among: [again, one], headIndex: 2)
        #expect(kept.map(\.confidence) == [0.35])
    }

    // MARK: - The box round the whole club

    @Test("A proposal with a head carries the box the detector drew round the whole club; one without a head does not")
    func theWholeClubsBox() throws {
        // A club cut off by the top of the picture: its box runs to the edge, its head mark is on the shaft below
        var cutOff = Self.club(grip: Self.hands, head: CGPoint(x: 0.45, y: 0.15), confidence: 0.7)
        cutOff = Proposal(
            confidence: cutOff.confidence, classIndex: 0,
            bbox: CGRect(x: 0.40, y: 0.01, width: 0.12, height: 0.5), keypoints: cutOff.keypoints
        )
        let parts = Self.processor.clubComponents(of: cutOff, numKeypoints: 3)
        #expect(parts.map(\.type) == [.grip, .shaft, .clubHead, .whole])
        let whole = try #require(parts.first { $0.type == .whole })
        #expect(abs(whole.boundingBox.minY - 0.01) < 1e-6 && abs(whole.boundingBox.width - 0.12) < 1e-6)
        #expect(whole.confidence == 0.7)
        // The head mark is where it was: the small box around the keypoint
        let head = try #require(parts.first { $0.type == .clubHead })
        #expect(abs(head.center.y - 0.15) < 1e-4)

        // With no head there is no club to draw a path for, and no box is kept
        let headless = Self.club(grip: Self.hands, head: CGPoint(x: 0.45, y: 0.15), confidence: 0.7, headConfidence: 0.1)
        #expect(!Self.processor.clubComponents(of: headless, numKeypoints: 3).contains { $0.type == .whole || $0.type == .clubHead })
    }
}
