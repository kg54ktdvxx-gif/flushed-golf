// MARK: - Pose3DBasedPhaseEstimator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Estimates swing phase from 3D pose using biomechanical rotation angles

import Foundation
import os
import simd
import Vision

// MARK: - Pose3DBasedPhaseEstimator

/// Estimates golf swing phase from 3D pose using biomechanical rotation angles.
///
/// This estimator uses Apple Vision's 3D pose detection (VNDetectHumanBodyPose3DRequest)
/// to get camera-angle-independent rotation measurements, providing more reliable
/// phase classification regardless of whether the camera is face-on or down-the-line.
///
/// # Key Advantages over 2D
/// - **Shoulder rotation**: Actual rotation angle in degrees, not projected position
/// - **Hip rotation**: True hip turn angle
/// - **X-Factor**: Shoulder minus hip rotation (key power metric)
/// - **Spine angles**: Tilt and side bend for posture analysis
///
/// # Phase Classification Using 3D Biomechanics
/// | Phase | Shoulder Rot | Hip Rot | X-Factor | Hand Height |
/// |-------|-------------|---------|----------|-------------|
/// | Address | ~0° | ~0° | ~0° | Low |
/// | Backswing | 45-90° | 30-45° | 20-45° | Rising |
/// | Top | 80-110° | 40-55° | 35-50° | Highest |
/// | Downswing | 40-0° | 20-0° | Decreasing | Dropping |
/// | Impact | ~0° (square) | ~10° open | ~10° | Low |
/// | Follow-Through | -20 to -50° | -30 to -60° | Increasing | Rising |
/// | Finish | -60 to -90° | -60 to -90° | ~30° | High |
///
/// Research: Based on TPI (Titleist Performance Institute) professional averages
@available(iOS 17, macOS 14, *)
public struct Pose3DBasedPhaseEstimator: Sendable {
    // MARK: - Configuration

    /// Minimum confidence for 3D reconstruction
    public let minReconstructionConfidence: Float

    /// Whether the golfer is left-handed (flips rotation interpretation)
    public let isLeftHanded: Bool

    // MARK: - Initialization

    public init(
        minReconstructionConfidence: Float = 0.3,
        isLeftHanded: Bool = false
    ) {
        self.minReconstructionConfidence = minReconstructionConfidence
        self.isLeftHanded = isLeftHanded
    }

    // MARK: - Phase Estimation from VNHumanBodyPose3DObservation

    /// Estimate swing phase from 3D pose observation
    ///
    /// - Parameters:
    ///   - observation: 3D pose observation from Vision framework
    ///   - frameIndex: Frame index for result
    ///   - timestamp: Timestamp for result
    /// - Returns: Phase estimate with confidence, or nil if detection fails
    public func estimatePhase(
        from observation: VNHumanBodyPose3DObservation,
        frameIndex: Int = 0,
        timestamp: TimeInterval = 0
    ) -> Phase3DEstimate? {
        // Extract 3D features from observation
        guard let features = extractFeatures(from: observation) else {
            return nil
        }

        // Classify phase based on 3D biomechanics
        return classifyPhase(features: features)
    }

