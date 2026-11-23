// MARK: - Pose3DTemporalFilter.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Advanced temporal filtering for 3D pose data.
// Implements bidirectional Savitzky-Golay, per-joint parameters,
// velocity-aware adaptation, and phase-aware modulation.

import Foundation
import simd

// MARK: - Pose3DTemporalFilter

/// Advanced temporal filtering for smooth, premium 3D pose playback.
///
/// # Features
///
/// 1. **Bidirectional Savitzky-Golay Filter**
///    - Uses both past AND future frames for replay analysis
///    - Polynomial fit preserves motion peaks (unlike moving average)
///    - Configurable window size and polynomial order
///
/// 2. **Per-Joint Smoothing Parameters**
///    - Wrists: looser (allow fast club motion)
///    - Spine/Pelvis: tighter (should be stable)
///    - Head: moderate (some motion during swing)
///
/// 3. **Velocity-Aware Adaptive Smoothing**
///    - High velocity → less smoothing (preserve rapid movements)
///    - Low velocity → more smoothing (remove jitter)
///
/// 4. **Phase-Aware Modulation**
///    - Address: maximum smoothing (should be still)
///    - Backswing/Follow-through: moderate smoothing
///    - Downswing/Impact: minimum smoothing (preserve speed)
///
/// # Usage
///
/// ```swift
/// let filter = Pose3DTemporalFilter()
/// let smoothedFrames = filter.filterSequence(
///     frames3D: rawFrames,
///     phases: detectedPhases,
///     mode: .bidirectional  // For replay
/// )
/// ```
public struct Pose3DTemporalFilter: Sendable {
    // MARK: - Configuration

    /// Filtering mode
    public enum FilterMode: Sendable {
        /// Forward-only filtering (for live capture)
        case forwardOnly

        /// Bidirectional filtering using both past and future (for replay)
        case bidirectional
    }

    /// Per-joint smoothing configuration
    public struct JointSmoothingConfig: Sendable {
        /// Base smoothing strength (0 = none, 1 = maximum)
        public let baseStrength: Float

        /// Window size for Savitzky-Golay (should be odd)
        public let windowSize: Int

        /// Polynomial order for Savitzky-Golay (typically 2-4)
        public let polynomialOrder: Int

        /// Velocity threshold above which smoothing is reduced (m/s)
        public let velocityThreshold: Float

        /// Minimum smoothing even at high velocity
        public let minimumSmoothing: Float

        public init(
            baseStrength: Float = 0.7,
            windowSize: Int = 7,
            polynomialOrder: Int = 3,
            velocityThreshold: Float = 5.0,
            minimumSmoothing: Float = 0.2
        ) {
            // Ensure window size is odd
            self.windowSize = windowSize % 2 == 1 ? windowSize : windowSize + 1
            self.baseStrength = baseStrength
            self.polynomialOrder = min(polynomialOrder, windowSize - 1)
            self.velocityThreshold = velocityThreshold
            self.minimumSmoothing = minimumSmoothing
        }
    }

