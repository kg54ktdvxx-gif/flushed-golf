// MARK: - ClubHeadTracker.swift

// Hybrid club head tracking: YOLO + Vision tracking + geometric extrapolation
//
// Strategy (in priority order):
// 1. YOLO club head detection (highest confidence when available)
// 2. Vision framework tracking (smooth frame-to-frame between YOLO detections)
// 3. Geometric estimation from grip + wrist angle
// 4. Linear interpolation/extrapolation (fallback)
//
// This approach provides smooth trails because:
// - YOLO provides anchor points with high accuracy
// - Vision tracking fills gaps with native iOS object tracking
// - Geometric estimation handles cases where both fail
// - One Euro filter smooths final output

import CoreGraphics
import CoreVideo
import Foundation
import simd
import Vision

// MARK: - ClubHeadTracker

/// Tracks club head through entire swing using hybrid approach.
///
/// **Thread Safety:** All access must occur on `@MainActor`. The 16 mutable state
/// vars (track history, filter state, Vision tracking state) are protected by
/// MainActor isolation rather than locks. This matches actual usage: all callers
/// (CaptureViewModel) are `@MainActor`.
@MainActor
public final class ClubHeadTracker: Sendable {
    // MARK: - Configuration

    /// Estimated club length in normalized coordinates (0-1)
    /// Typical driver: ~45 inches, in frame ~0.35-0.45 of height
    public var clubLengthNormalized: CGFloat = 0.40

    /// Smoothing factor for position (0 = no smoothing, 1 = maximum)
    public var smoothingFactor: CGFloat = 0.3

    /// Maximum frames to interpolate through
    public var maxInterpolationGap: Int = 10

    // MARK: - State

    private var trackHistory: [TrackPoint] = []
    private var lastValidYOLOHead: TrackPoint?
    private var lastGripPosition: CGPoint?
    private var lastWristPosition: CGPoint?

    // MARK: - Vision Tracking

    /// Vision-based object tracker for smooth frame-to-frame tracking
    @available(iOS 18, macOS 15, *)
    private lazy var visionTracker: VisionClubTracker = {
        let tracker = VisionClubTracker()
        tracker.minimumConfidence = 0.3
        tracker.trackingLevel = .accurate
        return tracker
    }()

    /// Whether Vision tracking is currently active
    private var isVisionTrackingActive: Bool = false

    /// Last bounding box used to initialize Vision tracking
    private var lastVisionBoundingBox: CGRect?

    // MARK: - One Euro Filter (Temporal Smoothing)

    private var oneEuroFilterX: OneEuroFilterState?
    private var oneEuroFilterY: OneEuroFilterState?

    /// Enable One Euro filter for extra smoothing (recommended for display)
    public var useOneEuroFilter: Bool = true

    /// One Euro filter parameters
    public var oneEuroMinCutoff: Double = 1.0 // Lower = smoother
    public var oneEuroBeta: Double = 0.007 // Higher = faster response
    public var oneEuroDerivativeCutoff: Double = 1.0

    // MARK: - Types

    public struct TrackPoint: Sendable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let position: CGPoint
        public let confidence: Float
        public let source: Source

