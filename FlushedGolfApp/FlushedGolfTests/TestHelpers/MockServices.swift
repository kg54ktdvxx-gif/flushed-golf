// MARK: - MockServices.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Mock implementations of DI protocols for unit testing

import AVFoundation
@testable import FlushedGolf
import FlushedGolfCore
import Foundation
import Testing
import UIKit

// MARK: - MockVideoProcessingService

@MainActor
final class MockVideoProcessingService: VideoProcessingServiceProtocol {
    var isProcessing = false
    var progress: Double = 0.0
    var shouldFail = false
    var processSwingCallCount = 0

    func processSwing(_ swing: RecordedSwing) async throws {
        processSwingCallCount += 1
        if shouldFail {
            throw ProcessingError.extractionFailed
        }
        isProcessing = true
        defer { isProcessing = false }
        progress = 1.0
    }
}

// MARK: - MockTimingService

/// Mock timing service for testing time-dependent code without real delays
@MainActor
final class MockTimingService: TimingServiceProtocol {
    // MARK: - Tracking Properties

    /// All scheduled delays (for verification)
    private(set) var scheduledDelays: [(delay: TimeInterval, id: UUID)] = []

    /// All scheduled intervals (for verification)
    private(set) var scheduledIntervals: [(interval: TimeInterval, id: UUID)] = []

    /// All cancelled tokens
    private(set) var cancelledTokens: [UUID] = []

    /// Pending callbacks keyed by token ID
    private var pendingCallbacks: [UUID: @Sendable () async -> Void] = [:]

    // MARK: - Control Properties

    /// When true, immediately executes callbacks instead of storing them
    var executeImmediately = false

    /// Current simulated time
    var currentTime: TimeInterval = 0

    /// Whether the service is paused
    private(set) var isPaused: Bool = false

    /// Number of active scheduled actions
    var activeCount: Int {
        pendingCallbacks.count
    }

    // MARK: - TimingServiceProtocol

    func scheduleDelayed(delay: TimeInterval, action: @Sendable @escaping () async -> Void) -> TimingToken {
        let token = TimingToken()
        scheduledDelays.append((delay, token.id))

        if executeImmediately {
            Task { await action() }
        } else {
            pendingCallbacks[token.id] = action
        }

        return token
    }

    func scheduleRepeating(
        interval: TimeInterval,
        tolerance: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        let token = TimingToken()
        scheduledIntervals.append((interval, token.id))

        if executeImmediately {
            Task { await action() }
        } else {
            pendingCallbacks[token.id] = action
        }

        return token
    }

    func scheduleDebounced(
        delay: TimeInterval,
        identifier: String,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        let token = TimingToken()
        scheduledDelays.append((delay, token.id))

        if executeImmediately {
            Task { await action() }
        } else {
            pendingCallbacks[token.id] = action
        }

        return token
    }

    func cancel(_ token: TimingToken) {
        cancelledTokens.append(token.id)
        pendingCallbacks.removeValue(forKey: token.id)
    }

    func cancelAll(identifier: String) {
        // In a real implementation, we'd track identifiers
    }

    func pauseAll() {
        isPaused = true
    }

    func resumeAll() {
        isPaused = false
    }

    // MARK: - Test Helpers

    /// Fire a specific pending callback
    func fire(tokenId: UUID) async {
        if let callback = pendingCallbacks[tokenId] {
            await callback()
        }
    }

    /// Fire all pending callbacks
    func fireAll() async {
        for callback in pendingCallbacks.values {
            await callback()
        }
    }

    /// Advance simulated time and fire callbacks that should have triggered
    func advance(by seconds: TimeInterval) async {
        currentTime += seconds
        // In a more sophisticated mock, we'd track scheduled times and fire appropriately
    }

    /// Reset all tracking state
    func reset() {
        scheduledDelays.removeAll()
        scheduledIntervals.removeAll()
        cancelledTokens.removeAll()
        pendingCallbacks.removeAll()
        currentTime = 0
        isPaused = false
    }
}

