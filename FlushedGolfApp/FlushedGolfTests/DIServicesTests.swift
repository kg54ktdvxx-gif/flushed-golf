// MARK: - DIServicesTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for Dependency Injection infrastructure

@testable import FlushedGolf
import Foundation
import Testing

// MARK: - TimingServiceTests

@Suite("TimingService Tests")
struct TimingServiceTests {
    @Test("scheduleDelayed creates token and stores callback")
    @MainActor
    func testScheduleDelayed() {
        let mockService = MockTimingService()

        let token = mockService.scheduleDelayed(delay: 1.0) {}

        #expect(!mockService.cancelledTokens.contains(token.id))
        #expect(mockService.scheduledDelays.count == 1)
        #expect(mockService.scheduledDelays[0].delay == 1.0)
    }

    @Test("scheduleDelayed executes immediately when configured")
    @MainActor
    func scheduleDelayedImmediate() async throws {
        let mockService = MockTimingService()
        mockService.executeImmediately = true

        // Use a class to track callback execution safely
        final class CallbackTracker: @unchecked Sendable {
            var executed = false
        }
        let tracker = CallbackTracker()

        _ = mockService.scheduleDelayed(delay: 1.0) {
            tracker.executed = true
        }

        // Give task time to execute (100ms to account for scheduler variance)
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(tracker.executed)
    }

    @Test("scheduleRepeating creates token")
    @MainActor
    func testScheduleRepeating() {
        let mockService = MockTimingService()

        let token = mockService.scheduleRepeating(interval: 0.5) {}

        #expect(!mockService.cancelledTokens.contains(token.id))
        #expect(mockService.scheduledIntervals.count == 1)
        #expect(mockService.scheduledIntervals[0].interval == 0.5)
    }

    @Test("token cancellation works")
    @MainActor
    func tokenCancellation() {
        let mockService = MockTimingService()

        let token = mockService.scheduleDelayed(delay: 1.0) {}
        #expect(!mockService.cancelledTokens.contains(token.id))

        mockService.cancel(token)

        #expect(mockService.cancelledTokens.contains(token.id))
        #expect(mockService.cancelledTokens.count == 1)
    }

    @Test("fire triggers specific callback")
    @MainActor
    func fireCallback() async {
        let mockService = MockTimingService()

        // Use a class to track callback execution safely
        final class CallbackTracker: @unchecked Sendable {
            var callback1Executed = false
            var callback2Executed = false
        }
        let tracker = CallbackTracker()

        let token1 = mockService.scheduleDelayed(delay: 1.0) {
            tracker.callback1Executed = true
        }
        _ = mockService.scheduleDelayed(delay: 2.0) {
            tracker.callback2Executed = true
        }

        // Fire only the first callback using the token's id
        await mockService.fire(tokenId: token1.id)

        #expect(tracker.callback1Executed)
        #expect(!tracker.callback2Executed)
    }

    @Test("reset clears all state")
    @MainActor
    func testReset() {
        let mockService = MockTimingService()

        _ = mockService.scheduleDelayed(delay: 1.0) {}
        _ = mockService.scheduleRepeating(interval: 0.5) {}
        mockService.currentTime = 100

        mockService.reset()

        #expect(mockService.scheduledDelays.isEmpty)
        #expect(mockService.scheduledIntervals.isEmpty)
        #expect(mockService.currentTime == 0)
    }
}

// MARK: - ManagerLifecycleRegistryTests

@Suite("ManagerLifecycleRegistry Tests")
struct ManagerLifecycleRegistryTests {
    @Test("register adds manager with priority")
    @MainActor
    func testRegister() {
        let registry = MockManagerLifecycleRegistry()
        let manager = TestManager(identifier: "TestManager")

        registry.register(manager, priority: 50)

        #expect(registry.registeredManagers.count == 1)
        #expect(registry.registeredManagers[0].identifier == "TestManager")
        #expect(registry.registeredManagers[0].priority == 50)
    }

    @Test("unregister tracks identifier")
    @MainActor
    func testUnregister() {
        let registry = MockManagerLifecycleRegistry()

        registry.unregister(identifier: "SomeManager")

        #expect(registry.unregisteredIdentifiers.contains("SomeManager"))
    }

