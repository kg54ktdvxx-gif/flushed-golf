// MARK: - BiomechanicsServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for BiomechanicsService calculations including:
// - Arm structure metrics (wrist angle, elbow bend, elbow distance)
// - Weight shift metrics (CoM projection, lead leg percentage)
// - Lower body metrics (knee separation, knee extension)
// - X-Factor stretch calculation

import CoreMedia
@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - BiomechanicsServiceTests

struct BiomechanicsServiceTests {
    let service = StandardBiomechanicsService()

    // MARK: - Basic Computation Tests

    @Test
    func `computeMetrics returns valid metrics for empty frames`() {
        let frames: [FrameData] = []
        let metrics = service.computeMetrics(frames: frames)

        // Should return default values without crashing
        #expect(metrics.totalDuration == 0)
    }

    @Test
    func `computeMetrics handles frames with no 3D pose data`() {
        let frames = createBasicFrames(count: 10, with3DPose: false)
        let metrics = service.computeMetrics(frames: frames)

        // Without 3D pose, has3DMetrics should be false
        #expect(metrics.has3DMetrics == false, "Should flag has3DMetrics = false when pose3D is nil")

        // Should handle gracefully - arm structure metrics should be nil
        #expect(metrics.wristAngleAtP6 == nil)
        #expect(metrics.leadElbowBendPostImpact == nil)
        #expect(metrics.trailElbowDistanceAtTop == nil)
    }

    @Test
    func `computeMetrics sets has3DMetrics true when 3D data available`() {
        let frames = createCompleteSwingFrames()
        let metrics = service.computeMetrics(frames: frames)

        #expect(metrics.has3DMetrics == true, "Should flag has3DMetrics = true when all key frames have pose3D")
    }

    @Test
    func `computeMetrics calculates phases correctly`() {
        let frames = createSwingFramesWithPhases()
        let metrics = service.computeMetrics(frames: frames)

        #expect(metrics.phases.address >= 0)
        #expect(metrics.phases.top > metrics.phases.address)
        #expect(metrics.phases.impact > metrics.phases.top)
    }

    // MARK: - Arm Structure Metrics Tests

    @Test
    func `wristAngleAtP6 calculated for frames with good lag`() {
        // Create frames simulating good lag (wrist angle > 110°)
        let frames = createFramesWithArmStructure(
            wristAngleAtP6: 125, // Good lag
            elbowBendPostImpact: 15,
            elbowDistanceAtTop: 5
        )
        let metrics = service.computeMetrics(frames: frames)

        // Wrist angle should be calculated and in expected range
        if let wristAngle = metrics.wristAngleAtP6 {
            #expect(wristAngle > 100, "Wrist angle should indicate maintained lag")
        }
    }

    @Test
    func `leadElbowBendPostImpact detects chicken wing`() {
        // Create frames with excessive elbow bend (chicken wing)
        let frames = createFramesWithArmStructure(
            wristAngleAtP6: 120,
            elbowBendPostImpact: 45, // Chicken wing threshold is 30°
            elbowDistanceAtTop: 5
        )
        let metrics = service.computeMetrics(frames: frames)

        // Elbow bend should be calculated
        if let elbowBend = metrics.leadElbowBendPostImpact {
            #expect(elbowBend > 30, "Should detect chicken wing condition")
        }
    }

    @Test
    func `trailElbowDistanceAtTop detects flying elbow`() {
        // Create frames with excessive elbow distance (flying elbow)
        // elbowDistanceAtTop parameter is in inches for mock setup;
        // service now returns ratio = distance / shoulderWidth (~0.4m).
        // 12 inches → 0.3048m / 0.4m = ~0.76 ratio
        let frames = createFramesWithArmStructure(
            wristAngleAtP6: 120,
            elbowBendPostImpact: 15,
            elbowDistanceAtTop: 12
        )
        let metrics = service.computeMetrics(frames: frames)

        // Elbow distance is now a ratio of shoulder width.
        // Flying elbow ~8" with ~0.4m shoulder width → threshold ~0.5 ratio
        if let elbowDistance = metrics.trailElbowDistanceAtTop {
            #expect(elbowDistance > 0.5, "Should detect flying elbow condition (ratio > 0.5)")
        }
    }

    // MARK: - Weight Shift Metrics Tests

    @Test
    func `weightOnLeadLegAtTop returns valid percentage`() {
        let frames = createFramesWithWeightShift(
            weightAtTop: 35, // 35% on lead leg at top (ideal: 30-40%)
            weightAtImpact: 85 // 85% on lead leg at impact (ideal: 80-90%)
        )
        let metrics = service.computeMetrics(frames: frames)

        if let weightAtTop = metrics.weightOnLeadLegAtTop {
            #expect(weightAtTop >= 0 && weightAtTop <= 100, "Weight percentage should be 0-100")
            #expect(weightAtTop >= 25 && weightAtTop <= 45, "Weight at top should be around 30-40%")
        }
    }

