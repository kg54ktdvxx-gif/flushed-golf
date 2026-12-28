@preconcurrency import AVFoundation
import CoreGraphics
import FlushedGolfCore
import Foundation
import os.log
import OSLog
import SwiftData
import SwiftUI

private let videoDebugLogger = Logger(subsystem: "com.flushedgolf.app", category: "VideoDebug")
private let videoSignposter = OSSignposter(subsystem: "com.flushedgolf.app", category: "VideoPlayer")

// BallPositionDetectionMethod is now defined in FlushedGolfCore

// MARK: - VideoPlayerViewModel

/// Video player view model for iOS 26+ with Observable AVPlayer support
/// Manages playback state, seeking, and playback rate control for golf swing analysis
@MainActor
@Observable
final class VideoPlayerViewModel {
    // MARK: - Playback Controller (Composition)

    /// Dedicated controller for AVPlayer operations
    /// Handles play/pause, seeking, rate control, and looping
    ///
    /// NOTE: This is NOT @ObservationIgnored because views need to observe
    /// properties like `isPlaying`, `duration`, `isReadyToPlay` through this controller.
    /// However, `currentTime` is deliberately NOT read through this path - it's updated
    /// via the `onTimeUpdate` callback because Apple docs recommend against using
    /// Observation for continuous time updates (use periodic time observers instead).
    var playbackController: PlaybackController?

    // MARK: - Analysis Cache Manager (Composition)

    /// Dedicated manager for analysis cache loading and queries
    /// Handles frame cache, metrics, ball flight, and phase detection
    @ObservationIgnored
    let cacheManager = AnalysisCacheManager()

    // MARK: - Voice Coaching Manager (Composition)

    // MARK: - Forwarding Properties (Playback)

    // These forward to PlaybackController while maintaining API compatibility

    /// The AVPlayer instance (Observable in iOS 26+)
    var player: AVPlayer {
        playbackController?.player ?? _legacyPlayer
    }

    /// Legacy player for initialization before controller is set up
    @ObservationIgnored
    private var _legacyPlayer: AVPlayer

    /// Current playback time - the source of truth for SwiftUI observation
    /// Updated via handleTimeUpdate callback from PlaybackController
    ///
    /// NOTE: This is a stored property updated via callback, NOT a computed property
    /// reading from playbackController. Per Apple docs, Observation is not suitable for
    /// continuous time updates - use periodic time observers instead. The callback-based
    /// approach ensures 60fps updates without observation overhead.
    private(set) var currentTime: CMTime = .zero

    /// Total video duration
    var duration: CMTime {
        playbackController?.duration ?? .zero
    }

    /// Whether video is currently playing
    var isPlaying: Bool {
        playbackController?.isPlaying ?? false
    }

    /// Current playback rate (0.25x, 0.5x, 0.75x, 1.0x)
    var playbackRate: Float {
        get { playbackController?.playbackRate ?? 1.0 }
        set { playbackController?.setPlaybackRate(newValue) }
    }

    /// Whether player is ready to play
    var isReadyToPlay: Bool {
        playbackController?.isReadyToPlay ?? false
    }

    /// The video itself can't be shown: its file is missing, or the player couldn't load it. The
    /// screen has nothing to show and says so.
    var videoFailure: String? {
        playbackController?.errorMessage ?? _videoFailure
    }

    private var _videoFailure: String?

    /// Something about the analysis the golfer should know: no swing was found and why, or the
    /// swing hasn't been analysed yet. The video still plays, so this is a note, not a failure.
    /// The two were one `errorMessage` until 19 Nov 2026, and the redesigned review screen showed
    /// every note as "Could not load this swing" and closed.
    private(set) var analysisNotice: String?

    /// The swing's saved analysis has been read. Reading it takes a moment after the screen opens,
    /// and until then `clubSwing` is nil for every swing: nil means "no swing found" only once
    /// this is true (the review said "No swing was found" for that moment until 19 Nov 2026).
    private(set) var hasReadAnalysis = false

