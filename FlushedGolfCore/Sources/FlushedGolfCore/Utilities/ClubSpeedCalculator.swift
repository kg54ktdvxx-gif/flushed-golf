// MARK: - ClubSpeedCalculator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Calculates club head speed from frame-by-frame club detections

import CoreGraphics
import Foundation

// Note: ClubDetection, SwingPhaseDetection are defined in this module

// MARK: - ClubSpeedCalculator

/// Calculates club head speed from sequential club detections.
///
/// # Overview
/// Club speed is calculated by tracking the club head position across frames
/// and computing velocity using frame rate and real-world scaling.
///
/// # Assumptions
/// - Frame coordinates are normalized (0-1)
/// - Video captures the full swing arc
/// - Typical swing arc spans ~60% of frame width for full swing
/// - Club head travels ~3-4 meters during downswing in real world
///
/// # Scaling
/// We estimate real-world distance by assuming:
/// - Average golfer height ~1.75m corresponds to ~0.7 normalized height in frame
/// - Club arc width corresponds to ~3m real-world distance for full swing
///
/// # Usage
/// ```swift
/// let calculator = ClubSpeedCalculator()
/// let result = calculator.calculateSpeed(
///     from: clubDetections,
///     frameRate: 240,
///     impactFrameIndex: 150
/// )
/// print("Peak speed: \(result.peakSpeed) mph")
/// print("Impact speed: \(result.speedAtImpact) mph")
/// ```
public struct ClubSpeedCalculator: Sendable {
    // MARK: - Types

    /// Result of club speed calculation
    public struct SpeedResult: Sendable {
        /// Peak club head speed during swing (mph)
        public let peakSpeed: Float

        /// Club head speed at impact (mph)
        public let speedAtImpact: Float?

        /// Frame index where peak speed occurred
        public let peakSpeedFrame: Int

        /// Speed profile over time (mph at each frame)
        public let speedProfile: [Float]

        /// Confidence in the measurement (0-1)
        public let confidence: Float
    }

    // MARK: - Configuration

    /// Assumed real-world distance (meters) for normalized swing arc of 0.6.
    /// A full swing typically moves club head ~3 meters through the hitting zone.
    ///
    /// **Limitation**: This is a fixed scaling assumption. The actual mapping from
    /// normalized coordinates to real-world distance depends on camera distance,
    /// focal length, and framing. Speeds should be treated as estimates with
    /// confidence adjusted accordingly (see `calculateConfidence`).
    private let realWorldArcDistance: Float = 3.0

    /// Whether the speeds are calibrated to real-world units. They are not: the scale is the fixed
    /// assumption above, independent of camera distance. On the owner's 15 Nov 2026 face-on driver
    /// the same clip read 51 mph sampled every 8th frame and 114 mph sampled every frame. The app
    /// does not show club speed while this is false; calibration (from the golfer's height in the
    /// picture, say) is separate work and only it should set this to true.
    public static let producesCalibratedSpeed = false

    /// Normalized swing arc width that corresponds to realWorldArcDistance.
    /// Full swing typically spans ~60% of frame width.
    private let normalizedArcWidth: Float = 0.6

    /// Minimum detections needed for valid calculation
    private let minimumDetections: Int = 10

    /// Smoothing window for velocity calculation (frames)
    private let smoothingWindow: Int = 5

    // MARK: - Initialization

    public init() {}

    // MARK: - Public Methods