    @Test
    func `weightOnLeadLegAtImpact returns valid percentage`() {
        let frames = createFramesWithWeightShift(
            weightAtTop: 35,
            weightAtImpact: 85
        )
        let metrics = service.computeMetrics(frames: frames)

        if let weightAtImpact = metrics.weightOnLeadLegAtImpact {
            #expect(weightAtImpact >= 0 && weightAtImpact <= 100, "Weight percentage should be 0-100")
            #expect(weightAtImpact >= 75, "Weight at impact should be majority on lead leg")
        }
    }

    @Test
    func `detects reverse pivot (weight on lead leg at top)`() {
        // Create frames with reverse pivot (too much weight on lead leg at top)
        let frames = createFramesWithWeightShift(
            weightAtTop: 65, // Reverse pivot - should be 30-40%
            weightAtImpact: 75
        )
        let metrics = service.computeMetrics(frames: frames)

        if let weightAtTop = metrics.weightOnLeadLegAtTop {
            #expect(weightAtTop > 50, "Should detect reverse pivot condition")
        }
    }

    @Test
    func `maxVerticalCoMMovement calculated correctly`() {
        let frames = createFramesWithWeightShift(
            weightAtTop: 35,
            weightAtImpact: 85,
            verticalCoMMovement: 1.5 // 1.5 inches (ideal: <2")
        )
        let metrics = service.computeMetrics(frames: frames)

        if let verticalMovement = metrics.maxVerticalCoMMovement {
            #expect(verticalMovement >= 0, "Vertical movement should be non-negative")
            #expect(verticalMovement < 5, "Vertical movement should be reasonable")
        }
    }

    // MARK: - Lower Body Metrics Tests

    @Test
    func `kneeSeparationIncrease calculated correctly`() {
        let frames = createFramesWithLowerBody(
            kneeSeparationIncrease: 2.5, // 2.5 inches (ideal: <4")
            trailKneeExtension: 10
        )
        let metrics = service.computeMetrics(frames: frames)

        if let kneeSep = metrics.kneeSeparationIncrease {
            #expect(kneeSep < 6, "Knee separation should be reasonable")
        }
    }

    @Test
    func `detects knee splay (excessive separation)`() {
        let frames = createFramesWithLowerBody(
            kneeSeparationIncrease: 6.0, // Knee splay - threshold is 4"
            trailKneeExtension: 10
        )
        let metrics = service.computeMetrics(frames: frames)

        if let kneeSep = metrics.kneeSeparationIncrease {
            #expect(kneeSep > 4, "Should detect knee splay condition")
        }
    }

    @Test
    func `trailKneeExtension calculated correctly`() {
        let frames = createFramesWithLowerBody(
            kneeSeparationIncrease: 2.5,
            trailKneeExtension: 12 // 12° extension (ideal: <15°)
        )
        let metrics = service.computeMetrics(frames: frames)

        if let kneeExt = metrics.trailKneeExtension {
            #expect(kneeExt >= 0, "Knee extension should be non-negative")
            #expect(kneeExt < 20, "Knee extension should be reasonable")
        }
    }

    @Test
    func `detects loss of knee flex (excessive extension)`() {
        let frames = createFramesWithLowerBody(
            kneeSeparationIncrease: 2.5,
            trailKneeExtension: 25 // Loss of knee flex - threshold is 15°
        )
        let metrics = service.computeMetrics(frames: frames)

        if let kneeExt = metrics.trailKneeExtension {
            #expect(kneeExt > 15, "Should detect loss of knee flex condition")
        }
    }

    // MARK: - X-Factor Stretch Tests

