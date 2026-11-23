

// MARK: - LearnedPose3DService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Learned 3D pose lifting using MotionBERT (DSTformer) converted to CoreML.
// Replaces geometric-based lifting with a transformer model trained on Human3.6M
// for better occlusion handling and depth estimation.

import CoreML
import Foundation
import simd

// MARK: - Pose3DInputNormalization

/// Normalization mode for 3D pose lifting input preprocessing.
///
/// Different models were trained with different coordinate normalizations.
/// Using the wrong normalization produces garbage 3D predictions — the scale
/// differs by up to 1.78x for 16:9 landscape video.
public enum Pose3DInputNormalization: Sendable {
    /// MotionBERT: `center=[w/2, h/2], scale=min(w,h)/2`
    /// Both axes divided by min dimension (height for landscape).
    /// X range: [-w/h, w/h] = [-1.78, 1.78] for 16:9
    /// Y range: [-1, 1]
    case motionBERT

    /// MotionAGFormer: `x/w*2-1, y/w*2-h/w` → `center=[w/2, h/2], scale=w/2`
    /// Both axes divided by width.
    /// X range: [-1, 1]
    /// Y range: [-h/w, h/w] = [-0.5625, 0.5625] for 16:9
    case motionAGFormer
}

// MARK: - Pose3DModelConfig

/// Configuration determined by which 3D pose model was loaded.
/// Drives sequence length, normalization, and chunking strategy.
struct Pose3DModelConfig: Sendable {
    let sequenceLength: Int
    let normalization: Pose3DInputNormalization
    let modelName: String
}

// MARK: - LearnedPose3DService

/// Learned 3D pose lifting service using transformer models converted to CoreML.
///
/// Supports two models with automatic fallback:
/// 1. **MotionBERT** (primary): 42.3M params, FP32 170 MB, 18.0mm golf MPJPE — golf fine-tuned (golf_finetune_phase1)
/// 2. **MotionAGFormer-B** (fallback): 11.7M params, INT8, 41.7mm golf MPJPE — GCN layers broken on-device
///
/// Both models use `.cpuAndGPU` compute units — ANE produces zero/garbage output for both
/// (MotionBERT: FP16 attention softmax underflow on ANE; MotionAGFormer: GCN ANE compilation failure).
///
/// Both use the same H3.6M 17-joint I/O format:
/// - Input: `[1, T, 17, 3]` — T frames of 17 H3.6M-ordered joints (x, y, confidence)
///   Apple Vision outputs COCO-17 ordering; `preparePoseInput()` remaps to H3.6M
/// - Output: `[1, T, 17, 3]` — T frames of 17 joints (x, y, z)
/// - Training: Golf fine-tuned from H3.6M pretrained weights (velocity-loss weighted)
///
/// # Advantages over Geometric Lifting
/// - Handles occlusion naturally (learned priors)
/// - Better depth estimation for ambiguous poses
/// - No explicit bone length/ROM constraints needed (learned implicitly)
///
/// # Limitations
/// - Requires multi-frame buffer before producing output
@available(iOS 18, macOS 14, watchOS 11, *)
public final class LearnedPose3DService: Pose3DService, Sendable {
    // MARK: - Properties

    /// Thread-safe model inference actor (supports MotionAGFormer + MotionBERT fallback)
    private let inferenceActor = Pose3DInferenceActor()

    /// Geometric fallback service
    private let geometricFallback: TemporalPose3DService

    // MARK: - H36M to JointIndex Mapping

    /// Maps Human3.6M output joint indices to our JointIndex enum.
    /// H36M uses a different joint ordering than our internal representation.
    static let h36mToJointIndex: [Int: JointIndex] = [
        0: .pelvis,
        1: .rightHip,
        2: .rightKnee,
        3: .rightAnkle,
        4: .leftHip,
        5: .leftKnee,
        6: .leftAnkle,
        7: .spine,
        8: .chest,
        9: .neck,
        10: .head,
        11: .leftShoulder,
        12: .leftElbow,
        13: .leftWrist,
        14: .rightShoulder,
        15: .rightElbow,
        16: .rightWrist
    ]

    // MARK: - Initialization

    public init() {
        self.geometricFallback = TemporalPose3DService()
    }

    // MARK: - Pose3DService Implementation

    /// Returns the normalization mode of the currently loaded 3D model.
    /// MotionAGFormer and MotionBERT use different input normalizations
    /// (scale differs by 1.78x for 16:9 video). The reprojection optimizer
    /// needs this to correctly map 2D observations to the 3D coordinate space.
    public var activeNormalization: Pose3DInputNormalization {
        get async {
            let modelAvailable = await inferenceActor.isModelAvailable()
            guard modelAvailable else { return .motionAGFormer }
            return await inferenceActor.getModelConfig().normalization
        }
    }

    public func prewarm() async throws {
        try await inferenceActor.loadModel()
    }

