import AVFoundation
import CoreMedia
import CoreVideo
import FlushedGolfCore
import Foundation
import ImageIO

// MARK: - PipelineProcessingError

enum PipelineProcessingError: LocalizedError {
    case analysisFailure(String)

    var errorDescription: String? {
        switch self {
        case let .analysisFailure(message): message
        }
    }
}

// MARK: - VideoProcessingService

@MainActor
@Observable
public final class VideoProcessingService: VideoProcessingServiceProtocol {
    var isProcessing = false
    var progress: Double = 0.0

    private let pipeline: SwingAnalysisPipeline
    private let ingestionService: VideoIngestionService
    private let ballFlightService: BallFlightService
    private let poseService: Pose2DService
    private let clubService: ClubDetectionService
    private let pose3DService: Pose3DService
    private let biomechanicsService: BiomechanicsService
    private let impactCalculator: ImpactLocationCalculator

    init(
        poseService: Pose2DService,
        clubService: ClubDetectionService,
        ballFlightService: BallFlightService,
        pose3DService: Pose3DService,
        biomechanicsService: BiomechanicsService
    ) {
        self.poseService = poseService
        self.clubService = clubService
        self.ballFlightService = ballFlightService
        self.pose3DService = pose3DService
        self.biomechanicsService = biomechanicsService

        // Hand pose service for grip-based club tracking (iOS 17+)
        let handPoseService: HandPoseService? = HandPoseService.shared

        self.pipeline = SwingAnalysisPipeline(
            poseService: poseService,
            clubService: clubService,
            ballFlightService: ballFlightService,
            phaseService: nil,
            pose3DService: pose3DService,
            biomechanicsService: biomechanicsService,
            handPoseService: handPoseService
        )
        self.ingestionService = VideoIngestionService()
        self.impactCalculator = ImpactLocationCalculator()
    }

