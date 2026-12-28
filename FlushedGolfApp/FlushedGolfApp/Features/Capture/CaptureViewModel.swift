@preconcurrency import AVFoundation
import FlushedGolfCore
import Foundation
import SwiftData
import UIKit

@MainActor
@Observable
final class CaptureViewModel: AutoDetectionDelegate {
    /// Tracked auto-dismiss task (cancelled in deinit to prevent stale writes)
    private var successDismissTask: Task<Void, Never>?

    /// Camera angle (user-selected from chooser)
    var selectedCameraAngle: DetectedCameraView = .unknown

    // State
    var isRecording = false
    var recordingDuration: TimeInterval = 0
    var showingImportPicker = false
    var showingSettings = false
    var error: String?
    var captureSession: AVCaptureSession?
    var successMessage: String?
    /// Swings filmed hands-free that could not be saved: Film says each aloud and shows it
    private(set) var swingsNotSaved = 0
    var lastProcessedSwing: RecordedSwing?

    // MARK: - Club Selection

    /// Selected club category (MUST be set before recording)
    var selectedClubCategory: SimplifiedClubCategory? {
        didSet {
            // Persist last selected club
            if let category = selectedClubCategory {
                UserDefaults.standard.set(category.rawValue, forKey: "lastSelectedClubCategory")
            }
        }
    }

    /// Whether club selection is required before recording can start
    var showClubSelectionRequired = false

    /// Load last selected club category from UserDefaults
    private func loadLastSelectedClub() {
        if let savedCategory = UserDefaults.standard.string(forKey: "lastSelectedClubCategory"),
           let category = SimplifiedClubCategory(rawValue: savedCategory) {
            selectedClubCategory = category
        } else {
            // Default to Driver (most common first shot)
            selectedClubCategory = .driver
        }
    }

    // MARK: - Trigger Mode

    /// How recording is triggered
    enum TriggerMode: String, CaseIterable {
        case autoDetect = "Auto Detect" // Pose-based swing detection (default)
        case manual = "Manual" // Button press
    }

    /// Default to auto-detect: hands-free range session workflow.
    /// The old "silent recording" HOTFIX was about auto-TRIM (now disabled at CameraService:869),
    /// not auto-detect itself. Auto-detect re-arms correctly after each swing.
    var triggerMode: TriggerMode = .autoDetect {
        didSet {
            appDebug(.camera, "📹 ViewModel: Trigger mode changed to \(triggerMode.rawValue)")
            Task {
                await updateTriggerMode()
            }
        }
    }

    /// Audio feedback service
    private let audioService = AudioFeedbackService()

    // MARK: - Live Pose Overlay

    /// Whether live pose overlay is enabled
    var showPoseOverlay = false {
        didSet {
            Task {
                if showPoseOverlay {
                    await startPoseScanning()
                } else {
                    await stopPoseScanning()
                }
            }
        }
    }

    /// Current pose keypoints for live overlay
    var currentPoseKeypoints: FrameKeypoints?

    /// The camera has found nobody in the picture for a few seconds (`GolferSight`)
    private(set) var golferOutOfSight = false
    private var sight = GolferSight()

    /// Whether pose scanning is active
    private var isPoseScanning = false

    // MARK: - The live club (for a TV's plane line)

    /// Whether the club is looked for on the live picture. On only for the plane line a TV shows
    /// while the golfer is at address (`PracticeView.syncTV`).
    var showClubOverlay = false {
        didSet {
            Task {
                if showClubOverlay {
                    await startClubScanning()
                } else {
                    await stopClubScanning()
                }
            }
        }
    }

    /// What the newest live frame gave: the detector's own club head in the upright picture, or
    /// no head (`LiveClubFinder`). Nil while the club is not being looked for.
    var liveClubReading: LiveClubFinder.Reading?

    /// The club detector for the live picture
    private var clubService: ClubDetectionService?

    /// Counts the live frames looked at
    private var liveClubFrameIndex: Int = 0

    /// Whether club scanning is active
    private var isClubScanning = false

    // MARK: - Auto-Detection State

    /// Whether auto-detection mode is enabled
    var autoDetectEnabled = false {
        didSet {
            Task {
                if autoDetectEnabled {
                    await enableAutoDetection()
                } else {
                    await disableAutoDetection()
                }
            }
        }
    }

    /// Auto-detection UI state
    var autoDetectState: AutoDetectionUIState?

    /// Tracks the last haptic milestone fired during address detection progress (0.25, 0.50, 0.75, 1.0)
    private var lastHapticMilestone: Double = 0

    /// Pre-prepared haptic generators for address detection progress feedback
    private let selectionFeedback = UISelectionFeedbackGenerator()
    private let notificationFeedback = UINotificationFeedbackGenerator()

