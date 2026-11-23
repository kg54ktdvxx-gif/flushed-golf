// MARK: - TestPipelineFactory.swift

// FlushedGolfCoreTests

@testable import FlushedGolfCore
import Foundation

/// Helper factory to create SwingAnalysisPipeline for testing.
enum TestPipelineFactory {
    /// Creates a pipeline with production services.
    static func createPipeline() -> SwingAnalysisPipeline {
        print("TestPipelineFactory: Creating pipeline...")
        let pipeline = SwingAnalysisPipeline(
            poseService: VisionPose2DService(minConfidence: 0.3),
            clubService: YOLOClubDetectionService(),
            ballFlightService: DefaultBallFlightService(),
            phaseService: YOLOSwingPhaseService(),
            pose3DService: TemporalPose3DService(),
            biomechanicsService: StandardBiomechanicsService()
        )
        print("TestPipelineFactory: Pipeline created.")
        return pipeline
    }
}

// MARK: - Mocks for services if needed

// (Adding internal mock implementations here if actual services are too heavy for certain tests)