    /// What of the swing's stored analysis was read last: the size of the whole analysis and of
    /// its figures (-1 for none). An analysis that has ended since, or been made again, has
    /// other sizes.
    private var analysisRead: [Int] = []
    private var analysisStored: [Int] { [swing.analysisCache?.count ?? -1, swing.metrics?.count ?? -1] }

    /// Whether video should loop (default: enabled for better review experience)
    var isLooping: Bool {
        get { playbackController?.isLooping ?? true }
        set { playbackController?.isLooping = newValue }
    }

    /// Player volume (0.0 to 1.0)
    var volume: Float {
        get { playbackController?.volume ?? 1.0 }
        set { playbackController?.volume = newValue }
    }

    /// Whether player is muted
    var isMuted: Bool {
        get { playbackController?.isMuted ?? false }
        set { playbackController?.isMuted = newValue }
    }

    /// Display size (after applying rotation transform) - used for UI layout
    var videoSize: CGSize {
        playbackController?.videoSize ?? .zero
    }

    /// Natural/storage size (before rotation) - used for coordinate transformations
    var videoNaturalSize: CGSize {
        playbackController?.videoNaturalSize ?? .zero
    }

    /// Video frame rate from the recorded swing (e.g. 240, 120, 30).
    /// Exposed for overlay views that need frame-rate-adaptive smoothing.
    var videoFrameRate: Double {
        swing.frameRate
    }

    /// Video orientation (detected from transform, handles all rotation cases)
    /// This is app-specific (not in PlaybackController) for FlushedGolfCore coordinate transforms
    var videoOrientation: FlushedGolfCore.VideoOrientation = .portrait

    /// Cache version (v1 legacy support removed - all caches are now v2 display space)
    var cacheVersion: Int = 2

    /// Video size for overlay coordinate transformation.
    /// Always uses display-space videoSize (v1 raw space support removed).
    var overlayVideoSize: CGSize {
        videoSize
    }

    // MARK: - Overlay Settings (extracted to OverlaySettings)

    /// Centralized overlay state — owns all toggle state, analysis modes, and UserPreferences sync.
    let overlays = OverlaySettings()

    // Forwarding properties so existing views continue to compile unchanged.

    var showSkeleton: Bool {
        get { overlays.showSkeleton }
        set { overlays.showSkeleton = newValue }
    }

    var showClubTrail: Bool {
        get { overlays.showClubTrail }
        set { overlays.showClubTrail = newValue }
    }

    var showSwingPlane: Bool {
        get { overlays.showSwingPlane }
        set { overlays.showSwingPlane = newValue }
    }

    var showSpineAngle: Bool {
        get { overlays.showSpineAngle }
        set { overlays.showSpineAngle = newValue }
    }

    /// Developer: raw Pass 1 detections instead of the processed trail (rebuilds the trail)
    var showRawClubTrail: Bool {
        get { overlays.showRawClubTrail }
        set {
            overlays.showRawClubTrail = newValue
            updateTrailCache()
        }
    }



    /// Auto-detected camera view (DTL vs Face-On) from pose analysis
    /// Used for swing plane flipX direction and 3D lifting view type
    private(set) var detectedCameraView: DetectedCameraView = .unknown

    /// Confidence of camera view detection (0-1)
    private(set) var cameraViewConfidence: Float = 0

    // MARK: - Ball Flight Results (V2 Architecture)

    /// Centralized ball flight result from analysis cache
    private(set) var ballFlight: BallFlightResult?

    // MARK: - Trail Cache (stored property — methods in +FrameAccess)

    /// Pre-processed and smoothed trail points for high-performance rendering.
    var fullSmoothedTrail: [ProcessedTrailPoint] = []
    /// How the club head left the picture while the swing was made (`ClubInFrame.leaving`); nil
    /// when it stayed in. Cut off, there is no club path: the marks stored for that swing are
    /// not all the head's, and joined up they drew long straight lines across the owner's indoor
    /// swings (22 Nov 2026). Gone to the edge and back, the path is drawn up to the edge and
    /// from it. Set with the trail, in `updateTrailCache`.
    var clubLeaving: ClubInFrame.Leaving?