        public enum Source: Sendable {
            case yoloDetection // Direct YOLO detection (highest confidence)
            case visionTracking // Apple Vision object tracking (smooth, native)
            case geometricEstimate // Calculated from grip + wrist
            case interpolated // Interpolated between known points
        }
    }

    public struct TrackingResult: Sendable {
        public let clubHeadPosition: CGPoint
        public let gripPosition: CGPoint?
        public let confidence: Float
        public let source: TrackPoint.Source
    }

    // MARK: - Initialization

    public init() {}

    // MARK: - Main Tracking Method

    /// Process a frame and return estimated club head position
    ///
    /// - Parameters:
    ///   - gripDetection: YOLO grip detection (high confidence)
    ///   - clubHeadDetection: YOLO club head detection (may be nil during fast motion)
    ///   - wristPosition: Wrist position from pose estimation
    ///   - frameIndex: Current frame index
    ///   - timestamp: Frame timestamp
    /// - Returns: Tracking result with estimated club head position
    public func track(
        gripDetection: CGRect?,
        clubHeadDetection: CGRect?,
        wristPosition: CGPoint?,
        frameIndex: Int,
        timestamp: TimeInterval
    ) -> TrackingResult {
        // Update state
        if let grip = gripDetection {
            lastGripPosition = CGPoint(x: grip.midX, y: grip.midY)
        }
        if let wrist = wristPosition {
            lastWristPosition = wrist
        }

        // Strategy 1: Use direct YOLO club head detection if available and confident
        if let headBox = clubHeadDetection {
            let headCenter = CGPoint(x: headBox.midX, y: headBox.midY)

            // Validate: head should not be ON TOP of grip (reject only if nearly overlapping)
            // Previous threshold (0.5 * clubLength = 0.20) was too strict and rejected valid
            // detections at address/early backswing where head IS close to grip.
            // Now only reject if head-grip distance < 2% of frame (truly overlapping).
            var isValid = true
            if let grip = lastGripPosition {
                let distance = hypot(headCenter.x - grip.x, headCenter.y - grip.y)
                isValid = distance > 0.02 // Only reject if essentially same position
            }

            if isValid {
                let point = TrackPoint(
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    position: headCenter,
                    confidence: 0.9,
                    source: .yoloDetection
                )
                trackHistory.append(point)
                lastValidYOLOHead = point

                return TrackingResult(
                    clubHeadPosition: applySmoothing(headCenter, timestamp: timestamp),
                    gripPosition: lastGripPosition,
                    confidence: 0.9,
                    source: .yoloDetection
                )
            }
        }

        // Strategy 2: Geometric estimation from grip + wrist
        if let grip = lastGripPosition, let wrist = lastWristPosition {
            let estimated = estimateClubHead(grip: grip, wrist: wrist)

            let point = TrackPoint(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: estimated,
                confidence: 0.6,
                source: .geometricEstimate
            )
            trackHistory.append(point)

            return TrackingResult(
                clubHeadPosition: applySmoothing(estimated, timestamp: timestamp),
                gripPosition: grip,
                confidence: 0.6,
                source: .geometricEstimate
            )
        }

        // Strategy 3: Interpolation from history
        if let interpolated = interpolatePosition(frameIndex: frameIndex, timestamp: timestamp) {
            let point = TrackPoint(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: interpolated,
                confidence: 0.4,
                source: .interpolated
            )
            trackHistory.append(point)

            return TrackingResult(
                clubHeadPosition: applySmoothing(interpolated, timestamp: timestamp),
                gripPosition: lastGripPosition,
                confidence: 0.4,
                source: .interpolated
            )
        }

        // Fallback: use last known position
        if let last = trackHistory.last {
            return TrackingResult(
                clubHeadPosition: last.position,
                gripPosition: lastGripPosition,
                confidence: 0.2,
                source: .interpolated
            )
        }

        // No data at all
        return TrackingResult(
            clubHeadPosition: CGPoint(x: 0.5, y: 0.5),
            gripPosition: nil,
            confidence: 0.0,
            source: .interpolated
        )
    }

    // MARK: - Vision-Enhanced Tracking

    /// Process a frame with Vision tracking enabled
    ///
    /// This method uses Apple Vision's VNTrackObjectRequest to provide smooth
    /// tracking between YOLO detections. Use this for real-time tracking.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame
    ///   - gripDetection: YOLO grip detection (high confidence)
    ///   - clubHeadDetection: YOLO club head detection (may be nil during fast motion)
    ///   - wristPosition: Wrist position from pose estimation
    ///   - frameIndex: Current frame index
    ///   - timestamp: Frame timestamp
    ///   - orientation: Image orientation for Vision framework
    /// - Returns: Tracking result with estimated club head position
    @available(iOS 18, macOS 15, *)
    public func trackWithVision(
        pixelBuffer: CVPixelBuffer,
        gripDetection: CGRect?,
        clubHeadDetection: CGRect?,
        wristPosition: CGPoint?,
        frameIndex: Int,
        timestamp: TimeInterval,
        orientation: CGImagePropertyOrientation = .up
    ) -> TrackingResult {
        // Update state
        if let grip = gripDetection {
            lastGripPosition = CGPoint(x: grip.midX, y: grip.midY)
        }
        if let wrist = wristPosition {
            lastWristPosition = wrist
        }

        // Strategy 1: Use direct YOLO club head detection if available
        if let headBox = clubHeadDetection {
            let headCenter = CGPoint(x: headBox.midX, y: headBox.midY)

            // Validate: head should not be ON TOP of grip (reject only if nearly overlapping)
            // Matches threshold in track() — only reject if head-grip distance < 2% of frame
            var isValid = true
            if let grip = lastGripPosition {
                let distance = hypot(headCenter.x - grip.x, headCenter.y - grip.y)
                isValid = distance > 0.02 // Only reject if essentially same position
            }

            if isValid {
                // Initialize/update Vision tracking with this detection
                visionTracker.initializeTracking(from: headBox, confidence: 0.9)
                isVisionTrackingActive = true
                lastVisionBoundingBox = headBox

                let point = TrackPoint(
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    position: headCenter,
                    confidence: 0.9,
                    source: .yoloDetection
                )
                trackHistory.append(point)
                lastValidYOLOHead = point

                return TrackingResult(
                    clubHeadPosition: applySmoothing(headCenter, timestamp: timestamp),
                    gripPosition: lastGripPosition,
                    confidence: 0.9,
                    source: .yoloDetection
                )
            }
        }

        // Strategy 2: Use Vision tracking if active
        if isVisionTrackingActive {
            if let trackedPosition = visionTracker.track(in: pixelBuffer, orientation: orientation) {
                let confidence = visionTracker.currentConfidence

                // Check if we need to re-initialize
                if visionTracker.needsRedetection {
                    isVisionTrackingActive = false
                }

                let point = TrackPoint(
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    position: trackedPosition,
                    confidence: confidence,
                    source: .visionTracking
                )
                trackHistory.append(point)

                return TrackingResult(
                    clubHeadPosition: applySmoothing(trackedPosition, timestamp: timestamp),
                    gripPosition: lastGripPosition,
                    confidence: confidence,
                    source: .visionTracking
                )
            } else {
                // Vision tracking lost
                isVisionTrackingActive = false
            }
        }

        // Strategy 3: Geometric estimation from grip + wrist
        if let grip = lastGripPosition, let wrist = lastWristPosition {
            let estimated = estimateClubHead(grip: grip, wrist: wrist)

            let point = TrackPoint(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: estimated,
                confidence: 0.6,
                source: .geometricEstimate
            )
            trackHistory.append(point)

            return TrackingResult(
                clubHeadPosition: applySmoothing(estimated, timestamp: timestamp),
                gripPosition: grip,
                confidence: 0.6,
                source: .geometricEstimate
            )
        }

        // Strategy 4: Interpolation from history
        if let interpolated = interpolatePosition(frameIndex: frameIndex, timestamp: timestamp) {
            let point = TrackPoint(
                frameIndex: frameIndex,
                timestamp: timestamp,
                position: interpolated,
                confidence: 0.4,
                source: .interpolated
            )
            trackHistory.append(point)

            return TrackingResult(
                clubHeadPosition: applySmoothing(interpolated, timestamp: timestamp),
                gripPosition: lastGripPosition,
                confidence: 0.4,
                source: .interpolated
            )
        }

        // Fallback: use last known position
        if let last = trackHistory.last {
            return TrackingResult(
                clubHeadPosition: last.position,
                gripPosition: lastGripPosition,
                confidence: 0.2,
                source: .interpolated
            )
        }

        // No data at all
        return TrackingResult(
            clubHeadPosition: CGPoint(x: 0.5, y: 0.5),
            gripPosition: nil,
            confidence: 0.0,
            source: .interpolated
        )
    }

    // MARK: - One Euro Filter Smoothing

    /// Apply One Euro filter smoothing to a position
    private func applySmoothing(_ position: CGPoint, timestamp: TimeInterval) -> CGPoint {
        // First apply basic exponential smoothing
        let basicSmoothed = smooth(position)

        guard useOneEuroFilter else {
            return basicSmoothed
        }

        // Initialize filters if needed (lazy initialization)
        if oneEuroFilterX == nil {
            oneEuroFilterX = OneEuroFilterState(
                minCutoff: oneEuroMinCutoff,
                beta: oneEuroBeta,
                derivativeCutoff: oneEuroDerivativeCutoff
            )
        }
        if oneEuroFilterY == nil {
            oneEuroFilterY = OneEuroFilterState(
                minCutoff: oneEuroMinCutoff,
                beta: oneEuroBeta,
                derivativeCutoff: oneEuroDerivativeCutoff
            )
        }

        // Safety: filters are guaranteed non-nil after lazy initialization above.
        // We need direct access (not let binding) because filter() is mutating.
        guard oneEuroFilterX != nil, oneEuroFilterY != nil else {
            return basicSmoothed
        }

        let filteredX = oneEuroFilterX!.filter(Double(basicSmoothed.x), timestamp: timestamp)
        let filteredY = oneEuroFilterY!.filter(Double(basicSmoothed.y), timestamp: timestamp)

        return CGPoint(x: filteredX, y: filteredY)
    }

    // MARK: - Geometric Estimation

    /// Estimate club head position from grip and wrist
    ///
    /// The club head is along the line from wrist through grip, extended by club length
    private func estimateClubHead(grip: CGPoint, wrist: CGPoint) -> CGPoint {
        // Direction vector from wrist to grip
        let dx = grip.x - wrist.x
        let dy = grip.y - wrist.y

        // Normalize
        let length = hypot(dx, dy)
        guard length > 0.01 else {
            // Wrist and grip too close, use vertical assumption
            return CGPoint(x: grip.x, y: grip.y - clubLengthNormalized)
        }

        let dirX = dx / length
        let dirY = dy / length

        // Extend from grip in same direction by club length
        let headX = grip.x + dirX * clubLengthNormalized
        let headY = grip.y + dirY * clubLengthNormalized

        return CGPoint(x: headX, y: headY)
    }

    // MARK: - Interpolation

    /// Interpolate position from surrounding known points
    private func interpolatePosition(frameIndex: Int, timestamp: TimeInterval) -> CGPoint? {
        guard trackHistory.count >= 2 else { return nil }

        // Find closest point before current frame
        var before: TrackPoint?

        for point in trackHistory.reversed() {
            if point.frameIndex < frameIndex {
                before = point
                break
            }
        }

        // Use velocity-based prediction (we don't have "after" points in real-time)
        guard let b = before else { return nil }

        // Check gap isn't too large
        let gap = frameIndex - b.frameIndex
        if gap > maxInterpolationGap {
            return nil
        }

        // Simple linear extrapolation using recent velocity
        if trackHistory.count >= 3 {
            let recent = Array(trackHistory.suffix(3))
            if recent.count >= 2 {
                let p1 = recent[recent.count - 2]
                let p2 = recent[recent.count - 1]

                let frameDiff = p2.frameIndex - p1.frameIndex
                guard frameDiff > 0 else { return b.position }

                let vx = (p2.position.x - p1.position.x) / CGFloat(frameDiff)
                let vy = (p2.position.y - p1.position.y) / CGFloat(frameDiff)

                let predictedX = b.position.x + vx * CGFloat(gap)
                let predictedY = b.position.y + vy * CGFloat(gap)

                return CGPoint(x: predictedX, y: predictedY)
            }
        }

        return b.position
    }

    // MARK: - Smoothing

    private var smoothedPosition: CGPoint?

    private func smooth(_ position: CGPoint) -> CGPoint {
        guard let prev = smoothedPosition else {
            smoothedPosition = position
            return position
        }

        let smoothed = CGPoint(
            x: prev.x + (position.x - prev.x) * (1 - smoothingFactor),
            y: prev.y + (position.y - prev.y) * (1 - smoothingFactor)
        )
        smoothedPosition = smoothed
        return smoothed
    }

    // MARK: - Reset

    public func reset() {
        trackHistory.removeAll()
        lastValidYOLOHead = nil
        lastGripPosition = nil
        lastWristPosition = nil
        smoothedPosition = nil

        // Reset Vision tracking
        isVisionTrackingActive = false
        lastVisionBoundingBox = nil
        if #available(iOS 18, macOS 15, *) {
            visionTracker.reset()
        }

        // Reset One Euro filters
        oneEuroFilterX = nil
        oneEuroFilterY = nil
    }

    // MARK: - Full Trajectory

    /// Get the complete tracking history
    public var trajectory: [TrackPoint] {
        trackHistory
    }

    // MARK: - Club Head Speed Calculation

    /// Calculate club head speed in mph from tracked positions
    ///
    /// Uses the last N frames to estimate instantaneous speed.
    /// Requires calibration via `frameWidthMeters` for accuracy.
    ///
    /// - Parameters:
    ///   - frameWidthMeters: Real-world width visible in frame (default 1.5m for typical golf setup)
    ///   - windowSize: Number of frames to average over (default 3)
    /// - Returns: Estimated club head speed in mph, or nil if insufficient data
    public func calculateClubHeadSpeed(
        frameWidthMeters: Double = 1.5,
        windowSize: Int = 3
    ) -> Double? {
        guard trackHistory.count >= windowSize + 1 else { return nil }

        let recentPoints = Array(trackHistory.suffix(windowSize + 1))

        var totalSpeed: Double = 0
        var validMeasurements = 0

        for i in 1 ..< recentPoints.count {
            let p1 = recentPoints[i - 1]
            let p2 = recentPoints[i]

            // Calculate distance in normalized coordinates
            let dx = Double(p2.position.x - p1.position.x)
            let dy = Double(p2.position.y - p1.position.y)
            let normalizedDistance = sqrt(dx * dx + dy * dy)

            // Convert to real-world distance
            let realDistanceMeters = normalizedDistance * frameWidthMeters

            // Calculate time delta
            let timeDelta = p2.timestamp - p1.timestamp
            guard timeDelta > 0 else { continue }

            // Calculate speed in m/s, then convert to mph
            let speedMPS = realDistanceMeters / timeDelta
            let speedMPH = speedMPS * 2.23694

            totalSpeed += speedMPH
            validMeasurements += 1
        }

        guard validMeasurements > 0 else { return nil }
        return totalSpeed / Double(validMeasurements)
    }

    /// Calculate peak club head speed during downswing
    ///
    /// Finds the maximum speed in the trajectory, typically at impact.
    ///
    /// - Parameter frameWidthMeters: Real-world width visible in frame
    /// - Returns: Peak speed in mph and the frame index where it occurred
    public func calculatePeakSpeed(
        frameWidthMeters: Double = 1.5
    ) -> (speed: Double, frameIndex: Int)? {
        guard trackHistory.count >= 3 else { return nil }

        var peakSpeed: Double = 0
        var peakFrameIndex = 0

        for i in 1 ..< trackHistory.count {
            let p1 = trackHistory[i - 1]
            let p2 = trackHistory[i]

            let dx = Double(p2.position.x - p1.position.x)
            let dy = Double(p2.position.y - p1.position.y)
            let normalizedDistance = sqrt(dx * dx + dy * dy)
            let realDistanceMeters = normalizedDistance * frameWidthMeters

            let timeDelta = p2.timestamp - p1.timestamp
            guard timeDelta > 0 else { continue }

            let speedMPH = (realDistanceMeters / timeDelta) * 2.23694

            if speedMPH > peakSpeed {
                peakSpeed = speedMPH
                peakFrameIndex = p2.frameIndex
            }
        }

        return peakSpeed > 0 ? (peakSpeed, peakFrameIndex) : nil
    }

    /// Calibrate frame width using golf ball size
    ///
    /// Golf balls are 42.67mm (1.68 inches) in diameter.
    /// If you can detect the ball, use its pixel size to calibrate.
    ///
    /// - Parameters:
    ///   - ballPixelDiameter: Detected ball diameter in pixels
    ///   - frameWidth: Frame width in pixels
    /// - Returns: Estimated frame width in meters
    public static func calibrateFrameWidth(
        ballPixelDiameter: CGFloat,
        frameWidth: CGFloat
    ) -> Double {
        let ballDiameterMeters = 0.04267 // 42.67mm
        let pixelsPerMeter = Double(ballPixelDiameter) / ballDiameterMeters
        return Double(frameWidth) / pixelsPerMeter
    }
}

