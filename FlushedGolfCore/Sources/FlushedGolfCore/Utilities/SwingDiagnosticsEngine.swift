// MARK: - SwingDiagnosticsEngine.swift

// Testable diagnostic computations over SwingAnalysisResult frame data.
// Used by PipelineDiagnostics CLI and available for in-app debug surfaces.

import Foundation
import simd

// MARK: - SwingDiagnosticsEngine

/// Computes diagnostic statistics from pipeline frame data.
///
/// All methods use single-pass algorithms to minimize dictionary iteration overhead.
public enum SwingDiagnosticsEngine {
    // MARK: - Detection Rates

    /// Per-model detection counts from a frame dictionary.
    public struct DetectionRates: Sendable {
        public let poseCount: Int
        public let clubCount: Int
        public let phaseCount: Int
        public let pose3DCount: Int
        public let totalFrames: Int

        public func percentage(_ count: Int) -> Double {
            totalFrames > 0 ? Double(count) / Double(totalFrames) * 100 : 0
        }

        public func formatted(_ count: Int) -> String {
            String(format: "%.1f%% (%d/%d)", percentage(count), count, totalFrames)
        }
    }

    /// Computes detection rates in a single pass over the frame dictionary.
    public static func detectionRates(from frames: [Int: FrameData]) -> DetectionRates {
        var poseCount = 0, clubCount = 0, phaseCount = 0, pose3DCount = 0
        for frame in frames.values {
            if frame.pose != nil { poseCount += 1 }
            if frame.club != nil { clubCount += 1 }
            if let p = frame.phase, p.phase != .background { phaseCount += 1 }
            if frame.pose3D != nil { pose3DCount += 1 }
        }
        return DetectionRates(
            poseCount: poseCount,
            clubCount: clubCount,
            phaseCount: phaseCount,
            pose3DCount: pose3DCount,
            totalFrames: frames.count
        )
    }

    // MARK: - Bone Length Consistency

    /// Per-bone length statistics for evaluating 3D pose reconstruction quality.
    public struct BoneStat: Sendable {
        public let name: String
        public let meanLength: Float
        public let standardDeviation: Float

        /// Coefficient of variation as a fraction (multiply by 100 for percentage).
        public var coefficientOfVariation: Float {
            meanLength > 0 ? standardDeviation / meanLength : 0
        }
    }

    /// Bone pairs used for consistency analysis.
    private static let bonePairs: [(name: String, from: JointIndex, to: JointIndex)] = [
        ("Left upper arm", .leftShoulder, .leftElbow),
        ("Right upper arm", .rightShoulder, .rightElbow),
        ("Left forearm", .leftElbow, .leftWrist),
        ("Right forearm", .rightElbow, .rightWrist),
        ("Left thigh", .leftHip, .leftKnee),
        ("Right thigh", .rightHip, .rightKnee),
        ("Left shank", .leftKnee, .leftAnkle),
        ("Right shank", .rightKnee, .rightAnkle),
        ("Spine", .pelvis, .chest),
    ]

    /// Computes bone length statistics in a single pass over the frame dictionary.
    ///
    /// - Returns: Per-bone stats for bones with at least 5 valid measurements.
    public static func boneStats(from frames: [Int: FrameData]) -> [BoneStat] {
        var buckets = [[Float]](repeating: [], count: bonePairs.count)
        for i in buckets.indices {
            buckets[i].reserveCapacity(frames.count)
        }

        for frame in frames.values {
            guard let pose3D = frame.pose3D else { continue }
            for (i, pair) in bonePairs.enumerated() {
                guard let j1 = pose3D.joint(at: pair.from),
                      let j2 = pose3D.joint(at: pair.to),
                      j1.confidence > 0.3, j2.confidence > 0.3 else { continue }
                let d = simd_distance(j1.position, j2.position)
                if d > 0.01, d < 2.0 { // 1cm to 2m sanity bounds
                    buckets[i].append(d)
                }
            }
        }

        return zip(bonePairs, buckets).compactMap { pair, lengths in
            guard lengths.count >= 5 else { return nil }
            let mean = lengths.reduce(0, +) / Float(lengths.count)
            let variance = lengths.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) } / Float(lengths.count)
            return BoneStat(name: pair.name, meanLength: mean, standardDeviation: sqrt(variance))
        }
    }

    // MARK: - Phase Sequence

    /// A run-length encoded phase span.
    public struct PhaseRun: Sendable {
        public let phase: SwingPhase
        public let startFrame: Int
        public let endFrame: Int
    }

    /// Extracts the run-length encoded phase sequence, sorted by frame index.
    ///
    /// Sorts keys only (not full FrameData structs) to minimize copies.
    public static func phaseSequence(from frames: [Int: FrameData]) -> [PhaseRun] {
        var runs: [PhaseRun] = []
        for frameIndex in frames.keys.sorted() {
            guard let data = frames[frameIndex],
                  let detection = data.phase,
                  detection.phase != .background else { continue }
            let phase = detection.phase
            if let last = runs.last, last.phase == phase {
                runs[runs.count - 1] = PhaseRun(phase: phase, startFrame: last.startFrame, endFrame: frameIndex)
            } else {
                runs.append(PhaseRun(phase: phase, startFrame: frameIndex, endFrame: frameIndex))
            }
        }
        return runs
    }

    // MARK: - 3D Reconstruction Confidence

    /// Mean per-frame 3D reconstruction confidence (nil if no 3D frames).
    public static func meanReconstructionConfidence(from frames: [Int: FrameData]) -> Float? {
        var totalConf: Float = 0
        var frameCount = 0
        for frame in frames.values {
            guard let pose3D = frame.pose3D, !pose3D.joints.isEmpty else { continue }
            let sum = pose3D.joints.reduce(Float(0)) { $0 + $1.confidence }
            totalConf += sum / Float(pose3D.joints.count)
            frameCount += 1
        }
        return frameCount > 0 ? totalConf / Float(frameCount) : nil
    }

    // MARK: - Overall Bone CV Rating

    /// Returns the mean bone CV percentage and a human-readable quality rating.
    public static func boneQualityRating(from stats: [BoneStat]) -> (meanCVPercent: Float, rating: String)? {
        guard !stats.isEmpty else { return nil }
        let meanCV = stats.map(\.coefficientOfVariation).reduce(0, +) / Float(stats.count) * 100
        let rating = if meanCV < 5 {
            "excellent <5%"
        } else if meanCV < 10 {
            "acceptable <10%"
        } else {
            "poor >10%"
        }
        return (meanCV, rating)
    }
}