    struct ProcessedTrailPoint: Sendable {
        let point: CGPoint // Normalized [0,1]
        let frameIndex: Int
        /// Colour by swing phase
        let color: Color
        /// Colour by speed relative to the swing's fastest stretch (TrailColorScheme.relativeSpeedColor)
        var speedColor: Color = .clear
        /// When this point's frame was on screen, seconds. The path is revealed by this, not by
        /// frame number, because frames are not evenly spaced (see `presentationTime(forFrame:)`).
        var time: TimeInterval?
        /// Source tier that produced this position. `.yolo` is a real measurement,
        /// `.kalmanPredicted` / `.interpolated` are model output. Used by W1.4
        /// confidence-aware rendering to fade non-measured points.
        let source: ClubDetectionSource
        /// Detection confidence at this frame (0…1). Synthetic points decay from
        /// their endpoint confidences. Used by W1.4 to thin low-confidence segments.
        let confidence: Float
        /// The club head was not seen between the point before this one and this one
        /// (`TrailPoint.afterGap`): no line joins them
        var afterGap = false
        /// Put by the drawing between two stored positions (`TrailPoint.isInterpolated`), not one
        /// the analysis saw or filled in: the checks from behind don't count it
        var isDrawn = false

        /// What the checks from behind count of this point: seen, filled in, or neither
        var seenForChecks: Bool? { isDrawn ? nil : source.isSeen }

        func recolored(_ newColor: Color) -> ProcessedTrailPoint {
            ProcessedTrailPoint(
                point: point,
                frameIndex: frameIndex,
                color: newColor,
                speedColor: speedColor,
                time: time,
                source: source,
                confidence: confidence,
                afterGap: afterGap,
                isDrawn: isDrawn
            )
        }
    }


    /// Shot outcome prediction (Draw/Fade/etc)
    private(set) var shotOutcome: ShotOutcome?

    /// Decoded swing metrics (from biomechanics analysis)
    private(set) var swingMetrics: SwingMetrics?

    /// Normative validation result
    private(set) var validationResult: SwingValidationResult?

    /// Pipeline performance metrics (debug only)
    private(set) var pipelineMetrics: PipelineMetrics?

    // MARK: - Audio Impact Detection (iOS 26)

    /// Audio-detected impact timestamp
    private(set) var audioImpactTime: CMTime?

    /// Fused impact detection (combining audio + ML)
    private(set) var fusedImpactDetection: FusedImpactDetection?

    /// Whether audio impact data is available
    var hasAudioImpactData: Bool {
        audioImpactTime != nil
    }

    /// Whether fused impact data is available
    var hasFusedImpactData: Bool {
        fusedImpactDetection != nil
    }

    /// Delta between audio and ML impact detection in milliseconds
    /// Positive = audio detected first, negative = ML detected first
    var audioVisionDeltaMs: Double? {
        guard let audioTime = audioImpactTime else { return nil }

        // Get ML impact time from phase detection
        guard let mlImpact = frameCache.values.first(where: { $0.phase?.phase == .impact }) else {
            return nil
        }

        let audioSeconds = CMTimeGetSeconds(audioTime)
        let mlSeconds = mlImpact.timestamp
        return (audioSeconds - mlSeconds) * 1000
    }


    // MARK: - Private Properties

    @ObservationIgnored
    let swing: RecordedSwing

    // MARK: - Task Management

    /// Active analysis tasks that should be cancelled on deinit
    @ObservationIgnored
    private var activeTasks: Set<Task<Void, Never>> = []

    /// 3D pose lifting task
    @ObservationIgnored
    private var pose3DTask: Task<Void, Never>?

    // MARK: - Analysis Cache (V2 Architecture)

    /// Haptics
    @ObservationIgnored
    private let hapticEngine = GolfSwingHapticEngine()
    @ObservationIgnored
    private var lastHapticFrameIndex: Int?

    /// Debug logging throttling
    @ObservationIgnored
    private var lastLoggedClubTrailTime: Double = -999.0

    // MARK: - Performance Optimization: Cached Computed Properties