    /// Calculate club head speed from sequential detections.
    ///
    /// - Parameters:
    ///   - detections: Array of club detections with club head positions
    ///   - frameRate: Video frame rate (fps)
    ///   - impactFrameIndex: Optional frame index of impact for impact speed
    /// - Returns: Speed calculation result, or nil if insufficient data
    public func calculateSpeed(
        from detections: [ClubDetection],
        frameRate: Float,
        impactFrameIndex: Int? = nil
    ) -> SpeedResult? {
        // Filter to detections with club head
        let clubHeadDetections = detections.filter { $0.clubHead != nil }

        guard clubHeadDetections.count >= minimumDetections else {
            return nil
        }

        // Sort by frame index
        let sorted = clubHeadDetections.sorted { $0.frameIndex < $1.frameIndex }

        // Extract positions and calculate velocities
        let positions = sorted.compactMap { detection -> (frame: Int, position: CGPoint)? in
            guard let clubHead = detection.clubHead else { return nil }
            return (detection.frameIndex, clubHead.center)
        }

        guard positions.count >= minimumDetections else {
            return nil
        }

        // Calculate instantaneous velocities (normalized units per frame)
        var rawVelocities: [(frame: Int, velocity: Float)] = []

        for i in 1 ..< positions.count {
            let prev = positions[i - 1]
            let curr = positions[i]

            // Calculate displacement in normalized units
            let dx = Float(curr.position.x - prev.position.x)
            let dy = Float(curr.position.y - prev.position.y)
            let distance = sqrt(dx * dx + dy * dy)

            // Calculate frames elapsed (handle missing frames)
            let frameDelta = Float(curr.frame - prev.frame)
            guard frameDelta > 0 else { continue }

            // Velocity in normalized units per frame
            let velocity = distance / frameDelta

            rawVelocities.append((curr.frame, velocity))
        }

        guard !rawVelocities.isEmpty else {
            return nil
        }

        // Apply smoothing using moving average
        let smoothedVelocities = smoothVelocities(rawVelocities, window: smoothingWindow)

        // Convert to real-world speed (mph)
        // Scale factor: normalizedUnits/frame -> meters/second -> mph
        let metersPerNormalizedUnit = realWorldArcDistance / normalizedArcWidth
        let framesPerSecond = frameRate
        let metersPerSecondToMph: Float = 2.236_94

        let speeds: [Float] = smoothedVelocities.map { velocity in
            // velocity is in normalized units per frame
            // Convert: (normUnits/frame) * (meters/normUnit) * (frames/sec) * (mph/(m/s))
            velocity * metersPerNormalizedUnit * framesPerSecond * metersPerSecondToMph
        }

        // Find peak speed
        guard let peakSpeed = speeds.max(),
              let peakIndex = speeds.firstIndex(of: peakSpeed) else {
            return nil
        }

        let peakFrame = smoothedVelocities.count > peakIndex ?
            rawVelocities[min(peakIndex, rawVelocities.count - 1)].frame : 0

        // Find speed at impact if impact frame is known
        var speedAtImpact: Float?
        if let impactFrame = impactFrameIndex {
            // Find closest velocity sample to impact frame (±5 frame tolerance)
            let closest = rawVelocities.min { a, b in
                abs(a.frame - impactFrame) < abs(b.frame - impactFrame)
            }
            if let closestVelocity = closest,
               abs(closestVelocity.frame - impactFrame) <= 5 {
                let idx = rawVelocities.firstIndex { $0.frame == closestVelocity.frame } ?? 0
                if idx < speeds.count {
                    speedAtImpact = speeds[idx]
                }
            }

            // Sanity check: impact speed should be at least 50% of peak speed.
            // If it's much lower, the impact frame is likely in the follow-through
            // where the club has already decelerated. Fall back to peak speed.
            if let impact = speedAtImpact, impact < peakSpeed * 0.5 {
                speedAtImpact = peakSpeed
            }
        }

        // Calculate confidence based on detection coverage and consistency
        let confidence = calculateConfidence(
            detections: sorted,
            velocities: smoothedVelocities
        )

        return SpeedResult(
            peakSpeed: peakSpeed,
            speedAtImpact: speedAtImpact,
            peakSpeedFrame: peakFrame,
            speedProfile: speeds,
            confidence: confidence
        )
    }

    // MARK: - Private Methods

    /// Apply moving average smoothing to velocities
    private func smoothVelocities(
        _ velocities: [(frame: Int, velocity: Float)],
        window: Int
    ) -> [Float] {
        guard !velocities.isEmpty else { return [] }

        let halfWindow = window / 2
        var smoothed: [Float] = []
        smoothed.reserveCapacity(velocities.count)

        for i in 0 ..< velocities.count {
            let start = max(0, i - halfWindow)
            let end = min(velocities.count, i + halfWindow + 1)

            var sum: Float = 0
            for j in start ..< end {
                sum += velocities[j].velocity
            }

            smoothed.append(sum / Float(end - start))
        }

        return smoothed
    }

    /// Calculate confidence in the measurement
    private func calculateConfidence(
        detections: [ClubDetection],
        velocities: [Float]
    ) -> Float {
        // Guard against empty array - return zero confidence
        guard let firstDetection = detections.first,
              let lastDetection = detections.last else {
            return 0.0
        }

        var confidence: Float = 1.0

        // Factor 1: Detection coverage (penalize gaps)
        let frameRange = lastDetection.frameIndex - firstDetection.frameIndex + 1
        let coverage = Float(detections.count) / Float(frameRange)
        confidence *= min(1.0, coverage * 1.5) // Allow some tolerance

        // Factor 2: Average detection confidence
        let avgConfidence = detections.compactMap { $0.clubHead?.confidence }.reduce(0, +)
            / Float(max(1, detections.count))
        confidence *= avgConfidence

        // Factor 3: Velocity consistency (penalize outliers)
        if velocities.count > 5 {
            let sorted = velocities.sorted()
            let median = sorted[sorted.count / 2]
            let outliers = velocities.count(where: { abs($0 - median) > median * 2 })
            let outlierRatio = Float(outliers) / Float(velocities.count)
            confidence *= (1.0 - outlierRatio)
        }

        // Factor 4: Speed sanity check
        // 20 mph floor covers slow practice swings and irons; 160 mph ceiling for driver
        if let peakSpeed = velocities.max() {
            if peakSpeed < 20 || peakSpeed > 160 {
                confidence *= 0.5
            }
        }

        return max(0, min(1, confidence))
    }
}

// MARK: - Convenience Extension

extension ClubSpeedCalculator {
    /// Calculate speed and find the impact frame from phase detections
    public func calculateSpeedWithPhases(
        clubDetections: [ClubDetection],
        phaseDetections: [SwingPhaseDetection],
        frameRate: Float
    ) -> SpeedResult? {
        // Find impact frame from phase detections
        let impactFrame = phaseDetections
            .filter { $0.phase == .impact }
            .max { $0.confidence < $1.confidence }?
            .frameIndex

        return calculateSpeed(
            from: clubDetections,
            frameRate: frameRate,
            impactFrameIndex: impactFrame
        )
    }
}