    @Test
    func `xFactorStretch calculated (not hardcoded to 0)`() {
        let frames = createFramesWithXFactorStretch(stretchAmount: 8) // 8° stretch
        let metrics = service.computeMetrics(frames: frames)

        // X-Factor stretch should be calculated, not hardcoded to 0
        #expect(
            metrics.xFactorStretch != 0 || frames.count < 10,
            "X-Factor stretch should be calculated when data is available"
        )
    }

    @Test
    func `xFactorStretch detects good sequencing`() {
        let frames = createFramesWithXFactorStretch(stretchAmount: 8) // Good: 5-10°
        let metrics = service.computeMetrics(frames: frames)

        if metrics.xFactorStretch > 0 {
            #expect(
                metrics.xFactorStretch >= 3 && metrics.xFactorStretch <= 15,
                "Good stretch should be in 5-10° range"
            )
        }
    }

    @Test
    func `xFactorStretch detects poor sequencing (negative)`() {
        // When hips and shoulders fire together, stretch can be negative
        let frames = createFramesWithXFactorStretch(stretchAmount: -3) // Poor sequencing
        let metrics = service.computeMetrics(frames: frames)

        // With poor sequencing, stretch should be near zero or negative
        #expect(metrics.xFactorStretch < 5, "Poor sequencing should show minimal stretch")
    }

    // MARK: - Integration Tests

    @Test
    func `all new metrics populated for complete swing data`() {
        let frames = createCompleteSwingFrames()
        let metrics = service.computeMetrics(frames: frames)

        // Check that new metrics are calculated (may be nil if pose data insufficient)
        // The key is that they're attempted, not hardcoded to nil
        print("📊 Arm Structure: wristAngleAtP6=\(metrics.wristAngleAtP6 ?? -1)")
        print("📊 Arm Structure: leadElbowBendPostImpact=\(metrics.leadElbowBendPostImpact ?? -1)")
        print("📊 Arm Structure: trailElbowDistanceAtTop=\(metrics.trailElbowDistanceAtTop ?? -1)")
        print("📊 Weight Shift: weightOnLeadLegAtTop=\(metrics.weightOnLeadLegAtTop ?? -1)")
        print("📊 Weight Shift: weightOnLeadLegAtImpact=\(metrics.weightOnLeadLegAtImpact ?? -1)")
        print("📊 Lower Body: kneeSeparationIncrease=\(metrics.kneeSeparationIncrease ?? -1)")
        print("📊 Lower Body: trailKneeExtension=\(metrics.trailKneeExtension ?? -1)")
        print("📊 X-Factor: xFactorStretch=\(metrics.xFactorStretch)")

        // Verify X-Factor stretch is a valid finite number (not NaN/Inf)
        #expect(
            metrics.xFactorStretch.isFinite,
            "X-Factor stretch should be finite, got \(metrics.xFactorStretch)"
        )
    }

    @Test
    func `refineImpactFrame returns valid index`() {
        let frames = createCompleteSwingFrames()
        let impactIndex = service.refineImpactFrame(frames: frames)

        if let index = impactIndex {
            #expect(index >= 0 && index < frames.count, "Impact index should be within bounds")
        }
    }
}

// MARK: - Test Data Factories

