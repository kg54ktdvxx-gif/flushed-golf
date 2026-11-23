import AVFoundation
import CoreImage
import Foundation
import UIKit

// MARK: - CameraServiceProtocol

/// Protocol for camera capture operations.
/// Abstracts AVFoundation camera access for testability.
@MainActor
public protocol CameraServiceProtocol: Sendable {
    /// Current authorization status
    var authorizationStatus: AVAuthorizationStatus { get }

    /// Request camera access permission
    func requestAuthorization() async -> Bool

    /// Start camera capture session
    func startCapture() async throws

    /// Stop camera capture session
    func stopCapture()

    /// Current capture session (for preview layer)
    var captureSession: AVCaptureSession { get }

    /// Whether capture is currently active
    var isCapturing: Bool { get }

    /// Current frame rate
    var frameRate: Double { get }
}

// MARK: - MetadataExtractorProtocol

/// Protocol for extracting video metadata.
public protocol MetadataExtractorProtocol: Sendable {
    /// Extract metadata from a video URL
    func extractMetadata(from url: URL) async throws -> ExtractedVideoMetadata
}

// MARK: - ExtractedVideoMetadata

/// Video metadata extracted from file
public struct ExtractedVideoMetadata: Sendable, Equatable {
    public let duration: TimeInterval
    public let frameRate: Double
    public let resolution: CGSize
    public let creationDate: Date?
    public let fileSize: Int64

    public init(
        duration: TimeInterval,
        frameRate: Double,
        resolution: CGSize,
        creationDate: Date?,
        fileSize: Int64
    ) {
        self.duration = duration
        self.frameRate = frameRate
        self.resolution = resolution
        self.creationDate = creationDate
        self.fileSize = fileSize
    }
}

// MARK: - ThumbnailGeneratorProtocol

/// Protocol for generating video thumbnails.
public protocol ThumbnailGeneratorProtocol: Sendable {
    /// Generate a thumbnail at a specific time
    func generateThumbnail(
        from url: URL,
        at time: TimeInterval,
        size: CGSize
    ) async throws -> UIImage

    /// Generate multiple thumbnails at regular intervals
    func generateThumbnails(
        from url: URL,
        count: Int,
        size: CGSize
    ) async throws -> [UIImage]
}

// MARK: - UserPreferencesProtocol

/// Protocol for user preferences storage.
/// Abstracts UserDefaults for testability.
@MainActor
public protocol UserPreferencesProtocol: Sendable {
    // MARK: - Onboarding

    var hasCompletedOnboarding: Bool { get set }

    // MARK: - Capture Settings

    var isLeftHanded: Bool { get set }
    var handedness: Handedness { get set }
    var preferredFrameRate: Int { get set }

    // MARK: - Overlay Settings

    var showSkeleton: Bool { get set }
    var showClubTrail: Bool { get set }
    var showBall: Bool { get set }
    var showBallFlight: Bool { get set }
    var showSwingPlane: Bool { get set }
    var showSpineAngle: Bool { get set }

    // MARK: - Voice Coach

    var isVoiceCoachEnabled: Bool { get set }
    var autoDetectFaults: Bool { get set }

    // MARK: - Body Measurements

    /// Person height in meters for 3D pose scaling (nil = use 1.75m default)
    var personHeightMeters: Float? { get }

    // MARK: - Advanced

    var showKinematicSequence: Bool { get set }
    var verboseLogging: Bool { get set }
    var lastClubCategory: String { get set }
}

// MARK: - Handedness

/// User handedness preference
public enum Handedness: String, Sendable, Codable, CaseIterable {
    case left
    case right
}

// MARK: - HapticServiceProtocol

/// Protocol for haptic feedback.
/// Abstracts UIKit haptics for testability.
@MainActor
public protocol HapticServiceProtocol: Sendable {
    /// Light impact feedback
    func lightImpact()

    /// Medium impact feedback
    func mediumImpact()

    /// Heavy impact feedback
    func heavyImpact()

    /// Success notification
    func success()

    /// Warning notification
    func warning()

    /// Error notification
    func error()

    /// Selection changed feedback
    func selectionChanged()
}
