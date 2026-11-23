import Foundation
import os.log

// MARK: - Default Timing Service

/// MainActor-based implementation of `TimingServiceProtocol`.
/// Provides a unified, lifecycle-aware timing system that replaces
/// scattered Timer, Task.sleep, and DispatchSourceTimer usages.
///
/// ## Thread Safety
/// All operations are isolated to the MainActor for thread safety.
///
/// ## Lifecycle Awareness
/// Supports pause/resume for app backgrounding, preventing battery drain
/// and ensuring consistent behavior across app state transitions.
///
/// ## Usage
/// ```swift
/// let timing = DefaultTimingService.shared
///
/// // Repeating action
/// let token = timing.scheduleRepeating(interval: 1.0) {
///     await self.updateStats()
/// }
///
/// // Cleanup
/// timing.cancel(token)
/// ```
@MainActor
public final class DefaultTimingService: TimingServiceProtocol {
    // MARK: - Singleton

    public static let shared = DefaultTimingService()

    // MARK: - Types

    private struct ScheduledAction {
        let token: TimingToken
        let task: Task<Void, Never>
        let identifier: String?
        let createdAt: Date
    }

    // MARK: - Properties

    private var scheduledActions: [TimingToken: ScheduledAction] = [:]
    private var debounceTasks: [String: TimingToken] = [:]
    private var _isPaused = false
    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "TimingService")

    // MARK: - Initialization

    public init() {}

    // MARK: - TimingServiceProtocol

    public var isPaused: Bool {
        _isPaused
    }

    public var activeCount: Int {
        scheduledActions.count
    }

    public func scheduleRepeating(
        interval: TimeInterval,
        tolerance: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        let token = TimingToken()

        let task = Task { [weak self] in
            while !Task.isCancelled {
                // Check pause state
                if let self, self._isPaused {
                    try? await Task.sleep(for: .milliseconds(100))
                    continue
                }

                // Execute action
                await action()

                // Wait for next interval
                let sleepNanos = UInt64(interval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: sleepNanos)
            }
        }

        let scheduled = ScheduledAction(
            token: token,
            task: task,
            identifier: nil,
            createdAt: Date()
        )
        scheduledActions[token] = scheduled

        logger.debug("Scheduled repeating action: \(token.id), interval: \(interval)s")
        return token
    }

    public func scheduleDelayed(
        delay: TimeInterval,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        let token = TimingToken()

        let task = Task { [weak self] in
            let sleepNanos = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNanos)

            guard !Task.isCancelled else { return }

            // Check pause state - if paused, wait until resumed
            while let self, self._isPaused {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
            }

            await action()

            // Clean up after execution
            await MainActor.run { [weak self] in
                self?.scheduledActions.removeValue(forKey: token)
            }
        }

        let scheduled = ScheduledAction(
            token: token,
            task: task,
            identifier: nil,
            createdAt: Date()
        )
        scheduledActions[token] = scheduled

        logger.debug("Scheduled delayed action: \(token.id), delay: \(delay)s")
        return token
    }

    public func scheduleDebounced(
        delay: TimeInterval,
        identifier: String,
        action: @Sendable @escaping () async -> Void
    ) -> TimingToken {
        // Cancel existing debounce for this identifier
        if let existingToken = debounceTasks[identifier] {
            cancel(existingToken)
        }

        let token = TimingToken()
        debounceTasks[identifier] = token

        let task = Task { [weak self] in
            let sleepNanos = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNanos)

            guard !Task.isCancelled else { return }

            await action()

            // Clean up
            await MainActor.run { [weak self] in
                self?.scheduledActions.removeValue(forKey: token)
                if self?.debounceTasks[identifier] == token {
                    self?.debounceTasks.removeValue(forKey: identifier)
                }
            }
        }

        let scheduled = ScheduledAction(
            token: token,
            task: task,
            identifier: identifier,
            createdAt: Date()
        )
        scheduledActions[token] = scheduled

        logger.debug("Scheduled debounced action: \(identifier), delay: \(delay)s")
        return token
    }

    public func cancel(_ token: TimingToken) {
        guard let action = scheduledActions.removeValue(forKey: token) else { return }
        action.task.cancel()
        logger.debug("Cancelled action: \(token.id)")
    }

    public func cancelAll(identifier: String) {
        let tokensToCancel = scheduledActions.filter { $0.value.identifier == identifier }.map(\.key)
        for token in tokensToCancel {
            cancel(token)
        }
        debounceTasks.removeValue(forKey: identifier)
        logger.debug("Cancelled all actions for identifier: \(identifier)")
    }

    public func pauseAll() {
        _isPaused = true
        logger.info("Timing service paused, \(self.scheduledActions.count) actions affected")
    }

    public func resumeAll() {
        _isPaused = false
        logger.info("Timing service resumed")
    }
}
