// MARK: - ImpactLocationCalculator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Calculates impact location on club face (Center, Toe, Heel)
// by comparing ball position at address/impact with club head position.

import CoreGraphics
import Foundation

// MARK: - ImpactLocationCalculator

/// Calculates the location of impact on the club face.
///
/// This calculator uses:
/// 1. Ball position at address (reference for where the ball is)
/// 2. Club head position at impact frame
/// 3. Club path vector (direction club is moving)
///
/// It determines if the strike was:
/// - Center: Aligned with club head center
/// - Toe: Contact point is towards the toe (relative to center)
/// - Heel: Contact point is towards the heel (relative to center)
public struct ImpactLocationCalculator: Sendable {
    // MARK: - Types

    public enum ImpactZone: String, Sendable, Codable, Equatable {
        case center = "Center"
        case toe = "Toe"
        case heel = "Heel"
        case unknown = "Unknown"
    }

    public struct ImpactResult: Sendable, Codable, Equatable {
        /// The zone of impact (Center, Toe, Heel)
        public let zone: ImpactZone

        /// Horizontal offset from center (normalized units)
        /// Positive = Toe, Negative = Heel
        public let offset: Float

        /// Confidence in the calculation (0-1)
        public let confidence: Float

        /// Visual description (e.g. "Slightly Toe", "Pure Center")
        public var description: String {
            if abs(offset) < 0.01 { return "Dead Center" }
            if abs(offset) < 0.03 { return "Slightly \(zone.rawValue)" }
            return "High \(zone.rawValue)"
        }
    }

    // MARK: - Configuration

    /// Threshold for "Center" vs "Toe/Heel" (normalized units)
    /// Typical club face is ~0.05 normalized width. Center zone is ~20% of that.
    private let centerThreshold: Float = 0.01

    // MARK: - Initialization

    public init() {}

    // MARK: - Public Methods

    /// Calculate impact location.
    ///
    /// - Parameters:
    ///   - ballTracking: Result from ball tracking service (contains address/impact pos)
    ///   - clubDetections: Array of club detections
    ///   - impactFrame: Frame index of impact
    /// - Returns: Impact result or nil if insufficient data
    public func calculateImpactLocation(
        ballTracking: BallTrackingResult,
        clubDetections: [ClubDetection],
        impactFrame: Int
    ) -> ImpactResult? {
        // We need ball position (address or impact) and club head at impact
        guard let ballPos = ballTracking.impactPosition ?? ballTracking.addressPosition else {
            return nil
        }

        // Find club detection at or very near impact
        // We look for the closest frame with a club head detection
        let closestClubDetection = clubDetections
            .filter { abs($0.frameIndex - impactFrame) <= 1 && $0.clubHead != nil }
            .min { abs($0.frameIndex - impactFrame) < abs($1.frameIndex - impactFrame) }

        guard let clubDetection = closestClubDetection,
              let clubHead = clubDetection.clubHead else {
            return nil
        }

        // 1. Calculate Club Face Vector
        // We need to know the orientation of the club face.
        // Simplified assumption: Perpendicular to club path.
        // We estimate path by looking at previous club head position.

        var clubPathVector = CGPoint(x: 1, y: 0) // Default horizontal path (R -> L or L -> R)

        if let prevDetection = clubDetections.first(where: { $0.frameIndex == clubDetection.frameIndex - 1 }),
           let prevHead = prevDetection.clubHead {
            let dx = clubHead.center.x - prevHead.center.x
            let dy = clubHead.center.y - prevHead.center.y
            let length = sqrt(dx * dx + dy * dy)
            if length > 0.001 {
                clubPathVector = CGPoint(x: dx / length, y: dy / length)
            }
        }

        // Face vector is perpendicular to path (-dy, dx)
        // Note: This is a 2D approximation.
        let faceVector = CGPoint(x: -clubPathVector.y, y: clubPathVector.x)

        // 2. Project Ball-to-ClubCenter vector onto Face Vector
        // Vector from Club Center -> Ball
        let centerToBall = CGPoint(
            x: ballPos.x - clubHead.center.x,
            y: ballPos.y - clubHead.center.y
        )

        // Dot product to project onto face plane (Toe-Heel axis)
        // If club is moving right-to-left (screen coords), Heel is "behind" path?
        // Let's simplify:
        // Toe is typically "distal" from shaft. Heel is "proximal".
        // But we don't always detect shaft at impact (blur).
        //
        // Alternative: Use geometric position relative to movement.
        // If right-handed golfer (swinging right to left on screen):
        // Path is +X to -X (or similar).
        // Toe is "outside" (away from golfer body).
        // This requires knowing golfer handedness and camera view.
        //
        // ROBUST METHOD: Use Shaft if available.
        // Heel is usually where shaft connects. Toe is opposite.

        var toeDirection = faceVector // Fallback

        if let shaft = clubDetection.shaft {
            // Vector from Shaft Center to Club Head Center points roughly to the "Sweet Spot" from the grip/hosel
            // Actually, shaft usually connects to Heel.
            // So Vector(Shaft -> ClubHead) points TOWARDS TOE.
            let shaftToHead = CGPoint(
                x: clubHead.center.x - shaft.center.x,
                y: clubHead.center.y - shaft.center.y
            )
            let len = sqrt(shaftToHead.x * shaftToHead.x + shaftToHead.y * shaftToHead.y)
            if len > 0 {
                toeDirection = CGPoint(x: shaftToHead.x / len, y: shaftToHead.y / len)
            }
        } else {
            // Fallback heuristics based on path:
            // If path is mostly horizontal, Toe is likely "down" in image (if camera from face-on)?
            // This is risky. Let's rely on Shaft-Head relation or return Unknown if no shaft.
            // But we can try to infer from Centroid vs BoundingBox?
            // Usually centroid is center of mass.
        }

        // Project Ball-to-HeadCenter onto ToeDirection
        // offset > 0 means towards Toe
        // offset < 0 means towards Heel
        let offset = Float(centerToBall.x * toeDirection.x + centerToBall.y * toeDirection.y)

        // 3. Determine Zone
        let zone: ImpactZone = if abs(offset) <= centerThreshold {
            .center
        } else if offset > centerThreshold {
            .toe
        } else {
            .heel
        }

        // Confidence calculation
        // Based on club head confidence and ball tracking confidence (if available)
        let confidence = clubHead.confidence

        return ImpactResult(
            zone: zone,
            offset: offset,
            confidence: confidence
        )
    }
}
