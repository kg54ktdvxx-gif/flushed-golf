import AVFoundation
import CoreImage
import FlushedGolfCore
import Foundation
import os
import Vision

// MARK: - CameraActor

@globalActor
actor CameraActor {
    static let shared = CameraActor()
}

// MARK: - PixelBufferPoolManager

/// Thread-safe pixel buffer pool manager for memory stability at 240fps
/// This prevents OOM crashes by reusing buffers instead of allocating new ones
final class PixelBufferPoolManager: @unchecked Sendable {
    static let shared = PixelBufferPoolManager()

    private var pool: CVPixelBufferPool?
    private var poolWidth: Int = 0
    private var poolHeight: Int = 0
    private let lock = NSLock()

    private init() {}

    /// Get a pixel buffer from the pool, creating the pool if needed
    func getBuffer(width: Int, height: Int, pixelFormat: OSType) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }

        // Create or recreate pool if dimensions changed
        if pool == nil || poolWidth != width || poolHeight != height {
            pool = nil // Release old pool

            let poolAttributes: [String: Any] = [
                kCVPixelBufferPoolMinimumBufferCountKey as String: 4
            ]

            let pixelBufferAttributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]

            var newPool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                poolAttributes as CFDictionary,
                pixelBufferAttributes as CFDictionary,
                &newPool
            )

            if status == kCVReturnSuccess {
                pool = newPool
                poolWidth = width
                poolHeight = height
                appDebug(.camera, "📹 HOTFIX: Created pixel buffer pool \(width)x\(height)")
            }
        }

        // Try to get buffer from pool
        var destPixelBuffer: CVPixelBuffer?
        if let pool {
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destPixelBuffer)
            if status != kCVReturnSuccess {
                destPixelBuffer = nil // Pool exhausted, fall back to allocation
            }
        }

        return destPixelBuffer
    }
}

// MARK: - CameraServiceError

enum CameraServiceError: Error {
    case deviceNotAvailable
    case configurationFailed
    case formatNotSupported
    case autoDetectNotConfigured
}

// MARK: - AutoDetectionDelegate

protocol AutoDetectionDelegate: AnyObject, Sendable {
    func autoDetectionDidStart(at timestamp: TimeInterval)
    func autoDetectionDidStop(at timestamp: TimeInterval, videoURL: URL?)
    func autoDetectionStateChanged(_ state: AutoDetectionUIState)
}

// MARK: - AutoDetectionUIState

/// UI-safe state for auto-detection
struct AutoDetectionUIState: Sendable {
    let isEnabled: Bool
    /// The golfer has settled over the ball (`LiveSwingWatcher.isOverTheBall`)
    let isInAddress: Bool
    let isRecording: Bool
    let isLowLight: Bool
    /// Stillness accumulated at address so far, seconds
    let addressStability: TimeInterval
    /// Stillness required to confirm address, seconds
    let requiredStability: TimeInterval

    var addressProgress: Double {
        guard requiredStability > 0 else { return 0 }
        return min(1.0, addressStability / requiredStability)
    }
}

// MARK: - CameraService

@CameraActor
final class CameraService: NSObject, @unchecked Sendable {
    let captureSession = AVCaptureSession()

    private let captureQueue = DispatchQueue(
        label: "com.flushedgolf.capture",
        qos: .userInitiated
    )

    private let videoDataQueue = DispatchQueue(
        label: "com.flushedgolf.videodata",
        qos: .userInteractive
    )

    private let audioDataQueue = DispatchQueue(
        label: "com.flushedgolf.audiodata",
        qos: .userInteractive
    )

    // AVFoundation components
    private var videoDevice: AVCaptureDevice?
    /// A camera is open (none on the simulator)
    var hasVideoDevice: Bool { videoDevice != nil }
    private var videoInput: AVCaptureDeviceInput?
    private var videoDataOutput: AVCaptureVideoDataOutput?

    // MARK: - Audio Impact Detection

    /// Audio data output for real-time impact detection
    private var audioDataOutput: AVCaptureAudioDataOutput?

    /// Audio impact detection service
    private var audioImpactService: (any AudioImpactService)?

    /// Whether audio impact detection is enabled
    private(set) var audioImpactDetectionEnabled = false

    /// Delegate for audio impact notifications
    private weak var _audioImpactDelegate: (any AudioImpactDelegate)?

    /// Most recent audio impact detection during current recording
    private(set) var lastAudioImpactDetection: AudioImpactDetection?

    // Recording state
    private(set) var isRecording = false

    // Quality State
    private var isLowLight = false
    private var lightCheckedAt: TimeInterval = -.infinity

    /// Configuration
    var selectedFrameRate: Double = 240 // Default to 240fps

    // MARK: - Live frames for the pose check

    /// Which frames get copied for the pose check, decided in the camera's callback. A copy is made
    /// only for a frame that will be looked at: every `stride`th, and only when the last look has
    /// finished, so looks reach the swing watcher one at a time and in order. (Until 20 Nov 2026 every frame was copied, 2 GB a
    /// second at 240 frames a second, and most copies were thrown away.)
    private struct AnalysisGate {
        var frame = 0
        var stride = 4
        var pending = 0
    }

    private nonisolated let analysisGate = OSAllocatedUnfairLock(initialState: AnalysisGate())

    /// The camera's frame rate, for the callback (which can't wait for the camera actor)
    private nonisolated let liveFrameRate = OSAllocatedUnfairLock(initialState: 240.0)

    /// Frames the camera dropped, by its stated reason. "OutOfBuffers" means the app is holding
    /// frames it should have handed back.
    private nonisolated let droppedFrames = OSAllocatedUnfairLock(initialState: [String: Int]())

    /// Looks at the picture each second: 6 before a session, when a look only feeds "are you in the
    /// picture?"; in one, few while the golfer waits and many while a swing may be under way
    /// (`sessionLooks`)
    private var looksPerSecond: Double = 6
    /// Eco Mode on a warm phone (since 29 Nov 2026): fewer looks while the golfer waits. Slowed, never
    /// stopped, and never during a swing: until 25 Dec 2026 it was a steady 30, then 20, and on
    /// the kept range sessions 20 missed swings when the looks came late.
    private var looksLessWhileWaiting = false
    /// The looks a second asked for now, for the film log
    nonisolated let looksNow = OSAllocatedUnfairLock(initialState: 6.0)

    /// The pose check's rate for the phone's heat, from the next look on
    func limitLooks(forHeat tier: ThermalAdaptationService.ThermalTier, slower: Bool) {
        looksLessWhileWaiting = slower && tier != .nominal
        if autoDetectEnabled { lookAsTheSwingNeeds() }
    }

