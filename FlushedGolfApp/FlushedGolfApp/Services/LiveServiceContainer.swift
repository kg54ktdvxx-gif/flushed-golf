import FlushedGolfCore
import Foundation
import os.log

// MARK: - LiveServiceContainer

/// Production implementation of `ServiceContainerProtocol`.
/// Provides all services needed by the app with proper lifecycle management.
///
/// This is the sole service container for all app code.
///
/// ## Thread Safety
/// The container itself is `Sendable`. Individual services handle their own thread safety.
/// Some services require MainActor access - use the async accessors for those.
///
/// ## Usage
/// ```swift
/// // App entry point
/// @main
/// struct FlushedGolfApp: App {
///     var body: some Scene {
///         WindowGroup {
///             ContentView()
///                 .environment(\.services, LiveServiceContainer.shared)
///         }
///     }
/// }
/// ```
@MainActor
final class LiveServiceContainer: ServiceContainerProtocol {
    // MARK: - Singleton

    /// Shared instance for the app.
    static let shared = LiveServiceContainer()

    // MARK: - Lazy Loader

    private let lazyLoader = LazyServiceLoader()

    // MARK: - Core ML Services

    let poseService: Pose2DService
    let clubService: ClubDetectionService

    // MARK: - App Services (Lazy - accessed via existing singletons)

    var cameraService: CameraServiceProtocol {
        CameraServiceBridge.shared
    }

    var metadataExtractor: MetadataExtractorProtocol {
        MetadataExtractorBridge.shared
    }

    var thumbnailGenerator: ThumbnailGeneratorProtocol {
        ThumbnailGeneratorBridge.shared
    }

    var userPreferences: UserPreferencesProtocol {
        UserPreferencesBridge.shared
    }

    // MARK: - Infrastructure Services

    let timingService: TimingServiceProtocol
    let managerRegistry: ManagerLifecycleRegistryProtocol

    var hapticService: HapticServiceProtocol {
        HapticServiceBridge.shared
    }

    // MARK: - Video Processing

    /// Video processing service (lazy — depends on deferred services)
    private var _videoProcessor: VideoProcessingService?

    var videoProcessor: any VideoProcessingServiceProtocol {
        if let existing = _videoProcessor { return existing }

        let processor = VideoProcessingService(
            poseService: poseService,
            clubService: clubService,
            ballFlightService: DefaultBallFlightService.default,
            pose3DService: .learned,
            biomechanicsService: StandardBiomechanicsService()
        )
        _videoProcessor = processor
        return processor
    }

    // MARK: - Logger

    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "ServiceContainer")

    // MARK: - Initialization

    private init() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        logger.info("FlushedGolf v\(version) build \(build)")
        logger.info("Initializing LiveServiceContainer...")
        let startTime = CFAbsoluteTimeGetCurrent()

        // Core ML Services (from FlushedGolfCore)
        // HOTFIX: GolfPose22 unified model club extraction is not working (only 1.5% detection rate).
        // Falling back to separate 17-joint body pose + dedicated club keypoint model until fixed.
        self.poseService = .vision

        // Prefer keypoint pose model if available
        if YOLOPoseClubDetectionService.isKeypointModelAvailable {
            logger.info("Using keypoint model for club detection")
            self.clubService = .keypointPose(
                confidenceThreshold: AppConfiguration.ML.clubConfidenceThreshold,
                iouThreshold: AppConfiguration.ML.iouThreshold
            )
        } else {
            logger.warning("Keypoint model not available, using segmentation fallback")
            self.clubService = .yolo(
                confidenceThreshold: 0.15,
                iouThreshold: AppConfiguration.ML.iouThreshold
            )
        }

        // Infrastructure Services
        self.timingService = DefaultTimingService()
        self.managerRegistry = DefaultManagerLifecycleRegistry()

        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        logger.info("LiveServiceContainer initialized in \(String(format: "%.2f", elapsed * 1000))ms")
    }

    // MARK: - Async-Loaded Services

    func getBallFlightService() async -> BallFlightService {
        await lazyLoader.getBallFlightService()
    }

    func getPose3DService() async -> Pose3DService {
        await lazyLoader.getPose3DService()
    }

    func getBiomechanicsService() async -> BiomechanicsService {
        await lazyLoader.getBiomechanicsService()
    }
}

// MARK: - LazyServiceLoader

/// Actor-based lazy initialization for thread-safe deferred service creation.
private actor LazyServiceLoader {
    private var ballFlightService: BallFlightService?
    private var pose3DService: Pose3DService?
    private var biomechanicsService: BiomechanicsService?

    func getBallFlightService() -> BallFlightService {
        if let existing = ballFlightService { return existing }
        let service = DefaultBallFlightService.default
        ballFlightService = service
        return service
    }

    func getPose3DService() -> Pose3DService {
        if let existing = pose3DService { return existing }
        let service: Pose3DService = .learned
        pose3DService = service
        return service
    }

    func getBiomechanicsService() -> BiomechanicsService {
        if let existing = biomechanicsService { return existing }
        let service = StandardBiomechanicsService()
        biomechanicsService = service
        return service
    }
}

// MARK: - CameraServiceBridge

// These bridges provide protocol conformance for existing services.
// They use MainActor isolation to safely access the existing implementations.
// As services are migrated to support the protocols directly, these bridges will be removed.

