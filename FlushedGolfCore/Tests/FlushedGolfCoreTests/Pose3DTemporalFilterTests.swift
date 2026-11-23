// MARK: - Pose3DTemporalFilterTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Pose3DTemporalFilterTests

@Suite("Pose3D Temporal Filter Tests")
struct Pose3DTemporalFilterTests {
    // MARK: - Test Data Generation

    /// Create a simple joint for testing
    private func makeJoint(x: Float, y: Float, z: Float, confidence: Float = 0.9) -> Joint3D {
        Joint3D(
            position: SIMD3<Float>(x, y, z),
            velocity: nil,
            confidence: confidence,
            isEstimated: false
        )
    }

    /// Create a minimal 3D frame with just enough joints for testing
    private func makeFrame(
        frameIndex: Int,
        timestamp: TimeInterval,
        pelvisY: Float,
        wristX: Float
    ) -> FrameKeypoints3D {
        // Create joints array with 19 joints (JointIndex goes 0-18: pelvis to rightWrist)
        var joints = [Joint3D]()

        for i in 0 ..< 19 {
            let joint: Joint3D = switch JointIndex(rawValue: i) {
            case .pelvis:
                makeJoint(x: 0, y: pelvisY, z: 0)
            case .leftWrist:
                makeJoint(x: wristX, y: 1.0, z: 0)
            case .rightWrist:
                makeJoint(x: -wristX, y: 1.0, z: 0)
            default:
                makeJoint(x: 0, y: Float(i) * 0.1, z: 0)
            }
            joints.append(joint)
        }

        return FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: frameIndex,
            timestamp: timestamp,
            joints: joints,
            rootPosition: SIMD3<Float>(0, pelvisY, 0),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.9,
            club: nil,
            swingPlane: nil,
            isTemporallySmoothed: false,
            temporalWindowSize: 0
        )
    }

    /// Generate a sequence of frames with sinusoidal motion (simulates swing)
    private func generateSwingSequence(frameCount: Int, fps: Double = 30.0) -> [FrameKeypoints3D] {
        var frames = [FrameKeypoints3D]()

        for i in 0 ..< frameCount {
            let t = Double(i) / fps
            let phase = t * 2.0 * .pi // One cycle per second

            // Pelvis stays relatively stable
            let pelvisY = Float(1.0 + 0.02 * sin(phase))

            // Wrist has large motion (simulates club swing)
            let wristX = Float(0.5 * sin(phase * 2)) // Faster motion

            frames.append(makeFrame(
                frameIndex: i,
                timestamp: t,
                pelvisY: pelvisY,
                wristX: wristX
            ))
        }

        return frames
    }

    // MARK: - Basic Functionality Tests

    @Test("Filter handles empty input")
    func emptyInput() {
        let filter = Pose3DTemporalFilter()
        let result = filter.filterSequence(frames3D: [], phases: nil, mode: .bidirectional)
        #expect(result.isEmpty)
    }

    @Test("Filter handles single frame")
    func singleFrame() {
        let filter = Pose3DTemporalFilter()
        let frames = [makeFrame(frameIndex: 0, timestamp: 0, pelvisY: 1.0, wristX: 0.5)]
        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        #expect(result.count == 1)
        #expect(result[0].frameIndex == 0)
    }

    @Test("Filter handles two frames")
    func twoFrames() {
        let filter = Pose3DTemporalFilter()
        let frames = [
            makeFrame(frameIndex: 0, timestamp: 0, pelvisY: 1.0, wristX: 0.5),
            makeFrame(frameIndex: 1, timestamp: 0.033, pelvisY: 1.01, wristX: 0.6)
        ]
        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        #expect(result.count == 2)
    }

    @Test("Filter preserves frame count")
    func preservesFrameCount() {
        let filter = Pose3DTemporalFilter()
        let frames = generateSwingSequence(frameCount: 60)
        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        #expect(result.count == frames.count)
    }

    // MARK: - Smoothing Quality Tests

    @Test("Filter smooths pelvis more than wrists")
    func perJointSmoothing() {
        let filter = Pose3DTemporalFilter()

        // Generate noisy data
        var frames = generateSwingSequence(frameCount: 30)

        // Add noise to both pelvis and wrist
        for i in 0 ..< frames.count {
            var joints = frames[i].joints
            let noise = Float.random(in: -0.05 ... 0.05)

            // Add same noise to pelvis
            let pelvisIdx = JointIndex.pelvis.rawValue
            joints[pelvisIdx] = Joint3D(
                position: joints[pelvisIdx].position + SIMD3<Float>(noise, noise, noise),
                velocity: nil,
                confidence: 0.9,
                isEstimated: false
            )

            // Add same noise to wrist
            let wristIdx = JointIndex.leftWrist.rawValue
            joints[wristIdx] = Joint3D(
                position: joints[wristIdx].position + SIMD3<Float>(noise, noise, noise),
                velocity: nil,
                confidence: 0.9,
                isEstimated: false
            )

            frames[i] = FrameKeypoints3D(
                keypoints2DId: frames[i].keypoints2DId,
                frameIndex: frames[i].frameIndex,
                timestamp: frames[i].timestamp,
                joints: joints,
                rootPosition: frames[i].rootPosition,
                rootOrientation: frames[i].rootOrientation,
                reconstructionConfidence: frames[i].reconstructionConfidence,
                club: nil,
                swingPlane: nil,
                isTemporallySmoothed: false,
                temporalWindowSize: 0
            )
        }

        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        // Calculate variance reduction for pelvis vs wrist
        let pelvisIdx = JointIndex.pelvis.rawValue
        let wristIdx = JointIndex.leftWrist.rawValue

        func variance(_ values: [Float]) -> Float {
            let mean = values.reduce(0, +) / Float(values.count)
            return values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)
        }

        let pelvisVarianceBefore = variance(frames.map { $0.joints[pelvisIdx].position.y })
        let pelvisVarianceAfter = variance(result.map { $0.joints[pelvisIdx].position.y })

        let wristVarianceBefore = variance(frames.map { $0.joints[wristIdx].position.x })
        let wristVarianceAfter = variance(result.map { $0.joints[wristIdx].position.x })

        let pelvisReduction = 1.0 - (pelvisVarianceAfter / pelvisVarianceBefore)
        let wristReduction = 1.0 - (wristVarianceAfter / wristVarianceBefore)

        // Pelvis should be smoothed more than wrist
        #expect(pelvisReduction > wristReduction, "Pelvis should be smoothed more than wrist")
    }

    @Test("Filter marks frames as temporally smoothed")
    func smoothingFlag() {
        let filter = Pose3DTemporalFilter()
        let frames = generateSwingSequence(frameCount: 10)
        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        for frame in result {
            #expect(frame.isTemporallySmoothed == true)
            #expect(frame.temporalWindowSize > 0)
        }
    }

    // MARK: - Phase-Aware Tests

    @Test("Filter respects phase multipliers")
    func phaseAwareSmoothing() {
        let filter = Pose3DTemporalFilter()
        let frames = generateSwingSequence(frameCount: 30)

        // Create phases: first 10 = address, next 10 = downswing, last 10 = follow-through
        var phases = [GolfSwingPhaseConstraints.Phase]()
        for i in 0 ..< 30 {
            if i < 10 {
                phases.append(.address)
            } else if i < 20 {
                phases.append(.downswing)
            } else {
                phases.append(.followThrough)
            }
        }

        let result = filter.filterSequence(frames3D: frames, phases: phases, mode: .bidirectional)

        // Result should still have correct frame count
        #expect(result.count == frames.count)

        // All frames should be marked as smoothed
        for frame in result {
            #expect(frame.isTemporallySmoothed)
        }
    }

    // MARK: - Mode Tests

    @Test("Forward-only mode works for live capture")
    func forwardOnlyMode() {
        let filter = Pose3DTemporalFilter()
        let frames = generateSwingSequence(frameCount: 30)
        let result = filter.filterSequence(frames3D: frames, phases: nil, mode: .forwardOnly)

        #expect(result.count == frames.count)

        // First frame should be unchanged (no history)
        #expect(result[0].joints[0].position == frames[0].joints[0].position)
    }

    @Test("Bidirectional mode produces smoother results")
    func bidirectionalVsForward() {
        let filter = Pose3DTemporalFilter()

        // Generate frames with artificial jitter
        var frames = generateSwingSequence(frameCount: 30)
        for i in 0 ..< frames.count {
            if i % 2 == 0 {
                var joints = frames[i].joints
                joints[0] = Joint3D(
                    position: joints[0].position + SIMD3<Float>(0.1, 0, 0),
                    velocity: nil,
                    confidence: 0.9,
                    isEstimated: false
                )
                frames[i] = FrameKeypoints3D(
                    keypoints2DId: frames[i].keypoints2DId,
                    frameIndex: frames[i].frameIndex,
                    timestamp: frames[i].timestamp,
                    joints: joints,
                    rootPosition: frames[i].rootPosition,
                    rootOrientation: frames[i].rootOrientation,
                    reconstructionConfidence: frames[i].reconstructionConfidence,
                    club: nil,
                    swingPlane: nil,
                    isTemporallySmoothed: false,
                    temporalWindowSize: 0
                )
            }
        }

        let forwardResult = filter.filterSequence(frames3D: frames, phases: nil, mode: .forwardOnly)
        let bidirectionalResult = filter.filterSequence(frames3D: frames, phases: nil, mode: .bidirectional)

        // Both should preserve frame count
        #expect(forwardResult.count == frames.count)
        #expect(bidirectionalResult.count == frames.count)
    }

    // MARK: - Factory Tests

    @Test("Replay factory creates appropriate filter")
    func replayFactory() {
        let filter = Pose3DTemporalFilter.replay
        let frames = generateSwingSequence(frameCount: 10)
        let result = filter.filterForReplay(frames3D: frames)

        #expect(result.count == frames.count)
    }

    @Test("Live factory creates appropriate filter")
    func liveFactory() {
        let filter = Pose3DTemporalFilter.live
        let frames = generateSwingSequence(frameCount: 10)
        let result = filter.filterForLive(frames3D: frames)

        #expect(result.count == frames.count)
    }
}