    /// Looks a second in a session. `LiveSwingReplayTests` plays the range sessions at these rates.
    nonisolated static func sessionLooks(close: Bool, fewerWhileWaiting: Bool) -> Double {
        if close { return LiveSwingWatcher.LookRate.close }
        return fewerWhileWaiting ? LiveSwingWatcher.LookRate.waitingWarm : LiveSwingWatcher.LookRate.waiting
    }

    /// The rate the swing watcher wants after the look it has just had
    private func lookAsTheSwingNeeds() {
        let looks = Self.sessionLooks(close: watcher.wantsCloseLooks, fewerWhileWaiting: looksLessWhileWaiting)
        if looks != looksPerSecond { look(perSecond: looks) }
    }

    private func noteFrameRate(_ rate: Double) {
        liveFrameRate.withLock { $0 = rate }
        let looks = looksPerSecond
        looksNow.withLock { $0 = looks }
        // Whatever the camera's rate
        analysisGate.withLock { $0.stride = max(1, Int((rate / looks).rounded())) }
    }

    private func look(perSecond looks: Double) {
        looksPerSecond = looks
        noteFrameRate(liveFrameRate.withLock { $0 })
    }

    // MARK: - Auto-Detection

    /// Enable/disable auto-detection mode
    var autoDetectEnabled = false

    /// Auto-detection delegate for UI updates (actor-isolated)
    private weak var _autoDetectionDelegate: (any AutoDetectionDelegate)?

    /// Set the auto-detection delegate (actor-isolated setter)
    func setAutoDetectionDelegate(_ delegate: (any AutoDetectionDelegate)?) {
        _autoDetectionDelegate = delegate
    }

    /// Decides from the body in each frame when a swing has been made (`LiveSwingWatcher`)
    private(set) var watcher = LiveSwingWatcher(configuration: .camera)

    /// Vision request for live pose detection
    /// Finds the golfer in a live frame: one look serves the swing watcher and the screen
    private let poseService = VisionPose2DService(minConfidence: 0.3, maxConcurrency: 1)

    /// Receives the body found in each look (nil when nobody is in the picture) for the framing
    /// check, and whether a body was seen at all
    typealias BodyCallback = @Sendable (FrameKeypoints?, Bool, TimeInterval) async -> Void
    private var bodyCallback: BodyCallback?

    func setBodyCallback(_ callback: BodyCallback?) {
        bodyCallback = callback
    }

    /// Films each swing with the second and a half before it. It compresses frames as they
    /// arrive and holds none of the camera's own (`RollingSwingRecorder` says why).
    nonisolated let recorder = RollingSwingRecorder()

    /// The last 5 s of microphone sound, so a recording has the sound from before the swing as
    /// well as the picture (`PreRollAudioBuffer`); the recorder keeps about as much video
    let preRollAudioBuffer = PreRollAudioBuffer(duration: 5)

    /// Read from the audio callback, which can't wait for the camera actor: whether the live
    /// impact listener is on, so sound isn't copied for it when nothing listens
    private nonisolated let audioImpactListening = OSAllocatedUnfairLock(initialState: false)

    /// Whether the microphone's sound is in step with the camera's clock (`SoundInStep`). On
    /// 22 Nov 2026 its stamps ran 8.8% fast from the start of a session, and every swing was
    /// saved with its sound seconds late and its file too long. Sound that is out of step is
    /// left out of the swings, and the filming log says how far out it is.
    private nonisolated let soundStep = OSAllocatedUnfairLock(initialState: SoundInStep())

    /// The newest picture's stamp, and what the phone's own clock read when it arrived: together
    /// they say what time it is by the pictures. The sound is checked against that and not
    /// against the camera's clock object, which may be what is wrong.
    private nonisolated let newestPicture = OSAllocatedUnfairLock<(stamp: Double, arrived: Double)?>(initialState: nil)

    /// The clock the camera says it stamps by: used for the sound only until a picture has arrived
    private nonisolated let soundClock = OSAllocatedUnfairLock<CMClock?>(uncheckedState: nil)

    /// Video frames handed to the app since the camera was made. A session that is "ready" while
    /// this stands still is blind: on 20 Nov 2026 the owner's phone ran a session for 90 s with no
    /// frame arriving, and the app said nothing.
    private nonisolated let videoFramesDelivered = OSAllocatedUnfairLock(initialState: 0)

    /// How many video frames have reached the app's own analysis so far
    nonisolated var deliveredVideoFrames: Int { videoFramesDelivered.withLock { $0 } }

