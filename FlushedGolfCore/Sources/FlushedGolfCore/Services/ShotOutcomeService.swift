import CoreGraphics
import Foundation

// MARK: - ShotOutcome

public struct ShotOutcome: Codable, Sendable {
    public let shape: ShotShape
    public let clubPathDegrees: Double // relative to target line (0)
    public let faceAngleDegrees: Double // relative to target line (0)
    public let faceToPathDegrees: Double // face - path
    public let confidence: Double

    public init(
        shape: ShotShape,
        clubPathDegrees: Double,
        faceAngleDegrees: Double,
        confidence: Double
    ) {
        self.shape = shape
        self.clubPathDegrees = clubPathDegrees
        self.faceAngleDegrees = faceAngleDegrees
        self.faceToPathDegrees = faceAngleDegrees - clubPathDegrees
        self.confidence = confidence
    }
}

// MARK: - ShotOutcomeService

public actor ShotOutcomeService {
    public init() {}

    /// Calculate shot outcome based on club tracking data around impact
    /// - Parameters:
    ///   - clubDetections: Array of detections keyed by frame index
    ///   - impactFrameIndex: The index of the impact frame
    ///   - isRightHanded: Whether the golfer is right-handed (affects curve direction)
    public func predictOutcome(
        from clubDetections: [Int: ClubDetection],
        impactFrameIndex: Int,
        isRightHanded: Bool = true
    ) -> ShotOutcome? {
        // 1. Get Impact and Pre-Impact points
        guard let impactDetection = clubDetections[impactFrameIndex],
              let preImpactDetection = clubDetections[impactFrameIndex - 2] ?? clubDetections[impactFrameIndex - 1]
        else {
            return nil
        }

        guard let impactHead = impactDetection.clubHead,
              let preImpactHead = preImpactDetection.clubHead else {
            return nil
        }

        // 2. Calculate Club Path (horizontal deviation from straight down-the-line)
        // Positive = out-to-in (right-to-left for RH), Negative = in-to-out
        let dx = impactHead.boundingBox.midX - preImpactHead.boundingBox.midX
        let dy = impactHead.boundingBox.midY - preImpactHead.boundingBox.midY

        let pathInRadians = atan2(dx, dy) // Horizontal deviation
        let clubPathDegrees = pathInRadians * 180 / .pi

        // 3. Estimate Face Angle from club orientation
        // For simplified model, we estimate face from shaft angle and recent trajectory
        // In reality, this would require detecting the clubface directly
        let postImpactDetection = clubDetections[impactFrameIndex + 1] ?? clubDetections[impactFrameIndex + 2]
        let faceAngleDegrees: Double

        if let postImpact = postImpactDetection?.clubHead {
            // Estimate face from post-impact trajectory change
            let postDx = postImpact.boundingBox.midX - impactHead.boundingBox.midX
            let postDy = postImpact.boundingBox.midY - impactHead.boundingBox.midY
            let postPathRadians = atan2(postDx, postDy)
            faceAngleDegrees = postPathRadians * 180 / .pi
        } else {
            // Fallback: assume square face (face matches path)
            faceAngleDegrees = clubPathDegrees
        }

        // 4. D-Plane Ball Flight Laws
        // Launch direction = 85% face + 15% path
        // Spin axis = face - path (determines curve)
        let horizontalLaunch = faceAngleDegrees * 0.85 + clubPathDegrees * 0.15
        let spinAxis = faceAngleDegrees - clubPathDegrees

        // 5. Calculate curve amount (simplified spin loft model)
        let curveAmount = Float(spinAxis * 1.5) // Amplify for visual effect

        // 6. Classify shot shape using D-Plane principles
        let shape = ShotShape.classify(
            launchDirection: Float(horizontalLaunch),
            lateralDeviation: Float(horizontalLaunch + spinAxis),
            curveAmount: curveAmount
        )

        // 7. Calculate confidence based on detection quality
        let confidence = (Double(impactHead.confidence) + Double(preImpactHead.confidence)) / 2.0

        return ShotOutcome(
            shape: shape,
            clubPathDegrees: clubPathDegrees,
            faceAngleDegrees: faceAngleDegrees,
            confidence: confidence
        )
    }
}
