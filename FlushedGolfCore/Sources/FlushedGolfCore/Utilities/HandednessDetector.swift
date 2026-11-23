// MARK: - HandednessDetector.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Automatic handedness detection from pose data

import CoreGraphics
import Foundation

// MARK: - GolferHandedness

/// Represents whether a golfer is left or right handed
public enum GolferHandedness: String, Codable, Sendable {
    case rightHanded = "right"
    case leftHanded = "left"

    /// Whether this is left-handed
    public var isLeftHanded: Bool {
        self == .leftHanded
    }

    /// Display name for UI
    public var displayName: String {
        switch self {
        case .rightHanded: "Right-Handed"
        case .leftHanded: "Left-Handed"
        }
    }
}

// MARK: - HandednessDetector

/// Detects golfer handedness from pose data.
///
/// # Detection Method
/// The detector analyzes the golf swing motion to determine handedness:
///
/// 1. **Hand Position at Address**: For right-handed golfers (face-on view),
///    the left hand is higher on the grip (closer to target). Vice versa for lefties.
///
/// 2. **Backswing Direction**: Right-handers move hands to the right of the screen
///    during backswing. Left-handers move to the left.
///
/// 3. **Body Rotation**: Right-handers rotate torso clockwise (from camera's view)
///    during backswing. Left-handers rotate counter-clockwise.
///
/// # Camera Orientation
/// This assumes face-on camera view (camera facing the golfer, perpendicular to target line).
/// Down-the-line views may give different results.
///
/// # Usage
/// ```swift
/// let detector = HandednessDetector()
/// let result = detector.detectHandedness(from: poseFrames)
/// print("Detected: \(result.handedness.displayName), confidence: \(result.confidence)")
/// ```
public struct HandednessDetector: Sendable {
    // MARK: - Types

    /// Result of handedness detection
    public struct DetectionResult: Sendable {
        /// Detected handedness
        public let handedness: GolferHandedness

        /// Confidence in detection (0-1)
        public let confidence: Float

        /// Diagnostic: which signals contributed to detection
        public let signals: [DetectionSignal]
    }

    /// Individual detection signals
    public struct DetectionSignal: Sendable {
        public let name: String
        public let value: Float // Positive = right-handed, Negative = left-handed
        public let weight: Float
    }

    // MARK: - Configuration

    /// Minimum frames needed for detection
    private let minimumFrames: Int = 10

    /// Weight for hand position signal
    private let handPositionWeight: Float = 0.3

    /// Weight for swing direction signal
    private let swingDirectionWeight: Float = 0.5

    /// Weight for body rotation signal
    private let bodyRotationWeight: Float = 0.2

    // MARK: - Initialization

    public init() {}

    // MARK: - Public Methods

    /// Detect handedness from a sequence of pose frames.
    ///
    /// - Parameter frames: Array of 2D pose keypoints
    /// - Returns: Detection result with handedness and confidence
    public func detectHandedness(from frames: [FrameKeypoints]) -> DetectionResult {
        guard frames.count >= minimumFrames else {
            // Default to right-handed with low confidence
            return DetectionResult(
                handedness: .rightHanded,
                confidence: 0.2,
                signals: []
            )
        }

        var signals: [DetectionSignal] = []

        // Signal 1: Hand position at "address" (first frames)
        let addressHandSignal = analyzeAddressHandPosition(frames: Array(frames.prefix(5)))
        if let signal = addressHandSignal {
            signals.append(signal)
        }

        // Signal 2: Swing direction (which way hands move during backswing)
        let swingDirSignal = analyzeSwingDirection(frames: frames)
        if let signal = swingDirSignal {
            signals.append(signal)
        }

        // Signal 3: Body rotation direction
        let rotationSignal = analyzeBodyRotation(frames: frames)
        if let signal = rotationSignal {
            signals.append(signal)
        }

        // Combine signals with weights
        var totalScore: Float = 0
        var totalWeight: Float = 0

        for signal in signals {
            totalScore += signal.value * signal.weight
            totalWeight += signal.weight
        }

        let averageScore = totalWeight > 0 ? totalScore / totalWeight : 0

        // Determine handedness from average score
        // Positive = right-handed, Negative = left-handed
        let handedness: GolferHandedness = averageScore >= 0 ? .rightHanded : .leftHanded

        // Confidence based on magnitude of average score
        // Higher magnitude = higher confidence
        let confidence = min(1.0, abs(averageScore))

        return DetectionResult(
            handedness: handedness,
            confidence: confidence,
            signals: signals
        )
    }

