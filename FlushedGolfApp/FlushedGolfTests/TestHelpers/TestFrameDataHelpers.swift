import CoreMedia
@testable import FlushedGolfCore

/// Test convenience initializer for FrameData.
/// Provides sensible defaults for required params that tests don't care about.
extension FrameData {
    init(
        frameIndex: Int,
        timestamp: TimeInterval,
        pose: FrameKeypoints? = nil,
        pose3D: FrameKeypoints3D? = nil,
        club: ClubDetection? = nil,
        ball: BallDetection? = nil,
        phase: SwingPhase? = nil
    ) {
        self.init(
            frameIndex: frameIndex,
            timestamp: timestamp,
            presentationTime: CMTime(value: Int64(frameIndex), timescale: 240),
            pixelBuffer: nil,
            frameRate: 240.0,
            pose: pose,
            pose3D: pose3D,
            club: club,
            phase: phase.map {
                SwingPhaseDetection(
                    frameIndex: frameIndex,
                    timestamp: timestamp,
                    phase: $0,
                    confidence: 1.0,
                    boundingBox: nil,
                    allConfidences: [$0: 1.0]
                )
            },
            ball: ball
        )
    }
}