// MARK: - OneEuroFilterState

/// One Euro Filter state for temporal smoothing
///
/// The One Euro Filter is designed for noisy signals where you want:
/// - Smoothness when the signal is slow
/// - Responsiveness when the signal moves fast
///
/// Reference: https://cristal.univ-lille.fr/~casiez/1euro/
private struct OneEuroFilterState {
    let minCutoff: Double // Minimum cutoff frequency (lower = smoother)
    let beta: Double // Speed coefficient (higher = faster response)
    let derivativeCutoff: Double

    private var x: LowPassFilter
    private var dx: LowPassFilter
    private var lastTime: Double?

    init(minCutoff: Double = 1.0, beta: Double = 0.007, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
        self.x = LowPassFilter()
        self.dx = LowPassFilter()
    }

    mutating func filter(_ value: Double, timestamp: Double) -> Double {
        // Calculate time delta
        let dt: Double = if let last = lastTime {
            timestamp - last
        } else {
            1.0 / 60.0 // Assume 60fps initially
        }
        lastTime = timestamp

        // Avoid division by zero
        guard dt > 0 else { return value }

        // Calculate derivative
        let derivative: Double = if let prevX = x.lastValue {
            (value - prevX) / dt
        } else {
            0
        }

        // Filter derivative
        let edDerivative = dx.filter(derivative, alpha: alpha(cutoff: derivativeCutoff, dt: dt))

        // Calculate adaptive cutoff
        let cutoff = minCutoff + beta * abs(edDerivative)

        // Filter the value
        return x.filter(value, alpha: alpha(cutoff: cutoff, dt: dt))
    }

    private func alpha(cutoff: Double, dt: Double) -> Double {
        let tau = 1.0 / (2.0 * .pi * cutoff)
        return 1.0 / (1.0 + tau / dt)
    }
}

// MARK: - LowPassFilter

/// Simple low-pass filter for One Euro Filter
private struct LowPassFilter {
    var lastValue: Double?

    mutating func filter(_ value: Double, alpha: Double) -> Double {
        if let last = lastValue {
            let filtered = alpha * value + (1 - alpha) * last
            lastValue = filtered
            return filtered
        } else {
            lastValue = value
            return value
        }
    }
}
