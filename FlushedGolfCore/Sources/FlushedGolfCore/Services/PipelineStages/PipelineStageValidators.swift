// MARK: - PipelineStageValidators.swift

// FlushedGolfCore
// Per-stage output validation for the swing analysis pipeline.
// Each validator returns [PipelineWarning] for conditions that indicate
// degraded quality or potential bugs — catchable before results reach the UI.

import Foundation

enum PipelineStageValidators {
    // MARK: - Stage 0: Club Trail

    /// Validates club trail output after Stage 0 completes.
    /// Checks: acceptance rate, club head position bounds.
    static func validateClubTrail(
        frameMap: [Int: FrameData],
        sortedIndices: [Int]
    ) -> [PipelineWarning] {
        var warnings: [PipelineWarning] = []
        let stage = "club_trail_validation"

        // Count frames with club detections
        let clubFrames = sortedIndices.compactMap { frameMap[$0]?.club }
        let headFrames = clubFrames.compactMap(\.clubHead)

        // If we have detections but zero accepted heads, filter may be too aggressive
        if !clubFrames.isEmpty && headFrames.isEmpty {
            warnings.append(PipelineWarning(
                code: "CLUB_ZERO_HEADS",
                message: "All \(clubFrames.count) club detections had no club head component — PhysicsConstraintFilter may be too aggressive",
                stage: stage
            ))
        }

        // Validate club head positions are in [0, 1] normalized space
        for head in headFrames {
            let pos = head.center
            if pos.x < -0.05 || pos.x > 1.05 || pos.y < -0.05 || pos.y > 1.05 {
                warnings.append(PipelineWarning(
                    code: "CLUB_HEAD_OOB",
                    message: "Club head at (\(String(format: "%.2f", pos.x)), \(String(format: "%.2f", pos.y))) outside [0,1]",
                    stage: stage
                ))
                break // One warning is enough
            }
        }

        return warnings
    }

    // MARK: - Stage 1: Phase Refinement

    /// Validates phase detection output after Stage 1 completes.
    /// Checks: monotonicity, phase coverage, distribution sanity.
    static func validatePhaseRefinement(
        finalPhases: [SwingPhaseDetection]
    ) -> [PipelineWarning] {
        var warnings: [PipelineWarning] = []
        let stage = "phase_validation"

        guard !finalPhases.isEmpty else { return warnings }

        // Check: all non-background phases should be roughly monotonic
        // (address before top before impact before finish)
        var lastNonBgPhase: SwingPhase?
        var monotonicViolations = 0
        for detection in finalPhases {
            let phase = detection.phase
            if phase == .background { continue }
            if let last = lastNonBgPhase, phase.rawValue < last.rawValue {
                monotonicViolations += 1
            }
            lastNonBgPhase = phase
        }

        let totalNonBg = finalPhases.count(where: { $0.phase != .background })
        if totalNonBg > 0 {
            let violationRate = Float(monotonicViolations) / Float(totalNonBg)
            if violationRate > 0.3 {
                warnings.append(PipelineWarning(
                    code: "PHASE_NOT_MONOTONIC",
                    message: "\(Int(violationRate * 100))% of frames violate monotonic phase ordering — possible classification failure",
                    stage: stage
                ))
            }
        }

        // Check: single phase dominance (>90% one phase = suspicious)
        let phaseCounts = Dictionary(grouping: finalPhases, by: { $0.phase }).mapValues(\.count)
        if let (dominantPhase, dominantCount) = phaseCounts.max(by: { $0.value < $1.value }) {
            let dominanceRatio = Float(dominantCount) / Float(finalPhases.count)
            if dominanceRatio > 0.9 && dominantPhase != .background {
                warnings.append(PipelineWarning(
                    code: "PHASE_SINGLE_DOMINANT",
                    message: "\(dominantPhase.displayName) classified for \(Int(dominanceRatio * 100))% of frames — model may be stuck",
                    stage: stage
                ))
            }
        }

        // Check: key phases missing (address, top, impact should exist for a valid swing)
        let keyPhases: [SwingPhase] = [.address, .top, .impact]
        let presentPhases = Set(finalPhases.map(\.phase))
        let missingKey = keyPhases.filter { !presentPhases.contains($0) }
        if !missingKey.isEmpty && totalNonBg > 10 {
            warnings.append(PipelineWarning(
                code: "PHASE_KEY_MISSING",
                message: "Missing key phases: \(missingKey.map(\.displayName).joined(separator: ", ")) — swing may not be fully detected",
                stage: stage
            ))
        }

        return warnings
    }

