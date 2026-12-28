// MARK: - TemporalClubInterpolator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Fills gaps in club head detections using physics-constrained temporal interpolation.
//
// Implementation approach (Mar 3, 2026):
// - For gaps ≤ maxGapSeconds (default 0.15 s), use cubic Hermite spline interpolation at the target timestamps
// - Hermite splines preserve velocity/direction at endpoints (C1 continuity)
// - Validate interpolated positions against physics constraints (radius, velocity)
// - Mark interpolated detections with confidence decay (linear from endpoints)
//
// COORDINATE SPACE: Normalized [0,1] display space (same as YOLO detections)

import CoreGraphics
import Foundation
import OSLog
import simd

// MARK: - TemporalClubInterpolator

/// Fills gaps in club head detections using physics-constrained temporal interpolation.
///
/// Given sparse club head detections (e.g., 3.4% of frames from low-FPS YOLO),
/// this utility fills gaps between detections using cubic Hermite spline interpolation
/// with physics validation. Interpolated positions preserve velocity/direction at
/// endpoints while respecting club length and velocity constraints.
///
/// **Algorithm:**
/// 1. Identify gaps between consecutive detections (up to `maxGapSeconds`)
/// 2. Compute endpoint velocities from adjacent detections
/// 3. Use cubic Hermite spline to generate smooth positions
/// 4. Validate interpolated positions against physics constraints
/// 5. Assign confidence scores with linear decay from endpoints
///
/// **Physics Validation:**
/// - Club radius: interpolated position must be within [minRadius, maxRadius] from pivot
/// - Velocity bound: interpolated velocity must not exceed `maxVelocity`
/// - Direction: interpolated direction must align with endpoint velocities (dot > 0.3)
public struct TemporalClubInterpolator: Sendable {
    // MARK: - Configuration

    public struct Configuration: Sendable {
        /// Maximum gap size (in frames) to interpolate. Gaps larger than this are left empty.
        public let maxGapSeconds: TimeInterval

        /// Minimum club head distance from pivot (normalized). Below this, interpolation is invalid.
        public let minRadius: Float

        /// Maximum club head distance from pivot (normalized). Above this, interpolation is invalid.
        public let maxRadius: Float

        /// Maximum allowed velocity (normalized units per second). Interpolated positions
        /// that would require faster motion are rejected.
        public let maxVelocity: Float

        /// Minimum confidence for endpoint detections to enable interpolation.
        /// Low-confidence endpoints produce unreliable interpolations.
        public let minEndpointConfidence: Float

        /// Confidence decay mode: how interpolated confidence decreases with distance from endpoints.
        public let confidenceDecay: ConfidenceDecay

        /// Minimum alignment (dot product) between interpolated direction and endpoint velocities.
        /// Prevents interpolation from creating unrealistic direction changes.
        public let minDirectionAlignment: Float

        /// Whether a filled point must sit `minRadius`–`maxRadius` from the pivot. Off for the
        /// pipeline: on screen the head can pass right over the hands (from behind, through the
        /// follow-through), and the wrists the pivot comes from are least reliable exactly there.
        /// On the swing set this check alone left the 13–20 frame gap after impact unfilled on
        /// every clip.
        public let checkRadius: Bool

        /// The head's speed at a gap's end is read against the first sample at least this far
        /// outside it (and no more than three times this), not the next frame. At 240 frames a
        /// second one frame's wobble of a few pixels read as hundreds of pixels a second, and
        /// stretched over the gap it sent the fill the wrong way: a hook in the backswing, or a
        /// fill the direction check then refused, which the player drew as a straight line across
        /// the downswing (the owner's imported clips, 19 Nov 2026). A clip at 60 frames a second or
        /// fewer has its neighbours this far apart already.
        public let velocityBaseline: TimeInterval

        /// Each Hermite tangent is at most this many times the straight distance across the gap. A
        /// circular arc of up to about 95 degrees needs no more (1.17 at 90); an overshoot or a loop
        /// needs two or more (a 2.4-times swing-out on one clip, 19 Nov 2026). The player's own
        /// curve caps its handles the same way (`ClubTrailOverlayView.curveControls`).
        public let maxTangentToChord: Float

        public static let `default` = Configuration(
            maxGapSeconds: 0.15,
            minRadius: 0.08,
            maxRadius: 0.50,
            maxVelocity: 15.0, // 15 norm_units/s × 5.0 m/norm_unit × 2.237 = ~168 mph (well above pro max ~130 mph)
            minEndpointConfidence: 0.35,
            confidenceDecay: .linear,
            minDirectionAlignment: 0.3
        )

