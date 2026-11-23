// MARK: - SwingDiagnosticsEngineTests.swift

// Unit tests for SwingDiagnosticsEngine

import CoreMedia
@testable import FlushedGolfCore
import simd
import XCTest

// MARK: - SwingDiagnosticsEngineTests

final class SwingDiagnosticsEngineTests: XCTestCase {
    // MARK: - Detection Rates

    func testDetectionRates_EmptyFrames() {
        let rates = SwingDiagnosticsEngine.detectionRates(from: [:])
        XCTAssertEqual(rates.totalFrames, 0)
        XCTAssertEqual(rates.poseCount, 0)
        XCTAssertEqual(rates.clubCount, 0)
        XCTAssertEqual(rates.phaseCount, 0)
        XCTAssertEqual(rates.pose3DCount, 0)
    }

    func testDetectionRates_AllDetections() {
        let frames = makeFrames(count: 10, hasPose: true, hasPhase: true, has3D: true)
        let rates = SwingDiagnosticsEngine.detectionRates(from: frames)
        XCTAssertEqual(rates.totalFrames, 10)
        XCTAssertEqual(rates.poseCount, 10)
        XCTAssertEqual(rates.phaseCount, 10)
        XCTAssertEqual(rates.pose3DCount, 10)
    }

    func testDetectionRates_PartialDetections() {
        // Frames 0-4 have pose, 0-2 have phase, none have 3D
        var frames: [Int: FrameData] = [:]
        for i in 0 ..< 10 {
            frames[i] = makeFrame(
                index: i,
                hasPose: i < 5,
                hasPhase: i < 3,
                has3D: false
            )
        }
        let rates = SwingDiagnosticsEngine.detectionRates(from: frames)
        XCTAssertEqual(rates.totalFrames, 10)
        XCTAssertEqual(rates.poseCount, 5)
        XCTAssertEqual(rates.phaseCount, 3)
        XCTAssertEqual(rates.pose3DCount, 0)
    }

    func testDetectionRates_BackgroundPhaseNotCounted() {
        var frames: [Int: FrameData] = [:]
        for i in 0 ..< 5 {
            frames[i] = makeFrame(
                index: i,
                hasPose: false,
                hasPhase: false,
                has3D: false,
                phase: .background
            )
        }
        let rates = SwingDiagnosticsEngine.detectionRates(from: frames)
        XCTAssertEqual(rates.phaseCount, 0)
    }

    func testDetectionRates_PercentageFormatting() {
        let rates = SwingDiagnosticsEngine.DetectionRates(
            poseCount: 7,
            clubCount: 3,
            phaseCount: 5,
            pose3DCount: 2,
            totalFrames: 10
        )
        XCTAssertEqual(rates.percentage(7), 70.0, accuracy: 0.01)
        XCTAssertEqual(rates.formatted(3), "30.0% (3/10)")
    }

    // MARK: - Phase Sequence

    func testPhaseSequence_EmptyFrames() {
        let seq = SwingDiagnosticsEngine.phaseSequence(from: [:])
        XCTAssertTrue(seq.isEmpty)
    }

    func testPhaseSequence_SimpleSwing() {
        var frames: [Int: FrameData] = [:]
        let phaseOrder: [(range: ClosedRange<Int>, phase: SwingPhase)] = [
            (0 ... 9, .address),
            (10 ... 19, .toeUp),
            (20 ... 29, .top),
            (30 ... 39, .midDownswing),
            (40 ... 44, .impact),
        ]
        for (range, phase) in phaseOrder {
            for i in range {
                frames[i] = makeFrame(index: i, hasPose: false, hasPhase: false, has3D: false, phase: phase)
            }
        }

        let seq = SwingDiagnosticsEngine.phaseSequence(from: frames)
        XCTAssertEqual(seq.count, 5)
        XCTAssertEqual(seq[0].phase, .address)
        XCTAssertEqual(seq[0].startFrame, 0)
        XCTAssertEqual(seq[0].endFrame, 9)
        XCTAssertEqual(seq[1].phase, .toeUp)
        XCTAssertEqual(seq[4].phase, .impact)
        XCTAssertEqual(seq[4].startFrame, 40)
        XCTAssertEqual(seq[4].endFrame, 44)
    }

