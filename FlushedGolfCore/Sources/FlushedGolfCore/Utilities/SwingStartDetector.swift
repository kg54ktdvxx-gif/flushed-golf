// MARK: - SwingStartDetector.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Detects when a golf swing is beginning using pose-based motion analysis.
// Every threshold is in seconds or normalized units per second, so the detector
// behaves the same whether it is fed every frame at 240 fps or every 4th frame.

import CoreGraphics
import CoreMedia
import Foundation

// MARK: - SwingStartDetector

/// Detects when a golf swing is starting from the address position.
///
/// Uses pose-based motion detection to identify the transition from
/// static address position to swing motion. Designed for auto-record triggering.
///
/// Detection signals:
/// 1. Address position detected (hands low, centered)
/// 2. Motion initiated (hands moving toward backswing)
/// 3. Speed threshold exceeded (normalized units per second)
/// 4. Temporal stability (motion sustained for `motionConfirmationDuration`)
///
/// Coordinates are display space: normalized [0,1], origin top-left, Y down.
///
/// Usage:
/// ```swift
/// var detector = SwingStartDetector()
/// for frame in liveFrames {
///     let result = detector.update(
///         frameIndex: frame.index,
///         timestamp: frame.presentationTime,
///         wristPosition: wristPos,
///         shoulderCenter: shoulderCenter,
///         hipHeight: hipY
///     )
///     if result.swingStarted {
///         startRecording(from: result.startTimestamp)
///         break
///     }
/// }
/// ```
@available(iOS 18, macOS 15, watchOS 11, *)
public struct SwingStartDetector: Sendable {
    // MARK: - Configuration

    public struct Configuration: Sendable {
        /// Minimum wrist speed to count as "in motion" (normalized units per second)
        public let motionVelocityThreshold: CGFloat

        /// Maximum wrist speed for "still at address" (normalized units per second)
        public let stillVelocityThreshold: CGFloat

        /// Stillness required before the golfer counts as being at address (seconds)
        public let addressStabilityDuration: TimeInterval

        /// Sustained motion required to confirm the swing has started (seconds)
        public let motionConfirmationDuration: TimeInterval

        /// Maximum hand height for address position (relative to hip, positive = above)
        public let maxAddressHandHeight: CGFloat

        /// Minimum horizontal movement toward backswing to confirm swing
        public let minBackswingHorizontalDelta: CGFloat

        /// Defaults reproduce the former per-frame values at the 60 Hz detection rate
        /// they were tuned at (0.008/frame → 0.48/s, 8 frames → 0.133 s, 3 frames → 0.05 s).
        public init(
            motionVelocityThreshold: CGFloat = 0.48,
            stillVelocityThreshold: CGFloat = 0.24,
            addressStabilityDuration: TimeInterval = 8.0 / 60,
            motionConfirmationDuration: TimeInterval = 3.0 / 60,
            maxAddressHandHeight: CGFloat = 0.15,
            minBackswingHorizontalDelta: CGFloat = 0.02
        ) {
            self.motionVelocityThreshold = motionVelocityThreshold
            self.stillVelocityThreshold = stillVelocityThreshold
            self.addressStabilityDuration = addressStabilityDuration
            self.motionConfirmationDuration = motionConfirmationDuration
            self.maxAddressHandHeight = maxAddressHandHeight
            self.minBackswingHorizontalDelta = minBackswingHorizontalDelta
        }

        public static let `default` = Self()

        /// More sensitive detection (faster trigger, more false positives)
        public static let sensitive = Self(
            motionVelocityThreshold: 0.36,
            stillVelocityThreshold: 0.18,
            addressStabilityDuration: 5.0 / 60,
            motionConfirmationDuration: 2.0 / 60
        )

        /// Conservative detection (slower trigger, fewer false positives)
        public static let conservative = Self(
            motionVelocityThreshold: 0.72,
            stillVelocityThreshold: 0.30,
            addressStabilityDuration: 12.0 / 60,
            motionConfirmationDuration: 5.0 / 60
        )
    }

    // MARK: - State

    public enum DetectorState: Sendable, Equatable {
        /// Waiting for golfer to reach address position
        case waitingForAddress
        /// Golfer is in address position (still, hands low)
        case inAddress
        /// Motion detected, confirming swing start
        case confirmingMotion
        /// Swing has started
        case swingStarted
    }

    private let config: Configuration
    private var state: DetectorState

    // Sample history
    private var lastFrameIndex: Int?
    private var lastTimestamp: TimeInterval?
    private var lastWristPosition: CGPoint?
    private var addressWristPosition: CGPoint?