    /// Cache for club trail to avoid recomputing 50x/second
    @ObservationIgnored
    var cachedClubTrail: [ClubDetection] = []
    @ObservationIgnored
    var cachedClubTrailTime: Double = -999.0

    /// Cache for 3D hand trail
    @ObservationIgnored
    var cachedHandTrail3D: [SIMD3<Float>] = []
    @ObservationIgnored
    var cachedHandTrail3DVersion: Int = -1

    /// Cache for pose keypoints
    @ObservationIgnored
    private var cachedPoseKeypoints: [FrameKeypoints] = []
    @ObservationIgnored
    private var cachedPoseKeypointsVersion: Int = -1

    /// Cache for sorted frames (avoids sorting on every clubTrail access)
    @ObservationIgnored
    private var cachedSortedFrames: [FrameData] = []
    @ObservationIgnored
    private var cachedSortedFramesVersion: Int = -1

    /// Cache invalidation threshold (60fps = 0.016s between unique frames)
    let cacheInvalidationThreshold: Double = 0.016

    /// Get sorted frames (cached to avoid repeated sorting)
    var sortedFrames: [FrameData] {
        let currentVersion = frameCache.count
        if cachedSortedFramesVersion == currentVersion {
            return cachedSortedFrames
        }
        cachedSortedFrames = frameCache.values.sorted { $0.timestamp < $1.timestamp }
        cachedSortedFramesVersion = currentVersion
        return cachedSortedFrames
    }

    /// Centralized frame cache containing all analysis results
    private(set) var frameCache: [Int: FrameData] = [:]

    /// Flattened pose keypoints for all frames
    /// Used for 3D lifting and legacy visualizations
    /// PERFORMANCE: Cached to avoid sorting entire cache on every access
    var poseKeypoints: [FrameKeypoints] {
        // Cache key is frameCache.count (changes when new data is added)
        let currentVersion = frameCache.count

        if cachedPoseKeypointsVersion == currentVersion {
            return cachedPoseKeypoints
        }

        // Recompute
        let keypoints = frameCache.values
            .sorted { $0.frameIndex < $1.frameIndex }
            .compactMap(\.pose)

        // Update cache
        cachedPoseKeypoints = keypoints
        cachedPoseKeypointsVersion = currentVersion

        return keypoints
    }

    /// Tolerance for cache hit (frames within this time are considered same)
    /// Calculated as half a frame duration based on video frame rate
    private var cacheTolerance: TimeInterval {
        // Half a frame duration: at 240fps = 2.08ms, at 60fps = 8.33ms
        let fps = swing.frameRate > 0 ? swing.frameRate : 30.0
        return 0.5 / fps
    }

    /// Finds the closest FrameData in the cache for a given timestamp.
    /// Uses binary search on the cached sorted frames array — O(log n) instead of O(n).
    func findFrameInCache(timestamp: TimeInterval) -> FrameData? {
        let frames = sortedFrames
        guard !frames.isEmpty else { return nil }

        // Binary search for the insertion point
        var lo = 0
        var hi = frames.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].timestamp < timestamp {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        // Check lo and its neighbor for the closest match
        let candidate = frames[lo]
        if lo > 0 {
            let prev = frames[lo - 1]
            if abs(prev.timestamp - timestamp) < abs(candidate.timestamp - timestamp) {
                return prev
            }
        }
        return candidate
    }

    // MARK: - Initialization

    /// Video processor for re-analysis. Injected for testability;
    /// defaults to LiveServiceContainer.shared.videoProcessor.
    @ObservationIgnored
    private var videoProcessor: any VideoProcessingServiceProtocol

    /// Frame on screen when the player was torn down, restored by `restorePlaybackIfNeeded()`
    @ObservationIgnored private var resumeTime: CMTime?

    /// Whether the timeline and the loop cover the whole clip rather than the found swing.
    /// Off by default: a golfer opens a swing to see the swing. Makes no difference when no
    /// swing was found.
    var showsWholeClip = false {
        didSet { syncLoopRange() }
    }