    /// The capture session as it stands, for the log: whether it runs, the camera's format and
    /// frame rate, and each output with its connections
    func diagnostics() -> String {
        var lines = ["running=\(captureSession.isRunning) interrupted=\(captureSession.isInterrupted) preset=\(captureSession.sessionPreset.rawValue) autoDetect=\(autoDetectEnabled) frames=\(deliveredVideoFrames)"]
        for input in captureSession.inputs {
            guard let device = (input as? AVCaptureDeviceInput)?.device else { continue }
            if device.hasMediaType(.video) {
                let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                let min = device.activeVideoMinFrameDuration, max = device.activeVideoMaxFrameDuration
                lines.append("video input \(device.localizedName): \(size.width)x\(size.height) frame duration \(min.value)/\(min.timescale) to \(max.value)/\(max.timescale) connected=\(device.isConnected) suspended=\(device.isSuspended)")
            } else {
                lines.append("input \(device.localizedName)")
            }
        }
        for output in captureSession.outputs {
            let connections = output.connections.map { "enabled=\($0.isEnabled) active=\($0.isActive)" }.joined(separator: "; ")
            lines.append("output \(type(of: output)): \(connections.isEmpty ? "no connections" : connections)")
        }
        lines.append(recorder.currentStatistics.description)
        let audio = AVAudioSession.sharedInstance()
        let route = audio.currentRoute
        lines.append(
            "phone's audio: \(Int(audio.sampleRate)) samples a second, in \(route.inputs.map(\.portType.rawValue).joined(separator: "+")), "
                + "out \(route.outputs.map(\.portType.rawValue).joined(separator: "+"))"
        )
        lines.append("sound " + soundStep.withLock { $0.summary }.description)
        let drops = droppedFrames.withLock { $0 }
        lines.append(drops.isEmpty ? "no frames dropped" : "frames dropped: " + drops.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
        return lines.joined(separator: "\n  ")
    }

    /// Camera time at which the downswing was seen
    private var swingStartTimestamp: TimeInterval?

    /// The follow-through has been seen for the recording in progress
    private var isSwingConfirmed = false
    /// The recorder would not start for the swing now being watched. It is followed to its end all
    /// the same: only then is it known to be a swing, and the golfer told that it wasn't saved
    /// (not at the strike, where the downswing was seen).
    private var recordingFailedToStart = false
    /// A stop of the recording is under way. The service is an actor, so while one stop waits for
    /// the file, the session's end could start a second, which finished the file again and could
    /// hand the same swing over twice (audit A6, 1 Dec 2026). Only the first goes ahead.
    private var isStoppingRecording = false

    #if DEBUG
        /// Development only: saved looks for a movie played by `FileCamera`
        private var fileLooks: [LiveSwingTrack.Look]?
    #endif

    /// For the film log: looks at the picture and looks with a body in them since the last note
    private var watchLooks = 0
    private var watchBodies = 0
    private var watchNotedAt: TimeInterval = 0
    private var slowestLook: Double = 0
    private var didNoteFirstLook = false
    private var didNoteLookError = false

    /// Auto-recording URL
    private var autoRecordingURL: URL?

    // MARK: - Frame Callback

    /// Type for frame callback - receives pixel buffer and timestamp
    typealias FrameCallback = @Sendable (CVPixelBuffer, TimeInterval) async -> Void

    /// Optional callback for external frame processing (e.g., hand signal detection)
    private var frameCallback: FrameCallback?

    /// Set a callback to receive video frames
    /// - Parameter callback: Async callback receiving pixel buffer and timestamp, or nil to remove
    func setFrameCallback(_ callback: FrameCallback?) {
        frameCallback = callback
        if callback != nil {
            appDebug(.camera, "📹 CameraService: Frame callback set")
        } else {
            appDebug(.camera, "📹 CameraService: Frame callback cleared")
        }
    }

    // MARK: - Streaming Support

    override nonisolated init() {
        super.init()
    }

    // MARK: - Audio Impact Detection Setup

    /// Set the audio impact delegate for receiving real-time impact notifications
    func setAudioImpactDelegate(_ delegate: (any AudioImpactDelegate)?) {
        _audioImpactDelegate = delegate
    }

    /// Enable audio-based impact detection during recording.
    ///
    /// - Throws: If audio data output cannot be configured
    func enableAudioImpactDetection() async throws {
        guard !audioImpactDetectionEnabled else { return }

        // Configure audio data output if not already done
        if audioDataOutput == nil {
            captureSession.beginConfiguration()
            defer { captureSession.commitConfiguration() }
            try setupAudioDataOutput()
        }

        // Initialize the audio impact service
        audioImpactService = try SpectralFluxImpactService(configuration: .default)
        audioImpactDetectionEnabled = true
        audioImpactListening.withLock { $0 = true }
        lastAudioImpactDetection = nil

        appDebug(.camera, "🎙️ CameraService: Audio impact detection enabled")
    }

    /// Disable audio-based impact detection
    func disableAudioImpactDetection() async {
        audioImpactDetectionEnabled = false
        audioImpactListening.withLock { $0 = false }

        // Reset the service
        if let service = audioImpactService as? SpectralFluxImpactService {
            await service.reset()
        }
        audioImpactService = nil
        lastAudioImpactDetection = nil

        appDebug(.camera, "🎙️ CameraService: Audio impact detection disabled")
    }

    /// The microphone's sound, for each swing's sound track and the live impact listener
    private func setupAudioDataOutput() throws {
        let audioOutput = AVCaptureAudioDataOutput()

        // Configure to receive sample buffers on our queue
        audioOutput.setSampleBufferDelegate(self, queue: audioDataQueue)

        if captureSession.canAddOutput(audioOutput) {
            captureSession.addOutput(audioOutput)
            appDebug(.camera, "🎙️ CameraService: Audio data output configured")
        } else {
            appDebug(.camera, "🎙️ CameraService: Cannot add audio data output")
            throw CameraServiceError.configurationFailed
        }

        self.audioDataOutput = audioOutput
    }

    /// Get the most confident audio impact detection from the current session.
    func getBestAudioImpact() -> AudioImpactDetection? {
        lastAudioImpactDetection
    }

    /// Clear audio impact detection state (call when starting new recording)
    func clearAudioImpactState() async {
        lastAudioImpactDetection = nil
        if let service = audioImpactService as? SpectralFluxImpactService {
            await service.reset()
        }
    }

    // MARK: - Configuration

    func configure() async throws {
        // Run on CameraActor - no need for GCD bridge
        appDebug(.camera, "📹 CameraService: configure() on actor")
        try setupSession()
        soundClock.withLockUnchecked { $0 = captureSession.synchronizationClock }
        appDebug(.camera, "📹 CameraService: setupSession() completed")
    }

    /// Get the actual frame rate being used (may differ from selected if fallback occurred)
    var currentFrameRate: Double {
        actualFrameRate
    }

    // MARK: - Thermal Frame Rate Adjustment

    /// Adjust the capture frame rate without rebuilding the entire session.
    ///
    /// Unlike `setFrameRate(_:)`, this method only changes the device's active
    /// frame duration, making it safe and fast enough to call in response to
    /// thermal state changes — even during recording.
    ///
    /// - Parameter frameRate: The target frame rate (will be clamped to device capabilities)
    /// - Returns: The actual frame rate applied (may differ if device doesn't support exact rate)
    @discardableResult
    func adjustCaptureFrameRate(_ frameRate: Double) -> Double {
        guard let device = videoDevice else {
            appDebug(.camera, "📹 CameraService: adjustCaptureFrameRate — no video device")
            return actualFrameRate
        }

        // Check if the current active format supports the requested rate
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        let supportedRate = ranges.first { range in
            range.minFrameRate <= frameRate && range.maxFrameRate >= frameRate
        }

        let targetRate: Double
        if supportedRate != nil {
            targetRate = frameRate
        } else {
            // Find the highest supported rate at or below the requested rate
            let maxSupported = ranges.map(\.maxFrameRate).max() ?? 30
            targetRate = min(frameRate, maxSupported)
            appDebug(.camera, "📹 CameraService: \(Int(frameRate))fps not supported in current format, using \(Int(targetRate))fps")
        }

        // Skip if already at this rate
        guard targetRate != actualFrameRate else { return actualFrameRate }

        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = CMTime(
                value: 1,
                timescale: CMTimeScale(targetRate)
            )
            device.activeVideoMaxFrameDuration = CMTime(
                value: 1,
                timescale: CMTimeScale(targetRate)
            )
            device.unlockForConfiguration()

            let previousRate = actualFrameRate
            actualFrameRate = targetRate
            selectedFrameRate = targetRate
            noteFrameRate(targetRate)

            appDebug(.camera, "📹 CameraService: Frame rate adjusted \(Int(previousRate))fps → \(Int(targetRate))fps (thermal)")
            // In the filming log too: on 22 Nov 2026 a session went from 240 to 120 part way
            // through and nothing said when or why
            FilmLog.note(
                "the camera now films at \(Int(targetRate)) frames a second (it was \(Int(previousRate))): "
                    + "the phone's heat is at \(ProcessInfo.processInfo.thermalState.rawValue) of 3"
            )
        } catch {
            appDebug(.camera, "📹 CameraService: Failed to adjust frame rate: \(error)")
        }

        return actualFrameRate
    }