    /// Whether golfer is in address position (ready to swing)
    var isInAddressPosition: Bool {
        autoDetectState?.isInAddress ?? false
    }

    /// Progress toward detecting address position (0-1)
    var addressDetectionProgress: Double {
        autoDetectState?.addressProgress ?? 0
    }

    // Recording state
    private var recordingURL: URL?
    private var recordingTimer: Timer?

    // Dependencies
    private let cameraService: CameraService
    private let metadataExtractor: MetadataExtractor
    private let thumbnailGenerator: ThumbnailGenerator
    private let modelContext: ModelContext
    private let services: any ServiceContainerProtocol

    /// Thermal observer ID for cleanup
    private var thermalObserverId: UUID?

    init(
        cameraService: CameraService,
        metadataExtractor: MetadataExtractor,
        thumbnailGenerator: ThumbnailGenerator,
        modelContext: ModelContext,
        services: any ServiceContainerProtocol
    ) {
        self.cameraService = cameraService
        self.metadataExtractor = metadataExtractor
        self.thumbnailGenerator = thumbnailGenerator
        self.modelContext = modelContext
        self.services = services

        // Note: Auto-detection delegate is set in startCamera() to ensure proper ordering

        // Load last selected club category
        loadLastSelectedClub()

        // Set up memory pressure handling
        setupMemoryPressureHandling()

        // Set up thermal adaptation handling
        setupThermalAdaptation()
    }

    deinit {
        // Swift 6: deinit is nonisolated, cannot access @MainActor properties.
        // Use cleanup() from SwiftUI .onDisappear instead.
        appDebug(.camera, "CaptureViewModel deinit")
    }

    /// Clean up all active resources. Must be called from SwiftUI .onDisappear
    /// instead of deinit, because Swift 6 deinit is nonisolated and cannot safely
    /// access @MainActor properties (will crash if deallocated on a background thread).
    func cleanup() {
        // Cancel tracked tasks
        successDismissTask?.cancel()
        if AppSounds.camera === cameraService { AppSounds.camera = nil }
        #if DEBUG
            fileCamera?.stop()
            fileCamera = nil
        #endif

        // Invalidate timers to prevent retain cycles
        recordingTimer?.invalidate()
        recordingTimer = nil

        // Remove memory pressure observer
        MemoryPressureHandler.shared.removeObserver(self)

        // Remove thermal adaptation observer
        if let observerId = thermalObserverId {
            let thermalService = ThermalAdaptationService.shared
            Task {
                await thermalService.removeObserver(id: observerId)
            }
        }

        AppLog.ui.debug("CaptureViewModel: cleanup - cleaned up")
    }

    // MARK: - Memory Pressure Handling

    /// Current memory pressure level
    private(set) var memoryPressureLevel: MemoryPressureHandler.PressureLevel = .normal

    /// Current thermal adaptation tier (for UI display)
    private(set) var thermalTier: ThermalAdaptationService.ThermalTier = .nominal

    /// Swings being analysed now, for the film log's heat lines
    private(set) var analysesRunning = 0

    /// The pose check's looks a second now, for the film log's heat lines
    var looksPerSecond: Double { cameraService.looksNow.withLock { $0 } }

    /// The rate the camera films at now: lowered with the phone's heat and raised again as it
    /// cools (`applyHeat`). Film says each change aloud during a session (the owner, 25 Nov 2026).
    private(set) var filmingFrameRate: Double = ThermalAdaptationService.ThermalTier.nominal.recommendedFrameRate

    /// Whether the frame rate has been thermally reduced below the user's preferred rate
    var isThermallyThrottled: Bool {
        thermalTier != .nominal
    }

    private func setupMemoryPressureHandling() {
        MemoryPressureHandler.shared.addObserver(self) { [weak self] level in
            Task { @MainActor in
                await self?.handleMemoryPressure(level)
            }
        }
    }

    /// Memory is short: the live club finder is given fewer frames. Nothing the golfer needs is
    /// switched off.
    ///
    /// Until 22 Nov 2026 "critical" (and heat at "serious") switched the body keypoints off, and
    /// only setting the screen up again switched them on: for the rest of the session the
    /// framing check read as nobody in the picture and the TV's plane line had no hands to be
    /// taken from. It saved nothing: the look that finds the body runs anyway, for the swing
    /// watcher, and one set of keypoints is a few hundred bytes.
    func handleMemoryPressure(_ level: MemoryPressureHandler.PressureLevel, share: Double? = nil) async {
        memoryPressureLevel = level

        let factor = share ?? MemoryPressureHandler.shared.frameRateReductionFactor
        await frameThrottler.adjustForMemoryPressure(factor: factor)

        switch level {
        case .normal:
            appDebug(.camera, "📹 CaptureViewModel: Memory pressure normal - full frame rate")

        case .warning:
            appDebug(.camera, "📹 CaptureViewModel: Memory pressure WARNING - reducing frame rate to 50%")

        case .critical:
            appDebug(.camera, "📹 CaptureViewModel: Memory pressure CRITICAL - reducing frame rate to 25%")
        }
    }