    /// Default per-joint configurations
    public static let defaultJointConfigs: [JointIndex: JointSmoothingConfig] = [
        // Spine and pelvis: tight smoothing (stable base)
        .pelvis: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        ),
        .spine: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        ),
        .chest: JointSmoothingConfig(
            baseStrength: 0.8,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 4.0,
            minimumSmoothing: 0.4
        ),
        .neck: JointSmoothingConfig(
            baseStrength: 0.75,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 4.0,
            minimumSmoothing: 0.3
        ),

        // Head: moderate smoothing
        .head: JointSmoothingConfig(
            baseStrength: 0.7,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 5.0,
            minimumSmoothing: 0.3
        ),

        // Shoulders: moderate (rotate during swing)
        .leftShoulder: JointSmoothingConfig(
            baseStrength: 0.7,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 6.0,
            minimumSmoothing: 0.3
        ),
        .rightShoulder: JointSmoothingConfig(
            baseStrength: 0.7,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 6.0,
            minimumSmoothing: 0.3
        ),

        // Elbows: looser (fast motion)
        .leftElbow: JointSmoothingConfig(
            baseStrength: 0.5,
            windowSize: 5,
            polynomialOrder: 2,
            velocityThreshold: 10.0,
            minimumSmoothing: 0.15
        ),
        .rightElbow: JointSmoothingConfig(
            baseStrength: 0.5,
            windowSize: 5,
            polynomialOrder: 2,
            velocityThreshold: 10.0,
            minimumSmoothing: 0.15
        ),

        // Wrists: loosest (fastest motion in swing)
        .leftWrist: JointSmoothingConfig(
            baseStrength: 0.35,
            windowSize: 5,
            polynomialOrder: 2,
            velocityThreshold: 15.0,
            minimumSmoothing: 0.1
        ),
        .rightWrist: JointSmoothingConfig(
            baseStrength: 0.35,
            windowSize: 5,
            polynomialOrder: 2,
            velocityThreshold: 15.0,
            minimumSmoothing: 0.1
        ),

        // Hips: tight (stable base)
        .leftHip: JointSmoothingConfig(
            baseStrength: 0.8,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 4.0,
            minimumSmoothing: 0.4
        ),
        .rightHip: JointSmoothingConfig(
            baseStrength: 0.8,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 4.0,
            minimumSmoothing: 0.4
        ),

        // Knees: moderate
        .leftKnee: JointSmoothingConfig(
            baseStrength: 0.7,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 5.0,
            minimumSmoothing: 0.3
        ),
        .rightKnee: JointSmoothingConfig(
            baseStrength: 0.7,
            windowSize: 7,
            polynomialOrder: 3,
            velocityThreshold: 5.0,
            minimumSmoothing: 0.3
        ),

        // Ankles: tight (feet planted)
        .leftAnkle: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        ),
        .rightAnkle: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        ),

        // Toes: tight
        .leftToe: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        ),
        .rightToe: JointSmoothingConfig(
            baseStrength: 0.85,
            windowSize: 9,
            polynomialOrder: 3,
            velocityThreshold: 3.0,
            minimumSmoothing: 0.5
        )
    ]

    /// Phase-aware smoothing multipliers
    public static let phaseMultipliers: [GolfSwingPhaseConstraints.Phase: Float] = [
        .address: 1.5, // Maximum smoothing - should be still
        .backswing: 1.0, // Normal smoothing
        .top: 1.2, // Slightly more at transition
        .downswing: 0.3, // Minimum smoothing - preserve speed
        .impact: 0.4, // Low smoothing around impact
        .followThrough: 0.8 // Moderate smoothing
    ]

    // MARK: - Properties

    private let jointConfigs: [JointIndex: JointSmoothingConfig]

    // MARK: - Initialization

    /// Create temporal filter with default joint configurations.
    public init() {
        self.jointConfigs = Self.defaultJointConfigs
    }

    /// Create temporal filter with custom joint configurations.
    public init(jointConfigs: [JointIndex: JointSmoothingConfig]) {
        self.jointConfigs = jointConfigs
    }

    // MARK: - Public Methods

    /// Filter a sequence of 3D poses with full bidirectional smoothing.
    ///
    /// - Parameters:
    ///   - frames3D: Array of 3D pose frames (sorted by frame index)
    ///   - phases: Optional array of detected phases per frame
    ///   - mode: Filtering mode (bidirectional for replay, forwardOnly for live)
    /// - Returns: Filtered frames with smoother joint trajectories
    public func filterSequence(
        frames3D: [FrameKeypoints3D],
        phases: [GolfSwingPhaseConstraints.Phase]? = nil,
        mode: FilterMode = .bidirectional
    ) -> [FrameKeypoints3D] {
        guard frames3D.count >= 3 else { return frames3D }

        // Extract joint trajectories
        var smoothedFrames = frames3D

        for jointIndex in JointIndex.allCases {
            let config = jointConfigs[jointIndex] ?? JointSmoothingConfig()

            // Extract positions for this joint across all frames
            let positions = frames3D.compactMap { frame -> SIMD3<Float>? in
                guard jointIndex.rawValue < frame.joints.count else { return nil }
                return frame.joints[jointIndex.rawValue].position
            }

            guard positions.count == frames3D.count else { continue }

            // Calculate velocities for adaptive smoothing
            let velocities = computeVelocities(positions: positions, frames: frames3D)

            // Get phase multipliers if available
            let phaseFactors: [Float] = if let phases, phases.count == frames3D.count {
                phases.map { Self.phaseMultipliers[$0] ?? 1.0 }
            } else {
                Array(repeating: 1.0, count: frames3D.count)
            }

            // Apply filtering
            let smoothedPositions: [SIMD3<Float>] = switch mode {
            case .bidirectional:
                applySavitzkyGolayBidirectional(
                    positions: positions,
                    velocities: velocities,
                    phaseFactors: phaseFactors,
                    config: config
                )
            case .forwardOnly:
                applySavitzkyGolayForward(
                    positions: positions,
                    velocities: velocities,
                    phaseFactors: phaseFactors,
                    config: config
                )
            }

            // Update frames with smoothed positions
            for i in 0 ..< smoothedFrames.count {
                guard jointIndex.rawValue < smoothedFrames[i].joints.count else { continue }

                var joints = smoothedFrames[i].joints
                let originalJoint = joints[jointIndex.rawValue]

                joints[jointIndex.rawValue] = Joint3D(
                    position: smoothedPositions[i],
                    velocity: originalJoint.velocity,
                    confidence: originalJoint.confidence,
                    isEstimated: originalJoint.isEstimated
                )

                // Reconstruct frame with updated joints
                smoothedFrames[i] = FrameKeypoints3D(
                    keypoints2DId: smoothedFrames[i].keypoints2DId,
                    frameIndex: smoothedFrames[i].frameIndex,
                    timestamp: smoothedFrames[i].timestamp,
                    joints: joints,
                    rootPosition: smoothedFrames[i].rootPosition,
                    rootOrientation: smoothedFrames[i].rootOrientation,
                    reconstructionConfidence: smoothedFrames[i].reconstructionConfidence,
                    club: smoothedFrames[i].club,
                    swingPlane: smoothedFrames[i].swingPlane,
                    isTemporallySmoothed: true,
                    temporalWindowSize: config.windowSize
                )
            }
        }

        // Update rootPosition from smoothed pelvis joint (was stale pre-filter value)
        for i in 0 ..< smoothedFrames.count {
            let pelvisIdx = JointIndex.pelvis.rawValue
            if pelvisIdx < smoothedFrames[i].joints.count {
                let smoothedPelvis = smoothedFrames[i].joints[pelvisIdx].position
                smoothedFrames[i] = FrameKeypoints3D(
                    keypoints2DId: smoothedFrames[i].keypoints2DId,
                    frameIndex: smoothedFrames[i].frameIndex,
                    timestamp: smoothedFrames[i].timestamp,
                    joints: smoothedFrames[i].joints,
                    rootPosition: smoothedPelvis,
                    rootOrientation: smoothedFrames[i].rootOrientation,
                    reconstructionConfidence: smoothedFrames[i].reconstructionConfidence,
                    club: smoothedFrames[i].club,
                    swingPlane: smoothedFrames[i].swingPlane,
                    isTemporallySmoothed: smoothedFrames[i].isTemporallySmoothed,
                    temporalWindowSize: smoothedFrames[i].temporalWindowSize
                )
            }
        }

        return smoothedFrames
    }

    // MARK: - Private Methods

    /// Compute velocities from position sequence.
    private func computeVelocities(
        positions: [SIMD3<Float>],
        frames: [FrameKeypoints3D]
    ) -> [Float] {
        var velocities = [Float](repeating: 0, count: positions.count)

        for i in 1 ..< positions.count {
            let dt = Float(frames[i].timestamp - frames[i - 1].timestamp)
            if dt > 0.0001 {
                let displacement = positions[i] - positions[i - 1]
                velocities[i] = simd_length(displacement) / dt
            }
        }

        // Smooth velocities themselves to avoid noise spikes
        return applyGaussianSmooth(velocities, windowSize: 3)
    }

    /// Apply Savitzky-Golay filter bidirectionally.
    private func applySavitzkyGolayBidirectional(
        positions: [SIMD3<Float>],
        velocities: [Float],
        phaseFactors: [Float],
        config: JointSmoothingConfig
    ) -> [SIMD3<Float>] {
        let n = positions.count
        var smoothed = positions

        // Get S-G coefficients for this window/order
        let coefficients = savitzkyGolayCoefficients(
            windowSize: config.windowSize,
            order: config.polynomialOrder
        )
        let halfWindow = config.windowSize / 2

        // Apply filter with adaptive strength
        for i in 0 ..< n {
            // Calculate adaptive smoothing strength
            let velocityFactor = adaptiveVelocityFactor(
                velocity: velocities[i],
                threshold: config.velocityThreshold,
                minimumSmoothing: config.minimumSmoothing
            )
            // Clamp to 1.0: values > 1.0 cause extrapolation past filtered value
            // (e.g., pelvis at address: 0.85 × 1.5 = 1.275 unclamped)
            let effectiveStrength = min(1.0, config.baseStrength * phaseFactors[i] * velocityFactor)

            // If very low smoothing, skip expensive computation
            if effectiveStrength < 0.05 {
                continue
            }

            // Compute S-G filtered value
            var sumX: Float = 0
            var sumY: Float = 0
            var sumZ: Float = 0

            for j in 0 ..< config.windowSize {
                let sourceIdx = i - halfWindow + j
                let clampedIdx = max(0, min(n - 1, sourceIdx))
                let coeff = coefficients[j]

                sumX += positions[clampedIdx].x * coeff
                sumY += positions[clampedIdx].y * coeff
                sumZ += positions[clampedIdx].z * coeff
            }

            let filtered = SIMD3<Float>(sumX, sumY, sumZ)

            // Blend original and filtered based on effective strength
            smoothed[i] = positions[i] * (1 - effectiveStrength) + filtered * effectiveStrength
        }

        return smoothed
    }

    /// Apply Savitzky-Golay filter forward-only (for live).
    private func applySavitzkyGolayForward(
        positions: [SIMD3<Float>],
        velocities: [Float],
        phaseFactors: [Float],
        config: JointSmoothingConfig
    ) -> [SIMD3<Float>] {
        let n = positions.count
        var smoothed = positions

        // For forward-only, use One Euro filter behavior
        // (adaptive low-pass that responds to velocity)
        var prevFiltered = positions[0]

        for i in 1 ..< n {
            let velocityFactor = adaptiveVelocityFactor(
                velocity: velocities[i],
                threshold: config.velocityThreshold,
                minimumSmoothing: config.minimumSmoothing
            )
            // Clamp to 1.0: values > 1.0 cause extrapolation past filtered value
            let effectiveStrength = min(1.0, config.baseStrength * phaseFactors[i] * velocityFactor)

            // Alpha controls smoothing: 0 = no change, 1 = full new value
            let alpha = 1.0 - effectiveStrength

            smoothed[i] = prevFiltered * (1 - alpha) + positions[i] * alpha
            prevFiltered = smoothed[i]
        }

        return smoothed
    }

    /// Calculate adaptive velocity factor.
    private func adaptiveVelocityFactor(
        velocity: Float,
        threshold: Float,
        minimumSmoothing: Float
    ) -> Float {
        if velocity < threshold {
            // Below threshold: full smoothing
            return 1.0
        } else {
            // Above threshold: reduce smoothing, but keep minimum
            let excess = (velocity - threshold) / threshold
            let reduction = min(1.0, excess)
            return max(minimumSmoothing, 1.0 - reduction * (1.0 - minimumSmoothing))
        }
    }

    /// Compute Savitzky-Golay coefficients.
    ///
    /// These coefficients perform polynomial least-squares smoothing.
    /// For a centered window, they preserve the shape of peaks better
    /// than a simple moving average.
    private func savitzkyGolayCoefficients(windowSize: Int, order: Int) -> [Float] {
        let m = windowSize / 2

        // Build Vandermonde matrix
        var J = [[Float]](repeating: [Float](repeating: 0, count: order + 1), count: windowSize)
        for i in 0 ..< windowSize {
            let x = Float(i - m)
            for j in 0 ... order {
                J[i][j] = pow(x, Float(j))
            }
        }

        // Compute (J^T J)^-1 J^T, which gives the smoothing coefficients
        // For simplicity, use pre-computed common cases

        // Common case: window=5, order=2
        if windowSize == 5, order == 2 {
            return [-0.086, 0.343, 0.486, 0.343, -0.086]
        }

        // Common case: window=7, order=2
        if windowSize == 7, order == 2 {
            return [-0.095, 0.143, 0.286, 0.333, 0.286, 0.143, -0.095]
        }

        // Common case: window=7, order=3
        if windowSize == 7, order == 3 {
            return [-0.095, 0.143, 0.286, 0.333, 0.286, 0.143, -0.095]
        }

        // Common case: window=9, order=3
        if windowSize == 9, order == 3 {
            return [-0.091, 0.061, 0.168, 0.233, 0.255, 0.233, 0.168, 0.061, -0.091]
        }

        // Fallback: uniform weights (moving average)
        let weight = 1.0 / Float(windowSize)
        return [Float](repeating: weight, count: windowSize)
    }

    /// Simple Gaussian smoothing for velocity values.
    private func applyGaussianSmooth(_ values: [Float], windowSize: Int) -> [Float] {
        guard values.count > windowSize else { return values }

        var smoothed = values
        let halfWindow = windowSize / 2

        for i in 0 ..< values.count {
            var sum: Float = 0
            var count: Float = 0

            for j in -halfWindow ... halfWindow {
                let idx = i + j
                if idx >= 0, idx < values.count {
                    sum += values[idx]
                    count += 1
                }
            }

            smoothed[i] = sum / count
        }

        return smoothed
    }
}

