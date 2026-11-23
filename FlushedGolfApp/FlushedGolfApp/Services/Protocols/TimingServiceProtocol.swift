import Foundation

// MARK: - TimingToken

/// Unique identifier for a scheduled timing action.
/// Use this token to cancel or modify scheduled actions.
public struct TimingToken: Hashable, Sendable {
    public let id: UUID

    public init() {
        self.id = UUID()
    }

    init(id: UUID) {
        self.id = id
    }
}

// MARK: - TimingServiceProtocol

/// Consolidated timing and scheduling service.
/// Replaces scattered Timer, Task.sleep, and DispatchSourceTimer usages
/// with a unified, lifecycle-aware timing system.
///
/// ## Features
/// - Unified scheduling API for all timer needs
/// - Lifecycle-aware pause/resume for app backgrounding
/// - Proper cancellation handling
/// - Swift Concurrency native (async/await)
///
/// ## Usage
/// ```swift
/// // Schedule repeating action
/// let token = timingService.scheduleRepeating(
///     interval: 1.0,
///     tolerance: 0.1
/// ) {
///     await updateUI()
/// }
///
/// // Cancel when done
/// timingService.cancel(token)
///
/// // App backgrounding
/// await timingService.pauseAll()
///
/// // App foregrounding
/// await timingService.resumeAll()
/// ```
@MainActor
public protocol TimingServiceProtocol: Sendable {
    /// Schedule a repeating action at a fixed interval.
    /// - Parameters:
    ///   - interval: Time between executions in seconds
    ///   - tolerance: Allowed timing variance for power efficiency (default: 10% of interval)
    ///   - action: The async action to execute
    /// - Returns: Token for cancellation
    func scheduleRepeating(
        interval: TimeInterval,
        tolerance: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken

    /// Schedule a one-time delayed action.
    /// - Parameters:
    ///   - delay: Delay before execution in seconds
    ///   - action: The async action to execute
    /// - Returns: Token for cancellation
    func scheduleDelayed(
        delay: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken

    /// Schedule a debounced action (only executes after input stops).
    /// - Parameters:
    ///   - delay: Time to wait after last trigger before executing
    ///   - identifier: Unique identifier to coalesce multiple triggers
    ///   - action: The async action to execute
    /// - Returns: Token for cancellation
    func scheduleDebounced(
        delay: TimeInterval,
        identifier: String,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken

    /// Cancel a scheduled action.
    /// - Parameter token: The token returned when scheduling
    func cancel(_ token: TimingToken)

    /// Cancel all actions with a specific identifier.
    /// - Parameter identifier: The identifier used when scheduling
    func cancelAll(identifier: String)

    /// Pause all scheduled actions (e.g., when app backgrounds).
    /// Actions will resume from where they left off when `resumeAll()` is called.
    func pauseAll()

    /// Resume all paused actions (e.g., when app foregrounds).
    func resumeAll()

    /// Check if service is currently paused.
    var isPaused: Bool { get }

    /// Number of active scheduled actions.
    var activeCount: Int { get }
}

// MARK: - Convenience Extensions

extension TimingServiceProtocol {
    /// Schedule a repeating action with default tolerance (10% of interval).
    public func scheduleRepeating(
        interval: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        scheduleRepeating(
            interval: interval,
            tolerance: interval * 0.1,
            action: action
        )
    }
}