    // MARK: - Thermal Adaptation Handling

    private func setupThermalAdaptation() {
        Task {
            let thermal = ThermalAdaptationService.shared
            await thermal.startMonitoring()
            let observerId = await thermal.addObserver { [weak self] newFrameRate in
                Task { @MainActor in
                    await self?.handleThermalFrameRateChange(newFrameRate)
                }
            }
            await MainActor.run {
                self.thermalObserverId = observerId
            }
        }
    }

    private func handleThermalFrameRateChange(_ newFrameRate: Double) async {
        await applyHeat(ThermalAdaptationService.ThermalTier(from: ProcessInfo.processInfo.thermalState), frameRate: newFrameRate)
    }

    /// The phone's heat changed: the camera films at the rate for that level and the live club
    /// finder is given fewer frames. Nothing the golfer needs is switched off (see
    /// `handleMemoryPressure`): the body keypoints and the TV's line go on at every level.
    func applyHeat(_ tier: ThermalAdaptationService.ThermalTier, frameRate newFrameRate: Double) async {
        // Update UI state
        thermalTier = tier
        // Eco Mode: fewer body looks when warm. The bit rate is never lowered (the owner, 29 Nov 2026)
        let slowerLooks = EcoMode.slowerLooksWhenHot
        await Task { @CameraActor in
            self.cameraService.limitLooks(forHeat: tier, slower: slowerLooks)
        }.value

        // Adjust the camera's hardware capture frame rate
        let applied = await Task { @CameraActor in
            (rate: self.cameraService.adjustCaptureFrameRate(newFrameRate), hasCamera: self.cameraService.hasVideoDevice)
        }.value
        // Without a camera (the simulator) the rate asked for stands in for the one applied
        filmingFrameRate = applied.hasCamera ? applied.rate : newFrameRate

        // Also adjust the analysis frame throttler proportionally
        switch thermalTier {
        case .nominal:
            await frameThrottler.resetToBaseRate()
            appDebug(.camera, "📹 CaptureViewModel: Thermal nominal — full frame rate restored")

        case .fair:
            await frameThrottler.adjustForMemoryPressure(factor: 0.75)
            appDebug(.camera, "📹 CaptureViewModel: Thermal fair — capture at \(Int(newFrameRate))fps, analysis at 75%")

        case .serious:
            await frameThrottler.adjustForMemoryPressure(factor: 0.5)
            appDebug(.camera, "📹 CaptureViewModel: Thermal serious — capture at \(Int(newFrameRate))fps, analysis at 50%")

        case .critical:
            await frameThrottler.adjustForMemoryPressure(factor: 0.25)
            appDebug(.camera, "📹 CaptureViewModel: Thermal CRITICAL — capture at \(Int(newFrameRate))fps, analysis at 25%")
        }
    }

    // MARK: - AutoDetectionDelegate

