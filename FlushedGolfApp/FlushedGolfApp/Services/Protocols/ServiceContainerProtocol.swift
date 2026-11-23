import FlushedGolfCore
import Foundation

// MARK: - VideoProcessingServiceProtocol

/// Protocol for video processing / swing analysis pipeline.
/// Enables mock injection for ViewModel tests that trigger analysis.
@MainActor
protocol VideoProcessingServiceProtocol: AnyObject, Sendable {
    var isProcessing: Bool { get }
    var progress: Double { get }
    func processSwing(_ swing: RecordedSwing) async throws
}

// MARK: - ServiceContainerProtocol

/// Protocol defining the contract for dependency injection containers.
/// Enables both production (`LiveServiceContainer`) and test (`MockServiceContainer`) implementations.
///
/// ## Usage
/// ```swift
/// // In views
/// @Environment(\.services) private var services
/// let pose = try await services.poseService.detectPose(in: buffer)
///
/// // In tests
/// let mockContainer = MockServiceContainer()
/// mockContainer.poseService = MockPoseService(poses: testPoses)
/// ```
@MainActor
protocol ServiceContainerProtocol: Sendable {
    // MARK: - Core ML Services

    /// 2D pose detection service (Apple Vision or custom model)
    var poseService: Pose2DService { get }

    /// Golf club detection/segmentation service
    var clubService: ClubDetectionService { get }



    // MARK: - Async-Loaded Services

    /// Ball flight analysis service (lazy loaded)
    func getBallFlightService() async -> BallFlightService

    /// 3D pose lifting service (lazy loaded)
    func getPose3DService() async -> Pose3DService

    /// Biomechanics analysis service (lazy loaded)
    func getBiomechanicsService() async -> BiomechanicsService

    // MARK: - App Services

    /// Camera capture service
    var cameraService: CameraServiceProtocol { get }

    /// Video metadata extraction
    var metadataExtractor: MetadataExtractorProtocol { get }

    /// Thumbnail generation
    var thumbnailGenerator: ThumbnailGeneratorProtocol { get }

    /// User preferences storage
    var userPreferences: UserPreferencesProtocol { get }

    // MARK: - Infrastructure Services

    /// Consolidated timing/scheduling service
    var timingService: TimingServiceProtocol { get }

    /// Manager lifecycle coordination
    var managerRegistry: ManagerLifecycleRegistryProtocol { get }

    /// Haptic feedback service
    var hapticService: HapticServiceProtocol { get }

    /// Video processing service (swing analysis pipeline)
    var videoProcessor: any VideoProcessingServiceProtocol { get }
}

// MARK: - Environment Key

import SwiftUI

// MARK: - ServiceContainerHolder

/// Wrapper to hold the service container for environment injection.
/// This allows the container to be accessed across actor boundaries.
@MainActor
private final class ServiceContainerHolder {
    static let shared = ServiceContainerHolder()
    let container: any ServiceContainerProtocol = LiveServiceContainer.shared
}

extension EnvironmentValues {
    /// Access the service container via SwiftUI Environment
    ///
    /// ## Usage
    /// ```swift
    /// struct MyView: View {
    ///     @Environment(\.services) private var services
    ///
    ///     var body: some View {
    ///         Button("Analyze") {
    ///             Task {
    ///                 let ballService = await services.getBallFlightService()
    ///                 // ...
    ///             }
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// - Important: Always inject the real container at the app root:
    /// ```swift
    /// ContentView()
    ///     .environment(\.services, LiveServiceContainer.shared)
    /// ```
    @Entry var services: any ServiceContainerProtocol = PlaceholderServiceContainer()
}

// MARK: - PlaceholderServiceContainer

/// Placeholder that crashes if accessed without proper injection.
/// This ensures the real container is always injected at the app root.
private final class PlaceholderServiceContainer: ServiceContainerProtocol, @unchecked Sendable {
    var poseService: Pose2DService {
        fatalError("ServiceContainer not injected. Use .environment(\\.services, LiveServiceContainer.shared)")
    }

    var clubService: ClubDetectionService {
        fatalError("ServiceContainer not injected")
    }

    func getBallFlightService() async -> BallFlightService {
        fatalError("ServiceContainer not injected")
    }

    func getPose3DService() async -> Pose3DService {
        fatalError("ServiceContainer not injected")
    }

    func getBiomechanicsService() async -> BiomechanicsService {
        fatalError("ServiceContainer not injected")
    }

    var cameraService: CameraServiceProtocol {
        fatalError("ServiceContainer not injected")
    }

    var metadataExtractor: MetadataExtractorProtocol {
        fatalError("ServiceContainer not injected")
    }

    var thumbnailGenerator: ThumbnailGeneratorProtocol {
        fatalError("ServiceContainer not injected")
    }

    var userPreferences: UserPreferencesProtocol {
        fatalError("ServiceContainer not injected")
    }

    var timingService: TimingServiceProtocol {
        fatalError("ServiceContainer not injected")
    }

    var managerRegistry: ManagerLifecycleRegistryProtocol {
        fatalError("ServiceContainer not injected")
    }

    var hapticService: HapticServiceProtocol {
        fatalError("ServiceContainer not injected")
    }

    var videoProcessor: any VideoProcessingServiceProtocol {
        fatalError("ServiceContainer not injected")
    }
}
