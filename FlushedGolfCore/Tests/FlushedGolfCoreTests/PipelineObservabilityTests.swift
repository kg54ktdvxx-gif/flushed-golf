// MARK: - PipelineObservabilityTests.swift

// FlushedGolfCore
// Tests for Phase 7 Pipeline Observability additions:
// error counting, stage breakdown formatting, backward-compatible decoding.

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - PipelineObservabilityTests

@Suite("Pipeline Observability")
struct PipelineObservabilityTests {
    // MARK: - PipelineTimingCollector Error Counting

    @Test("PipelineTimingCollector records error counts correctly")
    func timingCollectorErrorCounts() {
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass1Start()

        // Record some errors
        timing.recordFrameError(service: .pose)
        timing.recordFrameError(service: .pose)
        timing.recordFrameError(service: .pose)
        timing.recordFrameError(service: .club)
        timing.recordFrameError(service: .phase)
        timing.recordFrameError(service: .phase)

        #expect(timing.poseErrorCount == 3)
        #expect(timing.clubErrorCount == 1)
        #expect(timing.phaseErrorCount == 2)
        #expect(timing.totalFrameErrors == 6)
    }

    @Test("PipelineTimingCollector build() propagates error counts to PipelineMetrics")
    func buildPropagatesErrorCounts() {
        var timing = PipelineTimingCollector()
        timing.markPipelineStart()
        timing.markPass1Start()
        timing.markPass1End()
        timing.markPass2Start()

        timing.recordFrameError(service: .pose)
        timing.recordFrameError(service: .pose)
        timing.recordFrameError(service: .club)

        let metrics = timing.build(
            frameCount: 100,
            framesWithPose: 98,
            framesWithClub: 80,
            framesWithPhase: 99
        )

        #expect(metrics.poseFailureCount == 2)
        #expect(metrics.clubFailureCount == 1)
        #expect(metrics.phaseFailureCount == 0)
        #expect(metrics.frameCount == 100)
        #expect(metrics.framesWithPose == 98)
    }

    // MARK: - PipelineMetrics.pass2StageBreakdown

    @Test("PipelineMetrics pass2StageBreakdown is well-formatted")
    func stageBreakdownFormatting() {
        let stages = PipelineMetrics.Pass2StageDurations(
            clubTrail: 0.123,
            phaseRefinement: 0.456,
            cameraView: 0.010,
            biomechanics3D: 1.234,
            impactRefinement: 0.005,
            ballFlight: 0.089,
            shotOutcome: 0.012,
            validation: 0.003
        )

        let metrics = PipelineMetrics(
            totalDurationSeconds: 3.0,
            pass1DurationSeconds: 1.5,
            pass2DurationSeconds: 1.5,
            frameCount: 100,
            framesWithPose: 90,
            framesWithClub: 80,
            framesWithPhase: 95,
            frameInferenceDurations: [],
            pass2Stages: stages
        )

        let breakdown = metrics.pass2StageBreakdown
        let lines = breakdown.split(separator: "\n")

        // Should have 8 stage lines
        #expect(lines.count == 8)

        // Each line should follow "  StageName: X.XXXs" format
        #expect(breakdown.contains("Club Trail: 0.123s"))
        #expect(breakdown.contains("Phase Refinement: 0.456s"))
        #expect(breakdown.contains("Camera View: 0.010s"))
        #expect(breakdown.contains("Biomechanics 3D: 1.234s"))
        #expect(breakdown.contains("Impact Refinement: 0.005s"))
        #expect(breakdown.contains("Ball Flight: 0.089s"))
        #expect(breakdown.contains("Shot Outcome: 0.012s"))
        #expect(breakdown.contains("Validation: 0.003s"))
    }

    // MARK: - Backward-Compatible Decoding

