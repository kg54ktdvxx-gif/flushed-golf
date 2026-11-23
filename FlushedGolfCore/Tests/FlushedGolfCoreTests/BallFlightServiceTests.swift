// MARK: - BallFlightServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for BallFlightService and related types

@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 15, *)
final class BallFlightServiceTests: XCTestCase {
    // MARK: - Service Configuration Tests

    func testServiceOptions_DefaultValues() {
        // Arrange & Act
        let options = DefaultBallFlightService.BallFlightServiceOptions.default

        // Assert
        XCTAssertTrue(options.useVisionTrajectory, "Vision trajectory should be enabled by default")
        XCTAssertTrue(options.useKalmanSmoothing, "Kalman smoothing should be enabled by default")
        XCTAssertEqual(options.minimumConfidence, 0.5, "Default minimum confidence should be 0.5")
        XCTAssertEqual(options.frameRate, 240, "Default frame rate should be 240 fps")
        XCTAssertEqual(options.postImpactFrameCount, 60, "Default post-impact frame count should be 60")
    }

    func testServiceOptions_CustomValues() {
        // Arrange & Act
        let options = DefaultBallFlightService.BallFlightServiceOptions(
            useVisionTrajectory: false,
            useKalmanSmoothing: false,
            minimumConfidence: 0.7,
            frameRate: 120,
            postImpactFrameCount: 30
        )

        // Assert
        XCTAssertFalse(options.useVisionTrajectory)
        XCTAssertFalse(options.useKalmanSmoothing)
        XCTAssertEqual(options.minimumConfidence, 0.7)
        XCTAssertEqual(options.frameRate, 120)
        XCTAssertEqual(options.postImpactFrameCount, 30)
    }

    func testServiceInitialization_WithDefaultOptions() {
        // Arrange & Act
        let service = DefaultBallFlightService()

        // Assert
        XCTAssertTrue(service.options.useVisionTrajectory)
        XCTAssertTrue(service.options.useKalmanSmoothing)
    }

    func testServiceInitialization_WithCustomOptions() {
        // Arrange
        let customOptions = DefaultBallFlightService.BallFlightServiceOptions(
            useVisionTrajectory: false,
            useKalmanSmoothing: true,
            minimumConfidence: 0.3,
            frameRate: 60,
            postImpactFrameCount: 20
        )

        // Act
        let service = DefaultBallFlightService(options: customOptions)

        // Assert
        XCTAssertFalse(service.options.useVisionTrajectory)
        XCTAssertTrue(service.options.useKalmanSmoothing)
        XCTAssertEqual(service.options.minimumConfidence, 0.3)
        XCTAssertEqual(service.options.frameRate, 60)
    }

    // MARK: - Detection Method Tests

    func testDetectionMethod_Values() {
        // Assert each detection method has correct raw value
        XCTAssertEqual(BallFlightAnalysisResult.DetectionMethod.visionTrajectory.rawValue, "vision_trajectory")
        XCTAssertEqual(BallFlightAnalysisResult.DetectionMethod.yoloWithKalman.rawValue, "yolo_kalman")
        XCTAssertEqual(BallFlightAnalysisResult.DetectionMethod.yoloOnly.rawValue, "yolo_only")
    }

    // MARK: - BallFlightAnalysisResult Tests

