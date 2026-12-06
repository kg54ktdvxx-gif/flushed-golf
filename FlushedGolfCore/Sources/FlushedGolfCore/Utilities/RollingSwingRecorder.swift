// MARK: - RollingSwingRecorder.swift

// FlushedGolf - Records a filmed swing with the moments before it, without holding camera frames.
//
// Why this exists (20 Nov 2026). Filming on the phone saw nothing: a session ran for 90 s and the
// camera handed the app no frame. Until then the lead-in to each swing was kept as the camera's own
// frames (`PreRollFrameBuffer`, 150 of them). The camera lends frames from a pool, and Apple warns
// that when they are not handed back it has nowhere to put the next one and drops it (Technical
// Note TN2445, drop reason "OutOfBuffers"). Whether that is what stopped the camera that day is
// not proven (two other faults were removed with it), but a camera frame must never be held: at
// best it costs over a gigabyte, at worst the pictures stop.
//
// What it does instead. Every frame is compressed as it arrives and handed straight back to the
// camera. The last few seconds are kept as compressed video (about 20 MB). When a swing is seen,
// the kept video is written to the file as it is, from the moment asked for, and the frames that
// follow are written as they are compressed. Nothing is compressed twice and no camera frame is held.
//
// Threads. `append` is called from the camera's video queue, `routeSound` from its audio queue,
// the encoder answers on its own thread, and `start`/`stop` come from the camera actor. One lock
// guards the state; it is never held across a call into the encoder or the file's writer.
//
// The camera never waits for the file (22 Nov 2026). Frames and sound for the file are put in a
// line under the lock, and one queue of its own (`writing`) hands them to the writer with the lock
// let go. Until then the lead-in (two and a half seconds, some 600 frames) was handed to the writer
// with the lock held, a third of a second after a swing was noticed. The camera's callback waited
// for the lock, and the camera, which discards late frames, dropped what arrived meanwhile: on the
// owner's first session six of the seven swings' files had a hole in the downswing (26 to 39
// frames, 0.11 to 0.17 s, at 240 frames a second; 7 and 8 frames at 120), and the analysis found a
// swing in two of the seven.

import AVFoundation
import CoreMedia
import Foundation
import VideoToolbox

// MARK: - RollingSwingRecorder

@available(iOS 18, macOS 15, *)
public final class RollingSwingRecorder: @unchecked Sendable {
    // MARK: Configuration

    public struct Configuration: Sendable {
        /// Video kept while waiting for a swing, in seconds: long enough to reach back from impact
        /// to before the golfer left address (a slow backswing takes up to three seconds). Kept
        /// video begins on a key frame, so it is between this and this plus `keyFrameInterval`.
        public var leadIn: TimeInterval = 4.5
        /// A frame that stands alone, one every this many seconds. A file can only begin on one.
        public var keyFrameInterval: TimeInterval = 0.5
        /// Bits per second for 1080p at 240 frames a second; scaled for other sizes and rates.
        public var referenceBitRate: Int = 32_000_000
        /// Stands a landscape sensor frame upright in the saved file (the phone is held portrait).
        public var writesPortrait = true

        public init() {}
    }

    public enum RecorderError: LocalizedError {
        case alreadyRecording
        case notRecording
        case nothingKept
        case encoderUnavailable(OSStatus)
        case writerFailed((any Error)?)
        case diskSpaceInsufficient

        public var errorDescription: String? {
            switch self {
            case .alreadyRecording: "A swing is already being recorded"
            case .notRecording: "No swing is being recorded"
            case .nothingKept: "No video has been kept yet"
            case let .encoderUnavailable(status): "The video encoder could not start (\(status))"
            case let .writerFailed(error): "The video file could not be written: \(error?.localizedDescription ?? "unknown")"
            case .diskSpaceInsufficient: "Not enough free space to record"
            }
        }
    }

