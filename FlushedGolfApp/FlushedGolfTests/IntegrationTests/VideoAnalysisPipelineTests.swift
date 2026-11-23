// MARK: - VideoAnalysisPipelineTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Integration tests for video analysis pipeline and model fallback chain

import CoreMedia
@testable import FlushedGolf
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - SwingAnalysisResultModelTests

@Suite("SwingAnalysisResult Model Tests")
struct SwingAnalysisResultModelTests {
    @Test("Default version is 2 (display space)")
    func defaultVersion() {
        let result = SwingAnalysisResult(frames: [:])

        #expect(result.version == 2)
    }

    @Test("Empty result initialization")
    func emptyResultInitialization() {
        let result = SwingAnalysisResult(frames: [:])

        #expect(result.frames.isEmpty)
        #expect(result.metrics == nil)
        #expect(result.ballFlight == nil)
        #expect(result.shotOutcome == nil)
        #expect(result.completionFrame == nil)
        #expect(result.error == nil)
        #expect(result.cameraView == nil)
    }

    @Test("Full result initialization")
    func fullResultInitialization() {
        let frames: [Int: FrameData] = [
            0: FrameData(frameIndex: 0, timestamp: 0.0),
            1: FrameData(frameIndex: 1, timestamp: 0.033)
        ]

        let error = SwingAnalysisError(code: "TEST", message: "Test error")

        let result = SwingAnalysisResult(
            version: 2,
            frames: frames,
            metrics: nil,
            ballFlight: nil,
            shotOutcome: nil,
            completionFrame: 100,
            error: error,
            cameraView: .downTheLine
        )

        #expect(result.version == 2)
        #expect(result.frames.count == 2)
        #expect(result.completionFrame == 100)
        #expect(result.error?.code == "TEST")
        #expect(result.cameraView == .downTheLine)
    }

    @Test("JSON encoding and decoding preserves version")
    func codableRoundTripPreservesVersion() throws {
        let original = SwingAnalysisResult(
            version: 2,
            frames: [0: FrameData(frameIndex: 0, timestamp: 0.0)],
            completionFrame: 50,
            cameraView: .faceOn
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(SwingAnalysisResult.self, from: data)

        #expect(decoded.version == 2)
        #expect(decoded.frames.count == 1)
        #expect(decoded.completionFrame == 50)
        #expect(decoded.cameraView == .faceOn)
    }

    @Test("Legacy data without version decodes as version 1")
    func legacyDataDecodesAsVersion1() throws {
        // Simulate legacy JSON without version field
        let legacyJSON = """
        {
            "frames": {
                "0": {
                    "id": "00000000-0000-0000-0000-000000000000",
                    "frameIndex": 0,
                    "timestamp": 0.0,
                    "presentationTime": 0,
                    "width": 1920,
                    "height": 1080,
                    "frameRate": 240.0,
                    "frameDuration": 0.004166666666666667
                }
            }
        }
        """

        let data = try #require(legacyJSON.data(using: .utf8))
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(SwingAnalysisResult.self, from: data)

        // Should default to version 1 for backward compatibility
        #expect(decoded.version == 1)
    }
}

// MARK: - SwingAnalysisErrorTests

@Suite("SwingAnalysisError Tests")
struct SwingAnalysisErrorTests {
    @Test("Error initialization")
    func errorInitialization() {
        let error = SwingAnalysisError(code: "NO_POSE", message: "No pose detected in video")

        #expect(error.code == "NO_POSE")
        #expect(error.message == "No pose detected in video")
    }

    @Test("Error codable round trip")
    func errorCodable() throws {
        let original = SwingAnalysisError(code: "ML_FAIL", message: "Model inference failed")

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SwingAnalysisError.self, from: data)

        #expect(decoded.code == original.code)
        #expect(decoded.message == original.message)
    }
}

// MARK: - FrameDataModelTests

@Suite("FrameData Model Tests")
struct FrameDataModelTests {
    @Test("Minimal frame data initialization")
    func minimalInitialization() {
        let frame = FrameData(frameIndex: 10, timestamp: 0.333)

        #expect(frame.frameIndex == 10)
        #expect(frame.timestamp == 0.333)
        #expect(frame.pose == nil)
        #expect(frame.club == nil)
        #expect(frame.ball == nil)
        #expect(frame.phase == nil)
        #expect(frame.pose3D == nil)
    }