    public func liftTo3D(
        frames2D: [FrameKeypoints],
        options: Pose3DLiftingOptions
    ) async throws -> [FrameKeypoints3D] {
        guard !frames2D.isEmpty else {
            throw Pose3DServiceError.emptyInput
        }

        // Check if model is available and get its configuration
        let modelAvailable = await inferenceActor.isModelAvailable()
        guard modelAvailable else {
            FGLog.pipeline.info("3D pose model not available — using geometric fallback")
            return try await geometricFallback.liftTo3D(frames2D: frames2D, options: options)
        }

        let modelConfig = await inferenceActor.getModelConfig()
        let sequenceLength = modelConfig.sequenceLength

        // Temporal resampling for MotionBERT: resample input to 50fps (Human3.6M training rate).
        // Only applies to MotionBERT (pure attention, 81-frame). MotionAGFormer was golf-fine-tuned
        // at variable fps and should NOT be resampled.
        let needsResampling: Bool
        let inferenceFrames: [FrameKeypoints]

        if options.inputFrameRate != nil,
           modelConfig.normalization == .motionBERT,
           frames2D.count >= 2,
           let firstTime = frames2D.first?.timestamp,
           let lastTime = frames2D.last?.timestamp,
           lastTime - firstTime > 0 {
            // Compute average fps from actual timestamps (handles non-uniform spacing
            // from phase-adaptive frame skipping where fast-motion phases are denser).
            let duration = lastTime - firstTime
            let avgFps = Float(frames2D.count - 1) / Float(duration)
            let ratio = Self.motionBERTTrainingFps / avgFps
            // Only resample if rate mismatch exceeds 10%
            if ratio > 1.1 || ratio < 0.9 {
                inferenceFrames = resamplePoses(frames2D, toFps: Self.motionBERTTrainingFps)
                needsResampling = true
                FGLog.pipeline.info(
                    "🦴 Resampled \(frames2D.count) frames (avg \(String(format: "%.0f", avgFps))fps) → \(inferenceFrames.count) frames at \(String(format: "%.0f", Self.motionBERTTrainingFps))fps for MotionBERT"
                )
            } else {
                inferenceFrames = frames2D
                needsResampling = false
            }
        } else {
            inferenceFrames = frames2D
            needsResampling = false
        }

        // Prepare 2D pose sequence for model input
        // Pass aspect ratio to correct for 0-1 coordinate distortion
        // Normalization varies by model: MotionBERT scales by min(w,h), MotionAGFormer by w
        let inputSequence = preparePoseInput(
            inferenceFrames,
            aspectRatio: options.videoAspectRatio,
            normalization: modelConfig.normalization
        )

        // Debug: Log input stats
        #if DEBUG
            let nonZeroInputs = inputSequence.count(where: { abs($0) > 0.001 })
            FGLog.pipeline
                .debug(
                    "🦴 MotionBERT input: \(inferenceFrames.count) frames, \(inputSequence.count) values, \(nonZeroInputs) non-zero, aspectRatio=\(String(format: "%.2f", options.videoAspectRatio))"
                )
            if inputSequence.count >= 51 {
                // Log first frame's H3.6M pelvis (index 0) and head (index 10)
                let pelvisX = inputSequence[0], pelvisY = inputSequence[1], pelvisConf = inputSequence[2]
                let headX = inputSequence[30], headY = inputSequence[31], headConf = inputSequence[32]
                FGLog.pipeline
                    .debug(
                        "🦴 Input frame 0: pelvis=(\(String(format: "%.2f", pelvisX)), \(String(format: "%.2f", pelvisY)), conf=\(String(format: "%.2f", pelvisConf))), head=(\(String(format: "%.2f", headX)), \(String(format: "%.2f", headY)), conf=\(String(format: "%.2f", headConf)))"
                    )
            }
        #endif

        // Run inference in chunks of sequenceLength
        var predicted3D = try await inferenceActor.predict(
            poses2D: inputSequence,
            frameCount: inferenceFrames.count,
            sequenceLength: sequenceLength
        )

        // Inverse-map resampled predictions back to original frame count using timestamps.
        // Each original frame is matched to the nearest resampled frame by time, handling
        // non-uniform spacing from phase-adaptive skipping correctly.
        if needsResampling, let startTime = frames2D.first?.timestamp {
            let resampledInterval = 1.0 / Double(Self.motionBERTTrainingFps)
            predicted3D = inverseMapPredictions(
                predicted3D,
                originalTimestamps: frames2D.map(\.timestamp),
                resampledStartTime: startTime,
                resampledInterval: resampledInterval
            )
        }

        // Validate model output — detect garbage from broken ANE execution plans.
        // When ANE compilation fails at runtime ("MILCompilerForANE error"), CoreML may
        // silently fall back but produce near-zero output. This is useless for biomechanics
        // and can cause downstream NaN propagation. Fall back to geometric lifting.
        let sampleCount = min(20, predicted3D.count)
        var totalSampled = 0
        var nonZeroSampled = 0
        for i in 0 ..< sampleCount {
            for value in predicted3D[i] {
                totalSampled += 1
                if abs(value) > 0.001 {
                    nonZeroSampled += 1
                }
            }
        }
        let nonZeroRatio = totalSampled > 0 ? Float(nonZeroSampled) / Float(totalSampled) : 0
        if nonZeroRatio < 0.1 {
            FGLog.pipeline
                .error(
                    "🦴 3D model output is garbage (\(Int(nonZeroRatio * 100))% non-zero in first \(sampleCount) frames) — using geometric fallback"
                )
            return try await geometricFallback.liftTo3D(frames2D: frames2D, options: options)
        }

        // Convert model output to FrameKeypoints3D
        var results: [FrameKeypoints3D] = []

        // Debug: Log first frame's raw model output and mapped joints
        if let firstPrediction = predicted3D.first, !firstPrediction.isEmpty {
            FGLog.pipeline
                .debug(
                    "🦴 MotionBERT raw output (frame 0, first 9 values): \(firstPrediction.prefix(9).map { String(format: "%.3f", $0) }.joined(separator: ", "))"
                )

            let nonZeroCount = firstPrediction.count(where: { abs($0) > 0.001 })
            FGLog.pipeline.debug("🦴 MotionBERT non-zero values: \(nonZeroCount)/\(firstPrediction.count)")
        }

        // Compute dynamic scale using anthropometric height-based approach
        let dynamicScale = computeDynamicScale(
            frames2D: frames2D,
            predicted3D: predicted3D,
            aspectRatio: options.videoAspectRatio,
            personHeight: options.personHeight
        )

        // Recover absolute root motion from 2D pelvis movement
        // MotionBERT output is root-relative (pelvis at 0,0,0).
        // We recover absolute camera-space XY motion by tracking the 2D pelvis.
        let rootDisplacements = recoverRootDisplacements(
            frames2D: frames2D,
            aspectRatio: options.videoAspectRatio,
            dynamicScale: dynamicScale,
            addressFrameIndex: options.addressFrameIndex,
            normalization: modelConfig.normalization
        )

        for (i, frame2D) in frames2D.enumerated() {
            guard i < predicted3D.count else { break }

            let rootRelativeJoints = mapToJoints3D(
                predicted3D[i],
                confidence: frame2D.overallConfidence,
                scale: dynamicScale
            )

            // Extract root displacement for this frame
            let rootDisplacement = i < rootDisplacements.count ? rootDisplacements[i] : .zero

            // Apply root displacement to make joints absolute (uniform translation preserves structure)
            let joints3D = rootRelativeJoints.map { joint in
                Joint3D(
                    position: joint.position + rootDisplacement,
                    velocity: joint.velocity,
                    confidence: joint.confidence,
                    isEstimated: joint.isEstimated
                )
            }

            // Compute body orientation from hip vector
            let rootQuat = computeRootOrientation(from: joints3D)

            let frame3D = FrameKeypoints3D(
                keypoints2DId: frame2D.id,
                frameIndex: frame2D.frameIndex,
                timestamp: frame2D.timestamp,
                joints: joints3D,
                rootPosition: rootDisplacement, // Absolute root position (also baked into joints)
                rootOrientation: rootQuat,
                reconstructionConfidence: frame2D.overallConfidence * 0.9,
                isTemporallySmoothed: true,
                temporalWindowSize: min(sequenceLength, frames2D.count)
            )

            results.append(frame3D)
        }

        // Apply bone length constraints if requested
        if options.enforceBoneLengths {
            results = applyBoneLengthConstraints(frames3D: results, personHeight: options.personHeight)
        }

        return results
    }

    public func liftTo3D(
        frame2D: FrameKeypoints,
        options: Pose3DLiftingOptions
    ) async throws -> FrameKeypoints3D {
        // Single frame: use geometric fallback (learned model needs sequence context)
        try await geometricFallback.liftTo3D(frame2D: frame2D, options: options)
    }

    public func applyBoneLengthConstraints(
        frames3D: [FrameKeypoints3D],
        personHeight: Float?
    ) -> [FrameKeypoints3D] {
        // Delegate to geometric service's constraint implementation
        geometricFallback.applyBoneLengthConstraints(
            frames3D: frames3D,
            personHeight: personHeight
        )
    }

    // MARK: - Private Methods

    /// Minimum confidence to include a keypoint in model input.
    /// Below this, the joint is zeroed out so the model treats it as missing.
    let inputConfidenceThreshold: Float = 0.1

