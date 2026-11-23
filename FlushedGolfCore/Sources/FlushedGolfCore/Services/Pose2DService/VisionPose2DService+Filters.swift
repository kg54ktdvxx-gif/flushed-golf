// MARK: - VisionPose2DService+Filters.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Filter implementations for pose keypoint smoothing

import Foundation
import simd

// MARK: - PoseOneEuroFilter

/// One Euro Filter implementation for smooth, low-latency filtering.
///
/// Reference: "1€ Filter: A Simple Speed-based Low-pass Filter for
/// Noisy Input in Interactive Systems" (Casiez et al., CHI 2012)
///
/// The One Euro filter is ideal for pose smoothing because:
/// 1. Low latency - minimal lag even with aggressive smoothing
/// 2. Adaptive - smooths slow movements, preserves fast movements
/// 3. Simple - only 4 parameters to tune
class PoseOneEuroFilter {
    private var minCutoff: Double = 1.0
    private var beta: Double = 0.007
    private var dCutoff: Double = 1.0

    private var xFilter: PoseLowPassFilter
    private var dxFilter: PoseLowPassFilter

    private var lastTime: TimeInterval?

    init(minCutoff: Double = 1.0, beta: Double = 0.007, dCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
        self.xFilter = PoseLowPassFilter(alpha: Self.alpha(cutoff: minCutoff, dt: 1.0 / 60.0))
        self.dxFilter = PoseLowPassFilter(alpha: Self.alpha(cutoff: dCutoff, dt: 1.0 / 60.0))
    }

    func filter(value: Double, timestamp: TimeInterval, cutoffMultiplier: Double = 1.0) -> Double {
        let dt: Double = if let last = lastTime {
            max(timestamp - last, 1.0 / 240.0) // Clamp to prevent div by zero
        } else {
            1.0 / 60.0
        }
        lastTime = timestamp

        // Estimate derivative
        let dx = xFilter.hasLastValue ? (value - xFilter.lastValue) / dt : 0
        let edx = dxFilter.filter(value: dx, alpha: Self.alpha(cutoff: dCutoff, dt: dt))

        // Adaptive cutoff based on speed (multiplier increases cutoff = less smoothing)
        let cutoff = (minCutoff + beta * abs(edx)) * cutoffMultiplier

        // Filter the value
        return xFilter.filter(value: value, alpha: Self.alpha(cutoff: cutoff, dt: dt))
    }

    private static func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * .pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }
}

// MARK: - PoseLowPassFilter

/// Simple exponential low-pass filter
class PoseLowPassFilter {
    private(set) var lastValue: Double = 0
    private(set) var hasLastValue: Bool = false

    private var alpha: Double

    init(alpha: Double) {
        self.alpha = alpha
    }

    func filter(value: Double, alpha: Double) -> Double {
        self.alpha = alpha
        if hasLastValue {
            lastValue = alpha * value + (1 - alpha) * lastValue
        } else {
            lastValue = value
            hasLastValue = true
        }
        return lastValue
    }
}

// MARK: - PoseKeypointKalmanFilter

/// Kalman filter optimized for 2D keypoint tracking.
///
/// Uses constant velocity model for prediction.
/// Handles variable frame rates and confidence-based measurement noise.
class PoseKeypointKalmanFilter {
    // State: [x, y, vx, vy]
    private var state: SIMD4<Float> = .zero
    private var initialized = false

    /// State covariance matrix (diagonal for simplicity)
    private var P = SIMD4<Float>(0.1, 0.1, 1.0, 1.0)

    /// Process noise
    private let Q = SIMD4<Float>(0.001, 0.001, 0.01, 0.01)

    private var lastTimestamp: TimeInterval = 0

    /// Update filter with new measurement
    func update(
        measurement: SIMD2<Float>,
        timestamp: TimeInterval,
        measurementNoise: Float
    ) -> SIMD2<Float> {
        if !initialized {
            // Initialize state with first measurement
            state = SIMD4<Float>(measurement.x, measurement.y, 0, 0)
            lastTimestamp = timestamp
            initialized = true
            return measurement
        }

        let dt = Float(max(timestamp - lastTimestamp, 1.0 / 240.0))
        lastTimestamp = timestamp

        // Predict step
        // x' = x + vx * dt
        // y' = y + vy * dt
        // vx' = vx
        // vy' = vy
        let predictedState = SIMD4<Float>(
            state.x + state.z * dt,
            state.y + state.w * dt,
            state.z,
            state.w
        )

        // Predict covariance (simplified: P = P + Q)
        let predictedP = P + Q * dt

        // Update step
        // Measurement matrix H = [[1,0,0,0], [0,1,0,0]]
        // We only observe position, not velocity

        // Innovation (measurement - predicted position)
        let innovation = SIMD2<Float>(
            measurement.x - predictedState.x,
            measurement.y - predictedState.y
        )

        // Kalman gain (simplified for diagonal covariance)
        // K = P * H' * (H * P * H' + R)^-1
        let R = measurementNoise * measurementNoise
        let Kx = predictedP.x / (predictedP.x + R)
        let Ky = predictedP.y / (predictedP.y + R)

        // Update state
        state = SIMD4<Float>(
            predictedState.x + Kx * innovation.x,
            predictedState.y + Ky * innovation.y,
            predictedState.z + Kx * innovation.x / dt, // Update velocity estimate
            predictedState.w + Ky * innovation.y / dt
        )

        // Update covariance
        P = SIMD4<Float>(
            (1 - Kx) * predictedP.x,
            (1 - Ky) * predictedP.y,
            predictedP.z,
            predictedP.w
        )

        return SIMD2<Float>(state.x, state.y)
    }

    /// Get predicted position without measurement (for occlusion)
    func predict(timestamp: TimeInterval) -> SIMD2<Float> {
        guard initialized else { return .zero }

        let dt = Float(max(timestamp - lastTimestamp, 1.0 / 240.0))

        return SIMD2<Float>(
            state.x + state.z * dt,
            state.y + state.w * dt
        )
    }

    /// Reset filter state
    func reset() {
        state = .zero
        P = SIMD4<Float>(0.1, 0.1, 1.0, 1.0)
        initialized = false
        lastTimestamp = 0
    }
}