    @Test("lifecycle methods increment counters")
    @MainActor
    func lifecycleMethods() async {
        let registry = MockManagerLifecycleRegistry()

        await registry.activateAll()
        await registry.pauseAll()
        await registry.resumeAll()
        await registry.handleMemoryWarningAll()
        await registry.deactivateAll()

        #expect(registry.activateAllCount == 1)
        #expect(registry.pauseAllCount == 1)
        #expect(registry.resumeAllCount == 1)
        #expect(registry.memoryWarningCount == 1)
        #expect(registry.deactivateAllCount == 1)
    }

    @Test("registeredIdentifiers returns all identifiers")
    @MainActor
    func testRegisteredIdentifiers() async {
        let registry = MockManagerLifecycleRegistry()
        registry.register(TestManager(identifier: "Manager1"), priority: 10)
        registry.register(TestManager(identifier: "Manager2"), priority: 20)

        let identifiers = await registry.registeredIdentifiers

        #expect(identifiers.count == 2)
        #expect(identifiers.contains("Manager1"))
        #expect(identifiers.contains("Manager2"))
    }
}

// MARK: - ServiceContainerTests

@Suite("ServiceContainer Tests")
struct ServiceContainerTests {
    @Test("MockServiceContainer provides mock services")
    @MainActor
    func mockContainer() {
        let container = MockServiceContainer()

        #expect(container.timingService is MockTimingService)
        #expect(container.managerRegistry is MockManagerLifecycleRegistry)
    }

    @Test("MockServiceContainer reset clears all mocks")
    @MainActor
    func containerReset() {
        let container = MockServiceContainer()

        // Add some state
        _ = container.mockTimingService.scheduleDelayed(delay: 1.0) {}
        container.mockManagerRegistry.register(TestManager(identifier: "Test"), priority: 100)

        container.reset()

        #expect(container.mockTimingService.scheduledDelays.isEmpty)
        #expect(container.mockManagerRegistry.registeredManagers.isEmpty)
    }
}


// MARK: - MockHapticServiceTests

@Suite("MockHapticService Tests")
struct MockHapticServiceTests {
    @Test("haptic methods increment counters")
    @MainActor
    func hapticMethods() {
        let haptics = MockHapticService()

        haptics.lightImpact()
        haptics.lightImpact()
        haptics.mediumImpact()
        haptics.heavyImpact()
        haptics.selectionChanged()

        #expect(haptics.lightImpactCount == 2)
        #expect(haptics.mediumImpactCount == 1)
        #expect(haptics.heavyImpactCount == 1)
        #expect(haptics.selectionChangedCount == 1)
    }

    @Test("notification methods increment counters")
    @MainActor
    func notifications() {
        let haptics = MockHapticService()

        haptics.success()
        haptics.warning()
        haptics.error()

        #expect(haptics.successCount == 1)
        #expect(haptics.warningCount == 1)
        #expect(haptics.errorCount == 1)
    }
}

// MARK: - TestManager

/// Simple test manager for lifecycle tests
@MainActor
private final class TestManager: ManagerLifecycleProvider {
    let identifier: String
    var isActive: Bool = false

    init(identifier: String) {
        self.identifier = identifier
    }

    func activate() async {
        isActive = true
    }

    func deactivate() async {
        isActive = false
    }

    func pause() async {}
    func resume() async {}
    func handleMemoryWarning() async {}
}

// MARK: - MetricsServiceTests

@Suite("MetricsService")
struct MetricsServiceTests {
    /// The system posts the thermal notification on a background queue. When the handler was tied
    /// to the main actor this trapped and took the app down mid-analysis (iPhone 17 Pro Max,
    /// 15 Nov 2026). A regression here crashes the test run rather than failing an expectation.
    @Test("A thermal state change posted off the main thread does not crash")
    func thermalChangeOffMainThread() async {
        await MainActor.run { MetricsService.shared.start() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
                continuation.resume()
            }
        }
        await MainActor.run { MetricsService.shared.stop() }
    }
}