    /// Counts for the log: what went in, what came out, what was written
    public struct Statistics: Sendable, CustomStringConvertible {
        public var framesSubmitted = 0
        public var framesEncoded = 0
        public var encodeFailures = 0
        /// Frames the encoder left out because it could not keep up
        public var framesDropped = 0
        public var framesWritten = 0
        public var soundBuffersWritten = 0
        /// Sound left out of a file because it was stamped later than the file's last picture
        public var soundBuffersLeftOut = 0
        /// Sound buffers written with part or all of them silenced: the app was speaking (`AppSoundQuiet`)
        public var soundBuffersSilenced = 0
        public var keptFrames = 0
        public var keptSeconds: Double = 0
        public var codec = "none"
        /// Camera time of the first frame of the last file started, in seconds
        public var lastFileStart: Double?
        /// Frames written to the last file started
        public var fileFrames = 0
        /// Frames missing from that file's picture: the camera never handed them over (it drops a
        /// frame when the app is still busy with the one before), or the encoder left them out.
        /// Counted from the times of the frames that were written.
        public var fileFramesMissing = 0
        /// The longest stretch of that file with no frame, seconds; 0 when none is missing
        public var fileLongestGap: Double = 0

        public var description: String {
            "recorder: codec \(codec), submitted \(framesSubmitted), encoded \(framesEncoded), left out \(framesDropped), failures \(encodeFailures), "
                + "kept \(keptFrames) frames (\(String(format: "%.2f", keptSeconds)) s), written \(framesWritten) frames, \(soundBuffersWritten) sound buffers"
                + (soundBuffersLeftOut > 0 ? " (\(soundBuffersLeftOut) more left out: stamped after the last picture)" : "")
                + (soundBuffersSilenced > 0 ? " (\(soundBuffersSilenced) silenced where the app spoke)" : "")
                + "; the last file: \(fileFrames) frames, "
                + (fileFramesMissing > 0
                    ? "\(fileFramesMissing) MISSING (the longest hole \(String(format: "%.3f", fileLongestGap)) s)"
                    : "none missing")
        }
    }

    /// `closed`: the file's inputs are finished and the writer is finishing the file; nothing
    /// more goes into it
    private enum Phase { case idle, starting, writing, finishing, closed }

    // MARK: State (guarded by `lock`)

    private let lock = NSLock()
    /// The stop in progress: a second `stop()` while it runs waits for it and gets the same file,
    /// instead of finishing the writer a second time (audit A6, 1 Dec 2026). Guarded by `lock`.
    private var stopping: Task<URL, any Error>?
    private let configuration: Configuration

    private var isArmed = false
    private var encoder: VTCompressionSession?
    private var encoderSize = CMVideoDimensions(width: 0, height: 0)
    private var wantsKeyFrame = true
    private var lastSubmitted = CMTime.invalid

    /// Compressed frames from before a swing, oldest first; always begins on a key frame
    private var kept: [CMSampleBuffer] = [] {
        didSet {
            if kept.isEmpty {
                keptTimes.removeAll(keepingCapacity: true)
                keptKeys.removeAll(keepingCapacity: true)
            }
        }
    }

    /// Each kept frame's time and whether it stands alone, beside `kept`
    private var keptTimes: [Double] = []
    private var keptKeys: [Bool] = []

    private var phase = Phase.idle
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var soundInput: AVAssetWriterInput?
    private var fileStart = CMTime.invalid
    /// Frames after this belong to the next swing, not the file being finished
    private var fileEnd = CMTime.invalid
    private var waitingVideo: [CMSampleBuffer] = []
    private var waitingSound: [CMSampleBuffer] = []
    private var statistics = Statistics()
    /// When the app's own sound was playing, and where the strike is kept anyway
    private var soundQuiet = AppSoundQuiet()
    /// A pass over what is waiting has been asked for and has not ended
    private var isWritingAskedFor = false
    /// Counts the files, so what a pass took for one is never put back for the next
    private var fileNumber = 0
    /// The time of the last frame written to the file, for the holes in it
    private var lastWritten = CMTime.invalid
    /// Frames a second the camera said it films at, with the newest frame
    private var saidFrameRate: Double = 0

    /// Everything handed to the file's writer once it has started is handed over on this queue,
    /// one thing at a time, and with the lock let go. The camera's callback and the encoder's only
    /// add to what is waiting: they never wait for the file.
    private let writing = DispatchQueue(label: "com.flushedgolf.recorder.writing", qos: .userInitiated)

    /// For tests: called on the writing queue before each frame goes to the file
    var beforeEachWrite: (@Sendable () -> Void)?

