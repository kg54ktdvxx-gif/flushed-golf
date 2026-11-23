// MARK: - InputValidationTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Tests for input validation utilities

import AVFoundation
import CoreVideo
@testable import FlushedGolf
import Photos
import Testing

// MARK: - VideoValidationTests

@Suite("Video Validation Tests")
struct VideoValidationTests {
    @Test("Supported formats includes common video types")
    func testSupportedFormats() {
        #expect(VideoValidation.supportedFormats.contains("mp4"))
        #expect(VideoValidation.supportedFormats.contains("mov"))
        #expect(VideoValidation.supportedFormats.contains("m4v"))
        #expect(!VideoValidation.supportedFormats.contains("avi"))
        #expect(!VideoValidation.supportedFormats.contains("wmv"))
    }

    @Test("Minimum duration is reasonable for golf swing")
    func testMinimumDuration() {
        // Golf swing should be at least 0.5 seconds
        #expect(VideoValidation.minimumDuration >= 0.5)
        #expect(VideoValidation.minimumDuration <= 2.0)
    }

    @Test("Maximum duration prevents excessive processing")
    func testMaximumDuration() {
        // Long enough for a Camera-app clip with the walk-up (the owner's run to 39 s), short
        // enough to bound every-frame analysis of a 240 fps clip
        #expect(VideoValidation.maximumDuration == 60.0)
    }

    @Test("Minimum resolution ensures quality analysis")
    func testMinimumResolution() {
        // At least 720p
        #expect(VideoValidation.minimumResolution >= 720)
    }

    @Test("Minimum frame rate allows standard video imports")
    func testMinimumFrameRate() {
        // At least 20fps to accept 24fps imported video (handled by lowFrameRate tier)
        #expect(VideoValidation.minimumFrameRate >= 20.0)
        #expect(VideoValidation.minimumFrameRate < 24.0)
    }

    @Test("Invalid URL throws correct error")
    func invalidURLValidation() {
        let fakeURL = URL(fileURLWithPath: "/nonexistent/video.mp4")

        #expect(throws: ValidationError.self) {
            try VideoValidation.validateURL(fakeURL)
        }
    }

    @Test("Unsupported format throws correct error")
    func unsupportedFormatValidation() {
        // Create a temp file with unsupported extension
        let tempDir = FileManager.default.temporaryDirectory
        let unsupportedURL = tempDir.appendingPathComponent("test.avi")
        FileManager.default.createFile(atPath: unsupportedURL.path, contents: Data(), attributes: nil)
        defer { try? FileManager.default.removeItem(at: unsupportedURL) }

        #expect(throws: ValidationError.self) {
            try VideoValidation.validateURL(unsupportedURL)
        }
    }
}

// MARK: - PixelBufferValidationTests

@Suite("Pixel Buffer Validation Tests")
struct PixelBufferValidationTests {
    @Test("Supported formats includes common ML formats")
    func testSupportedFormats() {
        #expect(PixelBufferValidation.supportedFormats.contains(kCVPixelFormatType_32BGRA))
        #expect(PixelBufferValidation.supportedFormats.contains(kCVPixelFormatType_32RGBA))
    }

    @Test("Nil pixel buffer throws error")
    func nilPixelBufferValidation() {
        #expect(throws: ValidationError.invalidPixelBuffer) {
            _ = try PixelBufferValidation.validate(nil)
        }
    }

    @Test("Valid pixel buffer passes validation")
    func validPixelBufferValidation() throws {
        // Create a test pixel buffer
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            640, 480,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )

        guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
            Issue.record("Failed to create test pixel buffer")
            return
        }

        // Should not throw
        let validated = try PixelBufferValidation.validate(buffer)
        #expect(CVPixelBufferGetWidth(validated) == 640)
        #expect(CVPixelBufferGetHeight(validated) == 480)
    }

    @Test("Dimension mismatch throws error")
    func dimensionMismatchValidation() throws {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            640, 480,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            Issue.record("Failed to create test pixel buffer")
            return
        }

        // Expect 1920x1080 but got 640x480
        #expect(throws: ValidationError.self) {
            try PixelBufferValidation.validateDimensions(
                buffer,
                expected: CGSize(width: 1920, height: 1080)
            )
        }
    }

    @Test("Lock and unlock operations work correctly")
    func lockUnlockOperations() {
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            100, 100,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            Issue.record("Failed to create test pixel buffer")
            return
        }

        let locked = PixelBufferValidation.lockForReading(buffer)
        #expect(locked == true)

        // Unlock should not crash
        PixelBufferValidation.unlockForReading(buffer)
    }
}

