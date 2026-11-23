// MARK: - ClubTrailWriteBackTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Which frames lose their club head once the path is made
// (`SwingAnalysisPipeline.framesLosingTheirHead`), and what becomes of the detector's proposals
// once the motion stage has said which is the club (`SwingAnalysisPipeline.settleProposals`).

import CoreGraphics
import CoreMedia
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club trail write-back")
struct ClubTrailWriteBackTests {
    @Test("A head the path stage was given and did not keep leaves the result")
    func rejectedByThePathStage() {
        let losing = SwingAnalysisPipeline.framesLosingTheirHead(
            given: [10, 11, 12, 13], droppedByMotion: [], inTrail: [10, 11, 13]
        )
        #expect(losing == [12])
    }

    @Test("So does a head the motion stage dropped, when the path has nothing for its frame")
    func droppedByTheMotionStage() {
        // Frames 20 to 24: the detector's head was on a lamp and the motion stage dropped it. The
        // path filled 20 and 21 and left the rest (the gap was too long). Found 22 Nov 2026: 22 to
        // 24 kept the lamp as the detector's own head.
        let losing = SwingAnalysisPipeline.framesLosingTheirHead(
            given: [18, 19, 25, 26], droppedByMotion: [20, 21, 22, 23, 24], inTrail: [18, 19, 20, 21, 25, 26]
        )
        #expect(losing == [22, 23, 24])
    }

    @Test("A frame the path has a point for keeps it, whoever dropped the detector's head")
    func replacedByThePath() {
        let losing = SwingAnalysisPipeline.framesLosingTheirHead(
            given: [5], droppedByMotion: [6, 7], inTrail: [5, 6, 7]
        )
        #expect(losing.isEmpty)
    }

    // MARK: The detector's proposals

    /// A club with a head, a grip and a shaft around a point
    static func club(at point: CGPoint, confidence: Float, frame: Int) -> ClubDetection {
        func part(_ type: ClubComponentType, _ dx: CGFloat) -> ClubComponent {
            ClubComponent(
                type: type, boundingBox: CGRect(x: point.x + dx - 0.01, y: point.y - 0.01, width: 0.02, height: 0.02),
                mask: nil, confidence: confidence
            )
        }
        return ClubDetection(
            frameIndex: frame, timestamp: Double(frame) / 240,
            components: [part(.clubHead, 0), part(.grip, 0.2), part(.shaft, 0.1)]
        )
    }

    static func frames(_ range: Range<Int>, clubAt point: CGPoint) -> [Int: FrameData] {
        Dictionary(uniqueKeysWithValues: range.map { frame in
            (frame, FrameData(
                frameIndex: frame, timestamp: Double(frame) / 240,
                presentationTime: CMTime(value: CMTimeValue(frame), timescale: 240),
                pixelBuffer: nil, frameRate: 240, club: club(at: point, confidence: 0.7, frame: frame)
            ))
        })
    }

    static let lamp = CGPoint(x: 0.8, y: 0.2), head = CGPoint(x: 0.4, y: 0.5)

    @Test("A frame where another proposal is the club gets that proposal: head, grip and shaft")
    func anotherProposalBecomesTheClub() throws {
        var frames = Self.frames(10 ..< 14, clubAt: Self.lamp)
        let others = Dictionary(uniqueKeysWithValues: (10 ..< 14).map { frame in
            (frame, [Self.club(at: CGPoint(x: 0.1, y: 0.9), confidence: 0.4, frame: frame), Self.club(at: Self.head, confidence: 0.3, frame: frame)])
        })
        let settled = SwingAnalysisPipeline.settleProposals(taken: [11: 1, 12: 1], rejected: [], others: others, in: &frames)
        #expect(settled == [11: 2, 12: 2])
        for frame in [11, 12] {
            let club = try #require(frames[frame]?.club)
            #expect(abs((club.clubHead?.center.x ?? 0) - Self.head.x) < 1e-6)
            #expect(abs((club.grip?.center.x ?? 0) - (Self.head.x + 0.2)) < 1e-6, "the grip is the taken proposal's, not the lamp's")
            #expect(club.clubHead?.confidence == 0.3)
        }
        // The frames nothing was said about keep the detector's most confident
        #expect(abs((frames[10]?.club?.clubHead?.center.x ?? 0) - Self.lamp.x) < 1e-6)
        #expect(abs((frames[13]?.club?.clubHead?.center.x ?? 0) - Self.lamp.x) < 1e-6)
    }

    @Test("A frame whose head is not the club loses the whole proposal, grip and shaft too")
    func aRejectedProposalLeavesNothing() {
        var frames = Self.frames(20 ..< 23, clubAt: Self.lamp)
        let settled = SwingAnalysisPipeline.settleProposals(taken: [:], rejected: [21], others: [:], in: &frames)
        #expect(settled.isEmpty)
        #expect(frames[21]?.club == nil)
        #expect(frames[20]?.club?.grip != nil && frames[22]?.club?.grip != nil)
    }

    @Test("A proposal that is not there is not taken, and the frame is left as it was")
    func aMissingProposalIsNotTaken() {
        var frames = Self.frames(30 ..< 32, clubAt: Self.lamp)
        let others = [30: [Self.club(at: Self.head, confidence: 0.3, frame: 30)]]
        // Frame 30 has one other proposal, not three; frame 31 has none; frame 40 is not in the clip
        let settled = SwingAnalysisPipeline.settleProposals(taken: [30: 2, 31: 0, 40: 0], rejected: [], others: others, in: &frames)
        #expect(settled.isEmpty)
        #expect(abs((frames[30]?.club?.clubHead?.center.x ?? 0) - Self.lamp.x) < 1e-6)
        #expect(abs((frames[31]?.club?.clubHead?.center.x ?? 0) - Self.lamp.x) < 1e-6)
    }
}