    /// The file's frame times are kept to this many parts of a second. A writer left to choose
    /// keeps them to 600, and at 240 frames a second (2.5 parts a frame) every frame's time was
    /// rounded: the steps in a saved file read 3.3 and 5.0 ms by turns where the camera's were
    /// 4.17, and a speed measured between two frames came out a fifth too fast or a sixth too slow.
    /// 240,000 holds 1/240, 1/120, 1/60 and 1/30 s exactly and any camera time to 2 millionths.
    static let frameTimeScale: CMTimeScale = 240_000

    /// Minimum free space to start a recording (50 MB)
    public static let minimumFreeDiskSpace: Int64 = 50 * 1024 * 1024

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    deinit {
        if let encoder { VTCompressionSessionInvalidate(encoder) }
    }

    // MARK: Arming

    /// Start keeping video. Frames given to `append` are ignored until this is called.
    public func arm() {
        lock.lock()
        isArmed = true
        wantsKeyFrame = true
        lock.unlock()
    }

    /// Stop keeping video and release the encoder. A recording in progress is not finished: call
    /// `stop()` first.
    public func disarm() {
        lock.lock()
        isArmed = false
        kept.removeAll()
        let old = encoder
        encoder = nil
        lock.unlock()
        if let old { VTCompressionSessionInvalidate(old) }
    }

