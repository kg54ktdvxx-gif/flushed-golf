// MARK: - TestHelpers.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Shared test utilities for creating mock data and pixel buffers

import CoreVideo
@testable import FlushedGolf
import FlushedGolfCore
import Foundation
import simd
import XCTest

// MARK: - PixelBufferHelpers

enum PixelBufferHelpers {
    /// Creates a test pixel buffer with specified dimensions
    /// - Parameters:
    ///   - width: Buffer width (default: 1920)
    ///   - height: Buffer height (default: 1080)
    ///   - format: Pixel format (default: BGRA)
    /// - Returns: A new pixel buffer for testing
    static func createPixelBuffer(
        width: Int = 1920,
        height: Int = 1080,
        format: OSType = kCVPixelFormatType_32BGRA
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            format,
            attributes as CFDictionary,
            &pixelBuffer
        )

        return status == kCVReturnSuccess ? pixelBuffer : nil
    }

    /// Creates a pixel buffer and fills it with a solid color
    static func createSolidColorBuffer(
        width: Int = 1920,
        height: Int = 1080,
        red: UInt8 = 0,
        green: UInt8 = 128,
        blue: UInt8 = 0,
        alpha: UInt8 = 255
    ) -> CVPixelBuffer? {
        guard let buffer = createPixelBuffer(width: width, height: height) else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        for y in 0 ..< height {
            let rowStart = baseAddress.advanced(by: y * bytesPerRow)
            for x in 0 ..< width {
                let pixel = rowStart.advanced(by: x * 4).assumingMemoryBound(to: UInt8.self)
                pixel[0] = blue // B
                pixel[1] = green // G
                pixel[2] = red // R
                pixel[3] = alpha // A
            }
        }

        return buffer
    }
}

// MARK: - MockPoseHelpers