// MARK: - FrameValidationTests

@Suite("Frame Validation Tests")
struct FrameValidationTests {
    @Test("Valid frame index passes validation")
    func validFrameIndex() throws {
        // Should not throw
        try FrameValidation.validateIndex(0, count: 10)
        try FrameValidation.validateIndex(5, count: 10)
        try FrameValidation.validateIndex(9, count: 10)
    }

    @Test("Negative frame index throws error")
    func negativeFrameIndex() {
        #expect(throws: ValidationError.self) {
            try FrameValidation.validateIndex(-1, count: 10)
        }
    }

    @Test("Out of bounds frame index throws error")
    func outOfBoundsFrameIndex() {
        #expect(throws: ValidationError.self) {
            try FrameValidation.validateIndex(10, count: 10)
        }

        #expect(throws: ValidationError.self) {
            try FrameValidation.validateIndex(100, count: 10)
        }
    }

    @Test("Valid time range passes validation")
    func validTimeRange() throws {
        try FrameValidation.validateTimeRange(start: 0.0, end: 5.0)
        try FrameValidation.validateTimeRange(start: 1.5, end: 3.0)
    }

    @Test("Invalid time range throws error")
    func testInvalidTimeRange() {
        // End before start
        #expect(throws: ValidationError.self) {
            try FrameValidation.validateTimeRange(start: 5.0, end: 2.0)
        }

        // Negative start
        #expect(throws: ValidationError.self) {
            try FrameValidation.validateTimeRange(start: -1.0, end: 5.0)
        }

        // Equal start and end
        #expect(throws: ValidationError.self) {
            try FrameValidation.validateTimeRange(start: 3.0, end: 3.0)
        }
    }

    @Test("Frame index clamping works correctly")
    func frameIndexClamping() {
        #expect(FrameValidation.clampIndex(-5, count: 10) == 0)
        #expect(FrameValidation.clampIndex(0, count: 10) == 0)
        #expect(FrameValidation.clampIndex(5, count: 10) == 5)
        #expect(FrameValidation.clampIndex(9, count: 10) == 9)
        #expect(FrameValidation.clampIndex(15, count: 10) == 9)
        #expect(FrameValidation.clampIndex(100, count: 10) == 9)
    }
}

// MARK: - SafeConversionTests

@Suite("Safe Conversion Tests")
struct SafeConversionTests {
    @Test("Sanitize handles normal Float values")
    func sanitizeNormalFloat() {
        #expect(SafeConversion.sanitize(Float(1.5)) == 1.5)
        #expect(SafeConversion.sanitize(Float(-2.5)) == -2.5)
        #expect(SafeConversion.sanitize(Float(0.0)) == 0.0)
    }

    @Test("Sanitize handles NaN Float values")
    func sanitizeNaNFloat() {
        #expect(SafeConversion.sanitize(Float.nan) == 0.0)
        #expect(SafeConversion.sanitize(Float.nan, default: -1.0) == -1.0)
    }

    @Test("Sanitize handles Infinity Float values")
    func sanitizeInfinityFloat() {
        #expect(SafeConversion.sanitize(Float.infinity) == 0.0)
        #expect(SafeConversion.sanitize(-Float.infinity) == 0.0)
        #expect(SafeConversion.sanitize(Float.infinity, default: 99.0) == 99.0)
    }

    @Test("Sanitize handles optional Float values")
    func sanitizeOptionalFloat() {
        #expect(SafeConversion.sanitize(Float?(nil)) == nil)
        #expect(SafeConversion.sanitize(Float?(1.5)) == 1.5)
        #expect(SafeConversion.sanitize(Float?(Float.nan)) == nil)
        #expect(SafeConversion.sanitize(Float?(Float.infinity)) == nil)
    }

    @Test("Clamp keeps values within range")
    func clampValues() {
        #expect(SafeConversion.clamp(5, min: 0, max: 10) == 5)
        #expect(SafeConversion.clamp(-5, min: 0, max: 10) == 0)
        #expect(SafeConversion.clamp(15, min: 0, max: 10) == 10)
        #expect(SafeConversion.clamp(0, min: 0, max: 10) == 0)
        #expect(SafeConversion.clamp(10, min: 0, max: 10) == 10)
    }