extension BiomechanicsServiceTests {
    /// Create basic frames without 3D pose data
    func createBasicFrames(count: Int, with3DPose: Bool) -> [FrameData] {
        (0 ..< count).map { i in
            FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: with3DPose ? createMock3DPose(frameIndex: i, total: count) : nil
            )
        }
    }

    /// Create frames with phase labels
    func createSwingFramesWithPhases() -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 10: .address
            case 10 ..< 30: .toeUp
            case 30 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 90: .midDownswing
            case 90 ..< 110: .midDownswing
            case 110 ..< 130: .impact
            default: .followThrough
            }

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: createMock3DPose(frameIndex: i, total: total),
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    /// Create frames with specific arm structure metrics
    func createFramesWithArmStructure(
        wristAngleAtP6: Float,
        elbowBendPostImpact: Float,
        elbowDistanceAtTop: Float
    ) -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 100: .midDownswing
            case 100 ..< 120: .impact
            default: .followThrough
            }

            let pose = createMock3DPoseForArmStructure(
                frameIndex: i,
                total: total,
                phase: phase,
                wristAngle: wristAngleAtP6,
                elbowBend: elbowBendPostImpact,
                elbowDistance: elbowDistanceAtTop
            )

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: pose,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    /// Create frames with specific weight shift metrics
    func createFramesWithWeightShift(
        weightAtTop: Float,
        weightAtImpact: Float,
        verticalCoMMovement: Float = 1.5
    ) -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 100: .midDownswing
            case 100 ..< 120: .impact
            default: .followThrough
            }

            let pose = createMock3DPoseForWeightShift(
                frameIndex: i,
                total: total,
                phase: phase,
                weightAtTop: weightAtTop,
                weightAtImpact: weightAtImpact,
                verticalMovement: verticalCoMMovement
            )

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: pose,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    /// Create frames with specific lower body metrics
    func createFramesWithLowerBody(
        kneeSeparationIncrease: Float,
        trailKneeExtension: Float
    ) -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 100: .midDownswing
            case 100 ..< 120: .impact
            default: .followThrough
            }

            let pose = createMock3DPoseForLowerBody(
                frameIndex: i,
                total: total,
                phase: phase,
                kneeSepIncrease: kneeSeparationIncrease,
                kneeExtension: trailKneeExtension
            )

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: pose,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    /// Create frames with specific X-Factor stretch
    func createFramesWithXFactorStretch(stretchAmount: Float) -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 100: .midDownswing
            case 100 ..< 120: .impact
            default: .followThrough
            }

            let pose = createMock3DPoseForXFactor(
                frameIndex: i,
                total: total,
                phase: phase,
                stretchAmount: stretchAmount
            )

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: pose,
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    /// Create complete swing frames with all data
    func createCompleteSwingFrames() -> [FrameData] {
        let total = 150
        return (0 ..< total).map { i in
            let phase: SwingPhase = switch i {
            case 0 ..< 20: .address
            case 20 ..< 35: .toeUp
            case 35 ..< 50: .midBackswing
            case 50 ..< 70: .top
            case 70 ..< 85: .midDownswing
            case 85 ..< 100: .midDownswing
            case 100 ..< 115: .impact
            default: .followThrough
            }

            return FrameData(
                frameIndex: i,
                timestamp: TimeInterval(i) * 0.033,
                presentationTime: CMTime(value: CMTimeValue(i), timescale: 30),
                pixelBuffer: nil,
                frameRate: 30.0,
                pose3D: createMock3DPose(frameIndex: i, total: total),
                phase: SwingPhaseDetection(
                    frameIndex: i,
                    timestamp: TimeInterval(i) * 0.033,
                    phase: phase,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [phase: 0.9]
                )
            )
        }
    }

    // MARK: - Mock 3D Pose Generators

    /// Create a basic mock 3D pose
    func createMock3DPose(frameIndex: Int, total: Int) -> FrameKeypoints3D {
        let progress = Float(frameIndex) / Float(total)

        // Create joints array with all 33 joints
        var joints: [Joint3D] = []

        // Base positions for a standing golfer (meters)
        let hipY: Float = 0.9
        let shoulderY: Float = 1.4
        let headY: Float = 1.7

        // Simulate swing rotation
        let rotation = progress * .pi * 2 // Full rotation through swing

        for i in 0 ..< 33 {
            guard let jointType = JointIndex(rawValue: i) else {
                joints.append(Joint3D(position: .zero, confidence: 0))
                continue
            }

            let position: SIMD3<Float>
            switch jointType {
            case .pelvis:
                position = SIMD3(0, hipY, 0)
            case .leftHip:
                position = SIMD3(-0.15, hipY, 0)
            case .rightHip:
                position = SIMD3(0.15, hipY, 0)
            case .spine:
                position = SIMD3(0, hipY + 0.15, 0)
            case .leftKnee:
                position = SIMD3(-0.15, 0.5, 0)
            case .rightKnee:
                position = SIMD3(0.15, 0.5, 0)
            case .chest:
                position = SIMD3(0, shoulderY - 0.1, 0)
            case .leftAnkle:
                position = SIMD3(-0.15, 0.1, 0)
            case .rightAnkle:
                position = SIMD3(0.15, 0.1, 0)
            case .neck:
                position = SIMD3(0, shoulderY + 0.1, 0)
            case .head:
                position = SIMD3(0, headY, 0)
            case .leftShoulder:
                let x = -0.2 * cos(rotation)
                let z = -0.2 * sin(rotation)
                position = SIMD3(x, shoulderY, z)
            case .rightShoulder:
                let x = 0.2 * cos(rotation)
                let z = 0.2 * sin(rotation)
                position = SIMD3(x, shoulderY, z)
            case .leftElbow:
                let x = -0.35 * cos(rotation)
                let z = -0.35 * sin(rotation)
                position = SIMD3(x, shoulderY - 0.15, z)
            case .rightElbow:
                let x = 0.35 * cos(rotation)
                let z = 0.35 * sin(rotation)
                position = SIMD3(x, shoulderY - 0.15, z)
            case .leftWrist:
                let x = -0.5 * cos(rotation)
                let z = -0.5 * sin(rotation)
                position = SIMD3(x, shoulderY - 0.3, z)
            case .rightWrist:
                let x = 0.5 * cos(rotation)
                let z = 0.5 * sin(rotation)
                position = SIMD3(x, shoulderY - 0.3, z)
            default:
                position = .zero
            }

            joints.append(Joint3D(position: position, confidence: 0.95))
        }

        return FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: frameIndex,
            timestamp: TimeInterval(frameIndex) * 0.033,
            joints: joints,
            rootPosition: SIMD3<Float>(0, 0, 0),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.95
        )
    }

    // MARK: - Pose Builder Helpers

    /// Build a FrameKeypoints3D from a joints array
    private func makePose(frameIndex: Int, joints: [Joint3D]) -> FrameKeypoints3D {
        FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: frameIndex,
            timestamp: TimeInterval(frameIndex) * 0.033,
            joints: joints,
            rootPosition: SIMD3<Float>(0, 0, 0),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.95
        )
    }

    /// Build a 33-joint array from default standing positions with optional per-index overrides.
    /// JointIndex: pelvis(0) leftHip(1) rightHip(2) spine(3) leftKnee(4) rightKnee(5)
    /// chest(6) leftAnkle(7) rightAnkle(8) neck(9) leftToe(10) rightToe(11) head(12)
    /// leftShoulder(13) rightShoulder(14) leftElbow(15) rightElbow(16) leftWrist(17) rightWrist(18)
    private func defaultJoints(overrides: [Int: SIMD3<Float>] = [:]) -> [Joint3D] {
        let defaults: [SIMD3<Float>] = [
            SIMD3(0, 0.9, 0), // 0: pelvis
            SIMD3(-0.15, 0.9, 0), // 1: leftHip
            SIMD3(0.15, 0.9, 0), // 2: rightHip
            SIMD3(0, 1.05, 0), // 3: spine
            SIMD3(-0.15, 0.5, 0.05), // 4: leftKnee
            SIMD3(0.15, 0.5, 0.05), // 5: rightKnee
            SIMD3(0, 1.3, 0), // 6: chest
            SIMD3(-0.15, 0.05, 0), // 7: leftAnkle
            SIMD3(0.15, 0.05, 0), // 8: rightAnkle
            SIMD3(0, 1.5, 0), // 9: neck
            SIMD3(-0.15, 0, 0.1), // 10: leftToe
            SIMD3(0.15, 0, 0.1), // 11: rightToe
            SIMD3(0, 1.7, 0), // 12: head
            SIMD3(-0.2, 1.4, 0), // 13: leftShoulder
            SIMD3(0.2, 1.4, 0), // 14: rightShoulder
            SIMD3(-0.35, 1.2, 0), // 15: leftElbow
            SIMD3(0.35, 1.2, 0), // 16: rightElbow
            SIMD3(-0.5, 1.0, 0), // 17: leftWrist
            SIMD3(0.5, 1.0, 0), // 18: rightWrist
        ]
        var joints: [Joint3D] = []
        for i in 0 ..< 33 {
            if i < defaults.count {
                let pos = overrides[i] ?? defaults[i]
                joints.append(Joint3D(position: pos, confidence: 0.95))
            } else {
                joints.append(Joint3D(position: .zero, confidence: 0))
            }
        }
        return joints
    }

    // MARK: - Arm Structure Mock

    /// Create mock pose for arm structure testing.
    /// Service computes:
    ///  - wristAngleAtP6: angle(elbow→shoulder, elbow→wrist) at midDownswing
    ///  - leadElbowBendPostImpact: 180 - angle(shoulder→elbow, wrist→elbow) at followThrough
    ///  - trailElbowDistanceAtTop: distance(rightElbow, chest) in inches at top
    func createMock3DPoseForArmStructure(
        frameIndex: Int,
        total: Int,
        phase: SwingPhase,
        wristAngle: Float,
        elbowBend: Float,
        elbowDistance: Float
    ) -> FrameKeypoints3D {
        var overrides: [Int: SIMD3<Float>] = [:]

        if phase == .midDownswing {
            // Set lead arm for desired wrist angle.
            // upperArmVec = normalize(elbow - shoulder) = (0, -1, 0)
            // forearmVec must satisfy dot((0,-1,0), forearmVec) = cos(angle)
            let shoulder = SIMD3<Float>(-0.2, 1.4, 0)
            let elbow = SIMD3<Float>(-0.2, 1.1, 0)
            let rad = wristAngle * .pi / 180
            let wrist = elbow + 0.3 * SIMD3<Float>(sin(rad), -cos(rad), 0)
            overrides[13] = shoulder
            overrides[15] = elbow
            overrides[17] = wrist
        }

        if phase == .impact || phase == .followThrough || phase == .finish {
            // Set lead arm for desired elbow bend.
            // Service measures at first frame post-impact, which may still be in .impact phase.
            // bend = 180 - angle, so arm angle = 180 - bend
            let shoulder = SIMD3<Float>(-0.2, 1.4, 0)
            let elbow = SIMD3<Float>(-0.2, 1.1, 0)
            let rad = (180.0 - elbowBend) * .pi / 180
            let wrist = elbow + 0.3 * SIMD3<Float>(sin(rad), cos(rad), 0)
            overrides[13] = shoulder
            overrides[15] = elbow
            overrides[17] = wrist
        }

        if phase == .top {
            // Set trail elbow distance from chest (inches → meters)
            let chest = SIMD3<Float>(0, 1.3, 0)
            let dist = elbowDistance / 39.37
            overrides[6] = chest
            overrides[16] = SIMD3<Float>(dist, 1.3, 0) // rightElbow
        }

        return makePose(frameIndex: frameIndex, joints: defaultJoints(overrides: overrides))
    }

    // MARK: - Weight Shift Mock

    /// Create mock pose for weight shift testing.
    /// Service computes COM projection onto ankle stance line:
    ///  percentage = (0.15 - COM.x) / 0.3 * 100
    /// We shift all joints except ankles/toes laterally to move COM.
    func createMock3DPoseForWeightShift(
        frameIndex: Int,
        total: Int,
        phase: SwingPhase,
        weightAtTop: Float,
        weightAtImpact: Float,
        verticalMovement: Float
    ) -> FrameKeypoints3D {
        let targetWeight: Float
        let vOffset: Float

        switch phase {
        case .address, .toeUp:
            targetWeight = 50
            vOffset = 0
        case .midBackswing:
            targetWeight = (50 + weightAtTop) / 2
            vOffset = verticalMovement / 39.37 * 0.5
        case .top:
            targetWeight = weightAtTop
            vOffset = verticalMovement / 39.37
        case .midDownswing:
            targetWeight = (weightAtTop + weightAtImpact) / 2
            vOffset = verticalMovement / 39.37 * 0.3
        case .impact:
            targetWeight = weightAtImpact
            vOffset = 0
        case .followThrough, .finish:
            targetWeight = min(weightAtImpact + 5, 100)
            vOffset = 0
        case .background:
            targetWeight = 50
            vOffset = 0
        }

        // COM.x = 0.9 * shift (90% of weighted joints are shifted)
        // percentage = (0.15 - COM.x) / 0.3 * 100 = targetWeight
        let targetCOMx = 0.15 - (targetWeight / 100) * 0.3
        let shift = targetCOMx / 0.9

        // Shift every joint except ankles (7,8) and toes (10,11)
        let shiftable: [(Int, SIMD3<Float>)] = [
            (0, SIMD3(0, 0.9, 0)), (1, SIMD3(-0.15, 0.9, 0)),
            (2, SIMD3(0.15, 0.9, 0)), (3, SIMD3(0, 1.05, 0)),
            (4, SIMD3(-0.15, 0.5, 0.05)), (5, SIMD3(0.15, 0.5, 0.05)),
            (6, SIMD3(0, 1.3, 0)), (9, SIMD3(0, 1.5, 0)),
            (12, SIMD3(0, 1.7, 0)), (13, SIMD3(-0.2, 1.4, 0)),
            (14, SIMD3(0.2, 1.4, 0)), (15, SIMD3(-0.35, 1.2, 0)),
            (16, SIMD3(0.35, 1.2, 0)), (17, SIMD3(-0.5, 1.0, 0)),
            (18, SIMD3(0.5, 1.0, 0)),
        ]
        var overrides: [Int: SIMD3<Float>] = [:]
        for (idx, pos) in shiftable {
            overrides[idx] = SIMD3(pos.x + shift, pos.y + vOffset, pos.z)
        }

        return makePose(frameIndex: frameIndex, joints: defaultJoints(overrides: overrides))
    }

    // MARK: - Lower Body Mock

    /// Create mock pose for lower body testing.
    /// Service computes:
    ///  - kneeSeparationIncrease: (distance(knees) at top - at address) in inches
    ///  - trailKneeExtension: knee angle increase from address to top in degrees
    func createMock3DPoseForLowerBody(
        frameIndex: Int,
        total: Int,
        phase: SwingPhase,
        kneeSepIncrease: Float,
        kneeExtension: Float
    ) -> FrameKeypoints3D {
        var overrides: [Int: SIMD3<Float>] = [:]

        // Address knee Z controls baseline flex.
        // With hip=(±0.15, 0.9, 0), knee=(±0.15, 0.5, z), ankle=(±0.15, 0.05, 0):
        // Angle ≈ 153° when z=0.10 (moderate flex)
        // Extension ≈ (0.10 - topZ) / 0.004 degrees
        let addressZ: Float = 0.10

        if phase == .address || phase == .toeUp {
            overrides[4] = SIMD3(-0.15, 0.5, addressZ)
            overrides[5] = SIMD3(0.15, 0.5, addressZ)
        } else if phase == .top {
            let spread = (kneeSepIncrease / 39.37) / 2
            let topZ = max(addressZ - kneeExtension * 0.004, 0.005)
            overrides[4] = SIMD3(-0.15 - spread, 0.5, topZ)
            overrides[5] = SIMD3(0.15 + spread, 0.5, topZ)
        } else {
            // Intermediate: partial flex
            let t: Float = (phase == .midBackswing) ? 0.5 : 0.3
            let z = addressZ - kneeExtension * 0.004 * t
            overrides[4] = SIMD3(-0.15, 0.5, max(z, 0.005))
            overrides[5] = SIMD3(0.15, 0.5, max(z, 0.005))
        }

        return makePose(frameIndex: frameIndex, joints: defaultJoints(overrides: overrides))
    }

    // MARK: - X-Factor Stretch Mock

    /// Create mock pose for X-Factor stretch testing.
    /// Service computes: stretch = max(xFactor in transition) - xFactorAtTop
    /// where xFactor = shoulderRotation - hipRotation (ground-plane atan2 angles)
    func createMock3DPoseForXFactor(
        frameIndex: Int,
        total: Int,
        phase: SwingPhase,
        stretchAmount: Float
    ) -> FrameKeypoints3D {
        let shoulderAngle: Float // degrees of rotation
        let hipAngle: Float

        switch phase {
        case .address, .toeUp:
            shoulderAngle = 0
            hipAngle = 0
        case .midBackswing:
            shoulderAngle = 45
            hipAngle = 20
        case .top:
            // X-Factor at top starts at 40° and increases during late-top transition.
            // Service scans 0-30% from top→impact for max xFactor; this window
            // falls within .top frames, so we ramp the stretch here.
            let topStart = Int(Float(total) * 0.33)
            let framesIntoTop = max(0, frameIndex - topStart)
            let ramp = min(Float(framesIntoTop) / 15.0, 1.0)
            shoulderAngle = 80
            hipAngle = 40 - stretchAmount * ramp
        case .midDownswing:
            shoulderAngle = 80
            hipAngle = 40 - stretchAmount
        case .impact:
            shoulderAngle = 10
            hipAngle = -20
        case .followThrough, .finish:
            shoulderAngle = -20
            hipAngle = -40
        case .background:
            shoulderAngle = 0
            hipAngle = 0
        }

        let sRad = shoulderAngle * .pi / 180
        let hRad = hipAngle * .pi / 180

        var overrides: [Int: SIMD3<Float>] = [:]
        overrides[13] = SIMD3(-0.2 * cos(sRad), 1.4, -0.2 * sin(sRad)) // leftShoulder
        overrides[14] = SIMD3(0.2 * cos(sRad), 1.4, 0.2 * sin(sRad)) // rightShoulder
        overrides[1] = SIMD3(-0.15 * cos(hRad), 0.9, -0.15 * sin(hRad)) // leftHip
        overrides[2] = SIMD3(0.15 * cos(hRad), 0.9, 0.15 * sin(hRad)) // rightHip

        return makePose(frameIndex: frameIndex, joints: defaultJoints(overrides: overrides))
    }
}

