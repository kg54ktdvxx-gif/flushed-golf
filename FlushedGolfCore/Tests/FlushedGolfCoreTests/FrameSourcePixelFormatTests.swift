// MARK: - FrameSourcePixelFormatTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// `AssetReaderFrameSource` hands frames over either converted to BGRA or as the decoder produces
// them (two-plane video-range YCbCr, `PixelFormat.native`). The analysis reads the native ones
// since 16 Nov 2026, so: the same frames at the same times come out either way, and the motion
// stage's grey picture is the same from both, video-range luma stretched to the full range.

import AVFoundation
import CoreMedia
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Frame source pixel format")
struct FrameSourcePixelFormatTests {
    static let width = 320, height = 240

    /// A flat grey BGRA picture
    static func flat(_ level: UInt8) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made
        )
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0 ..< height {
            for x in 0 ..< width {
                let at = base + y * rowBytes + x * 4
                at[0] = level; at[1] = level; at[2] = level; at[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    /// A short H.264 clip, one flat grey frame per level, 30 frames a second
    static func clip(_ levels: [UInt8]) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pixel-format-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for (place, level) in levels.enumerated() {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard adaptor.append(flat(level), withPresentationTime: CMTime(value: CMTimeValue(place), timescale: 30)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }

    @Test("The same frames either way, and the same grey picture for the motion stage")
    func nativeMatchesBGRA() async throws {
        let levels: [UInt8] = [20, 70, 128, 190, 235]
        let url = try await Self.clip(levels)
        defer { try? FileManager.default.removeItem(at: url) }
        let crop = (x: 40, y: 30, width: 200, height: 160)

        var grey: [AssetReaderFrameSource.PixelFormat: [(time: Double, level: Double)]] = [:]
        let wanted: [(AssetReaderFrameSource.PixelFormat, OSType)] = [
            (.bgra, kCVPixelFormatType_32BGRA), (.native, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        ]
        for (format, type) in wanted {
            for try await frame in try await AssetReaderFrameSource(url: url, pixelFormat: format).frames() {
                #expect(CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == type)
                // What the pipeline accepts
                #expect(throws: Never.self) { try PixelBufferValidation.validate(frame.pixelBuffer) }
                let picture = try #require(MotionHeadStage.gray(frame.pixelBuffer, crop: crop))
                #expect(picture.count == crop.width * crop.height)
                let mean = picture.reduce(0.0) { $0 + Double($1) } / Double(picture.count)
                grey[format, default: []].append((frame.timestamp.seconds, mean))
            }
        }
        let converted = try #require(grey[.bgra]), native = try #require(grey[.native])
        #expect(converted.count == levels.count && native.count == levels.count)
        for (place, level) in levels.enumerated() where place < converted.count && place < native.count {
            #expect(abs(converted[place].time - native[place].time) < 1e-9)
            // The level that went in comes back out of both (the codec is lossy, so not exactly),
            // and the two agree: without the stretch the native one would read 33 for 20 and 218 for 235
            #expect(abs(converted[place].level - Double(level)) <= 3, "BGRA \(converted[place].level) for \(level)")
            #expect(abs(native[place].level - Double(level)) <= 3, "native \(native[place].level) for \(level)")
            #expect(abs(native[place].level - converted[place].level) <= 2)
        }
    }

    @Test("A stretch of the clip comes out the same way")
    func timeRange() async throws {
        let url = try await Self.clip([40, 80, 120, 160, 200, 240])
        defer { try? FileManager.default.removeItem(at: url) }
        let range = CMTimeRange(start: CMTime(value: 2, timescale: 30), duration: CMTime(value: 3, timescale: 30))
        var count = 0
        for try await frame in try await AssetReaderFrameSource(url: url, pixelFormat: .native).frames(in: range) {
            #expect(CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
            count += 1
        }
        #expect(count == 3)
    }
}
