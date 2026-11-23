import Foundation

// MARK: - ManagerLifecycleProvider

/// Protocol for services/managers that need lifecycle management.
/// Implement this to participate in app-wide lifecycle events
/// (backgrounding, foregrounding, memory warnings, etc.).
///
/// ## Usage
/// ```swift
/// final class SessionManager: ManagerLifecycleProvider {
///     var isActive: Bool { session.isRunning }
///
///     func activate() async {
///         session.activate()
///     }
///
///     func deactivate() async {
///         // Clean up resources
///     }
///
///     func handleMemoryWarning() async {
///         // Release caches
///     }
/// }
/// ```
@MainActor
protocol ManagerLifecycleProvider: AnyObject, Sendable {
    /// Unique identifier for this manager
    var identifier: String { get }

    /// Whether the manager is currently active
    var isActive: Bool { get }

    /// Activate the manager (called on app launch or foreground)
    func activate() async

    /// Deactivate the manager (called on app termination)
    func deactivate() async

    /// Pause operations (called when app backgrounds)
    func pause() async

    /// Resume operations (called when app foregrounds)
    func resume() async

    /// Handle memory warning (release caches, reduce footprint)
    func handleMemoryWarning() async
}

// MARK: - Default Implementations

extension ManagerLifecycleProvider {
    /// Default identifier using type name
    var identifier: String {
        String(describing: type(of: self))
    }

    /// Default pause implementation (no-op)
    func pause() async {}

    /// Default resume implementation (no-op)
    func resume() async {}

    /// Default memory warning handler (no-op)
    func handleMemoryWarning() async {}
}

// MARK: - ManagerLifecycleRegistryProtocol

/// Central registry for coordinating lifecycle events across all managers.
/// Ensures consistent ordering and error handling for lifecycle transitions.
///
/// ## Usage
/// ```swift
/// // Register managers at startup
/// managerRegistry.register(watchConnectivityManager)
/// managerRegistry.register(devicePairingManager)
///
/// // App lifecycle events
/// func sceneDidBecomeActive() {
///     Task { await managerRegistry.resumeAll() }
/// }
///
/// func sceneWillResignActive() {
///     Task { await managerRegistry.pauseAll() }
/// }
///
/// func applicationDidReceiveMemoryWarning() {
///     Task { await managerRegistry.handleMemoryWarningAll() }
/// }
/// ```
@MainActor
protocol ManagerLifecycleRegistryProtocol: Sendable {
    /// Register a manager for lifecycle coordination.
    /// - Parameters:
    ///   - manager: The manager to register
    ///   - priority: Activation order (lower = earlier). Default: 100
    func register(_ manager: any ManagerLifecycleProvider, priority: Int)

    /// Unregister a manager.
    /// - Parameter identifier: The manager's identifier
    func unregister(identifier: String)

    /// Activate all registered managers in priority order.
    func activateAll() async

    /// Deactivate all registered managers in reverse priority order.
    func deactivateAll() async

    /// Pause all registered managers.
    func pauseAll() async

    /// Resume all registered managers.
    func resumeAll() async

    /// Notify all managers of memory warning.
    func handleMemoryWarningAll() async

    /// Get list of registered manager identifiers.
    var registeredIdentifiers: [String] { get async }

    /// Get count of active managers.
    var activeCount: Int { get async }
}

// MARK: - Convenience Extensions

extension ManagerLifecycleRegistryProtocol {
    /// Register a manager with default priority.
    func register(_ manager: any ManagerLifecycleProvider) {
        register(manager, priority: 100)
    }
}