enum MockPoseHelpers {
    /// Creates mock 2D keypoints for a single frame
    static func createMockKeypoints(
        frameIndex: Int,
        timestamp: TimeInterval = 0,
        confidence: Float = 0.9
    ) -> FrameKeypoints {
        // Create realistic keypoint positions for a golfer in address position
        var keypoints: [Keypoint2D] = []

        // COCO 17-keypoint format
        keypoints.append(Keypoint2D(x: 0.5, y: 0.1, confidence: confidence)) // 0: nose
        keypoints.append(Keypoint2D(x: 0.48, y: 0.08, confidence: confidence)) // 1: left_eye
        keypoints.append(Keypoint2D(x: 0.52, y: 0.08, confidence: confidence)) // 2: right_eye
        keypoints.append(Keypoint2D(x: 0.45, y: 0.1, confidence: confidence)) // 3: left_ear
        keypoints.append(Keypoint2D(x: 0.55, y: 0.1, confidence: confidence)) // 4: right_ear
        keypoints.append(Keypoint2D(x: 0.45, y: 0.25, confidence: confidence)) // 5: left_shoulder
        keypoints.append(Keypoint2D(x: 0.55, y: 0.25, confidence: confidence)) // 6: right_shoulder
        keypoints.append(Keypoint2D(x: 0.40, y: 0.35, confidence: confidence)) // 7: left_elbow
        keypoints.append(Keypoint2D(x: 0.60, y: 0.35, confidence: confidence)) // 8: right_elbow
        keypoints.append(Keypoint2D(x: 0.38, y: 0.45, confidence: confidence)) // 9: left_wrist
        keypoints.append(Keypoint2D(x: 0.62, y: 0.45, confidence: confidence)) // 10: right_wrist
        keypoints.append(Keypoint2D(x: 0.45, y: 0.50, confidence: confidence)) // 11: left_hip
        keypoints.append(Keypoint2D(x: 0.55, y: 0.50, confidence: confidence)) // 12: right_hip
        keypoints.append(Keypoint2D(x: 0.43, y: 0.65, confidence: confidence)) // 13: left_knee
        keypoints.append(Keypoint2D(x: 0.57, y: 0.65, confidence: confidence)) // 14: right_knee
        keypoints.append(Keypoint2D(x: 0.42, y: 0.85, confidence: confidence)) // 15: left_ankle
        keypoints.append(Keypoint2D(x: 0.58, y: 0.85, confidence: confidence)) // 16: right_ankle

        let boundingBox = NormalizedRect(x: 0.3, y: 0.05, width: 0.4, height: 0.85)

        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: frameIndex,
            timestamp: timestamp,
            keypoints: keypoints,
            boundingBox: boundingBox
        )
    }

    /// Creates a sequence of mock keypoints simulating a swing
    static func createMockSwingSequence(frameCount: Int = 120, frameRate: Double = 240) -> [FrameKeypoints] {
        var frames: [FrameKeypoints] = []

        for i in 0 ..< frameCount {
            let timestamp = Double(i) / frameRate
            frames.append(createMockKeypoints(frameIndex: i, timestamp: timestamp))
        }

        return frames
    }

    /// Creates mock 3D keypoints
    static func createMock3DKeypoints(
        frameIndex: Int,
        timestamp: TimeInterval = 0
    ) -> FrameKeypoints3D {
        var joints: [Joint3D] = []

        // Create joints in JointIndex order (19 joints total)
        let jointPositions: [SIMD3<Float>] = [
            SIMD3<Float>(0, 1.0, 0), // 0: pelvis
            SIMD3<Float>(-0.15, 1.0, 0), // 1: leftHip
            SIMD3<Float>(0.15, 1.0, 0), // 2: rightHip
            SIMD3<Float>(0, 1.15, 0), // 3: spine
            SIMD3<Float>(-0.15, 0.5, 0), // 4: leftKnee
            SIMD3<Float>(0.15, 0.5, 0), // 5: rightKnee
            SIMD3<Float>(0, 1.3, 0), // 6: chest
            SIMD3<Float>(-0.15, 0.1, 0), // 7: leftAnkle
            SIMD3<Float>(0.15, 0.1, 0), // 8: rightAnkle
            SIMD3<Float>(0, 1.45, 0), // 9: neck
            SIMD3<Float>(-0.15, 0.0, 0.1), // 10: leftToe
            SIMD3<Float>(0.15, 0.0, 0.1), // 11: rightToe
            SIMD3<Float>(0, 1.6, 0), // 12: head
            SIMD3<Float>(-0.2, 1.4, 0), // 13: leftShoulder
            SIMD3<Float>(0.2, 1.4, 0), // 14: rightShoulder
            SIMD3<Float>(-0.35, 1.2, 0.1), // 15: leftElbow
            SIMD3<Float>(0.35, 1.2, 0.1), // 16: rightElbow
            SIMD3<Float>(-0.4, 1.0, 0.2), // 17: leftWrist
            SIMD3<Float>(0.4, 1.0, 0.2) // 18: rightWrist
        ]

        for position in jointPositions {
            joints.append(Joint3D(position: position, confidence: 0.9))
        }

        return FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: frameIndex,
            timestamp: timestamp,
            joints: joints,
            rootPosition: SIMD3<Float>(0, 1.0, 0),
            rootOrientation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)),
            reconstructionConfidence: 0.9
        )
    }
}

// MARK: - MockClubHelpers

enum MockClubHelpers {
    /// Creates mock club detection data
    static func createMockClubDetection(
        frameIndex: Int,
        timestamp: TimeInterval = 0,
        headPosition: CGPoint = CGPoint(x: 0.4, y: 0.6),
        confidence: Float = 0.85
    ) -> ClubDetection {
        let clubHeadComponent = ClubComponent(
            type: .clubHead,
            boundingBox: CGRect(
                x: headPosition.x - 0.02,
                y: headPosition.y - 0.02,
                width: 0.04,
                height: 0.04
            ),
            mask: nil,
            confidence: confidence
        )

        let shaftComponent = ClubComponent(
            type: .shaft,
            boundingBox: CGRect(
                x: headPosition.x - 0.01,
                y: headPosition.y - 0.15,
                width: 0.02,
                height: 0.15
            ),
            mask: nil,
            confidence: confidence * 0.9
        )

        return ClubDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            components: [clubHeadComponent, shaftComponent]
        )
    }

    /// Creates a sequence of club detections simulating a swing path
    static func createMockClubTrail(frameCount: Int = 60) -> [ClubDetection] {
        var detections: [ClubDetection] = []

        for i in 0 ..< frameCount {
            // Simulate club head arc during downswing
            let progress = Double(i) / Double(frameCount)
            let x = 0.3 + progress * 0.4 // Move from left to right
            let y = 0.3 + sin(progress * .pi) * 0.4 // Arc up and down

            detections.append(createMockClubDetection(
                frameIndex: i,
                timestamp: Double(i) / 240.0,
                headPosition: CGPoint(x: x, y: y)
            ))
        }

        return detections
    }
}

