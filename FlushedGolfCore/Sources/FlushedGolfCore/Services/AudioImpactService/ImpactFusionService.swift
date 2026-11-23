// MARK: - ImpactFusionService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Fuses audio-based and ML-based impact detection for optimal precision.
// Audio provides sub-frame temporal accuracy, ML provides visual confirmation.

import CoreMedia
import Foundation

// MARK: - FusedImpactDetection

/// Combined impact detection result from audio and ML sources.
///
/// When both audio and ML detection are available, this provides
/// the most accurate impact timing by leveraging audio's superior
/// temporal precision with ML's visual confirmation.
public struct FusedImpactDetection: Sendable, Codable {
    /// The fused impact timestamp (weighted combination or best source)
    public let timestamp: CMTime

    /// Audio-based detection, if available
    public let audioDetection: AudioImpactDetection?

    /// ML/Vision-based detection timestamp, if available
    public let mlTimestamp: CMTime?

    /// ML detection confidence (from SwingPhaseService)
    public let mlConfidence: Float?

    /// Frame index from ML detection
    public let mlFrameIndex: Int?

    /// Delta between audio and ML detection in seconds
    /// Positive = audio detected first, negative = ML detected first
    public var audioMLDelta: TimeInterval? {
        guard let audio = audioDetection, let ml = mlTimestamp else { return nil }
        return CMTimeGetSeconds(audio.timestamp) - CMTimeGetSeconds(ml)
    }

    /// Overall confidence in the fused detection (0-1)
    public let confidence: Float

    /// Source of the final timestamp
    public let primarySource: DetectionSource

    /// How the detection was computed
    public let fusionMethod: FusionMethod

    /// Detection source enumeration
    public enum DetectionSource: String, Sendable, Codable {
        case audioOnly = "audio"
        case mlOnly = "ml"
        case fusedAudioPrimary = "fused_audio"
        case fusedMLPrimary = "fused_ml"
        case fusedWeighted = "fused_weighted"
    }

    /// Fusion method enumeration
    public enum FusionMethod: String, Sendable, Codable {
        /// Only audio detection available
        case audioOnly = "audio_only"
        /// Only ML detection available
        case mlOnly = "ml_only"
        /// Both available, audio used as primary (better temporal precision)
        case audioWithMLValidation = "audio_ml_validated"
        /// Both available but disagreement, weighted average used
        case weightedFusion = "weighted"
        /// Detections too far apart, used higher confidence source
        case fallbackToHigherConfidence = "fallback_confidence"
    }

    public init(
        timestamp: CMTime,
        audioDetection: AudioImpactDetection?,
        mlTimestamp: CMTime?,
        mlConfidence: Float?,
        mlFrameIndex: Int?,
        confidence: Float,
        primarySource: DetectionSource,
        fusionMethod: FusionMethod
    ) {
        self.timestamp = timestamp
        self.audioDetection = audioDetection
        self.mlTimestamp = mlTimestamp
        self.mlConfidence = mlConfidence
        self.mlFrameIndex = mlFrameIndex
        self.confidence = confidence
        self.primarySource = primarySource
        self.fusionMethod = fusionMethod
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case timestampValue
        case timestampTimescale
        case audioDetection
        case mlTimestampValue
        case mlTimestampTimescale
        case mlConfidence
        case mlFrameIndex
        case confidence
        case primarySource
        case fusionMethod
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let value = try container.decode(Int64.self, forKey: .timestampValue)
        let timescale = try container.decode(Int32.self, forKey: .timestampTimescale)
        self.timestamp = CMTime(value: value, timescale: timescale)

        self.audioDetection = try container.decodeIfPresent(AudioImpactDetection.self, forKey: .audioDetection)

        if let mlValue = try container.decodeIfPresent(Int64.self, forKey: .mlTimestampValue),
           let mlTimescale = try container.decodeIfPresent(Int32.self, forKey: .mlTimestampTimescale) {
            self.mlTimestamp = CMTime(value: mlValue, timescale: mlTimescale)
        } else {
            self.mlTimestamp = nil
        }

        self.mlConfidence = try container.decodeIfPresent(Float.self, forKey: .mlConfidence)
        self.mlFrameIndex = try container.decodeIfPresent(Int.self, forKey: .mlFrameIndex)
        self.confidence = try container.decode(Float.self, forKey: .confidence)
        self.primarySource = try container.decode(DetectionSource.self, forKey: .primarySource)
        self.fusionMethod = try container.decode(FusionMethod.self, forKey: .fusionMethod)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(timestamp.value, forKey: .timestampValue)
        try container.encode(timestamp.timescale, forKey: .timestampTimescale)

        try container.encodeIfPresent(audioDetection, forKey: .audioDetection)

        if let ml = mlTimestamp {
            try container.encode(ml.value, forKey: .mlTimestampValue)
            try container.encode(ml.timescale, forKey: .mlTimestampTimescale)
        }

        try container.encodeIfPresent(mlConfidence, forKey: .mlConfidence)
        try container.encodeIfPresent(mlFrameIndex, forKey: .mlFrameIndex)
        try container.encode(confidence, forKey: .confidence)
        try container.encode(primarySource, forKey: .primarySource)
        try container.encode(fusionMethod, forKey: .fusionMethod)
    }
}