    /// Estimate phases for a sequence with temporal smoothing
    ///
    /// - Parameters:
    ///   - observations: Array of 3D pose observations
    ///   - smoothingWindow: Window size for temporal smoothing
    /// - Returns: Array of phase estimates
    public func estimateSequence(
        from observations: [VNHumanBodyPose3DObservation?],
        smoothingWindow: Int = 5
    ) -> [Phase3DEstimate] {
        // First pass: estimate each frame independently
        let rawEstimates = observations.enumerated().map { index, obs -> Phase3DEstimate? in
            guard let observation = obs else { return nil }
            return estimatePhase(from: observation, frameIndex: index)
        }

        // Second pass: temporal smoothing
        let halfWindow = smoothingWindow / 2
        var smoothedEstimates: [Phase3DEstimate] = []

        for i in 0 ..< rawEstimates.count {
            let startIdx = max(0, i - halfWindow)
            let endIdx = min(rawEstimates.count - 1, i + halfWindow)

            // Collect votes from window
            var phaseVotes: [SwingPhase: Float] = [:]
            for j in startIdx ... endIdx {
                if let estimate = rawEstimates[j] {
                    let weight = estimate.confidence
                    phaseVotes[estimate.phase] = (phaseVotes[estimate.phase] ?? 0) + weight
                }
            }

            // Find majority phase
            if let (majorityPhase, totalVotes) = phaseVotes.max(by: { $0.value < $1.value }) {
                let avgConfidence = totalVotes / Float(endIdx - startIdx + 1)
                smoothedEstimates.append(Phase3DEstimate(
                    phase: majorityPhase,
                    confidence: min(1.0, avgConfidence),
                    features: rawEstimates[i]?.features
                ))
            } else if let original = rawEstimates[i] {
                smoothedEstimates.append(original)
            } else {
                // No estimate - use previous or default
                if let last = smoothedEstimates.last {
                    smoothedEstimates.append(Phase3DEstimate(
                        phase: last.phase,
                        confidence: last.confidence * 0.8,
                        features: nil
                    ))
                } else {
                    smoothedEstimates.append(Phase3DEstimate(
                        phase: .address,
                        confidence: 0.3,
                        features: nil
                    ))
                }
            }
        }

        // Third pass: enforce temporal consistency
        return enforceTemporalConsistency(smoothedEstimates)
    }

    // MARK: - Feature Extraction

    /// 3D biomechanical features for phase classification
    public struct Swing3DFeatures: Sendable {
        /// Shoulder rotation in degrees (positive = backswing/closed, negative = open)
        public let shoulderRotation: Float

        /// Hip rotation in degrees (same convention)
        public let hipRotation: Float

        /// X-Factor (shoulder - hip rotation)
        public let xFactor: Float

        /// Spine tilt from vertical in degrees
        public let spineTilt: Float

        /// Wrist height relative to shoulder (normalized)
        public let wristHeight: Float

        /// Wrist horizontal position relative to shoulder center (normalized)
        public let wristHorizontal: Float

        /// Speed of hand movement (if velocity available)
        public let handSpeed: Float?
    }

