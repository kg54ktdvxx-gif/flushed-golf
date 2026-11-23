// MARK: - PoseBasedPhaseEstimator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Estimates swing phase from skeleton pose using geometric analysis

import Foundation
import os

// MARK: - PoseBasedPhaseEstimator

/// Estimates golf swing phase from 2D pose keypoints using geometric analysis.
///
/// This estimator uses the spatial relationships between joints to determine
/// swing phase, which can be more reliable than image classification when
/// the pose detection is accurate.
///
/// # Algorithm Overview
/// 1. Calculate wrist position relative to shoulders (horizontal swing arc)
/// 2. Calculate wrist height relative to shoulders (vertical position)
/// 3. Estimate shoulder rotation from shoulder-hip alignment
/// 4. Combine features to classify phase
///
/// # Assumptions
/// - Camera is positioned down-the-line or face-on
/// - Golfer is right-handed (can be flipped for left-handed)
/// - Coordinates are normalized (0-1) with origin at top-left
public struct PoseBasedPhaseEstimator: Sendable {
    // MARK: - Configuration

    /// Minimum confidence for a keypoint to be used
    public let minKeypointConfidence: Float

    /// Whether the golfer is left-handed (flips the analysis)
    public let isLeftHanded: Bool

    // MARK: - Initialization

    public init(
        minKeypointConfidence: Float = 0.3,
        isLeftHanded: Bool = false
    ) {
        self.minKeypointConfidence = minKeypointConfidence
        self.isLeftHanded = isLeftHanded
    }

    // MARK: - Phase Estimation

    /// Estimate swing phase from keypoints
    ///
    /// - Parameter keypoints: The detected 2D pose keypoints
    /// - Returns: Estimated phase with confidence, or nil if insufficient keypoints
    public func estimatePhase(from keypoints: FrameKeypoints) -> PhaseEstimate? {
        guard keypoints.keypoints.count >= 17 else { return nil }

        // Extract key joints with confidence check
        guard let features = extractFeatures(from: keypoints) else {
            return nil
        }

        // Classify phase based on features
        return classifyPhase(features: features)
    }