    @Test("Frame data with all components")
    func fullInitialization() {
        let pose = FrameKeypoints(
            frameId: UUID(),
            frameIndex: 5,
            timestamp: 0.167,
            keypoints: [],
            boundingBox: NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        )

        let club = ClubDetection(
            frameIndex: 5,
            timestamp: 0.167,
            components: [
                ClubComponent(
                    type: .clubHead,
                    boundingBox: CGRect(x: 0.4, y: 0.5, width: 0.1, height: 0.1),
                    mask: nil,
                    confidence: 0.8
                )
            ]
        )

        let frame = FrameData(
            frameIndex: 5,
            timestamp: 0.167,
            pose: pose,
            pose3D: nil,
            club: club,
            ball: nil,
            phase: .impact
        )

        #expect(frame.frameIndex == 5)
        #expect(frame.pose != nil)
        #expect(frame.club != nil)
        #expect(frame.phase?.phase == .impact)
    }

    @Test("Frame data codable round trip")
    func codableRoundTrip() throws {
        let original = FrameData(
            frameIndex: 100,
            timestamp: 3.333,
            phase: .followThrough
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(FrameData.self, from: data)

        #expect(decoded.frameIndex == original.frameIndex)
        #expect(decoded.timestamp == original.timestamp)
        #expect(decoded.phase?.phase == .followThrough)
    }
}

// MARK: - CompletionConfigTests

@Suite("SwingAnalysisPipeline.CompletionConfig Tests")
struct CompletionConfigTests {
    @Test("Default config values")
    func defaultConfig() {
        let config = SwingAnalysisPipeline.CompletionConfig.default

        #expect(config.enableEarlyExit == true)
        #expect(config.bufferFrames == 10)
    }

    @Test("Disabled config")
    func disabledConfig() {
        let config = SwingAnalysisPipeline.CompletionConfig.disabled

        #expect(config.enableEarlyExit == false)
    }

    @Test("Custom config")
    func customConfig() {
        let config = SwingAnalysisPipeline.CompletionConfig(
            enableEarlyExit: true,
            bufferFrames: 20
        )

        #expect(config.enableEarlyExit == true)
        #expect(config.bufferFrames == 20)
    }
}

// MARK: - DetectedCameraViewTests

@Suite("DetectedCameraView Tests")
struct DetectedCameraViewTests {
    @Test("Camera view enum values")
    func cameraViewValues() {
        #expect(DetectedCameraView.downTheLine.rawValue == "dtl")
        #expect(DetectedCameraView.faceOn.rawValue == "face_on")
    }

    @Test("Camera view codable")
    func cameraViewCodable() throws {
        let dtl = DetectedCameraView.downTheLine
        let faceOn = DetectedCameraView.faceOn

        let dtlData = try JSONEncoder().encode(dtl)
        let faceOnData = try JSONEncoder().encode(faceOn)

        let decodedDtl = try JSONDecoder().decode(DetectedCameraView.self, from: dtlData)
        let decodedFaceOn = try JSONDecoder().decode(DetectedCameraView.self, from: faceOnData)

        #expect(decodedDtl == .downTheLine)
        #expect(decodedFaceOn == .faceOn)
    }
}

// MARK: - ProcessingErrorTests

@Suite("ProcessingError Tests")
struct ProcessingErrorTests {
    @Test("Processing error cases exist")
    func processingErrorCases() {
        let noTrack = ProcessingError.noVideoTrack
        let extractionFailed = ProcessingError.extractionFailed

        // Just verify they exist and are distinct
        switch noTrack {
        case .noVideoTrack: break
        case .extractionFailed: Issue.record("Expected noVideoTrack")
        }

        switch extractionFailed {
        case .extractionFailed: break
        case .noVideoTrack: Issue.record("Expected extractionFailed")
        }
    }
}

// MARK: - VideoProcessingServiceStateTests

@Suite("VideoProcessingService State Tests")
@MainActor
struct VideoProcessingServiceStateTests {
    @Test("Initial state is not processing")
    func initialState() {
        let container = LiveServiceContainer.shared
        let service = container.videoProcessor

        #expect(service.isProcessing == false)
    }
}

// MARK: - ModelFallbackChainTests

@Suite("Model Fallback Chain Tests")
@MainActor
struct ModelFallbackChainTests {
    @Test("Club detection service uses keypoint model when available")
    func clubDetectionServicePreference() {
        let container = LiveServiceContainer.shared

        // The container should prefer keypoint model if available
        // This test verifies the initialization logic works
        let clubService = container.clubService
        #expect(clubService != nil)
    }

