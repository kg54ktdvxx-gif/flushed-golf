// MARK: - AudioImpactService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Audio-based golf ball impact detection using spectral flux onset detection.
// iOS 26 enables simultaneous MovieFileOutput and AudioDataOutput in AVCaptureSession.

import AVFoundation
import CoreMedia
import Foundation

// MARK: - AudioImpactDetection

/// Result of audio-based impact detection for a single frame.
///
/// Contains the precise timestamp of the detected impact sound,
/// confidence level, and spectral characteristics for validation.
public struct AudioImpactDetection: Sendable, Codable {
    /// Precise timestamp of the detected impact
    public let timestamp: CMTime

    /// Detection confidence (0-1)
    /// Higher values indicate stronger spectral flux peak
    public let confidence: Float

    /// Peak frequency of the impact sound in Hz
    /// Golf ball impacts typically show peaks in 1.5-10kHz range
    public let peakFrequency: Float

    /// Spectral flux value at detection (for debugging)
    public let spectralFlux: Float

    /// Frame index in the video (if synced)
    public let frameIndex: Int?

    /// Whether this detection is considered high-confidence
    public var isHighConfidence: Bool {
        confidence >= 0.7 && peakFrequency >= 1500 && peakFrequency <= 10000
    }

    public init(
        timestamp: CMTime,
        confidence: Float,
        peakFrequency: Float,
        spectralFlux: Float,
        frameIndex: Int? = nil
    ) {
        self.timestamp = timestamp
        self.confidence = confidence
        self.peakFrequency = peakFrequency
        self.spectralFlux = spectralFlux
        self.frameIndex = frameIndex
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case timestampValue
        case timestampTimescale
        case confidence
        case peakFrequency
        case spectralFlux
        case frameIndex
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decode(Int64.self, forKey: .timestampValue)
        let timescale = try container.decode(Int32.self, forKey: .timestampTimescale)
        self.timestamp = CMTime(value: value, timescale: timescale)
        self.confidence = try container.decode(Float.self, forKey: .confidence)
        self.peakFrequency = try container.decode(Float.self, forKey: .peakFrequency)
        self.spectralFlux = try container.decode(Float.self, forKey: .spectralFlux)
        self.frameIndex = try container.decodeIfPresent(Int.self, forKey: .frameIndex)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(timestamp.value, forKey: .timestampValue)
        try container.encode(timestamp.timescale, forKey: .timestampTimescale)
        try container.encode(confidence, forKey: .confidence)
        try container.encode(peakFrequency, forKey: .peakFrequency)
        try container.encode(spectralFlux, forKey: .spectralFlux)
        try container.encodeIfPresent(frameIndex, forKey: .frameIndex)
    }
}

// MARK: - ExtractedAudioData

/// Sendable container for audio data extracted from CMSampleBuffer.
///
/// Use this to pass audio data across actor boundaries in Swift 6.2+.
/// Extract using `AudioImpactService.extractAudioData(from:)` synchronously
/// before entering an async context.
public struct ExtractedAudioData: Sendable {
    /// Presentation timestamp of the audio buffer
    public let presentationTime: CMTime

    /// Audio samples as floating-point values
    public let samples: [Float]

    public init(presentationTime: CMTime, samples: [Float]) {
        self.presentationTime = presentationTime
        self.samples = samples
    }

    /// Extract audio data from a CMSampleBuffer synchronously.
    ///
    /// Call this BEFORE entering an async Task to avoid data race issues
    /// with non-Sendable CMSampleBuffer.
    ///
    /// - Parameter sampleBuffer: The audio sample buffer from AVCaptureAudioDataOutput
    /// - Returns: Extracted audio data, or nil if extraction fails
    public static func extract(from sampleBuffer: CMSampleBuffer) -> ExtractedAudioData? {
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return nil
        }

        var length = 0
        var dataPointer: UnsafeMutablePointer<Int8>?