    nonisolated func autoDetectionDidStart(at timestamp: TimeInterval) {
        Task { @MainActor in
            appDebug(.camera, "📹 ViewModel: Auto-detection triggered recording")
            self.isRecording = true
            self.recordingDuration = 0

            // Start recording timer
            self.recordingTimer = Timer.scheduledTimer(
                withTimeInterval: 0.1,
                repeats: true
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.recordingDuration += 0.1
                }
            }

            // No sound and no buzz here: the swing is still being filmed (this comes just after
            // impact), and either would be in the recording or shake the phone on its stand.

            // Announce for VoiceOver users
            UIAccessibility.post(notification: .announcement, argument: "Auto recording started")

            appDebug(.camera, "📹 AUTO-RECORD: swing confirmed")
        }
    }

    nonisolated func autoDetectionDidStop(at timestamp: TimeInterval, videoURL: URL?) {
        Task { @MainActor in
            appDebug(.camera, "📹 ViewModel: Auto-detection stopped recording")
            self.recordingTimer?.invalidate()
            self.recordingTimer = nil
            self.isRecording = false

            // Announce for VoiceOver users
            UIAccessibility.post(notification: .announcement, argument: "Auto recording stopped. Saving swing.")

            // Save the recording if we have a URL
            if let url = videoURL {
                appDebug(.camera, "📹 ViewModel: Saving auto-detected swing at \(url.lastPathComponent)")
                let swingBeforeSave = self.lastProcessedSwing
                await self.saveRecording(url: url)

                // saveRecording reports failure through `error` and leaves lastProcessedSwing unchanged
                guard let saved = self.lastProcessedSwing, saved !== swingBeforeSave else {
                    self.swingsNotSaved += 1
                    // No swing points to the video, so nothing in the app would ever remove it: it
                    // is held for a day, as a recording that was no swing is
                    let kept = NotKeptRecordings.keep(url)
                    FilmLog.note("swing NOT saved in the library: \(self.error ?? "unknown"); its video is \(kept == nil ? "gone" : "held for a day")")
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    return
                }

                // Audio confirmation: rising double-beep tells the golfer "saved, hit another"
                self.audioService.playSound(.swingSaved)
                // Its two notes last about a third of a second: kept out of the next swing's sound
                AppSounds.played("saved beep", lasting: 0.35)
                UINotificationFeedbackGenerator().notificationOccurred(.success)

                // Brief visual banner — auto-dismiss after 3s (user is 8-12 feet away)
                self.successMessage = "Swing captured!"
                self.successDismissTask?.cancel()
                self.successDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    self.successMessage = nil
                }
            } else {
                appDebug(.camera, "📹 ViewModel: ⚠️ No video URL from auto-detection")
                self.error = "Failed to save auto-detected swing"
                self.swingsNotSaved += 1
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }

            appDebug(.camera, "📹 AUTO-RECORD STOPPED - Audio + Haptic feedback triggered")
        }
    }

    nonisolated func autoDetectionStateChanged(_ state: AutoDetectionUIState) {
        Task { @MainActor in
            self.autoDetectState = state
            self.fireAddressProgressHaptics(progress: state.addressProgress)
        }
    }

    // MARK: - Address Detection Haptics

    /// Fires haptic feedback at 25% milestones during address detection progress.
    /// Uses selection ticks at 25%, 50%, 75% and a success notification at 100%.
    private func fireAddressProgressHaptics(progress: Double) {
        let milestones: [Double] = [0.25, 0.50, 0.75, 1.0]

        // Find the highest milestone the current progress has reached
        let currentMilestone = milestones.last(where: { progress >= $0 }) ?? 0

        // Only fire if we've crossed a new milestone above the last one we fired
        guard currentMilestone > lastHapticMilestone else {
            // If progress dropped back (e.g., golfer moved), reset the tracker
            if progress < lastHapticMilestone - 0.1 {
                lastHapticMilestone = 0
                // Prepare generators for the next ramp-up
                selectionFeedback.prepare()
                notificationFeedback.prepare()
            }
            return
        }

        // Fire haptic for the new milestone
        if currentMilestone >= 1.0 {
            notificationFeedback.notificationOccurred(.success)
        } else {
            selectionFeedback.selectionChanged()
            // Prepare for the next milestone
            if currentMilestone < 0.75 {
                selectionFeedback.prepare()
            } else {
                // Next milestone is 1.0 (success notification)
                notificationFeedback.prepare()
            }
        }

        lastHapticMilestone = currentMilestone
    }

    // MARK: - Trigger Mode Control

    private func updateTriggerMode() async {
        // Disable auto-detection first
        await disableAutoDetection()

        // Enable selected mode
        switch triggerMode {
        case .autoDetect:
            await enableAutoDetection()
            appDebug(.camera, "📹 ViewModel: Auto-detect trigger mode")

        case .manual:
            appDebug(.camera, "📹 ViewModel: Manual trigger mode")
        }
    }

    // MARK: - Practice sessions

    /// Arms hands-free capture: every detected swing is recorded, saved and analysed, then
    /// detection re-arms for the next one (CameraService resets itself after each stop).
    func beginAutoDetectSession() {
        guard triggerMode != .autoDetect else { return }
        triggerMode = .autoDetect
    }

    /// Saves a swing that is still recording, then disarms detection.
    func endAutoDetectSession() async {
        if await cameraService.isAutoRecording {
            await cameraService.finishAutoRecording()
        }
        if triggerMode != .manual {
            triggerMode = .manual
        }
    }

    // MARK: - Auto-Detection Control

    private func enableAutoDetection() async {
        do {
            try await cameraService.enableAutoDetection()

            // Reset haptic milestone tracker and prepare generators for address detection feedback
            lastHapticMilestone = 0
            selectionFeedback.prepare()
            notificationFeedback.prepare()

            appDebug(.camera, "📹 ViewModel: Auto-detection enabled")
        } catch {
            self.error = "Failed to enable auto-detect: \(error.localizedDescription)"
            self.autoDetectEnabled = false
        }
    }

    private func disableAutoDetection() async {
        await Task { @CameraActor in
            self.cameraService.disableAutoDetection()
        }.value
        appDebug(.camera, "📹 ViewModel: Auto-detection disabled")
    }

    #if DEBUG
        /// Development only: frames from a movie file in place of the camera (`FileCamera`)
        private var fileCamera: FileCamera?

        func startCamera(fromFile url: URL, speed: Double, looks: URL?) async {
            guard fileCamera == nil else { return }
            if let looks, let text = try? String(contentsOf: looks, encoding: .utf8) {
                await cameraService.useFileLooks(LiveSwingTrack.looks(from: text))
            }
            await cameraService.setAutoDetectionDelegate(self)
            await cameraService.setFrameCallback { [weak self] buffer, timestamp in
                Task { @MainActor in
                    await self?.handleFrameCallback(buffer, timestamp: timestamp)
                }
            }
            await cameraService.setBodyCallback { [weak self] keypoints, sawBody, time in
                await self?.bodySeen(keypoints, sawBody: sawBody, at: time)
            }
            let source = FileCamera(url: url, speed: speed, camera: cameraService)
            fileCamera = source
            source.start()
        }
    #endif

    func startCamera() async {
        appDebug(.camera, "📹 CaptureViewModel: startCamera() called")
        // The app's own sounds are kept out of the swings this camera records
        AppSounds.camera = cameraService

        // Guard against double initialization
        guard captureSession == nil else {
            appDebug(.camera, "📹 CaptureViewModel: Camera already started, skipping")
            return
        }

        do {
            // Ensure delegate is set before enabling auto-detection
            // This awaits the CameraActor to guarantee ordering
            await Task { @CameraActor in
                self.cameraService.setAutoDetectionDelegate(self)
            }.value

            appDebug(.camera, "📹 CaptureViewModel: Configuring camera service...")
            try await cameraService.configure()
            appDebug(.camera, "📹 CaptureViewModel: Camera service configured, getting session...")

            // Get session reference from CameraActor
            let session = await Task { @CameraActor in
                cameraService.captureSession
            }.value

            appDebug(.camera, "📹 CaptureViewModel: Got session: \(session != nil ? "✅" : "❌")")

            // Store on MainActor
            self.captureSession = session

            appDebug(.camera, "📹 CaptureViewModel: Starting session...")
            cameraService.startSession()

            // Set unified frame callback
            await Task { @CameraActor in
                self.cameraService.setFrameCallback { [weak self] buffer, timestamp in
                    Task { @MainActor in
                        await self?.handleFrameCallback(buffer, timestamp: timestamp)
                    }
                }
            }.value

            // The body found in each look, for the framing check
            await cameraService.setBodyCallback { [weak self] keypoints, sawBody, time in
                await self?.bodySeen(keypoints, sawBody: sawBody, at: time)
            }

            appDebug(.camera, "📹 CaptureViewModel: Camera started successfully!")

            // Start at the rate for the phone's heat now. Until 25 Nov 2026 the camera always
            // started at 240 and slowed only when the heat next changed: at the range, Film opened
            // again on a hot phone filmed at 240 and the phone dropped up to 60% of the frames, so
            // replays jumped through the downswing and looked fast (item 2, film log of 25 Nov).
            let heat = ThermalAdaptationService.ThermalTier(from: ProcessInfo.processInfo.thermalState)
            if heat != .nominal {
                FilmLog.note("the camera starts at \(Int(heat.recommendedFrameRate)) frames a second: the phone's heat is at \(ProcessInfo.processInfo.thermalState.rawValue) of 3")
                await applyHeat(heat, frameRate: heat.recommendedFrameRate)
            }

            // Enable auto-detection if trigger mode is autoDetect (default)
            // Note: didSet doesn't fire for initial property values, so we must enable manually
            if triggerMode == .autoDetect {
                appDebug(.camera, "📹 CaptureViewModel: Enabling auto-detection for default trigger mode")
                await enableAutoDetection()
            }
        } catch {
            appDebug(.camera, "📹 CaptureViewModel: ❌ Camera setup failed: \(error)")
            self.error = "Camera setup failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Frame Throttling

    /// Frame throttler to limit analysis operations to 60fps
    /// Prevents unbounded task spawning at 240fps capture rate
    private let frameThrottler = FrameThrottler(
        maxFrameRate: AppConfiguration.Capture.maxAnalysisFrameRate
    )

    /// Task coalescer to prevent multiple pending frame operations
    private let frameCoalescer = TaskCoalescer()

    // MARK: - Unified Frame Handling

    private func handleFrameCallback(_ buffer: CVPixelBuffer, timestamp: TimeInterval) async {
        // Throttle frame processing to 60fps max (from 240fps capture)
        // This prevents spawning 960+ concurrent tasks per second
        guard await frameThrottler.shouldProcess() else { return }

        // Coalesce frame operations to prevent task buildup
        await frameCoalescer.submit { [weak self] in
            guard let self else { return }

            // Use TaskGroup for parallel processing of independent operations
            await withTaskGroup(of: Void.self) { group in
                // 2. Club Overlay
                if await MainActor.run(body: { self.isClubScanning }) {
                    group.addTask {
                        await self.processFrameForClub(buffer, timestamp: timestamp)
                    }
                }
            }
        }
    }

    // MARK: - Live Pose Overlay

    /// Start scanning for pose overlay (real-time skeleton on camera preview)
    func startPoseScanning() async {
        guard !isPoseScanning else { return }

        isPoseScanning = true

        // Set up frame processing callback on camera service
        // No-op in unified architecture (handled by flags)

        appDebug(.camera, "🦴 ViewModel: Pose overlay scanning started")
    }

    /// Stop scanning for pose overlay
    func stopPoseScanning() async {
        isPoseScanning = false
        currentPoseKeypoints = nil

        // Only clear callback if hand signal mode isn't using it
        // Only clear callback if hand signal mode isn't using it
        // No-op in unified architecture

        appDebug(.camera, "🦴 ViewModel: Pose overlay scanning stopped")
    }

    /// The body the camera found in its last look (nil when nobody is in the picture). The camera
    /// looks once, upright, for the swing watcher and for this; the screen used to look a second
    /// time itself, at the picture lying on its side.
    private func bodySeen(_ keypoints: FrameKeypoints?, sawBody: Bool, at time: TimeInterval) {
        // Changes only when the answer does, so nothing redraws at every look
        if let change = sight.look(sawBody: sawBody, at: time) { golferOutOfSight = change }
        guard isPoseScanning else { return }
        currentPoseKeypoints = keypoints
    }

    // MARK: - The live club

    /// Start looking for the club on the live picture
    func startClubScanning() async {
        guard !isClubScanning else { return }

        // Initialize services if needed
        if clubService == nil {
            clubService = services.clubService
        }

        liveClubFrameIndex = 0
        liveClubReading = nil
        isClubScanning = true

        AppLog.camera.info("CaptureViewModel: looking for the club on the live picture")
    }

    /// Stop looking for the club on the live picture
    func stopClubScanning() async {
        isClubScanning = false
        liveClubReading = nil
        liveClubFrameIndex = 0

        AppLog.camera.info("CaptureViewModel: no longer looking for the club on the live picture")
    }

    /// One live frame's reading of the club. The frame comes as the camera delivers it, lying on
    /// its side; `LiveClubFinder` stands it up and gives the detector's own head or none. (Until
    /// 22 Nov 2026 the frame was passed on as upright, and the head came back in the wrong place:
    /// the TV's plane line was never set.)
    private func processFrameForClub(_ buffer: CVPixelBuffer, timestamp: TimeInterval) async {
        guard isClubScanning, let service = clubService else { return }

        liveClubFrameIndex += 1
        let reading = await LiveClubFinder.reading(of: buffer, frameIndex: liveClubFrameIndex, timestamp: timestamp, using: service)
        // The looking may have been stopped while the detector worked (a swing began)
        guard isClubScanning else { return }
        // Several frames can be with the detector at once and end out of order: an older
        // frame's reading never takes the place of a newer one
        if let shown = liveClubReading, reading.timestamp <= shown.timestamp { return }
        liveClubReading = reading
    }

    func importVideo(url: URL) async {
        appDebug(.camera, "📹 ========== IMPORT VIDEO START ==========")
        appDebug(.camera, "📹 Source URL: \(url)")
        appDebug(.camera, "📹 Source exists: \(FileManager.default.fileExists(atPath: url.path))")

        // Copy imported video to permanent location in documents directory
        guard let documentsPath = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        ).first else {
            error = "Failed to access documents directory"
            appError(.camera, "Failed to access documents directory")
            return
        }

        appDebug(.camera, "📹 Documents path: \(documentsPath)")

        let fileName = "import_\(Date().timeIntervalSince1970).mov"
        let permanentURL = documentsPath.appendingPathComponent(fileName)

        do {
            // Copy from temp location to permanent location
            if FileManager.default.fileExists(atPath: permanentURL.path) {
                try FileManager.default.removeItem(at: permanentURL)
            }
            try FileManager.default.moveItem(at: url, to: permanentURL)
            appDebug(.camera, "📹 ✅ Moved imported video to: \(permanentURL)")
            appDebug(.camera, "📹 Destination exists: \(FileManager.default.fileExists(atPath: permanentURL.path))")

            // Get file size
            if let attrs = try? FileManager.default.attributesOfItem(atPath: permanentURL.path),
               let size = attrs[.size] as? Int64 {
                appDebug(.camera, "📹 File size: \(size / 1024) KB")
            }

            await saveRecording(url: permanentURL, isImported: true)
        } catch {
            appError(.camera, "Failed to move imported video: \(error)")
            self.error = "Failed to save imported video: \(error.localizedDescription)"
        }
        appDebug(.camera, "📹 ========== IMPORT VIDEO END ==========")
    }

    #if DEBUG
        /// A swing for a video already in Documents, made the way Import makes one but without
        /// moving the file (`LibraryRecovery`, 19 Nov 2026)
        func adoptVideo(at url: URL) async {
            await saveRecording(url: url, isImported: true)
        }
    #endif

    private func saveRecording(url: URL, isImported: Bool = false) async {
        AppLog.storage.info("========== SAVE RECORDING START ==========")
        AppLog.storage.info("Video URL: \(url, privacy: .public)")

        do {
            // Extract metadata
            AppLog.storage.debug("Extracting metadata...")
            let metadata = try await metadataExtractor.extractMetadata(from: url)
            AppLog.storage
                .info(
                    "Metadata: frameRate=\(metadata.frameRate, privacy: .public), duration=\(metadata.duration, privacy: .public)s, resolution=\(String(describing: metadata.resolution), privacy: .public)"
                )

            // Log video quality tier for ML pipeline tuning
            let qualityConfig = AdaptiveDetectionConfig(
                frameRate: metadata.frameRate,
                isVFR: metadata.isVariableFrameRate
            )
            qualityConfig.logConfiguration()
            AppLog.storage
                .info(
                    "Quality tier: \(qualityConfig.tier.description, privacy: .public) - ML pipeline will adapt accordingly"
                )

            // Generate thumbnail
            AppLog.storage.debug("Generating thumbnail...")
            let thumbnailData = try await thumbnailGenerator.generateThumbnail(for: url)
            AppLog.storage.debug("Thumbnail: \(thumbnailData.count, privacy: .public) bytes")

            // Create SwiftData model
            let swing = RecordedSwing(
                videoURL: url,
                frameRate: metadata.frameRate,
                duration: metadata.duration
            )

            swing.resolution = metadata.resolution
            swing.codec = metadata.codec
            swing.fileSize = metadata.fileSize
            swing.thumbnail = thumbnailData

            // Persist selected club category
            swing.club = selectedClubCategory?.rawValue

            // Persist user-selected camera angle
            if selectedCameraAngle != .unknown {
                swing.cameraAngle = selectedCameraAngle.rawValue
            }

            // Save to SwiftData
            AppLog.storage.debug("Inserting swing into SwiftData...")
            modelContext.insert(swing)
            do {
                try modelContext.save()
            } catch {
                // The golfer is told it wasn't saved: left inserted, the next save would keep it
                modelContext.delete(swing)
                throw error
            }
            AppLog.storage.info("Swing saved with ID: \(swing.id, privacy: .public)")

            // Mark as processing
            swing.isProcessing = true
            saveModelContext(operation: "mark processing")

            // Store reference for success notification
            self.lastProcessedSwing = swing

            // Process swing in background (pose detection)
            // Use beginBackgroundTask to protect analysis from app suspension
            AppLog.processing.info("========== STARTING ML PROCESSING ==========")
            AppLog.processing.info("Video URL for processing: \(swing.videoURL, privacy: .public)")

            // The background time the analysis asks for, and the analysis it stops if iOS ends it
            let backgroundTime = AnalysisBackgroundTime()
            let swingID = swing.id
            // Deleting the swing stops this analysis (`AnalysisTasks`, audit A7)
            let analysisToken = UUID()
            let analysisTask = Task { [services, modelContext, weak self] in
                defer { Task { @MainActor in
                    backgroundTime.end()
                    AnalysisTasks.unregister(swingID, token: analysisToken)
                } }
                // The analysis may wait: for a pause on a warm phone, or for the session's end (a
                // trial, 28 Nov 2026). While it waits the swing says so, and no background time is
                // held. Stopped while waiting, the swing is left unfinished, not failed, and is
                // analysed later (`AnalysisPacing.resumeAbandoned`, or `AnalysisResume` at launch).
                let mayRun = await AnalysisPacing.shared.waitForTurn(swingID) {
                    swing.processingStage = AnalysisPacing.waitingStage
                    try? modelContext.save()
                }
                guard mayRun else { return }
                await MainActor.run {
                    // Background time from here, as for any analysis: iOS's end of it stops this one
                    backgroundTime.begin()
                    self?.analysesRunning += 1
                }
                defer {
                    Task { @MainActor in
                        self?.analysesRunning -= 1
                        // A practice swing judged "not kept" is deleted by now: reading a deleted
                        // swing's properties traps in SwiftData (FilmUITests, 6 Dec 2026)
                        let tempo = swing.isDeleted || swing.modelContext == nil
                            ? nil : swing.decodedMetrics.map { Double($0.tempoRatio) }
                        AnalysisPacing.shared.finished(swingID, tempo: tempo)
                    }
                }
                let startTime = Date()
                do {
                    try await services.videoProcessor.processSwing(swing)
                    let elapsed = Date().timeIntervalSince(startTime)
                    AppLog.processing
                        .info("Processing completed in \(String(format: "%.1f", elapsed), privacy: .public)s")

                    // Verify data was saved
                    let hasPoses = swing.poses != nil
                    let hasClubs = swing.clubs != nil
                    let hasPhases = swing.phases != nil
                    AppLog.processing
                        .info(
                            "Results: poses=\(hasPoses, privacy: .public), clubs=\(hasClubs, privacy: .public), phases=\(hasPhases, privacy: .public)"
                        )

                    // Update processing state and save directly via captured modelContext.
                    // self may be nil if the user dismissed the camera screen before
                    // processing finished — modelContext.save() must not depend on self.
                    await MainActor.run {
                        swing.isProcessing = false
                        swing.processingProgress = 1.0
                        swing.processingStage = nil
                        swing.analysisFailure = nil

                        // Save directly — don't depend on self (ViewModel may be deallocated)
                        do {
                            try modelContext.save()
                        } catch {
                            AppLog.processing.error("Failed to save (processing complete): \(error)")
                        }

                        // Notifications only if ViewModel still alive
                        if hasPoses {
                            self?.successMessage = "Swing analysis complete!"
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        } else {
                            self?.error = "No person or club detected in the video. Make sure the golfer is clearly visible and try again."
                        }
                    }
                } catch {
                    let elapsed = Date().timeIntervalSince(startTime)
                    // Stopped, not failed: iOS took the background time back (the phone locked),
                    // or the swing was deleted (audit A5 and A7, 1 Dec 2026). Until then a stop was
                    // marked "Failed", and the importer removed the swing.
                    let end = AnalysisEnd.of(error, cancelled: Task.isCancelled)
                    let stopped = end == .stopped
                    AppLog.processing
                        .error(
                            "Processing \(stopped ? "stopped" : "failed", privacy: .public) after \(String(format: "%.1f", elapsed), privacy: .public)s: \(error, privacy: .public)"
                        )
                    await MainActor.run {
                        swing.isProcessing = false
                        // Deleted while it ran: nothing to mark
                        guard swing.modelContext != nil, !swing.isDeleted else { return }
                        switch end {
                        case .stopped:
                            // Finished when the app is back in front, or at the next launch
                            swing.processingStage = nil
                            AnalysisPacing.shared.stoppedPartWay(swingID)
                        case let .failed(reason):
                            swing.processingStage = AnalysisResume.failedStage
                            swing.analysisFailure = reason
                        }

                        // Save directly — don't depend on self
                        do {
                            try modelContext.save()
                        } catch {
                            AppLog.processing.error("Failed to save (processing failed): \(error)")
                        }

                        if !stopped { self?.error = "Analysis failed: \(error.localizedDescription)" }
                    }
                }
            }

            backgroundTime.task = analysisTask
            AnalysisTasks.register(swingID, token: analysisToken) { analysisTask.cancel() }
        } catch {
            self.error = "Failed to process video: \(error.localizedDescription)"
        }
    }

    // MARK: - Helpers

    /// Save model context with error logging
    /// - Parameters:
    ///   - operation: Description of the operation for logging
    ///   - showError: Whether to show error to user for critical saves
    private func saveModelContext(operation: String, showError: Bool = false) {
        do {
            try modelContext.save()
        } catch {
            appError(.camera, "Failed to save (\(operation)): \(error)")
            if showError {
                self.error = "Failed to save swing data"
            }
        }
    }
}

// MARK: - AnalysisBackgroundTime

/// The background time one swing's analysis holds, from when it may run (not while it waits for a
/// pause or the session's end) to its end. If iOS ends it first, the analysis is cancelled.
@MainActor
final class AnalysisBackgroundTime {
    var task: Task<Void, Never>?
    private var id: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        guard id == .invalid else { return }
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            // iOS is taking the time back: stop the analysis gracefully
            MainActor.assumeIsolated {
                self?.task?.cancel()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