    /// Extract translation (position) from a 4x4 transformation matrix
    private func positionFrom(_ matrix: simd_float4x4) -> simd_float3 {
        // Translation is in the last column (column 3)
        simd_float3(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
    }

    /// Normalize angle to range [-180, 180]
    private func normalizeAngle(_ angle: Float) -> Float {
        var normalized = angle
        while normalized > 180 {
            normalized -= 360
        }
        while normalized < -180 {
            normalized += 360
        }
        return normalized
    }

    /// Calculate the signed angular difference between two angles, handling wraparound
    private func angularDifference(_ angle1: Float, _ angle2: Float) -> Float {
        normalizeAngle(angle1 - angle2)
    }

    private func extractFeatures(from observation: VNHumanBodyPose3DObservation) -> Swing3DFeatures? {
        do {
            // Get key joint positions as transformation matrices
            let leftShoulderMatrix = try observation.recognizedPoint(.leftShoulder)
            let rightShoulderMatrix = try observation.recognizedPoint(.rightShoulder)
            let leftHipMatrix = try observation.recognizedPoint(.leftHip)
            let rightHipMatrix = try observation.recognizedPoint(.rightHip)
            let leftWristMatrix = try observation.recognizedPoint(.leftWrist)
            let rightWristMatrix = try observation.recognizedPoint(.rightWrist)

            // Extract positions from transformation matrices
            let leftShoulder = positionFrom(leftShoulderMatrix.localPosition)
            let rightShoulder = positionFrom(rightShoulderMatrix.localPosition)
            let leftHip = positionFrom(leftHipMatrix.localPosition)
            let rightHip = positionFrom(rightHipMatrix.localPosition)
            let leftWrist = positionFrom(leftWristMatrix.localPosition)
            let rightWrist = positionFrom(rightWristMatrix.localPosition)

            // Calculate shoulder rotation (angle of shoulder line to target line)
            // Vision 3D uses: X = right, Y = up, Z = toward camera
            // For golf rotation, we measure rotation in the horizontal (XZ) plane
            // A golfer facing the camera has shoulder line along X axis
            let shoulderVec = rightShoulder - leftShoulder

            // Project onto ground plane (XZ) - measure angle from X axis
            // atan2(z, x) gives angle where 0° = facing camera, positive = turning away (backswing)
            let shoulderAngleRaw = atan2(shoulderVec.z, shoulderVec.x) * (180.0 / .pi)

            // Calculate hip rotation similarly
            let hipVec = rightHip - leftHip
            let hipAngleRaw = atan2(hipVec.z, hipVec.x) * (180.0 / .pi)

            // The raw angles represent the absolute orientation
            // For a right-handed golfer facing camera (down-the-line view):
            // - At address: shoulders and hips roughly perpendicular to camera (angle ~0° or ~180°)
            // - Backswing: shoulders rotate closed (positive rotation from address)
            // - Follow-through: shoulders rotate open (negative rotation from address)

            // Normalize to [-180, 180]
            let shoulderAngleNorm = normalizeAngle(shoulderAngleRaw)
            let hipAngleNorm = normalizeAngle(hipAngleRaw)

            // The issue: when facing camera, shoulder line is along X, so angle is ~0° or ~180°
            // We need to measure rotation RELATIVE to a neutral stance
            // Use hip angle as reference (hips move less than shoulders in golf)
            // Shoulder rotation relative to hips = how much shoulders have turned past hips

            // X-Factor: shoulder rotation minus hip rotation (with proper wraparound handling)
            var xFactor = angularDifference(shoulderAngleNorm, hipAngleNorm)

            // For phase detection, we want:
            // - Positive X-Factor = shoulders more closed than hips (backswing/top)
            // - Negative X-Factor = shoulders more open than hips (follow-through)
            // But we also need absolute shoulder rotation for phase classification

            // Estimate "neutral" orientation: assume golfer roughly faces camera
            // Neutral shoulder angle would be ~0° (shoulders along X axis) or ~180°
            // Detect which quadrant we're in and normalize accordingly

            // If shoulder angle is near ±180°, the golfer is facing away from camera
            // If near 0°, facing toward camera
            // Adjust reference so that address position = ~0° rotation

            var shoulderRotation: Float
            var hipRotation: Float

            if abs(shoulderAngleNorm) > 90 {
                // Shoulders pointing mostly along +/- Z (facing camera or away)
                // This is the typical DTL (down-the-line) or face-on view
                // Normalize so that facing camera = 0°
                shoulderRotation = normalizeAngle(shoulderAngleNorm - (shoulderAngleNorm > 0 ? 180 : -180))
                hipRotation = normalizeAngle(hipAngleNorm - (hipAngleNorm > 0 ? 180 : -180))
            } else {
                // Shoulders mostly along X axis
                shoulderRotation = shoulderAngleNorm
                hipRotation = hipAngleNorm
            }

            // Recalculate X-Factor with corrected angles
            // X-Factor is the separation between shoulders and hips (always positive)
            xFactor = abs(angularDifference(shoulderRotation, hipRotation))

            // Adjust for handedness (flip signs for left-handed golfers)
            if isLeftHanded {
                shoulderRotation = -shoulderRotation
                hipRotation = -hipRotation
                // X-Factor stays positive (it's a magnitude)
            }

            // Calculate spine tilt
            let midShoulder = (leftShoulder + rightShoulder) / 2
            let midHip = (leftHip + rightHip) / 2
            let spineVec = simd_normalize(midShoulder - midHip)
            let vertical = simd_float3(0, 1, 0)
            let spineTilt = acos(simd_dot(spineVec, vertical)) * (180.0 / .pi)

            // Calculate wrist positions relative to body
            let leadWrist = isLeftHanded ? rightWrist : leftWrist
            let trailWrist = isLeftHanded ? leftWrist : rightWrist

            let wristCenter = (leadWrist + trailWrist) / 2

            // Wrist height relative to shoulders (positive = above)
            let wristHeight = (wristCenter.y - midShoulder.y) / 0.5 // Normalize by ~half body height

            // Wrist horizontal position (positive = trail side/backswing)
            let shoulderWidth = simd_length(shoulderVec)
            let shoulderCenter = midShoulder
            var wristHorizontal = (wristCenter.x - shoulderCenter.x) / (shoulderWidth > 0 ? shoulderWidth : 0.4)
            if isLeftHanded { wristHorizontal = -wristHorizontal }

            return Swing3DFeatures(
                shoulderRotation: shoulderRotation,
                hipRotation: hipRotation,
                xFactor: xFactor,
                spineTilt: spineTilt,
                wristHeight: wristHeight,
                wristHorizontal: wristHorizontal,
                handSpeed: nil // Would need velocity data
            )
        } catch {
            return nil
        }
    }

    // MARK: - Phase Classification

    private func classifyPhase(features: Swing3DFeatures) -> Phase3DEstimate {
        let sr = features.shoulderRotation // Shoulder rotation in degrees
        let hr = features.hipRotation // Hip rotation in degrees
        let xf = features.xFactor // X-Factor
        let wh = features.wristHeight // Wrist height (normalized)
        let wx = features.wristHorizontal // Wrist horizontal (normalized)

        var phase: SwingPhase
        var confidence: Float

        // Classification based on TPI biomechanics research
        // Shoulder rotation ranges for right-handed golfer:
        // - Address: ~0° (square to target)
        // - Top of backswing: 80-110° (closed)
        // - Impact: ~0° (returning to square)
        // - Finish: -60 to -90° (open, facing target)

        // 1. TOP OF BACKSWING - Maximum shoulder rotation, high X-factor
        if sr > 60, xf > 25, wh > 0.2 {
            phase = .top
            confidence = 0.5 + min(0.4, (sr - 60) / 100 + xf / 100)
        }
        // 2. MID BACKSWING - Shoulders turning, hands rising
        else if sr > 30, sr <= 60, wh > 0 {
            phase = .midBackswing
            confidence = 0.5 + min(0.3, (sr - 30) / 60)
        }
        // 3. TOE UP (early backswing) - Slight rotation, hands starting to move
        else if sr > 10, sr <= 30, wx > 0.1 {
            phase = .toeUp
            confidence = 0.5 + min(0.3, sr / 40)
        }
        // 4. MID DOWNSWING - Shoulders unwinding, hands dropping
        else if sr > 15, sr < 50, xf > 10, wh > 0.1, wh < 0.6 {
            // Need to distinguish from backswing - check if X-factor is decreasing
            // For now, use hand position as indicator
            if wx < 0.2, wx > -0.2 {
                phase = .midDownswing
                confidence = 0.4 + min(0.3, xf / 50)
            } else {
                phase = .midBackswing
                confidence = 0.4
            }
        }
        // 5. IMPACT - Shoulders nearly square, arms extended, hands low
        else if abs(sr) < 20, wh < 0.2, wh > -0.3 {
            if abs(wx) < 0.3 {
                phase = .impact
                confidence = 0.5 + min(0.3, (1 - abs(sr) / 20) * 0.3)
            } else if wx < -0.2 {
                phase = .followThrough
                confidence = 0.4
            } else {
                phase = .address
                confidence = 0.4
            }
        }
        // 6. FOLLOW THROUGH - Shoulders opening, hands rising on lead side
        else if sr < -10, sr > -50, wh > 0 {
            phase = .followThrough
            confidence = 0.5 + min(0.3, (-sr - 10) / 80)
        }
        // 7. FINISH - Maximum open position, high hands
        else if sr < -40, wh > 0.3 {
            phase = .finish
            confidence = 0.5 + min(0.4, (-sr - 40) / 100 + wh / 2)
        }
        // 8. ADDRESS - Default for centered, neutral positions
        else if abs(sr) < 15, abs(hr) < 10, abs(wx) < 0.3 {
            phase = .address
            confidence = 0.5 + min(0.3, (1 - abs(sr) / 15) * 0.3)
        }
        // 9. Fallback classification
        else {
            if sr > 20 {
                phase = wh > 0.3 ? .midBackswing : .toeUp
                confidence = 0.35
            } else if sr < -20 {
                phase = wh > 0.3 ? .finish : .followThrough
                confidence = 0.35
            } else {
                phase = .address
                confidence = 0.3
            }
        }

        return Phase3DEstimate(
            phase: phase,
            confidence: confidence,
            features: features
        )
    }

    /// Debug: Log 3D feature values for observations
    public func debugFeatures(from observations: [VNHumanBodyPose3DObservation?]) {
        FGLog.phase.debug("\(String(repeating: "-", count: 75))")

        for (i, obs) in observations.enumerated() {
            if let observation = obs, let features = extractFeatures(from: observation) {
                let estimate = classifyPhase(features: features)
                FGLog.phase
                    .debug(
                        "\(String(format: "%5d | %+7.1f° | %+5.1f° | %6.1f° | %+5.2f | %+5.2f | %@", i, features.shoulderRotation, features.hipRotation, features.xFactor, features.wristHeight, features.wristHorizontal, estimate.phase.displayName))"
                    )
            } else {
                FGLog.phase.debug("\(String(format: "%5d | --- 3D pose not available ---", i))")
            }
        }
    }

    // MARK: - Temporal Consistency

    private func enforceTemporalConsistency(_ estimates: [Phase3DEstimate]) -> [Phase3DEstimate] {
        guard estimates.count > 2 else { return estimates }

        var result = estimates

        // Prevent backswing phases after clear impact/follow-through
        var passedImpact = false

        for i in 0 ..< result.count {
            if result[i].phase == .impact, result[i].confidence > 0.4 {
                passedImpact = true
            }
            if result[i].phase == .followThrough, result[i].confidence > 0.4 {
                passedImpact = true
            }

            // After confident impact, don't allow backswing phases
            if passedImpact, result[i].phase.isBackswing {
                result[i] = Phase3DEstimate(
                    phase: .followThrough,
                    confidence: result[i].confidence * 0.7,
                    features: result[i].features
                )
            }
        }

        return result
    }
}

// MARK: - Phase3DEstimate

/// Result of 3D pose-based phase estimation
public struct Phase3DEstimate: Sendable {
    /// Estimated swing phase
    public let phase: SwingPhase