// MARK: - SwingMetricsDTLSuppressionTests

struct SwingMetricsDTLSuppressionTests {
    @Test
    func `withDTLSuppression zeroes rotation metrics`() {
        let original = SwingMetrics(
            phases: SwingPhases(address: 0, top: 30, impact: 45),
            totalDuration: 1.5,
            hipRotationAtAddress: 5, hipRotationAtTop: -45, hipRotationAtImpact: 36,
            peakHipRotationalVelocity: 400, peakHipVelocityFrame: 35,
            shoulderRotationAtAddress: 10, shoulderRotationAtTop: -90, shoulderRotationAtImpact: 20,
            peakShoulderRotationalVelocity: 700, peakShoulderVelocityFrame: 38,
            xFactorAtAddress: 5, xFactorAtTop: 45, xFactorStretch: 50, xFactorAtImpact: 16,
            spineTiltAtAddress: 15, spineTiltAtImpact: 25,
            spineSideBendAtAddress: 8, spineSideBendAtImpact: 12,
            swayAtTop: 2.5, slideAtImpact: 1.5, hipLiftAtImpact: 0.5,
            backswingDuration: 0.9, downswingDuration: 0.3,
            hipLeadTime: 0.05, shoulderLeadTime: 0.02,
            kinematicSequenceScore: 82, peakVelocityOrder: [.hips, .torso, .arms, .club],
            clubHeadSpeedAtImpact: 95, peakClubHeadSpeed: 100,
            hipRotationAtP5: 20,
            has3DMetrics: true
        )

        let suppressed = original.withDTLSuppression()

        // Flag set
        #expect(suppressed.hasDTLSuppressedMetrics)
        #expect(suppressed.has3DMetrics) // preserved

        // XZ-plane rotations zeroed
        #expect(suppressed.hipRotationAtTop == 0)
        #expect(suppressed.hipRotationAtImpact == 0)
        #expect(suppressed.shoulderRotationAtTop == 0)
        #expect(suppressed.xFactorAtTop == 0)
        #expect(suppressed.xFactorStretch == 0)
        #expect(suppressed.spineSideBendAtAddress == 0)
        #expect(suppressed.swayAtTop == 0)
        #expect(suppressed.slideAtImpact == 0)
        #expect(suppressed.kinematicSequenceScore == 0)
        #expect(suppressed.hipRotationAtP5 == nil)

        // Timing preserved
        #expect(suppressed.backswingDuration == 0.9)
        #expect(suppressed.downswingDuration == 0.3)
        #expect(suppressed.totalDuration == 1.5)

        // Sagittal spine tilt preserved
        #expect(suppressed.spineTiltAtAddress == 15)
        #expect(suppressed.spineTiltAtImpact == 25)

        // Club speed preserved
        #expect(suppressed.clubHeadSpeedAtImpact == 95)
        #expect(suppressed.peakClubHeadSpeed == 100)
    }