    func processSwing(_ swing: RecordedSwing) async throws {
        isProcessing = true
        progress = 0.0
        defer {
            isProcessing = false
            progress = 1.0
        }

        AppLog.processing.info("🎬 VideoProcessingService: Starting pipeline analysis...")
        swing.processingStage = "Checking the video…"
        swing.processingProgress = 0.0

        // 0a. Input Validation (Fail Fast)
        do {
            try VideoValidation.validateURL(swing.videoURL)
            let asset = AVURLAsset(url: swing.videoURL)
            try await VideoValidation.validateAsset(asset)
            AppLog.processing.info("✅ VideoProcessingService: Video validation passed.")
        } catch let error as ValidationError {
            AppLog.processing.error("❌ VideoProcessingService: Validation failed - \(error.localizedDescription)")
            throw error
        }

        swing.processingStage = "Analysing the swing…"

        // 0b. Sequential Model Pre-warming (Crash Prevention)
        // Models are compiled from .mlpackage at runtime which is memory-intensive.
        // Pass 1 models load sequentially with yields for memory reclamation.
        // Pass 2 model (3D pose) load in parallel with video ingestion.
        AppLog.processing.info("🎬 VideoProcessingService: Pre-warming ML models...")
        swing.processingStage = "Getting ready…"
        swing.processingProgress = 0.01

        // Phase A: Pass 1 models one after another (these are needed first). Each is warmed on its
        // own: one that fails is loaded when first used, and doesn't stop the next. Until 18 Nov 2026
        // they shared one `do`, and the ball model, which has not shipped since October, failed and
        // skipped the phase model's warm-up; the ball detector was never used for anything else.
        let warmUps: [(name: String, progress: Double, warm: () async throws -> Void)] = [
            ("pose", 0.03, poseService.prewarm),
            ("club", 0.05, clubService.prewarm),
        ]
        for warmUp in warmUps {
            do {
                try await warmUp.warm()
            } catch {
                AppLog.processing.warning(
                    "⚠️ VideoProcessingService: \(warmUp.name, privacy: .public) model pre-warm failed: \(error.localizedDescription). It loads when first used."
                )
            }
            swing.processingProgress = warmUp.progress
            await Task.yield()
        }

        // Phase B: Pass 2 model (3D pose) in parallel with video ingestion.
        // These aren't needed until Pass 2, so we overlap their loading with video setup.
        swing.processingStage = "Opening the video…"

        // Capture videoURL in a local variable to avoid Swift 6 concurrency issues
        let videoURL = swing.videoURL

        async let pass2Prewarm: Void = Self.prewarmPass2Models(pose3DService: pose3DService)
        async let ingestionResult = ingestionService.ingestVideo(at: videoURL)

        var asset = try await ingestionResult
        // Wait for Pass 2 prewarm to finish (fire-and-forget — don't fail the pipeline)
        await pass2Prewarm
        swing.processingProgress = 0.10
        AppLog.processing.info("✅ VideoProcessingService: All models pre-warmed.")
        AppLog.processing.info("🎬 Video Orientation (Ingested): \(String(describing: asset.metadata.orientation))")

        // 1b. Initialize Frame Source — plain AssetReader, no VTFrameProcessor wrappers.
        //
        // FIXME(phase5-revisit): InterpolatingFrameSource and DenoisingFrameSource are DISABLED:
        // - FRC creates a different frame index space that breaks trail rendering, flow gap
        //   filler, export compositor, and playback progressive reveal
        // - DenoisingFrameSource emits non-BGRA pixel formats
        // - Both add 10+s overhead for marginal quality improvement at native rates (24–240fps)
        // Re-enablement = multi-day effort: implement frame-index normalization at the source
        // so synthetic frames don't drift the index space. See the enableFrameInterpolation flag
        // in AdaptiveDetectionConfig.swift.
        // Frames as the decoder produces them: converting every one to BGRA cost four times the
        // decoding itself, and the analysis uses a fraction of them (see `PixelFormat.native`)
        let frameSource: any FrameSource = AssetReaderFrameSource(url: asset.videoURL, pixelFormat: .native)

        // 2. Execute Pipeline Analysis
        // Wrap swing in unchecked sendable struct to avoid strict concurrency error
        // Safety: We only access the swing on MainActor inside the Task
        struct UnsafeSwingWrapper: @unchecked Sendable {
            weak var swing: RecordedSwing?
        }
        let wrapper = UnsafeSwingWrapper(swing: swing)

        // Read person height from preferences for 3D pose scaling
        let personHeight = UserPreferences.shared.personHeightMeters
        // Which way the golfer plays is the setting, not a guess from the clip
        let handedness: GolferHandedness = UserPreferences.shared.handedness == .left ? .leftHanded : .rightHanded

        let result = try await pipeline.analyze(
            asset: asset, // Pass the ingested asset
            source: frameSource,
            clubType: ClubType.from(clubName: swing.club ?? ""),
            handedness: handedness,
            // The view picked on the camera ("dtl" or "face_on"); nil for imports, which detect it
            knownCameraView: swing.cameraAngle.flatMap(DetectedCameraView.init(rawValue:)),
            personHeight: personHeight,
            // The whole clip is read. Stopping once a swing looked finished went by the phase
            // models' labels, so a practice swing could end the reading before the real swing,
            // which the swing finder (the last full swing in the clip) is built to pick; and on the
            // 17 Nov range clips it saved nothing (815 frames read either way)
            completionConfig: .disabled,
            onProgress: { progress in
                // Update progress on MainActor (monotonically increasing only)
                Task { @MainActor in
                    // A swing deleted while it is analysed is not written to (22 Nov 2026)
                    guard let swing = wrapper.swing, swing.isStillInLibrary, progress > swing.processingProgress else { return }
                    swing.processingProgress = progress
                    // Update stage text based on pipeline progress ranges
                    // Only steps the analysis really takes. Until 18 Nov 2026 this named "3D pose
                    // analysis", "Ball flight analysis" and "Shot prediction", which no longer run
                    // or show anything
                    switch progress {
                    case ..<0.80: swing.processingStage = "Following the club and your body…"
                    case ..<0.90: swing.processingStage = "Finding the swing…"
                    case ..<0.96: swing.processingStage = "Measuring the swing…"
                    default: swing.processingStage = "Finishing…"
                    }
                }
            }
        )

        // The swing was deleted while it was analysed (the list and Settings delete at once):
        // its record is gone, and writing the result to it brings the app down
        guard swing.isStillInLibrary else {
            throw PipelineProcessingError.analysisFailure("The swing was deleted while it was being analysed.")
        }

        // Pipeline reports up to 1.0; only update stage, not progress backwards
        swing.processingStage = "Saving…"

        AppLog.processing.info("🎬 Video Orientation (verified): \(String(describing: asset.metadata.orientation))")

        // Check for pipeline soft errors before saving
        if let pipelineError = result.error {
            AppLog.processing.error("Pipeline soft error: [\(pipelineError.code)] \(pipelineError.message)")
            if result.frames.isEmpty {
                throw PipelineProcessingError.analysisFailure(pipelineError.message)
            }
        }

        // 3. Centralized Cache Storage (V2 Architecture)
        // Phase 3: Results are already in display space - no transformation needed
        swing.processingStage = "Saving…"

        do {
            // Offload JSON encoding to a background thread.
            // result is Sendable, so we can pass it safely.
            let encoded = try await Task.detached(priority: .userInitiated) {
                let encoder = JSONEncoder()

                // 1. Encode the full analysis result (primary V2 cache — used by AnalysisCacheManager)
                let cacheData = try encoder.encode(result)

                // 2. Build legacy sub-arrays in a SINGLE pass (backward compat for UI watchers)
                var poseArray: [FrameKeypoints] = []
                var clubArray: [ClubDetection] = []
                var phaseArray: [SwingPhaseDetection] = []
                var ballArray: [BallDetection] = []
                var pose3DArray: [FrameKeypoints3D] = []

                let sortedFrames = result.frames.values.sorted { $0.frameIndex < $1.frameIndex }
                for frame in sortedFrames {
                    if let p = frame.pose { poseArray.append(p) }
                    if let c = frame.club { clubArray.append(c) }
                    if let ph = frame.phase { phaseArray.append(ph) }
                    if let b = frame.ball { ballArray.append(b) }
                    if let p3d = frame.pose3D { pose3DArray.append(p3d) }
                }

                AppLog.processing
                    .info(
                        "⚽ [VideoProcessing] Saving ball data: \(ballArray.count) ball frames out of \(sortedFrames.count) total frames"
                    )

                // 3. Encode legacy arrays + optional metrics
                let poses = try encoder.encode(poseArray)
                let clubs = try encoder.encode(clubArray)
                let phases = try encoder.encode(phaseArray)
                let balls = try encoder.encode(ballArray)
                let poses3D = try encoder.encode(pose3DArray)
                let metrics = result.metrics != nil ? try encoder.encode(result.metrics) : nil
                let pipelineMetrics = result.pipelineMetrics != nil ? try encoder.encode(result.pipelineMetrics) : nil

                return (cacheData, poses, clubs, phases, balls, poses3D, metrics, pipelineMetrics)
            }.value

            // Back on @MainActor: Update the model, if it is still there after the encoding
            guard swing.isStillInLibrary else {
                throw PipelineProcessingError.analysisFailure("The swing was deleted while it was being analysed.")
            }
            swing.analysisCache = encoded.0
            // The library tile's path preview came from the old analysis
            swing.previewData = nil
            swing.poses = encoded.1
            swing.clubs = encoded.2
            swing.phases = encoded.3
            swing.balls = encoded.4
            swing.poses3D = encoded.5
            swing.metrics = encoded.6
            swing.pipelineMetricsData = encoded.7
            // An import has no view picked: keep the detected one, so the swing says which view it
            // is and the golfer can change it (Swings, touch and hold › View)
            if swing.cameraAngle == nil, result.cameraView == .downTheLine || result.cameraView == .faceOn {
                swing.cameraAngle = result.cameraView?.rawValue
            }

            AppLog.processing.info("✅ VideoProcessingService: Analysis complete and cache saved.")
        } catch {
            AppLog.processing.error("❌ VideoProcessingService: Failed to encode analysis cache: \(error)")
            throw error
        }
    }

    // MARK: - Pass 2 Pre-warming

    /// Pre-warm Pass 2 model (3D pose) concurrently.
    /// Runs as a nonisolated static so it can overlap with video ingestion via async let.
    /// Failures are logged but never propagate — analysis falls back to lazy loading.
    private nonisolated static func prewarmPass2Models(pose3DService: any Pose3DService) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                do {
                    try await pose3DService.prewarm()
                    AppLog.processing.info("✅ 3D pose model pre-warmed")
                } catch {
                    AppLog.processing.warning("⚠️ 3D pose pre-warm failed: \(error.localizedDescription)")
                }
            }
        }
    }
}

// MARK: - ProcessingError

enum ProcessingError: Error {
    case noVideoTrack
    case extractionFailed
}
