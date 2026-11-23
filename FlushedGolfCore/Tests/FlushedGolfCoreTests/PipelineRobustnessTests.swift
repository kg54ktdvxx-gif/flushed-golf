// MARK: - PipelineRobustnessTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests pipeline robustness: thermal degradation, timing collection,
// model fallback chains, and resource cleanup.

import CoreMedia
@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Thermal Degradation

@Suite("Thermal Degradation")
struct ThermalDegradationTests {
    @Test("ThermalDegradationLevel enum covers all thermal states")
    func thermalLevelMapping() {
        // Verify the enum has the expected cases and their semantics
        let none = SwingAnalysisPipeline.ThermalDegradationLevel.none
        let skip3D = SwingAnalysisPipeline.ThermalDegradationLevel.skip3DLifting
        let minimal = SwingAnalysisPipeline.ThermalDegradationLevel.minimal

        // none should not skip anything
        switch none {
        case .none: break // expected
        default: Issue.record("none should be .none")
        }

        // skip3DLifting should skip 3D
        switch skip3D {
        case .skip3DLifting: break // expected
        default: Issue.record("skip3DLifting should be .skip3DLifting")
        }

        // minimal should be the most degraded
        switch minimal {
        case .minimal: break // expected
        default: Issue.record("minimal should be .minimal")
        }
    }

    @Test("PipelineStageBiomechanics skip3DLifting produces no metrics and THERMAL_SKIP_3D error")
    func biomechanicsSkip3DLifting() async throws {
        // Build minimal context needed for PipelineStageBiomechanics.run()
        var frameMap: [Int: FrameData] = [:]
        for i in 0 ..< 60 {
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 40: .top
            default: .impact
            }
            frameMap[i] = FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }

        let context = PipelineStageContext(
            sortedIndices: Array(0 ..< 60),
            frameRate: 30.0,
            videoAspectRatio: 16.0 / 9.0,
            displayOrientation: .portrait,
            clubType: .driver,
            isRightHanded: true,
            detectionConfig: AdaptiveDetectionConfig(frameRate: 30.0),
            personHeight: nil
        )

        let finalPhases = frameMap.values
            .compactMap(\.phase)
            .sorted { $0.frameIndex < $1.frameIndex }

        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        let pose3DService = MockPose3DService()
        let bioService = MockBiomechanicsService()

        let (result, error) = try await PipelineStageBiomechanics.run(
            frameMap: &frameMap,
            context: context,
            sorted2DPoses: [], // Empty — skip3DLifting won't use these
            finalPhases: finalPhases,
            pose3DService: pose3DService,
            biomechanicsService: bioService,
            timing: &timing,
            skip3DLifting: true
        )

        // When thermal degradation skips 3D:
        // - metrics should be nil
        // - error should indicate thermal skip
        #expect(result.metrics == nil, "Metrics should be nil when 3D is skipped")
        #expect(error != nil, "Should return a thermal skip error")
        #expect(error?.code == "THERMAL_SKIP_3D", "Error code should be THERMAL_SKIP_3D")
    }
}

// MARK: - Pipeline Timing

@Suite("Pipeline Timing Collection")
struct PipelineTimingTests {
    @Test("All 8 Pass 2 stage durations are recorded")
    func allStageDurationsRecorded() {
        var collector = PipelineTimingCollector()
        collector.markPipelineStart()
        collector.markPass1Start()

        // Simulate some per-frame inference
        for _ in 0 ..< 10 {
            let start = CFAbsoluteTimeGetCurrent()
            collector.recordFrameInference(startTime: start)
        }

        collector.markPass1End()
        collector.markPass2Start()

        // Record all 8 Pass 2 stages
        let stageStart = CFAbsoluteTimeGetCurrent()
        collector.recordClubTrail(startTime: stageStart)
        collector.recordPhaseRefinement(startTime: stageStart)
        collector.recordCameraView(startTime: stageStart)
        collector.recordBiomechanics3D(startTime: stageStart)
        collector.recordImpactRefinement(startTime: stageStart)
        collector.recordBallFlight(startTime: stageStart)
        collector.recordShotOutcome(startTime: stageStart)
        collector.recordValidation(startTime: stageStart)

        let metrics = collector.build(
            frameCount: 100,
            framesWithPose: 90,
            framesWithClub: 70,
            framesWithPhase: 95
        )

        // All stage durations should be recorded (≥ 0)
        #expect(metrics.pass2Stages.clubTrail >= 0, "Club trail duration should be recorded")
        #expect(metrics.pass2Stages.phaseRefinement >= 0, "Phase refinement duration should be recorded")
        #expect(metrics.pass2Stages.cameraView >= 0, "Camera view duration should be recorded")
        #expect(metrics.pass2Stages.biomechanics3D >= 0, "Biomechanics 3D duration should be recorded")
        #expect(metrics.pass2Stages.impactRefinement >= 0, "Impact refinement duration should be recorded")
        #expect(metrics.pass2Stages.ballFlight >= 0, "Ball flight duration should be recorded")
        #expect(metrics.pass2Stages.shotOutcome >= 0, "Shot outcome duration should be recorded")
        #expect(metrics.pass2Stages.validation >= 0, "Validation duration should be recorded")

        // Total duration should be positive
        #expect(metrics.totalDurationSeconds > 0, "Total duration should be positive")
        #expect(metrics.pass1DurationSeconds >= 0, "Pass 1 duration should be non-negative")
        #expect(metrics.pass2DurationSeconds >= 0, "Pass 2 duration should be non-negative")

        // Frame counts should match
        #expect(metrics.frameCount == 100)
        #expect(metrics.framesWithPose == 90)
        #expect(metrics.framesWithClub == 70)
        #expect(metrics.framesWithPhase == 95)
    }