// MARK: - MockManagerLifecycleRegistry

/// Mock manager lifecycle registry for testing lifecycle events
@MainActor
final class MockManagerLifecycleRegistry: ManagerLifecycleRegistryProtocol {
    // MARK: - Tracking Properties

    /// Registered managers
    private(set) var registeredManagers: [(identifier: String, priority: Int)] = []

    /// Unregistered identifiers
    private(set) var unregisteredIdentifiers: [String] = []

    /// Count of activateAll calls
    private(set) var activateAllCount = 0

    /// Count of deactivateAll calls
    private(set) var deactivateAllCount = 0

    /// Count of pauseAll calls
    private(set) var pauseAllCount = 0

    /// Count of resumeAll calls
    private(set) var resumeAllCount = 0

    /// Count of memoryWarning calls
    private(set) var memoryWarningCount = 0

    // MARK: - ManagerLifecycleRegistryProtocol

    func register(_ manager: any ManagerLifecycleProvider, priority: Int) {
        registeredManagers.append((manager.identifier, priority))
    }

    func unregister(identifier: String) {
        unregisteredIdentifiers.append(identifier)
    }

    func activateAll() async {
        activateAllCount += 1
    }

    func deactivateAll() async {
        deactivateAllCount += 1
    }

    func pauseAll() async {
        pauseAllCount += 1
    }

    func resumeAll() async {
        resumeAllCount += 1
    }

    func handleMemoryWarningAll() async {
        memoryWarningCount += 1
    }

    var registeredIdentifiers: [String] {
        get async {
            registeredManagers.map(\.identifier)
        }
    }

    var activeCount: Int {
        get async {
            registeredManagers.count
        }
    }

    // MARK: - Test Helpers

    func reset() {
        registeredManagers.removeAll()
        unregisteredIdentifiers.removeAll()
        activateAllCount = 0
        deactivateAllCount = 0
        pauseAllCount = 0
        resumeAllCount = 0
        memoryWarningCount = 0
    }
}


// MARK: - MockHapticService

/// Mock haptic service that tracks haptic events without triggering hardware
@MainActor
final class MockHapticService: HapticServiceProtocol {
    private(set) var lightImpactCount = 0
    private(set) var mediumImpactCount = 0
    private(set) var heavyImpactCount = 0
    private(set) var selectionChangedCount = 0
    private(set) var successCount = 0
    private(set) var warningCount = 0
    private(set) var errorCount = 0

    func lightImpact() {
        lightImpactCount += 1
    }

    func mediumImpact() {
        mediumImpactCount += 1
    }

    func heavyImpact() {
        heavyImpactCount += 1
    }

    func selectionChanged() {
        selectionChangedCount += 1
    }

    func success() {
        successCount += 1
    }

    func warning() {
        warningCount += 1
    }

    func error() {
        errorCount += 1
    }

    func reset() {
        lightImpactCount = 0
        mediumImpactCount = 0
        heavyImpactCount = 0
        selectionChangedCount = 0
        successCount = 0
        warningCount = 0
        errorCount = 0
    }
}

// MARK: - MockCameraService

/// Mock camera service for testing without actual camera access
@MainActor
final class MockCameraService: CameraServiceProtocol {
    var authorizationStatus: AVAuthorizationStatus = .authorized
    var captureSession: AVCaptureSession = .init()
    var isCapturing: Bool = false
    var frameRate: Double = 240.0

    func requestAuthorization() async -> Bool {
        authorizationStatus == .authorized
    }

    func startCapture() async throws {
        isCapturing = true
    }

    func stopCapture() {
        isCapturing = false
    }
}

// MARK: - MockMetadataExtractor

/// Mock metadata extractor for testing
final class MockMetadataExtractor: MetadataExtractorProtocol, @unchecked Sendable {
    let mockMetadata: ExtractedVideoMetadata