    /// Prepare 2D pose data for model input by remapping COCO → H3.6M ordering
    /// and normalizing to match the active model's training pipeline.
    ///
    /// Apple Vision outputs 17 COCO-ordered keypoints (nose, eyes, ears, shoulders, ...).
    /// Both MotionBERT and MotionAGFormer expect 17 H3.6M-ordered joints (pelvis, hips, knees, ...).
    /// These are different orderings AND different joint sets:
    /// - 12 joints overlap (shoulders, elbows, wrists, hips, knees, ankles)
    /// - 5 COCO-only joints (nose, eyes, ears) → repurposed or dropped
    /// - 5 H3.6M-only joints (pelvis, spine, chest, neck_base, head_top) → synthesized
    ///
    /// Synthesis follows MotionBERT's `halpe2h36m()` convention (shared by both models):
    /// - H3.6M 0 (pelvis): midpoint of hips
    /// - H3.6M 7 (spine): midpoint of pelvis and thorax
    /// - H3.6M 8 (thorax): shoulder midpoint (≈ Halpe "Neck" keypoint)
    /// - H3.6M 9 (neck_base): nose position (NOT anatomical neck — H3.6M convention)
    /// - H3.6M 10 (head_top): synthesized from eyes, or nose with upward offset
    ///
    /// # Input Normalization (CRITICAL — differs by model)
    ///
    /// Both models center on `[w/2, h/2]` but scale differently:
    ///
    /// **MotionBERT** (`dataset_wild.py`):
    /// ```python
    /// scale = min(w, h) / 2.0
    /// kpts[:,:,:2] = (kpts[:,:,:2] - [w/2, h/2]) / scale
    /// ```
    /// → X range: [-w/h, w/h], Y range: [-1, 1] for landscape
    ///
    /// **MotionAGFormer** (`demo/lib/utils.py`):
    /// ```python
    /// x_norm = x / w * 2 - 1      # Both axes divided by width
    /// y_norm = y / w * 2 - h / w
    /// ```
    /// → X range: [-1, 1], Y range: [-h/w, h/w] for landscape
    ///
    /// For 16:9 landscape, MotionBERT coordinates are 1.78x larger than MotionAGFormer.
    /// Using the wrong normalization **produces garbage output**.
    ///
    /// Output shape: [frameCount × 17 × 3] flattened
    ///
    /// - Parameters:
    ///   - frames: Array of 2D keypoints in COCO format (0-1 normalized)
    ///   - aspectRatio: Video width / height (e.g., 16/9 for landscape).
    ///     Used to convert 0-1 coords to aspect-ratio-preserving space.
    ///     Apple Vision outputs 0-1 coords that destroy aspect ratio; we restore
    ///     it by scaling X before normalization.
    ///   - normalization: Which model's normalization to use (determined by loaded model).
    func preparePoseInput(
        _ frames: [FrameKeypoints],
        aspectRatio: Float = 16.0 / 9.0,
        normalization: Pose3DInputNormalization = .motionBERT
    ) -> [Float] {
        let confThreshold = inputConfidenceThreshold

        // Debug: Log first frame's raw COCO keypoints
        #if DEBUG
            if let firstFrame = frames.first, firstFrame.keypoints.count >= 17 {
                let nose = firstFrame.keypoints[KeypointIndex.nose.rawValue]
                let lHip = firstFrame.keypoints[KeypointIndex.leftHip.rawValue]
                let rHip = firstFrame.keypoints[KeypointIndex.rightHip.rawValue]
                FGLog.pipeline
                    .debug(
                        "🦴 Raw COCO input (frame 0): nose=(\(String(format: "%.3f", nose.x)), \(String(format: "%.3f", nose.y)), conf=\(String(format: "%.2f", nose.confidence))), lHip=(\(String(format: "%.3f", lHip.x)), \(String(format: "%.3f", lHip.y))), rHip=(\(String(format: "%.3f", rHip.x)), \(String(format: "%.3f", rHip.y)))"
                    )
            }
        #endif

        /// ── Aspect Ratio Correction ──
        /// Apple Vision outputs 0-1 normalized coordinates that destroy aspect ratio.
        /// For a 1920x1080 video: a 200px horizontal distance becomes 0.104 in 0-1,
        /// but a 200px vertical distance becomes 0.185 in 0-1.
        /// MotionBERT was trained on pixel coordinates that preserve aspect ratio.
        /// We restore correct proportions by scaling X by aspectRatio.
        ///
        /// After correction, coordinates are in an aspect-preserving space where:
        /// - X range: [0, aspectRatio] (e.g., [0, 1.78] for 16:9)
        /// - Y range: [0, 1]
        func correctedX(_ x: Float) -> Float {
            x * aspectRatio
        }
        func correctedY(_ y: Float) -> Float {
            y
        }

        // ── Check for valid keypoints ──
        var validCount = 0
        for frame in frames {
            for kp in frame.keypoints where kp.confidence > confThreshold {
                validCount += 1
            }
        }

        // Too few visible keypoints — return zeros (model will produce neutral output)
        guard validCount >= 4 else {
            return [Float](repeating: 0, count: frames.count * 17 * 3)
        }

        // ── Normalization matching active model's training pipeline ──
        // In aspect-corrected space:
        //   - width = aspectRatio (e.g., 1.78 for 16:9)
        //   - height = 1.0
        // Both models center on [w/2, h/2]; only the scale differs.
        let imageCenterX = aspectRatio / 2.0
        let imageCenterY: Float = 0.5
        let safeScale: Float = switch normalization {
        case .motionBERT:
            // MotionBERT: scale = min(w, h) / 2 = min(aspectRatio, 1.0) / 2
            // For 16:9: scale = 0.5 (both axes divided by height)
            max(min(aspectRatio, 1.0) / 2.0, 0.01)
        case .motionAGFormer:
            // MotionAGFormer: scale = w / 2 = aspectRatio / 2
            // For 16:9: scale = 0.889 (both axes divided by width)
            max(aspectRatio / 2.0, 0.01)
        }

        // ── Step 2: Build input with COCO→H3.6M remapping + image-center normalization ──
        var input = [Float](repeating: 0, count: frames.count * 17 * 3)

        for (i, frame) in frames.enumerated() {
            let kps = frame.keypoints
            guard kps.count >= 17 else { continue }

            let base = i * 17 * 3

            // Read COCO keypoints by name
            let nose = kps[KeypointIndex.nose.rawValue]
            let leftEye = kps[KeypointIndex.leftEye.rawValue]
            let rightEye = kps[KeypointIndex.rightEye.rawValue]
            let leftShoulder = kps[KeypointIndex.leftShoulder.rawValue]
            let rightShoulder = kps[KeypointIndex.rightShoulder.rawValue]
            let leftElbow = kps[KeypointIndex.leftElbow.rawValue]
            let rightElbow = kps[KeypointIndex.rightElbow.rawValue]
            let leftWrist = kps[KeypointIndex.leftWrist.rawValue]
            let rightWrist = kps[KeypointIndex.rightWrist.rawValue]
            let leftHip = kps[KeypointIndex.leftHip.rawValue]
            let rightHip = kps[KeypointIndex.rightHip.rawValue]
            let leftKnee = kps[KeypointIndex.leftKnee.rawValue]
            let rightKnee = kps[KeypointIndex.rightKnee.rawValue]
            let leftAnkle = kps[KeypointIndex.leftAnkle.rawValue]
            let rightAnkle = kps[KeypointIndex.rightAnkle.rawValue]

            /// Write an (x, y, confidence) triple at a given H3.6M joint index.
            /// Coordinates are aspect-corrected, image-centered, and scaled to match the
            /// active model's training normalization (MotionBERT or MotionAGFormer).
            func write(_ h36mIdx: Int, _ x: Float, _ y: Float, _ conf: Float) {
                guard conf > confThreshold else { return }
                let off = base + h36mIdx * 3
                // Apply aspect ratio correction, then image-center normalization
                let cx = correctedX(x)
                let cy = correctedY(y)
                input[off] = (cx - imageCenterX) / safeScale
                input[off + 1] = (cy - imageCenterY) / safeScale
                // Preserve raw confidence for testability and data routing verification.
                // Binarization for model inference happens in predict() when building MLMultiArray.
                input[off + 2] = conf
            }

            /// Helper to write a direct COCO → H3.6M mapping
            func writeDirect(_ h36mIdx: Int, _ kp: Keypoint2D) {
                write(h36mIdx, kp.x, kp.y, kp.confidence)
            }

            // ── 12 direct mappings (COCO joint → H3.6M slot) ──
            writeDirect(1, rightHip) // H3.6M 1: rightHip
            writeDirect(2, rightKnee) // H3.6M 2: rightKnee
            writeDirect(3, rightAnkle) // H3.6M 3: rightAnkle
            writeDirect(4, leftHip) // H3.6M 4: leftHip
            writeDirect(5, leftKnee) // H3.6M 5: leftKnee
            writeDirect(6, leftAnkle) // H3.6M 6: leftAnkle
            writeDirect(11, leftShoulder) // H3.6M 11: leftShoulder
            writeDirect(12, leftElbow) // H3.6M 12: leftElbow
            writeDirect(13, leftWrist) // H3.6M 13: leftWrist
            writeDirect(14, rightShoulder) // H3.6M 14: rightShoulder
            writeDirect(15, rightElbow) // H3.6M 15: rightElbow
            writeDirect(16, rightWrist) // H3.6M 16: rightWrist

            // ── 5 synthesized joints ──

            // H3.6M 0: Pelvis = midpoint of hips
            let pelvisConf = min(leftHip.confidence, rightHip.confidence)
            let pelvisX = (leftHip.x + rightHip.x) / 2
            let pelvisY = (leftHip.y + rightHip.y) / 2
            write(0, pelvisX, pelvisY, pelvisConf)

            // H3.6M 8: Thorax = shoulder midpoint
            // In H3.6M, thorax is the upper chest / base of neck marker.
            // MotionBERT's halpe2h36m maps Halpe "Neck" (base of neck) → H3.6M 8.
            // Shoulder midpoint is the closest COCO approximation.
            let shoulderConf = min(leftShoulder.confidence, rightShoulder.confidence)
            let thoraxX = (leftShoulder.x + rightShoulder.x) / 2
            let thoraxY = (leftShoulder.y + rightShoulder.y) / 2
            write(8, thoraxX, thoraxY, shoulderConf)

            // H3.6M 9: Neck/Nose = nose position
            // IMPORTANT: Despite the name "neck", H3.6M index 9 is positioned at the
            // nose/chin level. MotionBERT's halpe2h36m maps Halpe Nose → H3.6M 9.
            // The model was trained with nose data at this index.
            writeDirect(9, nose)

            // H3.6M 10: Head = eye midpoint
            // MotionAGFormer's h36m_coco_format() maps this to avg(LEye, REye).
            // NOT the top of head — the model was trained expecting eye-level position.
            // Fallback: nose position (close enough when eyes are occluded).
            if leftEye.confidence > confThreshold,
               rightEye.confidence > confThreshold {
                let headX = (leftEye.x + rightEye.x) / 2
                let headY = (leftEye.y + rightEye.y) / 2
                let headConf = min(leftEye.confidence, rightEye.confidence)
                write(10, headX, headY, headConf)
            } else if nose.confidence > confThreshold {
                write(10, nose.x, nose.y, nose.confidence * 0.8)
            }

            // H3.6M 7: Spine = midpoint of pelvis and thorax
            // Equivalent to mean(shoulders, hips). MotionBERT halpe2h36m uses
            // midpoint(neck, hip) which is the same when thorax ≈ shoulder midpoint.
            let spineConf = min(pelvisConf, shoulderConf)
            let spineX = (pelvisX + thoraxX) / 2
            let spineY = (pelvisY + thoraxY) / 2
            write(7, spineX, spineY, spineConf)
        }

        return input
    }