    /// Set once the player has been moved to the start of the swing, so that a reload of the
    /// analysis does not pull the playhead back there again
    @ObservationIgnored private var hasOpenedOnSwing = false

    init(swing: RecordedSwing, videoProcessor: (any VideoProcessingServiceProtocol)? = nil) {
        self.swing = swing
        self.videoProcessor = videoProcessor ?? LiveServiceContainer.shared.videoProcessor

        // Initialize legacy player (will be replaced by controller)
        let invalidAsset = AVURLAsset(url: URL(fileURLWithPath: "/invalid"))
        self._legacyPlayer = AVPlayer(playerItem: AVPlayerItem(asset: invalidAsset))

        // Check for empty filename (migrated record without video reference)
        if swing.videoFileName.isEmpty {
            let attemptedPath = swing.videoURL.path
            let errorMsg = """
            This swing was created before the update and has no valid video filename. \
            Attempted video path: \(attemptedPath). Please delete and re-import this swing.
            """
            appDebug(.playback, "📹 VideoPlayerViewModel init: ❌ Empty videoFileName (migrated record)")
            videoDebugLogger.debug("Attempted video file path: \(attemptedPath, privacy: .public)")
            self._videoFailure = errorMsg
            return
        }

        // Validate video file exists
        let videoURL = swing.videoURL
        let fileExists = FileManager.default.fileExists(atPath: videoURL.path)

        appDebug(.playback, "📹 VideoPlayerViewModel init:")
        videoDebugLogger.debug("VideoPlayer init URL: \(videoURL, privacy: .public)")
        videoDebugLogger.debug("VideoPlayer init file exists: \(fileExists)")

        if !fileExists {
            let detailedMsg = """
            Video file not found at expected path: \(videoURL.path).
            This may be due to migration issues or file deletion.
            Please verify the file location or re-import the swing.
            """
            videoDebugLogger.error("VIDEO FILE NOT FOUND")
            videoDebugLogger.error("Attempted path: \(videoURL.path, privacy: .public)")
            self._videoFailure = detailedMsg
        }

        // Create PlaybackController to manage AVPlayer operations
        makePlaybackController(videoURL: videoURL)

        // Debug: Log analysis data availability
        videoDebugLogger
            .debug(
                "Init data — poses: \(swing.poses?.count ?? 0) bytes, clubs: \(swing.clubs?.count ?? 0) bytes, phases: \(swing.phases?.count ?? 0) bytes, isProcessing: \(swing.isProcessing)"
            )

        setupPlayer()
    }

    deinit {
        // Swift 6 deinit is nonisolated — MainActor.assumeIsolated crashes if
        // deallocation happens on a background thread (known pattern, see TempoEngine fix).
        // All cleanup is handled by cleanup() called from SwiftUI .onDisappear.
        videoDebugLogger.debug("VideoPlayerViewModel deinit")
    }

    // MARK: - Setup

    private func makePlaybackController(videoURL: URL) {
        let controller = PlaybackController(videoURL: videoURL, frameRate: swing.frameRate)
        self.playbackController = controller
        // The review's Sound setting, for every swing (users' request, 5 Dec 2026)
        controller.isMuted = !UserPreferences.shared.reviewSoundOn

        // Set initial playback rate from user preferences
        controller.setPlaybackRate(Float(UserPreferences.shared.defaultPlaybackSpeed))
        controller.loopRange = showsWholeClip ? nil : clubSwing?.reviewWindow(clipDuration: 0)

        // Wire up time update callback for haptics and overlay sync
        controller.onTimeUpdate = { [weak self] time in
            Task { @MainActor [weak self] in
                self?.handleTimeUpdate(time)
            }
        }

    }