        let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
        )

        guard status == kCMBlockBufferNoErr, let pointer = dataPointer else {
            return nil
        }

        // Get format description for sample interpretation
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return nil
        }

        // Get audio stream basic description
        guard let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }

        let bytesPerSample = Int(asbd.pointee.mBitsPerChannel / 8)
        let numSamples = length / bytesPerSample

        var samples = [Float](repeating: 0, count: numSamples)

        // Convert based on format
        if asbd.pointee.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            // Float format
            pointer.withMemoryRebound(to: Float.self, capacity: numSamples) { floatPointer in
                for i in 0 ..< numSamples {
                    samples[i] = floatPointer[i]
                }
            }
        } else if bytesPerSample == 2 {
            // Int16 format (most common)
            pointer.withMemoryRebound(to: Int16.self, capacity: numSamples) { int16Pointer in
                for i in 0 ..< numSamples {
                    samples[i] = Float(int16Pointer[i]) / Float(Int16.max)
                }
            }
        } else {
            return nil
        }

        return ExtractedAudioData(presentationTime: presentationTime, samples: samples)
    }
}

// MARK: - AudioImpactConfiguration

/// Configuration for audio-based impact detection.
///
/// Tuned for golf ball impact sounds which exhibit:
/// - Sharp transient onset
/// - Peak frequencies in 1.5-10kHz range
/// - Short duration (~10-30ms)
public struct AudioImpactConfiguration: Sendable {
    /// Sample rate for audio processing (Hz)
    /// Standard: 44100 Hz
    public let sampleRate: Double

    /// FFT frame size in samples
    /// 1024 samples @ 44.1kHz = ~23ms window
    public let fftSize: Int

    /// Hop size between FFT frames in samples
    /// 512 samples @ 44.1kHz = ~11.6ms resolution
    public let hopSize: Int

    /// Minimum frequency for analysis band (Hz)
    /// Golf impact sounds start around 1kHz
    public let minFrequency: Float

    /// Maximum frequency for analysis band (Hz)
    /// Golf impact sounds extend to ~10kHz
    public let maxFrequency: Float

    /// Adaptive threshold multiplier for onset detection
    /// Impact must exceed (mean + multiplier * stddev) to trigger
    public let thresholdMultiplier: Float

    /// Minimum time between detections in seconds
    /// Prevents multiple triggers from a single impact
    public let minimumInterOnsetTime: TimeInterval

    /// Exponential moving average alpha for adaptive threshold
    /// Lower = slower adaptation, higher = faster adaptation
    public let adaptiveAlpha: Float

    /// Minimum spectral flux value for consideration
    /// Filters out low-energy background noise
    public let minimumFluxThreshold: Float

    /// FFT window size in seconds
    public var windowDuration: TimeInterval {
        TimeInterval(fftSize) / sampleRate
    }

    /// Hop duration in seconds (temporal resolution)
    public var hopDuration: TimeInterval {
        TimeInterval(hopSize) / sampleRate
    }

    /// Frequency resolution in Hz
    public var frequencyResolution: Float {
        Float(sampleRate) / Float(fftSize)
    }

    /// Default configuration optimized for golf ball impact detection
    public static let `default` = Self(
        sampleRate: 44100,
        fftSize: 1024,
        hopSize: 512,
        minFrequency: 1000,
        maxFrequency: 10000,
        thresholdMultiplier: 1.5,
        minimumInterOnsetTime: 0.1,
        adaptiveAlpha: 0.1,
        minimumFluxThreshold: 0.01
    )

    /// High-precision configuration for detailed analysis
    /// Uses smaller hop size for better temporal resolution
    public static let highPrecision = Self(
        sampleRate: 44100,
        fftSize: 1024,
        hopSize: 256,
        minFrequency: 1000,
        maxFrequency: 10000,
        thresholdMultiplier: 1.5,
        minimumInterOnsetTime: 0.1,
        adaptiveAlpha: 0.1,
        minimumFluxThreshold: 0.01
    )

    /// Low-latency configuration for real-time detection
    /// Trades accuracy for speed
    public static let realtime = Self(
        sampleRate: 44100,
        fftSize: 512,
        hopSize: 256,
        minFrequency: 1500,
        maxFrequency: 8000,
        thresholdMultiplier: 2.0,
        minimumInterOnsetTime: 0.15,
        adaptiveAlpha: 0.2,
        minimumFluxThreshold: 0.02
    )

    public init(
        sampleRate: Double = 44100,
        fftSize: Int = 1024,
        hopSize: Int = 512,
        minFrequency: Float = 1000,
        maxFrequency: Float = 10000,
        thresholdMultiplier: Float = 1.5,
        minimumInterOnsetTime: TimeInterval = 0.1,
        adaptiveAlpha: Float = 0.1,
        minimumFluxThreshold: Float = 0.01
    ) {
        self.sampleRate = sampleRate
        self.fftSize = fftSize
        self.hopSize = hopSize
        self.minFrequency = minFrequency
        self.maxFrequency = maxFrequency
        self.thresholdMultiplier = thresholdMultiplier
        self.minimumInterOnsetTime = minimumInterOnsetTime
        self.adaptiveAlpha = adaptiveAlpha
        self.minimumFluxThreshold = minimumFluxThreshold
    }
}