    func testBallFlightAnalysisResult_WithValidData() throws {
        // Arrange
        let trajectoryPoints = [
            CGPoint(x: 0.5, y: 0.6),
            CGPoint(x: 0.55, y: 0.55),
            CGPoint(x: 0.6, y: 0.5),
            CGPoint(x: 0.65, y: 0.55),
            CGPoint(x: 0.7, y: 0.6)
        ]

        // Act
        let result = BallFlightAnalysisResult(
            trajectoryPoints: trajectoryPoints,
            smoothedPoints: trajectoryPoints,
            equation: nil,
            confidence: 0.85,
            detectionMethod: .yoloWithKalman,
            estimatedLaunchAngle: 12.5,
            estimatedApex: CGPoint(x: 0.6, y: 0.5),
            frameIndices: [10, 11, 12, 13, 14]
        )

        // Assert
        XCTAssertEqual(result.trajectoryPoints.count, 5)
        XCTAssertEqual(result.smoothedPoints.count, 5)
        XCTAssertNil(result.equation)
        XCTAssertEqual(result.confidence, 0.85, accuracy: 0.01)
        XCTAssertEqual(result.detectionMethod, .yoloWithKalman)
        XCTAssertEqual(try XCTUnwrap(result.estimatedLaunchAngle), 12.5, accuracy: 0.1)
        XCTAssertEqual(result.estimatedApex?.x, 0.6)
        XCTAssertEqual(result.estimatedApex?.y, 0.5)
        XCTAssertEqual(result.frameIndices, [10, 11, 12, 13, 14])
    }

