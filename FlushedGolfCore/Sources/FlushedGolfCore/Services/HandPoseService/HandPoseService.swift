// MARK: - HandPoseService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Hand pose detection service for precise grip anchor and club direction.
// Uses Apple's DetectHumanHandPoseRequest (iOS 18+) or VNDetectHumanHandPoseRequest.

import CoreVideo
import Foundation
import os.log
import simd
import Vision

private let handPoseLogger = Logger(subsystem: "com.flushedgolf.core", category: "HandPose")

// MARK: - HandPoseData

/// Detected hand pose with 21 joints per hand.
///
/// Vision provides 21 hand landmarks:
/// - Wrist (1)
/// - Thumb (4): CMC, MCP, IP, TIP
/// - Index-Pinky (4 each × 4 fingers = 16): MCP, PIP, DIP, TIP
public struct HandPoseData: Sendable {
    /// Which hand (left or right)
    public enum Chirality: String, Sendable {
        case left
        case right
        case unknown
    }

    /// Hand chirality
    public let chirality: Chirality

    /// Wrist position (normalized 0-1)
    public let wrist: SIMD2<Float>

    /// All 21 joint positions (normalized 0-1)
    /// Index 0 = wrist, 1-4 = thumb, 5-8 = index, 9-12 = middle, 13-16 = ring, 17-20 = pinky
    public let joints: [SIMD2<Float>]

    /// Joint confidences
    public let confidences: [Float]

    /// Overall hand detection confidence
    public let confidence: Float

    /// Metacarpophalangeal (MCP) joint positions for grip estimation
    /// These are the knuckles - most stable reference points for grip
    public var mcpJoints: [SIMD2<Float>] {
        guard joints.count >= 21 else { return [] }
        return [
            joints[5], // Index MCP
            joints[9], // Middle MCP
            joints[13], // Ring MCP
            joints[17] // Pinky MCP
        ]
    }

    /// Grip center (average of wrist and MCP joints)
    /// More accurate than body-pose wrist for club attachment
    public var gripCenter: SIMD2<Float> {
        let allPoints = [wrist] + mcpJoints
        let sum = allPoints.reduce(SIMD2<Float>.zero, +)
        return sum / Float(allPoints.count)
    }

    /// Grip direction vector (wrist to middle MCP)
    /// Points along the club shaft direction
    public var gripDirection: SIMD2<Float>? {
        guard joints.count >= 10 else { return nil }
        let middleMCP = joints[9]
        let dir = middleMCP - wrist
        let len = simd_length(dir)
        guard len > 0.001 else { return nil }
        return dir / len
    }

    /// Grip angle (radians, 0 = pointing right, π/2 = pointing up)
    public var gripAngle: Float? {
        guard let dir = gripDirection else { return nil }
        return atan2(dir.y, dir.x)
    }
}

// MARK: - HandPoseService

/// Service for detecting hand poses in video frames.
///
/// # Golf Application
///
/// Hand pose provides:
/// 1. **Precise grip anchor** - MCP joints are more stable than body-pose wrist
/// 2. **Club shaft direction** - Wrist-to-MCP vector indicates club angle
/// 3. **Grip type detection** - Finger positions reveal grip style (overlap, interlock)
///
/// # Usage
///
/// ```swift
/// let service = HandPoseService()
/// let hands = try await service.detectHands(pixelBuffer: frame)
///
/// if let leadHand = hands.first(where: { $0.chirality == .left }) {
///     let gripAnchor = leadHand.gripCenter
///     let clubDirection = leadHand.gripDirection
/// }
/// ```
///
/// # Performance
///
/// - Typical: 8-15ms per frame
/// - Request both hands with `maximumHandCount = 2`
/// - Consider running every 2-4 frames during live capture
@available(iOS 17, macOS 14, *)
public final class HandPoseService: Sendable {
    /// Maximum hands to detect (1 or 2)
    private let maximumHandCount: Int

    // MARK: - Joint Name Mappings