    /// Bring the player back after `cleanup()`. The review screen tears the player down whenever it
    /// leaves the screen, but this view model stays cached in ViewModelStore and is reused, so reopening
    /// a swing (or returning from Compare) used to show a black video with "f 0 / 0". Resumes at the
    /// frame that was on screen.
    func restorePlaybackIfNeeded() {
        guard playbackController == nil, !swing.videoFileName.isEmpty else { return }
        let videoURL = swing.videoURL
        guard FileManager.default.fileExists(atPath: videoURL.path) else { return }
        makePlaybackController(videoURL: videoURL)
        if let resumeTime, resumeTime.seconds > 0 {
            // Known to the new controller at once: Play, which the screen calls next, starts the
            // swing over when the playhead is outside it, and a new controller's is at zero
            playbackController?.currentTime = resumeTime
            Task { await seek(to: resumeTime) }
        }
        resumeTime = nil
    }

    private func setupPlayer() {
        // PlaybackController handles time observer and loop observer
        // We just need to load analysis data, orientation, and setup remote control

        // Load video orientation (app-specific, for coordinate transforms)
        Task {
            await loadVideoOrientation()
        }

        // Load analysis cache (async — JSON decoding runs off MainActor)
        Task {
            await loadAnalysisCache()
            await openOnSwing()
            #if DEBUG
                // Development only: `--seek-time <seconds>` opens paused on that moment, for
                // checking the overlays against a known frame
                let arguments = ProcessInfo.processInfo.arguments
                if let index = arguments.firstIndex(of: "--seek-time"), index + 1 < arguments.count,
                   let seconds = Double(arguments[index + 1]) {
                    if isPlaying { pause() }
                    showsWholeClip = true
                    await seek(to: CMTime(seconds: seconds, preferredTimescale: 60000))
                }
            #endif
        }
    }

    /// Keeps the player's loop to the swing while the timeline shows the swing, and gives it back
    /// the whole clip otherwise
    func syncLoopRange() {
        playbackController?.loopRange = showsWholeClip ? nil : clubSwing?.reviewWindow(clipDuration: 0)
    }

    /// The first time a found swing is known, moves the player to just before its takeaway. A range
    /// clip opened at its first frame showed 14 s of teeing up before anything happened (seen 15
    /// Nov 2026). Playback carries on from there if it was already under way.
    private func openOnSwing() async {
        syncLoopRange()
        guard !hasOpenedOnSwing, !showsWholeClip, let swing = clubSwing else { return }
        hasOpenedOnSwing = true
        let window = swing.reviewWindow(clipDuration: 0)
        guard !PlaybackController.isInside(currentTime.seconds, window) else { return }
        await seek(to: CMTime(seconds: window.lowerBound, preferredTimescale: 60000))
    }

    /// Handle time updates from PlaybackController
    /// Triggers haptic feedback and updates internal time tracking
    /// CRITICAL: This is the bridge that connects AVPlayer time to SwiftUI observation.
    /// Setting `currentTime` here triggers view updates for overlays (club trail, skeleton, etc.)
    private func handleTimeUpdate(_ time: CMTime) {
        currentTime = time

        // Haptic Feedback for Impact
        // Since this runs at 60Hz, we check if we are on/near the impact frame
        // We use a small window (e.g. +/- 1 frame) to ensure we don't miss it,
        // but debounce using lastHapticFrameIndex to play only once per pass.

        let currentFrame = self.currentFrameNumber

        // Only trigger if we have a detected impact frame
        if let impactFrame = self.impactFrameIndex {
            // Only trigger if playing and we haven't triggered for this frame sequence yet
            if self.isPlaying,
               self.lastHapticFrameIndex != impactFrame,
               abs(currentFrame - impactFrame) <= 1 {
                // Trigger haptic
                self.hapticEngine.playPhase(.impact)
                self.lastHapticFrameIndex = impactFrame
            }

            // Reset lastHapticFrameIndex if we move away from impact
            if abs(currentFrame - impactFrame) > 5 {
                self.lastHapticFrameIndex = nil
            }
        }
    }