    // Accumulated durations (seconds)
    private var stillDuration: TimeInterval
    private var motionDuration: TimeInterval

    // Motion tracking
    private var cumulativeHorizontalDelta: CGFloat
    private var motionStartFrame: Int?
    private var motionStartTimestamp: TimeInterval?
    private var swingStartFrame: Int?
    private var swingStartTimestamp: TimeInterval?

    // MARK: - Result

    public struct Result: Sendable {
        /// Whether swing start was detected
        public let swingStarted: Bool

        /// Caller's frame index at which motion began (the sample before the first
        /// moving one), valid when `swingStarted`
        public let startFrame: Int?

        /// Presentation time at which motion began, valid when `swingStarted`
        public let startTimestamp: TimeInterval?

        /// Current detector state
        public let state: DetectorState

        /// Current wrist speed (normalized units per second)
        public let wristVelocity: CGFloat

        /// Accumulated stillness at address (seconds)
        public let addressStability: TimeInterval

        /// Accumulated motion while confirming (seconds)
        public let motionDuration: TimeInterval

        public var debugDescription: String {
            if swingStarted {
                return "SWING STARTED at frame \(startFrame ?? -1), t=\(String(format: "%.3f", startTimestamp ?? -1)) s"
            }
            return "state=\(state), vel=\(String(format: "%.2f", wristVelocity))/s, addr=\(String(format: "%.3f", addressStability)) s, motion=\(String(format: "%.3f", motionDuration)) s"
        }
    }

    // MARK: - Initialization

    public init(configuration: Configuration = .default) {
        self.config = configuration
        self.state = .waitingForAddress
        self.lastFrameIndex = nil
        self.lastTimestamp = nil
        self.lastWristPosition = nil
        self.addressWristPosition = nil
        self.stillDuration = 0
        self.motionDuration = 0
        self.cumulativeHorizontalDelta = 0
        self.motionStartFrame = nil
        self.motionStartTimestamp = nil
        self.swingStartFrame = nil
        self.swingStartTimestamp = nil
    }

    // MARK: - Detection