        public init(
            maxGapSeconds: TimeInterval = 0.15,
            minRadius: Float = 0.08,
            maxRadius: Float = 0.50,
            maxVelocity: Float = 15.0,
            minEndpointConfidence: Float = 0.35,
            confidenceDecay: ConfidenceDecay = .linear,
            minDirectionAlignment: Float = 0.3,
            checkRadius: Bool = true,
            velocityBaseline: TimeInterval = 1.0 / 60,
            maxTangentToChord: Float = 1.2
        ) {
            self.maxGapSeconds = maxGapSeconds
            self.minRadius = minRadius
            self.maxRadius = maxRadius
            self.maxVelocity = maxVelocity
            self.minEndpointConfidence = minEndpointConfidence
            self.confidenceDecay = confidenceDecay
            self.minDirectionAlignment = minDirectionAlignment
            self.checkRadius = checkRadius
            self.velocityBaseline = velocityBaseline
            self.maxTangentToChord = maxTangentToChord
        }
    }

    /// How interpolated confidence decreases with distance from endpoints.
    public enum ConfidenceDecay: Sendable {
        /// Linear decay: conf = lerp(start, end, t)
        case linear
        /// Quadratic decay: conf = lerp(start, end, t^2) — penalizes mid-gap more
        case quadratic
    }

    // MARK: - Types

    /// A club head detection (input or output).
    public struct Detection: Sendable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let position: CGPoint
        public let confidence: Float
        public let isInterpolated: Bool
        /// Pivot point used for physics validation (wrist midpoint or grip center).
        public let pivot: CGPoint?

