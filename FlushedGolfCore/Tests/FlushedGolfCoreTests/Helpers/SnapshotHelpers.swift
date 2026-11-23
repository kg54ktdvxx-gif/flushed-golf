// MARK: - SnapshotHelpers.swift

// FlushedGolf - Test Utilities for Snapshot Testing
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import FlushedGolfCore
import Foundation
import SwiftUI

// MARK: - SnapshotMockData

/// Mock data generators for consistent snapshot testing
@available(iOS 18, macOS 15, *)
enum SnapshotMockData {
    // MARK: - Ball Detection Mocks

    /// Creates a single ball detection at center of frame
    static func mockBallDetection(
        frameIndex: Int = 0,
        timestamp: TimeInterval = 0.0,
        x: CGFloat = 0.5,
        y: CGFloat = 0.7,
        width: CGFloat = 0.02,
        height: CGFloat = 0.03,
        confidence: Float = 0.85
    ) -> BallDetection {
        BallDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            boundingBox: CGRect(x: x, y: y, width: width, height: height),
            confidence: confidence
        )
    }

    /// Creates multiple ball detections for trail effect
    static func mockBallTrail(count: Int = 5) -> [BallDetection] {
        (0 ..< count).map { index in
            let progress = CGFloat(index) / CGFloat(count - 1)
            return mockBallDetection(
                frameIndex: index,
                timestamp: Double(index) * 0.004, // 240fps
                x: 0.3 + progress * 0.4, // Move from left to right
                y: 0.8 - progress * 0.3, // Move upward
                confidence: 0.9 - Float(progress) * 0.2
            )
        }
    }

    // MARK: - Club Detection Mocks

    /// Creates a single club detection with all components
    static func mockClubDetection(
        frameIndex: Int = 0,
        timestamp: TimeInterval = 0.0,
        clubHeadX: CGFloat = 0.5,
        clubHeadY: CGFloat = 0.6,
        shaftX: CGFloat = 0.48,
        shaftY: CGFloat = 0.5,
        gripX: CGFloat = 0.45,
        gripY: CGFloat = 0.4
    ) -> ClubDetection {
        let clubHead = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(x: clubHeadX - 0.02, y: clubHeadY - 0.02, width: 0.04, height: 0.04),
            mask: nil,
            confidence: 0.92
        )

        let shaft = ClubComponent(
            type: .shaft,
            boundingBox: CGRect(x: shaftX - 0.01, y: shaftY - 0.05, width: 0.02, height: 0.10),
            mask: nil,
            confidence: 0.88
        )

        let grip = ClubComponent(
            type: .grip,
            boundingBox: CGRect(x: gripX - 0.015, y: gripY - 0.03, width: 0.03, height: 0.06),
            mask: nil,
            confidence: 0.85
        )

        return ClubDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            components: [clubHead, shaft, grip]
        )
    }

    /// Creates a club trail simulating a swing
    static func mockClubTrail(count: Int = 12) -> [ClubDetection] {
        (0 ..< count).map { index in
            let progress = CGFloat(index) / CGFloat(count - 1)

            // Simulate downswing arc
            let angle = .pi * 0.25 + progress * .pi * 0.5 // 45° to 135°
            let radius: CGFloat = 0.25

            let clubHeadX = 0.5 + radius * cos(angle)
            let clubHeadY = 0.5 + radius * sin(angle)

            return mockClubDetection(
                frameIndex: index,
                timestamp: Double(index) * 0.004,
                clubHeadX: clubHeadX,
                clubHeadY: clubHeadY,
                shaftX: clubHeadX - 0.05,
                shaftY: clubHeadY - 0.1,
                gripX: clubHeadX - 0.08,
                gripY: clubHeadY - 0.2
            )
        }
    }

    // MARK: - Skeleton/Pose Mocks

    /// Creates a T-pose skeleton (full body visible)
    static func mockSkeletonTPose() -> FrameKeypoints {
        let keypoints = [
            Keypoint2D(position: SIMD2<Float>(0.5, 0.2), confidence: 0.9), // 0: nose
            Keypoint2D(position: SIMD2<Float>(0.48, 0.18), confidence: 0.9), // 1: leftEye
            Keypoint2D(position: SIMD2<Float>(0.52, 0.18), confidence: 0.9), // 2: rightEye
            Keypoint2D(position: SIMD2<Float>(0.46, 0.17), confidence: 0.8), // 3: leftEar
            Keypoint2D(position: SIMD2<Float>(0.54, 0.17), confidence: 0.8), // 4: rightEar
            Keypoint2D(position: SIMD2<Float>(0.42, 0.35), confidence: 0.95), // 5: leftShoulder
            Keypoint2D(position: SIMD2<Float>(0.58, 0.35), confidence: 0.95), // 6: rightShoulder
            Keypoint2D(position: SIMD2<Float>(0.38, 0.5), confidence: 0.9), // 7: leftElbow
            Keypoint2D(position: SIMD2<Float>(0.62, 0.5), confidence: 0.9), // 8: rightElbow
            Keypoint2D(position: SIMD2<Float>(0.35, 0.65), confidence: 0.85), // 9: leftWrist
            Keypoint2D(position: SIMD2<Float>(0.65, 0.65), confidence: 0.85), // 10: rightWrist
            Keypoint2D(position: SIMD2<Float>(0.45, 0.6), confidence: 0.9), // 11: leftHip
            Keypoint2D(position: SIMD2<Float>(0.55, 0.6), confidence: 0.9), // 12: rightHip
            Keypoint2D(position: SIMD2<Float>(0.44, 0.75), confidence: 0.85), // 13: leftKnee
            Keypoint2D(position: SIMD2<Float>(0.56, 0.75), confidence: 0.85), // 14: rightKnee
            Keypoint2D(position: SIMD2<Float>(0.43, 0.9), confidence: 0.8), // 15: leftAnkle
            Keypoint2D(position: SIMD2<Float>(0.57, 0.9), confidence: 0.8), // 16: rightAnkle
        ]

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: 0,
            timestamp: 0.0,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8),
            clubKeypoints: nil,
            isSmoothed: false
        )
    }

    /// Creates a golf address position skeleton
    static func mockSkeletonAddressPosition() -> FrameKeypoints {
        let keypoints = [
            Keypoint2D(position: SIMD2<Float>(0.5, 0.25), confidence: 0.9), // nose
            Keypoint2D(position: SIMD2<Float>(0.48, 0.23), confidence: 0.9), // leftEye
            Keypoint2D(position: SIMD2<Float>(0.52, 0.23), confidence: 0.9), // rightEye
            Keypoint2D(position: SIMD2<Float>(0.46, 0.22), confidence: 0.8), // leftEar
            Keypoint2D(position: SIMD2<Float>(0.54, 0.22), confidence: 0.8), // rightEar
            Keypoint2D(position: SIMD2<Float>(0.43, 0.38), confidence: 0.95), // leftShoulder
            Keypoint2D(position: SIMD2<Float>(0.57, 0.38), confidence: 0.95), // rightShoulder
            Keypoint2D(position: SIMD2<Float>(0.40, 0.50), confidence: 0.9), // leftElbow (bent)
            Keypoint2D(position: SIMD2<Float>(0.60, 0.50), confidence: 0.9), // rightElbow (bent)
            Keypoint2D(position: SIMD2<Float>(0.42, 0.62), confidence: 0.85), // leftWrist (holding club)
            Keypoint2D(position: SIMD2<Float>(0.58, 0.62), confidence: 0.85), // rightWrist
            Keypoint2D(position: SIMD2<Float>(0.45, 0.65), confidence: 0.9), // leftHip
            Keypoint2D(position: SIMD2<Float>(0.55, 0.65), confidence: 0.9), // rightHip
            Keypoint2D(position: SIMD2<Float>(0.44, 0.78), confidence: 0.85), // leftKnee (slightly bent)
            Keypoint2D(position: SIMD2<Float>(0.56, 0.78), confidence: 0.85), // rightKnee
            Keypoint2D(position: SIMD2<Float>(0.43, 0.92), confidence: 0.8), // leftAnkle
            Keypoint2D(position: SIMD2<Float>(0.57, 0.92), confidence: 0.8), // rightAnkle
        ]

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: 0,
            timestamp: 0.0,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.35, y: 0.15, width: 0.3, height: 0.8),
            clubKeypoints: nil,
            isSmoothed: false
        )
    }

    /// Creates a partial skeleton (lower body obscured, low confidence)
    static func mockSkeletonPartial() -> FrameKeypoints {
        let keypoints = [
            Keypoint2D(position: SIMD2<Float>(0.5, 0.2), confidence: 0.85), // nose
            Keypoint2D(position: SIMD2<Float>(0.48, 0.18), confidence: 0.82), // leftEye
            Keypoint2D(position: SIMD2<Float>(0.52, 0.18), confidence: 0.80), // rightEye
            Keypoint2D(position: SIMD2<Float>(0.46, 0.17), confidence: 0.75), // leftEar
            Keypoint2D(position: SIMD2<Float>(0.54, 0.17), confidence: 0.73), // rightEar
            Keypoint2D(position: SIMD2<Float>(0.42, 0.35), confidence: 0.88), // leftShoulder
            Keypoint2D(position: SIMD2<Float>(0.58, 0.35), confidence: 0.86), // rightShoulder
            Keypoint2D(position: SIMD2<Float>(0.38, 0.5), confidence: 0.70), // leftElbow
            Keypoint2D(position: SIMD2<Float>(0.62, 0.5), confidence: 0.68), // rightElbow
            Keypoint2D(position: SIMD2<Float>(0.35, 0.65), confidence: 0.55), // leftWrist
            Keypoint2D(position: SIMD2<Float>(0.65, 0.65), confidence: 0.52), // rightWrist
            Keypoint2D(position: SIMD2<Float>(0.45, 0.6), confidence: 0.45), // leftHip (low conf)
            Keypoint2D(position: SIMD2<Float>(0.55, 0.6), confidence: 0.42), // rightHip
            Keypoint2D(position: SIMD2<Float>(0.44, 0.75), confidence: 0.25), // leftKnee (very low)
            Keypoint2D(position: SIMD2<Float>(0.56, 0.75), confidence: 0.22), // rightKnee
            Keypoint2D(position: SIMD2<Float>(0.43, 0.9), confidence: 0.15), // leftAnkle (barely detected)
            Keypoint2D(position: SIMD2<Float>(0.57, 0.9), confidence: 0.12), // rightAnkle
        ]

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: 0,
            timestamp: 0.0,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8),
            clubKeypoints: nil,
            isSmoothed: false
        )
    }

    // MARK: - Ball Flight Mocks

    /// Creates a trajectory with apex (parabolic arc)
    static func mockBallFlightTrajectory(pointCount: Int = 20) -> [CGPoint] {
        (0 ..< pointCount).map { index in
            let progress = CGFloat(index) / CGFloat(pointCount - 1)

            // Parabolic trajectory: y = -4(x-0.5)^2 + 1
            let x = 0.2 + progress * 0.6 // Move from 0.2 to 0.8
            let normalizedX = (x - 0.2) / 0.6 // Normalize to 0-1
            let y = 0.7 - 4 * pow(normalizedX - 0.5, 2) * 0.4 // Apex at middle

            return CGPoint(x: x, y: y)
        }
    }

    /// Creates a flat trajectory (line drive)
    static func mockBallFlightFlat(pointCount: Int = 15) -> [CGPoint] {
        (0 ..< pointCount).map { index in
            let progress = CGFloat(index) / CGFloat(pointCount - 1)

            let x = 0.3 + progress * 0.5
            let y = 0.65 + sin(progress * .pi) * 0.05 // Slight arc

            return CGPoint(x: x, y: y)
        }
    }

    /// Creates a short trajectory (chip shot)
    static func mockBallFlightShort(pointCount: Int = 10) -> [CGPoint] {
        (0 ..< pointCount).map { index in
            let progress = CGFloat(index) / CGFloat(pointCount - 1)

            let x = 0.4 + progress * 0.3
            let normalizedX = (x - 0.4) / 0.3
            let y = 0.75 - 4 * pow(normalizedX - 0.5, 2) * 0.15

            return CGPoint(x: x, y: y)
        }
    }

    /// Creates mock flight metrics
    static func mockFlightMetrics(
        carry: Double = 265.0,
        total: Double = 285.0,
        apex: Double = 95.0,
        flightTime: Double = 6.2,
        launchAngle: Double = 12.5,
        launchSpeed: Double = 172.0,
        spinRate: Double = 2850,
        shape: String = "fade"
    ) -> FlightMetrics {
        FlightMetrics(
            carryDistance: Float(carry),
            totalDistance: Float(total),
            apexHeight: Float(apex),
            timeToApex: Float(flightTime) / 2.0,
            totalFlightTime: Float(flightTime),
            descentAngle: 42.0, // Hardcoded estimate
            lateralDeviation: shape == "fade" ? 8.5 : -8.5,
            shotShape: shape == "fade" ? .fade : .draw,
            rollDistance: Float(total - carry),
            landingSpeed: Float(launchSpeed) * 0.8 // Hardcoded estimate
        )
    }

    // MARK: - Swing Plane Mocks

    /// Creates swing plane configuration for driver
    static func mockSwingPlaneDriver() -> SwingPlaneConfiguration {
        SwingPlaneConfiguration(
            clubCategory: .driver,
            customPlaneAngle: 50.0, // (52+48)/2
            customTolerance: 2.0, // (52-48)/2
            lineLength: 0.8
        )
    }

    /// Creates swing plane configuration for iron
    static func mockSwingPlaneIron() -> SwingPlaneConfiguration {
        SwingPlaneConfiguration(
            clubCategory: .midIron, // mapped from .iron (legacy) which likely meant midIron
            customPlaneAngle: 56.0, // (58+54)/2
            customTolerance: 2.0, // (58-54)/2
            lineLength: 0.75
        )
    }

    /// Creates swing plane configuration for wedge
    static func mockSwingPlaneWedge() -> SwingPlaneConfiguration {
        SwingPlaneConfiguration(
            clubCategory: .wedge,
            customPlaneAngle: 63.0, // (65+61)/2
            customTolerance: 2.0, // (65-61)/2
            lineLength: 0.7
        )
    }
}