    // MARK: - Capability Checks

    /// Returns a list of supported frame rates for the current back camera
    /// e.g. [240.0, 120.0, 60.0, 30.0]
    func getSupportedFrameRates() -> [Double] {
        // Use discovery session to find back camera
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            return []
        }

        var supported: Set<Double> = []

        for format in device.formats {
            let ranges = format.videoSupportedFrameRateRanges
            for range in ranges {
                if range.maxFrameRate >= 240 { supported.insert(240) }
                if range.maxFrameRate >= 120 { supported.insert(120) }
                if range.maxFrameRate >= 60 { supported.insert(60) }
                if range.maxFrameRate >= 30 { supported.insert(30) }
            }
        }

        return Array(supported).sorted(by: >)
    }

    /// Returns true if the device supports the roadmap target of 240fps
    var supportsHFR: Bool {
        getSupportedFrameRates().contains(240)
    }

    private func setupSession() throws {
        appDebug(.camera, "📹 CameraService: setupSession() starting")
        // Once only: adding the same camera twice fails
        guard videoInput == nil else { return }
        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }

        // Set up for high frame rate capture
        captureSession.sessionPreset = .inputPriority
        // The filming screen sets the phone's audio up once, for the microphone and the voice
        // together (`FilmAudio`). Left to itself the camera sets it up for recording, and the voice
        // then switched it to playback only, taking the microphone away from a running camera.
        captureSession.automaticallyConfiguresApplicationAudioSession = false

        try setupVideoInput()
        try setupAudioInput()
        // Frames reach the app from the start, so "are you in the picture?" works before a session.
        // There is no movie file output: nothing used it, and pairing one with the frame feed has a
        // history of starving the feed.
        try setupVideoDataOutput()
        if hasAudioInput {
            do {
                try setupAudioDataOutput()
            } catch {
                appWarning(.camera, "No sound output: swings record without sound: \(error.localizedDescription)")
            }
        }
    }

    private func setupAudioInput() throws {
        // Audio is required for device recording to work properly
        guard let audioDevice = AVCaptureDevice.default(for: .audio) else {
            appDebug(.camera, "📹 CameraService: No audio device available (continuing without audio)")
            return
        }

        do {
            let audioInput = try AVCaptureDeviceInput(device: audioDevice)
            if captureSession.canAddInput(audioInput) {
                captureSession.addInput(audioInput)
                appDebug(.camera, "📹 CameraService: Audio input configured")
            } else {
                appDebug(.camera, "📹 CameraService: Cannot add audio input (continuing without audio)")
            }
        } catch {
            // Don't fail if audio unavailable - just log and continue
            appDebug(.camera, "📹 CameraService: Audio input failed: \(error.localizedDescription)")
        }
    }

    private func setupVideoInput() throws {
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera,
            for: .video,
            position: .back
        ) else {
            throw CameraServiceError.deviceNotAvailable
        }

        // Find best available format with fallback
        guard let (format, frameRate) = findBestFormat(
            for: camera,
            preferredFrameRate: selectedFrameRate
        ) else {
            throw CameraServiceError.formatNotSupported
        }

        // Store actual frame rate being used
        actualFrameRate = frameRate
        noteFrameRate(frameRate)

        try camera.lockForConfiguration()
        camera.activeFormat = format
        camera.activeVideoMinFrameDuration = CMTime(
            value: 1,
            timescale: CMTimeScale(frameRate)
        )
        camera.activeVideoMaxFrameDuration = CMTime(
            value: 1,
            timescale: CMTimeScale(frameRate)
        )
        camera.unlockForConfiguration()

        appDebug(.camera, "📹 CameraService: Configured at \(Int(frameRate))fps")

        let input = try AVCaptureDeviceInput(device: camera)

        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        } else {
            throw CameraServiceError.configurationFailed
        }

        self.videoDevice = camera
        self.videoInput = input
    }

    // MARK: - Video Data Output (for Auto-Detection)

    private func setupVideoDataOutput() throws {
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        // The camera's own format: no conversion on the way in, and the encoder takes it as it is
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]

        // Use a separate queue for video data processing
        output.setSampleBufferDelegate(self, queue: videoDataQueue)

        if captureSession.canAddOutput(output) {
            captureSession.addOutput(output)
        } else {
            throw CameraServiceError.configurationFailed
        }

        // Keep raw sensor orientation (0°) for the pose check and the recorder.
        // RollingSwingRecorder stands the saved file upright with its track transform.
        if let connection = output.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0 // 0 = raw sensor
                appDebug(.camera, "📹 CameraService: Video data orientation locked to raw sensor (0°)")
            }
        }

        self.videoDataOutput = output
    }

    // MARK: - The app's own sound

    /// A host-clock time on the camera's clock: the newest picture's stamp, moved on by the time
    /// since it came (as the sound-in-step check reckons it)
    nonisolated func cameraTime(atHost host: Double) -> Double {
        Self.cameraTime(atHost: host, picture: newestPicture.withLock { $0 })
    }

    nonisolated static func cameraTime(atHost host: Double, picture: (stamp: Double, arrived: Double)?) -> Double {
        guard let picture else { return host }
        return picture.stamp + (host - picture.arrived)
    }

    /// For tests: a picture as the camera's callback notes it (its stamp, and when it arrived on
    /// the host clock)
    nonisolated func notePicture(stamp: Double, arrived: Double) {
        newestPicture.withLock { $0 = (stamp, arrived) }
    }

    /// The app began a sound (`AppSounds`): the microphone is silenced in the swings from then
    /// until it ends, at most a minute on. Returns the start on the camera's clock, which the end
    /// must be given back exactly: worked out again from a newer picture it would differ by the
    /// camera's arrival jitter, and the open window would never be closed (found in review, 28 Nov
    /// 2026: every clip within a minute of a prompt was silenced).
    nonisolated func appSoundBegan(atHost host: Double) -> Double {
        let start = cameraTime(atHost: host)
        recorder.keepSoundQuiet(from: start, to: start + 60)
        return start
    }

    /// The sound that began at `startedAt` (camera time, as `appSoundBegan` returned it) ended at
    /// `endedAtHost`: silenced to its end plus `padding` (the speaker's delay and the room's ring).
    /// Written in the film log, so a clip can be checked.
    nonisolated func appSoundEnded(_ what: String, startedAt start: Double, endedAtHost: Double, padding: Double) {
        let end = max(start, cameraTime(atHost: endedAtHost))
        recorder.endSoundQuiet(startedAt: start, at: end + padding)
        FilmLog.note(String(
            format: "app sound \"%@\" %.2f to %.2f s; kept out of the swings' sound to %.2f s", what, start, end, end + padding
        ))
    }

    // MARK: - Auto-Detection Control

    /// Enable auto-detection mode
    func enableAutoDetection() async throws {
        // The outputs were added when the camera was set up. From here every frame is compressed
        // and the last few seconds kept (`RollingSwingRecorder`), ready for a swing.
        recorder.arm()

        autoDetectEnabled = true
        recordingFailedToStart = false
        watcher.startSession()
        lookAsTheSwingNeeds()
        preRollAudioBuffer.clear()

        appDebug(.camera, "📹 CameraService: Auto-detection enabled")

        // Notify delegate
        notifyStateChange()
    }

    /// Whether the capture session has a microphone input (none when access was denied)
    private var hasAudioInput: Bool {
        captureSession.inputs.contains { ($0 as? AVCaptureDeviceInput)?.device.hasMediaType(.audio) == true }
    }

    /// Disable auto-detection mode
    func disableAutoDetection() {
        autoDetectEnabled = false
        look(perSecond: 6)
        // A swing still recording keeps the recorder until it is saved (triggerAutoStop)
        if !recorder.isRecording { recorder.disarm() }
        appDebug(.camera, "📹 CameraService: Auto-detection disabled")
        notifyStateChange()
    }

    /// True while an auto-detect recording (the AssetWriter path) is running.
    var isAutoRecording: Bool {
        recorder.isRecording
    }

    /// Ends a recording in progress now and hands the clip to the delegate exactly like a
    /// detected finish.
    func finishAutoRecording() async {
        if isSwingConfirmed {
            await triggerAutoStop()
        } else {
            // Stopped between the downswing and the follow-through: not a swing to keep
            await cancelAutoRecording(because: "the session ended before a follow-through")
            watcher.reset()
        }
    }

    /// Reset auto-detection state (after swing completes)
    func resetAutoDetection() async {
        watcher.reset()
        swingStartTimestamp = nil
        autoRecordingURL = nil
        notifyStateChange()
    }

    private func notifyStateChange() {
        let state = AutoDetectionUIState(
            isEnabled: autoDetectEnabled,
            isInAddress: watcher.isOverTheBall,
            isRecording: isRecording,
            isLowLight: isLowLight,
            addressStability: watcher.addressStability,
            requiredStability: watcher.requiredAddressStability
        )

        // Capture delegate while on CameraActor, then use on MainActor
        let delegate = _autoDetectionDelegate
        Task { @MainActor in
            delegate?.autoDetectionStateChanged(state)
        }
    }

    /// A downswing has been seen: start the file, reaching back to `from` (camera time, seconds)
    private func triggerAutoRecording(from: TimeInterval) async {
        guard !isRecording else {
            // The last swing is still being saved: this one can't be recorded, so don't wait on it
            watcher.reset()
            return
        }

        guard let documentsPath = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else {
            appError(.camera, "Auto-detect: Could not access documents directory")
            watcher.reset()
            return
        }

        let fileName = "auto_swing_\(Date().timeIntervalSince1970).mov"
        let fileURL = documentsPath.appendingPathComponent(fileName)
        autoRecordingURL = fileURL

        do {
            // The file begins with what was kept from before the swing and the sound that goes with it
            let soundKept = preRollAudioBuffer
            try recorder.start(
                to: fileURL,
                includesSound: audioDataOutput != nil,
                notBefore: CMTime(seconds: from, preferredTimescale: 600)
            ) { start in
                soundKept.flush(endingAfter: start)
            }
            isRecording = true
            appDebug(.camera, "📹 Auto-detect: recording started to \(fileURL.lastPathComponent)")
        } catch {
            appError(.camera, "Auto-detect: Failed to start recording: \(error.localizedDescription)")
            FilmLog.note("recording could not start: \(error.localizedDescription)\n  " + recorder.currentStatistics.description)
            autoRecordingURL = nil
            swingStartTimestamp = nil
            // The watcher goes on: its own time limits end this swing (`swingWithoutARecording`)
            recordingFailedToStart = true
        }
    }

    /// The end of a swing the recorder would not start for. Seen to its finish, the golfer is told
    /// that it wasn't saved; with no follow-through it was no swing, and nothing is said.
    private func swingWithoutARecording(wasASwing: Bool) {
        recordingFailedToStart = false
        guard wasASwing, autoDetectEnabled else { return }
        let delegate = _autoDetectionDelegate
        Task { @MainActor in
            delegate?.autoDetectionDidStop(at: Date().timeIntervalSince1970, videoURL: nil)
        }
    }

    /// The follow-through came, so it was a swing: tell the screen
    private func confirmAutoRecording() {
        guard isRecording, let startTime = swingStartTimestamp else { return }
        isSwingConfirmed = true
        let delegate = _autoDetectionDelegate
        Task { @MainActor in
            delegate?.autoDetectionDidStart(at: startTime)
        }
    }

    /// No follow-through, so it wasn't a swing. The screen was never told. The file is finished
    /// like any other and kept for a day, out of the library (`NotKeptRecordings`): until 22 Nov
    /// 2026 it was deleted here, and what was judged could never be looked at again.
    private func cancelAutoRecording(because reason: String = "no follow-through") async {
        guard isRecording, !isStoppingRecording else { return }
        isStoppingRecording = true
        defer { isStoppingRecording = false }
        let started = autoRecordingURL
        var kept: URL?
        var fault: String?
        do {
            kept = try NotKeptRecordings.keep(await recorder.stop())
            if kept == nil { fault = "the file could not be moved" }
        } catch RollingSwingRecorder.RecorderError.writerFailed(let error) {
            // What there is of the file cannot be played, and no swing will ever point to it
            if let started { try? FileManager.default.removeItem(at: started) }
            fault = "the file could not be finished" + (error.map { ": \($0.localizedDescription)" } ?? "")
        } catch {
            // The recorder was not recording after all: there is no file of this to deal with
            fault = error.localizedDescription
        }
        let statistics = recorder.currentStatistics.description
        isRecording = false
        isSwingConfirmed = false
        autoRecordingURL = nil
        swingStartTimestamp = nil
        if !autoDetectEnabled { recorder.disarm() }
        appDebug(.camera, "📹 Auto-detect: not a swing (\(reason))")
        if let kept {
            FilmLog.note("not a swing (\(reason)): kept for a day as \(NotKeptRecordings.folderName)/\(kept.lastPathComponent)\n  " + statistics)
        } else {
            FilmLog.note("not a swing (\(reason)): NOT kept, \(fault ?? "unknown")\n  " + statistics)
        }
    }

    private func triggerAutoStop() async {
        guard isRecording, !isStoppingRecording, let originalURL = autoRecordingURL else { return }
        isStoppingRecording = true
        defer { isStoppingRecording = false }

        var saved = true
        do {
            let outputURL = try await recorder.stop()
            appDebug(.camera, "📹 Auto-detect: recording saved to \(outputURL.lastPathComponent)")
        } catch {
            saved = false
            appError(.camera, "Auto-detect: Failed to finish recording: \(error.localizedDescription)")
        }
        FilmLog.note(
            "swing \(saved ? "saved" : "NOT saved"): \(originalURL.lastPathComponent)\n  " + recorder.currentStatistics.description
                + "\n  sound " + soundStep.withLock { $0.summary }.description
        )
        // The session ended while this swing was being saved
        if !autoDetectEnabled { recorder.disarm() }
        isRecording = false
        isSwingConfirmed = false
        appDebug(.camera, "📹 Auto-detect: Recording stopped")

        // Notify delegate - capture while on CameraActor
        let delegate = _autoDetectionDelegate
        let timestamp = Date().timeIntervalSince1970
        let videoURL = saved ? autoRecordingURL : nil
        Task { @MainActor in
            delegate?.autoDetectionDidStop(at: timestamp, videoURL: videoURL)
        }

        // Reset for next swing IMMEDIATELY to catch the next session
        appDebug(.camera, "📹 Auto-detect: Resetting for next shot...")
        await resetAutoDetection()
    }

    /// The actual frame rate being used (may differ from selected if fallback occurred)
    private(set) var actualFrameRate: Double = 240

    private func findFormat(
        for device: AVCaptureDevice,
        frameRate: Double
    ) -> AVCaptureDevice.Format? {
        let formats = device.formats

        return formats.first { format in
            let ranges = format.videoSupportedFrameRateRanges

            // Check if format supports the frame rate
            let supportsFrameRate = ranges.contains { range in
                range.minFrameRate <= frameRate && range.maxFrameRate >= frameRate
            }

            // Check if format is 1080p or higher
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let is1080pOrHigher = dimensions.height >= 1080

            return supportsFrameRate && is1080pOrHigher
        }
    }

    /// Find best available format with frame rate fallback
    /// Tries: 240fps → 120fps → 60fps → 30fps
    private func findBestFormat(
        for device: AVCaptureDevice,
        preferredFrameRate: Double
    ) -> (format: AVCaptureDevice.Format, frameRate: Double)? {
        let fallbackRates: [Double] = [240, 120, 60, 30]

        // Start from preferred rate and try lower rates
        let startIndex = fallbackRates.firstIndex { $0 <= preferredFrameRate } ?? 0
        let ratesToTry = Array(fallbackRates[startIndex...])

        for rate in ratesToTry {
            if let format = findFormat(for: device, frameRate: rate) {
                if rate != preferredFrameRate {
                    appDebug(.camera, "📹 CameraService: \(Int(preferredFrameRate))fps not supported, falling back to \(Int(rate))fps")
                }
                return (format, rate)
            }
        }

        return nil
    }

    // MARK: - Session Control

    nonisolated func startSession() {
        Task { @CameraActor in
            appDebug(.camera, "📹 CameraService: startSession() - isRunning: \(self.captureSession.isRunning)")
            if !self.captureSession.isRunning {
                self.captureSession.startRunning()
                appDebug(.camera, "📹 CameraService: Session started")
            }
        }
    }

    /// Starts the camera and returns once it is running
    func startAndWait() {
        if !captureSession.isRunning { captureSession.startRunning() }
    }

    /// Stops the camera and returns once it has stopped
    func stopAndWait() {
        if captureSession.isRunning { captureSession.stopRunning() }
    }

    nonisolated func stopSession() {
        Task { @CameraActor in
            if captureSession.isRunning {
                captureSession.stopRunning()
                appDebug(.camera, "📹 CameraService: Session stopped")
            }
        }
    }

    // MARK: - Camera Controls

    /// Set exposure bias for the camera
    /// - Parameter bias: Exposure compensation value (typically -2.0 to +2.0)
    func setExposure(bias: Float) async throws {
        guard let device = videoDevice else {
            throw CameraServiceError.deviceNotAvailable
        }

        // Clamp to device's supported range
        let clampedBias = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)

        try device.lockForConfiguration()
        device.setExposureTargetBias(clampedBias, completionHandler: nil)
        device.unlockForConfiguration()

        appDebug(.camera, "📹 CameraService: Exposure set to \(clampedBias)")
    }
}

