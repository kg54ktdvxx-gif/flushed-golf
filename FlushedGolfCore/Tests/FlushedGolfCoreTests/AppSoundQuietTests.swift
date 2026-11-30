// MARK: - AppSoundQuietTests.swift

// FlushedGolf - The app's own voice is silenced in a swing's sound, sample by sample, and the
// strike is kept (users' feedback, 28 Nov 2026; Docs/USER_FEEDBACK_PLAN_2026-11-28.md, item 3)

import AVFoundation
import CoreMedia
@testable import FlushedGolfCore
import Testing

struct AppSoundQuietTests {
    // MARK: Which samples

    @Test func silenceLandsExactlyOnTheWindow() {
        var quiet = AppSoundQuiet()
        // 48 kHz; the buffer's first sample at 10 s. The window starts 100 samples in and ends 300 in.
        quiet.keepQuiet(from: 10 + 100.0 / 48_000, to: 10 + 300.0 / 48_000)
        #expect(quiet.silencedSamples(start: 10, count: 1_024, rate: 48_000) == [100 ..< 300])
    }

    @Test func nothingIsSilencedOutsideAWindow() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 5, to: 6)
        #expect(quiet.silencedSamples(start: 10, count: 1_024, rate: 48_000).isEmpty)
        #expect(AppSoundQuiet().silencedSamples(start: 10, count: 1_024, rate: 48_000).isEmpty)
    }

    @Test func aWindowCoveringTheBufferSilencesAllOfIt() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 9, to: 11)
        #expect(quiet.silencedSamples(start: 10, count: 1_024, rate: 48_000) == [0 ..< 1_024])
    }

    @Test func theStrikeIsKeptInsideAWindow() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 10, to: 10 + 1_000.0 / 48_000)
        quiet.keepSound(from: 10 + 400.0 / 48_000, to: 10 + 600.0 / 48_000)
        #expect(quiet.silencedSamples(start: 10, count: 1_024, rate: 48_000) == [0 ..< 400, 600 ..< 1_000])
    }

    @Test func touchingWindowsAreJoined() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 10, to: 10 + 200.0 / 48_000)
        quiet.keepQuiet(from: 10 + 150.0 / 48_000, to: 10 + 500.0 / 48_000)
        #expect(quiet.silencedSamples(start: 10, count: 1_024, rate: 48_000) == [0 ..< 500])
    }

    @Test func oldWindowsAreForgotten() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 1, to: 2)
        quiet.keepQuiet(from: 100, to: 101)
        #expect(quiet.quiet == [AppSoundQuiet.Window(start: 100, end: 101)])
    }

    /// A sound is silenced from when it starts, while its end is not yet known, then to its end
    @Test func anOpenWindowIsClosedWhenTheSoundEnds() {
        var quiet = AppSoundQuiet()
        quiet.keepQuiet(from: 10, to: 70)
        #expect(quiet.silencedSamples(start: 12, count: 480, rate: 48_000) == [0 ..< 480], "silent while it is spoken")
        quiet.endQuiet(startedAt: 10, at: 11.5)
        #expect(quiet.quiet == [AppSoundQuiet.Window(start: 10, end: 11.5)])
        #expect(quiet.silencedSamples(start: 12, count: 480, rate: 48_000).isEmpty, "sound after the end is kept")
        // Ending one that was never begun adds it
        quiet.endQuiet(startedAt: 20, at: 21)
        #expect(quiet.quiet.count == 2)
    }

    // MARK: The copy

    @Test func theCopyIsSilentOnlyWhereAsked() throws {
        let tone = try Self.tone(at: 3, frames: 1_024)
        let copy = try #require(AppSoundQuiet.silenced(tone, ranges: [100 ..< 300]))
        let samples = try Self.floats(of: copy)
        #expect(samples.count == 1_024)
        #expect(samples[100 ..< 300].allSatisfy { $0 == 0 })
        #expect(samples[..<100].contains { $0 != 0 })
        #expect(samples[300...].contains { $0 != 0 })
        #expect(CMSampleBufferGetPresentationTimeStamp(copy) == CMSampleBufferGetPresentationTimeStamp(tone))
        #expect(CMSampleBufferGetNumSamples(copy) == 1_024)
        // The original is untouched: it may also be kept for the next swing's lead-in
        #expect(try Self.floats(of: tone)[100 ..< 300].contains { $0 != 0 })
    }

    @Test func aStereoInterleavedCopyIsSilencedOnBothChannels() throws {
        let tone = try Self.tone(at: 0, frames: 256, channels: 2)
        let copy = try #require(AppSoundQuiet.silenced(tone, ranges: [10 ..< 20]))
        let samples = try Self.floats(of: copy)
        #expect(samples[20 ..< 40].allSatisfy { $0 == 0 }, "frames 10 to 20, two values each")
        #expect(samples[40 ..< 60].contains { $0 != 0 })
    }

    // MARK: Helpers

    /// A 1 kHz tone at 48 kHz, 32-bit float, interleaved
    static func tone(at seconds: Double, frames: Int, channels: Int = 1) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let first = Int((seconds * 48_000).rounded())
        var values = [Float](repeating: 0, count: frames * channels)
        for frame in 0 ..< frames {
            let value = Float(0.5 * sin(2 * Double.pi * 1_000 * Double(first + frame) / 48_000)) + 0.01
            for channel in 0 ..< channels { values[frame * channels + channel] = value }
        }
        let length = values.count * 4
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        let filled = try #require(block)
        values.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: filled, offsetIntoDestination: 0, dataLength: length)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: filled, formatDescription: try #require(format),
            sampleCount: frames, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try #require(sample)
    }

    static func floats(of sample: CMSampleBuffer) throws -> [Float] {
        let block = try #require(CMSampleBufferGetDataBuffer(sample))
        let length = CMBlockBufferGetDataLength(block)
        var values = [Float](repeating: 0, count: length / 4)
        _ = values.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
        }
        return values
    }
}