// MARK: - ImpactFusionConfiguration

/// Configuration for impact fusion algorithm.
public struct ImpactFusionConfiguration: Sendable {
    /// Maximum delta between audio and ML detection to consider them the same impact (seconds)
    /// At 240fps, one frame = 4.17ms; audio has ~5.8ms resolution
    /// So a 50ms window should accommodate normal variation
    public let maxDeltaSeconds: TimeInterval

    /// Weight for audio detection in weighted fusion (0-1)
    /// Audio gets higher weight due to superior temporal precision
    public let audioWeight: Float

    /// Minimum confidence for audio detection to be used as primary
    public let minAudioConfidence: Float

    /// Minimum confidence for ML detection to be used as primary
    public let minMLConfidence: Float

    /// Default configuration favoring audio precision
    public static let `default` = Self(
        maxDeltaSeconds: 0.05,
        audioWeight: 0.7,
        minAudioConfidence: 0.5,
        minMLConfidence: 0.6
    )

    /// High-precision configuration for professional analysis
    public static let highPrecision = Self(
        maxDeltaSeconds: 0.03,
        audioWeight: 0.8,
        minAudioConfidence: 0.6,
        minMLConfidence: 0.7
    )

    public init(
        maxDeltaSeconds: TimeInterval = 0.05,
        audioWeight: Float = 0.7,
        minAudioConfidence: Float = 0.5,
        minMLConfidence: Float = 0.6
    ) {
        self.maxDeltaSeconds = maxDeltaSeconds
        self.audioWeight = audioWeight
        self.minAudioConfidence = minAudioConfidence
        self.minMLConfidence = minMLConfidence
    }
}

// MARK: - ImpactFusionService

/// Service for fusing audio and ML-based impact detections.
///
/// # Fusion Strategy
/// Audio detection has higher temporal precision (~5.8ms) than video-based
/// ML detection (frame-limited, ~4.17ms at 240fps). When both are available
/// and agree within a tolerance window:
///
/// 1. Use audio timestamp as primary (sub-frame precision)
/// 2. Use ML detection for visual validation/confidence boost
/// 3. If detections disagree significantly, use weighted fusion or fallback
///
/// # Usage
/// ```swift
/// let fusion = ImpactFusionService()
///
/// // From real-time detection during recording
/// let fused = fusion.fuse(
///     audioDetection: audioImpact,
///     mlTimestamp: impactPhase.timestamp,
///     mlConfidence: impactPhase.confidence,
///     mlFrameIndex: impactPhase.frameIndex
/// )
///
/// // Access fused result
/// print("Impact at: \(fused.timestamp.seconds)s")
/// print("Delta: \(fused.audioMLDelta ?? 0)ms")
/// ```
public struct ImpactFusionService: Sendable {
    /// Configuration for fusion algorithm
    public let configuration: ImpactFusionConfiguration

    /// Create an impact fusion service.
    ///
    /// - Parameter configuration: Fusion configuration
    public init(configuration: ImpactFusionConfiguration = .default) {
        self.configuration = configuration
    }