// MARK: - Convenience Extensions

extension Pose3DTemporalFilter {
    /// Apply bidirectional smoothing with automatic phase detection placeholder.
    public func filterForReplay(frames3D: [FrameKeypoints3D]) -> [FrameKeypoints3D] {
        filterSequence(frames3D: frames3D, phases: nil, mode: .bidirectional)
    }

    /// Apply forward-only smoothing for live capture.
    public func filterForLive(frames3D: [FrameKeypoints3D]) -> [FrameKeypoints3D] {
        filterSequence(frames3D: frames3D, phases: nil, mode: .forwardOnly)
    }
}

// MARK: - Factory

extension Pose3DTemporalFilter {
    /// Filter optimized for golf swing replay (maximum quality).
    public static var replay: Pose3DTemporalFilter {
        Pose3DTemporalFilter()
    }

    /// Filter optimized for live capture (low latency).
    public static var live: Pose3DTemporalFilter {
        // Use smaller windows for live
        var configs = [JointIndex: JointSmoothingConfig]()
        for (joint, config) in defaultJointConfigs {
            configs[joint] = JointSmoothingConfig(
                baseStrength: config.baseStrength * 0.8,
                windowSize: max(3, config.windowSize - 2),
                polynomialOrder: min(2, config.polynomialOrder),
                velocityThreshold: config.velocityThreshold,
                minimumSmoothing: config.minimumSmoothing * 0.5
            )
        }
        return Pose3DTemporalFilter(jointConfigs: configs)
    }
}