    /// All 21 hand joint names in order
    private static let jointNames: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]

    // MARK: - Initialization

    /// Create hand pose service
    /// - Parameter maximumHandCount: Max hands to detect (default 2 for both golfer hands)
    public init(maximumHandCount: Int = 2) {
        self.maximumHandCount = min(max(maximumHandCount, 1), 4)
    }

    // MARK: - Detection

    /// Detect hand poses in a pixel buffer.
    ///
    /// - Parameters:
    ///   - pixelBuffer: Video frame
    ///   - orientation: Image orientation
    /// - Returns: Array of detected hands (0-2 typically)
    public func detectHands(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) async throws -> [HandPoseData] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                // Autoreleasepool: GCD background queues don't have automatic pools.
                // Vision framework creates autoreleased objects that accumulate without this.
                autoreleasepool {
                    do {
                        let request = VNDetectHumanHandPoseRequest()
                        request.maximumHandCount = self.maximumHandCount

                        let handler = VNImageRequestHandler(
                            cvPixelBuffer: pixelBuffer,
                            orientation: orientation,
                            options: [:]
                        )

                        try handler.perform([request])

                        guard let observations = request.results, !observations.isEmpty else {
                            continuation.resume(returning: [])
                            return
                        }

                        let hands = observations.compactMap { self.extractHandData($0) }
                        continuation.resume(returning: hands)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// Detect hands in a FrameData structure.
    public func detectHands(frame: FrameData) async throws -> [HandPoseData] {
        guard let pixelBuffer = frame.pixelBuffer else {
            return []
        }
        return try await detectHands(pixelBuffer: pixelBuffer)
    }

    // MARK: - Private Helpers

    /// Extract hand data from Vision observation
    private func extractHandData(_ observation: VNHumanHandPoseObservation) -> HandPoseData? {
        var joints: [SIMD2<Float>] = []
        var confidences: [Float] = []

        // Extract all 21 joints
        for jointName in Self.jointNames {
            if let point = try? observation.recognizedPoint(jointName) {
                // Vision coordinates: (0,0) at bottom-left, Y up
                // Convert to top-left origin
                joints.append(SIMD2<Float>(Float(point.x), Float(1.0 - point.y)))
                confidences.append(Float(point.confidence))
            } else {
                joints.append(.zero)
                confidences.append(0)
            }
        }

        guard joints.count == 21, !joints.isEmpty else { return nil }

        // Get wrist position
        let wrist = joints[0]

        // Determine chirality
        let chirality = determineChirality(observation)

        // Calculate overall confidence
        let validConfidences = confidences.filter { $0 > 0.1 }
        let avgConfidence = validConfidences.isEmpty ? 0 : validConfidences.reduce(0, +) / Float(validConfidences.count)

        return HandPoseData(
            chirality: chirality,
            wrist: wrist,
            joints: joints,
            confidences: confidences,
            confidence: avgConfidence
        )
    }

    /// Determine if hand is left or right
    private func determineChirality(_ observation: VNHumanHandPoseObservation) -> HandPoseData.Chirality {
        // iOS 17+ provides chirality directly
        switch observation.chirality {
        case .left:
            return .left
        case .right:
            return .right
        case .unknown:
            return .unknown
        @unknown default:
            return .unknown
        }
    }
}

// MARK: - GripAnchor

/// Combined grip anchor from both hands for club attachment.
///
/// For a golf grip:
/// - Lead hand (left for right-handed): Primary anchor
/// - Trail hand (right for right-handed): Secondary reference
public struct GripAnchor: Sendable, Codable {
    /// Primary grip point (normalized coordinates)
    public let position: SIMD2<Float>

    /// Club shaft direction (unit vector, normalized coords)
    public let direction: SIMD2<Float>

    /// Confidence (0-1)
    public let confidence: Float

    /// Which hand(s) contributed
    public let source: Source

    public enum Source: String, Sendable, Codable {
        case leadHand = "lead"
        case trailHand = "trail"
        case bothHands = "both"
        case bodyPoseWrist = "body_wrist" // Fallback
    }

    public init(position: SIMD2<Float>, direction: SIMD2<Float>, confidence: Float, source: Source) {
        self.position = position
        self.direction = direction
        self.confidence = confidence
        self.source = source
    }

    // MARK: - Codable (SIMD2<Float> needs manual encoding)

    private enum CodingKeys: String, CodingKey {
        case posX, posY, dirX, dirY, confidence, source
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        position = SIMD2(try c.decode(Float.self, forKey: .posX),
                         try c.decode(Float.self, forKey: .posY))
        direction = SIMD2(try c.decode(Float.self, forKey: .dirX),
                          try c.decode(Float.self, forKey: .dirY))
        confidence = try c.decode(Float.self, forKey: .confidence)
        source = try c.decode(Source.self, forKey: .source)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(position.x, forKey: .posX)
        try c.encode(position.y, forKey: .posY)
        try c.encode(direction.x, forKey: .dirX)
        try c.encode(direction.y, forKey: .dirY)
        try c.encode(confidence, forKey: .confidence)
        try c.encode(source, forKey: .source)
    }
}

// MARK: - GripAnchorCalculator

/// Calculates grip anchor from hand poses and/or body pose.
///
/// Priority:
/// 1. Both hands detected → average of MCP joints
/// 2. Lead hand only → lead hand grip center
/// 3. Trail hand only → trail hand grip center
/// 4. No hands → fall back to body pose wrist midpoint
@available(iOS 17, macOS 14, *)
public struct GripAnchorCalculator {
    /// Calculate grip anchor from detected hands.
    ///
    /// - Parameters:
    ///   - hands: Detected hand poses
    ///   - isRightHanded: Whether golfer is right-handed (default true)
    ///   - bodyPoseWrists: Optional fallback wrist positions from body pose
    /// - Returns: Best available grip anchor
    public static func calculateGripAnchor(
        hands: [HandPoseData],
        isRightHanded: Bool = true,
        bodyPoseWrists: (left: SIMD2<Float>?, right: SIMD2<Float>?)? = nil
    ) -> GripAnchor? {
        let leadChirality: HandPoseData.Chirality = isRightHanded ? .left : .right
        let trailChirality: HandPoseData.Chirality = isRightHanded ? .right : .left

        let leadHand = hands.first { $0.chirality == leadChirality && $0.confidence > 0.3 }
        let trailHand = hands.first { $0.chirality == trailChirality && $0.confidence > 0.3 }

        // Case 1: Both hands
        if let lead = leadHand, let trail = trailHand {
            let position = (lead.gripCenter + trail.gripCenter) / 2.0
            let direction = lead.gripDirection ?? trail.gripDirection ?? SIMD2<Float>(0, -1)
            let confidence = (lead.confidence + trail.confidence) / 2.0

            return GripAnchor(
                position: position,
                direction: direction,
                confidence: confidence,
                source: .bothHands
            )
        }

        // Case 2: Lead hand only
        if let lead = leadHand {
            return GripAnchor(
                position: lead.gripCenter,
                direction: lead.gripDirection ?? SIMD2<Float>(0, -1),
                confidence: lead.confidence,
                source: .leadHand
            )
        }

        // Case 3: Trail hand only
        if let trail = trailHand {
            return GripAnchor(
                position: trail.gripCenter,
                direction: trail.gripDirection ?? SIMD2<Float>(0, -1),
                confidence: trail.confidence * 0.8, // Lower confidence for trail-only
                source: .trailHand
            )
        }

        // Case 4: Fallback to body pose
        if let wrists = bodyPoseWrists,
           let left = wrists.left,
           let right = wrists.right {
            let position = (left + right) / 2.0
            let direction = simd_normalize(left - right) // Perpendicular to hand line

            return GripAnchor(
                position: position,
                direction: SIMD2<Float>(-direction.y, direction.x), // Rotate 90°
                confidence: 0.5, // Lower confidence for body-pose fallback
                source: .bodyPoseWrist
            )
        }

        return nil
    }
}

// MARK: - Factory Extension

@available(iOS 17, macOS 14, *)
extension HandPoseService {
    /// Shared instance detecting up to 2 hands
    public static let shared = HandPoseService(maximumHandCount: 2)

    /// Single-hand instance for performance-critical paths
    public static let singleHand = HandPoseService(maximumHandCount: 1)
}
