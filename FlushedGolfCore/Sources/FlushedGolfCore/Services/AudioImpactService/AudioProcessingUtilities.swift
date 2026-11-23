// MARK: - AudioProcessingUtilities.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Audio processing utilities for spectral flux onset detection.
// Uses Apple's Accelerate framework for efficient DSP operations.

import Accelerate
import Foundation

// MARK: - RingBuffer

/// Thread-safe ring buffer for accumulating audio samples.
///
/// Used to collect samples until we have enough for an FFT frame,
/// with overlap between frames controlled by hop size.
public final class RingBuffer<Element: Numeric>: @unchecked Sendable {
    private var buffer: [Element]
    private var writeIndex: Int = 0
    private var readIndex: Int = 0
    private var count: Int = 0
    private let lock = NSLock()

    /// Maximum number of elements the buffer can hold
    public let capacity: Int

    /// Current number of elements in the buffer
    public var availableCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// Whether the buffer is empty
    public var isEmpty: Bool {
        availableCount == 0
    }

    /// Whether the buffer is full
    public var isFull: Bool {
        availableCount == capacity
    }

    /// Create a ring buffer with specified capacity.
    ///
    /// - Parameter capacity: Maximum number of elements
    public init(capacity: Int) {
        self.capacity = capacity
        self.buffer = [Element](repeating: 0, count: capacity)
    }

    /// Write samples to the buffer.
    ///
    /// If the buffer overflows, oldest samples are discarded.
    ///
    /// - Parameter samples: Samples to write
    /// - Returns: Number of samples actually written
    @discardableResult
    public func write(_ samples: [Element]) -> Int {
        lock.lock()
        defer { lock.unlock() }

        var written = 0
        for sample in samples {
            buffer[writeIndex] = sample
            writeIndex = (writeIndex + 1) % capacity

            if count < capacity {
                count += 1
            } else {
                // Buffer overflow - move read pointer
                readIndex = (readIndex + 1) % capacity
            }
            written += 1
        }

        return written
    }

    /// Write samples from an unsafe buffer pointer.
    ///
    /// - Parameters:
    ///   - pointer: Pointer to sample data
    ///   - count: Number of samples to write
    /// - Returns: Number of samples written
    @discardableResult
    public func write(from pointer: UnsafeBufferPointer<Element>, count sampleCount: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }

        let toWrite = min(sampleCount, pointer.count)
        var written = 0

        for i in 0 ..< toWrite {
            buffer[writeIndex] = pointer[i]
            writeIndex = (writeIndex + 1) % capacity

            if count < capacity {
                count += 1
            } else {
                readIndex = (readIndex + 1) % capacity
            }
            written += 1
        }

        return written
    }

    /// Read samples from the buffer without removing them.
    ///
    /// - Parameter requestedCount: Number of samples to read
    /// - Returns: Array of samples (may be fewer than requested if buffer is partial)
    public func peek(_ requestedCount: Int) -> [Element] {
        lock.lock()
        defer { lock.unlock() }

        let toRead = min(requestedCount, count)
        var result = [Element]()
        result.reserveCapacity(toRead)

        var idx = readIndex
        for _ in 0 ..< toRead {
            result.append(buffer[idx])
            idx = (idx + 1) % capacity
        }

        return result
    }

    /// Read and remove samples from the buffer.
    ///
    /// - Parameter requestedCount: Number of samples to read
    /// - Returns: Array of samples
    public func read(_ requestedCount: Int) -> [Element] {
        lock.lock()
        defer { lock.unlock() }

        let toRead = min(requestedCount, count)
        var result = [Element]()
        result.reserveCapacity(toRead)

        for _ in 0 ..< toRead {
            result.append(buffer[readIndex])
            readIndex = (readIndex + 1) % capacity
            count -= 1
        }

        return result
    }

    /// Advance the read pointer without returning samples.
    ///
    /// Used to implement hop size (overlap) in STFT.
    ///
    /// - Parameter advanceCount: Number of samples to skip
    public func advance(_ advanceCount: Int) {
        lock.lock()
        defer { lock.unlock() }

        let toAdvance = min(advanceCount, count)
        readIndex = (readIndex + toAdvance) % capacity
        count -= toAdvance
    }

    /// Clear all samples from the buffer.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }

        writeIndex = 0
        readIndex = 0
        count = 0
    }
}