    public var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return phase != .idle
    }

    public var currentStatistics: Statistics {
        lock.lock()
        defer { lock.unlock() }
        var result = statistics
        result.keptFrames = kept.count
        if let first = kept.first, let last = kept.last {
            result.keptSeconds = CMSampleBufferGetPresentationTimeStamp(last).seconds - CMSampleBufferGetPresentationTimeStamp(first).seconds
        }
        return result
    }

    // MARK: Video in

    /// Compress one camera frame. Returns at once; the frame is released as soon as the encoder has
    /// read it. Call from the camera's video callback for every frame.
    public func append(_ sampleBuffer: CMSampleBuffer, frameRate: Double) {
        guard let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)
        let size = CMVideoDimensions(width: Int32(CVPixelBufferGetWidth(image)), height: Int32(CVPixelBufferGetHeight(image)))

        lock.lock()
        guard isArmed else {
            lock.unlock()
            return
        }
        var session = encoder
        let sizeChanged = session != nil && (encoderSize.width != size.width || encoderSize.height != size.height)
        let needsEncoder = session == nil || sizeChanged
        let keyFrame = wantsKeyFrame || needsEncoder
        wantsKeyFrame = false
        lastSubmitted = time
        saidFrameRate = frameRate
        statistics.framesSubmitted += 1
        lock.unlock()

        if needsEncoder {
            if let session { VTCompressionSessionInvalidate(session) }
            session = makeEncoder(size: size, frameRate: frameRate)
            lock.lock()
            encoder = session
            encoderSize = size
            if sizeChanged { kept.removeAll() }
            lock.unlock()
        }
        guard let session else {
            lock.lock()
            statistics.encodeFailures += 1
            lock.unlock()
            return
        }

        let properties: CFDictionary? = keyFrame ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: image, presentationTimeStamp: time, duration: duration,
            frameProperties: properties, infoFlagsOut: nil
        ) { [weak self] status, flags, encoded in
            self?.encoded(status: status, wasDropped: flags.contains(.frameDropped), sample: encoded)
        }
        if status != noErr {
            lock.lock()
            statistics.encodeFailures += 1
            wantsKeyFrame = true
            lock.unlock()
        }
    }

    private func makeEncoder(size: CMVideoDimensions, frameRate: Double) -> VTCompressionSession? {
        let rate = frameRate > 0 ? frameRate : 240
        let pixels = Double(size.width) * Double(size.height)
        // Scale the reference (1080p, 240 fps) by the picture's size, and by the square root of
        // the rate: slower video needs more bits per frame, because more changes between frames.
        // Never lowered for heat (the owner, 29 Nov 2026: "I never want to reduce what we capture").
        let scale = (pixels / (1920 * 1080)) * (rate / 240).squareRoot()
        let bitRate = max(2_000_000, Int(Double(configuration.referenceBitRate) * scale))

        for (codec, name, profile) in [
            (kCMVideoCodecType_HEVC, "HEVC", kVTProfileLevel_HEVC_Main_AutoLevel),
            (kCMVideoCodecType_H264, "H.264", kVTProfileLevel_H264_High_AutoLevel)
        ] {
            var created: VTCompressionSession?
            let status = VTCompressionSessionCreate(
                allocator: nil, width: size.width, height: size.height, codecType: codec,
                encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil,
                outputCallback: nil, refcon: nil, compressionSessionOut: &created
            )
            guard status == noErr, let session = created else { continue }
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
            // Frames come out in the order they went in, so each can be written as it arrives
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: profile)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitRate as CFNumber)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: rate as CFNumber)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: configuration.keyFrameInterval as CFNumber)
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: max(1, Int((rate * configuration.keyFrameInterval).rounded())) as CFNumber)
            guard VTCompressionSessionPrepareToEncodeFrames(session) == noErr else {
                VTCompressionSessionInvalidate(session)
                continue
            }
            lock.lock()
            statistics.codec = name
            lock.unlock()
            return session
        }
        return nil
    }

    /// The encoder's answer for one frame, on the encoder's thread
    private func encoded(status: OSStatus, wasDropped: Bool, sample: CMSampleBuffer?) {
        lock.lock()
        defer { lock.unlock() }
        // An encoder that can't keep up leaves a frame out. The frames after it still follow from
        // the ones before, so nothing else is lost and no key frame is needed.
        if status == noErr, wasDropped || sample == nil {
            statistics.framesDropped += 1
            return
        }
        guard status == noErr, let sample, CMSampleBufferDataIsReady(sample) else {
            statistics.encodeFailures += 1
            // What follows a lost frame can't be shown until the next frame that stands alone
            wantsKeyFrame = true
            return
        }
        statistics.framesEncoded += 1
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        let belongsToFile: Bool = switch phase {
        case .idle, .closed: false
        case .starting, .writing: true
        case .finishing: !fileEnd.isValid || CMTimeCompare(time, fileEnd) <= 0
        }
        if belongsToFile {
            waitingVideo.append(sample)
            askForWriting()
        } else {
            keep(sample)
        }
    }

    /// Adds a compressed frame to the lead-in and lets go of what is too old. Call with the lock held.
    private func keep(_ sample: CMSampleBuffer) {
        let isKey = Self.isKeyFrame(sample)
        if kept.isEmpty, !isKey { return }
        kept.append(sample)
        keptTimes.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        keptKeys.append(isKey)
        let drop = Self.framesToDrop(times: keptTimes, isKeyFrame: keptKeys, leadIn: configuration.leadIn, keyFrameInterval: configuration.keyFrameInterval)
        guard drop > 0 else { return }
        if drop >= kept.count {
            kept.removeAll(keepingCapacity: true)
        } else {
            kept.removeFirst(drop)
            keptTimes.removeFirst(drop)
            keptKeys.removeFirst(drop)
        }
    }

    /// How many of the oldest kept frames can go. The kept video must begin on a key frame and
    /// reach back at least `leadIn` from the newest frame, so everything before the last key frame
    /// that is at least `leadIn` old is dropped. If no key frame has come for far too long, all of
    /// it goes and keeping starts again at the next one.
    static func framesToDrop(times: [Double], isKeyFrame: [Bool], leadIn: Double, keyFrameInterval: Double) -> Int {
        guard let newest = times.last, times.count == isKeyFrame.count else { return 0 }
        let cutoff = newest - leadIn
        var start = 0
        for index in times.indices where isKeyFrame[index] && times[index] <= cutoff {
            start = index
        }
        if start == 0, let first = times.first, newest - first > leadIn + 4 * max(keyFrameInterval, 0.1) {
            // The encoder has stopped sending key frames: don't let the lead-in grow without end
            return isKeyFrame.last == true ? times.count - 1 : times.count
        }
        return start
    }

    static func isKeyFrame(_ sample: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else { return true }
        return !((first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
    }

    // MARK: Sound in

    /// Hand a microphone buffer to the file being recorded. When no swing is being recorded,
    /// `otherwise` is called instead (to keep the sound for the next swing's lead-in), under the
    /// same lock `start` takes, so no buffer falls between the two.
    public func routeSound(_ sampleBuffer: CMSampleBuffer, otherwise keepForLater: (CMSampleBuffer) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        switch phase {
        case .idle:
            keepForLater(sampleBuffer)
        case .starting, .writing:
            guard soundInput != nil || phase == .starting else { return }
            waitingSound.append(sampleBuffer)
            askForWriting()
        case .finishing, .closed:
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if fileEnd.isValid, CMTimeCompare(time, fileEnd) > 0 {
                keepForLater(sampleBuffer)
            } else if soundInput != nil, phase == .finishing {
                waitingSound.append(sampleBuffer)
                askForWriting()
            }
        }
    }

    // MARK: The app's own sound

    /// The app made a sound from `start` to `end` (camera time, seconds, already padded for the
    /// speaker's delay and the room): silence the microphone there in any file written from now
    /// on. Cheap, and never waits for the file.
    public func keepSoundQuiet(from start: Double, to end: Double) {
        lock.lock()
        defer { lock.unlock() }
        soundQuiet.keepQuiet(from: start, to: end)
    }

    /// When the app's own sound is kept out of the files, and where the strike is kept
    public var currentSoundQuiet: AppSoundQuiet {
        lock.lock()
        defer { lock.unlock() }
        return soundQuiet
    }

    /// The sound that began at `start` (as given to `keepSoundQuiet`) ended at `end`
    public func endSoundQuiet(startedAt start: Double, at end: Double) {
        lock.lock()
        defer { lock.unlock() }
        soundQuiet.endQuiet(startedAt: start, at: end)
    }

    /// Keep the sound from `start` to `end` even if the app was speaking: the strike
    public func keepSound(from start: Double, to end: Double) {
        lock.lock()
        defer { lock.unlock() }
        soundQuiet.keepSound(from: start, to: end)
    }

    // MARK: Start and stop

    /// Begin a file with the kept lead-in; frames and sound from now on follow it.
    /// - Parameters:
    ///   - url: where to write the movie
    ///   - includesSound: write a sound track (false when there is no microphone)
    ///   - notBefore: the file need not reach back further than this camera time: it begins on the
    ///     last key frame at or before it. Nil for everything kept.
    ///   - soundBefore: given the time of the file's first frame, returns the sound kept from then
    ///     on. Called once, under the lock `routeSound` takes.
    public func start(
        to url: URL,
        includesSound: Bool,
        notBefore: CMTime? = nil,
        soundBefore: (CMTime) -> [CMSampleBuffer] = { _ in [] }
    ) throws {
        try Self.checkDiskSpace(at: url)

        lock.lock()
        guard phase == .idle else {
            lock.unlock()
            throw RecorderError.alreadyRecording
        }
        var firstIndex = 0
        if let notBefore, notBefore.isValid {
            let limit = notBefore.seconds
            for index in kept.indices where keptKeys[index] && keptTimes[index] <= limit {
                firstIndex = index
            }
        }
        guard firstIndex < kept.count, let format = CMSampleBufferGetFormatDescription(kept[firstIndex]) else {
            lock.unlock()
            throw RecorderError.nothingKept
        }
        let start = CMSampleBufferGetPresentationTimeStamp(kept[firstIndex])
        phase = .starting
        beginCounting(fileFrom: start)
        waitingVideo = Array(kept[firstIndex...])
        kept.removeAll()
        waitingSound = includesSound ? soundBefore(start) : []
        lock.unlock()

        do {
            try? FileManager.default.removeItem(at: url)
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

            // The video is already compressed: it is written as it is
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
            video.expectsMediaDataInRealTime = true
            video.mediaTimeScale = Self.frameTimeScale
            if configuration.writesPortrait {
                // Standard iPhone portrait: 90° clockwise. VideoOrientation.detect() reads this as
                // .landscapeRight, which is what a portrait recording is.
                let height = CGFloat(CMVideoFormatDescriptionGetDimensions(format).height)
                video.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
            }
            guard writer.canAdd(video) else { throw RecorderError.writerFailed(nil) }
            writer.add(video)

            var sound: AVAssetWriterInput?
            if includesSound {
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 128_000
                ])
                input.expectsMediaDataInRealTime = true
                if writer.canAdd(input) {
                    writer.add(input)
                    sound = input
                }
            }

            guard writer.startWriting() else { throw RecorderError.writerFailed(writer.error) }
            writer.startSession(atSourceTime: start)

            lock.lock()
            self.writer = writer
            videoInput = video
            soundInput = sound
            if sound == nil { waitingSound.removeAll() }
            phase = .writing
            // The lead-in goes to the file on the writing queue: the camera is not kept waiting
            askForWriting()
            lock.unlock()
        } catch {
            lock.lock()
            // The lead-in is spent; keeping starts again at the next frame that stands alone
            waitingVideo.removeAll()
            waitingSound.removeAll()
            phase = .idle
            wantsKeyFrame = true
            lock.unlock()
            throw error
        }
    }

    /// Finish the file. Frames already handed to `append` are in it; later ones start the next
    /// swing's lead-in. Called again while a stop is under way, it waits for that one and returns
    /// the same file.
    public func stop() async throws -> URL {
        let task: Task<URL, any Error> = lock.withLock {
            if let stopping { return stopping }
            let started = Task { try await self.finishFile() }
            stopping = started
            return started
        }
        let result = await task.result
        lock.withLock {
            if stopping == task { stopping = nil }
        }
        return try result.get()
    }

    private func finishFile() async throws -> URL {
        let session: VTCompressionSession? = beginFinishing()
        guard let writer = currentWriter() else { throw RecorderError.notRecording }

        // Everything handed to the encoder so far comes out before this returns
        if let session { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) }

        // Give the writer what is still waiting; it takes compressed frames quickly
        for _ in 0 ..< 300 {
            if await writeWaitingAndCheckEmpty() { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        await closeInputs()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }

        let failure: (any Error)? = writer.status == .completed ? nil : (writer.error ?? RecorderError.writerFailed(nil))
        let url = writer.outputURL
        reset()
        if let failure { throw RecorderError.writerFailed(failure) }
        return url
    }

    private func beginFinishing() -> VTCompressionSession? {
        lock.lock()
        defer { lock.unlock() }
        guard phase == .writing else { return nil }
        phase = .finishing
        fileEnd = lastSubmitted
        // The next swing's lead-in starts at once, on a frame that stands alone
        wantsKeyFrame = true
        return encoder
    }

    private func currentWriter() -> AVAssetWriter? {
        lock.lock()
        defer { lock.unlock() }
        return phase == .finishing ? writer : nil
    }

    /// One more pass over what is waiting, on the writing queue; true when nothing is left
    private func writeWaitingAndCheckEmpty() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            writing.async { [self] in
                writeWaiting()
                lock.lock()
                let isEmpty = waitingVideo.isEmpty && waitingSound.isEmpty
                lock.unlock()
                continuation.resume(returning: isEmpty)
            }
        }
    }

    /// Ends the file's picture and sound. On the writing queue, behind every pass already asked
    /// for, and nothing is handed to the writer after it: the phase says so before the inputs are
    /// finished.
    private func closeInputs() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writing.async { [self] in
                lock.lock()
                phase = .closed
                let video = videoInput
                let sound = soundInput
                waitingVideo.removeAll()
                waitingSound.removeAll()
                lock.unlock()
                video?.markAsFinished()
                sound?.markAsFinished()
                continuation.resume()
            }
        }
    }

    private func reset() {
        lock.lock()
        defer { lock.unlock() }
        writer = nil
        videoInput = nil
        soundInput = nil
        waitingVideo.removeAll()
        waitingSound.removeAll()
        fileStart = .invalid
        fileEnd = .invalid
        phase = .idle
    }

    private static func checkDiskSpace(at url: URL) throws {
        let directory = url.deletingLastPathComponent()
        if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
           let free = attributes[.systemFreeSize] as? Int64, free < minimumFreeDiskSpace {
            throw RecorderError.diskSpaceInsufficient
        }
    }
}

