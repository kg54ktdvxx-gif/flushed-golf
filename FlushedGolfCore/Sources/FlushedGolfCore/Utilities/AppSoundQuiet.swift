// MARK: - AppSoundQuiet.swift

// FlushedGolf - Keeps the app's own voice out of a swing's sound track (users' feedback, 28 Nov
// 2026: "we like the voice-over at the range, not on the recorded video; keep the ball strike").
//
// The filming screen plays its spoken prompts and the "saved" beep through the speaker while the
// microphone records. Nothing removes the speaker's sound from the microphone (the audio is set up
// for video recording, which does no echo cancellation), so whatever the app says while a swing's
// sound is being kept goes into the clip. The app knows when it makes a sound. This holds those
// times, on the camera's clock, and the recorder writes silence over them, sample by sample, with
// the timing kept so picture and sound stay in step. A stretch can be protected (around the strike
// the swing watcher saw): there the sound is kept even while the app speaks, because the strike is
// what the golfer wants to hear.
//
// Plan: Docs/USER_FEEDBACK_PLAN_2026-11-28.md, item 3.

import CoreMedia
import Foundation

// MARK: - AppSoundQuiet

public struct AppSoundQuiet: Sendable, Equatable {
    /// A stretch of time on the camera's clock, in seconds
    public struct Window: Sendable, Equatable {
        public var start: Double
        public var end: Double

        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// When the app's own sound may be in the microphone
    public private(set) var quiet: [Window] = []
    /// Where the sound is kept whatever the app was saying (the strike)
    public private(set) var kept: [Window] = []

    /// Windows older than this behind the newest are forgotten: no swing's lead-in reaches back so far
    public static let memory: TimeInterval = 60

    public init() {}

    public mutating func keepQuiet(from start: Double, to end: Double) {
        guard end > start else { return }
        quiet.append(Window(start: start, end: end))
        forget(before: end - Self.memory)
    }

    /// A sound kept quiet from `start` while it lasted (an open window) ended at `end`. Without
    /// such a window, one is added.
    public mutating func endQuiet(startedAt start: Double, at end: Double) {
        if let index = quiet.lastIndex(where: { abs($0.start - start) < 1e-6 }) {
            quiet[index].end = max(end, start)
        } else {
            keepQuiet(from: start, to: end)
        }
    }

    public mutating func keepSound(from start: Double, to end: Double) {
        guard end > start else { return }
        kept.append(Window(start: start, end: end))
        forget(before: end - Self.memory)
    }

    public mutating func forget(before time: Double) {
        quiet.removeAll { $0.end < time }
        kept.removeAll { $0.end < time }
    }

    /// The samples to silence in a buffer of `count` samples at `rate` a second whose first sample
    /// is at `start`: sample `i` sounds at `start + i / rate`, and is silenced when that time is in
    /// a quiet window and not in a kept one. Sorted, not overlapping.
    public func silencedSamples(start: Double, count: Int, rate: Double) -> [Range<Int>] {
        guard count > 0, rate > 0, !quiet.isEmpty else { return [] }
        let end = start + Double(count) / rate
        // The quiet stretches inside the buffer, less the kept ones
        var stretches: [Window] = quiet
            .map { Window(start: max($0.start, start), end: min($0.end, end)) }
            .filter { $0.end > $0.start }
        for keep in kept {
            stretches = stretches.flatMap { stretch -> [Window] in
                guard keep.end > stretch.start, keep.start < stretch.end else { return [stretch] }
                var parts: [Window] = []
                if keep.start > stretch.start { parts.append(Window(start: stretch.start, end: keep.start)) }
                if keep.end < stretch.end { parts.append(Window(start: keep.end, end: stretch.end)) }
                return parts
            }
        }
        // To sample numbers: the first sample at or after each edge
        func index(_ time: Double) -> Int {
            min(count, max(0, Int(((time - start) * rate - 1e-6).rounded(.up))))
        }
        let ranges = stretches
            .map { index($0.start) ..< index($0.end) }
            .filter { !$0.isEmpty }
            .sorted { $0.lowerBound < $1.lowerBound }
        // Join any that touch
        var joined: [Range<Int>] = []
        for range in ranges {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        return joined
    }

    /// A copy of a linear PCM sound buffer with `ranges` of its samples set to silence, the same
    /// length and the same times. Nil when the buffer is not linear PCM or can't be copied (the
    /// caller then leaves it out of the file rather than keep the app's voice in it).
    public static func silenced(_ sample: CMSampleBuffer, ranges: [Range<Int>]) -> CMSampleBuffer? {
        guard let format = CMSampleBufferGetFormatDescription(sample),
              let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              description.mFormatID == kAudioFormatLinearPCM,
              let source = CMSampleBufferGetDataBuffer(sample)
        else { return nil }
        let count = CMSampleBufferGetNumSamples(sample)
        let length = CMBlockBufferGetDataLength(source)
        let bytesPerFrame = Int(description.mBytesPerFrame)
        let channels = Int(description.mChannelsPerFrame)
        let nonInterleaved = description.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        // Non-interleaved: each channel's samples one after the other, `bytesPerFrame` each
        let channelBlocks = nonInterleaved ? max(1, channels) : 1
        guard count > 0, bytesPerFrame > 0, length >= count * bytesPerFrame * channelBlocks else { return nil }

        var copy: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &copy
        ) == kCMBlockBufferNoErr, let copy else { return nil }

        var bytes = [UInt8](repeating: 0, count: length)
        guard CMBlockBufferCopyDataBytes(source, atOffset: 0, dataLength: length, destination: &bytes) == kCMBlockBufferNoErr else {
            return nil
        }
        let channelLength = count * bytesPerFrame
        for range in ranges {
            let lower = max(0, range.lowerBound), upper = min(count, range.upperBound)
            guard upper > lower else { continue }
            for block in 0 ..< channelBlocks {
                let from = block * channelLength + lower * bytesPerFrame
                let to = block * channelLength + upper * bytesPerFrame
                // Linear PCM silence is zero, float or integer (unsigned 8-bit is not made by the camera)
                bytes.replaceSubrange(from ..< to, with: repeatElement(0, count: to - from))
            }
        }
        guard CMBlockBufferReplaceDataBytes(with: bytes, blockBuffer: copy, offsetIntoDestination: 0, dataLength: length)
            == kCMBlockBufferNoErr else { return nil }

        var result: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: copy, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMSampleBufferGetPresentationTimeStamp(sample),
            packetDescriptions: nil, sampleBufferOut: &result
        ) == noErr else { return nil }
        return result
    }
}
