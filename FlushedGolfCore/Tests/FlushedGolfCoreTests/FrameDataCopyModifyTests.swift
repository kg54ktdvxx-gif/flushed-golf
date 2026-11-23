// MARK: - FrameDataCopyModifyTests.swift

// FlushedGolfCore
// Regression tests for B5 fix: FrameData's var fields enable copy-and-modify
// semantics without losing sibling analysis results.

@testable import FlushedGolfCore
import CoreMedia
import Foundation
import Testing

// MARK: - FrameDataCopyModifyTests

@Suite("FrameData Copy-Modify")
struct FrameDataCopyModifyTests {
    // MARK: - Test Helpers

    /// Creates a FrameData with all analysis fields populated.
    private func makeFullyPopulatedFrame() -> FrameData {
        let phase = SwingPhaseDetection(
            frameIndex: 5,
            timestamp: 0.5,
            phase: .impact,
            confidence: 0.95,
            boundingBox: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            allConfidences: [.impact: 0.95]
        )

        let club = ClubDetection(
            frameIndex: 5,
            timestamp: 0.5,
            components: [],
            shaftAngle: 1.2,
            source: .yolo,
            detectedClubType: nil
        )

        let ball = BallDetection(
            frameIndex: 5,
            timestamp: 0.5,
            boundingBox: CGRect(x: 0.4, y: 0.5, width: 0.05, height: 0.05),
            confidence: 0.88
        )

        let keypoints = (0..<17).map { i in
            Keypoint2D(x: Float(i) * 0.05, y: Float(i) * 0.05, confidence: 0.9)
        }
        let pose = FrameKeypoints(
            frameId: UUID(),
            frameIndex: 5,
            timestamp: 0.5,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.1, y: 0.1, width: 0.5, height: 0.8)
        )

        let intrinsics = CameraIntrinsics.defaultiPhone(width: 1920, height: 1080)

        return FrameData(
            frameIndex: 5,
            timestamp: 0.5,
            presentationTime: CMTime(value: 300, timescale: 600),
            pixelBuffer: nil,
            frameRate: 240.0,
            cameraIntrinsics: intrinsics,
            pose: pose,
            club: club,
            phase: phase,
            ball: ball
        )
    }

    // MARK: - Field Preservation Tests

    @Test("Modifying pose preserves ball, club, phase, and cameraIntrinsics")
    func modifyPosePreservesOtherFields() {
        var frame = makeFullyPopulatedFrame()
        let originalBall = frame.ball
        let originalClub = frame.club
        let originalPhase = frame.phase
        let originalIntrinsics = frame.cameraIntrinsics

        // Modify pose (simulating pipeline update)
        let newKeypoints = (0..<17).map { i in
            Keypoint2D(x: Float(i) * 0.06, y: Float(i) * 0.06, confidence: 0.95)
        }
        frame.pose = FrameKeypoints(
            frameId: UUID(),
            frameIndex: 5,
            timestamp: 0.5,
            keypoints: newKeypoints,
            boundingBox: NormalizedRect(x: 0.15, y: 0.15, width: 0.5, height: 0.8)
        )

        // All other fields preserved
        #expect(frame.ball?.frameIndex == originalBall?.frameIndex)
        #expect(frame.ball?.confidence == originalBall?.confidence)
        #expect(frame.club?.frameIndex == originalClub?.frameIndex)
        #expect(frame.club?.shaftAngle == originalClub?.shaftAngle)
        #expect(frame.phase?.phase == originalPhase?.phase)
        #expect(frame.phase?.confidence == originalPhase?.confidence)
        #expect(frame.cameraIntrinsics?.focalLengthX == originalIntrinsics?.focalLengthX)
    }

    @Test("Modifying club preserves pose3D, ball, and phase")
    func modifyClubPreservesOtherFields() {
        var frame = makeFullyPopulatedFrame()
        let originalPose = frame.pose
        let originalBall = frame.ball
        let originalPhase = frame.phase

        // Modify club
        frame.club = ClubDetection(
            frameIndex: 5,
            timestamp: 0.5,
            components: [],
            shaftAngle: 2.0,
            source: .visionTracker,
            detectedClubType: nil
        )

        #expect(frame.pose?.frameIndex == originalPose?.frameIndex)
        #expect(frame.ball?.confidence == originalBall?.confidence)
        #expect(frame.phase?.phase == originalPhase?.phase)
    }

    @Test("Modifying phase preserves all other fields")
    func modifyPhasePreservesAll() {
        var frame = makeFullyPopulatedFrame()
        let originalPose = frame.pose
        let originalClub = frame.club
        let originalBall = frame.ball

        // Modify phase
        frame.phase = SwingPhaseDetection(
            frameIndex: 5,
            timestamp: 0.5,
            phase: .followThrough,
            confidence: 0.88,
            boundingBox: nil,
            allConfidences: [:]
        )

        #expect(frame.pose?.frameIndex == originalPose?.frameIndex)
        #expect(frame.club?.source == originalClub?.source)
        #expect(frame.ball?.confidence == originalBall?.confidence)
    }

    @Test("Clearing pixelBuffer preserves all analysis results")
    func clearPixelBufferPreservesAnalysis() {
        var frame = makeFullyPopulatedFrame()

        // Clear pixel buffer (common in pipeline to save memory)
        frame.pixelBuffer = nil

        #expect(frame.pose != nil)
        #expect(frame.club != nil)
        #expect(frame.phase != nil)
        #expect(frame.ball != nil)
        #expect(frame.cameraIntrinsics != nil)
        #expect(frame.frameIndex == 5)
        #expect(frame.timestamp == 0.5)
        #expect(frame.frameRate == 240.0)
    }

    @Test("Codable round-trip preserves all fields")
    func codableRoundTrip() throws {
        let original = makeFullyPopulatedFrame()

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(FrameData.self, from: data)

        // Core fields
        #expect(decoded.frameIndex == original.frameIndex)
        #expect(decoded.timestamp == original.timestamp)
        #expect(decoded.frameRate == original.frameRate)
        #expect(decoded.width == original.width)
        #expect(decoded.height == original.height)

        // Analysis results
        #expect(decoded.pose != nil)
        #expect(decoded.pose?.keypoints.count == original.pose?.keypoints.count)
        #expect(decoded.club != nil)
        #expect(decoded.club?.source == original.club?.source)
        #expect(decoded.phase != nil)
        #expect(decoded.phase?.phase == original.phase?.phase)
        #expect(decoded.ball != nil)
        #expect(decoded.ball?.confidence == original.ball?.confidence)
        #expect(decoded.cameraIntrinsics != nil)
        #expect(decoded.cameraIntrinsics?.focalLengthX == original.cameraIntrinsics?.focalLengthX)

        // Pixel buffer is nil after decode (expected)
        #expect(decoded.pixelBuffer == nil)
    }
}