// MARK: - Writing the file

@available(iOS 18, macOS 15, *)
extension RollingSwingRecorder {
    /// What is waiting for the file, taken out from under the lock for one pass
    private struct Batch {
        let file: Int
        let video: [CMSampleBuffer]
        let sound: [CMSampleBuffer]
        let videoInput: AVAssetWriterInput
        let soundInput: AVAssetWriterInput?
        /// When the app's own sound was playing, as the pass began
        let quiet: AppSoundQuiet
        let fileStart: CMTime
        let isFinishing: Bool
        /// Sound is held back until the picture has reached it. The newest picture as the pass
        /// begins (the file's last, when it is finishing): a frame that comes during the pass is
        /// written by the next one.
        let lastPicture: CMTime
        /// Frames a second the camera says it films at
        let frameRate: Double
        /// The time of the last frame written before this pass
        let lastWritten: CMTime
    }

    /// What a pass did with its batch
    private struct Outcome {
        /// How many of the batch's frames and sound buffers were dealt with; the rest go back
        var videoDone = 0
        var soundDone = 0
        var framesWritten = 0
        var framesMissing = 0
        var longestGap: Double = 0
        var soundWritten = 0
        var soundLeftOut = 0
        var soundSilenced = 0
        /// The writer would take no more for now, or the next sound must wait for its picture
        var mustWait = false
        var lastWritten: CMTime
    }