    // MARK: - Temporal Resampling

    /// MotionBERT training fps (Human3.6M dataset).
    private static let motionBERTTrainingFps: Float = 50.0

    /// Resample a 2D pose sequence to uniform `toFps` using timestamp-based linear interpolation.
    ///
    /// Unlike a uniform-fps resampler, this uses actual frame timestamps to handle
    /// non-uniform temporal spacing (e.g., from phase-adaptive frame skipping where
    /// fast-motion phases are sampled at 120fps and slow phases at 30fps).
    ///
    /// Each keypoint's (x, y) is linearly interpolated between the two source frames
    /// that bracket each target timestamp. Confidence is the minimum of the two sources.
    ///
    /// - Returns: Resampled pose array at uniform `toFps` intervals.
    private func resamplePoses(
        _ poses: [FrameKeypoints],
        toFps: Float
    ) -> [FrameKeypoints] {
        guard poses.count >= 2,
              let firstTime = poses.first?.timestamp,
              let lastTime = poses.last?.timestamp
        else { return poses }

        let duration = lastTime - firstTime
        guard duration > 0 else { return poses }

        let targetInterval = 1.0 / Double(toFps)
        let resampledCount = Int(ceil(duration / targetInterval)) + 1
        var resampled: [FrameKeypoints] = []
        resampled.reserveCapacity(resampledCount)

        // Sliding source index — avoids O(n*m) search
        var srcIdx = 0

        for i in 0 ..< resampledCount {
            let targetTime = firstTime + Double(i) * targetInterval

            // Advance source index to find bracketing frames
            while srcIdx < poses.count - 2, poses[srcIdx + 1].timestamp <= targetTime {
                srcIdx += 1
            }

            let frameLow = poses[srcIdx]
            let frameHigh = poses[min(srcIdx + 1, poses.count - 1)]
            let span = frameHigh.timestamp - frameLow.timestamp
            let frac = span > 0 ? Float((targetTime - frameLow.timestamp) / span) : 0

            // Interpolate keypoints
            let keypointCount = min(frameLow.keypoints.count, frameHigh.keypoints.count)
            var interpolatedKeypoints: [Keypoint2D] = []
            interpolatedKeypoints.reserveCapacity(keypointCount)

            for k in 0 ..< keypointCount {
                let kpLow = frameLow.keypoints[k]
                let kpHigh = frameHigh.keypoints[k]
                let x = kpLow.x + frac * (kpHigh.x - kpLow.x)
                let y = kpLow.y + frac * (kpHigh.y - kpLow.y)
                let conf = min(kpLow.confidence, kpHigh.confidence)
                interpolatedKeypoints.append(Keypoint2D(x: x, y: y, confidence: conf))
            }

            // Interpolate bounding box
            let bbLow = frameLow.boundingBox
            let bbHigh = frameHigh.boundingBox
            let interpBB = NormalizedRect(
                x: bbLow.x + frac * (bbHigh.x - bbLow.x),
                y: bbLow.y + frac * (bbHigh.y - bbLow.y),
                width: bbLow.width + frac * (bbHigh.width - bbLow.width),
                height: bbLow.height + frac * (bbHigh.height - bbLow.height)
            )

            // Use nearest source frame's metadata
            let nearestFrame = frac < 0.5 ? frameLow : frameHigh

            resampled.append(FrameKeypoints(
                frameId: nearestFrame.frameId,
                frameIndex: i, // Sequential index in resampled space
                timestamp: targetTime,
                keypoints: interpolatedKeypoints,
                boundingBox: interpBB,
                clubKeypoints: nearestFrame.clubKeypoints
            ))
        }

        return resampled
    }