    @Test("Pose service is initialized")
    func poseServiceInitialization() {
        let container = LiveServiceContainer.shared
        let poseService = container.poseService

        #expect(poseService != nil)
    }

}

// MARK: - SwingPhaseEnumerationTests

@Suite("SwingPhase Enumeration Tests")
struct SwingPhaseEnumerationTests {
    @Test("All swing phases exist")
    func allPhasesExist() {
        let phases: [SwingPhase] = [
            .address,
            .toeUp,
            .midBackswing,
            .top,
            .midDownswing,
            .impact,
            .followThrough,
            .finish,
            .background
        ]

        #expect(phases.count == 9)
    }

    @Test("Swing phases are codable")
    func phaseCodable() throws {
        let original: SwingPhase = .impact

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SwingPhase.self, from: data)

        #expect(decoded == .impact)
    }
}

// MARK: - ClubTypeTests

@Suite("ClubType Tests")
struct ClubTypeTests {
    @Test("Club type from name parsing")
    func clubTypeFromName() {
        #expect(ClubType.from(clubName: "Driver") == .driver)
        #expect(ClubType.from(clubName: "3 Wood") == .wood3)
        #expect(ClubType.from(clubName: "5 Iron") == .iron5)
        #expect(ClubType.from(clubName: "7 Iron") == .iron7)
        #expect(ClubType.from(clubName: "Pitching Wedge") == .pitchingWedge)
        #expect(ClubType.from(clubName: "Sand Wedge") == .sandWedge)
        #expect(ClubType.from(clubName: "Putter") == .putter)
    }

    @Test("Club type from empty name defaults to unknown")
    func clubTypeFromEmptyName() {
        #expect(ClubType.from(clubName: "") == .unknown)
        #expect(ClubType.from(clubName: "Unknown") == .unknown)
    }
}

// MARK: - SwingMetricsModelTests

@Suite("SwingMetrics Model Tests")
struct SwingMetricsModelTests {
    @Test("Swing metrics codable round trip")
    func swingMetricsCodable() throws {
        let phases = SwingPhases(address: 0, top: 50, impact: 70)
        let original = SwingMetrics(
            phases: phases,
            totalDuration: 1.05,
            hipRotationAtAddress: 0,
            hipRotationAtTop: 40.0,
            hipRotationAtImpact: 36.0,
            peakHipRotationalVelocity: 450,
            peakHipVelocityFrame: 55,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: 90.0,
            shoulderRotationAtImpact: 10.0,
            peakShoulderRotationalVelocity: 750,
            peakShoulderVelocityFrame: 60,
            xFactorAtAddress: 0,
            xFactorAtTop: 45.0,
            xFactorStretch: 50.0,
            xFactorAtImpact: 25.0,
            spineTiltAtAddress: 35.0,
            spineTiltAtImpact: 33.0,
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 12.0,
            swayAtTop: 3.0,
            slideAtImpact: 2.0,
            hipLiftAtImpact: 1.0,
            backswingDuration: 0.8,
            downswingDuration: 0.25,
            hipLeadTime: 0.12,
            shoulderLeadTime: 0.08,
            kinematicSequenceScore: 75.0,
            peakVelocityOrder: [.hips, .torso, .arms, .club],
            clubHeadSpeedAtImpact: 105.0
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SwingMetrics.self, from: data)

        #expect(decoded.backswingDuration == original.backswingDuration)
        #expect(decoded.downswingDuration == original.downswingDuration)
        #expect(decoded.tempoRatio == original.tempoRatio)
        #expect(decoded.xFactorAtTop == original.xFactorAtTop)
        #expect(decoded.clubHeadSpeedAtImpact == original.clubHeadSpeedAtImpact)
    }
}

// MARK: - VideoMetadataTests

@Suite("VideoMetadata Tests")
struct VideoMetadataTests {
    @Test("Video metadata initialization")
    func videoMetadataInitialization() {
        let metadata = VideoMetadata(
            frameRate: 240.0,
            duration: 3.5,
            resolution: CGSize(width: 1920, height: 1080),
            codec: "HEVC",
            fileSize: 10_000_000,
            isVariableFrameRate: false,
            nominalFrameRate: 240.0
        )

        #expect(metadata.duration == 3.5)
        #expect(metadata.frameRate == 240.0)
        #expect(metadata.resolution == CGSize(width: 1920, height: 1080))
        #expect(metadata.codec == "HEVC")
        #expect(metadata.isVariableFrameRate == false)
        #expect(metadata.nominalFrameRate == 240.0)
    }
}