// MARK: AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // Route audio sample buffers to the audio handler
        if output is AVCaptureAudioDataOutput {
            handleAudioSampleBuffer(sampleBuffer)
            return
        }
        handleVideo(sampleBuffer)
    }

    /// How a frame from this camera is stood upright, for Vision. One definition for the pose
    /// check here and the live club finder (`LiveClubFinder.cameraFrameOrientation`): on
    /// 22 Nov 2026 the two disagreed, and the club was looked for on a picture lying on its side.
    nonisolated static let frameOrientation = LiveClubFinder.cameraFrameOrientation.toCGImagePropertyOrientation

    /// One video frame, from the camera (or, in a development run, from a file: `FileCamera`)
    nonisolated func handleVideo(_ sampleBuffer: CMSampleBuffer) {
        videoFramesDelivered.withLock { $0 += 1 }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        if stamp.isFinite {
            let arrived = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            newestPicture.withLock { $0 = (stamp, arrived) }
        }

        // Every frame goes to the recorder, which compresses it and hands it straight back.
        // Nothing here may hold a camera frame past this call: the camera lends them from a pool
        // and can stop when they don't come back (Apple TN2445).
        recorder.append(sampleBuffer, frameRate: liveFrameRate.withLock { $0 })

        // A few frames a second also go to the pose check, as copies the app owns
        let wanted = analysisGate.withLock { gate -> Bool in
            gate.frame += 1
            guard gate.frame % gate.stride == 0, gate.pending < 1 else { return false }
            gate.pending += 1
            return true
        }
        guard wanted else { return }

        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            analysisGate.withLock { $0.pending -= 1 }
            return
        }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        let copy = copyPixelBuffer(pixelBuffer)
        CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
        guard let copiedPixelBuffer = copy else {
            analysisGate.withLock { $0.pending -= 1 }
            return
        }

        Task { @CameraActor in
            defer { self.analysisGate.withLock { $0.pending -= 1 } }

            // One look for the golfer, for the swing watcher and the screen alike. The camera's
            // frame lies as the sensor delivers it; `frameOrientation` stands it up (an upright
            // phone, back camera), as the analysis does for an upright recording.
            let lookBegan = ContinuousClock.now
            var body: LiveBody
            #if DEBUG
                // The simulator can't run the pose check: there, a movie played by `FileCamera`
                // brings the looks saved for it
                if let looks = fileLooks {
                    body = LiveBody(pose: LiveSwingTrack.look(at: timestamp, in: looks)?.pose, keypoints: nil)
                } else {
                    body = await poseService.lookAtBody(in: copiedPixelBuffer, orientation: Self.frameOrientation, timestamp: timestamp)
                }
            #else
                body = await poseService.lookAtBody(in: copiedPixelBuffer, orientation: Self.frameOrientation, timestamp: timestamp)
            #endif
            let lookTook = ContinuousClock.now - lookBegan
            let lookMilliseconds = Double(lookTook.components.seconds) * 1000 + Double(lookTook.components.attoseconds) / 1e15
            slowestLook = max(slowestLook, lookMilliseconds)
            if let failure = body.failure, !didNoteLookError {
                didNoteLookError = true
                FilmLog.note("the pose check failed: \(failure)")
            }
            if !didNoteFirstLook {
                didNoteFirstLook = true
                FilmLog.note("first look at the picture took \(Int(lookMilliseconds)) ms; body seen: \(body.pose != nil)")
            }
            if let bodyCallback {
                await bodyCallback(body.keypoints, body.pose != nil || body.keypoints != nil, timestamp)
            }

            // MARK: Frame Callback (for hand signal detection, etc.)

            if let callback = frameCallback {
                await callback(copiedPixelBuffer, timestamp)
            }

            // MARK: Light Condition Monitor (every ~0.5s)

            // By the clock, not by counting looks: their rate changes
            if abs(timestamp - lightCheckedAt) >= 0.5 {
                lightCheckedAt = timestamp
                if let device = videoDevice {
                    // ISO > 800 is generally grainy on iPhone small sensors
                    // Max ISO is usually ~3000-4000
                    let isDark = device.iso > 1200
                    if isDark != isLowLight {
                        isLowLight = isDark
                        notifyStateChange() // Notify UI of change
                    }
                }
            }

            // MARK: Auto-Detection (pose-based swing detection)

            guard autoDetectEnabled else { return }

            let pose = body.pose

            // Every five seconds of a session, what the watcher has had to go on: read off the
            // phone afterwards, it says whether a swing could have been seen
            watchLooks += 1
            if pose != nil { watchBodies += 1 }
            if watchNotedAt == 0 { watchNotedAt = timestamp }
            if timestamp - watchNotedAt >= 5 {
                if watchLooks > 1 {
                    let height = watcher.lastHandsHeight.map { String(format: "%.2f", $0) } ?? "unknown"
                    FilmLog.note("watching: \(watchLooks) looks in 5 s, body seen in \(watchBodies), slowest \(Int(slowestLook)) ms, hands at \(height), at address \(watcher.isInAddress), over the ball \(watcher.isOverTheBall)")
                }
                watchNotedAt = timestamp
                watchLooks = 0
                watchBodies = 0
                slowestLook = 0
            }

            // A frame with no body still counts: a recording ends on time if the golfer leaves the picture
            let was = (inAddress: watcher.isInAddress, overTheBall: watcher.isOverTheBall)
            let event = watcher.frame(pose: pose, timestamp: timestamp)
            lookAsTheSwingNeeds()
            // Low and quiet is told too: the ticks felt at address go by it
            if (watcher.isInAddress, watcher.isOverTheBall) != was { notifyStateChange() }
            switch event {
            case .nothing:
                break
            case let .started(from):
                appDebug(.camera, "📹 Auto-detect: downswing seen at \(String(format: "%.3f", timestamp)) s, file from \(String(format: "%.3f", from)) s")
                FilmLog.note("downswing seen at \(String(format: "%.2f", timestamp)) s; file from \(String(format: "%.2f", from)) s")
                // The strike comes within a quarter of a second or so: its sound is kept even if
                // the app was speaking then (users' feedback, 28 Nov 2026)
                recorder.keepSound(from: timestamp - 0.1, to: timestamp + 0.7)
                swingStartTimestamp = timestamp
                await triggerAutoRecording(from: from)
            case .confirmed:
                FilmLog.note("follow-through seen: a swing")
                confirmAutoRecording()
            case .cancelled where recordingFailedToStart:
                swingWithoutARecording(wasASwing: false)
            case .finished where recordingFailedToStart:
                swingWithoutARecording(wasASwing: true)
            case .cancelled:
                await cancelAutoRecording()
            case .finished:
                appDebug(.camera, "📹 Auto-detect: swing finished")
                await triggerAutoStop()
            }
        }
    }

    // MARK: - Pixel buffer copy

    /// A copy of a camera frame in memory the app owns, from a pool so buffers are reused
    private nonisolated func copyPixelBuffer(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let pixelFormat = CVPixelBufferGetPixelFormatType(source)

        // HOTFIX: Try to get buffer from pool first for memory efficiency
        var destPixelBuffer = PixelBufferPoolManager.shared.getBuffer(
            width: width,
            height: height,
            pixelFormat: pixelFormat
        )

        // Fall back to direct allocation if pool unavailable
        if destPixelBuffer == nil {
            let status = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                pixelFormat,
                nil,
                &destPixelBuffer
            )

            guard status == kCVReturnSuccess else {
                appDebug(.camera, "📹 HOTFIX: CVPixelBufferCreate failed - memory pressure likely")
                return nil
            }
        }

        guard let dest = destPixelBuffer else {
            return nil
        }

        // The copy must say what its numbers mean (the colour matrix, the range): a 4:2:0 picture
        // without those can't be read. The pose check could not be set up on such a copy in the
        // simulator (20 Nov 2026).
        if let attachments = CVBufferCopyAttachments(source, .shouldPropagate) {
            CVBufferSetAttachments(dest, attachments, .shouldPropagate)
        }

        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }

        // Copy each plane (handles both planar YCbCr and interleaved BGRA)
        let planeCount = CVPixelBufferGetPlaneCount(source)
        if planeCount > 0 {
            for plane in 0 ..< planeCount {
                guard let srcAddr = CVPixelBufferGetBaseAddressOfPlane(source, plane),
                      let dstAddr = CVPixelBufferGetBaseAddressOfPlane(dest, plane) else {
                    return nil // Fail-fast: don't produce corrupted buffer
                }
                let srcStride = CVPixelBufferGetBytesPerRowOfPlane(source, plane)
                let dstStride = CVPixelBufferGetBytesPerRowOfPlane(dest, plane)
                let planeHeight = CVPixelBufferGetHeightOfPlane(source, plane)
                let copyBytes = min(srcStride, dstStride)
                for row in 0 ..< planeHeight {
                    memcpy(
                        dstAddr.advanced(by: row * dstStride),
                        srcAddr.advanced(by: row * srcStride),
                        copyBytes
                    )
                }
            }
        } else {
            // Non-planar format (e.g. BGRA) — row-by-row copy with stride handling
            guard let srcAddr = CVPixelBufferGetBaseAddress(source),
                  let dstAddr = CVPixelBufferGetBaseAddress(dest) else {
                return nil
            }
            let srcStride = CVPixelBufferGetBytesPerRow(source)
            let dstStride = CVPixelBufferGetBytesPerRow(dest)
            let copyBytes = min(srcStride, dstStride)
            for row in 0 ..< height {
                memcpy(
                    dstAddr.advanced(by: row * dstStride),
                    srcAddr.advanced(by: row * srcStride),
                    copyBytes
                )
            }
        }

        return dest
    }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didDrop sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // The camera says why it dropped a frame; "OutOfBuffers" means frames are being held
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil) as? String ?? "unknown"
        droppedFrames.withLock { $0[reason, default: 0] += 1 }
    }
}

