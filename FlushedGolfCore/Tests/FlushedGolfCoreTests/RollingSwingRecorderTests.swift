import AVFoundation
import CoreMedia
import CoreVideo
import os
import XCTest

@testable import FlushedGolfCore

/// The recorder that films a swing with the moments before it (`RollingSwingRecorder`, 20 Nov 2026).
///
/// The camera lends frames from a small pool and stops delivering when they are not handed back.
/// The pool here behaves the same way: it refuses to make a thirteenth frame while twelve are out.
final class RollingSwingRecorderTests: XCTestCase {
    private let width = 640
    private let height = 360
    private let frameRate = 240.0

    /// A second and a half kept, so the tests' arithmetic is easy to follow
    private var shortLeadIn: RollingSwingRecorder.Configuration {
        var configuration = RollingSwingRecorder.Configuration()
        configuration.leadIn = 1.5
        return configuration
    }

    // MARK: A camera with a small pool

    private final class SmallPool: @unchecked Sendable {
        let pool: CVPixelBufferPool
        let limit: Int

        init(width: Int, height: Int, limit: Int = 12) throws {
            var made: CVPixelBufferPool?
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            XCTAssertEqual(CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made), kCVReturnSuccess)
            pool = try XCTUnwrap(made)
            self.limit = limit
        }