    /// Inverse-map resampled 3D predictions back to original frames using timestamp-based
    /// nearest-neighbor matching.
    ///
    /// For each original frame timestamp, finds the resampled frame closest in time and
    /// uses its prediction. This correctly handles non-uniform source spacing from
    /// phase-adaptive frame skipping.
    ///
    /// 3D predictions should not be blended — nearest-neighbor preserves spatial coherence.
    ///
    /// - Parameters:
    ///   - predictions: 3D predictions, one per resampled frame.
    ///   - originalTimestamps: Timestamps of the original (pre-resampling) frames.
    ///   - resampledStartTime: Start time of the resampled sequence.
    ///   - resampledInterval: Uniform time interval between resampled frames (1/targetFps).
    private func inverseMapPredictions(
        _ predictions: [[Float]],
        originalTimestamps: [Double],
        resampledStartTime: Double,
        resampledInterval: Double
    ) -> [[Float]] {
        guard !predictions.isEmpty, !originalTimestamps.isEmpty, resampledInterval > 0 else {
            return predictions
        }

        var mapped: [[Float]] = []
        mapped.reserveCapacity(originalTimestamps.count)

        for timestamp in originalTimestamps {
            let resampledIdx = Int(round((timestamp - resampledStartTime) / resampledInterval))
            let clampedIdx = min(max(resampledIdx, 0), predictions.count - 1)
            mapped.append(predictions[clampedIdx])
        }

        return mapped
    }

    /// Recover absolute root displacements (meters) from 2D pelvis movement.
    ///
    /// Since MotionBERT produces root-relative output, we must recover the root's
    /// absolute movement by tracking the 2D pelvis position and converting its
    /// 2D normalized displacement into 3D world meters.
    private func recoverRootDisplacements(
        frames2D: [FrameKeypoints],
        aspectRatio: Float,
        dynamicScale: Float,
        addressFrameIndex: Int?,
        normalization: Pose3DInputNormalization
    ) -> [SIMD3<Float>] {
        guard !frames2D.isEmpty else { return [] }

        // Normalization parameters (matching preparePoseInput)
        // CRITICAL: Must match the same scale used in preparePoseInput, otherwise
        // the root displacement will be off by up to 1.78x for 16:9 video.
        let inputScale: Float = switch normalization {
        case .motionBERT:
            min(aspectRatio, 1.0) / 2.0
        case .motionAGFormer:
            aspectRatio / 2.0
        }
        let imageCenterX = aspectRatio / 2.0
        let imageCenterY: Float = 0.5

        var rawDisplacements: [SIMD3<Float>] = []
        rawDisplacements.reserveCapacity(frames2D.count)

        var addressAnchor: SIMD3<Float>?

        for frame in frames2D {
            // Calculate 2D pelvis midpoint
            let lHip = frame.keypoints[KeypointIndex.leftHip.rawValue]
            let rHip = frame.keypoints[KeypointIndex.rightHip.rawValue]

            let displacement: SIMD3<Float>
            if lHip.confidence > 0.3, rHip.confidence > 0.3 {
                let pX = (lHip.x + rHip.x) / 2.0
                let pY = (lHip.y + rHip.y) / 2.0

                let worldX = (pX * aspectRatio - imageCenterX) / inputScale * dynamicScale
                let worldY = -(pY - imageCenterY) / inputScale * dynamicScale // Negate Y

                displacement = SIMD3<Float>(worldX, worldY, 0)

                // If this is the address frame, save it as the anchor
                if let addrIdx = addressFrameIndex, frame.frameIndex == addrIdx {
                    addressAnchor = displacement
                }
            } else {
                displacement = rawDisplacements.last ?? .zero
            }
            rawDisplacements.append(displacement)
        }

        // Use address anchor if found, otherwise fall back to first frame
        let startPos = addressAnchor ?? rawDisplacements.first ?? .zero
        return rawDisplacements.map { $0 - startPos }
    }

    /// Build reverse mapping: JointIndex → H36M index
    static let jointToH36M: [JointIndex: Int] = {
        var mapping = [JointIndex: Int]()
        for (h36m, joint) in h36mToJointIndex {
            mapping[joint] = h36m
        }
        return mapping
    }()

    /// Fallback scale factor if dynamic scale computation fails.
    /// Empirically calibrated (1.36 gives pelvis→head ≈ 0.75m for typical framing).
    private let fallbackScaleToMeters: Float = 1.36

    /// Default person height (meters) when not provided by user.
    /// Average adult golfer height.
    private let defaultPersonHeightMeters: Float = 1.75

