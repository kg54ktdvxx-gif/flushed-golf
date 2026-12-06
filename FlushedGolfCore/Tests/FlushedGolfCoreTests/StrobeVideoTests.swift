// MARK: - StrobeVideoTests.swift

// FlushedGolf - A sample of the trail as a video (the owner's example of 2 Dec 2026): the swing in
// slow motion, each club head added as the club passes it and kept to the end
//
// Outside git, like the compositor's test: FG_STROBE_IN (stored analyses beside their videos),
// FG_STROBE_LIST (names), FG_STROBE_VIDEO_OUT (a folder). Without them the test is skipped.

import AVFoundation
import CoreGraphics
import CoreImage
@testable import FlushedGolfCore
import Foundation
import Testing

struct StrobeVideoTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test("A sample video from real swings", .enabled(if: environment["FG_STROBE_IN"] != nil && environment["FG_STROBE_VIDEO_OUT"] != nil))
    func sampleVideos() async throws {
        let input = URL(fileURLWithPath: Self.environment["FG_STROBE_IN"]!)
        let output = URL(fileURLWithPath: Self.environment["FG_STROBE_VIDEO_OUT"]!)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let names = try String(contentsOfFile: Self.environment["FG_STROBE_LIST"]!, encoding: .utf8)
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        for name in names {
            let video = input.appendingPathComponent(name + ".mov")
            let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: Data(contentsOf: input.appendingPathComponent(name + ".json")))
            let swing = try #require(result.clubSwing)
            let asset = AVURLAsset(url: video)
            let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
            let rate = Double(try await track.load(.nominalFrameRate))
            let transform = try await track.load(.preferredTransform)
            let natural = try await track.load(.naturalSize)
            let upright = natural.applying(transform)
            let size = CGSize(width: abs(upright.width), height: abs(upright.height))

            // As in the example: every head at full strength, close together
            var configuration = StrobePlan.Configuration()
            configuration.spacing = Double(Self.environment["FG_STROBE_SPACING"] ?? "") ?? 0.12
            configuration.downswingSpacing = Double(Self.environment["FG_STROBE_DOWN_SPACING"] ?? "") ?? configuration.downswingSpacing
            let plan = try StrobePlan.make(swing: swing, marks: StrobeCompositor.marks(from: result, aspect: size.width / size.height), frameRate: rate, aspect: size.width / size.height, configuration: configuration).get()
            var style = StrobeCompositor.Style()
            style.oldestOpacity = 1
            style.backswingOpacity = 1
            if let debug = Self.environment["FG_STROBE_DEBUG"] {
                let folder = URL(fileURLWithPath: debug).appendingPathComponent(name)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                style.debugDirectory = folder
            }
            let sprites = try await StrobeCompositor.sprites(video: video, plan: plan, style: style).sprites

            // From just before the takeaway to the finish
            let from = max(0, swing.takeaway.time - 0.3), to = swing.impact.time + 0.8
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
            let frames = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
            reader.add(frames)
            #expect(reader.startReading())

            let file = output.appendingPathComponent(name + "_strobe.mp4")
            try? FileManager.default.removeItem(at: file)
            let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
            let writing = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            ])
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: writing, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            ])
            writer.add(writing)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            let context = CIContext()
            // The picture stood up: the camera's transform, moved back to the origin
            let stand = transform.concatenating(CGAffineTransform(
                translationX: -min(0, CGRect(origin: .zero, size: natural).applying(transform).minX),
                y: -min(0, CGRect(origin: .zero, size: natural).applying(transform).minY)
            ))
            var written = 0
            while let sample = frames.copyNextSampleBuffer(), let pixels = CMSampleBufferGetImageBuffer(sample) {
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                // Core Image's y runs up; the transform is for y down, so flip around it
                let flip = CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -natural.height)
                let image = CIImage(cvPixelBuffer: pixels)
                    .transformed(by: flip.concatenating(stand).concatenating(CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -size.height)))
                guard let frame = context.createCGImage(image, from: CGRect(origin: .zero, size: size)),
                      let drawn = StrobeCompositor.draw(sprites, over: frame, until: time) else { continue }
                while !writing.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, try #require(adaptor.pixelBufferPool), &buffer)
                let out = try #require(buffer)
                CVPixelBufferLockBaseAddress(out, [])
                let target = CGContext(
                    data: CVPixelBufferGetBaseAddress(out), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                    bytesPerRow: CVPixelBufferGetBytesPerRow(out), space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                )
                target?.draw(drawn, in: CGRect(origin: .zero, size: size))
                CVPixelBufferUnlockBaseAddress(out, [])
                // 30 frames a second: 240 fps plays eight times slower
                adaptor.append(out, withPresentationTime: CMTime(value: CMTimeValue(written), timescale: 30))
                written += 1
            }
            writing.markAsFinished()
            await writer.finishWriting()
            #expect(writer.status == .completed)
            print("\(name): \(written) frames, \(sprites.count) heads (\(sprites.filter(\.isStandIn).count) stand-ins) -> \(file.lastPathComponent)")
        }
    }
}