    /// Load video orientation from asset (PlaybackController handles basic loading)
    /// This is app-specific since FlushedGolfCore.VideoOrientation is needed for coordinate transforms
    private func loadVideoOrientation() async {
        guard let item = player.currentItem else { return }
        let asset = item.asset

        let orientation: FlushedGolfCore.VideoOrientation? = await Task.detached {
            do {
                if let track = try await asset.loadTracks(withMediaType: .video).first {
                    let naturalSize = try await track.load(.naturalSize)
                    let transform = try await track.load(.preferredTransform)

                    // Detect orientation from transform matrix
                    let orientation = FlushedGolfCore.VideoOrientation.detect(from: transform)

                    videoDebugLogger
                        .debug(
                            "Video orientation: \(orientation.description, privacy: .public), naturalSize: \(naturalSize.width)x\(naturalSize.height)"
                        )
                    return orientation
                }
                return nil
            } catch {
                videoDebugLogger.error("Failed to load video orientation: \(error.localizedDescription)")
                return nil
            }
        }.value

        if let orientation {
            self.videoOrientation = orientation
            videoDebugLogger
                .notice(
                    "📺 Video orientation set: \(orientation.description), requiresTransform: \(orientation.requiresTransform)"
                )
        }
    }

    private func loadAnalysisCache() async {
        let signpostState = videoSignposter.beginInterval("LoadAnalysisCache")
        #if DEBUG
            if UserPreferences.shared.verboseLogging {
                appDebug(.playback, "🔍 === Frame Cache Loading Debug ===")
            }
        #endif

        // What is about to be read, noted before the reading: an analysis that ends meanwhile
        // differs from it and is read at the next opening
        let reading = analysisStored

        // Delegate to cache manager for loading
        await cacheManager.loadFromSwing(
            posesData: swing.poses,
            clubsData: swing.clubs,
            phasesData: swing.phases,
            ballsData: swing.balls,
            metricsData: swing.metrics,
            poses3DData: swing.poses3D,
            analysisResultData: swing.analysisCache,
            frameRate: swing.frameRate
        )

        // Sync local properties from cache manager
        syncFromCacheManager()
        hasReadAnalysis = true
        analysisRead = reading

        // Update trail cache for high-performance rendering
        updateTrailCache()

        // Load audio impact data from swing model (not in cache manager)
        loadAudioImpactData()

        #if DEBUG
            if UserPreferences.shared.verboseLogging {
                AppLog.processing
                    .debug(
                        "Loaded analysis cache via manager: \(self.frameCache.count, privacy: .public) frames, version \(self.cacheVersion, privacy: .public)"
                    )
                logFrameCacheStats()
            }
        #endif

        videoSignposter.endInterval("LoadAnalysisCache", signpostState)
    }

    /// Sync local properties from cache manager after loading
    private func syncFromCacheManager() {
        // Copy values from cache manager to local properties for API compatibility
        self.frameCache = cacheManager.frameCache
        self.cacheVersion = cacheManager.cacheVersion
        self.ballFlight = cacheManager.ballFlight
        self.shotOutcome = cacheManager.shotOutcome
        self.swingMetrics = cacheManager.metrics
        self.validationResult = cacheManager.validationResult
        self.pipelineMetrics = cacheManager.pipelineMetrics
        self.detectedCameraView = cacheManager.detectedCameraView
        self.cameraViewConfidence = cacheManager.cameraViewConfidence

        // Always, so a note goes when the swing has been analysed again
        self.analysisNotice = cacheManager.errorMessage
    }

    /// Reload all analysis data (call after processing completes)
    func reloadAnalysisData() {
        videoDebugLogger.notice("Reloading analysis data")
        Task {
            await loadAnalysisCache()
        }
    }

    /// An analysis is stored and it is the one read: only then is "no swing" known. A swing not
    /// analysed yet has been "read" too, with nothing in it.
    var hasReadAStoredAnalysis: Bool {
        hasReadAnalysis && analysisStored == analysisRead && (swing.analysisCache != nil || swing.clubs != nil)
    }

    /// Reads the swing's analysis again when it is not the one read last.
    ///
    /// A view model is kept and handed out again for the same swing (`ViewModelStore`), and it
    /// reads the analysis once, when it is made. One made before the analysis had ended (a
    /// replay makes one the moment a swing is saved) stayed empty: the swing, analysed since,
    /// opened as "This swing hasn't been analysed yet" until five others had been opened or the
    /// app was started again (22 Nov 2026). Called whenever a kept view model is handed out.
    func reloadAnalysisIfChanged() {
        guard hasReadAnalysis, !swing.isProcessing, analysisStored != analysisRead else { return }
        reloadAnalysisData()
    }