        /// A frame, or nil when the pool has none to lend
        func frame(index: Int, frameRate: Double, timescale: CMTimeScale? = nil) -> CMSampleBuffer? {
            var buffer: CVPixelBuffer?
            let aux = [kCVPixelBufferPoolAllocationThresholdKey: limit] as CFDictionary
            guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, aux, &buffer) == kCVReturnSuccess,
                  let buffer else { return nil }
            // A picture that changes from frame to frame, so the encoder has work to do
            CVPixelBufferLockBaseAddress(buffer, [])
            for plane in 0 ..< CVPixelBufferGetPlaneCount(buffer) {
                if let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) {
                    let bytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
                    memset(base, Int32((index * 3 + plane * 40) % 200 + 16), bytes)
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])

            var format: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
            guard let format else { return nil }
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: CMTimeScale(frameRate)),
                presentationTimeStamp: timescale.map { CMTime(value: CMTimeValue((Double(index) * Double($0) / frameRate).rounded()), timescale: $0) }
                    ?? CMTime(value: CMTimeValue(index), timescale: CMTimeScale(frameRate)),
                decodeTimeStamp: .invalid
            )
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample
            )
            return sample
        }
    }

    /// Feeds frames `range` to the recorder as a camera would. Fails if the pool stays empty, which
    /// is what holding camera frames does.
    private func film(_ range: Range<Int>, with recorder: RollingSwingRecorder, pool: SmallPool, file: StaticString = #filePath, line: UInt = #line) async {
        for index in range {
            var sample = pool.frame(index: index, frameRate: frameRate)
            var waited = 0
            while sample == nil, waited < 200 {
                // The encoder holds a frame only until it has read it
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
                sample = pool.frame(index: index, frameRate: frameRate)
            }
            guard let sample else {
                XCTFail("The pool ran dry at frame \(index): something is holding camera frames", file: file, line: line)
                return
            }
            recorder.append(sample, frameRate: frameRate)
        }
    }

    private func sound(at seconds: Double) throws -> CMSampleBuffer {
        let frames = 1_024
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1,
            mBitsPerChannel: 32, mReserved: 0
        )
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
            magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        )
        let length = frames * 4
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: length,
            flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
        )
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: try XCTUnwrap(block), offsetIntoDestination: 0, dataLength: length)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: try XCTUnwrap(block), formatDescription: try XCTUnwrap(format),
            sampleCount: frames, presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 48_000),
            packetDescriptions: nil, sampleBufferOut: &sample
        )
        return try XCTUnwrap(sample)
    }

    private func temporaryMovie() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("rolling-\(UUID().uuidString).mov")
    }

    /// Every frame in a movie's video track, decoded: proves the file plays from its first frame
    private func decodedFrameTimes(of url: URL) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(videoTracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetImageBuffer(sample) != nil {
                times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            }
        }
        XCTAssertEqual(reader.status, .completed)
        return times
    }

    // MARK: A camera that keeps time

    /// Offers the recorder a frame every 1/rate s by the clock, on its own queue. Like the phone's
    /// camera (set to discard late frames), it drops a frame when the app is still busy with the
    /// one before: the recorder never sees it, and the file has a hole there.
    private final class TimedCamera: @unchecked Sendable {
        struct Filmed: Sendable {
            var delivered: [Int] = []
            var dropped: [Int] = []
            /// How long the app kept each delivered frame, milliseconds, beside `delivered`
            var took: [Double] = []
        }

        private let queue = DispatchQueue(label: "test.camera", qos: .userInteractive)
        private let lock = NSLock()
        private var busy = false
        private var filmed = Filmed()

        /// - Parameter events: Things done from another thread as the frame with that number is offered
        func film(
            _ range: Range<Int>, rate: Double, pool: SmallPool, recorder: RollingSwingRecorder, events: [Int: @Sendable () -> Void] = [:]
        ) async -> Filmed {
            await withCheckedContinuation { (continuation: CheckedContinuation<Filmed, Never>) in
                let thread = Thread { [self] in
                    let began = DispatchTime.now().uptimeNanoseconds
                    for index in range {
                        let due = began + UInt64(Double(index - range.lowerBound) * 1e9 / rate)
                        let now = DispatchTime.now().uptimeNanoseconds
                        if due > now { usleep(UInt32((due - now) / 1_000)) }
                        if let event = events[index] { DispatchQueue.global(qos: .userInitiated).async(execute: event) }
                        lock.lock()
                        let wasBusy = busy
                        if wasBusy { filmed.dropped.append(index) } else { busy = true }
                        lock.unlock()
                        guard !wasBusy else { continue }
                        queue.async { [self] in
                            let from = DispatchTime.now().uptimeNanoseconds
                            if let sample = pool.frame(index: index, frameRate: rate) { recorder.append(sample, frameRate: rate) }
                            let took = Double(DispatchTime.now().uptimeNanoseconds - from) / 1e6
                            lock.lock()
                            filmed.delivered.append(index)
                            filmed.took.append(took)
                            busy = false
                            lock.unlock()
                        }
                    }
                    queue.sync {}
                    lock.lock()
                    let result = filmed
                    lock.unlock()
                    continuation.resume(returning: result)
                }
                thread.qualityOfService = .userInteractive
                thread.start()
            }
        }
    }

    /// The owner's first session with this recorder (22 Nov 2026): six of the seven swings' files
    /// had a hole in the picture 0.15 to 0.46 s after the downswing was noticed, 26 to 39 frames
    /// long at 240 frames a second. The camera had dropped them as late: its callback was waiting
    /// while the two and a half seconds kept from before the swing were written to the file.
    ///
    /// This films as the phone does (full size, 240 frames a second, by the clock, late frames
    /// dropped) and starts a file part way. It depends on the Mac keeping time, so it runs only
    /// when asked: FG_RECORDER_REAL_TIME=1. `testTheCameraIsNotKeptWaitingWhileTheFileIsWritten`
    /// holds the rule without a clock.
    func testACameraThatKeepsTimeLosesNoFramesWhenASwingStarts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FG_RECORDER_REAL_TIME"] != nil, "Set FG_RECORDER_REAL_TIME=1 to film by the clock")
        let pool = try SmallPool(width: 1_920, height: 1_080)
        let recorder = RollingSwingRecorder()
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        // Six seconds waiting; the swing is noticed; a second and a half more
        let noticed = 1_440
        let reachBack = 576
        let filmed = await TimedCamera().film(0 ..< 1_800, rate: 240, pool: pool, recorder: recorder, events: [
            noticed: { try? recorder.start(to: url, includesSound: false, notBefore: CMTime(value: CMTimeValue(noticed - reachBack), timescale: 240)) }
        ])
        _ = try await recorder.stop()

        let atTheStart = filmed.dropped.filter { $0 >= noticed && $0 < noticed + 240 }
        // (The first frames of a session are dropped while the encoder is made: a quarter of a
        // second on this Mac, and 59 frames on the phone on 22 Nov 2026. No swing can be there.)
        let asTheSessionBegan = filmed.dropped.filter { $0 < 240 }.count
        let slowest = zip(filmed.delivered, filmed.took).filter { $0.0 >= noticed && $0.0 < noticed + 240 }.map(\.1).max() ?? 0
        let slowestBefore = zip(filmed.delivered, filmed.took).filter { $0.0 >= 240 && $0.0 < noticed }.map(\.1).max() ?? 0
        let times = try await decodedFrameTimes(of: url)
        let steps = zip(times, times.dropFirst()).map { $1 - $0 }
        let longest = steps.max() ?? 0
        print(
            "real time: \(filmed.dropped.count) frames dropped in all (\(asTheSessionBegan) as the session began), \(atTheStart.count) in the second after the swing was noticed "
                + "(\(atTheStart.first.map { "from frame \($0 - noticed) after" } ?? "none")); the camera was kept "
                + String(format: "%.1f ms at most then, %.1f ms before; the file's longest step %.1f ms; ", slowest, slowestBefore, longest * 1_000)
                + recorder.currentStatistics.description
        )
        // Where the camera was kept longest, and what it dropped: frame numbers counted from the
        // one the swing was noticed on
        let slowestFrames = zip(filmed.delivered, filmed.took).filter { $0.0 >= 240 }.sorted { $0.1 > $1.1 }.prefix(6)
            .map { "\($0.0 - noticed): \(String(format: "%.1f", $0.1)) ms" }.joined(separator: ", ")
        print("  kept longest at \(slowestFrames); dropped after the session began: \(filmed.dropped.filter { $0 >= 240 }.map { $0 - noticed })")
        XCTAssertTrue(atTheStart.isEmpty, "The camera dropped \(atTheStart.count) frames when the swing started")
        XCTAssertLessThan(longest, 1.6 / 240, "The file has a hole \(longest) s long")
    }

    /// The rule behind the test above, without a clock: while the file's writer is busy, the
    /// camera's frames are still taken at once. Here the writer is stuck on its first frame for
    /// as long as the test likes; a second of frames must still go in, and all of them must be in
    /// the file afterwards.
    func testTheCameraIsNotKeptWaitingWhileTheFileIsWritten() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))

        // The writer is stuck: the first frame to reach it waits there
        let stuck = OSAllocatedUnfairLock(initialState: true)
        defer { stuck.withLock { $0 = false } }
        let reachedTheWriter = OSAllocatedUnfairLock(initialState: 0)
        recorder.beforeEachWrite = {
            reachedTheWriter.withLock { $0 += 1 }
            while stuck.withLock({ $0 }) { usleep(2_000) }
        }

        // The swing is noticed and the camera goes on filming, on a thread of its own as in the app
        let handed = OSAllocatedUnfairLock(initialState: 0)
        let rate = frameRate
        Thread.detachNewThread {
            try? recorder.start(to: url, includesSound: false)
            for index in 720 ..< 960 {
                var sample = pool.frame(index: index, frameRate: rate)
                var waited = 0
                while sample == nil, waited < 400 {
                    usleep(5_000)
                    waited += 1
                    sample = pool.frame(index: index, frameRate: rate)
                }
                if let sample { recorder.append(sample, frameRate: rate) }
                handed.withLock { $0 += 1 }
            }
        }
        func wait(upTo seconds: Double, until condition: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while ContinuousClock.now < end, !condition() { try? await Task.sleep(for: .milliseconds(10)) }
            return condition()
        }
        let allTaken = await wait(upTo: 10) { handed.withLock { $0 } == 240 }
        let takenWhileStuck = handed.withLock { $0 }
        let written = reachedTheWriter.withLock { $0 }
        // The writer is let go before the recorder is asked anything: were the camera kept waiting
        // for the file, the recorder would be waiting too, and so would this test
        stuck.withLock { $0 = false }
        XCTAssertTrue(allTaken, "The camera was kept waiting for the file: \(takenWhileStuck) of 240 frames were taken while the writer was stuck")
        XCTAssertEqual(written, 1, "The writer was stuck on its first frame")
        _ = await wait(upTo: 10) { handed.withLock { $0 } == 240 }

        // The writer comes free: everything that waited is written, in order, with nothing missing
        stuck.withLock { $0 = false }
        _ = try await recorder.stop()
        let statistics = recorder.currentStatistics
        let fileStart = try XCTUnwrap(statistics.lastFileStart)
        let times = try await decodedFrameTimes(of: url)
        XCTAssertEqual(times.count, 960 - Int((fileStart * 240).rounded()))
        XCTAssertEqual(statistics.fileFrames, times.count)
        XCTAssertEqual(statistics.fileFramesMissing, 0)
        let longestStep = zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? 0
        XCTAssertEqual(longestStep, 1.0 / 240, accuracy: 0.0001)
    }

    /// Frames the camera dropped never reach the recorder; it says how many are missing from the
    /// file and how long the longest hole is, for the filming log
    func testAHoleInThePictureIsCounted() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: url, includesSound: false)
        // 27 frames never arrive (a hole as on 22 Nov 2026), and later one more
        await film(720 ..< 780, with: recorder, pool: pool)
        await film(807 ..< 900, with: recorder, pool: pool)
        await film(901 ..< 960, with: recorder, pool: pool)
        _ = try await recorder.stop()

        let statistics = recorder.currentStatistics
        XCTAssertEqual(statistics.fileFramesMissing, 28)
        XCTAssertEqual(statistics.fileLongestGap, 28.0 / 240, accuracy: 0.0005)
        XCTAssertTrue(statistics.description.contains("28 MISSING (the longest hole 0.117 s)"), statistics.description)

        // The next file starts its own count
        let second = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: second) }
        await film(960 ..< 1_680, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: second, includesSound: false)
        await film(1_680 ..< 1_800, with: recorder, pool: pool)
        _ = try await recorder.stop()
        XCTAssertEqual(recorder.currentStatistics.fileFramesMissing, 0)
        XCTAssertTrue(recorder.currentStatistics.description.hasSuffix("none missing"), recorder.currentStatistics.description)
    }

    /// The file keeps the camera's own frame times. The camera's are in billionths of a second;
    /// left to itself the writer kept them to 1/600 s, and at 240 frames a second the steps in a
    /// saved file read 3.3 and 5.0 ms by turns (every clip of 22 Nov 2026).
    func testTheFilesFrameTimesAreTheCamerasOwn() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        for index in 0 ..< 960 {
            if index == 720 {
                try await Task.sleep(for: .milliseconds(200))
                try recorder.start(to: url, includesSound: false)
            }
            var sample = pool.frame(index: index, frameRate: frameRate, timescale: 1_000_000_000)
            var waited = 0
            while sample == nil, waited < 200 {
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
                sample = pool.frame(index: index, frameRate: frameRate, timescale: 1_000_000_000)
            }
            recorder.append(try XCTUnwrap(sample), frameRate: frameRate)
        }
        _ = try await recorder.stop()

        let times = try await decodedFrameTimes(of: url)
        XCTAssertGreaterThan(times.count, 500)
        // Every frame is where the camera put it, to a hundredth of a millisecond
        let furthestOut = times.enumerated().map { abs($1 - Double($0) / 240) }.max() ?? 1
        XCTAssertLessThan(furthestOut, 0.00001, "A frame's time is \(furthestOut * 1_000) ms from the camera's")
        let steps = zip(times, times.dropFirst()).map { $1 - $0 }
        XCTAssertEqual(try XCTUnwrap(steps.min()), 1.0 / 240, accuracy: 0.00002)
        XCTAssertEqual(try XCTUnwrap(steps.max()), 1.0 / 240, accuracy: 0.00002)
    }

    // MARK: Holding nothing

    /// Ten seconds of filming with no swing: the camera's pool must never run dry.
    /// (The buffer this replaced held 150 camera frames, and the pool lends 12.)
    func testWaitingForASwingHoldsNoCameraFrames() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        recorder.arm()
        await film(0 ..< 2_400, with: recorder, pool: pool)

        let statistics = recorder.currentStatistics
        XCTAssertEqual(statistics.framesSubmitted, 2_400)
        XCTAssertEqual(statistics.encodeFailures, 0)
        // About a second and a half is kept, never the whole ten seconds
        XCTAssertGreaterThan(statistics.keptSeconds, 1.3)
        XCTAssertLessThan(statistics.keptSeconds, 2.3)
        recorder.disarm()
    }

    func testAnUnarmedRecorderIgnoresFrames() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        await film(0 ..< 100, with: recorder, pool: pool)
        XCTAssertEqual(recorder.currentStatistics.framesSubmitted, 0)
        XCTAssertThrowsError(try recorder.start(to: temporaryMovie(), includesSound: false))
    }

    // MARK: A swing

    /// Two stops at once (the session ending while the swing is being saved) both get the one
    /// file, finished once, and it plays (audit A6, 1 Dec 2026). Until then the second finished
    /// the writer again and the first could get an error instead of its file.
    func testTwoStopsAtOnceShareTheOneFile() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        await film(0 ..< 480, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: url, includesSound: false)
        await film(480 ..< 720, with: recorder, pool: pool)

        async let first = recorder.stop()
        async let second = recorder.stop()
        let (a, b) = try await (first, second)
        XCTAssertEqual(a, url)
        XCTAssertEqual(b, url)
        XCTAssertFalse(recorder.isRecording)
        let times = try await decodedFrameTimes(of: url)
        XCTAssertFalse(times.isEmpty, "the file plays")

        // Once it is finished, another stop has nothing to stop
        do {
            _ = try await recorder.stop()
            XCTFail("nothing was recording")
        } catch {}
    }

    /// Three seconds waiting, then a one-second swing: the file has the swing and the lead-in
    /// before it, every frame decodes, and it stands upright.
    func testASwingIsSavedWithItsLeadIn() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        // Let the encoder finish what it was given, as it will have long before a swing is noticed
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: url, includesSound: false)
        XCTAssertTrue(recorder.isRecording)
        await film(720 ..< 960, with: recorder, pool: pool)
        let saved = try await recorder.stop()
        XCTAssertEqual(saved, url)
        XCTAssertFalse(recorder.isRecording)

        // The swing started at 3.0 s. The file begins 1.5 to 2.0 s earlier, on a frame that stands alone.
        let fileStart = try XCTUnwrap(recorder.currentStatistics.lastFileStart)
        XCTAssertLessThanOrEqual(fileStart, 3.0 - 1.5 + 0.001)
        XCTAssertGreaterThanOrEqual(fileStart, 3.0 - 2.0 - 0.02)

        // Every frame from there to the last one filmed decodes, with none missing. A file's own
        // clock starts at zero.
        let times = try await decodedFrameTimes(of: url)
        XCTAssertEqual(try XCTUnwrap(times.first), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(times.last), 959.0 / 240 - fileStart, accuracy: 0.001)
        XCTAssertEqual(times.count, 960 - Int((fileStart * 240).rounded()))

        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(videoTracks.first)
        let rate = try await track.load(.nominalFrameRate)
        XCTAssertEqual(Double(rate), 240, accuracy: 2)
        let transform = try await track.load(.preferredTransform)
        XCTAssertEqual(transform.b, 1)
        XCTAssertEqual(transform.c, -1)
        XCTAssertEqual(transform.tx, CGFloat(height))
        let soundTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(soundTracks.isEmpty)
    }

    /// Two swings in one session: the second file has its own lead-in and none of the first swing
    func testTheNextSwingStartsItsOwnLeadIn() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let first = temporaryMovie()
        let second = temporaryMovie()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        recorder.arm()
        await film(0 ..< 600, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: first, includesSound: false)
        await film(600 ..< 840, with: recorder, pool: pool)
        _ = try await recorder.stop()
        let firstStart = try XCTUnwrap(recorder.currentStatistics.lastFileStart)

        // 3.5 s to 6.5 s: waiting again
        await film(840 ..< 1_560, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: second, includesSound: false)
        await film(1_560 ..< 1_800, with: recorder, pool: pool)
        _ = try await recorder.stop()

        let firstTimes = try await decodedFrameTimes(of: first)
        let secondTimes = try await decodedFrameTimes(of: second)
        XCTAssertEqual(firstTimes.count, 840 - Int((firstStart * 240).rounded()))
        let secondStart = try XCTUnwrap(recorder.currentStatistics.lastFileStart)
        XCTAssertGreaterThan(secondStart, 840.0 / 240 - 0.001, "The second file must not reach back into the first swing")
        XCTAssertLessThanOrEqual(secondStart, 6.5 - 1.5 + 0.001)
        XCTAssertEqual(try XCTUnwrap(secondTimes.last), 1_799.0 / 240 - secondStart, accuracy: 0.001)
        XCTAssertEqual(secondTimes.count, 1_800 - Int((secondStart * 240).rounded()))
    }

    /// Sound from before the swing and during it is in the file; sound while no swing is recorded
    /// goes to the caller to keep
    func testSoundBeforeAndDuringTheSwingIsWritten() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let soundLength = 1_024.0 / 48_000

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))

        var keptForLater = 0
        recorder.routeSound(try sound(at: 2.9)) { _ in keptForLater += 1 }
        XCTAssertEqual(keptForLater, 1, "With no swing being recorded, sound is the caller's to keep")

        var askedFrom = CMTime.invalid
        let before = try stride(from: 0.0, to: 3.0, by: soundLength).map { try sound(at: $0) }
        try recorder.start(to: url, includesSound: true) { start in
            askedFrom = start
            return before.filter { CMSampleBufferGetPresentationTimeStamp($0).seconds + soundLength > start.seconds }
        }
        XCTAssertLessThanOrEqual(askedFrom.seconds, 1.5 + 0.001)

        var time = 3.0
        for chunk in stride(from: 720, to: 960, by: 24) {
            await film(chunk ..< chunk + 24, with: recorder, pool: pool)
            while time < Double(chunk + 24) / 240 {
                recorder.routeSound(try sound(at: time)) { _ in keptForLater += 1 }
                time += soundLength
            }
        }
        XCTAssertEqual(keptForLater, 1, "While a swing is recorded, sound goes to the file")
        _ = try await recorder.stop()

        let asset = AVURLAsset(url: url)
        let soundTracks = try await asset.loadTracks(withMediaType: .audio)
        let soundTrack = try XCTUnwrap(soundTracks.first)
        let range = try await soundTrack.load(.timeRange)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let videoRange = try await videoTrack.load(.timeRange)
        // The sound covers the pictures, from the lead-in to the end, to within a couple of buffers
        XCTAssertEqual(range.start.seconds, videoRange.start.seconds, accuracy: 0.06)
        XCTAssertEqual(range.end.seconds, videoRange.end.seconds, accuracy: 0.08)
        XCTAssertGreaterThan(recorder.currentStatistics.soundBuffersWritten, 100)
    }

    /// The app's own voice is silenced in the file, where it spoke and nowhere else, and the strike
    /// is kept even while it speaks (users' feedback, 28 Nov 2026)
    func testTheAppsOwnVoiceIsSilencedAndTheStrikeKept() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let soundLength = 1_024.0 / 48_000

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        // The app spoke from 3.3 s to 3.7 s; the strike, at 3.55 s, is kept
        recorder.keepSoundQuiet(from: 3.3, to: 3.7)
        recorder.keepSound(from: 3.5, to: 3.6)

        let before = try stride(from: 0.0, to: 3.0, by: soundLength).map { try AppSoundQuietTests.tone(at: $0, frames: 1_024) }
        try recorder.start(to: url, includesSound: true) { start in
            before.filter { CMSampleBufferGetPresentationTimeStamp($0).seconds + soundLength > start.seconds }
        }
        var time = 3.0
        for chunk in stride(from: 720, to: 960, by: 24) {
            await film(chunk ..< chunk + 24, with: recorder, pool: pool)
            while time < Double(chunk + 24) / 240 {
                recorder.routeSound(try AppSoundQuietTests.tone(at: time, frames: 1_024)) { _ in }
                time += soundLength
            }
        }
        _ = try await recorder.stop()
        XCTAssertGreaterThan(recorder.currentStatistics.soundBuffersSilenced, 0)
        XCTAssertTrue(recorder.currentStatistics.description.contains("silenced where the app spoke"))

        // The file's sound, decoded, as loudness over stretches of it
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(audioTracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48_000
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        // The file's own times begin at its first picture; the windows are on the camera's clock
        let fileStart = try XCTUnwrap(recorder.currentStatistics.lastFileStart)
        var stamped: [(time: Double, value: Float)] = []
        while let sample = output.copyNextSampleBuffer() {
            let first = CMSampleBufferGetPresentationTimeStamp(sample).seconds + fileStart
            for (index, value) in try AppSoundQuietTests.floats(of: sample).enumerated() {
                stamped.append((first + Double(index) / 48_000, value))
            }
        }
        func loudness(_ from: Double, _ to: Double) -> Double {
            let values = stamped.filter { $0.time >= from && $0.time < to }.map { Double($0.value) }
            guard !values.isEmpty else { return -1 }
            return (values.map { $0 * $0 }.reduce(0, +) / Double(values.count)).squareRoot()
        }
        let spoken = max(loudness(3.33, 3.47), loudness(3.63, 3.67))
        let strike = loudness(3.52, 3.58)
        let around = loudness(3.1, 3.25)
        XCTAssertGreaterThan(around, 0.2, "the tone is in the file away from the voice")
        XCTAssertGreaterThan(strike, 0.2, "the strike is kept although the app was speaking")
        XCTAssertGreaterThanOrEqual(spoken, 0, "the spoken stretch is in the file")
        XCTAssertLessThan(spoken, around / 20, "where the app spoke the file is silent")
    }

    /// Sound stamped later than the pictures (the microphone's clock running ahead of the camera's,
    /// as on 22 Nov 2026) never makes the file longer than its picture
    func testSoundStampedAfterThePictureIsLeftOut() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let soundLength = 1_024.0 / 48_000

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        // The lead-in's sound is stamped 6 s ahead of its pictures, and so is the sound that follows
        let ahead = 6.0
        let before = try stride(from: 1.5, to: 3.0, by: soundLength).map { try sound(at: $0 + ahead) }
        try recorder.start(to: url, includesSound: true) { _ in before }
        var time = 3.0
        for chunk in stride(from: 720, to: 960, by: 24) {
            await film(chunk ..< chunk + 24, with: recorder, pool: pool)
            while time < Double(chunk + 24) / 240 {
                recorder.routeSound(try sound(at: time + ahead)) { _ in }
                time += soundLength
            }
        }
        _ = try await recorder.stop()

        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let picture = try await videoTrack.load(.timeRange)
        let whole = try await asset.load(.duration)
        // The file is as long as its picture (the lead-in and the second filmed after it), not
        // six seconds longer
        XCTAssertGreaterThan(picture.duration.seconds, 2.4)
        XCTAssertLessThan(picture.duration.seconds, 3.1)
        XCTAssertEqual(whole.seconds, picture.duration.seconds, accuracy: 0.05)
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let range = try await track.load(.timeRange)
            guard range.duration.seconds > 0 else { continue }
            XCTAssertLessThanOrEqual(range.end.seconds, picture.end.seconds + 0.05)
        }
        XCTAssertEqual(recorder.currentStatistics.soundBuffersWritten, 0)
        XCTAssertGreaterThan(recorder.currentStatistics.soundBuffersLeftOut, 100)
        XCTAssertTrue(recorder.currentStatistics.description.contains("left out: stamped after the last picture"))
    }

    /// Sound a little ahead of the newest picture waits for the picture, and is written
    func testSoundJustAheadOfThePictureWaitsAndIsWritten() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }
        let soundLength = 1_024.0 / 48_000

        recorder.arm()
        await film(0 ..< 720, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: url, includesSound: true) { _ in [] }
        // Each tenth of a second of sound is handed over before its pictures are
        var time = 3.0
        for chunk in stride(from: 720, to: 960, by: 24) {
            while time < Double(chunk + 24) / 240 {
                recorder.routeSound(try sound(at: time)) { _ in }
                time += soundLength
            }
            await film(chunk ..< chunk + 24, with: recorder, pool: pool)
        }
        _ = try await recorder.stop()

        let asset = AVURLAsset(url: url)
        let soundTracks = try await asset.loadTracks(withMediaType: .audio)
        let soundTrack = try XCTUnwrap(soundTracks.first)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try XCTUnwrap(videoTracks.first)
        let sound = try await soundTrack.load(.timeRange)
        let picture = try await videoTrack.load(.timeRange)
        // From where the sound began (3 s in) to the end of the picture, to within a couple of buffers
        XCTAssertEqual(sound.end.seconds, picture.end.seconds, accuracy: 0.08)
        XCTAssertGreaterThan(sound.duration.seconds, 0.85)
        XCTAssertGreaterThan(recorder.currentStatistics.soundBuffersWritten, 40)
    }

    /// The file can be asked to begin later than everything kept: it starts on the last frame that
    /// stands alone at or before the moment asked for
    func testTheFileBeginsNoEarlierThanAsked() async throws {
        let pool = try SmallPool(width: width, height: height)
        var configuration = RollingSwingRecorder.Configuration()
        configuration.leadIn = 3
        let recorder = RollingSwingRecorder(configuration: configuration)
        let url = temporaryMovie()
        defer { try? FileManager.default.removeItem(at: url) }

        recorder.arm()
        await film(0 ..< 960, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        // 4 s filmed, about 3 to 3.5 s of it kept; the swing's lead-in begins at 2.7 s
        try recorder.start(to: url, includesSound: false, notBefore: CMTime(seconds: 2.7, preferredTimescale: 600))
        await film(960 ..< 1_080, with: recorder, pool: pool)
        _ = try await recorder.stop()

        let fileStart = try XCTUnwrap(recorder.currentStatistics.lastFileStart)
        XCTAssertLessThanOrEqual(fileStart, 2.7 + 0.001)
        XCTAssertGreaterThan(fileStart, 2.7 - 0.5 - 0.02, "A key frame comes every half second")
        let times = try await decodedFrameTimes(of: url)
        XCTAssertEqual(times.count, 1_080 - Int((fileStart * 240).rounded()))
    }

    /// What looked like a swing wasn't. The recorder has no way of its own to throw a file away
    /// (22 Nov 2026: the app keeps these for a day): ended early, the file is finished like any
    /// other and can be played, and the next swing still records
    func testARecordingEndedEarlyIsAFileThatPlaysAndTheNextSwingStillRecords() async throws {
        let pool = try SmallPool(width: width, height: height)
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        let endedEarly = temporaryMovie()
        let kept = temporaryMovie()
        defer {
            try? FileManager.default.removeItem(at: endedEarly)
            try? FileManager.default.removeItem(at: kept)
        }

        recorder.arm()
        await film(0 ..< 480, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: endedEarly, includesSound: false)
        await film(480 ..< 600, with: recorder, pool: pool)
        let finished = try await recorder.stop()
        XCTAssertEqual(finished, endedEarly)
        XCTAssertFalse(recorder.isRecording)
        let early = try await decodedFrameTimes(of: endedEarly)
        XCTAssertGreaterThan(early.count, 120, "the lead-in and the half second filmed after the start")

        await film(600 ..< 1_200, with: recorder, pool: pool)
        try await Task.sleep(for: .milliseconds(200))
        try recorder.start(to: kept, includesSound: false)
        await film(1_200 ..< 1_320, with: recorder, pool: pool)
        _ = try await recorder.stop()
        let times = try await decodedFrameTimes(of: kept)
        XCTAssertGreaterThan(times.count, 240)
    }

    func testStoppingWithNothingStartedThrows() async throws {
        let recorder = RollingSwingRecorder(configuration: shortLeadIn)
        recorder.arm()
        do {
            _ = try await recorder.stop()
            XCTFail("Expected an error")
        } catch {}
    }

    // MARK: What is kept

    func testTheLeadInBeginsOnTheLastKeyFrameOldEnough() {
        // Key frames every 0.5 s, a frame every 0.1 s, 3.0 s filmed
        let times = (0 ... 30).map { Double($0) / 10 }
        let keys = times.indices.map { $0 % 5 == 0 }
        let drop = RollingSwingRecorder.framesToDrop(times: times, isKeyFrame: keys, leadIn: 1.5, keyFrameInterval: 0.5)
        // Newest 3.0, so the lead-in reaches back to 1.5: the key frame at 1.5 s, index 15
        XCTAssertEqual(drop, 15)
    }

    func testNothingIsDroppedBeforeTheLeadInIsFull() {
        let times = (0 ... 12).map { Double($0) / 10 }
        let keys = times.indices.map { $0 % 5 == 0 }
        XCTAssertEqual(RollingSwingRecorder.framesToDrop(times: times, isKeyFrame: keys, leadIn: 1.5, keyFrameInterval: 0.5), 0)
    }

    func testALeadInWithNoKeyFramesDoesNotGrowForEver() {
        let times = (0 ... 100).map { Double($0) / 10 }
        var keys = [Bool](repeating: false, count: times.count)
        keys[0] = true
        // 10 s with one key frame at the start: all of it goes, and keeping waits for the next key frame
        XCTAssertEqual(RollingSwingRecorder.framesToDrop(times: times, isKeyFrame: keys, leadIn: 1.5, keyFrameInterval: 0.5), times.count)
        keys[100] = true
        // Unless the newest frame is one: then keeping starts again from it
        XCTAssertEqual(RollingSwingRecorder.framesToDrop(times: times, isKeyFrame: keys, leadIn: 1.5, keyFrameInterval: 0.5), times.count - 1)
    }
}