    /// A new file's counts begin. Call with the lock held.
    private func beginCounting(fileFrom start: CMTime) {
        fileNumber += 1
        fileStart = start
        fileEnd = .invalid
        lastWritten = .invalid
        statistics.lastFileStart = start.seconds
        statistics.fileFrames = 0
        statistics.fileFramesMissing = 0
        statistics.fileLongestGap = 0
    }

    /// Asks for what is waiting to be handed to the file's writer, on the writing queue. Returns
    /// at once. Call with the lock held.
    private func askForWriting() {
        guard !isWritingAskedFor, phase == .writing || phase == .finishing else { return }
        isWritingAskedFor = true
        writing.async { [weak self] in self?.writeWaiting() }
    }

    /// Gives the writer the waiting frames and sound, earliest first, for as long as it will take
    /// them. Nothing is thrown away: what it won't take yet waits. Runs on the writing queue only.
    ///
    /// The lock is held to take what is waiting and to put back what was not taken, never while
    /// the writer is handed anything: that can take a tenth of a second for a lead-in, and the
    /// camera's callback needs the lock for every frame.
    private func writeWaiting() {
        while let batch = takeWaiting() {
            let outcome = hand(batch)
            guard putBack(batch, after: outcome) else { return }
        }
    }

    /// Everything that is waiting, for one pass; nil when there is nothing, or no file to take it
    private func takeWaiting() -> Batch? {
        lock.lock()
        defer { lock.unlock() }
        guard phase == .writing || phase == .finishing, let videoInput, !(waitingVideo.isEmpty && waitingSound.isEmpty) else {
            isWritingAskedFor = false
            return nil
        }
        let batch = Batch(
            file: fileNumber, video: waitingVideo, sound: waitingSound, videoInput: videoInput, soundInput: soundInput,
            quiet: soundQuiet, fileStart: fileStart, isFinishing: phase == .finishing, lastPicture: phase == .finishing ? fileEnd : lastSubmitted,
            frameRate: saidFrameRate, lastWritten: lastWritten
        )
        waitingVideo = []
        waitingSound = []
        return batch
    }

