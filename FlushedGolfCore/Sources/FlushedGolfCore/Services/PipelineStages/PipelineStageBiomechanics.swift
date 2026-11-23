// MARK: - PipelineStageBiomechanics.swift

// FlushedGolfCore
// Pass 2 Stage 2+3: Camera view detection + 3D pose lifting + biomechanics.

import CoreMedia
import Foundation
import OSLog

// MARK: - PipelineStageBiomechanics

/// Encapsulates camera view detection, 3D pose lifting, skeleton normalization,
/// 3D club tracking, temporal smoothing, and biomechanics computation.
///
/// This is the most computationally expensive Pass 2 stage (~80% of Pass 2 time)
/// due to the MotionAGFormer 3D lifting model.
enum PipelineStageBiomechanics {
    /// Runs camera view detection + biomechanics 3D lifting.
    ///
    /// - Parameters:
    ///   - frameMap: Mutable frame map to update with 3D poses.
    ///   - context: Shared pipeline context.
    ///   - sorted2DPoses: Pre-sorted 2D pose sequence from Pass 1.
    ///   - finalPhases: Refined phase detections from Stage 1.
    ///   - pose3DService: 3D pose lifting service.
    ///   - biomechanicsService: Biomechanics computation service.
    ///   - timing: Timing collector for stage duration recording.
    /// - Returns: Result containing camera view, metrics, and 3D poses.
    static func run(
        frameMap: inout [Int: FrameData],
        context: PipelineStageContext,
        sorted2DPoses: [FrameKeypoints],
        finalPhases: [SwingPhaseDetection],
        pose3DService: any Pose3DService,
        biomechanicsService: any BiomechanicsService,
        timing: inout PipelineTimingCollector,
        bodyIn3D: Bool = true,
        skip3DLifting: Bool = false,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (result: BiomechanicsStageResult, error: SwingAnalysisError?) {
        var resultError: SwingAnalysisError?

        // --- Stage 2: Camera View Detection ---
        let cameraViewStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: Camera view detector uses display-space pose keypoints.
        // The golfer's pick when there is one (see the early detection in the pipeline)
        let cameraViewResult = context.knownCameraView.map {
            CameraViewDetectionResult(view: $0, confidence: 1, dtlScore: $0 == .downTheLine ? 1 : 0, faceOnScore: $0 == .faceOn ? 1 : 0)
        } ?? CameraViewDetector().detectView(from: sorted2DPoses)
        let detectedViewType = cameraViewResult.view.swingViewType
        FGLog.pipeline
            .info(
                "📷 Camera view detected: \(cameraViewResult.view.displayName) (confidence: \(String(format: "%.0f%%", cameraViewResult.confidence * 100)))"
            )

        // Find key frame indices from refined phases for 3D lifting priors
        let sortedFrames = context.sortedIndices.compactMap { frameMap[$0] }
        let addressIdx = sortedFrames.first(where: { $0.phase?.phase == .address })?.frameIndex
        let topIdx = sortedFrames.first(where: { $0.phase?.phase == .top })?.frameIndex
        let impactIdx = sortedFrames.first(where: { $0.phase?.phase == .impact })?.frameIndex
        timing.recordCameraView(startTime: cameraViewStart)
        FGLog.pipeline
            .info("Stage 2 [Camera View] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - cameraViewStart))s")

        // --- Stage 3: 3D Pose Lifting + Biomechanics ---
        let biomechanicsStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: 3D lifting converts display-space [0,1] poses → World3D space (meters, Y-up).
        var metrics: SwingMetrics?
        var poses3D: [FrameKeypoints3D] = []

        if !bodyIn3D {
            // Not asked for (`SwingAnalysisPipeline.analyze(bodyIn3D:)`): not a failure, so no error
            FGLog.pipeline.info("3D body not run: body measurements are off (bodyIn3D)")
        } else if skip3DLifting {
            FGLog.pipeline
                .warning("🌡️ Skipping 3D pose lifting (thermal degradation). Biomechanics metrics unavailable.")
            resultError = SwingAnalysisError(
                code: "THERMAL_SKIP_3D",
                message: "3D pose analysis skipped due to device thermal state. Biomechanics metrics unavailable."
            )
        } else if sorted2DPoses.count >= 20 {
            let bioState = FGLog.pipelineSignpost.beginInterval("Biomechanics3D")
            do {
                // MotionBERT was trained on landscape video. Portrait aspect ratio (< 1.0) produces
                // out-of-distribution normalization (safeScale=0.28 vs 0.5), causing all-zeros output.
                // Flip portrait to landscape equivalent. Same pattern as TCN fix.
                let safeAspect = context.videoAspectRatio > 0 ? context.videoAspectRatio : 16.0 / 9.0
                let liftingAspectRatio = safeAspect < 1.0
                    ? (1.0 / safeAspect)
                    : safeAspect

                let approxHeight = 1080
                let approxWidth = Int(Float(approxHeight) * liftingAspectRatio)

                // Ensure resampling always activates: fall back to 30fps if actualDetectionRate is 0
                let rawRate = Float(context.detectionConfig.actualDetectionRate)
                let effectiveFrameRate: Float? = rawRate > 0 ? rawRate : 30.0
                let liftingOptions = Pose3DLiftingOptions(
                    cameraIntrinsics: CameraIntrinsics.defaultiPhone(
                        width: approxWidth,
                        height: approxHeight
                    ),
                    personHeight: context.personHeight,
                    viewType: detectedViewType,
                    addressFrameIndex: addressIdx,
                    topFrameIndex: topIdx,
                    impactFrameIndex: impactIdx,
                    videoAspectRatio: liftingAspectRatio,
                    inputFrameRate: effectiveFrameRate
                )
                poses3D = try await pose3DService.liftTo3D(frames2D: sorted2DPoses, options: liftingOptions)
                onProgress?(0.84) // 3D lifting complete

                // Skeleton normalization
                let normalizer = SkeletonNormalizer(personHeight: context.personHeight ?? 1.75)
                poses3D = normalizer.normalize(frames: poses3D)
                onProgress?(0.85) // Reprojection + normalization complete

                // 3D Club Tracking
                if topIdx != nil, impactIdx != nil, addressIdx != nil {
                    let clubTracker = Club3DTrackingService(
                        clubLengthMeters: context.clubType.standardLengthMeters,
                        isRightHanded: context.isRightHanded
                    )

                    let trackerInputs = poses3D.compactMap { pose3D -> (
                        ClubDetection2D?,
                        FrameKeypoints3D,
                        [HandPoseData],
                        SwingPlane3D?,
                        TimeInterval
                    )? in
                        guard let frameData = frameMap[pose3D.frameIndex] else { return nil }

                        let detection2D: ClubDetection2D? = if let club = frameData.club, let head = club.clubHead {
                            ClubDetection2D(
                                headPosition: SIMD2<Float>(Float(head.center.x), Float(head.center.y)),
                                shaftAngle: club.shaftAngle.map { Float($0) },
                                confidence: head.confidence
                            )
                        } else {
                            nil
                        }

                        return (detection2D, pose3D, [], pose3D.swingPlane, pose3D.timestamp)
                    }

                    if !trackerInputs.isEmpty {
                        let clubResults = clubTracker.trackSequenceBidirectional(frames: trackerInputs)

                        for (i, result) in clubResults.enumerated() {
                            if let club3D = result?.club {
                                poses3D[i].club = club3D
                            }
                        }
                        FGLog.pipeline
                            .info("🏌️ 3D Club Tracking complete: \(clubResults.compactMap(\.self).count) frames tracked")
                    }
                }

                onProgress?(0.855) // 3D club tracking complete

                // Temporal smoothing
                let temporalFilter = Pose3DTemporalFilter.replay

                let constraintPhases: [GolfSwingPhaseConstraints.Phase]? = {
                    guard !finalPhases.isEmpty else { return nil }

                    var phaseLookup: [Int: SwingPhase] = [:]
                    for detection in finalPhases {
                        phaseLookup[detection.frameIndex] = detection.phase
                    }

                    return poses3D.compactMap { pose -> GolfSwingPhaseConstraints.Phase? in
                        guard let phase = phaseLookup[pose.frameIndex] else { return nil }
                        return phase.constraintPhase
                    }
                }()

                if poses3D.count >= 3 {
                    poses3D = temporalFilter.filterSequence(
                        frames3D: poses3D,
                        phases: constraintPhases,
                        mode: .bidirectional
                    )
                    FGLog.pipeline
                        .info(
                            "🎬 Applied temporal smoothing to \(poses3D.count) 3D poses (phase-aware: \(constraintPhases != nil))"
                        )
                }

                // Update frameMap with smoothed 3D poses
                for pose3D in poses3D {
                    if let original = frameMap[pose3D.frameIndex] {
                        var updated = original
                        updated.pose3D = pose3D
                        frameMap[pose3D.frameIndex] = updated
                    }
                }

                onProgress?(0.865) // Temporal smoothing complete

                // Compute biomechanics metrics
                let biomFrames = frameMap.values.sorted { $0.frameIndex < $1.frameIndex }
                var rawMetrics = biomechanicsService.computeMetrics(frames: biomFrames)

                // DTL suppression: XZ-plane rotation metrics are garbage for down-the-line
                // because atan2(z,x) assumes face-on coordinate system.
                if detectedViewType == .downTheLine {
                    rawMetrics = rawMetrics.withDTLSuppression()
                    FGLog.pipeline.info("📷 DTL detected — suppressed XZ-plane rotation metrics")
                }
                metrics = rawMetrics
            } catch {
                FGLog.pipeline.warning("⚠️ 3D pose lifting failed: \(error). Biomechanics metrics will be unavailable.")
                resultError = SwingAnalysisError(
                    code: "POSE3D_FAILED",
                    message: "3D pose estimation failed. Biomechanics metrics unavailable."
                )
            }
            FGLog.pipelineSignpost.endInterval("Biomechanics3D", bioState)
        } else {
            resultError = SwingAnalysisError(
                code: "INSUFFICIENT_FRAMES",
                message: "Swing video is too short or subject is not detected."
            )
        }

        timing.recordBiomechanics3D(startTime: biomechanicsStart)
        FGLog.pipeline
            .info(
                "Stage 3 [Biomechanics 3D] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - biomechanicsStart))s"
            )

        let bioResult = BiomechanicsStageResult(
            cameraView: cameraViewResult.view,
            detectedViewType: detectedViewType,
            metrics: metrics,
            poses3D: poses3D
        )

        return (result: bioResult, error: resultError)
    }
}