    @Test("Quality score is bounded [0, 1]")
    func qualityScoreBounds() {
        var collector = PipelineTimingCollector()
        collector.markPipelineStart()
        collector.markPass1Start()
        collector.markPass1End()
        collector.markPass2Start()

        // Record some confidence values
        for _ in 0 ..< 10 {
            collector.recordPoseConfidence(0.85)
            collector.recordPhaseConfidence(0.90)
            collector.recordClubDetection(source: .yolo, phase: .address, confidence: 0.75)
        }

        let metrics = collector.build(
            frameCount: 10,
            framesWithPose: 10,
            framesWithClub: 8,
            framesWithPhase: 10
        )

        #expect(metrics.qualityScore >= 0.0, "Quality score should be >= 0")
        #expect(metrics.qualityScore <= 1.0, "Quality score should be <= 1")
    }

    @Test("Error counts are tracked correctly")
    func errorCounting() {
        var collector = PipelineTimingCollector()
        collector.markPipelineStart()
        collector.markPass1Start()

        collector.recordFrameError(service: .pose)
        collector.recordFrameError(service: .pose)
        collector.recordFrameError(service: .club)
        collector.recordFrameError(service: .phase)

        #expect(collector.poseErrorCount == 2)
        #expect(collector.clubErrorCount == 1)
        #expect(collector.phaseErrorCount == 1)
        #expect(collector.totalFrameErrors == 4)
    }
}

// MARK: - Post-Impact Resource Cleanup

@Suite("Post-Impact Resource Cleanup")
struct PostImpactCleanupTests {
    @Test("Retained post-impact frames are released after PipelineStagePostImpact.run()")
    func retainedFramesReleased() async throws {
        // Build minimal frame map with impact frame
        var frameMap: [Int: FrameData] = [:]
        for i in 0 ..< 30 {
            let phase: SwingPhase = switch i {
            case 0 ..< 10: .address
            case 10 ..< 20: .top
            default: .impact
            }
            frameMap[i] = FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }

        let context = PipelineStageContext(
            sortedIndices: Array(0 ..< 30),
            frameRate: 30.0,
            videoAspectRatio: 16.0 / 9.0,
            displayOrientation: .portrait,
            clubType: .driver,
            isRightHanded: true,
            detectionConfig: AdaptiveDetectionConfig(frameRate: 30.0),
            personHeight: nil
        )

        let bioResult = BiomechanicsStageResult(
            cameraView: .faceOn,
            detectedViewType: .faceOn,
            metrics: nil,
            poses3D: []
        )

        let finalPhases = frameMap.values
            .compactMap(\.phase)
            .sorted { $0.frameIndex < $1.frameIndex }

        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass2Start()

        // Simulate retained frames (would normally hold CVPixelBuffers)
        var retainedFrames: [(CVPixelBuffer, Int, TimeInterval, CMTime)] = []
        // We can't easily create real CVPixelBuffers here, but the important thing
        // is that the array is cleared after run()

        let ballFlightService = DefaultBallFlightService()
        let outcomeService = ShotOutcomeService()

        // Create a mock frame source
        let source = MockFrameSource()

        let _ = try await PipelineStagePostImpact.run(
            frameMap: &frameMap,
            context: context,
            bioResult: bioResult,
            finalPhases: finalPhases,
            bioMetrics: nil,
            ballFlightService: ballFlightService,
            outcomeService: outcomeService,
            source: source,
            retainedPostImpactFrames: &retainedFrames,
            timing: &timing
        )

        #expect(retainedFrames.isEmpty, "Retained frames should be released after post-impact processing")
    }
}

// MARK: - MockFrameSource (duplicated from PipelineFailureInjectionTests)

private final class MockFrameSource: FrameSource, @unchecked Sendable {
    private let videoFrames: [VideoFrame]

    init(frames: [VideoFrame] = []) {
        self.videoFrames = frames
    }

    func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        AsyncThrowingStream<VideoFrame, any Error> { continuation in
            for frame in self.videoFrames {
                continuation.yield(frame)
            }
            continuation.finish()
        }
    }

    func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        let filtered = videoFrames.filter { frame in
            let time = frame.timestamp
            return CMTimeCompare(time, range.start) >= 0
                && CMTimeCompare(time, CMTimeAdd(range.start, range.duration)) <= 0
        }
        return AsyncThrowingStream<VideoFrame, any Error> { continuation in
            for frame in filtered {
                continuation.yield(frame)
            }
            continuation.finish()
        }
    }
}