    /// Whether re-analysis is currently in progress
    var isReanalyzing = false

    /// Load audio impact detection data from the swing model
    private func loadAudioImpactData() {
        // Load audio impact time
        if let audioTime = swing.audioImpactTime {
            self.audioImpactTime = audioTime
            appDebug(.playback, "🎙️ Loaded audio impact time: \(CMTimeGetSeconds(audioTime))s")
        }

        // Load fused impact detection
        if let fusedData = swing.fusedImpactData {
            do {
                self.fusedImpactDetection = try JSONDecoder().decode(
                    FusedImpactDetection.self,
                    from: fusedData
                )
                if let fused = fusedImpactDetection {
                    appDebug(.playback, "🎙️ Loaded fused impact: \(CMTimeGetSeconds(fused.timestamp))s " +
                        "[\(fused.primarySource.rawValue)]")

                    if let delta = fused.audioMLDelta {
                        appDebug(.playback, "🎙️ Audio-ML delta: \(String(format: "%.1f", delta * 1000))ms")
                    }
                }
            } catch {
                appError(.playback, "Failed to decode fused impact data: \(error)")
            }
        }
    }

    /// Log detailed frame cache statistics for debugging
    private func logFrameCacheStats() {
        let framesWithPoses = frameCache.values.count(where: { $0.pose != nil })
        let framesWithClubs = frameCache.values.count(where: { $0.club != nil })
        let framesWithPhases = frameCache.values.count(where: { $0.phase != nil })
        let framesWithBalls = frameCache.values.count(where: { $0.ball != nil })

        videoDebugLogger
            .notice(
                "📊 Frame Cache Stats — total: \(self.frameCache.count), poses: \(framesWithPoses), clubs: \(framesWithClubs), phases: \(framesWithPhases), balls: \(framesWithBalls)"
            )

        if framesWithClubs > 0 {
            let clubFrames = frameCache.values.compactMap(\.club).sorted { $0.frameIndex < $1.frameIndex }
            let clubsWithHead = clubFrames.count(where: { $0.clubHead != nil })
            let clubsWithGrip = clubFrames.count(where: { $0.grip != nil })
            let clubsWithShaft = clubFrames.count(where: { $0.shaft != nil })
            videoDebugLogger
                .notice(
                    "📊 Club details — frames: \(clubFrames.count), withHead: \(clubsWithHead), withShaft: \(clubsWithShaft), withGrip: \(clubsWithGrip)"
                )

            // Sample first club to see component types
            if let firstClub = clubFrames.first {
                let componentTypes = firstClub.components.map(\.type.rawValue).joined(separator: ", ")
                videoDebugLogger
                    .notice("📊 Sample club[0] components: [\(componentTypes)] count=\(firstClub.components.count)")
            }
        } else {
            videoDebugLogger.notice("📊 No club detections in cache!")
        }
    }

    // MARK: - Cache Properties (for extensions)

    @ObservationIgnored
    var clubDetectionCache: ClubDetection?
    @ObservationIgnored
    var clubDetectionCacheTime: TimeInterval = -1
    @ObservationIgnored
    var keyPhaseFramesCache: [(phase: SwingPhase, frameIndex: Int, timestamp: TimeInterval)] = []
    @ObservationIgnored
    var keyPhaseFramesCacheVersion: Int = -1

    /// Clean up all active resources. Must be called from SwiftUI .onDisappear
    /// instead of deinit, because Swift 6 deinit is nonisolated and cannot safely
    /// access @MainActor properties (will crash if deallocated on a background thread).
    func cleanup() {
        if playbackController != nil { resumeTime = currentTime }
        pose3DTask?.cancel()
        activeTasks.forEach { $0.cancel() }
        activeTasks.removeAll()

        // Explicitly clean up PlaybackController observers before releasing
        playbackController?.cleanup()
        playbackController = nil
    }
}