    /// Compute dynamic scale factor using anthropometric height-based approach.
    ///
    /// # Theory (from MotionBERT research)
    /// MotionBERT outputs normalized coordinates (~[-1,1]), NOT metric units.
    /// The output preserves anatomical proportions but loses absolute scale.
    /// We recover scale by measuring the skeleton's internal dimensions and
    /// mapping to anthropometric ratios.
    ///
    /// # Method
    /// 1. Measure pelvis→head and pelvis→ankle distances from MotionBERT output
    /// 2. Sum these to get the "skeleton span" (total vertical extent)
    /// 3. Anthropometric ratios tell us this span ≈ 88% of body height:
    ///    - pelvis→head = 38.8% (H3.6M-fitted: lowerSpine + upperSpine + neck + head)
    ///    - pelvis→ankle = 49.1% (Drillis & Contini 1966: upperLeg + lowerLeg)
    /// 4. Scale = (personHeight × 0.879) / motionBERTSkeletonSpan
    ///
    /// - Parameters:
    ///   - predicted3D: MotionBERT raw output for skeleton measurement
    ///   - personHeight: Known person height (meters), or nil for default 1.75m
    /// - Returns: Scale factor to convert MotionBERT output to meters
    private func computeDynamicScale(
        frames2D: [FrameKeypoints],
        predicted3D: [[Float]],
        aspectRatio: Float,
        personHeight: Float? = nil
    ) -> Float {
        let referenceHeight = personHeight ?? defaultPersonHeightMeters

        // Anthropometric ratios for skeleton span:
        // - Pelvis to head: lowerSpine(13.0%) + upperSpine(7.5%) + neck(12.0%) + head(6.3%) = 38.8%
        //   (Drillis & Contini 1966 + H3.6M-fitted sub-segments, matches SkeletonNormalizer)
        // - Pelvis to ankle: upperLeg(24.5%) + lowerLeg(24.6%) = 49.1%
        //   (Drillis & Contini 1966)
        // Total skeleton span ≈ 87.9% of body height
        let skeletonSpanRatio: Float = 0.879

        // Measure skeleton dimensions from MotionBERT output
        // Use median of first N valid frames for robustness
        var pelvisToHeadSamples: [Float] = []
        var pelvisToAnkleSamples: [Float] = []

        // H3.6M joint indices: pelvis=0, head=10, leftAnkle=6, rightAnkle=3
        for prediction in predicted3D.prefix(20) {
            guard prediction.count >= 51 else { continue }

            let pelvis = SIMD3<Float>(prediction[0], prediction[1], prediction[2])
            let head = SIMD3<Float>(prediction[30], prediction[31], prediction[32]) // H3.6M head = index 10
            let lAnkle = SIMD3<Float>(prediction[18], prediction[19], prediction[20]) // H3.6M leftAnkle = index 6
            let rAnkle = SIMD3<Float>(prediction[9], prediction[10], prediction[11]) // H3.6M rightAnkle = index 3

            let p2h = simd_distance(pelvis, head)
            let p2la = simd_distance(pelvis, lAnkle)
            let p2ra = simd_distance(pelvis, rAnkle)
            let p2a = (p2la + p2ra) / 2 // Average both ankles

            // Debug: Log first frame's raw measurements
            if pelvisToHeadSamples.isEmpty, pelvisToAnkleSamples.isEmpty {
                FGLog.pipeline.debug("""
                🦴 Scale measurement (frame 0): \
                pelvis=(\(String(
                    format: "%.3f",
                    pelvis.x
                )), \(String(format: "%.3f", pelvis.y)), \(String(format: "%.3f", pelvis.z))), \
                head=(\(String(format: "%.3f", head.x)), \(String(format: "%.3f", head.y)), \(String(
                    format: "%.3f",
                    head.z
                ))), \
                lAnkle=(\(String(
                    format: "%.3f",
                    lAnkle.x
                )), \(String(format: "%.3f", lAnkle.y)), \(String(format: "%.3f", lAnkle.z))), \
                p2h=\(String(format: "%.4f", p2h)), p2a=\(String(format: "%.4f", p2a)), ratio=\(String(
                    format: "%.3f",
                    p2h / max(p2a, 0.001)
                ))
                """)
            }

            // Only accept reasonable measurements (non-zero in normalized space)
            // MotionBERT outputs are normalized ~[-1,1], so distances are typically 0.3-1.5
            // Threshold lowered from 0.1 to 0.01 to accommodate normalized coordinates
            if p2h > 0.01, p2a > 0.01 {
                let ratio = p2h / p2a
                // Anthropometric ratio should be ~0.79 (38.8/49.1), accept 0.4-1.5 for robustness
                if ratio > 0.4, ratio < 1.5 {
                    pelvisToHeadSamples.append(p2h)
                    pelvisToAnkleSamples.append(p2a)
                }
            }
        }

        guard !pelvisToHeadSamples.isEmpty else {
            FGLog.pipeline
                .warning("🦴 Could not measure skeleton span — using fallback scale \(self.fallbackScaleToMeters)")
            return self.fallbackScaleToMeters
        }

        // Use median for robustness against outliers
        pelvisToHeadSamples.sort()
        pelvisToAnkleSamples.sort()
        let medianP2H = pelvisToHeadSamples[pelvisToHeadSamples.count / 2]
        let medianP2A = pelvisToAnkleSamples[pelvisToAnkleSamples.count / 2]
        let motionBERTSkeletonSpan = medianP2H + medianP2A

        // Expected skeleton span in meters based on person height
        let expectedSkeletonSpanMeters = referenceHeight * skeletonSpanRatio

        // Dynamic scale: how much to multiply MotionBERT output to get meters
        let dynamicScale = expectedSkeletonSpanMeters / motionBERTSkeletonSpan

        // Sanity check: scale should be in reasonable range (0.3 - 5.0)
        let clampedScale = max(0.3, min(5.0, dynamicScale))

        // Log for debugging
        let expectedP2H = referenceHeight * 0.388
        let expectedP2A = referenceHeight * 0.491
        FGLog.pipeline.info("""
        🦴 Anthropometric scale: \(String(format: "%.3f", clampedScale)) \
        (height=\(String(format: "%.2f", referenceHeight))m, \
        MB p2h=\(String(format: "%.3f", medianP2H)), MB p2a=\(String(format: "%.3f", medianP2A)), \
        expected p2h=\(String(format: "%.2f", expectedP2H))m, p2a=\(String(format: "%.2f", expectedP2A))m)
        """)

        return clampedScale
    }

    /// Map model output (17 H36M joints × 3 coords) to Joint3D array.
    ///
    /// Returns an array of Joint3D indexed by JointIndex.rawValue (24 joints).
    /// - 17 H3.6M joints mapped to body positions
    /// - 2 toes synthesized from ankle positions
    /// - 5 club joints left as zero-position placeholders (populated via Club3D)
    ///
    /// - Parameters:
    ///   - prediction: Raw MotionBERT output [51 floats]
    ///   - confidence: Overall pose confidence
    ///   - scale: Scale factor to convert to meters (computed dynamically from 2D pose)
    func mapToJoints3D(_ prediction: [Float], confidence: Float, scale: Float) -> [Joint3D] {
        var joints = [Joint3D]()
        joints.reserveCapacity(JointIndex.allCases.count)

        // Initialize all joints
        for jointIndex in JointIndex.allCases {
            var position = SIMD3<Float>(0, 0, 0)

            // Find the H36M index that maps to this joint
            if let h36mIdx = Self.jointToH36M[jointIndex] {
                let offset = h36mIdx * 3
                if offset + 2 < prediction.count {
                    // H3.6M camera coordinates → RealityKit world coordinates:
                    // - X: keep (rightward in both systems)
                    // - Y: NEGATE (H3.6M camera Y points down, RealityKit Y points up)
                    // - Z: NEGATE (H3.6M Z is depth/away from camera, RealityKit Z is toward camera)
                    // - SCALE: Convert from normalized MotionBERT units to meters
                    position = SIMD3<Float>(
                        prediction[offset] * scale,
                        -prediction[offset + 1] * scale,
                        -prediction[offset + 2] * scale
                    )
                }
            }

            joints.append(Joint3D(
                position: position,
                confidence: confidence
            ))
        }

        // Synthesize missing joints (toes — not in H36M)
        // Derive toe direction from hip vector: toes point forward (perpendicular to hip line)
        let leftAnkleIdx = JointIndex.leftAnkle.rawValue
        let rightAnkleIdx = JointIndex.rightAnkle.rawValue
        let leftToeIdx = JointIndex.leftToe.rawValue
        let rightToeIdx = JointIndex.rightToe.rawValue
        let leftHipIdx = JointIndex.leftHip.rawValue
        let rightHipIdx = JointIndex.rightHip.rawValue

        let toeOffset: SIMD3<Float> = {
            guard leftHipIdx < joints.count, rightHipIdx < joints.count else {
                return SIMD3<Float>(0.1, -0.02, 0)
            }
            let lateral = joints[rightHipIdx].position - joints[leftHipIdx].position
            var projected = SIMD3<Float>(lateral.x, 0, lateral.z) // project onto XZ plane
            let len = simd_length(projected)
            if len > 0.01 {
                projected = projected / len
                // Forward = cross(up, lateral right) in RealityKit Y-up right-handed
                let forward = simd_cross(SIMD3<Float>(0, 1, 0), projected)
                return forward * 0.1 + SIMD3<Float>(0, -0.02, 0)
            }
            return SIMD3<Float>(0.1, -0.02, 0)
        }()

        if leftAnkleIdx < joints.count, leftToeIdx < joints.count {
            joints[leftToeIdx] = Joint3D(
                position: joints[leftAnkleIdx].position + toeOffset,
                confidence: joints[leftAnkleIdx].confidence * 0.7
            )
        }
        if rightAnkleIdx < joints.count, rightToeIdx < joints.count {
            joints[rightToeIdx] = Joint3D(
                position: joints[rightAnkleIdx].position + toeOffset,
                confidence: joints[rightAnkleIdx].confidence * 0.7
            )
        }

        return joints
    }

