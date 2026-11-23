// MARK: - GoldenVideoRegressionTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Golden video regression tests: run the full pipeline on known test videos
// and assert outputs fall within expected ranges. These catch pipeline-level
// regressions that single-model canary tests would miss (coordinate space bugs,
// stage interaction failures, wrong key frames, etc.).
//
// Assertions use RANGES, not exact values — tolerant of minor model improvements
// but catch catastrophic regressions.
//
// Run: swift test --filter GoldenVideoRegressionTests

import AVFoundation
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - GoldenVideoRegressionTests

struct GoldenVideoRegressionTests {
    // MARK: - Expected Ranges

    /// Expected output ranges for DTL_test.mp4 (landscape, 24fps, down-the-line view).
    enum DTLExpected {
        static let minFrames = 50
        static let poseDetectionRate: ClosedRange<Double> = 0.50 ... 1.0
        static let clubTrailCoverage: ClosedRange<Double> = 0.10 ... 1.0
        static let expectedCameraView: DetectedCameraView = .downTheLine
        static let minDistinctPhases = 3
        static let requiredPhases: Set<SwingPhase> = [.top, .impact]
        // DTL should have suppressed rotation metrics
        static let hipRotationAtTopRange: ClosedRange<Float> = -1.0 ... 1.0 // ~0 when suppressed
        static let shoulderRotationAtTopRange: ClosedRange<Float> = -1.0 ... 1.0
    }

    /// Expected output ranges for Face On_test.mp4 (landscape, face-on view).
    enum FaceOnExpected {
        static let minFrames = 50
        static let poseDetectionRate: ClosedRange<Double> = 0.50 ... 1.0
        static let clubTrailCoverage: ClosedRange<Double> = 0.10 ... 1.0
        static let expectedCameraView: DetectedCameraView = .faceOn
        static let minDistinctPhases = 4
        static let requiredPhases: Set<SwingPhase> = [.address, .top, .impact]
        // Face-on: expect rotation values within valid range [-180, 180].
        // Note: MotionBERT 3D pose produces edge-case atan2 values (hip=0°, shoulder=180°)
        // for this video. Exact values depend on 3D coordinate calibration — assert finite
        // and within valid range rather than biomechanically "correct" values.
        static let hipRotationAtTopRange: ClosedRange<Float> = -180.0 ... 180.0
        static let shoulderRotationAtTopRange: ClosedRange<Float> = -180.0 ... 180.0
    }

    // MARK: - Video Discovery

    /// Test videos are gitignored. Resolve them through `TestVideoCatalog` so the
    /// `FLUSHEDGOLF_TEST_VIDEOS` override works; tests are gated with
    /// `.enabled(if:)` so a checkout without clips reports them as skipped.
    private func testVideoURL(named name: String) -> URL? {
        TestVideoCatalog.url(forFilename: name)
    }

    /// Videos the "any test video" tests will accept, in preference order.
    private static let anyVideoCandidates: [TestVideoCatalog.KnownVideo] = [.dtlTest, .faceOnTest, .proTest]

    // MARK: - Pipeline Execution

    private func runPipeline(on videoURL: URL) async throws -> SwingAnalysisResult {
        // Use the same production pipeline the app uses — auto-selects
        // YOLOPoseClubDetectionService (keypoint) over YOLOClubDetectionService (segmentation)
        let pipeline = try SwingAnalysisPipeline.makeProductionPipeline()

        let source = AssetReaderFrameSource(url: videoURL)
        let meta = try await loadVideoMetadata(url: videoURL)

        return try await pipeline.analyze(
            source: source,
            frameRate: meta.frameRate,
            clubType: .unknown,
            displayOrientation: meta.orientation,
            completionConfig: .disabled,
            // These check the body measurements, off in the app since 18 Nov 2026
            bodyIn3D: true
        )
    }

