// MARK: - SpectralFluxImpactService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Actor-based implementation of audio impact detection using
// spectral flux onset detection algorithm.

import AVFoundation
import CoreMedia
import Foundation

// MARK: - SpectralFluxImpactService

/// Production implementation of `AudioImpactService` using spectral flux onset detection.
///
/// # Algorithm
/// Spectral flux measures the change in magnitude spectrum between consecutive
/// FFT frames. Golf ball impacts produce a sharp transient with broad spectral
/// energy, resulting in a significant flux peak.
///
/// 1. Accumulate audio samples in ring buffer
/// 2. When enough samples: apply Hann window and compute FFT
/// 3. Calculate half-wave rectified spectral flux (increases only)
/// 4. Compare flux against adaptive threshold
/// 5. If threshold exceeded AND local maximum: detect impact
/// 6. Validate spectral signature (peak freq in golf range)
///
/// # Performance
/// - Real-time capable at 44.1kHz sample rate
/// - ~5.8ms temporal resolution (512 hop / 44100 rate)
/// - Low memory footprint (~100KB for buffers)
///
/// # iOS 26 Integration
/// iOS 26 enables simultaneous `AVCaptureMovieFileOutput` and
/// `AVCaptureAudioDataOutput`, allowing this service to run during video recording.
@available(iOS 18, macOS 14, watchOS 11, *)
public actor SpectralFluxImpactService: @preconcurrency AudioImpactService {
    // MARK: - Properties

    public let configuration: AudioImpactConfiguration

    /// FFT processor for spectral analysis
    private let fftProcessor: FFTProcessor

    /// Ring buffer for accumulating audio samples
    private let sampleBuffer: RingBuffer<Float>

    /// Adaptive threshold for onset detection
    private let adaptiveThreshold: AdaptiveThreshold

    /// Timestamp of last detected impact (for minimum inter-onset time)
    private var lastImpactTime: CMTime?

    /// Recent flux values for local maximum detection
    private var recentFluxValues: [Float] = []

    /// Maximum recent flux values to track
    private let maxRecentFlux = 5

    /// Delegate for real-time notifications
    private weak var delegate: (any AudioImpactDelegate)?

    /// Frequency bin range for analysis
    private let minBin: Int
    private let maxBin: Int

    // MARK: - Initialization

    /// Create a spectral flux impact detector.
    ///
    /// - Parameter configuration: Detection configuration
    /// - Throws: If FFT setup fails
    public init(configuration: AudioImpactConfiguration = .default) throws {
        self.configuration = configuration

        // Initialize FFT processor
        self.fftProcessor = try FFTProcessor(fftSize: configuration.fftSize)

        // Initialize ring buffer (2x FFT size for overlap)
        self.sampleBuffer = RingBuffer<Float>(capacity: configuration.fftSize * 2)

        // Initialize adaptive threshold
        self.adaptiveThreshold = AdaptiveThreshold(
            alpha: configuration.adaptiveAlpha,
            multiplier: configuration.thresholdMultiplier
        )

        // Calculate frequency bin range
        let binWidth = Float(configuration.sampleRate) / Float(configuration.fftSize)
        self.minBin = Int(configuration.minFrequency / binWidth)
        self.maxBin = Int(configuration.maxFrequency / binWidth)
    }

    // MARK: - Delegate

    /// Set the delegate for real-time impact notifications.
    ///
    /// - Parameter delegate: The delegate to receive notifications
    public func setDelegate(_ delegate: (any AudioImpactDelegate)?) {
        self.delegate = delegate
    }

    // MARK: - AudioImpactService Implementation

    public func processAudioBuffer(_ sampleBuffer: CMSampleBuffer) async -> AudioImpactDetection? {
        // Get presentation timestamp
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // Extract audio samples
        guard let samples = extractSamples(from: sampleBuffer) else {
            return nil
        }

        // Add samples to ring buffer
        self.sampleBuffer.write(samples)

        // Process frames with overlap
        var detection: AudioImpactDetection?

        while self.sampleBuffer.availableCount >= configuration.fftSize {
            // Get samples for FFT
            let frameSamples = self.sampleBuffer.peek(configuration.fftSize)

            // Advance by hop size (not full frame) to allow overlap
            self.sampleBuffer.advance(configuration.hopSize)

            // Calculate frame timestamp based on buffer position
            let frameTime = presentationTime

            // Process this frame
            if let impact = processFrame(frameSamples, timestamp: frameTime) {
                detection = impact

                // Notify delegate on main actor
                if let delegate = self.delegate {
                    Task { @MainActor in
                        delegate.audioImpactDetected(impact)
                    }
                }
            }
        }

        return detection
    }

    public func processExtractedAudio(_ audioData: ExtractedAudioData) async -> AudioImpactDetection? {
        // Add samples to ring buffer
        self.sampleBuffer.write(audioData.samples)

        // Process frames with overlap
        var detection: AudioImpactDetection?

        while self.sampleBuffer.availableCount >= configuration.fftSize {
            // Get samples for FFT
            let frameSamples = self.sampleBuffer.peek(configuration.fftSize)

            // Advance by hop size (not full frame) to allow overlap
            self.sampleBuffer.advance(configuration.hopSize)

            // Calculate frame timestamp based on buffer position
            let frameTime = audioData.presentationTime

            // Process this frame
            if let impact = processFrame(frameSamples, timestamp: frameTime) {
                detection = impact

                // Notify delegate on main actor
                if let delegate = self.delegate {
                    Task { @MainActor in
                        delegate.audioImpactDetected(impact)
                    }
                }
            }
        }

        return detection
    }

    public func analyzeAudioTrack(
        from videoURL: URL,
        timeRange: CMTimeRange?
    ) async throws -> [AudioImpactDetection] {
        // Reset state for fresh analysis
        await reset()

        let asset = AVURLAsset(url: videoURL)

        // Get audio track
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let audioTrack = audioTracks.first else {
            throw AudioImpactServiceError.audioTrackNotFound
        }

        // Create asset reader
        let reader = try AVAssetReader(asset: asset)

        // Configure output settings for PCM float
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: configuration.sampleRate,
            AVNumberOfChannelsKey: 1
        ]

        let trackOutput = AVAssetReaderTrackOutput(
            track: audioTrack,
            outputSettings: outputSettings
        )
        trackOutput.alwaysCopiesSampleData = false

        reader.add(trackOutput)

        // Set time range if specified
        if let range = timeRange {
            reader.timeRange = range
        }

        // Start reading
        guard reader.startReading() else {
            throw AudioImpactServiceError.processingFailed(
                reason: reader.error?.localizedDescription ?? "Unknown error"
            )
        }

        var detections: [AudioImpactDetection] = []

        // Process all sample buffers
        // Note: Processing is done inline without autoreleasepool to avoid
        // Swift 6 concurrency issues with actor isolation
        while reader.status == .reading {
            guard let buffer = trackOutput.copyNextSampleBuffer() else {
                break
            }

            let presentationTime = CMSampleBufferGetPresentationTimeStamp(buffer)

            if let samples = extractSamples(from: buffer) {
                self.sampleBuffer.write(samples)

                // Process frames
                while self.sampleBuffer.availableCount >= configuration.fftSize {
                    let frameSamples = self.sampleBuffer.peek(configuration.fftSize)
                    self.sampleBuffer.advance(configuration.hopSize)

                    if let impact = processFrame(frameSamples, timestamp: presentationTime) {
                        detections.append(impact)
                    }
                }
            }
        }

        if reader.status == .failed {
            throw AudioImpactServiceError.processingFailed(
                reason: reader.error?.localizedDescription ?? "Reading failed"
            )
        }

        // Sort by timestamp and return
        return detections.sorted { $0.timestamp < $1.timestamp }
    }

    public func reset() async {
        sampleBuffer.clear()
        fftProcessor.reset()
        adaptiveThreshold.reset()
        lastImpactTime = nil
        recentFluxValues.removeAll()
    }

    public nonisolated func bestImpact(from detections: [AudioImpactDetection]) -> AudioImpactDetection? {
        // Filter to high-confidence detections with valid spectral signature
        let validDetections = detections.filter(\.isHighConfidence)

        // Return highest confidence detection
        return validDetections.max { $0.confidence < $1.confidence }
    }

    // MARK: - Private Methods

    /// Extract Float samples from a CMSampleBuffer.
    private nonisolated func extractSamples(from sampleBuffer: CMSampleBuffer) -> [Float]? {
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

        guard status == kCMBlockBufferNoErr, let data = dataPointer else {
            return nil
        }

        // Convert to Float array
        let floatCount = length / MemoryLayout<Float>.size
        let floatPointer = data.withMemoryRebound(to: Float.self, capacity: floatCount) { $0 }

        return Array(UnsafeBufferPointer(start: floatPointer, count: floatCount))
    }

    /// Process a single FFT frame and check for impact.
    private func processFrame(_ samples: [Float], timestamp: CMTime) -> AudioImpactDetection? {
        // Compute magnitude spectrum
        let magnitude = fftProcessor.computeMagnitudeSpectrum(samples)

        // Compute spectral flux in the golf impact frequency band
        let flux = fftProcessor.computeSpectralFlux(
            magnitude,
            minBin: minBin,
            maxBin: maxBin
        )

        // Update recent flux values for local maximum detection
        recentFluxValues.append(flux)
        if recentFluxValues.count > maxRecentFlux {
            recentFluxValues.removeFirst()
        }

        // Check minimum flux threshold
        guard flux >= configuration.minimumFluxThreshold else {
            _ = adaptiveThreshold.update(flux)
            return nil
        }

        // Check adaptive threshold
        let exceedsThreshold = adaptiveThreshold.update(flux)

        guard exceedsThreshold else {
            return nil
        }

        // Check for local maximum (current flux should be peak)
        guard isLocalMaximum(flux) else {
            return nil
        }

        // Check minimum inter-onset time
        if let lastTime = lastImpactTime {
            let timeSinceLast = CMTimeGetSeconds(timestamp) - CMTimeGetSeconds(lastTime)
            guard timeSinceLast >= configuration.minimumInterOnsetTime else {
                return nil
            }
        }

        // Find peak frequency for validation
        let peakFreq = fftProcessor.findPeakFrequency(
            magnitude,
            sampleRate: configuration.sampleRate,
            minFreq: configuration.minFrequency,
            maxFreq: configuration.maxFrequency
        )

        // Validate peak frequency is in golf impact range
        guard peakFreq >= 1500, peakFreq <= 10000 else {
            return nil
        }

        // Calculate confidence based on how much flux exceeds threshold
        let threshold = adaptiveThreshold.threshold
        let confidence = min(1.0, (flux - threshold) / threshold + 0.5)

        // Record impact time
        lastImpactTime = timestamp

        return AudioImpactDetection(
            timestamp: timestamp,
            confidence: confidence,
            peakFrequency: peakFreq,
            spectralFlux: flux,
            frameIndex: nil
        )
    }

    /// Check if the current flux value is a local maximum.
    private func isLocalMaximum(_ currentFlux: Float) -> Bool {
        guard recentFluxValues.count >= 3 else {
            return false
        }

        // Current value should be the maximum in the window
        let maxFlux = recentFluxValues.max() ?? 0
        return currentFlux >= maxFlux
    }
}

// MARK: - Factory Extension

@available(iOS 18, macOS 14, watchOS 11, *)
extension AudioImpactService where Self == SpectralFluxImpactService {
    /// Create default spectral flux impact service.
    public static var `default`: SpectralFluxImpactService {
        get throws {
            try SpectralFluxImpactService()
        }
    }

    /// Create spectral flux impact service with custom configuration.
    public static func spectralFlux(
        configuration: AudioImpactConfiguration
    ) throws -> SpectralFluxImpactService {
        try SpectralFluxImpactService(configuration: configuration)
    }
}