    /// Compute root body orientation from hip joint positions.
    ///
    /// Uses the hip vector (leftHip → rightHip) as the lateral axis,
    /// crosses with world-up to derive facing direction, then builds
    /// a quaternion representing the body's orientation in RealityKit space.
    ///
    /// Falls back to identity quaternion if hips are too close together
    /// (degenerate case where direction is undefined).
    func computeRootOrientation(from joints: [Joint3D]) -> simd_quatf {
        let leftHipIdx = JointIndex.leftHip.rawValue
        let rightHipIdx = JointIndex.rightHip.rawValue

        guard leftHipIdx < joints.count, rightHipIdx < joints.count else {
            return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }

        let leftHip = joints[leftHipIdx].position
        let rightHip = joints[rightHipIdx].position

        // Lateral axis: left hip → right hip (points rightward in RealityKit)
        var lateral = rightHip - leftHip
        lateral.y = 0 // Project onto XZ plane (ignore vertical component)

        let lateralLength = simd_length(lateral)
        guard lateralLength > 0.01 else {
            // Hips too close together — can't determine orientation
            return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }

        let right = simd_normalize(lateral)
        let up = SIMD3<Float>(0, 1, 0)
        // Facing direction = cross(up, right) → forward in RealityKit (-Z convention)
        let forward = simd_normalize(simd_cross(up, right))

        // Build rotation matrix from orthonormal axes (columns = right, up, forward)
        let rotMatrix = simd_float3x3(columns: (right, up, forward))
        return simd_quatf(rotMatrix)
    }
}

// MARK: - Pose3DInferenceActor

