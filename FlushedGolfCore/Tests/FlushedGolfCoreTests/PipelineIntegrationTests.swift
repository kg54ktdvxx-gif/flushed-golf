// MARK: - PipelineIntegrationTests.swift

// FlushedGolf Pipeline Integration Tests
// Tests the full SwingAnalysisPipeline end-to-end on real test videos.
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import AVFoundation
import CoreMedia
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - PipelineIntegrationTests

/// End-to-end integration tests for the swing analysis pipeline.
///
/// These tests run the real pipeline (all services, real ML models) on actual
/// test videos and verify outputs match expected patterns. Complement the
/// failure injection tests (Part A) by testing the happy path with real data.
///
/// Run: swift test --filter PipelineIntegrationTests
struct PipelineIntegrationTests {
    // MARK: - Configuration

    /// Minimum acceptable pose detection rate (fraction, 0-1).
    /// Set conservatively — real videos on device should exceed this.
    private static let minPoseDetectionRate: Double = 0.50

    /// Minimum number of distinct swing phases we expect to see in a full swing.
    private static let minDistinctPhases = 3

    // MARK: - Helper: Video Discovery

    /// Test videos are gitignored. Resolve them through `TestVideoCatalog` so the
    /// `FLUSHEDGOLF_TEST_VIDEOS` override works; tests are gated with
    /// `.enabled(if:)` so a checkout without clips reports them as skipped.
    private func testVideoURL(named name: String) -> URL? {
        TestVideoCatalog.url(forFilename: name)
    }

    /// Known videos accepted by `anyVideoURL()`, in the same preference order.
    private static let anyVideoCandidates: [TestVideoCatalog.KnownVideo] = [
        .dtlTest, .faceOnTest, .proTest, .samTest, .test
    ]

    /// Returns the first available DTL test video URL, or nil.
    private func dtlVideoURL() -> URL? {
        // DTL_test.mp4 is the primary DTL video
        testVideoURL(named: "DTL_test.mp4")
    }

    /// Returns the first available face-on test video URL, or nil.
    private func faceOnVideoURL() -> URL? {
        testVideoURL(named: "Face On_test.mp4")
    }

    /// Returns any available test video URL, preferring shorter ones.
    private func anyVideoURL() -> URL? {
        let candidates = [
            "DTL_test.mp4",
            "Face On_test.mp4",
            "pro_test.mp4",
            "sam3_test.mp4",
            "test.mp4"
        ]
        for name in candidates {
            if let url = testVideoURL(named: name) {
                return url
            }
        }
        return nil
    }

    // MARK: - Helper: Pipeline Construction

    /// Creates a pipeline with real production services, matching TestPipelineFactory
    /// but also including the temporal phase service and validation service.
    private func createPipeline() throws -> SwingAnalysisPipeline {
        try SwingAnalysisPipeline(
            poseService: VisionPose2DService(minConfidence: 0.3),
            clubService: YOLOClubDetectionService(),
            ballFlightService: DefaultBallFlightService(),
            phaseService: YOLOSwingPhaseService(),
            pose3DService: TemporalPose3DService(),
            biomechanicsService: StandardBiomechanicsService(),
        )
    }