    /// Estimate phases for a sequence of frames with smoothing
    ///
    /// - Parameters:
    ///   - keypointsSequence: Array of keypoints for each frame
    ///   - smoothingWindow: Window size for temporal smoothing
    /// - Returns: Array of phase estimates
    public func estimateSequence(
        from keypointsSequence: [FrameKeypoints],
        smoothingWindow: Int = 5
    ) -> [PhaseEstimate] {
        // First pass: estimate each frame with velocity from previous frame
        var previousFeatures: SwingFeatures?
        let rawEstimates: [PhaseEstimate?] = keypointsSequence.map { kp in
            let features = extractFeatures(from: kp, previousFeatures: previousFeatures)
            if let features {
                previousFeatures = features
                return classifyPhase(features: features)
            }
            return nil
        }

        // Second pass: apply temporal smoothing
        let halfWindow = smoothingWindow / 2
        var smoothedEstimates: [PhaseEstimate] = []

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
                smoothedEstimates.append(PhaseEstimate(
                    phase: majorityPhase,
                    confidence: min(1.0, avgConfidence),
                    features: rawEstimates[i]?.features
                ))
            } else if let original = rawEstimates[i] {
                smoothedEstimates.append(original)
            } else {
                // No estimate available - use previous or default
                if let last = smoothedEstimates.last {
                    smoothedEstimates.append(PhaseEstimate(
                        phase: last.phase,
                        confidence: last.confidence * 0.8,
                        features: nil
                    ))
                } else {
                    smoothedEstimates.append(PhaseEstimate(
                        phase: .address,
                        confidence: 0.3,
                        features: nil
                    ))
                }
            }
        }

        // Third pass: enforce temporal consistency (phases should flow in order)
        return enforceTemporalConsistency(smoothedEstimates)
    }

    // MARK: - Feature Extraction

    private struct SwingFeatures {
        /// Horizontal position of hands relative to shoulder center (-1 to 1, negative = left/lead side)
        let handsHorizontalPosition: Float

        /// Vertical position of hands relative to shoulders (0 = at shoulders, positive = above)
        let handsVerticalPosition: Float

        /// Approximate shoulder rotation (0 = square, positive = backswing rotation)
        let shoulderRotation: Float

        /// Lead arm extension ratio (0 = fully bent, 1 = fully extended)
        let leadArmExtension: Float

        /// Trail arm extension ratio
        let trailArmExtension: Float

        /// Hands distance from body center (normalized)
        let handsDistanceFromBody: Float

        /// Frame-to-frame velocity of hands horizontal position (positive = moving to trail side)
        let handsHorizontalVelocity: Float

        /// Frame-to-frame velocity of hands vertical position (positive = moving upward)
        let handsVerticalVelocity: Float
    }

    private func extractFeatures(
        from keypoints: FrameKeypoints,
        previousFeatures: SwingFeatures? = nil
    ) -> SwingFeatures? {
        let kps = keypoints.keypoints
        guard kps.count >= 17 else { return nil }

        // Get key joints - adjust for handedness
        let leadShoulder = isLeftHanded ? kps[KeypointIndex.rightShoulder.rawValue] :
            kps[KeypointIndex.leftShoulder.rawValue]
        let trailShoulder = isLeftHanded ? kps[KeypointIndex.leftShoulder.rawValue] :
            kps[KeypointIndex.rightShoulder.rawValue]
        let leadElbow = isLeftHanded ? kps[KeypointIndex.rightElbow.rawValue] : kps[KeypointIndex.leftElbow.rawValue]
        let trailElbow = isLeftHanded ? kps[KeypointIndex.leftElbow.rawValue] : kps[KeypointIndex.rightElbow.rawValue]
        let leadWrist = isLeftHanded ? kps[KeypointIndex.rightWrist.rawValue] : kps[KeypointIndex.leftWrist.rawValue]
        let trailWrist = isLeftHanded ? kps[KeypointIndex.leftWrist.rawValue] : kps[KeypointIndex.rightWrist.rawValue]
        let leadHip = isLeftHanded ? kps[KeypointIndex.rightHip.rawValue] : kps[KeypointIndex.leftHip.rawValue]
        let trailHip = isLeftHanded ? kps[KeypointIndex.leftHip.rawValue] : kps[KeypointIndex.rightHip.rawValue]

        // Relaxed check - only require shoulders to calculate features
        let shouldersValid = leadShoulder.confidence >= minKeypointConfidence &&
            trailShoulder.confidence >= minKeypointConfidence
        guard shouldersValid else { return nil }

        // Calculate shoulder center
        let shoulderCenterX = (leadShoulder.x + trailShoulder.x) / 2
        let shoulderCenterY = (leadShoulder.y + trailShoulder.y) / 2

        // Calculate hands center - use wrists if available, otherwise use elbows as proxy
        var handsCenterX: Float
        var handsCenterY: Float

        let leadWristValid = leadWrist.confidence >= minKeypointConfidence
        let trailWristValid = trailWrist.confidence >= minKeypointConfidence
        let leadElbowValid = leadElbow.confidence >= minKeypointConfidence
        let trailElbowValid = trailElbow.confidence >= minKeypointConfidence

        if leadWristValid, trailWristValid {
            // Best case: both wrists detected
            handsCenterX = (leadWrist.x + trailWrist.x) / 2
            handsCenterY = (leadWrist.y + trailWrist.y) / 2
        } else if leadWristValid {
            // Only lead wrist - use it alone
            handsCenterX = leadWrist.x
            handsCenterY = leadWrist.y
        } else if trailWristValid {
            // Only trail wrist - use it alone
            handsCenterX = trailWrist.x
            handsCenterY = trailWrist.y
        } else if leadElbowValid, trailElbowValid {
            // Fallback to elbows (less accurate but better than nothing)
            // Estimate hand position as extended from elbows
            handsCenterX = (leadElbow.x + trailElbow.x) / 2
            handsCenterY = (leadElbow.y + trailElbow.y) / 2 + 0.05 // Slightly below elbows
        } else if leadElbowValid {
            handsCenterX = leadElbow.x
            handsCenterY = leadElbow.y + 0.05
        } else if trailElbowValid {
            handsCenterX = trailElbow.x
            handsCenterY = trailElbow.y + 0.05
        } else {
            // No arm data available - can't estimate hand position
            return nil
        }

        // Calculate normalization factor
        // Use shoulder width if available, otherwise use hip width, otherwise use default
        var normFactor = abs(trailShoulder.x - leadShoulder.x)
        if normFactor < 0.01 {
            // Shoulders appear vertically aligned (face-on view) - try hip width
            if leadHip.confidence >= minKeypointConfidence, trailHip.confidence >= minKeypointConfidence {
                normFactor = abs(trailHip.x - leadHip.x)
            }
        }
        if normFactor < 0.01 {
            // Still no good width - use shoulder Y distance (for face-on view)
            normFactor = abs(trailShoulder.y - leadShoulder.y)
        }
        if normFactor < 0.01 {
            // Last resort - use a default value (roughly 15% of frame)
            normFactor = 0.15
        }

        // Feature 1: Horizontal hand position relative to shoulders
        // Negative = hands on lead side (toward target), Positive = hands on trail side (backswing)
        let handsHorizontal = (handsCenterX - shoulderCenterX) / normFactor
        let adjustedHorizontal = isLeftHanded ? -handsHorizontal : handsHorizontal

        // Feature 2: Vertical hand position relative to shoulders
        // Positive = hands above shoulders (top of swing)
        // Note: In image coordinates, Y increases downward, so we flip
        let handsVertical = (shoulderCenterY - handsCenterY) / normFactor

        // Feature 3: Shoulder rotation estimate
        // Compare shoulder line angle to hip line angle
        var shoulderRotation: Float = 0
        if leadHip.confidence >= minKeypointConfidence, trailHip.confidence >= minKeypointConfidence {
            let shoulderAngle = atan2(trailShoulder.y - leadShoulder.y, trailShoulder.x - leadShoulder.x)
            let hipAngle = atan2(trailHip.y - leadHip.y, trailHip.x - leadHip.x)
            shoulderRotation = (shoulderAngle - hipAngle) * (180 / .pi) / 45 // Normalize to roughly -1 to 1
            if isLeftHanded { shoulderRotation = -shoulderRotation }
        }

        // Feature 4 & 5: Arm extension (using angle at elbow)
        let leadArmExtension = calculateArmExtension(
            shoulder: leadShoulder,
            elbow: leadElbow,
            wrist: leadWrist
        )
        let trailArmExtension = calculateArmExtension(
            shoulder: trailShoulder,
            elbow: trailElbow,
            wrist: trailWrist
        )

        // Feature 6: Hands distance from body
        let hipCenterX = (leadHip.x + trailHip.x) / 2
        let hipCenterY = (leadHip.y + trailHip.y) / 2
        let bodyCenterX = (shoulderCenterX + hipCenterX) / 2
        let bodyCenterY = (shoulderCenterY + hipCenterY) / 2
        let handsDistance = sqrtf(
            powf(handsCenterX - bodyCenterX, 2) +
                powf(handsCenterY - bodyCenterY, 2)
        ) / normFactor

        // Calculate velocity from previous frame features
        let hVelocity: Float
        let vVelocity: Float
        if let prev = previousFeatures {
            hVelocity = adjustedHorizontal - prev.handsHorizontalPosition
            vVelocity = handsVertical - prev.handsVerticalPosition
        } else {
            hVelocity = 0
            vVelocity = 0
        }

        return SwingFeatures(
            handsHorizontalPosition: adjustedHorizontal,
            handsVerticalPosition: handsVertical,
            shoulderRotation: shoulderRotation,
            leadArmExtension: leadArmExtension,
            trailArmExtension: trailArmExtension,
            handsDistanceFromBody: handsDistance,
            handsHorizontalVelocity: hVelocity,
            handsVerticalVelocity: vVelocity
        )
    }

    private func calculateArmExtension(
        shoulder: Keypoint2D,
        elbow: Keypoint2D,
        wrist: Keypoint2D
    ) -> Float {
        guard shoulder.confidence >= minKeypointConfidence,
              elbow.confidence >= minKeypointConfidence,
              wrist.confidence >= minKeypointConfidence else {
            return 0.5 // Default to mid-extension if joints not detected
        }

        // Calculate vectors
        let upperArmX = elbow.x - shoulder.x
        let upperArmY = elbow.y - shoulder.y
        let forearmX = wrist.x - elbow.x
        let forearmY = wrist.y - elbow.y

        // Calculate angle between vectors using dot product
        let dot = upperArmX * forearmX + upperArmY * forearmY
        let magUpper = sqrtf(upperArmX * upperArmX + upperArmY * upperArmY)
        let magFore = sqrtf(forearmX * forearmX + forearmY * forearmY)

        guard magUpper > 0.001, magFore > 0.001 else { return 0.5 }

        let cosAngle = dot / (magUpper * magFore)
        let angle = acosf(max(-1, min(1, cosAngle))) // Clamp to valid range

        // Convert angle to extension ratio (180° = fully extended = 1.0, 90° = bent = 0.5)
        return angle / .pi
    }

    // MARK: - Phase Classification

    private func classifyPhase(features: SwingFeatures) -> PhaseEstimate {
        // Decision tree based on swing mechanics
        // h: horizontal position (-1 = lead/target side, +1 = trail side)
        // v: vertical position (positive = above shoulders)
        // hv: horizontal velocity (positive = moving to trail side / backswing direction)
        // vv: vertical velocity (positive = moving upward)
        let h = features.handsHorizontalPosition
        let v = features.handsVerticalPosition
        let rot = features.shoulderRotation
        let dist = features.handsDistanceFromBody
        let leadExt = features.leadArmExtension
        _ = features.trailArmExtension // trailExt unused
        let hv = features.handsHorizontalVelocity
        let vv = features.handsVerticalVelocity

        var phase: SwingPhase
        var confidence: Float

        // Use velocity to determine motion direction
        let movingToTrailSide = hv > 0.01 // Moving toward trail side (backswing)
        let movingToLeadSide = hv < -0.01 // Moving toward lead side (downswing/follow-through)
        let movingUpward = vv > 0.01 // Hands rising
        let movingDownward = vv < -0.01 // Hands dropping

        // Detect if this is likely a DTL (Down-the-Line) view
        // In DTL view, horizontal movement is minimal because backswing moves hands away from camera
        // We detect this by checking if horizontal range is very small relative to vertical range
        let isLikelyDTL = abs(h) < 0.15 && abs(v) > 0.1

        // More nuanced classification with overlapping conditions
        // Priority order matters - check most specific conditions first

        // DTL views have different movement axes — use dedicated classifier
        if isLikelyDTL {
            return classifyPhaseDTL(
                h: h, v: v, rot: rot, dist: dist,
                hv: hv, vv: vv,
                movingToTrailSide: movingToTrailSide,
                movingUpward: movingUpward,
                movingDownward: movingDownward
            )
        }

        // === STANDARD (Face-On) CLASSIFICATION ===
        // 1. TOP OF BACKSWING - hands high OR hands just stopped rising on trail side
        if v > 0.4, h > 0.0 {
            // High hands on trail side = TOP or late backswing
            if v > 0.6 || (v > 0.4 && h > 0.3) {
                phase = .top
                confidence = 0.5 + min(0.4, v * 0.5)
            } else {
                phase = .midBackswing
                confidence = 0.5 + min(0.3, v * 0.4)
            }
        }
        // 1b. TOP - hands on trail side and velocity transitioning (was going up, now slowing/stopping)
        else if h > 0.0, v > 0.15, !movingUpward, !movingToTrailSide {
            phase = .top
            confidence = 0.5 + min(0.3, v * 0.3)
        }
        // 2. FINISH - hands high on lead side, body rotated through
        else if h < -0.5, v > 0.4 {
            phase = .finish
            confidence = 0.6 + min(0.3, (-h - 0.3) * 0.3 + (v - 0.3) * 0.3)
        }
        // 3. FOLLOW THROUGH - hands on lead side, mid-height
        else if h < -0.3, v > 0.0 {
            if v > 0.3 {
                phase = .followThrough
                confidence = 0.5 + min(0.3, -h * 0.3)
            } else {
                phase = .followThrough
                confidence = 0.4 + min(0.2, -h * 0.2)
            }
        }
        // 3b. ADDRESS (early catch) — hands near center, low, with minimal velocity.
        // Must come BEFORE toeUp/midBackswing checks because at address, hands can be
        // slightly trail-side (h > 0.1) which would otherwise match toeUp conditions.
        // The velocity checks distinguish truly static address from early takeaway.
        else if abs(h) < 0.2, v < 0.15, v > -0.2, abs(hv) < 0.015, abs(vv) < 0.015 {
            phase = .address
            confidence = 0.6 + (1 - abs(h)) * 0.2
        }
        // 4. MID BACKSWING - hands on trail side AND actively moving upward/to trail side
        else if h > 0.1, v > -0.1, movingUpward || movingToTrailSide {
            if v > 0.2 || (movingUpward && h > 0.15) {
                phase = .midBackswing
                confidence = 0.5 + min(0.3, h * 0.3 + max(0, vv) * 2.0)
            } else {
                phase = .toeUp
                confidence = 0.4 + min(0.3, h * 0.3 + max(0, hv) * 2.0)
            }
        }
        // 5. MID DOWNSWING - hands dropping from elevated position OR moving rapidly to lead side
        else if movingDownward || movingToLeadSide, v > 0.0, h > -0.3 {
            if v > 0.3 {
                // High position + dropping = early downswing
                phase = .midDownswing
                confidence = 0.5 + min(0.3, abs(vv) * 2.0)
            } else if movingToLeadSide, v > 0.05 {
                // Moving toward target from moderate height = mid downswing
                phase = .midDownswing
                confidence = 0.4 + min(0.3, abs(hv) * 2.0)
            } else {
                // Approaching impact zone
                phase = .midDownswing
                confidence = 0.4
            }
        }
        // 6. TOE UP - hands slightly on trail side, near shoulder level, NOT moving significantly
        else if h > 0.1, v > -0.1, v < 0.3, !movingUpward, !movingToTrailSide {
            phase = .toeUp
            confidence = 0.4 + min(0.3, h * 0.4)
        }
        // 7. IMPACT - hands near center, arms extended, hands low
        else if abs(h) < 0.25, v < 0.15, v > -0.4 {
            // Check arm extension for impact vs address
            // Also use velocity: impact has fast lead-side motion, address is static
            if leadExt > 0.6 || dist > 0.7 || (movingToLeadSide && abs(hv) > 0.02) {
                phase = .impact
                confidence = 0.5 + leadExt * 0.2 + min(0.1, abs(hv) * 2.0)
            } else {
                phase = .address
                confidence = 0.5 + (1 - abs(h)) * 0.2
            }
        }
        // 8. ADDRESS - default for centered, low hand positions with no significant motion
        else if abs(h) < 0.3, v < 0.2 {
            phase = .address
            confidence = 0.5 + (1 - abs(h)) * 0.2
        }
        // 9. Fallbacks using velocity to disambiguate
        else {
            (phase, confidence) = classifyPhaseFallback(
                h: h, v: v,
                movingUpward: movingUpward, movingDownward: movingDownward,
                movingToTrailSide: movingToTrailSide, movingToLeadSide: movingToLeadSide
            )
        }

        return PhaseEstimate(
            phase: phase,
            confidence: confidence,
            features: FeatureSnapshot(
                handsHorizontal: h,
                handsVertical: v,
                shoulderRotation: rot,
                handsDistance: dist
            )
        )
    }

    // MARK: - DTL Phase Classification

    /// Fallback classification when no primary condition matches.
    /// Uses horizontal position and velocity to disambiguate ambiguous poses.
    // swiftlint:disable:next function_parameter_count
    private func classifyPhaseFallback(
        h: Float, v: Float,
        movingUpward: Bool, movingDownward: Bool,
        movingToTrailSide: Bool, movingToLeadSide: Bool
    ) -> (SwingPhase, Float) {
        if h > 0.15 {
            // Trail side
            let phase: SwingPhase = if movingUpward || movingToTrailSide {
                v > 0.1 ? .midBackswing : .toeUp
            } else if movingDownward || movingToLeadSide {
                .midDownswing
            } else {
                v > 0.2 ? .midBackswing : .toeUp
            }
            return (phase, 0.35)
        } else if h < -0.15 {
            // Lead side = follow-through territory
            let phase: SwingPhase = if v > 0.2 {
                .followThrough
            } else if movingToLeadSide {
                .followThrough
            } else {
                .impact
            }
            return (phase, 0.35)
        } else {
            // Centered = address/impact/downswing
            let phase: SwingPhase = if movingDownward, v > 0.1 {
                .midDownswing
            } else if v > 0.15 {
                .midDownswing
            } else {
                .address
            }
            return (phase, 0.3)
        }
    }

    /// Classifies swing phase for Down-the-Line camera views.
    /// DTL views show minimal horizontal movement (backswing moves hands away from camera),
    /// so classification relies primarily on vertical hand position and velocity.
    // swiftlint:disable:next function_parameter_count
    private func classifyPhaseDTL(
        h: Float, v: Float, rot: Float, dist: Float,
        hv: Float, vv: Float,
        movingToTrailSide: Bool,
        movingUpward: Bool,
        movingDownward: Bool
    ) -> PhaseEstimate {
        let phase: SwingPhase
        let confidence: Float

        // TOP: Hands at highest point with minimal upward velocity
        if v > 0.5, !movingUpward {
            phase = .top
            confidence = 0.5 + min(0.4, v * 0.4)
        }
        // BACKSWING: Hands rising OR already high but still moving up
        else if movingUpward, v > 0.0 {
            if v > 0.35 {
                phase = .midBackswing
                confidence = 0.5 + min(0.3, v * 0.3 + vv * 2.0)
            } else if v > 0.1 {
                phase = .toeUp
                confidence = 0.4 + min(0.3, vv * 3.0)
            } else {
                phase = .toeUp
                confidence = 0.35 + min(0.2, vv * 2.0)
            }
        }
        // DOWNSWING: Hands dropping rapidly from elevated position
        else if movingDownward, v > 0.1 {
            phase = .midDownswing
            confidence = 0.5 + min(0.3, abs(vv) * 3.0)
        }
        // IMPACT: Hands low AND velocity stabilizing near bottom of swing arc.
        // FIX: Operator precedence bug — `abs(vv) < 0.02 || movingDownward` meant movingDownward
        // alone (without checking v) triggered IMPACT. Use && so BOTH conditions must hold.
        // Also relaxed vv threshold from 0.02 to 0.03 for DTL micro-motions.
        else if v < 0.15, v > -0.3, abs(vv) < 0.03 && movingDownward {
            phase = .impact
            confidence = 0.4 + min(0.2, (0.15 - v) * 0.5)
        }
        // FOLLOW-THROUGH: Hands rising again after being low
        else if v > 0.0, movingUpward, !movingToTrailSide {
            phase = .followThrough
            confidence = 0.4 + min(0.3, v * 0.3 + vv * 2.0)
        }
        // FINISH: Hands high again, velocity settling
        else if v > 0.3, !movingUpward, !movingDownward {
            phase = .finish
            confidence = 0.5 + min(0.3, v * 0.3)
        }
        // ADDRESS: Hands low with no significant motion
        // FIX: Relaxed thresholds from 0.01 to 0.03 — at setup, natural micro-motions
        // produce vv/hv ≈ ±0.02-0.05. Old 0.01 threshold was 2-5x too strict.
        else if v < 0.15, abs(vv) < 0.03, abs(hv) < 0.03 {
            phase = .address
            confidence = 0.5 + (0.15 - abs(v)) * 0.3
        }
        // Fallback for DTL
        else {
            if v > 0.3 {
                phase = movingUpward ? .midBackswing : (movingDownward ? .midDownswing : .top)
            } else if v > 0.0 {
                // FIX: Hands above shoulders can NEVER be impact — that's geometric nonsense.
                // Changed from .impact to .followThrough for high-hands + downward motion.
                phase = movingUpward ? .toeUp : (movingDownward ? .followThrough : .top)
            } else {
                phase = .address
            }
            confidence = 0.3
        }

        return PhaseEstimate(
            phase: phase,
            confidence: confidence,
            features: FeatureSnapshot(
                handsHorizontal: h,
                handsVertical: v,
                shoulderRotation: rot,
                handsDistance: dist
            )
        )
    }

    /// Debug: Log feature values for a sequence of keypoints
    public func debugFeatures(from keypointsSequence: [FrameKeypoints]) {
        FGLog.phase.debug("\(String(repeating: "-", count: 60))")

        for (i, kp) in keypointsSequence.enumerated() {
            if let features = extractFeatures(from: kp) {
                let estimate = classifyPhase(features: features)
                FGLog.phase
                    .debug(
                        "\(String(format: "%5d | %+.3f    | %+.3f   | %+.2f | %.2f | %@", i, features.handsHorizontalPosition, features.handsVerticalPosition, features.shoulderRotation, features.handsDistanceFromBody, estimate.phase.displayName))"
                    )
            } else {
                let kps = kp.keypoints
                if kps.count < 17 {
                    FGLog.phase.debug("\(String(format: "%5d | --- only %d keypoints ---", i, kps.count))")
                } else {
                    let lsc = kps[KeypointIndex.leftShoulder.rawValue].confidence
                    let rsc = kps[KeypointIndex.rightShoulder.rawValue].confidence
                    FGLog.phase
                        .debug(
                            "\(String(format: "%5d | --- shoulders: L=%.2f R=%.2f (need %.2f) ---", i, lsc, rsc, minKeypointConfidence))"
                        )
                }
            }
        }
    }

    // MARK: - Temporal Consistency

    private func enforceTemporalConsistency(_ estimates: [PhaseEstimate]) -> [PhaseEstimate] {
        guard estimates.count > 2 else { return estimates }

        var result = estimates

        // Define valid phase transitions
        _ = [
            SwingPhase.address, .toeUp, .midBackswing, .top,
            .midDownswing, .impact, .followThrough, .finish
        ] // phaseOrder unused

        // Find the dominant direction (are we in backswing or downswing?)
        var backswingFrames = 0
        var downswingFrames = 0
        for est in estimates {
            if est.phase.isBackswing { backswingFrames += 1 }
            if est.phase.isDownswing || est.phase == .followThrough || est.phase == .finish {
                downswingFrames += 1
            }
        }

        // If mostly downswing, don't allow backswing phases after impact
        // This prevents jitter from causing phase reversals
        var passedImpact = false
        for i in 0 ..< result.count {
            if result[i].phase == .impact || result[i].phase == .followThrough {
                passedImpact = true
            }
            if passedImpact, result[i].phase.isBackswing {
                // Replace backswing phase with follow-through post-impact
                result[i] = PhaseEstimate(
                    phase: .followThrough,
                    confidence: result[i].confidence * 0.8,
                    features: result[i].features
                )
            }
        }

        return result
    }
}

// MARK: - PhaseEstimate

/// Result of pose-based phase estimation
public struct PhaseEstimate: Sendable {
    /// Estimated swing phase
    public let phase: SwingPhase

    /// Confidence in the estimate (0-1)
    public let confidence: Float

    /// Feature snapshot used for estimation (for debugging)
    public let features: FeatureSnapshot?

    public init(phase: SwingPhase, confidence: Float, features: FeatureSnapshot?) {
        self.phase = phase
        self.confidence = confidence
        self.features = features
    }
}

// MARK: - FeatureSnapshot

/// Snapshot of extracted features for debugging
public struct FeatureSnapshot: Sendable {
    public let handsHorizontal: Float
    public let handsVertical: Float
    public let shoulderRotation: Float
    public let handsDistance: Float
}
