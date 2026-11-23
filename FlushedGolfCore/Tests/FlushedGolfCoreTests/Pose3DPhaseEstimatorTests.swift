// MARK: - Pose3DPhaseEstimatorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for Pose3DBasedPhaseEstimator

@testable import FlushedGolfCore
import Vision
import XCTest

// MARK: - Pose3DPhaseEstimatorTests

@available(iOS 17, macOS 14, *)
final class Pose3DPhaseEstimatorTests: XCTestCase {
    // MARK: - Initialization Tests

    func testDefaultInitialization() {
        let estimator = Pose3DBasedPhaseEstimator()
        XCTAssertEqual(estimator.minReconstructionConfidence, 0.3)
        XCTAssertFalse(estimator.isLeftHanded)
    }

    func testCustomInitialization() {
        let estimator = Pose3DBasedPhaseEstimator(
            minReconstructionConfidence: 0.5,
            isLeftHanded: true
        )
        XCTAssertEqual(estimator.minReconstructionConfidence, 0.5)
        XCTAssertTrue(estimator.isLeftHanded)
    }

    // MARK: - Phase3DEstimate Tests

    func testPhase3DEstimateCreation() {
        let estimate = Phase3DEstimate(
            phase: .impact,
            confidence: 0.85,
            features: nil
        )

        XCTAssertEqual(estimate.phase, .impact)
        XCTAssertEqual(estimate.confidence, 0.85)
        XCTAssertNil(estimate.features)
    }

    func testPhase3DEstimateWithFeatures() {
        let features = Pose3DBasedPhaseEstimator.Swing3DFeatures(
            shoulderRotation: 45.0,
            hipRotation: 30.0,
            xFactor: 15.0,
            spineTilt: 25.0,
            wristHeight: 0.3,
            wristHorizontal: -0.2,
            handSpeed: 5.5
        )

        let estimate = Phase3DEstimate(
            phase: .midBackswing,
            confidence: 0.75,
            features: features
        )

        XCTAssertNotNil(estimate.features)
        XCTAssertEqual(estimate.features?.shoulderRotation, 45.0)
        XCTAssertEqual(estimate.features?.xFactor, 15.0)
    }

    // MARK: - Swing3DFeatures Tests

    func testSwing3DFeaturesCreation() {
        let features = Pose3DBasedPhaseEstimator.Swing3DFeatures(
            shoulderRotation: 90.0,
            hipRotation: 45.0,
            xFactor: 45.0,
            spineTilt: 20.0,
            wristHeight: 0.5,
            wristHorizontal: -0.3,
            handSpeed: nil
        )

        XCTAssertEqual(features.shoulderRotation, 90.0, accuracy: 0.01)
        XCTAssertEqual(features.hipRotation, 45.0, accuracy: 0.01)
        XCTAssertEqual(features.xFactor, 45.0, accuracy: 0.01)
        XCTAssertEqual(features.spineTilt, 20.0, accuracy: 0.01)
        XCTAssertEqual(features.wristHeight, 0.5, accuracy: 0.01)
        XCTAssertEqual(features.wristHorizontal, -0.3, accuracy: 0.01)
        XCTAssertNil(features.handSpeed)
    }

    func testSwing3DFeaturesWithHandSpeed() {
        let features = Pose3DBasedPhaseEstimator.Swing3DFeatures(
            shoulderRotation: 0,
            hipRotation: 0,
            xFactor: 0,
            spineTilt: 0,
            wristHeight: 0,
            wristHorizontal: 0,
            handSpeed: 12.5
        )

        XCTAssertNotNil(features.handSpeed)
        XCTAssertEqual(Double(features.handSpeed ?? 0), 12.5, accuracy: 0.01)
    }

    // MARK: - Empty Sequence Tests

    func testEmptySequenceReturnsEmpty() {
        let estimator = Pose3DBasedPhaseEstimator()
        let results = estimator.estimateSequence(from: [], smoothingWindow: 5)
        XCTAssertTrue(results.isEmpty)
    }

    func testAllNilSequenceReturnsDefaults() {
        let estimator = Pose3DBasedPhaseEstimator()
        let nilObservations: [VNHumanBodyPose3DObservation?] = [nil, nil, nil, nil, nil]
        let results = estimator.estimateSequence(from: nilObservations, smoothingWindow: 3)

        XCTAssertEqual(results.count, 5)
        // When no data, should default to address with low confidence
        for result in results {
            XCTAssertEqual(result.phase, .address)
            XCTAssertLessThanOrEqual(result.confidence, 0.5)
        }
    }

    // MARK: - Temporal Smoothing Logic Tests

    func testTemporalSmoothingWindowSizes() {
        // Test that different window sizes don't crash
        let estimator = Pose3DBasedPhaseEstimator()
        let nilObservations: [VNHumanBodyPose3DObservation?] = Array(repeating: nil, count: 10)

        for windowSize in [1, 3, 5, 7, 11] {
            let results = estimator.estimateSequence(from: nilObservations, smoothingWindow: windowSize)
            XCTAssertEqual(results.count, 10, "Window size \(windowSize) should produce 10 results")
        }
    }

    func testSmoothingWindowLargerThanSequence() {
        let estimator = Pose3DBasedPhaseEstimator()
        let nilObservations: [VNHumanBodyPose3DObservation?] = [nil, nil, nil]

        // Window of 11 with only 3 frames should still work
        let results = estimator.estimateSequence(from: nilObservations, smoothingWindow: 11)
        XCTAssertEqual(results.count, 3)
    }