    init() {
        mockMetadata = ExtractedVideoMetadata(
            duration: 3.0,
            frameRate: 240.0,
            resolution: CGSize(width: 1920, height: 1080),
            creationDate: Date(),
            fileSize: 50_000_000
        )
    }

    func extractMetadata(from url: URL) async throws -> ExtractedVideoMetadata {
        mockMetadata
    }
}

// MARK: - MockThumbnailGenerator

/// Mock thumbnail generator for testing
final class MockThumbnailGenerator: ThumbnailGeneratorProtocol {
    func generateThumbnail(from url: URL, at time: TimeInterval, size: CGSize) async throws -> UIImage {
        UIImage()
    }

    func generateThumbnails(from url: URL, count: Int, size: CGSize) async throws -> [UIImage] {
        Array(repeating: UIImage(), count: count)
    }
}

// MARK: - MockUserPreferences

/// Mock user preferences for testing
@MainActor
final class MockUserPreferences: UserPreferencesProtocol {
    var hasCompletedOnboarding: Bool = false
    var isLeftHanded: Bool = false
    var handedness: Handedness = .right
    var preferredFrameRate: Int = 240
    var showSkeleton: Bool = true
    var showClubTrail: Bool = false
    var showBall: Bool = false
    var showBallFlight: Bool = false
    var showSwingPlane: Bool = false
    var showSpineAngle: Bool = false
    var isVoiceCoachEnabled: Bool = false
    var autoDetectFaults: Bool = true
    var personHeightMeters: Float?
    var showKinematicSequence: Bool = false
    var verboseLogging: Bool = false
    var lastClubCategory: String = "driver"
}

// MARK: - MockServiceContainer

/// Mock service container for testing with injectable mock services
@MainActor
final class MockServiceContainer: ServiceContainerProtocol, @unchecked Sendable {
    // MARK: - Mock Services

    let mockTimingService = MockTimingService()
    let mockManagerRegistry = MockManagerLifecycleRegistry()
    let mockHapticService = MockHapticService()
    let mockCameraService = MockCameraService()
    let mockMetadataExtractor = MockMetadataExtractor()
    let mockThumbnailGenerator = MockThumbnailGenerator()
    let mockUserPreferences = MockUserPreferences()

    // MARK: - ServiceContainerProtocol - Core ML Services

    var poseService: Pose2DService {
        fatalError("Pose service not available in mock container - use FlushedGolfCore tests for ML testing")
    }

    var clubService: ClubDetectionService {
        fatalError("Club service not available in mock container - use FlushedGolfCore tests for ML testing")
    }

    func getBallFlightService() async -> BallFlightService {
        fatalError("Ball flight service not available in mock container")
    }

    func getPose3DService() async -> Pose3DService {
        fatalError("Pose 3D service not available in mock container")
    }

    func getBiomechanicsService() async -> BiomechanicsService {
        fatalError("Biomechanics service not available in mock container")
    }

    // MARK: - ServiceContainerProtocol - App Services

    var cameraService: CameraServiceProtocol {
        mockCameraService
    }

    var metadataExtractor: MetadataExtractorProtocol {
        mockMetadataExtractor
    }

    var thumbnailGenerator: ThumbnailGeneratorProtocol {
        mockThumbnailGenerator
    }

    var userPreferences: UserPreferencesProtocol {
        mockUserPreferences
    }

    // MARK: - ServiceContainerProtocol - Infrastructure Services

    var timingService: TimingServiceProtocol {
        mockTimingService
    }

    var managerRegistry: ManagerLifecycleRegistryProtocol {
        mockManagerRegistry
    }

    var hapticService: HapticServiceProtocol {
        mockHapticService
    }

    var videoProcessor: any VideoProcessingServiceProtocol {
        mockVideoProcessor
    }

    let mockVideoProcessor: MockVideoProcessingService = MockVideoProcessingService()

    // MARK: - Test Helpers

    func reset() {
        mockTimingService.reset()
        mockManagerRegistry.reset()
        mockHapticService.reset()
    }
}
