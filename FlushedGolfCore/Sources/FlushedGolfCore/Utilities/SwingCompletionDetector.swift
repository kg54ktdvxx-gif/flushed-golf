// MARK: - SwingCompletionDetector.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Detects when a golf swing has finished so recording can stop and the clip can be
// trimmed. Every threshold is in seconds or normalized units per second, so the
// detector behaves the same at any frame rate or frame-skip.

import CoreGraphics
import Foundation

// MARK: - SwingCompletionDetector

/// Detects when a golf swing has completed (finish position reached and held).
///
/// Completion conditions, all required at once:
/// 1. Phase: the classifier reports follow-through or finish
/// 2. Pose: wrists above the hips (finish position)
/// 3. Speed: wrist and club head slower than `velocityThreshold`
/// 4. Stability: the above persist for `stabilityDuration`
/// and the downswing must have been seen first, so a swing cannot "complete" at address.
///
/// Coordinates are display space: normalized [0,1], origin top-left, Y down.
///
/// Usage:
/// ```swift
/// var detector = SwingCompletionDetector()
/// for frame in frames {
///     let result = detector.update(
///         frameIndex: frame.index,
///         timestamp: frame.presentationTime,
///         phase: frame.phase,
///         wristPosition: frame.wrist,
///         clubPosition: frame.clubHead,
///         hipHeight: frame.hipY
///     )
///     if result.isComplete { break }
/// }
/// ```
@available(iOS 18, macOS 15, *)
public struct SwingCompletionDetector: Sendable {
    // MARK: - Configuration

    public struct Configuration: Sendable {
        /// How long the finish position must hold to confirm completion (seconds)
        public let stabilityDuration: TimeInterval

        /// Maximum speed (normalized units per second) to consider "stable"
        public let velocityThreshold: CGFloat

        /// Minimum wrist elevation above hip (normalized) for finish position
        public let minWristElevation: CGFloat

        /// Phases that count as completion
        public let completionPhases: Set<SwingPhase>

        /// When false the detector ignores the `phase` argument and works from the wrist alone:
        /// the downswing counts as seen once the wrist moves faster than `downswingSpeedThreshold`,
        /// and any phase counts as a completion phase. Live capture uses this because no shipped
        /// model gives a per-frame phase there (the YOLO phase parser cannot read the classifier's
        /// [1, 9] logits), so a phase-gated detector would never report completion.
        public let phaseGated: Bool

        /// Wrist speed (normalized units per second) that marks the downswing in pose-only mode.
        /// Top to impact is ~0.35 of a portrait frame in ~0.2–0.3 s (about 1.4–1.8/s on average,
        /// faster at the peak); the backswing moves the hands at roughly 0.4–1/s. Jitter is fast
        /// too, which is why the run must also cover `downswingTravel`.
        public let downswingSpeedThreshold: CGFloat

        /// Net wrist travel (normalized) a run of fast samples must cover before it counts as the
        /// downswing in pose-only mode. Top to impact is ~0.3 of the frame height; a keypoint that
        /// jitters out and back is fast for two samples but travels almost nowhere.
        public let downswingTravel: CGFloat

        /// Defaults reproduce the former per-frame values at the 60 Hz rate they were tuned at
        /// (8 frames → 0.133 s, 0.015/frame → 0.9/s).
        public init(
            stabilityDuration: TimeInterval = 8.0 / 60,
            velocityThreshold: CGFloat = 0.9,
            minWristElevation: CGFloat = 0.05,
            completionPhases: Set<SwingPhase> = [.followThrough, .finish],
            phaseGated: Bool = true,
            downswingSpeedThreshold: CGFloat = 1.5,
            downswingTravel: CGFloat = 0.2
        ) {
            self.stabilityDuration = stabilityDuration
            self.velocityThreshold = velocityThreshold
            self.minWristElevation = minWristElevation
            self.completionPhases = completionPhases
            self.phaseGated = phaseGated
            self.downswingSpeedThreshold = downswingSpeedThreshold
            self.downswingTravel = downswingTravel
        }

        public static let `default` = Self()

        /// Live capture without per-frame phases: fast wrist motion, then wrists held high and still.
        public static let poseOnly = Self(phaseGated: false)

        /// The same thresholds with phase gating switched off (for the lenient/strict presets in live capture).
        public var withoutPhaseGating: Self {
            Self(
                stabilityDuration: stabilityDuration,
                velocityThreshold: velocityThreshold,
                minWristElevation: minWristElevation,
                completionPhases: completionPhases,
                phaseGated: false,
                downswingSpeedThreshold: downswingSpeedThreshold,
                downswingTravel: downswingTravel
            )
        }

        /// More lenient settings for shorter swings
        public static let lenient = Self(
            stabilityDuration: 5.0 / 60,
            velocityThreshold: 1.2,
            minWristElevation: 0.0
        )

        /// Stricter settings requiring clear finish position
        public static let strict = Self(
            stabilityDuration: 12.0 / 60,
            velocityThreshold: 0.6,
            minWristElevation: 0.1
        )
    }

