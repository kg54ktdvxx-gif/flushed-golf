import Foundation
import os.log

// MARK: - Default Manager Lifecycle Registry

/// MainActor-based implementation of `ManagerLifecycleRegistryProtocol`.
/// Coordinates lifecycle events across all registered managers.
///
/// ## Thread Safety
/// Uses MainActor isolation since all managers are UI-related.
///
/// ## Priority Ordering
/// Managers are activated in priority order (lowest first) and deactivated in reverse order.
/// This ensures dependencies are respected (e.g., logging activates before network managers).
///
/// ## Usage
/// ```swift
/// let registry = DefaultManagerLifecycleRegistry.shared
///
/// // Register at app startup
/// registry.register(analyticsManager, priority: ManagerPriority.critical)
/// registry.register(sessionManager, priority: ManagerPriority.connectivity)
///
/// // Activate all
/// await registry.activateAll()
///
/// // App lifecycle
/// await registry.pauseAll()   // on background
/// await registry.resumeAll()  // on foreground
/// ```
@MainActor
public final class DefaultManagerLifecycleRegistry: ManagerLifecycleRegistryProtocol {
    // MARK: - Singleton

    public static let shared = DefaultManagerLifecycleRegistry()

    // MARK: - Types

    private struct RegisteredManager {
        let manager: any ManagerLifecycleProvider
        let priority: Int
        let registeredAt: Date
    }

    // MARK: - Properties

    private var managers: [String: RegisteredManager] = [:]
    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "ManagerLifecycle")

    // MARK: - Initialization

    public init() {}

    // MARK: - ManagerLifecycleRegistryProtocol

    public var registeredIdentifiers: [String] {
        Array(managers.keys).sorted()
    }

    public var activeCount: Int {
        managers.values.count(where: { $0.manager.isActive })
    }

    func register(_ manager: any ManagerLifecycleProvider, priority: Int) {
        let identifier = manager.identifier

        if managers[identifier] != nil {
            logger.warning("Manager already registered: \(identifier), replacing")
        }

        managers[identifier] = RegisteredManager(
            manager: manager,
            priority: priority,
            registeredAt: Date()
        )

        logger.info("Registered manager: \(identifier), priority: \(priority)")
    }

    public func unregister(identifier: String) {
        if managers.removeValue(forKey: identifier) != nil {
            logger.info("Unregistered manager: \(identifier)")
        }
    }

    public func activateAll() async {
        let sortedManagers = managers.values.sorted { $0.priority < $1.priority }

        logger.info("Activating \(sortedManagers.count) managers...")

        for registered in sortedManagers {
            let startTime = CFAbsoluteTimeGetCurrent()
            await registered.manager.activate()
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            logger.debug("Activated \(registered.manager.identifier) in \(String(format: "%.2f", elapsed * 1000))ms")
        }

        logger.info("All managers activated")
    }

    public func deactivateAll() async {
        // Deactivate in reverse priority order
        let sortedManagers = managers.values.sorted { $0.priority > $1.priority }

        logger.info("Deactivating \(sortedManagers.count) managers...")

        for registered in sortedManagers {
            await registered.manager.deactivate()
            logger.debug("Deactivated \(registered.manager.identifier)")
        }

        logger.info("All managers deactivated")
    }

    public func pauseAll() async {
        let managersList = Array(managers.values)
        logger.info("Pausing \(managersList.count) managers...")

        for registered in managersList {
            await registered.manager.pause()
        }

        logger.info("All managers paused")
    }

    public func resumeAll() async {
        // Resume in priority order
        let sortedManagers = managers.values.sorted { $0.priority < $1.priority }
        logger.info("Resuming \(sortedManagers.count) managers...")

        for registered in sortedManagers {
            await registered.manager.resume()
        }

        logger.info("All managers resumed")
    }

    public func handleMemoryWarningAll() async {
        let managersList = Array(managers.values)
        logger.warning("Memory warning - notifying \(managersList.count) managers")

        for registered in managersList {
            await registered.manager.handleMemoryWarning()
        }

        logger.info("Memory warning handling complete")
    }
}