// MARK: - AudioImpactService

/// Service protocol for audio-based golf ball impact detection.
///
/// Uses spectral flux onset detection to identify the precise moment
/// of club-ball impact from audio data. This provides sub-frame
/// temporal precision when combined with video-based ML detection.
///
/// # Algorithm
/// 1. Apply Hann window to audio frame
/// 2. Compute FFT magnitude spectrum
/// 3. Calculate half-wave rectified spectral flux
/// 4. Compare against adaptive threshold
/// 5. Validate spectral signature of candidate
///
/// # iOS 26 Feature
/// iOS 26 enables simultaneous `AVCaptureMovieFileOutput` and
/// `AVCaptureAudioDataOutput` in the same capture session,
/// allowing real-time audio analysis during video recording.
public protocol AudioImpactService: Sendable {
    /// Current configuration
    var configuration: AudioImpactConfiguration { get }

    /// Process an audio sample buffer and detect impacts.
    ///
    /// Call this method from `AVCaptureAudioOutputSampleBufferDelegate`
    /// for real-time detection during recording.
    ///
    /// - Parameter sampleBuffer: Audio sample buffer from capture
    /// - Returns: Impact detection if detected, nil otherwise
    func processAudioBuffer(_ sampleBuffer: CMSampleBuffer) async -> AudioImpactDetection?

    /// Process pre-extracted audio data and detect impacts.
    ///
    /// Use this method when crossing actor boundaries in Swift 6.2+
    /// to avoid data race issues with non-Sendable CMSampleBuffer.
    /// Extract data using `ExtractedAudioData.extract(from:)` BEFORE
    /// entering an async context.
    ///
    /// - Parameter audioData: Pre-extracted audio samples and timestamp
    /// - Returns: Impact detection if detected, nil otherwise
    func processExtractedAudio(_ audioData: ExtractedAudioData) async -> AudioImpactDetection?

    /// Analyze audio track from a video file for impact detection.
    ///
    /// Processes the entire audio track and returns all detected impacts.
    /// Use for post-recording analysis.
    ///
    /// - Parameters:
    ///   - videoURL: URL of the video file
    ///   - timeRange: Optional time range to analyze (nil = entire file)
    /// - Returns: Array of detected impacts, sorted by timestamp
    func analyzeAudioTrack(
        from videoURL: URL,
        timeRange: CMTimeRange?
    ) async throws -> [AudioImpactDetection]

    /// Reset the detector state.
    ///
    /// Call this when starting a new recording or analysis session
    /// to clear any accumulated state.
    func reset() async

    /// Get the most confident impact detection from a session.
    ///
    /// - Parameter detections: Array of detections from a session
    /// - Returns: The highest-confidence valid detection, or nil
    func bestImpact(from detections: [AudioImpactDetection]) -> AudioImpactDetection?
}

// MARK: - AudioImpactServiceError

/// Errors that can occur during audio impact detection.
public enum AudioImpactServiceError: Error, LocalizedError {
    case audioTrackNotFound
    case sampleBufferReadFailed
    case invalidAudioFormat
    case processingFailed(reason: String)
    case fftSetupFailed

    public var errorDescription: String? {
        switch self {
        case .audioTrackNotFound:
            "No audio track found in video file"
        case .sampleBufferReadFailed:
            "Failed to read audio sample buffer"
        case .invalidAudioFormat:
            "Invalid audio format - expected PCM float"
        case let .processingFailed(reason):
            "Audio processing failed: \(reason)"
        case .fftSetupFailed:
            "Failed to initialize FFT processor"
        }
    }
}

// MARK: - AudioImpactDelegate

/// Delegate protocol for receiving real-time impact detection events.
///
/// Implement this to receive callbacks when impacts are detected
/// during live recording.
public protocol AudioImpactDelegate: AnyObject, Sendable {
    /// Called when an impact is detected in real-time.
    ///
    /// - Parameter detection: The detected impact
    @MainActor
    func audioImpactDetected(_ detection: AudioImpactDetection)
}