    /// Hands the batch to the writer, picture and sound in the order of their times. The lock is
    /// not held.
    private func hand(_ batch: Batch) -> Outcome {
        var outcome = Outcome(lastWritten: batch.lastWritten)
        while !outcome.mustWait, outcome.videoDone < batch.video.count || outcome.soundDone < batch.sound.count {
            let pictureIsNext: Bool = if outcome.soundDone >= batch.sound.count {
                true
            } else if outcome.videoDone >= batch.video.count {
                false
            } else {
                CMTimeCompare(
                    CMSampleBufferGetPresentationTimeStamp(batch.video[outcome.videoDone]),
                    CMSampleBufferGetPresentationTimeStamp(batch.sound[outcome.soundDone])
                ) <= 0
            }
            if pictureIsNext {
                writeFrame(of: batch, &outcome)
            } else {
                writeSound(of: batch, &outcome)
            }
        }
        return outcome
    }

    private func writeFrame(of batch: Batch, _ outcome: inout Outcome) {
        guard batch.videoInput.isReadyForMoreMediaData else {
            outcome.mustWait = true
            return
        }
        beforeEachWrite?()
        let frame = batch.video[outcome.videoDone]
        outcome.videoDone += 1
        guard batch.videoInput.append(frame) else { return }
        outcome.framesWritten += 1
        // A hole in the picture: the frames either side of it are further apart than the
        // camera's frames are
        let time = CMSampleBufferGetPresentationTimeStamp(frame)
        if outcome.lastWritten.isValid, batch.frameRate > 0 {
            let step = CMTimeGetSeconds(CMTimeSubtract(time, outcome.lastWritten))
            if step * batch.frameRate > 1.5 {
                outcome.framesMissing += Int((step * batch.frameRate).rounded()) - 1
                outcome.longestGap = max(outcome.longestGap, step)
            }
        }
        outcome.lastWritten = time
    }

