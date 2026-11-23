// MARK: - InputValidation.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Input validation utilities for hardening service boundaries

#if !os(watchOS)
    import AVFoundation
    import CoreVideo
#endif
import Foundation

// MARK: - ValidationError

/// Errors thrown when input validation fails
public enum ValidationError: Error, LocalizedError, Equatable {
    case invalidVideoURL(URL)
    case videoNotReadable(URL)
    case unsupportedVideoFormat(String)
    case videoDurationTooShort(actual: TimeInterval, minimum: TimeInterval)
    case videoDurationTooLong(actual: TimeInterval, maximum: TimeInterval)
    case videoResolutionTooLow(width: Int, height: Int, minimum: Int)
    case videoFrameRateTooLow(actual: Float, minimum: Float)
    case invalidPixelBuffer
    case pixelBufferDimensionsMismatch(expected: CGSize, actual: CGSize)
    case unsupportedPixelFormat(OSType)
    case invalidFrameIndex(index: Int, count: Int)
    case invalidTimeRange(start: TimeInterval, end: TimeInterval)
    case deviceCapabilityUnsupported(String)
    case insufficientMemory(required: Int, available: Int)

    public var errorDescription: String? {
        switch self {
        case let .invalidVideoURL(url):
            "Invalid video URL: \(url.lastPathComponent)"
        case let .videoNotReadable(url):
            "Cannot read video file: \(url.lastPathComponent)"
        case let .unsupportedVideoFormat(format):
            "Unsupported video format: \(format)"
        case let .videoDurationTooShort(actual, minimum):
            String(format: "Video too short: %.1fs (minimum %.1fs)", actual, minimum)
        case let .videoDurationTooLong(actual, maximum):
            String(format: "Video too long: %.1fs (maximum %.1fs)", actual, maximum)
        case let .videoResolutionTooLow(width, height, minimum):
            "Video resolution too low: \(width)x\(height) (minimum \(minimum)p)"
        case let .videoFrameRateTooLow(actual, minimum):
            String(format: "Frame rate too low: %.0f fps (minimum %.0f fps)", actual, minimum)
        case .invalidPixelBuffer:
            "Invalid pixel buffer received"
        case let .pixelBufferDimensionsMismatch(expected, actual):
            "Pixel buffer size mismatch: expected \(Int(expected.width))x\(Int(expected.height)), got \(Int(actual.width))x\(Int(actual.height))"
        case let .unsupportedPixelFormat(format):
            "Unsupported pixel format: \(format)"
        case let .invalidFrameIndex(index, count):
            "Invalid frame index \(index) (valid range: 0..<\(count))"
        case let .invalidTimeRange(start, end):
            String(format: "Invalid time range: %.2f - %.2f", start, end)
        case let .deviceCapabilityUnsupported(capability):
            "Device doesn't support: \(capability)"
        case let .insufficientMemory(required, available):
            "Insufficient memory: need \(required / 1_000_000)MB, have \(available / 1_000_000)MB"
        }
    }
}