/// Actor that owns the 3D pose lifting CoreML model and performs inference.
///
/// Tries MotionAGFormer-B first (smaller, more accurate), falls back to MotionBERT.
/// Both models share the same I/O format: `[1, T, 17, 3]`.
@available(iOS 18, macOS 14, watchOS 11, *)
private actor Pose3DInferenceActor {
    private var model: MLModel?

    /// Which model was actually loaded (for logging)
    private var loadedModelName: String?

    /// Primary model — MotionBERT (42.3M params, FP32 170 MB, 18.0mm golf MPJPE)
    /// Golf fine-tuned (golf_finetune_phase1, velocity-loss weighted).
    /// Switched to primary 2026-02-28. Must use .cpuAndGPU — FP16 causes ANE attention softmax underflow.
    private static let primaryModelName = "MotionBERT3DLifting"

    /// Fallback model — MotionAGFormer-B (11.7M params, 38.4mm MPJPE)
    /// Currently broken: outputs NaN/Inf and near-zero values. Root cause under investigation.
    private static let fallbackModelName = "MotionAGFormer3DLifting"

    private static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
            return Bundle.module
        #else
            return Bundle(for: LearnedPose3DService.self)
        #endif
    }

    func isModelAvailable() -> Bool {
        if model != nil { return true }
        do {
            try loadModel()
            return true
        } catch {
            return false
        }
    }

    /// Returns configuration for the loaded model (sequence length, normalization).
    /// Must be called after `isModelAvailable()` confirms a model is loaded.
    func getModelConfig() -> Pose3DModelConfig {
        if loadedModelName == Self.primaryModelName {
            // MotionBERT: 81-frame checkpoint, min-dimension normalization (PRIMARY since 2026-02-28)
            Pose3DModelConfig(
                sequenceLength: 81,
                normalization: .motionBERT,
                modelName: Self.primaryModelName
            )
        } else {
            // MotionAGFormer-B: 243-frame checkpoint, resolution-based normalization (FALLBACK - broken)
            Pose3DModelConfig(
                sequenceLength: 243,
                normalization: .motionAGFormer,
                modelName: Self.fallbackModelName
            )
        }
    }

    func loadModel() throws {
        if model != nil { return }

        // MotionBERT (DSTformer — pure attention, no GCN).
        // FP32 model (Mar 4, 2026): Golf-finetuned (18.0mm MPJPE, epoch 10).
        // FP16 mlprogram caused attention softmax underflow → all-zero output on ANE.
        // FP32 compute precision prevents this. Using .cpuAndGPU as primary target.
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuAndGPU
            config.allowLowPrecisionAccumulationOnGPU = false

            model = try CoreMLModelCache.loadModel(
                named: Self.primaryModelName,
                bundle: Self.resourceBundle,
                configuration: config,
                logger: FGLog.pipeline
            )
            loadedModelName = Self.primaryModelName
            FGLog.pipeline.info("Loaded primary 3D pose model: \(Self.primaryModelName) (CPU+GPU, FP32)")
            return
        } catch {
            FGLog.pipeline.info("Primary model \(Self.primaryModelName) not available, trying fallback")
        }

        // MotionAGFormer fallback DISABLED — outputs NaN/Inf on device due to GCN ANE
        // compilation failure. Loading it wastes 12 MB memory and always falls through
        // to geometric fallback anyway. Re-enable when model is re-exported or replaced.
        do {
            FGLog.pipeline
                .warning(
                    "No 3D pose lifting model available (tried \(Self.primaryModelName) and \(Self.fallbackModelName))"
                )
            throw Pose3DServiceError.processingFailed("No 3D pose lifting model found")
        }
    }

    /// Run inference on a 2D pose sequence.
    ///
    /// - Parameters:
    ///   - poses2D: Flattened input [frameCount × 17 × 3]
    ///   - frameCount: Number of actual frames
    ///   - sequenceLength: Model's expected input length (81)
    /// - Returns: Array of per-frame predictions, each [17 × 3] = 51 floats
    ///
    /// Includes per-chunk timeout (5s) to prevent pipeline hangs from broken model inference.
    /// If a chunk exceeds the timeout, logs a warning and returns partial predictions.
    func predict(
        poses2D: [Float],
        frameCount: Int,
        sequenceLength: Int
    ) throws -> [[Float]] {
        if model == nil {
            try loadModel()
        }

        guard let model else {
            throw Pose3DServiceError.processingFailed("3D pose model not loaded")
        }

        // Process in chunks of sequenceLength with overlap
        var allPredictions = [[Float]](repeating: [Float](repeating: 0, count: 51), count: frameCount)
        let stride = max(1, sequenceLength / 2) // 50% overlap
        // Increased from 5.0s to 10.0s for CPU+GPU inference (Mar 3, 2026).
        // MotionBERT (42.3M params, INT8) takes ~5.3s per 81-frame chunk on CPU+GPU.
        let chunkTimeoutSeconds = 10.0

        var chunkStart = 0
        while chunkStart < frameCount {
            // Allow cooperative cancellation between chunks
            try Task.checkCancellation()
            let chunkEnd = min(chunkStart + sequenceLength, frameCount)
            let chunkSize = chunkEnd - chunkStart

            // Build input array [1, sequenceLength, 17, 3]
            // dataPointer is safe for freshly-created MLMultiArrays — they are
            // always contiguous with standard row-major strides. Avoids ~12K
            // NSNumber allocations per chunk.
            let inputArray = try MLMultiArray(
                shape: [1, NSNumber(value: sequenceLength), 17, 3] as [NSNumber],
                dataType: .float32
            )

            // Fill with actual data using direct pointer access (10-50x faster than NSNumber subscripts).
            // Use reflection padding for frames beyond input: mirrors the sequence
            // back from the boundary instead of repeating the last frame (value-clamping).
            // This avoids a static "frozen" tail that confuses the temporal model.
            let inputPtr = inputArray.dataPointer.assumingMemoryBound(to: Float.self)
            for ti in 0 ..< sequenceLength {
                var srcFrame = chunkStart + ti
                if srcFrame >= frameCount {
                    // Reflect: e.g., for frameCount=50, frame 51→49, 52→48, etc.
                    srcFrame = max(0, 2 * (frameCount - 1) - srcFrame)
                }
                let dstBase = ti * 17 * 3
                for ji in 0 ..< 17 {
                    let srcOffset = (srcFrame * 17 + ji) * 3
                    let dstOffset = dstBase + ji * 3
                    if srcOffset + 2 < poses2D.count {
                        inputPtr[dstOffset] = poses2D[srcOffset]
                        inputPtr[dstOffset + 1] = poses2D[srcOffset + 1]
                        // Binarize confidence for model inference: MotionBERT/MotionAGFormer
                        // were trained on binary 0/1 visibility flags, not continuous values.
                        inputPtr[dstOffset + 2] = poses2D[srcOffset + 2] > 0 ? 1.0 : 0.0
                    }
                }
            }

            // Debug: Log input array stats for first chunk
            #if DEBUG
                if chunkStart == 0 {
                    var inputNonZero = 0
                    var inputSum: Float = 0
                    let debugFrames = min(5, sequenceLength)
                    for ti in 0 ..< debugFrames {
                        let base = ti * 17 * 3
                        for ji in 0 ..< 17 {
                            for c in 0 ..< 3 {
                                let val = inputPtr[base + ji * 3 + c]
                                if abs(val) > 0.001 { inputNonZero += 1 }
                                inputSum += abs(val)
                            }
                        }
                    }
                    FGLog.pipeline
                        .debug(
                            "🦴 MLMultiArray input check (first 5 frames): nonZero=\(inputNonZero)/255, sum=\(String(format: "%.2f", inputSum))"
                        )
                }
            #endif

            // Run inference with REAL timeout to prevent pipeline hangs.
            // model.prediction() is blocking — if ANE hangs, it never returns.
            // Dispatch to a separate queue and wait with a timeout semaphore.
            // NOTE: The hung prediction thread leaks on timeout — this is acceptable
            // because the alternative is the entire pipeline hanging forever at 83%.
            let chunkStartTime = CFAbsoluteTimeGetCurrent()
            let inputFeatures = try MLDictionaryFeatureProvider(
                dictionary: ["pose_2d": inputArray]
            )

            let semaphore = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var predictionResult: Result<any MLFeatureProvider, any Error>?

            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let output = try model.prediction(from: inputFeatures)
                    predictionResult = .success(output)
                } catch {
                    predictionResult = .failure(error)
                }
                semaphore.signal()
            }

            let waitResult = semaphore.wait(timeout: .now() + chunkTimeoutSeconds)
            if waitResult == .timedOut {
                let chunkIndex = chunkStart / stride
                let chunkElapsed = CFAbsoluteTimeGetCurrent() - chunkStartTime
                FGLog.pipeline.warning(
                    "⚠️ 3D pose chunk \(chunkIndex) timed out after \(String(format: "%.1f", chunkElapsed))s (limit: \(chunkTimeoutSeconds)s). Returning partial predictions."
                )
                break
            }

            let output: any MLFeatureProvider
            switch predictionResult {
            case let .success(result):
                output = result
            case let .failure(error):
                throw error
            case nil:
                throw Pose3DServiceError.processingFailed("3D pose inference returned nil")
            }

            let chunkElapsed = CFAbsoluteTimeGetCurrent() - chunkStartTime
            if chunkElapsed > chunkTimeoutSeconds * 0.8 {
                let chunkIndex = chunkStart / stride
                FGLog.pipeline.warning(
                    "⚠️ 3D pose chunk \(chunkIndex) took \(String(format: "%.1f", chunkElapsed))s (near timeout: \(chunkTimeoutSeconds)s)."
                )
            }

            // Extract output [1, sequenceLength, 17, 3]
            guard let outputArray = output.featureValue(for: "pose_3d")?.multiArrayValue else {
                throw Pose3DServiceError.processingFailed("Missing output tensor 'pose_3d'")
            }

            // Check output array stats — detect garbage (all-zero) output from broken INT8 model.
            // This check runs on the first chunk only. If the model produces all zeros,
            // skip remaining chunks immediately rather than wasting minutes on CPU-only inference.
            if chunkStart == 0 {
                let outPtr = outputArray.dataPointer.assumingMemoryBound(to: Float.self)
                let outStrides = outputArray.strides.map(\.intValue)
                var outputNonZero = 0
                var outputSum: Float = 0
                let debugFrames = min(5, sequenceLength)
                for ti in 0 ..< debugFrames {
                    for ji in 0 ..< 17 {
                        for c in 0 ..< 3 {
                            let val = outPtr[ti * outStrides[1] + ji * outStrides[2] + c]
                            if abs(val) > 0.001 { outputNonZero += 1 }
                            outputSum += abs(val)
                        }
                    }
                }
                FGLog.pipeline
                    .debug(
                        "🦴 MLMultiArray output check (first \(debugFrames) frames): nonZero=\(outputNonZero)/\(debugFrames * 51), sum=\(String(format: "%.2f", outputSum))"
                    )

                // If first chunk is all zeros, the model is broken (ANE execution failure).
                // Skip remaining chunks — they'll all be zeros too.
                if outputNonZero == 0 {
                    FGLog.pipeline.error(
                        "🦴 MotionBERT output is ALL ZEROS — model broken. Skipping 3D lifting."
                    )
                    throw Pose3DServiceError.processingFailed(
                        "3D pose model output is all zeros (ANE execution failure)."
                    )
                }
            }

            // Copy results for this chunk using direct pointer access.
            // Use strides from the output array to handle non-contiguous layouts safely.
            let outputPtr = outputArray.dataPointer.assumingMemoryBound(to: Float.self)
            let outStrides = outputArray.strides.map(\.intValue)
            for ti in 0 ..< chunkSize {
                let frameIdx = chunkStart + ti
                var framePrediction = [Float](repeating: 0, count: 51)
                let tiOffset = ti * outStrides[1]
                for ji in 0 ..< 17 {
                    let jiOffset = tiOffset + ji * outStrides[2]
                    framePrediction[ji * 3] = outputPtr[jiOffset]
                    framePrediction[ji * 3 + 1] = outputPtr[jiOffset + 1]
                    framePrediction[ji * 3 + 2] = outputPtr[jiOffset + 2]
                }

                // Sanitize NaN/Inf from model output. Broken ANE execution plans
                // (e.g., "MILCompilerForANE error") can produce NaN values that
                // crash JSONEncoder downstream ("Unable to encode Float.nan").
                var nanCount = 0
                for ci in 0 ..< 51 {
                    if framePrediction[ci].isNaN || framePrediction[ci].isInfinite {
                        framePrediction[ci] = 0
                        nanCount += 1
                    }
                }
                if nanCount > 0 {
                    FGLog.pipeline
                        .warning("3D model output: sanitized \(nanCount)/51 NaN/Inf values in frame \(frameIdx)")
                }

                // For overlapping regions, average with existing predictions
                if chunkStart > 0, ti < stride {
                    // Blend overlapping frames
                    let blendWeight = Float(ti) / Float(stride)
                    for ci in 0 ..< 51 {
                        allPredictions[frameIdx][ci] = allPredictions[frameIdx][ci] * (1 - blendWeight) +
                            framePrediction[ci] * blendWeight
                    }
                } else {
                    allPredictions[frameIdx] = framePrediction
                }
            }

            chunkStart += stride
        }

        return allPredictions
    }
}

// MARK: - Factory Extension

@available(iOS 18, macOS 14, watchOS 11, *)
extension Pose3DService where Self == LearnedPose3DService {
    /// Create learned 3D lifting service (MotionBERT primary, MotionAGFormer fallback)
    public static var learned: LearnedPose3DService {
        LearnedPose3DService()
    }
}