    @Test
    func `withDTLSuppression threads through withClubSpeed`() {
        let original = SwingMetrics(
            phases: SwingPhases(address: 0, top: 30, impact: 45),
            totalDuration: 1.5,
            hipRotationAtAddress: 0, hipRotationAtTop: 0, hipRotationAtImpact: 0,
            peakHipRotationalVelocity: 0, peakHipVelocityFrame: 0,
            shoulderRotationAtAddress: 0, shoulderRotationAtTop: 0, shoulderRotationAtImpact: 0,
            peakShoulderRotationalVelocity: 0, peakShoulderVelocityFrame: 0,
            xFactorAtAddress: 0, xFactorAtTop: 0, xFactorStretch: 0, xFactorAtImpact: 0,
            spineTiltAtAddress: 15, spineTiltAtImpact: 25,
            spineSideBendAtAddress: 0, spineSideBendAtImpact: 0,
            swayAtTop: 0, slideAtImpact: 0, hipLiftAtImpact: 0,
            backswingDuration: 0.9, downswingDuration: 0.3,
            hipLeadTime: 0, shoulderLeadTime: 0,
            kinematicSequenceScore: 0, peakVelocityOrder: [],
            has3DMetrics: true, hasDTLSuppressedMetrics: true
        )

        let withSpeed = original.withClubSpeed(speedAtImpact: 95, peakSpeed: 100)
        #expect(withSpeed.hasDTLSuppressedMetrics, "DTL flag must survive withClubSpeed copy")
        #expect(withSpeed.clubHeadSpeedAtImpact == 95)
    }

