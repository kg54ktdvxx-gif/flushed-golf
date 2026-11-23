import CoreMedia
import XCTest

@testable import FlushedGolfCore

/// The sound kept before a practice recording starts (`PreRollAudioBuffer`, 18 Nov 2026). Buffers
/// are 1,024-frame float PCM at 48 kHz, as the iPhone microphone delivers (about 21 ms each).
final class PreRollAudioBufferTests: XCTestCase {
    private let sampleRate = 48_000.0
    private let frames = 1_024

    private func buffer(at seconds: Double, value: Float = 0.25) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1,
            mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        ), noErr)
        let length = frames * 4
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        ), kCMBlockBufferNoErr)
        let samples = [Float](repeating: value, count: frames)
        _ = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: try! XCTUnwrap(block), offsetIntoDestination: 0, dataLength: length)
        }
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try XCTUnwrap(block), formatDescription: try XCTUnwrap(format),
            sampleCount: frames, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        ), noErr)
        return try XCTUnwrap(sample)
    }

    private var bufferLength: Double { Double(frames) / sampleRate }

    private func firstSample(of buffer: CMSampleBuffer) throws -> Float {
        let block = try XCTUnwrap(CMSampleBufferGetDataBuffer(buffer))
        var value: Float = 0
        XCTAssertEqual(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 4, destination: &value), kCMBlockBufferNoErr)
        return value
    }

    func testKeepsOnlyTheLastThreeSeconds() throws {
        let preRoll = PreRollAudioBuffer(duration: 3)
        // 10 s of continuous sound
        for index in 0 ..< Int(10 / bufferLength) {
            preRoll.append(try buffer(at: 100 + Double(index) * bufferLength))
        }
        let kept = preRoll.flush()
        let first = try XCTUnwrap(kept.first).presentationTimeStamp.seconds
        let lastEnd = PreRollAudioBuffer.end(of: try XCTUnwrap(kept.last)).seconds
        XCTAssertEqual(lastEnd - first, 3, accuracy: 2 * bufferLength)
        XCTAssertEqual(preRoll.count, 0, "flush empties the buffer")
    }

    func testFlushStartsWithTheBufferCoveringTheFirstVideoFrame() throws {
        let preRoll = PreRollAudioBuffer(duration: 3)
        for index in 0 ..< 100 {
            preRoll.append(try buffer(at: 50 + Double(index) * bufferLength))
        }
        // The first pre-roll video frame falls inside buffer 40
        let videoStart = CMTime(seconds: 50 + 40.5 * bufferLength, preferredTimescale: 48_000)
        let kept = preRoll.flush(endingAfter: videoStart)
        XCTAssertEqual(kept.count, 60)
        XCTAssertEqual(try XCTUnwrap(kept.first).presentationTimeStamp.seconds, 50 + 40 * bufferLength, accuracy: 1e-4)
    }

    func testCopyOwnsItsSamplesAndKeepsTiming() throws {
        let source = try buffer(at: 12.5, value: 0.5)
        let copy = try XCTUnwrap(PreRollAudioBuffer.deepCopy(source))
        XCTAssertEqual(copy.presentationTimeStamp, source.presentationTimeStamp)
        XCTAssertEqual(CMSampleBufferGetNumSamples(copy), frames)
        XCTAssertEqual(try firstSample(of: copy), 0.5)

        // Overwrite the camera's buffer: the copy must not change
        let sourceBlock = try XCTUnwrap(CMSampleBufferGetDataBuffer(source))
        var zero: Float = 0
        CMBlockBufferReplaceDataBytes(with: &zero, blockBuffer: sourceBlock, offsetIntoDestination: 0, dataLength: 4)
        XCTAssertEqual(try firstSample(of: source), 0)
        XCTAssertEqual(try firstSample(of: copy), 0.5)
        XCTAssertNotEqual(
            CMSampleBufferGetDataBuffer(copy).map { Unmanaged.passUnretained($0).toOpaque() },
            Unmanaged.passUnretained(sourceBlock).toOpaque()
        )
    }
}