#if !os(watchOS)

    // MARK: - Video Validation

    /// Validation utilities for video input
    public enum VideoValidation {
        /// Supported video formats
        public static let supportedFormats: Set<String> = ["mp4", "mov", "m4v"]

        /// Minimum video duration for analysis (seconds)
        public static let minimumDuration: TimeInterval = 0.5

        /// Maximum video duration for analysis (seconds). 30 until 15 Nov 2026; three of the
        /// owner's five range clips, filmed with the Camera app, run 32–39 s. Slow-motion clips
        /// are analysed on every frame, so a 60 s clip at 240 fps is 14,400 frames.
        public static let maximumDuration: TimeInterval = 60.0

        /// Minimum resolution (pixels on shortest side)
        public static let minimumResolution: Int = 720

        /// Minimum frame rate for swing analysis (fps)
        /// Note: 24fps imported video is supported via AdaptiveDetectionConfig.lowFrameRate tier
        public static let minimumFrameRate: Float = 20.0

        /// Validates a video URL is accessible and readable
        public static func validateURL(_ url: URL) throws {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ValidationError.invalidVideoURL(url)
            }

            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw ValidationError.videoNotReadable(url)
            }

            let ext = url.pathExtension.lowercased()
            guard supportedFormats.contains(ext) else {
                throw ValidationError.unsupportedVideoFormat(ext)
            }
        }

        /// Validates video asset properties are suitable for analysis
        public static func validateAsset(_ asset: AVAsset) async throws {
            // Load necessary properties
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)

            guard let videoTrack = tracks.first else {
                throw ValidationError.unsupportedVideoFormat("no video track")
            }

            // Validate duration
            let durationSeconds = CMTimeGetSeconds(duration)

            guard durationSeconds >= minimumDuration else {
                throw ValidationError.videoDurationTooShort(
                    actual: durationSeconds,
                    minimum: minimumDuration
                )
            }

            guard durationSeconds <= maximumDuration else {
                throw ValidationError.videoDurationTooLong(
                    actual: durationSeconds,
                    maximum: maximumDuration
                )
            }

            // Validate resolution
            let naturalSize = try await videoTrack.load(.naturalSize)
            let minDimension = Int(min(naturalSize.width, naturalSize.height))

            guard minDimension >= minimumResolution else {
                throw ValidationError.videoResolutionTooLow(
                    width: Int(naturalSize.width),
                    height: Int(naturalSize.height),
                    minimum: minimumResolution
                )
            }

            // Validate frame rate
            let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)

            guard nominalFrameRate >= minimumFrameRate else {
                throw ValidationError.videoFrameRateTooLow(
                    actual: nominalFrameRate,
                    minimum: minimumFrameRate
                )
            }
        }
    }

    // MARK: - Pixel Buffer Validation

    /// Validation utilities for CVPixelBuffer input
    public enum PixelBufferValidation {
        /// Supported pixel formats for ML inference
        public static let supportedFormats: Set<OSType> = [
            kCVPixelFormatType_32BGRA,
            kCVPixelFormatType_32RGBA,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]

        /// Validates a pixel buffer is valid for processing
        @inline(__always)
        public static func validate(_ pixelBuffer: CVPixelBuffer?) throws -> CVPixelBuffer {
            guard let buffer = pixelBuffer else {
                throw ValidationError.invalidPixelBuffer
            }

            let format = CVPixelBufferGetPixelFormatType(buffer)
            guard supportedFormats.contains(format) else {
                throw ValidationError.unsupportedPixelFormat(format)
            }

            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)

            guard width > 0, height > 0 else {
                throw ValidationError.invalidPixelBuffer
            }

            return buffer
        }

        /// Validates pixel buffer dimensions match expected size
        @inline(__always)
        public static func validateDimensions(
            _ pixelBuffer: CVPixelBuffer,
            expected: CGSize
        ) throws {
            let actual = CGSize(
                width: CGFloat(CVPixelBufferGetWidth(pixelBuffer)),
                height: CGFloat(CVPixelBufferGetHeight(pixelBuffer))
            )

            guard actual.width == expected.width, actual.height == expected.height else {
                throw ValidationError.pixelBufferDimensionsMismatch(
                    expected: expected,
                    actual: actual
                )
            }
        }

        /// Safely locks a pixel buffer for reading, returning nil on failure
        @inline(__always)
        public static func lockForReading(_ buffer: CVPixelBuffer) -> Bool {
            let result = CVPixelBufferLockBaseAddress(buffer, .readOnly)
            return result == kCVReturnSuccess
        }

        /// Unlocks a pixel buffer after reading
        @inline(__always)
        public static func unlockForReading(_ buffer: CVPixelBuffer) {
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
    }

    // MARK: - Frame Index Validation

    /// Validation utilities for frame indexing
    public enum FrameValidation {
        /// Validates a frame index is within bounds
        @inline(__always)
        public static func validateIndex(_ index: Int, count: Int) throws {
            guard index >= 0, index < count else {
                throw ValidationError.invalidFrameIndex(index: index, count: count)
            }
        }

        /// Validates a time range is valid
        @inline(__always)
        public static func validateTimeRange(start: TimeInterval, end: TimeInterval) throws {
            guard start >= 0, end > start else {
                throw ValidationError.invalidTimeRange(start: start, end: end)
            }
        }

        /// Clamps a frame index to valid bounds
        @inline(__always)
        public static func clampIndex(_ index: Int, count: Int) -> Int {
            max(0, min(index, count - 1))
        }
    }

    // MARK: - Device Capability Validation

    /// Validation utilities for device capabilities
    public enum DeviceValidation {
        #if os(iOS)
            /// Checks if device supports required frame rate
            public static func supportsFrameRate(_ frameRate: Double) -> Bool {
                guard let device = AVCaptureDevice.default(
                    .builtInWideAngleCamera,
                    for: .video,
                    position: .back
                ) else {
                    return false
                }

                for format in device.formats {
                    let ranges = format.videoSupportedFrameRateRanges
                    for range in ranges {
                        if range.maxFrameRate >= frameRate {
                            return true
                        }
                    }
                }

                return false
            }

            /// Validates device supports required capabilities for capture
            public static func validateCaptureCapabilities(
                frameRate: Double,
                resolution: CGSize
            ) throws {
                guard let device = AVCaptureDevice.default(
                    .builtInWideAngleCamera,
                    for: .video,
                    position: .back
                ) else {
                    throw ValidationError.deviceCapabilityUnsupported("back camera")
                }

                // Check frame rate support
                var supportsFrameRate = false
                for format in device.formats {
                    let ranges = format.videoSupportedFrameRateRanges
                    for range in ranges {
                        if range.maxFrameRate >= frameRate {
                            supportsFrameRate = true
                            break
                        }
                    }
                    if supportsFrameRate { break }
                }

                guard supportsFrameRate else {
                    throw ValidationError.deviceCapabilityUnsupported(
                        "\(Int(frameRate)) fps capture"
                    )
                }
            }
        #endif

        /// Estimates available memory for processing
        public static func estimateAvailableMemory() -> Int {
            var taskInfo = task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<task_basic_info>.size) / 4
            let result = withUnsafeMutablePointer(to: &taskInfo) {
                $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                    task_info(mach_task_self_, task_flavor_t(TASK_BASIC_INFO), $0, &count)
                }
            }

            if result == KERN_SUCCESS {
                let used = Int(taskInfo.resident_size)
                // Assume ~2GB available on modern devices, return remaining
                let total = 2_000_000_000
                return max(0, total - used)
            }

            // Fallback: assume 500MB available
            return 500_000_000
        }
    }

#endif // !os(watchOS)

// MARK: - SafeConversion

/// Safe numeric conversion utilities
public enum SafeConversion {
    /// Safely converts Float to non-NaN, non-Inf value
    @inline(__always)
    public static func sanitize(_ value: Float, default defaultValue: Float = 0) -> Float {
        value.isFinite ? value : defaultValue
    }

    /// Safely converts Double to non-NaN, non-Inf value
    @inline(__always)
    public static func sanitize(_ value: Double, default defaultValue: Double = 0) -> Double {
        value.isFinite ? value : defaultValue
    }

    /// Safely converts optional Float, returning nil for NaN/Inf
    @inline(__always)
    public static func sanitize(_ value: Float?) -> Float? {
        guard let v = value, v.isFinite else { return nil }
        return v
    }

    /// Clamps a value to a range
    @inline(__always)
    public static func clamp<T: Comparable>(_ value: T, min minVal: T, max maxVal: T) -> T {
        max(minVal, min(maxVal, value))
    }
}
