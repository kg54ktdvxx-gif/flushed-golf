// MARK: - GolfPose3DConstraints.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Golf-specific biomechanical constraints for 3D pose estimation.
// Implements bone length locking from bodyHeight and phase-aware constraints.

import Foundation
import simd

// MARK: - GolfSwingPhaseConstraints

/// Phase-specific constraints for golf swing 3D lifting.
///
/// Different phases have different biomechanical characteristics:
/// - **Address**: Stable, symmetric stance. Ground ankles, pelvis anchor.
/// - **Backswing**: Progressive rotation, weight shift. Lead arm preferred straight.
/// - **Top**: Maximum separation (X-factor). Wrist hinge constraint.
/// - **Downswing**: Rapid uncoiling. Allow high velocities. Preserve lag.
/// - **Impact**: Club returns to ball level. Maximum hip-shoulder separation.
/// - **Follow-through**: Continuation. Less strict constraints.
public struct GolfSwingPhaseConstraints: Sendable {
    // MARK: - Phase Detection

    /// Swing phase for constraint selection
    public enum Phase: String, Sendable {
        case address
        case backswing
        case top
        case downswing
        case impact
        case followThrough
    }

    // MARK: - Ground Plane Constraints

    /// Ankle height tolerance (meters) - feet should stay on ground
    public static func ankleHeightTolerance(for phase: Phase) -> Float {
        switch phase {
        case .address:
            0.02 // Very tight at address
        case .backswing, .top:
            0.03 // Slight flex allowed
        case .downswing, .impact:
            0.04 // Allow some lift
        case .followThrough:
            0.08 // More freedom in finish
        }
    }

    // MARK: - Lead Arm Constraints

    /// Lead arm (left for right-handed) elbow flexion range.
    /// Returns (minAngle, maxAngle) in radians.
    /// Smaller values = more flexed, π = straight.
    public static func leadElbowFlexionRange(for phase: Phase) -> (min: Float, max: Float) {
        switch phase {
        case .address:
            (2.8, Float.pi) // Mostly straight at address
        case .backswing:
            (2.6, Float.pi) // Prefer straight, allow slight bend
        case .top:
            (2.4, Float.pi) // Some bend acceptable at top
        case .downswing, .impact:
            (2.7, Float.pi) // Should be extending
        case .followThrough:
            (2.0, Float.pi) // More bend allowed in follow-through
        }
    }

    // MARK: - Trail Arm Constraints

    /// Trail arm (right for right-handed) elbow flexion range.
    public static func trailElbowFlexionRange(for phase: Phase) -> (min: Float, max: Float) {
        switch phase {
        case .address:
            (2.6, Float.pi) // Fairly straight
        case .backswing:
            (1.5, 2.8) // Folding
        case .top:
            (1.2, 2.2) // Maximum fold (~100° flexion)
        case .downswing:
            (1.4, 2.8) // Unfolding
        case .impact:
            (2.0, Float.pi) // Mostly extended
        case .followThrough:
            (1.5, Float.pi) // Variable
        }
    }

    // MARK: - Spine Constraints

    /// Spine rotation range (radians from neutral).
    /// Positive = toward target (open), Negative = away from target (closed).
    public static func spineRotationRange(for phase: Phase) -> (min: Float, max: Float) {
        switch phase {
        case .address:
            (-0.1, 0.1) // Nearly neutral
        case .backswing:
            (-1.05, 0.0) // Coiling away (~60° max)
        case .top:
            (-1.05, -0.35) // At maximum turn
        case .downswing:
            (-0.87, 0.52) // Rapidly uncoiling
        case .impact:
            (-0.17, 0.70) // Opening through impact
        case .followThrough:
            (0.17, 1.22) // Fully open to target
        }
    }

    // MARK: - Smoothing Strength Modulation

    /// Get smoothing strength multiplier for phase.
    /// Lower = preserve sharp motion (downswing), Higher = more smoothing (address).
    public static func smoothingMultiplier(for phase: Phase) -> Float {
        switch phase {
        case .address:
            1.5 // Maximum smoothing - should be stable
        case .backswing:
            1.0 // Normal smoothing
        case .top:
            1.2 // Slightly more at transition
        case .downswing:
            0.3 // Minimal smoothing - preserve speed
        case .impact:
            0.4 // Low smoothing around impact
        case .followThrough:
            0.8 // Moderate smoothing
        }
    }
}

// MARK: - Utility

private func sign(_ x: Float) -> Float {
    x >= 0 ? 1 : -1
}

// MARK: - SwingPhase to GolfSwingPhaseConstraints.Phase Mapping

extension SwingPhase {
    /// Convert to GolfSwingPhaseConstraints.Phase for constraint/smoothing lookup.
    public var constraintPhase: GolfSwingPhaseConstraints.Phase {
        switch self {
        case .address, .background:
            .address
        case .toeUp, .midBackswing:
            .backswing
        case .top:
            .top
        case .midDownswing:
            .downswing
        case .impact:
            .impact
        case .followThrough, .finish:
            .followThrough
        }
    }
}