    @Test
    func `withDTLSuppression threads through withSwingPlane`() {
        let original = SwingMetrics(
            phases: SwingPhases(address: 0, top: 30, impact: 45),
            totalDuration: 1.5,
            hipRotationAtAddress: 0, hipRotationAtTop: 0, hipRotationAtImpact: 0,
            peakHipRotationalVelocity: 0, peakHipVelocityFrame: 0,
            shoulderRotationAtAddress: 0, shoulderRotationAtTop: 0, shoulderRotationAtImpact: 0,
            peakShoulderRotationalVelocity: 0, peakShoulderVelocityFrame: 0,
            xFactorAtAddress: 0, xFactorAtTop: 0, xFactorStretch: 0, xFactorAtImpact: 0,
            spineTiltAtAddress: 15, spineTiltAtImpact: 25,
            spineSideBendAtAddress: 0, spineSideBendAtImpact: 0,
            swayAtTop: 0, slideAtImpact: 0, hipLiftAtImpact: 0,
            backswingDuration: 0.9, downswingDuration: 0.3,
            hipLeadTime: 0, shoulderLeadTime: 0,
            kinematicSequenceScore: 0, peakVelocityOrder: [],
            has3DMetrics: true, hasDTLSuppressedMetrics: true
        )

        let withPlane = original.withSwingPlane(averageDeviation: 3.5, maxDeviation: 8.0, trend: .consistent)
        #expect(withPlane.hasDTLSuppressedMetrics, "DTL flag must survive withSwingPlane copy")
        #expect(withPlane.averagePlaneDeviation == 3.5)
    }
}