    // MARK: - State

    private let config: Configuration
    private var lastTimestamp: TimeInterval?
    private var stableDuration: TimeInterval
    private var stabilityStartFrame: Int?
    private var stabilityStartTimestamp: TimeInterval?
    private var completionFrame: Int?
    private var completionTimestamp: TimeInterval?
    private var swingStarted: Bool

    // Position history for speed calculation
    private var lastWristPosition: CGPoint?
    private var lastClubPosition: CGPoint?
    private var lastClubTimestamp: TimeInterval?

    /// Track if we've seen the downswing (to avoid false early completion)
    private var sawDownswing: Bool

    /// Pose-only mode: wrist position where the current run of fast samples began
    private var fastRunStart: CGPoint?

    // MARK: - Result

    public struct Result: Sendable {
        /// Whether swing completion was detected
        public let isComplete: Bool

        /// Caller's frame index at which the finish position started holding, valid when complete
        public let completionFrame: Int?

        /// Presentation time at which the finish position started holding, valid when complete
        public let completionTimestamp: TimeInterval?

        /// How long the finish position has held so far (seconds)
        public let stabilityDuration: TimeInterval

        /// Current wrist speed (normalized units per second)
        public let wristVelocity: CGFloat

        /// Current club head speed (normalized units per second)
        public let clubVelocity: CGFloat

        /// Whether wrists are elevated above threshold
        public let wristsElevated: Bool

        /// Whether current phase is a completion phase
        public let inCompletionPhase: Bool

        public var debugDescription: String {
            if isComplete {
                return "COMPLETE at frame \(completionFrame ?? -1), t=\(String(format: "%.3f", completionTimestamp ?? -1)) s"
            }
            let phase = inCompletionPhase ? "YES" : "NO"
            let elevated = wristsElevated ? "YES" : "NO"
            return "stability=\(String(format: "%.3f", stabilityDuration)) s, wristV=\(String(format: "%.2f", wristVelocity))/s, clubV=\(String(format: "%.2f", clubVelocity))/s, phase=\(phase), elevated=\(elevated)"
        }
    }

    // MARK: - Initialization

    public init(configuration: Configuration = .default) {
        self.config = configuration
        self.lastTimestamp = nil
        self.stableDuration = 0
        self.stabilityStartFrame = nil
        self.stabilityStartTimestamp = nil
        self.completionFrame = nil
        self.completionTimestamp = nil
        self.swingStarted = false
        self.lastWristPosition = nil
        self.lastClubPosition = nil
        self.lastClubTimestamp = nil
        self.sawDownswing = false
        self.fastRunStart = nil
    }

    // MARK: - Detection

    /// Update detector with a new sample.
    ///
    /// - Parameters:
    ///   - frameIndex: The caller's frame index for this sample (reported back in `completionFrame`)
    ///   - timestamp: Presentation time of the sample, seconds
    ///   - phase: Current swing phase
    ///   - wristPosition: Normalized wrist position (display space, Y down)
    ///   - clubPosition: Normalized club head position, optional
    ///   - hipHeight: Normalized hip Y position for elevation reference
    /// - Returns: Detection result
    public mutating func update(
        frameIndex: Int,
        timestamp: TimeInterval,
        phase: SwingPhase,
        wristPosition: CGPoint,
        clubPosition: CGPoint?,
        hipHeight: CGFloat
    ) -> Result {
        let dt: TimeInterval = lastTimestamp.map { max(0, timestamp - $0) } ?? 0
        defer { lastTimestamp = timestamp }

        // Track swing progress to avoid false early completion
        if config.phaseGated {
            if phase == .toeUp || phase == .midBackswing || phase == .top {
                swingStarted = true
            }
            if phase == .midDownswing || phase == .impact {
                sawDownswing = true
            }
        }

        // If already complete, stay complete
        if let completed = completionFrame {
            return Result(
                isComplete: true,
                completionFrame: completed,
                completionTimestamp: completionTimestamp,
                stabilityDuration: stableDuration,
                wristVelocity: 0,
                clubVelocity: 0,
                wristsElevated: true,
                inCompletionPhase: true
            )
        }

        // Speeds in normalized units per second
        let wristVelocity: CGFloat = if let lastWrist = lastWristPosition, dt > 0 {
            hypot(wristPosition.x - lastWrist.x, wristPosition.y - lastWrist.y) / CGFloat(dt)
        } else {
            0
        }

        let clubVelocity: CGFloat = if let club = clubPosition, let lastClub = lastClubPosition,
                                      let lastClubTime = lastClubTimestamp, timestamp > lastClubTime {
            hypot(club.x - lastClub.x, club.y - lastClub.y) / CGFloat(timestamp - lastClubTime)
        } else {
            wristVelocity // Fall back to the wrist when there is no club data
        }

        if !config.phaseGated {
            if wristVelocity >= config.downswingSpeedThreshold {
                let runStart = fastRunStart ?? lastWristPosition ?? wristPosition
                fastRunStart = runStart
                if hypot(wristPosition.x - runStart.x, wristPosition.y - runStart.y) >= config.downswingTravel {
                    swingStarted = true
                    sawDownswing = true
                }
            } else {
                fastRunStart = nil
            }
        }

        lastWristPosition = wristPosition
        if let club = clubPosition {
            lastClubPosition = club
            lastClubTimestamp = timestamp
        }

        // Completion conditions
        let inCompletionPhase = !config.phaseGated || config.completionPhases.contains(phase)

        // Wrist elevation: lower Y = higher in the image
        let wristElevation = hipHeight - wristPosition.y
        let wristsElevated = wristElevation >= config.minWristElevation

        let velocityStable = wristVelocity < config.velocityThreshold &&
            clubVelocity < config.velocityThreshold

        let allConditionsMet = inCompletionPhase &&
            wristsElevated &&
            velocityStable &&
            sawDownswing

        if allConditionsMet {
            if stabilityStartFrame == nil {
                stabilityStartFrame = frameIndex
                stabilityStartTimestamp = timestamp
            }
            stableDuration += dt
        } else if stableDuration < config.stabilityDuration / 2 {
            // Conditions broke early: start over (a brief glitch close to completion is tolerated)
            stableDuration = 0
            stabilityStartFrame = nil
            stabilityStartTimestamp = nil
        }

        let isComplete = stableDuration + 1e-9 >= config.stabilityDuration
        if isComplete, completionFrame == nil {
            completionFrame = stabilityStartFrame ?? frameIndex
            completionTimestamp = stabilityStartTimestamp ?? timestamp
        }

        return Result(
            isComplete: isComplete,
            completionFrame: completionFrame,
            completionTimestamp: completionTimestamp,
            stabilityDuration: stableDuration,
            wristVelocity: wristVelocity,
            clubVelocity: clubVelocity,
            wristsElevated: wristsElevated,
            inCompletionPhase: inCompletionPhase
        )
    }