// MARK: AVCaptureAudioDataOutputSampleBufferDelegate

extension CameraService: AVCaptureAudioDataOutputSampleBufferDelegate {
    /// Process audio sample buffers for impact detection.
    ///
    /// This method is called when audio samples arrive from `AVCaptureAudioDataOutput`.
    /// Note: The `captureOutput(_:didOutput:from:)` method above handles video.
    /// We differentiate by checking the output type.
    nonisolated func handleAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        // Sound stamped out of step with the camera's clock has no place in a swing: not in the
        // file being recorded, not in the next one's lead-in, and not as a strike to listen for
        // What time it is by the pictures: the newest one's stamp and how long ago it arrived
        let byThePictures = newestPicture.withLock { $0 }.map { picture in
            picture.stamp + (CMClockGetTime(CMClockGetHostTimeClock()).seconds - picture.arrived)
        }
        let said = CMSampleBufferGetFormatDescription(sampleBuffer)
            .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mSampleRate } ?? 0
        let start = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let length = CMSampleBufferGetDuration(sampleBuffer).seconds
        let samples = CMSampleBufferGetNumSamples(sampleBuffer)
        let now = byThePictures ?? CMClockGetTime(soundClock.withLockUnchecked { $0 } ?? CMClockGetHostTimeClock()).seconds
        let step = soundStep.withLock { check -> (taken: Bool, changed: Bool, summary: SoundInStep.Summary) in
            let was = check.summary.inStep
            let taken = check.take(start: start, length: length, samples: samples, saidRate: said, clock: now)
            return (taken, check.summary.inStep != was, check.summary)
        }
        if step.changed {
            let consequence = step.summary.inStep ? "" : "\n  it is left out of the swings until it is in step again"
            FilmLog.note("sound " + step.summary.description + consequence)
        }
        guard step.taken else { return }

        // While a swing records, its sound goes to the file; otherwise it is kept for the next
        // swing's lead-in. One call decides, so no buffer falls between the two.
        let soundKept = preRollAudioBuffer
        recorder.routeSound(sampleBuffer) { soundKept.append($0) }

        guard audioImpactListening.withLock({ $0 }) else { return }

        // Extract audio data synchronously BEFORE entering the Task
        // to avoid Swift 6.2 data race issues with non-Sendable CMSampleBuffer
        guard let extractedData = ExtractedAudioData.extract(from: sampleBuffer) else {
            return
        }

        Task { @CameraActor in
            guard audioImpactDetectionEnabled,
                  let service = audioImpactService else {
                return
            }

            // Process the extracted audio data for impact detection
            if let detection = await service.processExtractedAudio(extractedData) {
                // Store the detection
                // Only keep highest confidence detection during a recording session
                if let existing = lastAudioImpactDetection {
                    if detection.confidence > existing.confidence {
                        lastAudioImpactDetection = detection
                        notifyAudioImpact(detection)
                    }
                } else {
                    lastAudioImpactDetection = detection
                    notifyAudioImpact(detection)
                }
            }
        }
    }

    /// Notify delegate of audio impact detection
    private func notifyAudioImpact(_ detection: AudioImpactDetection) {
        let delegate = _audioImpactDelegate
        Task { @MainActor in
            delegate?.audioImpactDetected(detection)
        }

        appDebug(.camera, "🎙️ Impact detected at \(CMTimeGetSeconds(detection.timestamp))s, " +
            "confidence: \(String(format: "%.2f", detection.confidence)), " +
            "peak: \(Int(detection.peakFrequency))Hz")
    }
}