    func testBallFlightAnalysisResult_IsValid() {
        // Arrange - Valid result with enough points
        let validResult = BallFlightAnalysisResult(
            trajectoryPoints: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.6, y: 0.4), CGPoint(x: 0.7, y: 0.5)],
            smoothedPoints: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.6, y: 0.4), CGPoint(x: 0.7, y: 0.5)],
            equation: nil,
            confidence: 0.8,
            detectionMethod: .visionTrajectory,
            estimatedLaunchAngle: 15.0,
            estimatedApex: CGPoint(x: 0.6, y: 0.4),
            frameIndices: [0, 1, 2]
        )

        // Arrange - Invalid result with insufficient points
        let invalidResult = BallFlightAnalysisResult(
            trajectoryPoints: [CGPoint(x: 0.5, y: 0.5)],
            smoothedPoints: [CGPoint(x: 0.5, y: 0.5)],
            equation: nil,
            confidence: 0.3,
            detectionMethod: .yoloOnly,
            estimatedLaunchAngle: nil,
            estimatedApex: nil,
            frameIndices: [0]
        )

        // Assert
        XCTAssertTrue(validResult.isValid, "Result with 3+ points and confidence > 0.5 should be valid")
        XCTAssertFalse(invalidResult.isValid, "Result with 1 point should be invalid")
    }

    // MARK: - BallFlightAnalysisError Tests

    func testBallFlightAnalysisError_ErrorDescriptions() {
        // Assert each error has a description
        XCTAssertNotNil(BallFlightAnalysisError.noBallDetected.localizedDescription)
        XCTAssertNotNil(BallFlightAnalysisError.insufficientFrames.localizedDescription)
        XCTAssertNotNil(BallFlightAnalysisError.analysisTimeout.localizedDescription)

        // Check descriptions contain useful information
        XCTAssertTrue(BallFlightAnalysisError.noBallDetected.localizedDescription.contains("ball"))
        XCTAssertTrue(BallFlightAnalysisError.insufficientFrames.localizedDescription.contains("frame"))
    }

    // MARK: - ParabolaEquation Tests

    func testParabolaEquation_CalculateY() {
        // Arrange - Simple parabola: y = -x² + 2x (apex at x=1, y=1)
        let equation = ParabolaEquation(a: -1.0, b: 2.0, c: 0.0)

        // Act & Assert
        XCTAssertEqual(equation.evaluate(at: 0), 0, accuracy: 0.001, "y(0) should be 0")
        XCTAssertEqual(equation.evaluate(at: 1), 1, accuracy: 0.001, "y(1) should be 1 (apex)")
        XCTAssertEqual(equation.evaluate(at: 2), 0, accuracy: 0.001, "y(2) should be 0")
    }

    func testParabolaEquation_ApexX() {
        // Arrange - Parabola y = -x² + 4x + 3 (apex at x=2)
        let equation = ParabolaEquation(a: -1.0, b: 4.0, c: 3.0)

        // Act & Assert
        XCTAssertEqual(Float(equation.vertex.x), 2.0, accuracy: 0.001, "Apex x should be 2")
    }

    func testParabolaEquation_ApexY() {
        // Arrange - Parabola y = -x² + 4x + 3 (apex at y=7)
        let equation = ParabolaEquation(a: -1.0, b: 4.0, c: 3.0)

        // Act & Assert
        XCTAssertEqual(Float(equation.vertex.y), 7.0, accuracy: 0.001, "Apex y should be 7")
    }

    // MARK: - KalmanBallTracker Tests

    func testKalmanBallTracker_Initialization() {
        // Act
        let tracker = KalmanBallTracker(frameRate: 240)

        // Assert - Initial state should be reset
        XCTAssertNotNil(tracker)
    }

    func testKalmanBallTracker_ProcessDetections_EmptyInput() {
        // Arrange
        let emptyDetections: [(CGPoint, Int, TimeInterval, Float)] = []

        // Act
        let results = KalmanBallTracker.processDetections(emptyDetections, totalFrames: 100, frameRate: 240)

        // Assert
        XCTAssertTrue(results.isEmpty, "Empty input should produce empty output")
    }

    func testKalmanBallTracker_ProcessDetections_SingleDetection() {
        // Arrange
        let detections: [(CGPoint, Int, TimeInterval, Float)] = [
            (CGPoint(x: 0.5, y: 0.5), 10, 0.1, 0.9)
        ]

        // Act
        let results = KalmanBallTracker.processDetections(detections, totalFrames: 100, frameRate: 240)

        // Assert
        XCTAssertEqual(results.count, 1, "Single detection should produce single result")
        XCTAssertEqual(results[0].frameIndex, 10)
        XCTAssertTrue(results[0].wasDetected)
    }

    func testKalmanBallTracker_ProcessDetections_MultipleDetections() {
        // Arrange - Detections with gaps
        let detections: [(CGPoint, Int, TimeInterval, Float)] = [
            (CGPoint(x: 0.50, y: 0.60), 0, 0.0, 0.9),
            (CGPoint(x: 0.55, y: 0.55), 2, 0.008, 0.85),
            (CGPoint(x: 0.60, y: 0.50), 4, 0.016, 0.9),
            (CGPoint(x: 0.65, y: 0.55), 6, 0.025, 0.8)
        ]

        // Act
        let results = KalmanBallTracker.processDetections(detections, totalFrames: 10, frameRate: 240)

        // Assert
        XCTAssertGreaterThanOrEqual(results.count, 4, "Should have at least as many results as detections")

        // Check that results are in frame order
        for i in 1 ..< results.count {
            XCTAssertGreaterThan(
                results[i].frameIndex,
                results[i - 1].frameIndex,
                "Results should be in ascending frame order"
            )
        }
    }

    func testKalmanBallTracker_SmoothedBallPosition_Properties() {
        // Arrange & Act
        let position = KalmanBallTracker.SmoothedBallPosition(
            frameIndex: 42,
            timestamp: 0.175,
            position: CGPoint(x: 0.6, y: 0.4),
            velocity: CGPoint(x: 0.01, y: -0.02),
            positionUncertainty: 0.1,
            wasDetected: true
        )

        // Assert
        XCTAssertEqual(position.frameIndex, 42)
        XCTAssertEqual(position.timestamp, 0.175, accuracy: 0.001)
        XCTAssertEqual(position.position.x, 0.6, accuracy: 0.01)
        XCTAssertEqual(position.position.y, 0.4, accuracy: 0.01)
        XCTAssertEqual(position.velocity.x, 0.01, accuracy: 0.001)
        XCTAssertEqual(position.velocity.y, -0.02, accuracy: 0.001)
        XCTAssertEqual(position.positionUncertainty, 0.1, accuracy: 0.01)
        XCTAssertTrue(position.wasDetected)
    }
}