    func testPhaseSequence_SkipsBackground() {
        var frames: [Int: FrameData] = [:]
        // 5 background frames, then 5 address frames
        for i in 0 ..< 5 {
            frames[i] = makeFrame(index: i, hasPose: false, hasPhase: false, has3D: false, phase: .background)
        }
        for i in 5 ..< 10 {
            frames[i] = makeFrame(index: i, hasPose: false, hasPhase: false, has3D: false, phase: .address)
        }

        let seq = SwingDiagnosticsEngine.phaseSequence(from: frames)
        XCTAssertEqual(seq.count, 1)
        XCTAssertEqual(seq[0].phase, .address)
        XCTAssertEqual(seq[0].startFrame, 5)
    }

    func testPhaseSequence_SortedByFrameIndex() {
        // Insert frames out of order
        var frames: [Int: FrameData] = [:]
        frames[5] = makeFrame(index: 5, hasPose: false, hasPhase: false, has3D: false, phase: .top)
        frames[0] = makeFrame(index: 0, hasPose: false, hasPhase: false, has3D: false, phase: .address)
        frames[3] = makeFrame(index: 3, hasPose: false, hasPhase: false, has3D: false, phase: .toeUp)

        let seq = SwingDiagnosticsEngine.phaseSequence(from: frames)
        XCTAssertEqual(seq.count, 3)
        XCTAssertEqual(seq[0].phase, .address)
        XCTAssertEqual(seq[1].phase, .toeUp)
        XCTAssertEqual(seq[2].phase, .top)
    }

    // MARK: - Bone Stats

    func testBoneStats_EmptyFrames() {
        let stats = SwingDiagnosticsEngine.boneStats(from: [:])
        XCTAssertTrue(stats.isEmpty)
    }

    func testBoneStats_RequiresMinimumFiveFrames() {
        // Only 4 frames with 3D data
        let frames = makeFrames(count: 4, hasPose: false, hasPhase: false, has3D: true)
        let stats = SwingDiagnosticsEngine.boneStats(from: frames)
        XCTAssertTrue(stats.isEmpty, "Should require at least 5 frames for stats")
    }

    func testBoneStats_ConsistentBoneLengths() {
        // 20 frames with identical joint positions → stddev should be 0
        let frames = makeFrames(count: 20, hasPose: false, hasPhase: false, has3D: true)
        let stats = SwingDiagnosticsEngine.boneStats(from: frames)
        XCTAssertFalse(stats.isEmpty, "Should produce stats with 20 frames")

        for bone in stats {
            XCTAssertGreaterThan(bone.meanLength, 0, "\(bone.name) mean should be positive")
            XCTAssertEqual(
                bone.standardDeviation,
                0,
                accuracy: 0.001,
                "\(bone.name) stddev should be ~0 for identical poses"
            )
            XCTAssertEqual(
                bone.coefficientOfVariation,
                0,
                accuracy: 0.01,
                "\(bone.name) CV should be ~0"
            )
        }
    }

    func testBoneStats_ReportsCorrectBoneNames() {
        let frames = makeFrames(count: 10, hasPose: false, hasPhase: false, has3D: true)
        let stats = SwingDiagnosticsEngine.boneStats(from: frames)
        let names = Set(stats.map(\.name))

        // Should include key anatomical pairs
        XCTAssertTrue(names.contains("Left upper arm"))
        XCTAssertTrue(names.contains("Right upper arm"))
        XCTAssertTrue(names.contains("Left forearm"))
        XCTAssertTrue(names.contains("Spine"))
    }

    // MARK: - Reconstruction Confidence

    func testMeanConfidence_EmptyFrames() {
        let conf = SwingDiagnosticsEngine.meanReconstructionConfidence(from: [:])
        XCTAssertNil(conf)
    }

    func testMeanConfidence_No3DFrames() {
        let frames = makeFrames(count: 10, hasPose: true, hasPhase: false, has3D: false)
        let conf = SwingDiagnosticsEngine.meanReconstructionConfidence(from: frames)
        XCTAssertNil(conf)
    }

    func testMeanConfidence_UniformConfidence() throws {
        let frames = makeFrames(count: 10, hasPose: false, hasPhase: false, has3D: true)
        let conf = SwingDiagnosticsEngine.meanReconstructionConfidence(from: frames)
        XCTAssertNotNil(conf)
        // Mock creates 33 joints: 19 with 0.95 confidence, 14 with 0.0
        // Mean per-frame = (19 * 0.95) / 33 ≈ 0.547
        let expectedMean = (Float(19) * 0.95) / Float(33)
        XCTAssertEqual(try XCTUnwrap(conf), expectedMean, accuracy: 0.01)
    }