    /// Loads video metadata (frame rate, duration, orientation) for a given URL.
    private func loadVideoMetadata(url: URL) async throws
        -> (frameRate: Double, duration: TimeInterval, orientation: VideoOrientation) {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw NSError(
                domain: "PipelineIntegrationTests",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "No video track in \(url.lastPathComponent)"]
            )
        }

        let frameRate = try await Double(videoTrack.load(.nominalFrameRate))
        let duration = try await asset.load(.duration).seconds
        let transform = try await videoTrack.load(.preferredTransform)

        // Determine orientation from transform
        let orientation: VideoOrientation
        let angle = atan2(transform.b, transform.a)
        if abs(angle) < 0.1 {
            orientation = .landscapeRight
        } else if abs(angle - .pi / 2) < 0.1 {
            orientation = .portrait
        } else if abs(angle + .pi / 2) < 0.1 {
            orientation = .portraitUpsideDown
        } else {
            orientation = .landscapeLeft
        }

        return (frameRate, duration, orientation)
    }

    /// Runs the full pipeline on a video URL and returns the result.
    /// Uses `.disabled` completion config so the full video is processed (no early exit).
    private func runPipeline(on videoURL: URL) async throws -> SwingAnalysisResult {
        let pipeline = try createPipeline()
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

    // MARK: - Helper: Phase Counting

    /// Returns the set of distinct non-background phases detected in a result.
    private func distinctPhases(in result: SwingAnalysisResult) -> Set<SwingPhase> {
        var phases = Set<SwingPhase>()
        for (_, frameData) in result.frames {
            if let phase = frameData.phase?.phase, phase != .background {
                phases.insert(phase)
            }
        }
        return phases
    }

    // MARK: - Test 1: DTL Full Pipeline

    @Test(.enabled(if: TestFootage.has(.dtlTest), "DTL_test.mp4 not available. \(TestFootage.enableHint)"))
    func `DTL full pipeline produces valid result`() async throws {
        let videoURL = try #require(dtlVideoURL(), "DTL_test.mp4 not found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        // 1. Result should have frames
        #expect(!result.frames.isEmpty, "Pipeline should produce at least one frame of data")

        // 2. No critical error
        if let error = result.error {
            #expect(
                error.code != "NO_FRAMES" && error.code != "NO_DETECTIONS",
                "Pipeline should not produce a critical error on a valid DTL video, got: \(error.code) — \(error.message)"
            )
        }

        // 3. Pose detection rate >= threshold
        let poseCount = result.frames.values.count(where: { $0.pose != nil })
        let totalFrames = result.frames.count
        let poseRate = totalFrames > 0 ? Double(poseCount) / Double(totalFrames) : 0
        #expect(
            poseRate >= Self.minPoseDetectionRate,
            "Pose detection rate \(String(format: "%.1f%%", poseRate * 100)) is below \(String(format: "%.0f%%", Self.minPoseDetectionRate * 100)) threshold"
        )

        // 4. At least N distinct swing phases detected
        let phases = distinctPhases(in: result)
        #expect(
            phases.count >= Self.minDistinctPhases,
            "Expected at least \(Self.minDistinctPhases) distinct swing phases, got \(phases.count): \(phases.map(\.displayName).sorted())"
        )

        // 5. Camera view detected as DTL
        #expect(
            result.cameraView != nil,
            "Camera view should be detected for a valid swing video"
        )
        if let view = result.cameraView {
            #expect(
                view == .downTheLine,
                "DTL_test.mp4 should be detected as down-the-line, got \(view.rawValue)"
            )
        }

        // 6. Pipeline metrics populated
        #expect(result.pipelineMetrics != nil, "Pipeline metrics should be populated")

        // Log summary
        print("DTL Pipeline Result:")
        print("  Frames: \(totalFrames)")
        print("  Pose rate: \(String(format: "%.1f%%", poseRate * 100))")
        print("  Phases: \(phases.map(\.displayName).sorted())")
        print("  Camera view: \(result.cameraView?.rawValue ?? "nil")")
        if let metrics = result.pipelineMetrics {
            print("  Total time: \(String(format: "%.2f", metrics.totalDurationSeconds))s")
        }
    }

    // MARK: - Test 2: Face-On Full Pipeline

    @Test(.enabled(if: TestFootage.has(.faceOnTest), "Face On_test.mp4 not available. \(TestFootage.enableHint)"))
    func `Face-on full pipeline produces valid result`() async throws {
        let videoURL = try #require(faceOnVideoURL(), "Face On_test.mp4 not found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        // 1. Result should have frames
        #expect(!result.frames.isEmpty, "Pipeline should produce at least one frame of data")

        // 2. No critical error
        if let error = result.error {
            #expect(
                error.code != "NO_FRAMES" && error.code != "NO_DETECTIONS",
                "Pipeline should not produce a critical error on a valid face-on video, got: \(error.code) — \(error.message)"
            )
        }

        // 3. Pose detection rate >= threshold
        let poseCount = result.frames.values.count(where: { $0.pose != nil })
        let totalFrames = result.frames.count
        let poseRate = totalFrames > 0 ? Double(poseCount) / Double(totalFrames) : 0
        #expect(
            poseRate >= Self.minPoseDetectionRate,
            "Pose detection rate \(String(format: "%.1f%%", poseRate * 100)) is below \(String(format: "%.0f%%", Self.minPoseDetectionRate * 100)) threshold"
        )

        // 4. At least N distinct swing phases detected
        let phases = distinctPhases(in: result)
        #expect(
            phases.count >= Self.minDistinctPhases,
            "Expected at least \(Self.minDistinctPhases) distinct swing phases, got \(phases.count): \(phases.map(\.displayName).sorted())"
        )

        // 5. Camera view detected — intentionally loose assertion.
        // The camera view model hasn't been validated for face-on detection on-device yet.
        // We only assert non-nil here; once validated, tighten to assert .faceOn specifically.
        #expect(
            result.cameraView != nil,
            "Camera view should be detected for a valid swing video"
        )
        if let view = result.cameraView {
            // Log actual detection for manual review
            print("Face On_test.mp4 detected as: \(view.rawValue) (expected: faceOn)")
        }

        // 6. Pipeline metrics populated
        #expect(result.pipelineMetrics != nil, "Pipeline metrics should be populated")

        // Log summary
        print("Face-On Pipeline Result:")
        print("  Frames: \(totalFrames)")
        print("  Pose rate: \(String(format: "%.1f%%", poseRate * 100))")
        print("  Phases: \(phases.map(\.displayName).sorted())")
        print("  Camera view: \(result.cameraView?.rawValue ?? "nil")")
        if let metrics = result.pipelineMetrics {
            print("  Total time: \(String(format: "%.2f", metrics.totalDurationSeconds))s")
        }
    }

    // MARK: - Test 3: Frame Skip Validation at High FPS

    @Test(.enabled(
        if: TestFootage.hasAny(of: PipelineIntegrationTests.anyVideoCandidates),
        "No test video available. \(TestFootage.enableHint)"
    ))
    func `Frame skip logic processes correct number of frames for high-FPS video`() async throws {
        // Use any available video — we inspect the frame skip ratio
        let videoURL = try #require(anyVideoURL(), "No test videos found in TestVideos/")

        let meta = try await loadVideoMetadata(url: videoURL)

        // Calculate expected frame skip behavior
        let skipConfig = AdaptiveDetectionConfig(frameRate: meta.frameRate)
        let skipInterval = skipConfig.frameSkipInterval
        let totalSourceFrames = Int(meta.duration * meta.frameRate)

        // Expected processed frames: totalSourceFrames / (skipInterval + 1)
        // (approximately, due to first-frame always-process and swing completion early exit)
        let expectedProcessedMin: Int
        let expectedProcessedMax: Int

        if skipInterval == 0 {
            // No skipping — process every frame
            expectedProcessedMin = max(1, totalSourceFrames / 2) // Early exit may truncate
            expectedProcessedMax = totalSourceFrames + 10 // Small margin
        } else {
            let nominalProcessed = totalSourceFrames / (skipInterval + 1)
            expectedProcessedMin = max(1, nominalProcessed / 2) // Early exit may reduce by up to half
            // Slow-motion clips are also analysed on every frame around each swing: up to two
            // windows of 4 s (`SwingLocator`)
            let denseAllowance = skipConfig.analysesSwingsOnEveryFrame ? Int(8.0 * meta.frameRate) : 0
            expectedProcessedMax = nominalProcessed + denseAllowance + 20 // Some margin for off-by-one
        }

        // Run pipeline
        let result = try await runPipeline(on: videoURL)
        let processedFrames = result.frames.count

        print("Frame Skip Validation:")
        print("  Video: \(videoURL.lastPathComponent)")
        print("  Frame rate: \(String(format: "%.1f", meta.frameRate)) fps")
        print("  Duration: \(String(format: "%.2f", meta.duration))s")
        print("  Total source frames: \(totalSourceFrames)")
        print("  Skip interval: \(skipInterval) (process every \(skipInterval + 1) frames)")
        print("  Expected processed: \(expectedProcessedMin)-\(expectedProcessedMax)")
        print("  Actual processed: \(processedFrames)")

        // Verify the pipeline is actually skipping frames for high-FPS video
        if meta.frameRate >= 120 {
            // For 240fps or 120fps video, processed frames should be WAY less than source frames
            let skipRatio = Double(totalSourceFrames) / Double(max(1, processedFrames))
            #expect(
                skipRatio >= 2.0,
                "High-FPS video (\(String(format: "%.0f", meta.frameRate))fps) should skip frames. Processed \(processedFrames) / \(totalSourceFrames) source frames (ratio: \(String(format: "%.1f", skipRatio))x)"
            )

            // Effective detection rate should be ~30 fps
            let effectiveRate = meta.frameRate / Double(skipInterval + 1)
            #expect(
                effectiveRate >= 20 && effectiveRate <= 60,
                "Effective detection rate should be ~30fps, got \(String(format: "%.1f", effectiveRate))fps"
            )

            print("  Skip ratio: \(String(format: "%.1f", skipRatio))x")
            print("  Effective detection rate: \(String(format: "%.1f", effectiveRate)) fps")
        }

        // General bound check
        #expect(
            processedFrames >= expectedProcessedMin,
            "Processed \(processedFrames) frames, expected at least \(expectedProcessedMin)"
        )
        #expect(
            processedFrames <= expectedProcessedMax,
            "Processed \(processedFrames) frames, expected at most \(expectedProcessedMax)"
        )
    }

    // MARK: - Test 4: Pipeline Metrics Completeness

    @Test(.enabled(
        if: TestFootage.hasAny(of: PipelineIntegrationTests.anyVideoCandidates),
        "No test video available. \(TestFootage.enableHint)"
    ))
    func `Pipeline metrics are fully populated with valid values`() async throws {
        let videoURL = try #require(anyVideoURL(), "No test videos found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        guard let metrics = result.pipelineMetrics else {
            Issue.record("PipelineMetrics should not be nil after successful pipeline execution")
            return
        }

        // 1. Total duration should be positive
        #expect(
            metrics.totalDurationSeconds > 0,
            "Total duration should be > 0, got \(metrics.totalDurationSeconds)"
        )

        // 2. Pass 1 duration should be positive
        #expect(
            metrics.pass1DurationSeconds > 0,
            "Pass 1 duration should be > 0, got \(metrics.pass1DurationSeconds)"
        )

        // 3. Pass 2 duration should be positive (or at least non-negative)
        #expect(
            metrics.pass2DurationSeconds >= 0,
            "Pass 2 duration should be >= 0, got \(metrics.pass2DurationSeconds)"
        )

        // 4. Frame count should be > 0
        #expect(
            metrics.frameCount > 0,
            "Frame count should be > 0, got \(metrics.frameCount)"
        )

        // 5. Frame inference durations array should be non-empty
        #expect(
            !metrics.frameInferenceDurations.isEmpty,
            "Frame inference durations array should not be empty"
        )

        // 6. Frame inference durations should match frame count
        #expect(
            metrics.frameInferenceDurations.count == metrics.frameCount,
            "Frame inference durations count (\(metrics.frameInferenceDurations.count)) should match frame count (\(metrics.frameCount))"
        )

        // 7. All frame inference durations should be non-negative
        let negativeInferences = metrics.frameInferenceDurations.filter { $0 < 0 }
        #expect(
            negativeInferences.isEmpty,
            "All frame inference durations should be >= 0, found \(negativeInferences.count) negative values"
        )

        // 8. All 8 Pass 2 stage durations should be non-negative
        let stages = metrics.pass2Stages
        #expect(stages.clubTrail >= 0, "Club trail duration should be >= 0, got \(stages.clubTrail)")
        #expect(stages.phaseRefinement >= 0, "Phase refinement duration should be >= 0, got \(stages.phaseRefinement)")
        #expect(stages.cameraView >= 0, "Camera view duration should be >= 0, got \(stages.cameraView)")
        #expect(stages.biomechanics3D >= 0, "Biomechanics 3D duration should be >= 0, got \(stages.biomechanics3D)")
        #expect(
            stages.impactRefinement >= 0,
            "Impact refinement duration should be >= 0, got \(stages.impactRefinement)"
        )
        #expect(stages.ballFlight >= 0, "Ball flight duration should be >= 0, got \(stages.ballFlight)")
        #expect(stages.shotOutcome >= 0, "Shot outcome duration should be >= 0, got \(stages.shotOutcome)")
        #expect(stages.validation >= 0, "Validation duration should be >= 0, got \(stages.validation)")

        // 9. Pass durations should sum to approximately the total duration
        let sumPasses = metrics.pass1DurationSeconds + metrics.pass2DurationSeconds
        // Allow some slack for pipeline setup/teardown overhead
        #expect(
            sumPasses <= metrics.totalDurationSeconds * 1.1,
            "Sum of pass durations (\(String(format: "%.2f", sumPasses))s) should not exceed total (\(String(format: "%.2f", metrics.totalDurationSeconds))s) by more than 10%"
        )

        // 10. Detection counts should be non-negative and bounded by frame count
        #expect(metrics.framesWithPose >= 0, "Frames with pose should be >= 0")
        #expect(metrics.framesWithClub >= 0, "Frames with club should be >= 0")
        #expect(metrics.framesWithPhase >= 0, "Frames with phase should be >= 0")
        #expect(metrics.framesWithPose <= metrics.frameCount, "Frames with pose should be <= frame count")
        #expect(metrics.framesWithClub <= metrics.frameCount, "Frames with club should be <= frame count")
        #expect(metrics.framesWithPhase <= metrics.frameCount, "Frames with phase should be <= frame count")

        // Log full metrics report
        print("Pipeline Metrics Report:")
        print("  Total: \(String(format: "%.2f", metrics.totalDurationSeconds))s")
        print("  Pass 1: \(String(format: "%.2f", metrics.pass1DurationSeconds))s (\(metrics.frameCount) frames)")
        print("  Pass 2: \(String(format: "%.2f", metrics.pass2DurationSeconds))s")
        print("  Frame inference p50: \(String(format: "%.1f", metrics.p50FrameInferenceMs))ms")
        print("  Frame inference p95: \(String(format: "%.1f", metrics.p95FrameInferenceMs))ms")
        print("  Frame inference max: \(String(format: "%.1f", metrics.maxFrameInferenceMs))ms")
        print("  Pass 1 FPS: \(String(format: "%.1f", metrics.pass1FPS))")
        print("  Pose rate: \(String(format: "%.1f", metrics.poseDetectionRate))%")
        print("  Club rate: \(String(format: "%.1f", metrics.clubDetectionRate))%")
        print("  Used retained frames: \(metrics.usedRetainedFrames)")
        print("  Pass 2 stages:")
        print("    Club trail:        \(String(format: "%.3f", stages.clubTrail))s")
        print("    Phase refinement:  \(String(format: "%.3f", stages.phaseRefinement))s")
        print("    Camera view:       \(String(format: "%.3f", stages.cameraView))s")
        print("    Biomechanics 3D:   \(String(format: "%.3f", stages.biomechanics3D))s")
        print("    Impact refinement: \(String(format: "%.3f", stages.impactRefinement))s")
        print("    Ball flight:       \(String(format: "%.3f", stages.ballFlight))s")
        print("    Shot outcome:      \(String(format: "%.3f", stages.shotOutcome))s")
        print("    Validation:        \(String(format: "%.3f", stages.validation))s")
    }

    // MARK: - Test 5: Club Trail Coverage (Physics Pipeline Validation)

    @Test(.enabled(if: TestFootage.has(.dtlTest), "DTL_test.mp4 not available. \(TestFootage.enableHint)"))
    func `Club trail has adequate coverage after physics pipeline`() async throws {
        let videoURL = try #require(dtlVideoURL(), "DTL_test.mp4 not found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        guard let metrics = result.pipelineMetrics else {
            Issue.record("Pipeline metrics should not be nil")
            return
        }

        let totalFrames = metrics.frameCount
        guard totalFrames > 0 else {
            Issue.record("Pipeline produced 0 frames")
            return
        }

        // 1. Raw YOLO club detection rate (Pass 1 output, before physics)
        let rawClubRate = metrics.clubDetectionRate / 100.0
        print("Club Trail Coverage Report (DTL_test.mp4):")
        print("  Total frames: \(totalFrames)")
        print("  Raw club detection rate: \(String(format: "%.1f%%", rawClubRate * 100))")

        // 2. Club trail coverage (frames with club positions in final result)
        //    This includes positions inpainted by ClubTrailPostProcessor
        let framesWithClubInResult = result.frames.values.count(where: { $0.club != nil })
        let trailCoverage = Double(framesWithClubInResult) / Double(totalFrames)
        print("  Frames with club in result: \(framesWithClubInResult)")
        print("  Trail coverage: \(String(format: "%.1f%%", trailCoverage * 100))")

        // 3. ClubTrackingDiagnostics detail
        if let diag = metrics.clubTrackingDiagnostics {
            print("  Club Tracking Diagnostics:")
            print("    YOLO detections: \(diag.yoloDetections)")
            print("    Vision tracker:  \(diag.visionTrackerDetections)")
            print("    Optical flow:    \(diag.opticalFlowDetections)")
            print("    Missed frames:   \(diag.missedFrames)")
            print("    YOLO rate:       \(String(format: "%.1f%%", diag.yoloRate))")
            print("    Total coverage:  \(String(format: "%.1f%%", diag.totalCoverage))")
            print("    Max YOLO gap:    \(diag.maxConsecutiveYoloMisses) frames")
            print("    Avg gap length:  \(String(format: "%.1f", diag.averageGapLength)) frames")

            // Per-phase breakdown
            for phase in SwingPhase.allCases where phase != .background {
                if let stats = diag.perPhaseYoloRate[phase.rawValue], stats.total > 0 {
                    print(
                        "    \(phase.displayName): YOLO \(String(format: "%.0f%%", stats.yoloRate)) (\(stats.yoloHits)/\(stats.total))"
                    )
                }
            }

            // VALIDATION: Total coverage should be reasonable
            // v3-blur deployed achieves ~84% on DTL_test. With physics gap filling, we expect higher.
            #expect(
                diag.totalCoverage >= 70.0,
                "Total club coverage \(String(format: "%.1f%%", diag.totalCoverage)) is below 70% minimum"
            )

            // VALIDATION: Max YOLO gap shouldn't be extreme.
            // On macOS (CPU inference, no ANE), YOLO rate is ~50% vs ~92% on iOS,
            // so gaps are larger. 100 frames ≈ 3.3s at 30fps.
            #expect(
                diag.maxConsecutiveYoloMisses <= 100,
                "Max consecutive YOLO misses (\(diag.maxConsecutiveYoloMisses)) exceeds 100 — possible model failure"
            )
        }

        // 4. Trail coverage in result should be >= raw detection rate
        //    (gap filling adds positions, never removes them)
        #expect(
            trailCoverage >= rawClubRate * 0.9,
            "Trail coverage (\(String(format: "%.1f%%", trailCoverage * 100))) should not be significantly less than raw detection rate (\(String(format: "%.1f%%", rawClubRate * 100)))"
        )

        // 5. Average club confidence should be reasonable
        if metrics.averageClubConfidence > 0 {
            print("  Average club confidence: \(String(format: "%.3f", metrics.averageClubConfidence))")
            #expect(
                metrics.averageClubConfidence >= 0.15,
                "Average club confidence \(metrics.averageClubConfidence) is below 0.15 — detections may be noise"
            )
        }

        // 6. No regression: club detection should find clubs in at least 50% of frames
        //    (well below the ~84% we expect from v3-blur, but catches catastrophic failure)
        #expect(
            rawClubRate >= 0.50,
            "Club detection rate \(String(format: "%.1f%%", rawClubRate * 100)) is below 50% — possible model regression"
        )
    }

    // MARK: - Test 6: Golden Metric Ranges

    @Test(.enabled(if: TestFootage.has(.dtlTest), "DTL_test.mp4 not available. \(TestFootage.enableHint)"))
    func `DTL golden metric ranges catch biomechanics regressions`() async throws {
        let videoURL = try #require(dtlVideoURL(), "DTL_test.mp4 not found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        guard let metrics = result.metrics else {
            Issue.record("SwingMetrics should not be nil for a valid DTL swing")
            return
        }

        // has3DMetrics should be true — 3D lifting should succeed
        #expect(metrics.has3DMetrics, "3D metrics should be available for DTL video")

        // DTL suppression: XZ-plane rotation metrics are zeroed because atan2(z,x) is
        // garbage for down-the-line camera angle. This is correct behavior.
        #expect(metrics.hasDTLSuppressedMetrics, "DTL video should have suppressed rotation metrics")
        #expect(metrics.hipRotationAtTop == 0, "Hip rotation should be suppressed (0) for DTL")
        #expect(metrics.xFactorAtTop == 0, "X-Factor should be suppressed (0) for DTL")
        #expect(metrics.kinematicSequenceScore == 0, "Kinematic sequence should be suppressed (0) for DTL")

        // Timing is preserved (frame-based, view-agnostic)
        guard metrics.downswingDuration > 0 else {
            Issue.record("Downswing duration should be > 0")
            return
        }
        let tempoRatio = Double(metrics.backswingDuration) / Double(metrics.downswingDuration)
        #expect(
            tempoRatio >= 1.5 && tempoRatio <= 5.0,
            "Tempo ratio (\(String(format: "%.2f", tempoRatio)):1) out of [1.5, 5.0] range"
        )

        // Total duration: a golf swing is typically 0.8-2.5 seconds
        #expect(
            metrics.totalDuration >= 0.5 && metrics.totalDuration <= 3.0,
            "Total duration (\(String(format: "%.2f", metrics.totalDuration))s) out of [0.5, 3.0] range"
        )

        // Sagittal spine tilt is preserved (Y-axis dominant, somewhat view-agnostic)
        #expect(
            metrics.spineTiltAtAddress != 0 || metrics.spineTiltAtImpact != 0,
            "Spine tilt should be non-zero for DTL swing (preserved despite suppression)"
        )

        print("Golden Metric Ranges (DTL_test.mp4):")
        print("  has3DMetrics: \(metrics.has3DMetrics)")
        print("  hasDTLSuppressedMetrics: \(metrics.hasDTLSuppressedMetrics)")
        print("  hipRotation@Top: \(String(format: "%.1f", metrics.hipRotationAtTop))° (suppressed)")
        print("  xFactor@Top: \(String(format: "%.1f", metrics.xFactorAtTop))° (suppressed)")
        print("  tempoRatio: \(String(format: "%.2f", tempoRatio)):1 (preserved)")
        print("  totalDuration: \(String(format: "%.2f", metrics.totalDuration))s (preserved)")
        print("  spineTilt@Address: \(String(format: "%.1f", metrics.spineTiltAtAddress))° (preserved)")
        print("  spineTilt@Impact: \(String(format: "%.1f", metrics.spineTiltAtImpact))° (preserved)")
    }

    // MARK: - Test 7: Strict Club Trail Coverage

    @Test(.enabled(if: TestFootage.has(.dtlTest), "DTL_test.mp4 not available. \(TestFootage.enableHint)"))
    func `Club trail YOLO detection rate meets minimum threshold`() async throws {
        let videoURL = try #require(dtlVideoURL(), "DTL_test.mp4 not found in TestVideos/")

        let result = try await runPipeline(on: videoURL)

        guard let metrics = result.pipelineMetrics else {
            Issue.record("Pipeline metrics should not be nil")
            return
        }

        let totalFrames = metrics.frameCount
        guard totalFrames > 0 else {
            Issue.record("Pipeline produced 0 frames")
            return
        }

        // Raw YOLO detection rate — v5-real achieves ~92.8% on-device, ~50% on macOS CPU
        let rawYoloRate = metrics.clubDetectionRate / 100.0
        #expect(
            rawYoloRate >= 0.40,
            "YOLO detection rate (\(String(format: "%.1f%%", rawYoloRate * 100))) below 40% minimum — model regression"
        )

        // Club trail coverage in final result (includes gap filling)
        let framesWithClub = result.frames.values.count(where: { $0.club != nil })
        let trailCoverage = Double(framesWithClub) / Double(totalFrames)
        #expect(
            trailCoverage >= 0.60,
            "Club trail coverage (\(String(format: "%.1f%%", trailCoverage * 100))) below 60% minimum"
        )

        // Gap fill should add coverage, not remove it
        #expect(
            trailCoverage >= rawYoloRate * 0.9,
            "Trail coverage should not be significantly less than raw YOLO rate"
        )

        print("Strict Club Trail Coverage (DTL_test.mp4):")
        print("  YOLO detection rate: \(String(format: "%.1f%%", rawYoloRate * 100))")
        print("  Trail coverage: \(String(format: "%.1f%%", trailCoverage * 100))")
        print("  Gap fill added: \(String(format: "%.1f%%", (trailCoverage - rawYoloRate) * 100))pp")
    }
}