// MARK: - FFTProcessorError

/// Errors that can occur during FFT processing.
public enum FFTProcessorError: Error, LocalizedError {
    case invalidFFTSize
    case setupFailed

    public var errorDescription: String? {
        switch self {
        case .invalidFFTSize:
            "FFT size must be a positive power of 2"
        case .setupFailed:
            "Failed to initialize FFT processor"
        }
    }
}

// MARK: - FFTProcessor

/// FFT processor for spectral analysis using Accelerate framework.
///
/// Provides efficient FFT computation with Hann windowing for
/// spectral flux onset detection.
public final class FFTProcessor: @unchecked Sendable {
    /// FFT size (must be power of 2)
    public let fftSize: Int

    /// Log2 of FFT size for vDSP
    private let log2n: vDSP_Length

    /// FFT setup object
    private let fftSetup: FFTSetup

    /// Hann window coefficients
    private let window: [Float]

    /// Temporary buffer for windowed samples
    private var windowedSamples: [Float]

    /// Split complex buffers for FFT
    private var realPart: [Float]
    private var imagPart: [Float]

    /// Previous frame's magnitude spectrum (for spectral flux)
    private var previousMagnitude: [Float]

    /// Lock for thread safety
    private let lock = NSLock()

    /// Number of frequency bins
    public var binCount: Int {
        fftSize / 2
    }

    /// Create an FFT processor.
    ///
    /// - Parameter fftSize: FFT size (must be power of 2)
    /// - Throws: `FFTProcessorError` if initialization fails
    public init(fftSize: Int) throws {
        guard fftSize > 0, (fftSize & (fftSize - 1)) == 0 else {
            throw FFTProcessorError.invalidFFTSize
        }

        self.fftSize = fftSize
        self.log2n = vDSP_Length(log2(Float(fftSize)))

        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw FFTProcessorError.setupFailed
        }
        self.fftSetup = setup

        // Generate Hann window
        var hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.window = hannWindow