    // MARK: - Bone Quality Rating

    func testBoneQualityRating_Empty() {
        let rating = SwingDiagnosticsEngine.boneQualityRating(from: [])
        XCTAssertNil(rating)
    }

    func testBoneQualityRating_Excellent() throws {
        let stats = [
            SwingDiagnosticsEngine.BoneStat(name: "A", meanLength: 0.3, standardDeviation: 0.01),
            SwingDiagnosticsEngine.BoneStat(name: "B", meanLength: 0.4, standardDeviation: 0.015),
        ]
        let rating = SwingDiagnosticsEngine.boneQualityRating(from: stats)
        XCTAssertNotNil(rating)
        XCTAssertLessThan(try XCTUnwrap(rating?.meanCVPercent), 5)
        XCTAssertEqual(rating?.rating, "excellent <5%")
    }

    func testBoneQualityRating_Acceptable() throws {
        let stats = [
            SwingDiagnosticsEngine.BoneStat(name: "A", meanLength: 0.3, standardDeviation: 0.024),
        ]
        let rating = SwingDiagnosticsEngine.boneQualityRating(from: stats)
        XCTAssertNotNil(rating)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(rating?.meanCVPercent), 5)
        XCTAssertLessThan(try XCTUnwrap(rating?.meanCVPercent), 10)
        XCTAssertEqual(rating?.rating, "acceptable <10%")
    }

    func testBoneQualityRating_Poor() throws {
        let stats = [
            SwingDiagnosticsEngine.BoneStat(name: "A", meanLength: 0.3, standardDeviation: 0.05),
        ]
        let rating = SwingDiagnosticsEngine.boneQualityRating(from: stats)
        XCTAssertNotNil(rating)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(rating?.meanCVPercent), 10)
        XCTAssertEqual(rating?.rating, "poor >10%")
    }
}

// MARK: - Test Data Factories

extension SwingDiagnosticsEngineTests {
    /// Build a dictionary of frames with uniform settings.
    private func makeFrames(
        count: Int,
        hasPose: Bool,
        hasPhase: Bool,
        has3D: Bool
    ) -> [Int: FrameData] {
        var frames: [Int: FrameData] = [:]
        for i in 0 ..< count {
            frames[i] = makeFrame(
                index: i,
                hasPose: hasPose,
                hasPhase: hasPhase,
                has3D: has3D
            )
        }
        return frames
    }

    /// Build a single FrameData with optional analysis results.
    private func makeFrame(
        index: Int,
        hasPose: Bool,
        hasPhase: Bool,
        has3D: Bool,
        phase: SwingPhase? = nil
    ) -> FrameData {
        let resolvedPhase = phase ?? (hasPhase ? .address : nil)
        return FrameData(
            frameIndex: index,
            timestamp: TimeInterval(index) * 0.033,
            presentationTime: CMTime(value: CMTimeValue(index), timescale: 30),
            pixelBuffer: nil,
            frameRate: 30.0,
            pose: hasPose ? makeMockPose(frameIndex: index) : nil,
            pose3D: has3D ? makeMock3DPose() : nil,
            phase: resolvedPhase.map { p in
                SwingPhaseDetection(
                    frameIndex: index,
                    timestamp: TimeInterval(index) * 0.033,
                    phase: p,
                    confidence: 0.9,
                    boundingBox: nil,
                    allConfidences: [p: 0.9]
                )
            }
        )
    }

    /// Minimal 2D pose with a few high-confidence joints.
    private func makeMockPose(frameIndex: Int) -> FrameKeypoints {
        FrameKeypoints(
            frameId: UUID(),
            frameIndex: frameIndex,
            timestamp: TimeInterval(frameIndex) * 0.033,
            keypoints: [],
            boundingBox: NormalizedRect(x: 0, y: 0, width: 1, height: 1)
        )
    }

    /// 3D pose with anatomically plausible, consistent joint positions.
    /// Uses the same default positions as BiomechanicsServiceTests.
    private func makeMock3DPose() -> FrameKeypoints3D {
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
                joints.append(Joint3D(position: defaults[i], confidence: 0.95))
            } else {
                joints.append(Joint3D(position: .zero, confidence: 0))
            }
        }

        return FrameKeypoints3D(
            keypoints2DId: UUID(),
            frameIndex: 0,
            timestamp: 0,
            joints: joints,
            rootPosition: SIMD3<Float>(0, 0, 0),
            rootOrientation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            reconstructionConfidence: 0.95
        )
    }
}