    // MARK: - Private Analysis Methods

    /// Analyze hand position at address.
    /// For right-handers: left hand is typically higher (lower Y in image coords) and more toward center.
    private func analyzeAddressHandPosition(frames: [FrameKeypoints]) -> DetectionSignal? {
        var leftHandHigherCount = 0
        var rightHandHigherCount = 0

        for frame in frames {
            let keypoints = frame.keypoints

            let leftWrist = keypoints[KeypointIndex.leftWrist.rawValue]
            let rightWrist = keypoints[KeypointIndex.rightWrist.rawValue]

            guard leftWrist.confidence > 0.3, rightWrist.confidence > 0.3 else {
                continue
            }

            // In image coordinates, lower Y = higher in image
            // For right-handed golfer, left hand is on top of grip
            // In face-on view, the hand on top is typically slightly higher
            if leftWrist.y < rightWrist.y {
                leftHandHigherCount += 1
            } else {
                rightHandHigherCount += 1
            }
        }

        let total = leftHandHigherCount + rightHandHigherCount
        guard total > 0 else { return nil }

        // Left hand higher suggests right-handed (left hand on top = right-handed grip)
        let score = Float(leftHandHigherCount - rightHandHigherCount) / Float(total)

        return DetectionSignal(
            name: "addressHandPosition",
            value: score,
            weight: handPositionWeight
        )
    }

    /// Analyze which direction hands move during backswing.
    /// Right-handers: hands move right in the frame during backswing.
    private func analyzeSwingDirection(frames: [FrameKeypoints]) -> DetectionSignal? {
        guard frames.count >= 10 else { return nil }

        // Find mid-point (approximate top of backswing)
        let midIndex = frames.count / 2

        // Compare hand X position: start vs mid
        let startFrames = Array(frames.prefix(5))
        let midFrames = Array(frames[midIndex ..< min(midIndex + 5, frames.count)])

        func averageHandX(_ frames: [FrameKeypoints]) -> Float? {
            var total: Float = 0
            var count: Float = 0

            for frame in frames {
                let leftWrist = frame.keypoints[KeypointIndex.leftWrist.rawValue]
                let rightWrist = frame.keypoints[KeypointIndex.rightWrist.rawValue]

                if leftWrist.confidence > 0.3 {
                    total += leftWrist.x
                    count += 1
                }
                if rightWrist.confidence > 0.3 {
                    total += rightWrist.x
                    count += 1
                }
            }

            return count > 0 ? total / count : nil
        }

        guard let startX = averageHandX(startFrames),
              let midX = averageHandX(midFrames) else {
            return nil
        }

        // Positive deltaX = hands moved right = right-handed backswing
        let deltaX = midX - startX

        // Normalize: typical swing moves hands 0.2-0.4 normalized units
        let score = deltaX / 0.3

        return DetectionSignal(
            name: "swingDirection",
            value: min(1, max(-1, score)),
            weight: swingDirectionWeight
        )
    }