    /// Fuse audio and ML impact detections into a single result.
    ///
    /// - Parameters:
    ///   - audioDetection: Audio-based impact detection (optional)
    ///   - mlTimestamp: ML/Vision-based impact timestamp (optional)
    ///   - mlConfidence: ML detection confidence (optional)
    ///   - mlFrameIndex: ML detection frame index (optional)
    /// - Returns: Fused detection result, or nil if no valid detection
    public func fuse(
        audioDetection: AudioImpactDetection?,
        mlTimestamp: CMTime?,
        mlConfidence: Float?,
        mlFrameIndex: Int?
    ) -> FusedImpactDetection? {
        // Case 1: No detections at all
        guard audioDetection != nil || mlTimestamp != nil else {
            return nil
        }

        // Case 2: Audio only
        if let audio = audioDetection, mlTimestamp == nil {
            return FusedImpactDetection(
                timestamp: audio.timestamp,
                audioDetection: audio,
                mlTimestamp: nil,
                mlConfidence: nil,
                mlFrameIndex: nil,
                confidence: audio.confidence,
                primarySource: .audioOnly,
                fusionMethod: .audioOnly
            )
        }

        // Case 3: ML only
        if audioDetection == nil, let ml = mlTimestamp, let mlConf = mlConfidence {
            return FusedImpactDetection(
                timestamp: ml,
                audioDetection: nil,
                mlTimestamp: ml,
                mlConfidence: mlConf,
                mlFrameIndex: mlFrameIndex,
                confidence: mlConf,
                primarySource: .mlOnly,
                fusionMethod: .mlOnly
            )
        }

        // Case 4: Both available - perform fusion
        guard let audio = audioDetection,
              let ml = mlTimestamp,
              let mlConf = mlConfidence else {
            // Shouldn't reach here, but handle gracefully
            return nil
        }

        let delta = abs(CMTimeGetSeconds(audio.timestamp) - CMTimeGetSeconds(ml))

        // Check if detections are close enough to be the same impact
        if delta <= configuration.maxDeltaSeconds {
            // Good agreement - use audio as primary (better precision)
            let fusedConfidence = min(1.0, audio.confidence * 0.7 + mlConf * 0.3)

            return FusedImpactDetection(
                timestamp: audio.timestamp,
                audioDetection: audio,
                mlTimestamp: ml,
                mlConfidence: mlConf,
                mlFrameIndex: mlFrameIndex,
                confidence: fusedConfidence,
                primarySource: .fusedAudioPrimary,
                fusionMethod: .audioWithMLValidation
            )
        }

        // Detections disagree significantly
        // Use weighted fusion if both have reasonable confidence
        if audio.confidence >= configuration.minAudioConfidence,
           mlConf >= configuration.minMLConfidence {
            // Weighted average timestamp
            let audioSeconds = CMTimeGetSeconds(audio.timestamp)
            let mlSeconds = CMTimeGetSeconds(ml)
            let audioWeight = Double(configuration.audioWeight)
            let mlWeight = Double(1.0 - configuration.audioWeight)

            let fusedSeconds = audioSeconds * audioWeight + mlSeconds * mlWeight
            let fusedTime = CMTime(seconds: fusedSeconds, preferredTimescale: audio.timestamp.timescale)

            let fusedConfidence = audio.confidence * configuration.audioWeight +
                mlConf * (1.0 - configuration.audioWeight)

            return FusedImpactDetection(
                timestamp: fusedTime,
                audioDetection: audio,
                mlTimestamp: ml,
                mlConfidence: mlConf,
                mlFrameIndex: mlFrameIndex,
                confidence: fusedConfidence * 0.8, // Reduce confidence due to disagreement
                primarySource: .fusedWeighted,
                fusionMethod: .weightedFusion
            )
        }

        // Fallback to higher confidence source
        if audio.confidence > mlConf {
            return FusedImpactDetection(
                timestamp: audio.timestamp,
                audioDetection: audio,
                mlTimestamp: ml,
                mlConfidence: mlConf,
                mlFrameIndex: mlFrameIndex,
                confidence: audio.confidence * 0.9,
                primarySource: .fusedAudioPrimary,
                fusionMethod: .fallbackToHigherConfidence
            )
        } else {
            return FusedImpactDetection(
                timestamp: ml,
                audioDetection: audio,
                mlTimestamp: ml,
                mlConfidence: mlConf,
                mlFrameIndex: mlFrameIndex,
                confidence: mlConf * 0.9,
                primarySource: .fusedMLPrimary,
                fusionMethod: .fallbackToHigherConfidence
            )
        }
    }

    /// Convert frame index to CMTime.
    ///
    /// - Parameters:
    ///   - frameIndex: Frame index
    ///   - frameRate: Video frame rate
    /// - Returns: CMTime for the frame
    public static func frameIndexToTime(_ frameIndex: Int, frameRate: Double) -> CMTime {
        CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(frameRate))
    }

    /// Convert CMTime to frame index.
    ///
    /// - Parameters:
    ///   - time: CMTime
    ///   - frameRate: Video frame rate
    /// - Returns: Nearest frame index
    public static func timeToFrameIndex(_ time: CMTime, frameRate: Double) -> Int {
        Int(round(CMTimeGetSeconds(time) * frameRate))
    }
}

// MARK: - Extensions

extension FusedImpactDetection {
    /// Human-readable description of the fusion result.
    public var description: String {
        let timeStr = String(format: "%.3f", CMTimeGetSeconds(timestamp))
        var desc = "Impact at \(timeStr)s [\(primarySource.rawValue)]"

        if let delta = audioMLDelta {
            let deltaMs = delta * 1000
            desc += String(format: " (Δ: %.1fms)", deltaMs)
        }

        return desc
    }

    /// Frame index for the impact (using ML frame index or computed from audio)
    public func frameIndex(at frameRate: Double) -> Int {
        if let mlFrame = mlFrameIndex {
            return mlFrame
        }
        return ImpactFusionService.timeToFrameIndex(timestamp, frameRate: frameRate)
    }
}