// MARK: - View Rendering Utilities

@available(iOS 18, macOS 15, *)
extension View {
    /// Renders a view with a specific size for snapshot testing
    func snapshotFrame(width: CGFloat, height: CGFloat) -> some View {
        self
            .frame(width: width, height: height)
            .background(Color.black) // Black background like video player
    }
}

// MARK: - SnapshotConfiguration

@available(iOS 18, macOS 15, *)
enum SnapshotConfiguration {
    /// Standard iPhone device configurations
    static let iPhone15Pro = ViewImageConfig.iPhone15Pro
    static let iPhone15ProMax = ViewImageConfig.iPhone15ProMax
    static let iPhoneSE = ViewImageConfig.iPhoneSE

    /// Common video aspect ratios
    static let portrait1080p = CGSize(width: 1080, height: 1920)
    static let landscape1080p = CGSize(width: 1920, height: 1080)
    static let portrait4K = CGSize(width: 2160, height: 3840)

    /// Tolerance for image comparison (accounts for rendering differences)
    static let defaultTolerance: Float = 0.02 // 2% pixel difference allowed
    static let strictTolerance: Float = 0.001 // 0.1% for critical tests
}

// MARK: - ViewImageConfig

@available(iOS 18, macOS 15, *)
struct ViewImageConfig {
    static let iPhone15Pro = (width: 393.0, height: 852.0)
    static let iPhone15ProMax = (width: 430.0, height: 932.0)
    static let iPhoneSE = (width: 375.0, height: 667.0)
}