    // MARK: - Stages 2+3: Biomechanics

    /// Validates biomechanics output after Stages 2+3 complete.
    /// Checks: 3D pose non-zero, metrics angle ranges, DTL suppression.
    static func validateBiomechanics(
        bioResult: BiomechanicsStageResult,
        frameMap: [Int: FrameData],
        sortedIndices: [Int]
    ) -> [PipelineWarning] {
        var warnings: [PipelineWarning] = []
        let stage = "biomechanics_validation"

        // Check: 3D poses should have non-zero output (catches MotionBERT ANE failures)
        if !bioResult.poses3D.isEmpty {
            let allZero = bioResult.poses3D.allSatisfy { pose3D in
                pose3D.joints.allSatisfy { joint in
                    joint.position.x == 0 && joint.position.y == 0 && joint.position.z == 0
                }
            }
            if allZero {
                warnings.append(PipelineWarning(
                    code: "POSE3D_ALL_ZERO",
                    message: "All 3D pose outputs are zero — MotionBERT may have failed (ANE issue)",
                    stage: stage
                ))
            }
        }

        // Check: metrics angle sanity (rotation values in reasonable range)
        if let metrics = bioResult.metrics {
            // Hip/shoulder rotation should be in [-180, 180] degrees
            let rotations: [(String, Float)] = [
                ("hipRotationAtTop", metrics.hipRotationAtTop),
                ("shoulderRotationAtTop", metrics.shoulderRotationAtTop),
                ("hipRotationAtImpact", metrics.hipRotationAtImpact),
                ("shoulderRotationAtImpact", metrics.shoulderRotationAtImpact)
            ]

            for (name, value) in rotations {
                if abs(value) > 180 && value != 0 {
                    warnings.append(PipelineWarning(
                        code: "BIO_ROTATION_OOR",
                        message: "\(name) = \(String(format: "%.1f", value))° — outside [-180, 180] range",
                        stage: stage
                    ))
                    break
                }
            }

            // DTL view should have suppressed XZ-plane metrics
            if bioResult.cameraView == .downTheLine {
                let xzMetrics: [Float] = [
                    metrics.hipRotationAtTop,
                    metrics.shoulderRotationAtTop,
                    metrics.xFactorAtTop
                ]
                let hasNonZeroXZ = xzMetrics.contains { abs($0) > 0.01 }
                if hasNonZeroXZ {
                    warnings.append(PipelineWarning(
                        code: "DTL_NOT_SUPPRESSED",
                        message: "DTL view detected but XZ-plane metrics are non-zero — withDTLSuppression() may not have been applied",
                        stage: stage
                    ))
                }
            }
        }

        // Check: 2D pose positions should be in [0, 1] normalized space
        let sampleIndices = sortedIndices.prefix(5) + sortedIndices.suffix(5)
        for idx in sampleIndices {
            guard let pose = frameMap[idx]?.pose else { continue }
            for joint in pose.keypoints {
                if joint.position.x < -0.1 || joint.position.x > 1.1 ||
                    joint.position.y < -0.1 || joint.position.y > 1.1 {
                    warnings.append(PipelineWarning(
                        code: "POSE2D_OOB",
                        message: "2D pose keypoint at frame \(idx) outside [0,1] — coordinate transform bug",
                        stage: stage
                    ))
                    break
                }
            }
        }

        return warnings
    }
}