        public init(
            frameIndex: Int,
            timestamp: TimeInterval,
            position: CGPoint,
            confidence: Float,
            isInterpolated: Bool = false,
            pivot: CGPoint? = nil
        ) {
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.position = position
            self.confidence = confidence
            self.isInterpolated = isInterpolated
            self.pivot = pivot
        }
    }

    /// Result of interpolation.
    public struct InterpolationResult: Sendable {
        /// All detections (original + interpolated), sorted by frame index.
        public let allDetections: [Detection]
        /// Number of interpolated detections added.
        public let interpolatedCount: Int
        /// Number of gaps that were filled.
        public let gapsFilled: Int
        /// Number of gaps that were too large or failed validation.
        public let gapsSkipped: Int
    }

    // MARK: - Properties

    private let config: Configuration

    // MARK: - Initialization

    public init(config: Configuration = .default) {
        self.config = config
    }

    // MARK: - Public API

    /// A frame that may receive an interpolated detection.
    public struct Target: Sendable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let pivot: CGPoint?

        public init(frameIndex: Int, timestamp: TimeInterval, pivot: CGPoint? = nil) {
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.pivot = pivot
        }
    }

    /// Interpolates club head detections to fill temporal gaps on every integer frame
    /// between consecutive detections, with timestamps interpolated linearly.
    ///
    /// Prefer `interpolate(_:targets:)` when the frames that can receive a point are known
    /// (the pipeline only processes a subset of source frames).
    ///
    /// - Parameter detections: Sparse club head detections (must be sorted by frameIndex).
    /// - Returns: Original detections + interpolated positions.
    public func interpolate(_ detections: [Detection]) -> InterpolationResult {
        var targets: [Target] = []
        for i in 0 ..< max(0, detections.count - 1) {
            let current = detections[i]
            let next = detections[i + 1]
            let gapSize = next.frameIndex - current.frameIndex - 1
            guard gapSize > 0 else { continue }
            let duration = next.timestamp - current.timestamp
            for j in 1 ... gapSize {
                let t = Double(j) / Double(gapSize + 1)
                targets.append(Target(
                    frameIndex: current.frameIndex + j,
                    timestamp: current.timestamp + t * duration,
                    pivot: current.pivot ?? next.pivot
                ))
            }
        }
        return interpolate(detections, targets: targets)
    }

    /// Interpolates club head detections at the given target frames only.
    ///
    /// A gap between two consecutive detections is filled when its duration is at most
    /// `maxGapSeconds` (or it lies in a stretch of `joining`), both endpoints are confident enough, and every target inside it
    /// passes physics validation (all-or-nothing per gap).
    ///
    /// - Parameters:
    ///   - detections: Sparse club head detections (sorted by frameIndex).
    ///   - targets: Frames without a detection that may receive one (any order).
    ///   - joining: Stretches, seconds, across which a gap is filled however long it is
    /// - Returns: Original detections + interpolated positions, sorted by frame index.
    public func interpolate(
        _ detections: [Detection], targets: [Target], joining: [ClosedRange<TimeInterval>] = []
    ) -> InterpolationResult {
        guard detections.count >= 2 else {
            return InterpolationResult(
                allDetections: detections,
                interpolatedCount: 0,
                gapsFilled: 0,
                gapsSkipped: 0
            )
        }

        let sortedTargets = targets.sorted { $0.frameIndex < $1.frameIndex }
        var result: [Detection] = []
        var interpolatedCount = 0
        var gapsFilled = 0
        var gapsSkipped = 0

        for i in 0 ..< detections.count {
            let current = detections[i]
            result.append(current)

            guard i < detections.count - 1 else { continue }
            let next = detections[i + 1]
            let gapTargets = sortedTargets.filter { $0.frameIndex > current.frameIndex && $0.frameIndex < next.frameIndex }
            guard !gapTargets.isEmpty else { continue }

            let duration = next.timestamp - current.timestamp
            guard duration > 0 else { continue }

            let joined = joining.contains { $0.contains(current.timestamp) && $0.contains(next.timestamp) }
            if duration > config.maxGapSeconds, !joined {
                gapsSkipped += 1
                FGLog.club.info("TemporalClubInterpolator: skip gap \(current.frameIndex)→\(next.frameIndex) \(String(format: "%.0f", duration * 1000)) ms > maxGapSeconds=\(String(format: "%.0f", config.maxGapSeconds * 1000)) ms")
                continue
            }

            if current.confidence < config.minEndpointConfidence ||
                next.confidence < config.minEndpointConfidence {
                gapsSkipped += 1
                FGLog.club.info("TemporalClubInterpolator: skip gap \(current.frameIndex)→\(next.frameIndex) low endpoint confidence (\(current.confidence), \(next.confidence)) < min=\(config.minEndpointConfidence)")
                continue
            }

            let v0 = computeEndpointVelocity(at: i, in: detections, forward: true)
            let v1 = computeEndpointVelocity(at: i + 1, in: detections, forward: false)

            let interpolated = interpolateGap(from: current, to: next, velocity0: v0, velocity1: v1, targets: gapTargets)
            let validInterpolated = interpolated.filter { validateInterpolatedDetection($0, from: current, to: next) }

            if validInterpolated.count == gapTargets.count {
                result.append(contentsOf: validInterpolated)
                interpolatedCount += validInterpolated.count
                gapsFilled += 1
            } else {
                gapsSkipped += 1
                FGLog.club.info("TemporalClubInterpolator: skip gap \(current.frameIndex)→\(next.frameIndex) physics validation rejected \(gapTargets.count - validInterpolated.count)/\(gapTargets.count) interpolated points")
            }
        }

        result.sort { $0.frameIndex < $1.frameIndex }

        return InterpolationResult(
            allDetections: result,
            interpolatedCount: interpolatedCount,
            gapsFilled: gapsFilled,
            gapsSkipped: gapsSkipped
        )
    }

    // MARK: - Private Helpers

    /// Computes endpoint velocity using finite differences from adjacent detections.
    ///
    /// - Parameters:
    ///   - index: Index of the endpoint in the detections array.
    ///   - detections: All detections (sorted by frame index).
    ///   - forward: If true, use forward difference (current → next); else backward (prev → current).
    /// - Returns: Velocity vector (normalized units per second).
    /// Estimates the club head velocity at a gap endpoint from the sample on the *outside* of
    /// the gap: backward difference at the gap start (`forward == true` means the velocity
    /// entering the gap), forward difference at the gap end. The sample across the gap is only
    /// used when there is no outside neighbour; using it on both ends made both Hermite
    /// tangents equal to the chord, which reduced the spline to linear interpolation.
    private func computeEndpointVelocity(
        at index: Int,
        in detections: [Detection],
        forward: Bool
    ) -> SIMD2<Float> {
        func difference(_ a: Detection, _ b: Detection) -> SIMD2<Float>? {
            let dt = Float(b.timestamp - a.timestamp)
            guard dt > 0.001 else { return nil }
            return SIMD2<Float>(Float(b.position.x - a.position.x) / dt, Float(b.position.y - a.position.y) / dt)
        }
        let current = detections[index]
        /// The first sample on the outside at least `velocityBaseline` away, if within three times
        /// that; else the next one out (a clip at 60 frames a second or fewer)
        func outside(step: Int) -> Detection? {
            var other = index + step
            var nearest: Detection?
            while other >= 0, other < detections.count {
                let candidate = detections[other]
                let apart = abs(candidate.timestamp - current.timestamp)
                if nearest == nil { nearest = candidate }
                if apart > 3 * config.velocityBaseline { break }
                if apart >= config.velocityBaseline { return candidate }
                other += step
            }
            return nearest
        }

        if forward {
            // Velocity entering the gap: from before the start, else the chord current → next
            if let before = outside(step: -1), let v = difference(before, current) { return v }
            if index + 1 < detections.count, let v = difference(current, detections[index + 1]) { return v }
        } else {
            // Velocity leaving the gap: to after the end, else the chord prev → current
            if let after = outside(step: 1), let v = difference(current, after) { return v }
            if index > 0, let v = difference(detections[index - 1], current) { return v }
        }
        return SIMD2<Float>(0, 0)
    }

    /// Interpolates positions in a gap using a cubic Hermite spline evaluated at real timestamps.
    ///
    /// p(t) = h00(t)*p0 + h10(t)*m0 + h01(t)*p1 + h11(t)*m1, with t = (target − start) / duration.
    private func interpolateGap(
        from start: Detection,
        to end: Detection,
        velocity0 v0: SIMD2<Float>,
        velocity1 v1: SIMD2<Float>,
        targets: [Target]
    ) -> [Detection] {
        let p0 = SIMD2<Float>(Float(start.position.x), Float(start.position.y))
        let p1 = SIMD2<Float>(Float(end.position.x), Float(end.position.y))
        let totalDuration = Float(end.timestamp - start.timestamp)
        guard totalDuration > 0 else { return [] }

        // Hermite tangents are velocity × duration, each at most `maxTangentToChord` times the gap
        func capped(_ tangent: SIMD2<Float>) -> SIMD2<Float> {
            let limit = config.maxTangentToChord * simd_length(p1 - p0)
            let size = simd_length(tangent)
            return size > limit && size > 0 ? tangent * (limit / size) : tangent
        }
        let m0 = capped(v0 * totalDuration)
        let m1 = capped(v1 * totalDuration)

        return targets.map { target in
            let t = min(1, max(0, Float(target.timestamp - start.timestamp) / totalDuration))
            let t2 = t * t
            let t3 = t2 * t
            let h00 = 2 * t3 - 3 * t2 + 1
            let h10 = t3 - 2 * t2 + t
            let h01 = -2 * t3 + 3 * t2
            let h11 = t3 - t2
            let pos = h00 * p0 + h10 * m0 + h01 * p1 + h11 * m1
            let conf = interpolateConfidence(start: start.confidence, end: end.confidence, t: t)

            return Detection(
                frameIndex: target.frameIndex,
                timestamp: target.timestamp,
                position: CGPoint(x: CGFloat(pos.x), y: CGFloat(pos.y)),
                confidence: conf,
                isInterpolated: true,
                pivot: target.pivot ?? start.pivot ?? end.pivot
            )
        }
    }

    /// Interpolates confidence using configured decay mode.
    private func interpolateConfidence(start: Float, end: Float, t: Float) -> Float {
        switch config.confidenceDecay {
        case .linear:
            start + (end - start) * t
        case .quadratic:
            start + (end - start) * t * t
        }
    }

    /// Validates an interpolated detection against physics constraints.
    ///
    /// Checks:
    /// 1. Club radius (distance from pivot)
    /// 2. Velocity bound (max speed)
    /// 3. Direction alignment (must align with endpoint velocities)
    ///
    /// - Parameters:
    ///   - detection: Interpolated detection to validate.
    ///   - start: Start endpoint.
    ///   - end: End endpoint.
    /// - Returns: True if detection passes all checks.
    private func validateInterpolatedDetection(
        _ detection: Detection,
        from start: Detection,
        to end: Detection
    ) -> Bool {
        // 1. Club radius check
        if config.checkRadius, let pivot = detection.pivot {
            let dx = Float(detection.position.x - pivot.x)
            let dy = Float(detection.position.y - pivot.y)
            let radius = sqrt(dx * dx + dy * dy)

            if radius < config.minRadius || radius > config.maxRadius {
                return false
            }
        }

        // 2. Velocity bound check
        let dt = Float(detection.timestamp - start.timestamp)
        if dt > 0.001 {
            let dx = Float(detection.position.x - start.position.x)
            let dy = Float(detection.position.y - start.position.y)
            let velocity = sqrt(dx * dx + dy * dy) / dt

            if velocity > config.maxVelocity {
                return false
            }
        }

        // 3. Direction alignment check (compare with endpoint velocities)
        let interpDirection = SIMD2<Float>(
            Float(detection.position.x - start.position.x),
            Float(detection.position.y - start.position.y)
        )
        let interpLen = simd_length(interpDirection)
        guard interpLen > 0.001 else { return true } // Near-zero movement, skip check

        let interpNorm = interpDirection / interpLen

        let endpointDirection = SIMD2<Float>(
            Float(end.position.x - start.position.x),
            Float(end.position.y - start.position.y)
        )
        let endpointLen = simd_length(endpointDirection)
        guard endpointLen > 0.001 else { return true }

        let endpointNorm = endpointDirection / endpointLen

        let dot = simd_dot(interpNorm, endpointNorm)
        if dot < config.minDirectionAlignment {
            return false
        }

        return true
    }
}