// MARK: - MockPhaseHelpers

enum MockPhaseHelpers {
    /// Creates mock phase detection
    static func createMockPhaseDetection(
        frameIndex: Int,
        timestamp: TimeInterval = 0,
        phase: SwingPhase,
        confidence: Float = 0.9
    ) -> SwingPhaseDetection {
        SwingPhaseDetection(
            frameIndex: frameIndex,
            timestamp: timestamp,
            phase: phase,
            confidence: confidence,
            boundingBox: CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.8),
            allConfidences: createProbabilities(for: phase, confidence: confidence)
        )
    }

    /// Creates probability distribution for a phase
    private static func createProbabilities(
        for phase: SwingPhase,
        confidence: Float
    ) -> [SwingPhase: Float] {
        var probs: [SwingPhase: Float] = [:]
        let otherConfidence = (1.0 - confidence) / Float(SwingPhase.allCases.count - 1)

        for p in SwingPhase.allCases {
            probs[p] = (p == phase) ? confidence : otherConfidence
        }

        return probs
    }

    /// Creates a full swing phase sequence
    static func createMockSwingPhases() -> [SwingPhaseDetection] {
        let phases: [(SwingPhase, Int)] = [
            (.address, 0),
            (.toeUp, 30),
            (.midBackswing, 60),
            (.top, 90),
            (.midDownswing, 100),
            (.impact, 115),
            (.followThrough, 130),
            (.finish, 160)
        ]

        return phases.map { phase, frame in
            createMockPhaseDetection(
                frameIndex: frame,
                timestamp: Double(frame) / 240.0,
                phase: phase
            )
        }
    }
}

// MARK: - TestSwingBuilder

/// Fluent builder for creating test swing data
@MainActor
final class TestSwingBuilder {
    private var swing: RecordedSwing

    init() {
        // Create a temporary URL for test swings
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("test_swing_\(UUID().uuidString).mov")
        swing = RecordedSwing(videoURL: tempURL, frameRate: 240.0, duration: 3.0)
    }

    func withPoses(_ poses: [FrameKeypoints]) -> TestSwingBuilder {
        if let data = try? JSONEncoder().encode(poses) {
            swing.poses = data
        }
        return self
    }

    func withClubs(_ clubs: [ClubDetection]) -> TestSwingBuilder {
        if let data = try? JSONEncoder().encode(clubs) {
            swing.clubs = data
        }
        return self
    }

    func withPhases(_ phases: [SwingPhaseDetection]) -> TestSwingBuilder {
        if let data = try? JSONEncoder().encode(phases) {
            swing.phases = data
        }
        return self
    }

    func processed() -> TestSwingBuilder {
        swing.isProcessing = false
        return self
    }

    func build() -> RecordedSwing {
        swing
    }
}

// MARK: - PerformanceHelpers

enum PerformanceHelpers {
    /// Measures execution time of an async block
    static func measureAsync(
        iterations: Int = 1,
        block: () async throws -> Void
    ) async throws -> TimeInterval {
        let start = CFAbsoluteTimeGetCurrent()

        for _ in 0 ..< iterations {
            try await block()
        }

        let end = CFAbsoluteTimeGetCurrent()
        return (end - start) / Double(iterations)
    }

    /// Measures memory usage during a block execution
    static func measureMemory(block: () throws -> Void) throws -> (peak: Int, current: Int) {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4

        let beforeResult = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        let beforeMemory = beforeResult == KERN_SUCCESS ? Int(info.resident_size) : 0

        try block()

        let afterResult = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        let afterMemory = afterResult == KERN_SUCCESS ? Int(info.resident_size) : 0

        return (peak: afterMemory, current: afterMemory - beforeMemory)
    }
}