    /// Confidence in the estimate (0-1)
    public let confidence: Float

    /// 3D features used for estimation (for debugging)
    public let features: Pose3DBasedPhaseEstimator.Swing3DFeatures?

    public init(
        phase: SwingPhase,
        confidence: Float,
        features: Pose3DBasedPhaseEstimator.Swing3DFeatures?
    ) {
        self.phase = phase
        self.confidence = confidence
        self.features = features
    }
}

// MARK: - VisionPose2DService Extension for 3D Phase Estimation

@available(iOS 18, macOS 15, *)
extension VisionPose2DService {
    /// Detect 3D poses for a batch of frames
    ///
    /// - Parameters:
    ///   - frames: Frames to process
    ///   - options: Processing options
    /// - Returns: Array of 3D pose observations (nil for frames that failed)
    public func detect3DPoses(
        frames: [FrameData],
        options: PoseEstimationOptions = PoseEstimationOptions()
    ) async throws -> [VNHumanBodyPose3DObservation?] {
        var results: [VNHumanBodyPose3DObservation?] = []
        results.reserveCapacity(frames.count)

        for frame in frames {
            do {
                let observation = try await detect3DPose(frame: frame, options: options)
                results.append(observation)
            } catch {
                results.append(nil)
            }
        }

        return results
    }
}