    private func writeSound(of batch: Batch, _ outcome: inout Outcome) {
        guard let soundInput = batch.soundInput else {
            outcome.soundDone = batch.sound.count
            return
        }
        let sample = batch.sound[outcome.soundDone]
        let stamp = CMSampleBufferGetPresentationTimeStamp(sample)
        // Sound from before the first picture has no place in the file
        if CMTimeCompare(stamp, batch.fileStart) < 0 {
            outcome.soundDone += 1
            return
        }
        // Nor has sound stamped later than the last picture: the file would be longer than the
        // swing in it. (On 22 Nov 2026 the microphone's stamps ran ahead of the camera's, by up to
        // 19 s, and 4 s clips were saved 23 s long.) While the swing is being filmed such sound
        // waits for the picture to reach it; once the last picture is known, or when it is too
        // far ahead to be this swing's, it is left out.
        if batch.lastPicture.isValid, CMTimeCompare(stamp, batch.lastPicture) > 0 {
            let ahead = CMTimeGetSeconds(CMTimeSubtract(stamp, batch.lastPicture))
            guard batch.isFinishing || ahead > Self.longestWaitForThePicture else {
                outcome.mustWait = true
                return
            }
            outcome.soundLeftOut += 1
            outcome.soundDone += 1
            return
        }
        guard soundInput.isReadyForMoreMediaData else {
            outcome.mustWait = true
            return
        }
        // The app's own voice is silenced, sample by sample, and the buffer keeps its length and
        // time. One that can't be copied is left out rather than written with the voice in it.
        var toWrite = sample
        let rate = CMSampleBufferGetFormatDescription(sample)
            .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate } ?? 0
        let ranges = batch.quiet.silencedSamples(start: stamp.seconds, count: CMSampleBufferGetNumSamples(sample), rate: rate)
        if !ranges.isEmpty {
            guard let silenced = AppSoundQuiet.silenced(sample, ranges: ranges) else {
                outcome.soundLeftOut += 1
                outcome.soundDone += 1
                return
            }
            toWrite = silenced
            outcome.soundSilenced += 1
        }
        if soundInput.append(toWrite) { outcome.soundWritten += 1 }
        outcome.soundDone += 1
    }

    /// Counts what the pass did and puts back what it did not take, in front of what has come
    /// since. True when there is more to write at once: what came while the pass was writing.
    /// (What had to wait is tried again when the next frame or sound comes, and by `stop`.)
    private func putBack(_ batch: Batch, after outcome: Outcome) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        statistics.framesWritten += outcome.framesWritten
        statistics.soundBuffersWritten += outcome.soundWritten
        statistics.soundBuffersLeftOut += outcome.soundLeftOut
        statistics.soundBuffersSilenced += outcome.soundSilenced
        // Still the same file (a pass outlasts its file only when the file could not be started)
        let isSameFile = fileNumber == batch.file && (phase == .writing || phase == .finishing)
        if isSameFile {
            statistics.fileFrames += outcome.framesWritten
            statistics.fileFramesMissing += outcome.framesMissing
            statistics.fileLongestGap = max(statistics.fileLongestGap, outcome.longestGap)
            lastWritten = outcome.lastWritten
            if outcome.videoDone < batch.video.count { waitingVideo.insert(contentsOf: batch.video[outcome.videoDone...], at: 0) }
            if outcome.soundDone < batch.sound.count { waitingSound.insert(contentsOf: batch.sound[outcome.soundDone...], at: 0) }
        }
        let again = isSameFile && !outcome.mustWait && !(waitingVideo.isEmpty && waitingSound.isEmpty)
        if !again { isWritingAskedFor = false }
        return again
    }

    /// Sound stamped further ahead of the newest picture than this is not waited for, seconds
    private static let longestWaitForThePicture: TimeInterval = 1
}