// MARK: - FileCamera (development only)

#if DEBUG
    /// Development only (`--film-from <movie>` with `--fake-camera`): plays a movie file once into the
    /// camera service as if its frames came from the camera, so the whole of filming
    /// (the recorder, the swing watcher, saving, analysis, the replay) can be run where there is no
    /// camera. The movie is one filmed upright on a phone, kept outside the app and outside git.
    final class FileCamera: @unchecked Sendable {
        private let url: URL
        /// 1 plays at the movie's own speed; less is slower, for a simulator that can't keep up.
        /// The frames' own times are kept, so what watches them sees the same swing either way.
        private let speed: Double
        private let camera: CameraService
        private var task: Task<Void, Never>?

        init(url: URL, speed: Double, camera: CameraService) {
            self.url = url
            self.speed = max(0.05, speed)
            self.camera = camera
        }

        func start() {
            let url = url
            let speed = speed
            let camera = camera
            task = Task.detached(priority: .userInitiated) {
                let asset = AVURLAsset(url: url)
                guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
                    FilmLog.note("from file: no video in \(url.lastPathComponent)")
                    return
                }
                FilmLog.note("from file: playing \(url.lastPathComponent) at \(speed) of its speed")
                let rate = Double((try? await track.load(.nominalFrameRate)) ?? 240)
                await camera.noteFileFrameRate(rate)
                let clock = ContinuousClock()
                let began = clock.now
                guard let reader = try? AVAssetReader(asset: asset) else { return }
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ])
                reader.add(output)
                guard reader.startReading() else { return }
                // Once through: one movie, one swing
                while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
                    let time = CMSampleBufferGetPresentationTimeStamp(sample)
                    try? await clock.sleep(until: began + .seconds(time.seconds / speed))
                    camera.handleVideo(sample)
                }
                FilmLog.note("from file: \(url.lastPathComponent) played")
            }
        }

        func stop() {
            task?.cancel()
            task = nil
        }
    }

    extension CameraService {
        func noteFileFrameRate(_ rate: Double) {
            actualFrameRate = rate
            noteFrameRate(rate)
        }

        /// The looks saved for the movie being played (`LiveSwingTrack`), used in place of the
        /// pose check
        func useFileLooks(_ looks: [LiveSwingTrack.Look]) {
            fileLooks = looks
            FilmLog.note("from file: \(looks.count) saved looks stand in for the pose check")
        }
    }
#endif