    /// Reset detector for a new swing
    public mutating func reset() {
        lastTimestamp = nil
        stableDuration = 0
        stabilityStartFrame = nil
        stabilityStartTimestamp = nil
        completionFrame = nil
        completionTimestamp = nil
        swingStarted = false
        sawDownswing = false
        fastRunStart = nil
        lastWristPosition = nil
        lastClubPosition = nil
        lastClubTimestamp = nil
    }

    // MARK: - Batch Processing

    /// Process a sequence of frames and find swing completion.
    ///
    /// - Parameters:
    ///   - phases: Swing phase per frame
    ///   - wristPositions: Wrist position per frame
    ///   - clubPositions: Club head position per frame (may contain nils)
    ///   - hipHeights: Hip Y per frame
    ///   - timestamps: Presentation time per frame, seconds
    /// - Returns: Frame index where the finish position started holding, or nil
    public mutating func findCompletion(
        phases: [SwingPhase],
        wristPositions: [CGPoint],
        clubPositions: [CGPoint?],
        hipHeights: [CGFloat],
        timestamps: [TimeInterval]
    ) -> Int? {
        reset()
        let count = min(phases.count, wristPositions.count, hipHeights.count, timestamps.count)
        for i in 0 ..< count {
            let clubPos = i < clubPositions.count ? clubPositions[i] : nil
            let result = update(
                frameIndex: i,
                timestamp: timestamps[i],
                phase: phases[i],
                wristPosition: wristPositions[i],
                clubPosition: clubPos,
                hipHeight: hipHeights[i]
            )
            if result.isComplete {
                return result.completionFrame
            }
        }
        return nil
    }
}

// MARK: - Swing Trimming Helper

@available(iOS 18, macOS 15, *)
extension SwingCompletionDetector {
    /// Suggested frame range for a trimmed swing video
    public struct TrimRange: Sendable {
        /// First frame to include (usually 0 or slightly before swing starts)
        public let startFrame: Int

        /// Last frame to include (completion + small buffer)
        public let endFrame: Int

        /// Number of frames in the trimmed range
        public var frameCount: Int {
            endFrame - startFrame + 1
        }
    }

    /// Calculate suggested trim range for swing video
    ///
    /// - Parameters:
    ///   - completionFrame: Frame where swing completed
    ///   - totalFrames: Total frames in video
    ///   - preSwingBuffer: Frames to include before swing (default 5)
    ///   - postSwingBuffer: Frames to include after completion (default 10)
    /// - Returns: Suggested trim range
    public static func trimRange(
        completionFrame: Int,
        totalFrames: Int,
        preSwingBuffer: Int = 5,
        postSwingBuffer: Int = 10
    ) -> TrimRange {
        let start = max(0, 0 - preSwingBuffer) // Usually just 0
        let end = min(totalFrames - 1, completionFrame + postSwingBuffer)

        return TrimRange(startFrame: start, endFrame: end)
    }
}