@MainActor
private final class CameraServiceBridge: CameraServiceProtocol {
    static let shared = CameraServiceBridge()

    /// Real authorization status from AVCaptureDevice (not a stub)
    var authorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .video)
    }

    /// Request real camera authorization from the system
    func requestAuthorization() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// Stub — actual capture is handled by CameraService directly in CaptureViewModel
    func startCapture() async throws {}
    func stopCapture() {}

    /// Stable session instance (not recreated per access)
    private lazy var _captureSession = AVCaptureSession()
    var captureSession: AVCaptureSession {
        _captureSession
    }

    var isCapturing: Bool {
        false
    }

    /// Default frame rate matching CameraService (240fps for HFR capture)
    var frameRate: Double {
        240.0
    }
}

// MARK: - MetadataExtractorBridge

@MainActor
private final class MetadataExtractorBridge: MetadataExtractorProtocol {
    static let shared = MetadataExtractorBridge()
    private let extractor = MetadataExtractor()

    func extractMetadata(from url: URL) async throws -> ExtractedVideoMetadata {
        let result = try await extractor.extractMetadata(from: url)
        return ExtractedVideoMetadata(
            duration: result.duration,
            frameRate: result.frameRate,
            resolution: result.resolution,
            creationDate: nil,
            fileSize: result.fileSize
        )
    }
}

// MARK: - ThumbnailGeneratorBridge

@MainActor
private final class ThumbnailGeneratorBridge: ThumbnailGeneratorProtocol {
    static let shared = ThumbnailGeneratorBridge()
    private let generator = ThumbnailGenerator()

    func generateThumbnail(from url: URL, at time: TimeInterval, size: CGSize) async throws -> UIImage {
        let data = try await generator.generateThumbnail(for: url, atTime: time)
        guard let image = UIImage(data: data) else {
            throw ThumbnailError.compressionFailed
        }
        return image
    }

    func generateThumbnails(from url: URL, count: Int, size: CGSize) async throws -> [UIImage] {
        let dataArray = try await generator.generateMultipleThumbnails(for: url, count: count)
        return dataArray.compactMap { UIImage(data: $0) }
    }
}

// MARK: - UserPreferencesBridge

@MainActor
private final class UserPreferencesBridge: UserPreferencesProtocol {
    static let shared = UserPreferencesBridge()
    private var prefs: UserPreferences {
        UserPreferences.shared
    }

    var hasCompletedOnboarding: Bool {
        get { prefs.onboardingComplete }
        set { prefs.onboardingComplete = newValue }
    }

    var isLeftHanded: Bool {
        get { prefs.isLeftHanded }
        set { prefs.isLeftHanded = newValue }
    }

    var handedness: Handedness {
        get { Handedness(rawValue: prefs.handedness.rawValue) ?? .right }
        set { prefs.handedness = UserPreferences.Handedness(rawValue: newValue.rawValue) ?? .right }
    }

    var preferredFrameRate: Int {
        get { 240 }
        set { /* not implemented */ }
    }

    var showSkeleton: Bool {
        get { prefs.showSkeleton }
        set { prefs.showSkeleton = newValue }
    }

    var showClubTrail: Bool {
        get { prefs.showClubTrail }
        set { prefs.showClubTrail = newValue }
    }

    var showBall: Bool {
        get { prefs.showBall }
        set { prefs.showBall = newValue }
    }

    var showBallFlight: Bool {
        get { prefs.showBallFlight }
        set { prefs.showBallFlight = newValue }
    }

    var showSwingPlane: Bool {
        get { prefs.showSwingPlane }
        set { prefs.showSwingPlane = newValue }
    }

    var showSpineAngle: Bool {
        get { prefs.showSpineAngle }
        set { prefs.showSpineAngle = newValue }
    }

    var isVoiceCoachEnabled: Bool {
        get { prefs.isVoiceCoachEnabled }
        set { prefs.isVoiceCoachEnabled = newValue }
    }

    var autoDetectFaults: Bool {
        get { prefs.autoDetectFaults }
        set { prefs.autoDetectFaults = newValue }
    }

    var showKinematicSequence: Bool {
        get { prefs.showKinematicSequence }
        set { prefs.showKinematicSequence = newValue }
    }

    var verboseLogging: Bool {
        get { prefs.verboseLogging }
        set { prefs.verboseLogging = newValue }
    }

    var lastClubCategory: String {
        get { prefs.lastClubCategory }
        set { prefs.lastClubCategory = newValue }
    }

    var personHeightMeters: Float? {
        prefs.personHeightMeters
    }
}


// MARK: - HapticServiceBridge

@MainActor
private final class HapticServiceBridge: HapticServiceProtocol {
    static let shared = HapticServiceBridge()
    private var haptics: HapticManager {
        HapticManager.shared
    }

    func lightImpact() {
        haptics.lightImpact()
    }

    func mediumImpact() {
        haptics.mediumImpact()
    }

    func heavyImpact() {
        haptics.heavyImpact()
    }

    func success() {
        haptics.success()
    }

    func warning() {
        haptics.mediumImpact()
    } // Map to medium impact
    func error() {
        haptics.error()
    }

    func selectionChanged() {
        haptics.lightImpact()
    } // Map to light impact
}

// MARK: - Required Imports

import AVFoundation
import UIKit
