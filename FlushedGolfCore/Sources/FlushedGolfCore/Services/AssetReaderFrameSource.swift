// MARK: - AssetReaderFrameSource.swift

// FlushedGolfCore
// Architecture: V2 - Deterministic library frame extraction

import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Synchronization

// MARK: - AssetReaderFrameSource

/// A frame source that reads from a video file using AVAssetReader.
///
/// This implementation ensures frame-accurate extraction suitable for offline analysis.
public final class AssetReaderFrameSource: FrameSource, @unchecked Sendable {
    /// What the frames are handed over as
    public enum PixelFormat: Sendable {
        /// 32-bit BGRA: every frame converted from the decoder's own format
        case bgra
        /// Two-plane 4:2:0 video-range YCbCr, as the decoder produces it: no conversion.
        ///
        /// The analysis reads a clip twice and uses one frame in eight outside the swing; in BGRA
        /// every frame is converted all the same. Reading a 32 s clip at 240 frames a second took
        /// 9.6 s in BGRA and 2.4 s like this (16 Nov 2026, a Mac). Vision, Core Image and the
        /// pipeline's own services take either.
        case native

        var type: OSType {
            switch self {
            case .bgra: kCVPixelFormatType_32BGRA
            case .native: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            }
        }
    }

    private let url: URL
    private let pixelFormat: PixelFormat

    public init(url: URL, pixelFormat: PixelFormat = .bgra) {
        self.url = url
        self.pixelFormat = pixelFormat
    }

    public func frames() async throws -> any AsyncSequence<VideoFrame, any Error> {
        try await frames(in: nil)
    }

    public func frames(in range: CMTimeRange) async throws -> any AsyncSequence<VideoFrame, any Error> {
        try await frames(in: Optional(range))
    }

    private func frames(in range: CMTimeRange?) async throws -> any AsyncSequence<VideoFrame, any Error> {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)

        guard let videoTrack = tracks.first else {
            return AsyncThrowingStream<VideoFrame, any Error> { $0.finish() }
        }

        let reader = try AVAssetReader(asset: asset)
        if let range {
            reader.timeRange = range
        }

        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat.type
        ]

        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
        // false is safe here: the pipeline consumes each frame within the same loop
        // iteration and drops the buffer immediately (pixelBuffer: nil). The only code
        // path that retains buffers (ball flight) already calls copyPixelBuffer() explicitly.
        trackOutput.alwaysCopiesSampleData = false
        reader.add(trackOutput)

        guard reader.startReading() else {
            let status = reader.status.rawValue
            let readerError = reader.error
            FGLog.video
                .error(
                    "AssetReaderFrameSource: startReading failed (status=\(status), error=\(readerError?.localizedDescription ?? "nil"))"
                )
            throw readerError ?? NSError(
                domain: "AssetReaderFrameSource",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "AVAssetReader failed to start reading (status=\(status))"]
            )
        }

        let state = ReaderState(reader: reader, output: trackOutput)

        // Pull-based stream: each frame is decoded on demand when the consumer
        // requests it. This gives natural backpressure — the decoder waits for
        // the pipeline to finish processing before decoding the next frame.
        //
        // BUG FIX: The previous push-based approach used bufferingOldest(1)
        // which silently DROPPED frames when the consumer was slower than the
        // decoder. On iOS/ANE this was masked (inference < decode time), but on
        // macOS or under thermal throttling, most frames were lost.
        return AsyncThrowingStream<VideoFrame, any Error> {
            try await state.nextFrame()
        }
    }
}

// MARK: - ReaderState

/// Internal helper to manage reader state.
private final class ReaderState: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private var frameIndex: Int = 0
    private let lock = NSLock()

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput) {
        self.reader = reader
        self.output = output
    }

    /// Cancel reading (called when consumer task is cancelled).
    func cancelReading() {
        lock.lock()
        defer { lock.unlock() }
        if reader.status == .reading {
            reader.cancelReading()
        }
    }

    func nextFrame() async throws -> VideoFrame? {
        // Check cancellation
        try Task.checkCancellation()

        let result: (CMSampleBuffer, Int)? = {
            lock.lock()
            defer { lock.unlock() }

            guard reader.status == .reading,
                  let buffer = output.copyNextSampleBuffer() else {
                return nil
            }

            let idx = frameIndex
            frameIndex += 1
            return (buffer, idx)
        }()

        if let (sampleBuffer, index) = result {
            if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                return VideoFrame(
                    id: index,
                    timestamp: pts,
                    pixelBuffer: pixelBuffer
                )
            }
        }

        // Ensure we explicitly cancel reading if valid samples end or status changed
        // This cleaning up helps release file handles faster
        if reader.status == .reading {
            reader.cancelReading()
        }

        return nil
    }
}

// MARK: - Sound

extension AssetReaderFrameSource: SoundProviding {
    /// The first sound track over a stretch of the clip, as one channel (the first) of samples.
    /// The samples' clip time is the first buffer's own, not the stretch asked for: a reader
    /// starts on a packet's edge.
    public func sound(in range: CMTimeRange) async throws -> SoundSamples? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return nil }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "AssetReaderFrameSource", code: -2, userInfo: [NSLocalizedDescriptionKey: "The sound could not be read"])
        }
        var samples: [Float] = []
        var sampleRate = 0.0
        var start: TimeInterval?
        while let buffer = output.copyNextSampleBuffer() {
            guard let format = CMSampleBufferGetFormatDescription(buffer),
                  let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  let block = CMSampleBufferGetDataBuffer(buffer)
            else { continue }
            let channels = max(1, Int(description.mChannelsPerFrame))
            sampleRate = description.mSampleRate
            if start == nil { start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds }
            let length = CMBlockBufferGetDataLength(block)
            var bytes = [UInt8](repeating: 0, count: length)
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &bytes) == kCMBlockBufferNoErr else { continue }
            bytes.withUnsafeBytes { raw in
                let floats = raw.bindMemory(to: Float.self)
                samples.reserveCapacity(samples.count + floats.count / channels)
                var index = 0
                while index < floats.count {
                    samples.append(floats[index])
                    index += channels
                }
            }
        }
        if reader.status == .failed, let error = reader.error { throw error }
        guard let start, sampleRate > 0, !samples.isEmpty else { return nil }
        return SoundSamples(samples: samples, sampleRate: sampleRate, start: start)
    }
}
