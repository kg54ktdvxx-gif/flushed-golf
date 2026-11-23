// MARK: - PreRollAudioBuffer.swift

// FlushedGolf - The last few seconds of microphone sound, kept so a recording that starts when the
// swing is detected also has the sound from before it.
//
// Practice recordings start at the takeaway with the frames from before it (`PreRollFrameBuffer`)
// but, until 18 Nov 2026, with no sound at all: the camera had a microphone input and no audio
// output, and the recorder was always given an empty audio pre-roll, so it wrote no sound track
// (Docs/APP_STATUS_AUDIT_2026-11-18.md, finding 1). Without sound, `StrikeSound` cannot time
// impact for filmed swings.
//
// Each buffer is copied into memory the app owns. The camera hands out sample buffers from a small
// pool, and holding its own buffers for seconds can stall capture (Apple documents this for video
// frames); a deep copy of linear PCM sound is a few kilobytes.

import CoreMedia
import Foundation

// MARK: - PreRollAudioBuffer

@available(iOS 18, macOS 15, watchOS 11, *)
public final class PreRollAudioBuffer: @unchecked Sendable {
    private var buffers: [CMSampleBuffer] = []
    private let lock = NSLock()

    /// How much sound to keep, in seconds. The video pre-roll is 150 frames: 0.6 s at 240 fps,
    /// 2.5 s at 60 fps; 3 s covers every frame rate.
    public let duration: TimeInterval

    public init(duration: TimeInterval = 3) {
        self.duration = max(0.1, duration)
    }

    /// Copies `sampleBuffer` and keeps it, dropping sound older than `duration` before the newest.
    /// Called synchronously from the audio capture callback. A buffer that can't be copied is skipped.
    public func append(_ sampleBuffer: CMSampleBuffer) {
        guard let copy = Self.deepCopy(sampleBuffer) else { return }
        lock.lock()
        defer { lock.unlock() }
        buffers.append(copy)
        let newestEnd = Self.end(of: copy)
        while let first = buffers.first, buffers.count > 1,
              newestEnd.seconds - Self.end(of: first).seconds > duration {
            buffers.removeFirst()
        }
    }

    /// The kept sound that ends after `start`, oldest first, and empties the buffer. Pass the first
    /// pre-roll video frame's time so the sound covers the same stretch as the pictures.
    public func flush(endingAfter start: CMTime = .negativeInfinity) -> [CMSampleBuffer] {
        lock.lock()
        defer { lock.unlock() }
        let result = buffers.filter { CMTimeCompare(Self.end(of: $0), start) > 0 }
        buffers.removeAll(keepingCapacity: true)
        return result
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        buffers.removeAll(keepingCapacity: true)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return buffers.count
    }

    // MARK: - Helpers

    /// Where a buffer's sound ends: its start plus its length
    static func end(of buffer: CMSampleBuffer) -> CMTime {
        let start = CMSampleBufferGetPresentationTimeStamp(buffer)
        let length = CMSampleBufferGetDuration(buffer)
        return length.isValid ? CMTimeAdd(start, length) : start
    }

    /// A copy of a linear PCM sound buffer whose samples live in new memory. Returns nil for a
    /// buffer with no data or a compressed format.
    public static func deepCopy(_ buffer: CMSampleBuffer) -> CMSampleBuffer? {
        guard let format = CMSampleBufferGetFormatDescription(buffer),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let source = CMSampleBufferGetDataBuffer(buffer) else { return nil }
        let length = CMBlockBufferGetDataLength(source)
        let frames = CMSampleBufferGetNumSamples(buffer)
        guard length > 0, frames > 0 else { return nil }

        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: length,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
            dataLength: length, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ) == kCMBlockBufferNoErr, let block else { return nil }

        var destination: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(
            block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &destination
        ) == kCMBlockBufferNoErr, let destination,
            CMBlockBufferCopyDataBytes(source, atOffset: 0, dataLength: length, destination: destination) == kCMBlockBufferNoErr
        else { return nil }

        var copy: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: frames, presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(buffer),
            packetDescriptions: nil, sampleBufferOut: &copy
        ) == noErr else { return nil }
        return copy
    }
}