    @Test("Clamp works with Double values")
    func clampDoubleValues() {
        let r1: Double = SafeConversion.clamp(0.5, min: 0.0, max: 1.0)
        #expect(r1 == 0.5)
        let r2: Double = SafeConversion.clamp(-0.5, min: 0.0, max: 1.0)
        #expect(r2 == 0.0)
        let r3: Double = SafeConversion.clamp(1.5, min: 0.0, max: 1.0)
        #expect(r3 == 1.0)
    }
}

// MARK: - ValidationErrorDescriptionTests

@Suite("Validation Error Description Tests")
struct ValidationErrorDescriptionTests {
    @Test("All error cases have descriptions")
    func errorDescriptions() throws {
        let errors: [ValidationError] = [
            .invalidVideoURL(URL(fileURLWithPath: "/test.mp4")),
            .videoNotReadable(URL(fileURLWithPath: "/test.mp4")),
            .unsupportedVideoFormat("avi"),
            .videoDurationTooShort(actual: 0.3, minimum: 0.5),
            .videoDurationTooLong(actual: 60.0, maximum: 30.0),
            .videoResolutionTooLow(width: 480, height: 360, minimum: 720),
            .videoFrameRateTooLow(actual: 24.0, minimum: 30.0),
            .invalidPixelBuffer,
            .pixelBufferDimensionsMismatch(
                expected: CGSize(width: 1920, height: 1080),
                actual: CGSize(width: 640, height: 480)
            ),
            .unsupportedPixelFormat(OSType(0)),
            .invalidFrameIndex(index: 100, count: 50),
            .invalidTimeRange(start: 5.0, end: 2.0),
            .deviceCapabilityUnsupported("240fps"),
            .insufficientMemory(required: 1_000_000_000, available: 500_000_000)
        ]

        for error in errors {
            let description = error.errorDescription
            #expect(description != nil, "Error \(error) should have a description")
            #expect(try !#require(description?.isEmpty), "Error \(error) description should not be empty")
        }
    }
}

// MARK: - DeviceValidationTests

@Suite("Device Validation Tests")
struct DeviceValidationTests {
    @Test("Frame rate support check returns boolean")
    func frameRateSupportCheck() {
        // This test is environment-dependent but should not crash
        let supports30fps = DeviceValidation.supportsFrameRate(30.0)
        let supports240fps = DeviceValidation.supportsFrameRate(240.0)
        let supports1000fps = DeviceValidation.supportsFrameRate(1000.0)

        // On a real device, 30fps should be supported; 1000fps should not
        // But in simulator, camera may not be available at all
        #expect(supports30fps == true || supports30fps == false) // Just ensure no crash
        #expect(supports1000fps == false)
    }

    @Test("Memory estimation returns positive value")
    func memoryEstimation() {
        let available = DeviceValidation.estimateAvailableMemory()
        #expect(available > 0, "Available memory should be positive")
        #expect(available < 10_000_000_000, "Available memory should be reasonable")
    }
}

// MARK: - Import source

@Suite("Import source")
struct ImportSourceTests {
    @Test("Only slow-motion videos are imported from their original file")
    func slowMotionUsesOriginal() {
        // The picker hands over a slow-motion video as a 30 fps render; its original keeps 240 fps
        #expect(SwingImporter.usesOriginal(mediaType: .video, subtypes: [.videoHighFrameRate]))
        // Any other video: the picker's file, so a trim made in Photos is respected
        #expect(!SwingImporter.usesOriginal(mediaType: .video, subtypes: []))
        #expect(!SwingImporter.usesOriginal(mediaType: .video, subtypes: [.videoCinematic]))
        #expect(!SwingImporter.usesOriginal(mediaType: .image, subtypes: [.videoHighFrameRate]))
    }

    @Test("A video below 100 fps gets a note; slow motion doesn't (18 Nov 2026)")
    func slowMotionNote() throws {
        #expect(SwingImporter.slowMotionNote(frameRate: 240, libraryBlocked: false) == nil)
        #expect(SwingImporter.slowMotionNote(frameRate: 120, libraryBlocked: false) == nil)
        let ordinary = try #require(SwingImporter.slowMotionNote(frameRate: 30, libraryBlocked: false))
        #expect(ordinary.contains("30 fps") && ordinary.contains("Slo-mo"), "\(ordinary)")
        // Photos refused the original: the slow-motion clip arrived as its 30 fps render
        let blocked = try #require(SwingImporter.slowMotionNote(frameRate: 30, libraryBlocked: true))
        #expect(blocked.contains("Photos access"), "\(blocked)")
    }
}