    /// Update detector with a new sample.
    ///
    /// Samples need not be consecutive frames: every duration below is accumulated from the
    /// time between samples, so frame skipping only coarsens the decision, it does not change it.
    ///
    /// - Parameters:
    ///   - frameIndex: The caller's frame index for this sample (reported back in `startFrame`)
    ///   - timestamp: Presentation time of the sample, seconds
    ///   - wristPosition: Normalized wrist/hands position (display space, Y down)
    ///   - shoulderCenter: Normalized shoulder center position for reference
    ///   - hipHeight: Normalized hip Y position for elevation reference
    ///   - yoloPhase: Optional phase from the image classifier, used as a fast track
    /// - Returns: Detection result
    public mutating func update(
        frameIndex: Int,
        timestamp: TimeInterval,
        wristPosition: CGPoint,
        shoulderCenter: CGPoint,
        hipHeight: CGFloat,
        yoloPhase: SwingPhase? = nil
    ) -> Result {
        let dt: TimeInterval = lastTimestamp.map { max(0, timestamp - $0) } ?? 0
        let previousFrame = lastFrameIndex
        let previousTimestamp = lastTimestamp
        defer {
            lastFrameIndex = frameIndex
            lastTimestamp = timestamp
        }

        // YOLO fast track: a classified address counts double toward stability; a classified
        // backswing while at address is a very strong start signal
        if let yolo = yoloPhase {
            if yolo == .address {
                stillDuration = min(stillDuration + 2 * dt, config.addressStabilityDuration)
                if state == .waitingForAddress, reached(stillDuration, config.addressStabilityDuration) {
                    state = .inAddress
                    addressWristPosition = wristPosition
                }
            } else if yolo == .toeUp || yolo == .midBackswing {
                if state == .inAddress || state == .confirmingMotion {
                    state = .swingStarted
                    swingStartFrame = motionStartFrame ?? previousFrame ?? frameIndex
                    swingStartTimestamp = motionStartTimestamp ?? previousTimestamp ?? timestamp
                }
            }
        }

        // If already detected swing start, stay in that state
        if state == .swingStarted {
            return Result(
                swingStarted: true,
                startFrame: swingStartFrame,
                startTimestamp: swingStartTimestamp,
                state: state,
                wristVelocity: 0,
                addressStability: stillDuration,
                motionDuration: motionDuration
            )
        }

        // Speed in normalized units per second
        let velocity: CGFloat
        let horizontalDelta: CGFloat
        if let lastPos = lastWristPosition, dt > 0 {
            velocity = hypot(wristPosition.x - lastPos.x, wristPosition.y - lastPos.y) / CGFloat(dt)
            horizontalDelta = wristPosition.x - lastPos.x // Positive = moving right (toward backswing for right-hander)
        } else {
            velocity = 0
            horizontalDelta = 0
        }
        lastWristPosition = wristPosition

        // Hands low enough for address: Y increases downward, so low hands = higher Y.
        let handHeight = hipHeight - wristPosition.y // Positive = hands above hip
        let handsLowEnough = handHeight < config.maxAddressHandHeight

        // Hands centered (not already in the backswing)
        let horizontalFromCenter = wristPosition.x - shoulderCenter.x
        let handsCentered = abs(horizontalFromCenter) < 0.2 // Within 20% of center

        switch state {
        case .waitingForAddress:
            if velocity < config.stillVelocityThreshold, handsLowEnough, handsCentered {
                stillDuration += dt
                if reached(stillDuration, config.addressStabilityDuration) {
                    state = .inAddress
                    addressWristPosition = wristPosition
                }
            } else {
                stillDuration = max(0, stillDuration - dt)
            }

        case .inAddress:
            if velocity > config.motionVelocityThreshold {
                // Motion began somewhere between the previous sample and this one
                state = .confirmingMotion
                motionDuration = dt
                cumulativeHorizontalDelta = horizontalDelta
                motionStartFrame = previousFrame ?? frameIndex
                motionStartTimestamp = previousTimestamp ?? timestamp
            } else if velocity > config.stillVelocityThreshold {
                // Some movement but not enough: might be a waggle
                stillDuration = max(0, stillDuration - dt)
                if stillDuration < config.addressStabilityDuration / 2 {
                    state = .waitingForAddress
                }
            } else {
                stillDuration = min(stillDuration + dt, config.addressStabilityDuration * 2)
            }

        case .confirmingMotion:
            if velocity > config.motionVelocityThreshold {
                motionDuration += dt
                cumulativeHorizontalDelta += horizontalDelta

                // For right-handed: positive horizontal delta (hands moving right)
                let movingTowardBackswing = cumulativeHorizontalDelta > config.minBackswingHorizontalDelta

                if reached(motionDuration, config.motionConfirmationDuration), movingTowardBackswing {
                    state = .swingStarted
                    swingStartFrame = motionStartFrame
                    swingStartTimestamp = motionStartTimestamp
                }
            } else if motionDuration < config.motionConfirmationDuration / 2 {
                // Very brief motion: a waggle or false start, back to address
                state = .inAddress
                motionDuration = 0
                cumulativeHorizontalDelta = 0
                motionStartFrame = nil
                motionStartTimestamp = nil
            } else {
                // Had some motion but it stopped: wait for more
                motionDuration = max(0, motionDuration - dt)
                if motionDuration <= 0 {
                    state = .inAddress
                    cumulativeHorizontalDelta = 0
                    motionStartFrame = nil
                    motionStartTimestamp = nil
                }
            }

        case .swingStarted:
            // Already handled above
            break
        }

        return Result(
            swingStarted: state == .swingStarted,
            startFrame: swingStartFrame,
            startTimestamp: swingStartTimestamp,
            state: state,
            wristVelocity: velocity,
            addressStability: stillDuration,
            motionDuration: motionDuration
        )
    }

    /// `accumulated >= required` with a tolerance for the rounding of summed frame durations
    private func reached(_ accumulated: TimeInterval, _ required: TimeInterval) -> Bool {
        accumulated + 1e-9 >= required
    }

    /// Reset detector for next swing
    public mutating func reset() {
        state = .waitingForAddress
        lastFrameIndex = nil
        lastTimestamp = nil
        lastWristPosition = nil
        addressWristPosition = nil
        stillDuration = 0
        motionDuration = 0
        cumulativeHorizontalDelta = 0
        motionStartFrame = nil
        motionStartTimestamp = nil
        swingStartFrame = nil
        swingStartTimestamp = nil
    }

    /// Current detector state
    public var currentState: DetectorState {
        state
    }

    /// Whether currently in address position
    public var isInAddress: Bool {
        state == .inAddress
    }

    /// Whether swing has started
    public var hasSwingStarted: Bool {
        state == .swingStarted
    }

    // MARK: - UI Feedback Helpers

    /// Accumulated stillness so far (seconds), progress toward address detection
    public var currentStability: TimeInterval {
        stillDuration
    }

    /// Stillness required to confirm address (seconds)
    public var requiredStabilityDuration: TimeInterval {
        config.addressStabilityDuration
    }
}