    // MARK: - SwingPhase Transition Tests

    func testSwingPhaseValues() {
        // Verify all expected phases exist
        let phases: [SwingPhase] = [
            .address,
            .toeUp,
            .midBackswing,
            .top,
            .midDownswing,
            .impact,
            .followThrough,
            .finish
        ]

        for phase in phases {
            // Verify displayName doesn't crash
            XCTAssertFalse(phase.displayName.isEmpty, "Phase \(phase) should have a display name")
        }
    }

    func testSwingPhaseAllCases() {
        // Verify allCases contains all phases (including background)
        XCTAssertEqual(SwingPhase.allCases.count, 9)
        XCTAssertTrue(SwingPhase.allCases.contains(.address))
        XCTAssertTrue(SwingPhase.allCases.contains(.toeUp))
        XCTAssertTrue(SwingPhase.allCases.contains(.midBackswing))
        XCTAssertTrue(SwingPhase.allCases.contains(.top))
        XCTAssertTrue(SwingPhase.allCases.contains(.midDownswing))
        XCTAssertTrue(SwingPhase.allCases.contains(.impact))
        XCTAssertTrue(SwingPhase.allCases.contains(.followThrough))
        XCTAssertTrue(SwingPhase.allCases.contains(.finish))
        XCTAssertTrue(SwingPhase.allCases.contains(.background))
    }

    func testSwingPhaseRawValues() {
        // Verify phases have sequential raw values
        XCTAssertEqual(SwingPhase.address.rawValue, 1)
        XCTAssertEqual(SwingPhase.toeUp.rawValue, 2)
        XCTAssertEqual(SwingPhase.midBackswing.rawValue, 3)
        XCTAssertEqual(SwingPhase.top.rawValue, 4)
        XCTAssertEqual(SwingPhase.midDownswing.rawValue, 5)
        XCTAssertEqual(SwingPhase.impact.rawValue, 6)
        XCTAssertEqual(SwingPhase.followThrough.rawValue, 7)
        XCTAssertEqual(SwingPhase.finish.rawValue, 8)
    }

    // MARK: - Trail Color Tests

    func testSwingPhaseTrailColors() {
        // Verify each phase has a trail color
        for phase in SwingPhase.allCases {
            let color = phase.trailColor
            XCTAssertNotNil(color, "Phase \(phase) should have a trail color")

            // Verify it's a valid color with components
            let components = color.components
            XCTAssertNotNil(components, "Phase \(phase) trail color should have components")
            if let c = components {
                XCTAssertGreaterThanOrEqual(c.count, 3, "Color should have at least RGB components")
            }
        }
    }

    func testTrailColorsAreDifferent() {
        // Key phases should have distinct colors
        let impactColor = SwingPhase.impact.trailColor
        let addressColor = SwingPhase.address.trailColor
        let followThroughColor = SwingPhase.followThrough.trailColor

        // Compare color components (not exact equality due to floating point)
        let impactComponents = impactColor.components ?? []
        let addressComponents = addressColor.components ?? []

        // Impact and address should have different colors
        let colorsAreDifferent = impactComponents.enumerated().contains { index, value in
            guard index < addressComponents.count else { return true }
            return abs(value - addressComponents[index]) > 0.1
        }
        XCTAssertTrue(colorsAreDifferent, "Impact and address should have different trail colors")
    }

    // MARK: - Handedness Tests

    func testLeftHandedConfiguration() {
        let rightHanded = Pose3DBasedPhaseEstimator(isLeftHanded: false)
        let leftHanded = Pose3DBasedPhaseEstimator(isLeftHanded: true)

        XCTAssertFalse(rightHanded.isLeftHanded)
        XCTAssertTrue(leftHanded.isLeftHanded)
    }

    // MARK: - Confidence Tests

    func testPhaseConfidenceRange() {
        let estimate = Phase3DEstimate(
            phase: .top,
            confidence: 0.75,
            features: nil
        )

        XCTAssertGreaterThanOrEqual(estimate.confidence, 0.0)
        XCTAssertLessThanOrEqual(estimate.confidence, 1.0)
    }

    func testPhaseConfidenceClamping() {
        // Confidence should be valid even if given extreme values
        let lowConfidence = Phase3DEstimate(phase: .address, confidence: 0.0, features: nil)
        let highConfidence = Phase3DEstimate(phase: .address, confidence: 1.0, features: nil)

        XCTAssertEqual(lowConfidence.confidence, 0.0)
        XCTAssertEqual(highConfidence.confidence, 1.0)
    }

    // MARK: - Debug Feature Output Tests

    func testDebugFeaturesWithNilObservations() {
        let estimator = Pose3DBasedPhaseEstimator()
        let nilObservations: [VNHumanBodyPose3DObservation?] = [nil, nil, nil]

        // This should not crash
        estimator.debugFeatures(from: nilObservations)
        // Just verify it completes without error
    }

    func testDebugFeaturesWithEmptyArray() {
        let estimator = Pose3DBasedPhaseEstimator()

        // This should not crash
        estimator.debugFeatures(from: [])
        // Just verify it completes without error
    }
}

// MARK: - Helper Extensions for Testing

@available(iOS 17, macOS 14, *)
extension VNHumanBodyPose3DObservation {
    // Note: VNHumanBodyPose3DObservation cannot be easily mocked
    // Real integration tests would require actual video/pose data
}
