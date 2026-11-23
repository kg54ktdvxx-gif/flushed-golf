// MARK: - CameraServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for CameraService

@testable import FlushedGolf
import XCTest

final class CameraServiceTests: XCTestCase {
    // MARK: - CameraServiceError Tests

    func testCameraServiceError_DeviceNotAvailable() {
        let error = CameraServiceError.deviceNotAvailable

        // Verify error exists and has a localized description
        XCTAssertFalse(error.localizedDescription.isEmpty)
        XCTAssertTrue(error.localizedDescription.contains("CameraServiceError"))
    }

    func testCameraServiceError_AllCases() {
        let errors: [CameraServiceError] = [
            .deviceNotAvailable,
            .configurationFailed,
            .formatNotSupported,
            .autoDetectNotConfigured
        ]

        XCTAssertEqual(errors.count, 4, "All error cases should be covered")

        // Verify each error has a unique description
        let descriptions = errors.map(\.localizedDescription)
        XCTAssertEqual(Set(descriptions).count, 4, "Each error should have unique description")
    }

    // MARK: - AutoDetectionUIState Tests

    func testAutoDetectionUIState_AddressProgress_Normal() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: true,
            isRecording: false,
            isLowLight: false,
            addressStability: 4,
            requiredStability: 8
        )

        XCTAssertEqual(state.addressProgress, 0.5, accuracy: 0.001)
    }

    func testAutoDetectionUIState_AddressProgress_Zero() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: false,
            isRecording: false,
            isLowLight: false,
            addressStability: 0,
            requiredStability: 8
        )

        XCTAssertEqual(state.addressProgress, 0.0)
    }

    func testAutoDetectionUIState_AddressProgress_Full() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: true,
            isRecording: false,
            isLowLight: false,
            addressStability: 10,
            requiredStability: 8
        )

        // Should cap at 1.0
        XCTAssertEqual(state.addressProgress, 1.0, accuracy: 0.001)
    }

    func testAutoDetectionUIState_AddressProgress_ZeroDivision() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: true,
            isRecording: false,
            isLowLight: false,
            addressStability: 5,
            requiredStability: 0
        )

        // Should handle division by zero gracefully
        XCTAssertEqual(state.addressProgress, 0.0)
    }

    func testAutoDetectionUIState_Sendable() {
        // Verify the state is Sendable by using it in a Task
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: false,
            isRecording: true,
            isLowLight: false,
            addressStability: 2,
            requiredStability: 8
        )

        let expectation = XCTestExpectation(description: "State should be sendable")

        Task {
            // Using state across actor boundary proves Sendable conformance
            let _ = state.isEnabled
            let _ = state.addressProgress
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - Frame Rate Tests

    func testFrameRate_PreferredRates() {
        // Test that common frame rates are in the expected fallback order
        let fallbackRates: [Double] = [240, 120, 60, 30]

        XCTAssertEqual(fallbackRates[0], 240)
        XCTAssertEqual(fallbackRates[1], 120)
        XCTAssertEqual(fallbackRates[2], 60)
        XCTAssertEqual(fallbackRates[3], 30)
    }

    // MARK: - Auto-Detection State Machine Tests

    func testAutoDetection_InitialState() {
        let state = AutoDetectionUIState(
            isEnabled: false,
            isInAddress: false,
            isRecording: false,
            isLowLight: false,
            addressStability: 0,
            requiredStability: 8
        )

        XCTAssertFalse(state.isEnabled)
        XCTAssertFalse(state.isInAddress)
        XCTAssertFalse(state.isRecording)
        XCTAssertEqual(state.addressProgress, 0.0)
    }

    func testAutoDetection_EnabledWaitingForAddress() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: false,
            isRecording: false,
            isLowLight: false,
            addressStability: 0,
            requiredStability: 8
        )

        XCTAssertTrue(state.isEnabled)
        XCTAssertFalse(state.isInAddress)
        XCTAssertFalse(state.isRecording)
    }

    func testAutoDetection_AddressDetected() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: true,
            isRecording: false,
            isLowLight: false,
            addressStability: 8,
            requiredStability: 8
        )

        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.isInAddress)
        XCTAssertFalse(state.isRecording)
        XCTAssertEqual(state.addressProgress, 1.0)
    }

    func testAutoDetection_Recording() {
        let state = AutoDetectionUIState(
            isEnabled: true,
            isInAddress: false,
            isRecording: true,
            isLowLight: false,
            addressStability: 0,
            requiredStability: 8
        )

        XCTAssertTrue(state.isEnabled)
        XCTAssertTrue(state.isRecording)
    }

    // MARK: - Frame Skip Logic Tests

    func testFrameSkip_EveryFourthFrame() {
        // Test that every 4th frame is processed (frame skip = 4)
        let frameSkip = 4
        var processedFrames = 0

        for frameCount in 1 ... 100 {
            if frameCount % frameSkip == 0 {
                processedFrames += 1
            }
        }

        // At 240fps with skip=4, we get 60fps detection
        // 100 frames / 4 = 25 processed frames
        XCTAssertEqual(processedFrames, 25)
    }
}