        // Allocate buffers
        self.windowedSamples = [Float](repeating: 0, count: fftSize)
        self.realPart = [Float](repeating: 0, count: fftSize / 2)
        self.imagPart = [Float](repeating: 0, count: fftSize / 2)
        self.previousMagnitude = [Float](repeating: 0, count: fftSize / 2)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    /// Compute magnitude spectrum from audio samples.
    ///
    /// - Parameter samples: Audio samples (must be fftSize length)
    /// - Returns: Magnitude spectrum (fftSize/2 bins)
    public func computeMagnitudeSpectrum(_ samples: [Float]) -> [Float] {
        lock.lock()
        defer { lock.unlock() }

        guard samples.count >= fftSize else {
            return [Float](repeating: 0, count: fftSize / 2)
        }

        // Apply Hann window
        vDSP_vmul(samples, 1, window, 1, &windowedSamples, 1, vDSP_Length(fftSize))

        // Pack into split complex format and perform FFT
        realPart.withUnsafeMutableBufferPointer { realPtr in
            imagPart.withUnsafeMutableBufferPointer { imagPtr in
                guard let realBase = realPtr.baseAddress, let imagBase = imagPtr.baseAddress else { return }
                var splitComplex = DSPSplitComplex(
                    realp: realBase,
                    imagp: imagBase
                )

                // Convert real samples to split complex
                windowedSamples.withUnsafeBufferPointer { samplesPtr in
                    guard let samplesBase = samplesPtr.baseAddress else { return }
                    samplesBase
                        .withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complexPtr in
                            vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(fftSize / 2))
                        }
                }

                // Perform FFT
                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(kFFTDirection_Forward))
            }
        }

        // Calculate magnitude spectrum
        var magnitude = [Float](repeating: 0, count: fftSize / 2)
        realPart.withUnsafeMutableBufferPointer { realPtr in
            imagPart.withUnsafeMutableBufferPointer { imagPtr in
                guard let realBase = realPtr.baseAddress, let imagBase = imagPtr.baseAddress else { return }
                var splitComplex = DSPSplitComplex(
                    realp: realBase,
                    imagp: imagBase
                )
                vDSP_zvabs(&splitComplex, 1, &magnitude, 1, vDSP_Length(fftSize / 2))
            }
        }

        // Normalize
        var scale = Float(2.0) / Float(fftSize)
        vDSP_vsmul(magnitude, 1, &scale, &magnitude, 1, vDSP_Length(fftSize / 2))

        return magnitude
    }

    /// Compute spectral flux (half-wave rectified difference).
    ///
    /// Spectral flux measures the amount of change in the spectrum
    /// from one frame to the next, emphasizing increases (onsets).
    ///
    /// - Parameters:
    ///   - currentMagnitude: Current frame's magnitude spectrum
    ///   - minBin: Minimum frequency bin to include
    ///   - maxBin: Maximum frequency bin to include
    /// - Returns: Spectral flux value
    public func computeSpectralFlux(
        _ currentMagnitude: [Float],
        minBin: Int = 0,
        maxBin: Int? = nil
    ) -> Float {
        lock.lock()
        defer { lock.unlock() }

        let endBin = maxBin ?? (fftSize / 2)
        let binRange = minBin ..< min(endBin, currentMagnitude.count)

        var flux: Float = 0

        for i in binRange {
            // Half-wave rectification: only count increases
            let diff = currentMagnitude[i] - previousMagnitude[i]
            if diff > 0 {
                flux += diff
            }
        }

        // Update previous magnitude for next frame
        if currentMagnitude.count == previousMagnitude.count {
            previousMagnitude = currentMagnitude
        }

        return flux
    }

    /// Find peak frequency in magnitude spectrum.
    ///
    /// - Parameters:
    ///   - magnitude: Magnitude spectrum
    ///   - sampleRate: Sample rate in Hz
    ///   - minFreq: Minimum frequency to consider (Hz)
    ///   - maxFreq: Maximum frequency to consider (Hz)
    /// - Returns: Peak frequency in Hz
    public func findPeakFrequency(
        _ magnitude: [Float],
        sampleRate: Double,
        minFreq: Float = 0,
        maxFreq: Float = .infinity
    ) -> Float {
        let binWidth = Float(sampleRate) / Float(fftSize)
        let minBin = Int(minFreq / binWidth)
        let maxBin = min(Int(maxFreq / binWidth), magnitude.count - 1)

        guard minBin < maxBin else { return 0 }

        var maxValue: Float = 0
        var maxIndex: vDSP_Length = 0

        magnitude.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            let startPtr = base + minBin
            let count = vDSP_Length(maxBin - minBin)
            vDSP_maxvi(startPtr, 1, &maxValue, &maxIndex, count)
        }

        return Float(minBin + Int(maxIndex)) * binWidth
    }

    /// Calculate spectral centroid (center of mass of spectrum).
    ///
    /// - Parameters:
    ///   - magnitude: Magnitude spectrum
    ///   - sampleRate: Sample rate in Hz
    /// - Returns: Spectral centroid in Hz
    public func computeSpectralCentroid(
        _ magnitude: [Float],
        sampleRate: Double
    ) -> Float {
        let binWidth = Float(sampleRate) / Float(fftSize)
        var weightedSum: Float = 0
        var magnitudeSum: Float = 0

        for (bin, mag) in magnitude.enumerated() {
            let freq = Float(bin) * binWidth
            weightedSum += freq * mag
            magnitudeSum += mag
        }

        return magnitudeSum > 0 ? weightedSum / magnitudeSum : 0
    }

    /// Calculate spectral rolloff frequency.
    ///
    /// The frequency below which a specified percentage of spectral energy exists.
    ///
    /// - Parameters:
    ///   - magnitude: Magnitude spectrum
    ///   - sampleRate: Sample rate in Hz
    ///   - rolloffPercent: Percentage threshold (default 0.85 = 85%)
    /// - Returns: Rolloff frequency in Hz
    public func computeSpectralRolloff(
        _ magnitude: [Float],
        sampleRate: Double,
        rolloffPercent: Float = 0.85
    ) -> Float {
        let binWidth = Float(sampleRate) / Float(fftSize)

        // Calculate total energy
        var totalEnergy: Float = 0
        vDSP_sve(magnitude, 1, &totalEnergy, vDSP_Length(magnitude.count))

        let threshold = totalEnergy * rolloffPercent
        var cumulativeEnergy: Float = 0

        for (bin, mag) in magnitude.enumerated() {
            cumulativeEnergy += mag
            if cumulativeEnergy >= threshold {
                return Float(bin) * binWidth
            }
        }

        return Float(magnitude.count) * binWidth
    }

    /// Estimate bandwidth around peak frequency.
    ///
    /// - Parameters:
    ///   - magnitude: Magnitude spectrum
    ///   - peakBin: Index of peak frequency bin
    ///   - sampleRate: Sample rate in Hz
    ///   - dropoff: dB dropoff from peak to define bandwidth (default 3dB)
    /// - Returns: Bandwidth in Hz
    public func computeBandwidth(
        _ magnitude: [Float],
        peakBin: Int,
        sampleRate: Double,
        dropoff: Float = 3.0
    ) -> Float {
        let binWidth = Float(sampleRate) / Float(fftSize)
        let peakMag = magnitude[peakBin]
        let threshold = peakMag * pow(10, -dropoff / 20)

        var lowBin = peakBin
        var highBin = peakBin

        // Find lower bound
        while lowBin > 0, magnitude[lowBin] > threshold {
            lowBin -= 1
        }

        // Find upper bound
        while highBin < magnitude.count - 1, magnitude[highBin] > threshold {
            highBin += 1
        }

        return Float(highBin - lowBin) * binWidth
    }

    /// Reset the processor state (clear previous magnitude).
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        previousMagnitude = [Float](repeating: 0, count: fftSize / 2)
    }
}