    /// Analyze body rotation direction.
    /// Right-handers rotate clockwise (from camera view) during backswing.
    private func analyzeBodyRotation(frames: [FrameKeypoints]) -> DetectionSignal? {
        guard frames.count >= 10 else { return nil }

        let startFrames = Array(frames.prefix(5))
        let midFrames = Array(frames[(frames.count / 2) ..< min((frames.count / 2) + 5, frames.count)])

        func shoulderAngle(_ frames: [FrameKeypoints]) -> Float? {
            var totalAngle: Float = 0
            var count: Float = 0

            for frame in frames {
                let leftShoulder = frame.keypoints[KeypointIndex.leftShoulder.rawValue]
                let rightShoulder = frame.keypoints[KeypointIndex.rightShoulder.rawValue]

                guard leftShoulder.confidence > 0.3, rightShoulder.confidence > 0.3 else {
                    continue
                }

                let dx = rightShoulder.x - leftShoulder.x
                let dy = rightShoulder.y - leftShoulder.y
                let angle = atan2(dy, dx)

                totalAngle += angle
                count += 1
            }

            return count > 0 ? totalAngle / count : nil
        }

        guard let startAngle = shoulderAngle(startFrames),
              let midAngle = shoulderAngle(midFrames) else {
            return nil
        }

        // Positive angle change = clockwise rotation = right-handed
        let angleChange = midAngle - startAngle

        // Normalize: typical rotation is 0.3-0.8 radians
        let score = angleChange / 0.5

        return DetectionSignal(
            name: "bodyRotation",
            value: min(1, max(-1, score)),
            weight: bodyRotationWeight
        )
    }
}

// MARK: - Extension for FrameKeypoints

extension HandednessDetector {
    /// Convenience method to detect handedness from 3D frames
    public func detectHandedness(from frames3D: [FrameKeypoints3D]) -> DetectionResult {
        // Convert 3D frames to 2D-like analysis
        // For 3D, we can use the X coordinates directly

        guard frames3D.count >= minimumFrames else {
            return DetectionResult(
                handedness: .rightHanded,
                confidence: 0.2,
                signals: []
            )
        }

        var signals: [DetectionSignal] = []

        // Signal 1: Analyze swing direction from 3D hand positions
        if let signal = analyzeSwingDirection3D(frames: frames3D) {
            signals.append(signal)
        }

        // Signal 2: Analyze hip rotation direction
        if let signal = analyzeHipRotation3D(frames: frames3D) {
            signals.append(signal)
        }

        // Combine signals
        var totalScore: Float = 0
        var totalWeight: Float = 0

        for signal in signals {
            totalScore += signal.value * signal.weight
            totalWeight += signal.weight
        }

        let averageScore = totalWeight > 0 ? totalScore / totalWeight : 0
        let handedness: GolferHandedness = averageScore >= 0 ? .rightHanded : .leftHanded
        let confidence = min(1.0, abs(averageScore))

        return DetectionResult(
            handedness: handedness,
            confidence: confidence,
            signals: signals
        )
    }

    private func analyzeSwingDirection3D(frames: [FrameKeypoints3D]) -> DetectionSignal? {
        guard frames.count >= 10 else { return nil }

        let startIdx = 0
        let midIdx = frames.count / 2

        guard let startLeftWrist = frames[startIdx].leftWrist?.position,
              let startRightWrist = frames[startIdx].rightWrist?.position,
              let midLeftWrist = frames[midIdx].leftWrist?.position,
              let midRightWrist = frames[midIdx].rightWrist?.position else {
            return nil
        }

        let startX = (startLeftWrist.x + startRightWrist.x) / 2
        let midX = (midLeftWrist.x + midRightWrist.x) / 2

        // Positive = moved right (toward trail side for right-hander)
        let deltaX = midX - startX
        let score = deltaX / 0.3 // Normalize by typical movement

        return DetectionSignal(
            name: "swingDirection3D",
            value: min(1, max(-1, score)),
            weight: 0.6
        )
    }

    private func analyzeHipRotation3D(frames: [FrameKeypoints3D]) -> DetectionSignal? {
        guard frames.count >= 10,
              let startHipVector = frames[0].hipVector,
              let midHipVector = frames[frames.count / 2].hipVector else {
            return nil
        }

        // Hip vector change indicates rotation direction
        // Right-handers: hips close (rotate toward trail side) during backswing
        let startAngle = atan2(startHipVector.z, startHipVector.x)
        let midAngle = atan2(midHipVector.z, midHipVector.x)

        let angleChange = midAngle - startAngle
        let score = angleChange / 0.5 // Normalize

        return DetectionSignal(
            name: "hipRotation3D",
            value: min(1, max(-1, score)),
            weight: 0.4
        )
    }
}