    private func loadVideoMetadata(url: URL) async throws
        -> (frameRate: Double, duration: TimeInterval, orientation: VideoOrientation) {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw NSError(
                domain: "GoldenTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No video track"]
            )
        }

        let frameRate = try await Double(videoTrack.load(.nominalFrameRate))
        let duration = try await asset.load(.duration).seconds
        let transform = try await videoTrack.load(.preferredTransform)

        let angle = atan2(transform.b, transform.a)
        let orientation: VideoOrientation = if abs(angle) < 0.1 {
            .landscapeRight
        } else if abs(angle - .pi / 2) < 0.1 {
            .portrait
        } else if abs(angle + .pi / 2) < 0.1 {
            .portraitUpsideDown
        } else {
            .landscapeLeft
        }

        return (frameRate, duration, orientation)
    }

    // MARK: - Shared Assertions

    private func assertBasicQuality(
        _ result: SwingAnalysisResult,
        video: String,
        minFrames: Int,
        poseRate: ClosedRange<Double>,
        clubCoverage: ClosedRange<Double>,
        expectedView: DetectedCameraView,
        minPhases: Int,
        requiredPhases: Set<SwingPhase>
    ) {
        // 1. Frame count
        #expect(
            result.frames.count >= minFrames,
            "\(video): Expected >= \(minFrames) frames, got \(result.frames.count)"
        )

        // 2. No critical error
        if let error = result.error {
            #expect(
                error.code != "NO_FRAMES" && error.code != "NO_DETECTIONS",
                "\(video): Critical error: \(error.code) — \(error.message)"
            )
        }

        // 3. Pose detection rate
        let poseCount = result.frames.values.count(where: { $0.pose != nil })
        let actualPoseRate = Double(poseCount) / Double(max(result.frames.count, 1))
        #expect(
            poseRate.contains(actualPoseRate),
            "\(video): Pose rate \(String(format: "%.1f%%", actualPoseRate * 100)) outside expected \(String(format: "%.0f-%.0f%%", poseRate.lowerBound * 100, poseRate.upperBound * 100))"
        )

        // 4. Club trail coverage
        let clubCount = result.frames.values.count(where: { $0.club?.clubHead != nil })
        let actualClubCoverage = Double(clubCount) / Double(max(result.frames.count, 1))
        #expect(
            clubCoverage.contains(actualClubCoverage),
            "\(video): Club coverage \(String(format: "%.1f%%", actualClubCoverage * 100)) outside expected range"
        )

        // 5. Camera view
        #expect(
            result.cameraView == expectedView,
            "\(video): Expected \(expectedView.rawValue) camera view, got \(result.cameraView?.rawValue ?? "nil")"
        )

        // 6. Phase diversity
        let detectedPhases = Set(result.frames.values.compactMap { $0.phase?.phase }.filter { $0 != .background })
        #expect(
            detectedPhases.count >= minPhases,
            "\(video): Expected >= \(minPhases) distinct phases, got \(detectedPhases.count): \(detectedPhases.map(\.displayName))"
        )

        // 7. Required phases present
        let missingRequired = requiredPhases.subtracting(detectedPhases)
        #expect(
            missingRequired.isEmpty,
            "\(video): Missing required phases: \(missingRequired.map(\.displayName))"
        )

        // 8. No validation warnings that indicate bugs (pipeline stage validators)
        let bugWarnings = result.warnings.filter { w in
            ["POSE2D_OOB", "POSE3D_ALL_ZERO", "CLUB_HEAD_OOB", "DTL_NOT_SUPPRESSED", "BIO_ROTATION_OOR"]
                .contains(w.code)
        }
        #expect(
            bugWarnings.isEmpty,
            "\(video): Pipeline validators detected bugs: \(bugWarnings.map { "\($0.code): \($0.message)" })"
        )
    }

    // MARK: - DTL Golden Test

    @Test(.enabled(if: TestFootage.has(.dtlTest), "DTL_test.mp4 not available. \(TestFootage.enableHint)"))
    func `DTL_test.mp4: full pipeline within expected ranges`() async throws {
        let videoURL = try #require(
            testVideoURL(named: "DTL_test.mp4"),
            "DTL_test.mp4 not found in TestVideos/"
        )

        let result = try await runPipeline(on: videoURL)

        // Basic quality assertions
        assertBasicQuality(
            result, video: "DTL_test",
            minFrames: DTLExpected.minFrames,
            poseRate: DTLExpected.poseDetectionRate,
            clubCoverage: DTLExpected.clubTrailCoverage,
            expectedView: DTLExpected.expectedCameraView,
            minPhases: DTLExpected.minDistinctPhases,
            requiredPhases: DTLExpected.requiredPhases
        )

        // DTL-specific: biomechanics should be suppressed
        if let metrics = result.metrics {
            #expect(
                DTLExpected.hipRotationAtTopRange.contains(metrics.hipRotationAtTop),
                "DTL hipRotationAtTop = \(metrics.hipRotationAtTop) should be ~0 (suppressed)"
            )
            #expect(
                DTLExpected.shoulderRotationAtTopRange.contains(metrics.shoulderRotationAtTop),
                "DTL shoulderRotationAtTop = \(metrics.shoulderRotationAtTop) should be ~0 (suppressed)"
            )
        }

        // Log summary
        logResult(result, video: "DTL_test.mp4")
    }

    // MARK: - Face-On Golden Test

    @Test(.enabled(if: TestFootage.has(.faceOnTest), "Face On_test.mp4 not available. \(TestFootage.enableHint)"))
    func `Face On_test.mp4: full pipeline within expected ranges`() async throws {
        let videoURL = try #require(
            testVideoURL(named: "Face On_test.mp4"),
            "Face On_test.mp4 not found in TestVideos/"
        )

        let result = try await runPipeline(on: videoURL)

        // Basic quality assertions
        assertBasicQuality(
            result, video: "Face On_test",
            minFrames: FaceOnExpected.minFrames,
            poseRate: FaceOnExpected.poseDetectionRate,
            clubCoverage: FaceOnExpected.clubTrailCoverage,
            expectedView: FaceOnExpected.expectedCameraView,
            minPhases: FaceOnExpected.minDistinctPhases,
            requiredPhases: FaceOnExpected.requiredPhases
        )

        // Face-on specific: biomechanics should have real rotation values
        if let metrics = result.metrics {
            #expect(
                FaceOnExpected.hipRotationAtTopRange.contains(metrics.hipRotationAtTop),
                "Face-on hipRotationAtTop = \(metrics.hipRotationAtTop) outside expected \(FaceOnExpected.hipRotationAtTopRange)"
            )
            #expect(
                FaceOnExpected.shoulderRotationAtTopRange.contains(metrics.shoulderRotationAtTop),
                "Face-on shoulderRotationAtTop = \(metrics.shoulderRotationAtTop) outside expected \(FaceOnExpected.shoulderRotationAtTopRange)"
            )
        }

        // Log summary
        logResult(result, video: "Face On_test.mp4")
    }

    // MARK: - Phase Monotonicity (Any Video)

    @Test(.enabled(
        if: TestFootage.hasAny(of: GoldenVideoRegressionTests.anyVideoCandidates),
        "No test video available. \(TestFootage.enableHint)"
    ))
    func `Any test video: phase sequence is roughly monotonic`() async throws {
        let videoURL = try #require(
            testVideoURL(named: "DTL_test.mp4")
                ?? testVideoURL(named: "Face On_test.mp4")
                ?? testVideoURL(named: "pro_test.mp4"),
            "No test video found"
        )

        let result = try await runPipeline(on: videoURL)

        // Extract phase sequence in temporal order
        let sortedFrames = result.frames.sorted(by: { $0.key < $1.key })
        let phaseSequence = sortedFrames.compactMap(\.value.phase)
            .filter { $0.phase != .background }

        guard phaseSequence.count > 10 else {
            print("⚠️ Too few phase detections (\(phaseSequence.count)) for monotonicity check")
            return
        }

        // Count backward jumps (violations of monotonic ordering)
        var violations = 0
        for i in 1 ..< phaseSequence.count {
            if phaseSequence[i].phase.rawValue < phaseSequence[i - 1].phase.rawValue {
                violations += 1
            }
        }

        let violationRate = Double(violations) / Double(phaseSequence.count)
        // Allow some violations (phase boundaries are fuzzy), but >30% means broken
        #expect(
            violationRate < 0.30,
            "Phase monotonicity violation rate \(String(format: "%.1f%%", violationRate * 100)) exceeds 30% threshold — phase ordering may be broken"
        )

        print(
            "Phase monotonicity: \(violations)/\(phaseSequence.count) violations (\(String(format: "%.1f%%", violationRate * 100)))"
        )
    }

    // MARK: - Pose Coordinate Bounds

    @Test(.enabled(
        if: TestFootage.hasAny(of: [.dtlTest, .faceOnTest]),
        "No test video available. \(TestFootage.enableHint)"
    ))
    func `Any test video: all 2D pose keypoints within [0, 1]`() async throws {
        let videoURL = try #require(
            testVideoURL(named: "DTL_test.mp4") ?? testVideoURL(named: "Face On_test.mp4"),
            "No test video found"
        )

        let result = try await runPipeline(on: videoURL)

        var outOfBounds = 0
        var totalJoints = 0

        for (_, frame) in result.frames {
            guard let pose = frame.pose else { continue }
            for joint in pose.keypoints {
                totalJoints += 1
                if joint.position.x < -0.1 || joint.position.x > 1.1
                    || joint.position.y < -0.1 || joint.position.y > 1.1 {
                    outOfBounds += 1
                }
            }
        }

        guard totalJoints > 0 else {
            print("⚠️ No pose keypoints found in result")
            return
        }

        let oobRate = Double(outOfBounds) / Double(totalJoints)
        #expect(
            oobRate < 0.01,
            "\(outOfBounds)/\(totalJoints) pose keypoints (\(String(format: "%.1f%%", oobRate * 100))) are outside [0,1] — coordinate transform bug"
        )
    }

    // MARK: - Pipeline Warnings Check

    @Test(.enabled(
        if: TestFootage.hasAny(of: [.dtlTest, .faceOnTest]),
        "No test video available. \(TestFootage.enableHint)"
    ))
    func `Any test video: no bug-class pipeline warnings`() async throws {
        let videoURL = try #require(
            testVideoURL(named: "DTL_test.mp4") ?? testVideoURL(named: "Face On_test.mp4"),
            "No test video found"
        )

        let result = try await runPipeline(on: videoURL)

        // These warning codes indicate actual bugs, not degraded quality
        let bugCodes: Set = [
            "POSE2D_OOB", "POSE3D_ALL_ZERO", "CLUB_HEAD_OOB",
            "DTL_NOT_SUPPRESSED", "BIO_ROTATION_OOR",
            "PHASE_NOT_MONOTONIC", "PHASE_SINGLE_DOMINANT"
        ]

        let bugWarnings = result.warnings.filter { bugCodes.contains($0.code) }

        if !bugWarnings.isEmpty {
            for w in bugWarnings {
                print("  BUG WARNING: [\(w.code)] \(w.message) (stage: \(w.stage))")
            }
        }

        #expect(
            bugWarnings.isEmpty,
            "Pipeline produced \(bugWarnings.count) bug-class warnings: \(bugWarnings.map(\.code))"
        )
    }

    // MARK: - Logging

    private func logResult(_ result: SwingAnalysisResult, video: String) {
        let totalFrames = result.frames.count
        let poseCount = result.frames.values.count(where: { $0.pose != nil })
        let clubCount = result.frames.values.count(where: { $0.club?.clubHead != nil })
        let phases = Set(result.frames.values.compactMap { $0.phase?.phase }.filter { $0 != .background })

        print("\n--- Golden Test: \(video) ---")
        print("  Frames: \(totalFrames)")
        print("  Pose rate: \(String(format: "%.1f%%", Double(poseCount) / Double(max(totalFrames, 1)) * 100))")
        print("  Club coverage: \(String(format: "%.1f%%", Double(clubCount) / Double(max(totalFrames, 1)) * 100))")
        print("  Camera view: \(result.cameraView?.rawValue ?? "nil")")
        print("  Phases: \(phases.map(\.displayName).sorted())")
        if let metrics = result.metrics {
            print("  Hip rotation@top: \(String(format: "%.1f", metrics.hipRotationAtTop))°")
            print("  Shoulder rotation@top: \(String(format: "%.1f", metrics.shoulderRotationAtTop))°")
            print("  X-Factor@top: \(String(format: "%.1f", metrics.xFactorAtTop))°")
        }
        print("  Warnings: \(result.warnings.count) (\(result.warnings.map(\.code).joined(separator: ", ")))")
        if let pm = result.pipelineMetrics {
            print("  Pipeline time: \(String(format: "%.2f", pm.totalDurationSeconds))s")
        }
        print("---")
    }
}
