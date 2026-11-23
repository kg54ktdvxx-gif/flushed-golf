import Foundation
#if canImport(QuartzCore) && !os(watchOS)
    import QuartzCore
#endif
#if canImport(CoreVideo) && !os(watchOS)
    import CoreVideo
#endif

// MARK: - Cross-Platform Time

/// Returns the current time in seconds, using the most efficient available method
/// - CACurrentMediaTime on iOS/macOS for frame-accurate timing
/// - ProcessInfo.systemUptime on watchOS for compatibility
@inline(__always)
private func currentTime() -> TimeInterval {
    #if canImport(QuartzCore) && !os(watchOS)
        return CACurrentMediaTime()
    #else
        return ProcessInfo.processInfo.systemUptime
    #endif
}

// MARK: - FrameThrottler

/// Thread-safe frame rate throttler to prevent excessive task spawning
/// Used to limit frame processing to a sustainable rate (e.g., 60fps instead of 240fps)
///
/// Supports dynamic rate adjustment based on memory pressure:
/// - Normal: Full rate (e.g., 60fps)
/// - Warning: 50% rate (e.g., 30fps)
/// - Critical: 25% rate (e.g., 15fps)
actor FrameThrottler {
    private var lastProcessedTime: TimeInterval = 0
    private let baseMinInterval: TimeInterval
    private var currentMinInterval: TimeInterval

    /// Current effective frame rate
    var effectiveFrameRate: Double {
        1.0 / currentMinInterval
    }

    /// Creates a frame throttler with the specified maximum frame rate
    /// - Parameter maxFrameRate: Maximum frames per second to process (default: 60)
    init(maxFrameRate: Double = 60) {
        self.baseMinInterval = 1.0 / maxFrameRate
        self.currentMinInterval = self.baseMinInterval
    }

    /// Checks if enough time has passed since the last processed frame
    /// - Returns: true if a frame should be processed, false if it should be skipped
    func shouldProcess() -> Bool {
        let now = currentTime()
        guard now - lastProcessedTime >= currentMinInterval else { return false }
        lastProcessedTime = now
        return true
    }

    /// Adjusts frame rate based on memory pressure reduction factor
    /// - Parameter factor: Multiplier for frame rate (1.0 = full, 0.5 = half, etc.)
    func adjustForMemoryPressure(factor: Double) {
        // factor of 0.5 means half the frame rate, so double the interval
        let adjustedFactor = max(0.1, min(1.0, factor)) // Clamp between 0.1 and 1.0
        currentMinInterval = baseMinInterval / adjustedFactor
    }

    /// Resets to the base frame rate (no memory pressure adjustment)
    func resetToBaseRate() {
        currentMinInterval = baseMinInterval
    }

    /// Resets the throttler state
    func reset() {
        lastProcessedTime = 0
    }

    /// Updates the last processed time without checking
    /// Useful when you need to mark time without processing
    func markProcessed() {
        lastProcessedTime = currentTime()
    }
}

// MARK: - TaskCoalescer

/// Manages task coalescence to prevent unbounded task spawning
/// Cancels the previous task when a new one is submitted
actor TaskCoalescer {
    private var currentTask: Task<Void, Never>?

    /// Submits a new task, canceling any existing pending task
    /// - Parameter operation: The async operation to perform
    func submit(_ operation: @escaping @Sendable () async -> Void) {
        // Cancel existing task
        currentTask?.cancel()

        // Create new task
        currentTask = Task {
            guard !Task.isCancelled else { return }
            await operation()
        }
    }

    /// Cancels any pending task
    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    /// Waits for the current task to complete
    func waitForCompletion() async {
        await currentTask?.value
    }
}

// MARK: - Pixel Buffer Pool

#if canImport(CoreVideo) && !os(watchOS)
#endif