    @Test("Error counts default to 0 for backward-compatible decoding")
    func backwardCompatibleDecoding() throws {
        // Simulate JSON from a pre-observability version (no error count fields)
        let json = """
        {
            "totalDurationSeconds": 2.5,
            "pass1DurationSeconds": 1.0,
            "pass2DurationSeconds": 1.5,
            "frameCount": 50,
            "framesWithPose": 48,
            "framesWithClub": 40,
            "framesWithPhase": 49,
            "frameInferenceDurations": [0.01, 0.02],
            "pass2Stages": {
                "clubTrail": 0.1,
                "phaseRefinement": 0.2,
                "cameraView": 0.05,
                "biomechanics3D": 0.8,
                "impactRefinement": 0.01,
                "ballFlight": 0.05,
                "shotOutcome": 0.01,
                "validation": 0.005
            }
        }
        """

        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(PipelineMetrics.self, from: data)

        #expect(decoded.poseFailureCount == 0)
        #expect(decoded.clubFailureCount == 0)
        #expect(decoded.phaseFailureCount == 0)
        #expect(decoded.usedRetainedFrames == false)
        #expect(decoded.frameCount == 50)
        #expect(decoded.framesWithPose == 48)
        // Confidence fields should default to 0 for pre-quality-score JSON
        #expect(decoded.averagePoseConfidence == 0)
        #expect(decoded.averageClubConfidence == 0)
        #expect(decoded.averagePhaseConfidence == 0)
        #expect(decoded.qualityScore == 0)
    }

    // MARK: - Quality Score

    @Test("PipelineMetrics qualityScore computed from detection rates and confidences")
    func qualityScoreComputation() {
        let metrics = PipelineMetrics(
            totalDurationSeconds: 3.0,
            pass1DurationSeconds: 1.5,
            pass2DurationSeconds: 1.5,
            frameCount: 100,
            framesWithPose: 90,
            framesWithClub: 80,
            framesWithPhase: 95,
            frameInferenceDurations: [],
            pass2Stages: .init(),
            averagePoseConfidence: 0.85,
            averageClubConfidence: 0.70,
            averagePhaseConfidence: 0.90
        )

        // qualityScore = poseRate*poseConf*0.4 + clubRate*clubConf*0.4 + phaseRate*phaseConf*0.2
        // = (0.9*0.85)*0.4 + (0.8*0.70)*0.4 + (0.95*0.90)*0.2
        // = 0.306 + 0.224 + 0.171 = 0.701
        let score = metrics.qualityScore
        #expect(score > 0.5, "Quality score should be positive for decent detections")
        #expect(score < 1.0, "Quality score should be < 1.0")
        #expect(abs(score - 0.701) < 0.01, "Quality score should match expected formula: got \(score)")
    }

    @Test("PipelineMetrics qualityScore is 0 for empty frames")
    func qualityScoreEmpty() {
        let metrics = PipelineMetrics(
            totalDurationSeconds: 0,
            pass1DurationSeconds: 0,
            pass2DurationSeconds: 0,
            frameCount: 0,
            framesWithPose: 0,
            framesWithClub: 0,
            framesWithPhase: 0,
            frameInferenceDurations: [],
            pass2Stages: .init()
        )
        #expect(metrics.qualityScore == 0, "Quality score should be 0 for empty frames")
    }

    // MARK: - Codable Round-Trip

    @Test("PipelineMetrics Codable round-trip preserves error counts")
    func codableRoundTrip() throws {
        let original = PipelineMetrics(
            totalDurationSeconds: 3.0,
            pass1DurationSeconds: 1.5,
            pass2DurationSeconds: 1.5,
            frameCount: 200,
            framesWithPose: 195,
            framesWithClub: 160,
            framesWithPhase: 198,
            frameInferenceDurations: [0.01, 0.015, 0.012],
            pass2Stages: .init(clubTrail: 0.1, biomechanics3D: 0.8),
            usedRetainedFrames: true,
            poseFailureCount: 5,
            clubFailureCount: 3,
            phaseFailureCount: 2,
            averagePoseConfidence: 0.92,
            averageClubConfidence: 0.78,
            averagePhaseConfidence: 0.88
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(PipelineMetrics.self, from: data)

        #expect(decoded.poseFailureCount == 5)
        #expect(decoded.clubFailureCount == 3)
        #expect(decoded.phaseFailureCount == 2)
        #expect(decoded.usedRetainedFrames == true)
        #expect(decoded.frameCount == 200)
        #expect(decoded.pass2Stages.clubTrail == 0.1)
        #expect(decoded.pass2Stages.biomechanics3D == 0.8)
        #expect(decoded.averagePoseConfidence == 0.92)
        #expect(decoded.averageClubConfidence == 0.78)
        #expect(decoded.averagePhaseConfidence == 0.88)
    }
}
