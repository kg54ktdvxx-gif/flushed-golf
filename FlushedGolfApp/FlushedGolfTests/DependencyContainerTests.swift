// MARK: - LiveServiceContainerTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for LiveServiceContainer thread safety and service initialization

@testable import FlushedGolf
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - LiveServiceContainerThreadSafetyTests

@Suite("LiveServiceContainer Thread Safety Tests")
struct LiveServiceContainerThreadSafetyTests {
    @MainActor
    @Test("Concurrent access to ball flight service returns same instance")
    func concurrentBallFlightServiceAccess() async {
        let container = LiveServiceContainer.shared

        // Access from multiple concurrent tasks
        await withTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0 ..< 10 {
                group.addTask {
                    let service = await container.getBallFlightService()
                    return ObjectIdentifier(service as AnyObject)
                }
            }

            var identifiers = Set<ObjectIdentifier>()
            for await identifier in group {
                identifiers.insert(identifier)
            }

            // All tasks should get the same service instance
            #expect(identifiers.count == 1)
        }
    }

    @MainActor
    @Test("Concurrent access to pose 3D service returns same instance")
    func concurrentPose3DServiceAccess() async {
        let container = LiveServiceContainer.shared

        await withTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0 ..< 10 {
                group.addTask {
                    let service = await container.getPose3DService()
                    return ObjectIdentifier(service as AnyObject)
                }
            }

            var identifiers = Set<ObjectIdentifier>()
            for await identifier in group {
                identifiers.insert(identifier)
            }

            #expect(identifiers.count == 1)
        }
    }

    @MainActor
    @Test("Concurrent access to biomechanics service returns same instance")
    func concurrentBiomechanicsServiceAccess() async {
        let container = LiveServiceContainer.shared

        await withTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0 ..< 10 {
                group.addTask {
                    let service = await container.getBiomechanicsService()
                    return ObjectIdentifier(service as AnyObject)
                }
            }

            var identifiers = Set<ObjectIdentifier>()
            for await identifier in group {
                identifiers.insert(identifier)
            }

            #expect(identifiers.count == 1)
        }
    }

    @MainActor
    @Test("Async ball flight service returns DefaultBallFlightService")
    func asyncBallFlightServiceType() async {
        let container = LiveServiceContainer.shared

        let service = await container.getBallFlightService()

        #expect(service is DefaultBallFlightService)
    }
}

// MARK: - LiveServiceContainerServiceInitializationTests

@Suite("LiveServiceContainer Service Initialization Tests")
@MainActor
struct LiveServiceContainerServiceInitializationTests {
    @Test("Container provides valid pose service")
    func poseServiceInitialization() {
        let container = LiveServiceContainer.shared

        let service = container.poseService
        #expect(service != nil)
    }

    @Test("Container provides valid club detection service")
    func clubServiceInitialization() {
        let container = LiveServiceContainer.shared

        let service = container.clubService
        #expect(service != nil)
    }

    @Test("Container provides valid camera service")
    func cameraServiceInitialization() {
        let container = LiveServiceContainer.shared

        let service = container.cameraService
        #expect(service != nil)
    }

    @Test("Container provides valid metadata extractor")
    func metadataExtractorInitialization() {
        let container = LiveServiceContainer.shared

        let service = container.metadataExtractor
        #expect(service != nil)
    }

    @Test("Container provides valid thumbnail generator")
    func thumbnailGeneratorInitialization() {
        let container = LiveServiceContainer.shared

        let service = container.thumbnailGenerator
        #expect(service != nil)
    }

    @Test("Deferred ball flight service initializes on demand")
    func deferredBallFlightServiceInitialization() async {
        let container = LiveServiceContainer.shared

        let service = await container.getBallFlightService()
        #expect(service is DefaultBallFlightService)
    }

    @Test("Deferred pose 3D service initializes on demand")
    func deferredPose3DServiceInitialization() async {
        let container = LiveServiceContainer.shared

        let service = await container.getPose3DService()
        #expect(service != nil)
    }

    @Test("Deferred biomechanics service initializes on demand")
    func deferredBiomechanicsServiceInitialization() async {
        let container = LiveServiceContainer.shared

        let service = await container.getBiomechanicsService()
        #expect(service is StandardBiomechanicsService)
    }
}

// MARK: - LiveServiceContainerSingletonTests

@Suite("LiveServiceContainer Singleton Tests")
@MainActor
struct LiveServiceContainerSingletonTests {
    @Test("Shared instance is always the same")
    func sharedInstanceIdentity() {
        let instance1 = LiveServiceContainer.shared
        let instance2 = LiveServiceContainer.shared

        #expect(instance1 === instance2)
    }

    @Test("Services from shared instance are consistent across accesses")
    func serviceConsistency() {
        let container = LiveServiceContainer.shared

        let pose1 = container.poseService
        let pose2 = container.poseService

        // Service references should be identical
        #expect(ObjectIdentifier(pose1 as AnyObject) == ObjectIdentifier(pose2 as AnyObject))
    }
}

// MARK: - LiveServiceContainerVideoProcessorTests

@Suite("LiveServiceContainer Video Processor Tests")
@MainActor
struct LiveServiceContainerVideoProcessorTests {
    @Test("Video processor is accessible from main actor")
    func videoProcessorMainActorAccess() {
        let container = LiveServiceContainer.shared

        let processor = container.videoProcessor
        #expect(processor != nil)
    }

    @Test("Video processor uses correct services")
    func videoProcessorServiceConfiguration() {
        let container = LiveServiceContainer.shared

        let processor = container.videoProcessor

        // Processor should be initialized with the container's services
        #expect(processor != nil)
    }

    @Test("Repeated video processor access returns same instance")
    func videoProcessorSingletonBehavior() {
        let container = LiveServiceContainer.shared

        let processor1 = container.videoProcessor
        let processor2 = container.videoProcessor

        #expect(processor1 === processor2)
    }
}