// MARK: - AdaptiveThreshold

/// Adaptive threshold calculator for onset detection.
///
/// Uses exponential moving average to adapt to the signal level,
/// triggering when the signal exceeds mean + multiplier * stddev.
public final class AdaptiveThreshold: @unchecked Sendable {
    /// EMA alpha (smoothing factor)
    private let alpha: Float

    /// Threshold multiplier (number of standard deviations above mean)
    private let multiplier: Float

    /// Running mean estimate
    private var mean: Float = 0

    /// Running variance estimate
    private var variance: Float = 0

    /// Number of samples processed
    private var count: Int = 0

    /// Lock for thread safety
    private let lock = NSLock()

    /// Current threshold value
    public var threshold: Float {
        lock.lock()
        defer { lock.unlock() }
        let stddev = sqrt(max(variance, 0))
        return mean + multiplier * stddev
    }

    /// Create an adaptive threshold calculator.
    ///
    /// - Parameters:
    ///   - alpha: EMA smoothing factor (0-1, higher = faster adaptation)
    ///   - multiplier: Number of standard deviations above mean for threshold
    public init(alpha: Float = 0.1, multiplier: Float = 1.5) {
        self.alpha = alpha
        self.multiplier = multiplier
    }

    /// Update threshold with a new sample value.
    ///
    /// - Parameter value: New sample value
    /// - Returns: Whether the value exceeds the current threshold
    @discardableResult
    public func update(_ value: Float) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let exceedsThreshold: Bool

        if count == 0 { // swiftlint:disable:this empty_count
            mean = value
            variance = 0
            exceedsThreshold = false
        } else {
            let currentThreshold = mean + multiplier * sqrt(max(variance, 0))
            exceedsThreshold = value > currentThreshold

            // Update running statistics using EMA
            let delta = value - mean
            mean += alpha * delta
            variance = (1 - alpha) * variance + alpha * delta * (value - mean)
        }

        count += 1
        return exceedsThreshold
    }

    /// Check if a value exceeds threshold without updating.
    ///
    /// - Parameter value: Value to check
    /// - Returns: Whether the value exceeds the threshold
    public func exceedsThreshold(_ value: Float) -> Bool {
        value > threshold
    }

    /// Reset the adaptive threshold state.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        mean = 0
        variance = 0
        count = 0
    }
}
