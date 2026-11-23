// MARK: - MemoryPressureHandler.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Responds to system memory pressure warnings to prevent OOM crashes.
// Reduces memory usage by clearing caches and reducing frame rates.

import Foundation
import os
import UIKit

/// Handles system memory pressure warnings to prevent out-of-memory crashes.
///
/// When the system signals memory pressure, this handler:
/// 1. Clears non-essential caches
/// 2. Reduces frame processing rate during capture
/// 3. Releases unused resources
/// 4. Notifies subscribed components to release memory
///
/// # Usage
/// ```swift
/// // Subscribe to memory pressure events
/// MemoryPressureHandler.shared.addObserver(self) { [weak self] level in
///     self?.handleMemoryPressure(level)
/// }
/// ```
@MainActor
public final class MemoryPressureHandler {
    // MARK: - Singleton

    public static let shared = MemoryPressureHandler()

    // MARK: - Memory Pressure Level

    /// Memory pressure severity levels
    public enum PressureLevel: Int, Sendable, Comparable {
        case normal = 0
        case warning = 1
        case critical = 2

        public static func < (lhs: PressureLevel, rhs: PressureLevel) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    // MARK: - Properties

    /// Current memory pressure level
    public private(set) var currentLevel: PressureLevel = .normal

    /// Observers to notify when memory pressure changes
    private var observers: [ObjectIdentifier: (PressureLevel) -> Void] = [:]

    /// Dispatch source for memory pressure events
    private var memoryPressureSource: DispatchSourceMemoryPressure?

    /// NotificationCenter observer token
    private var memoryWarningObserver: NSObjectProtocol?

    /// Logger for memory events
    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "Memory")

    // MARK: - Configuration

    /// Memory warning threshold (bytes) - below this, reduce frame rate
    private let warningThreshold: UInt64 = 100 * 1024 * 1024 // 100 MB

    /// Critical threshold (bytes) - below this, aggressively clear caches
    private let criticalThreshold: UInt64 = 50 * 1024 * 1024 // 50 MB

    // MARK: - Initialization

    private init() {
        startMonitoring()
        logger.info("MemoryPressureHandler initialized")
    }

    // Swift 6 deinit is nonisolated — MainActor.assumeIsolated crashes if
    // deallocation happens on a background thread. All cleanup handled by cleanup().
    deinit {
        memoryPressureSource?.cancel()
    }

    /// Clean up observers and monitoring. Call from SwiftUI lifecycle (.onDisappear)
    /// or when the handler is no longer needed.
    func cleanup() {
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
            memoryWarningObserver = nil
        }
    }

    // MARK: - Monitoring

    /// Start monitoring system memory pressure events
    private func startMonitoring() {
        // Set up dispatch source for system memory pressure notifications
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            guard let self else { return }

            let event = source.data
            Task { @MainActor in
                if event.contains(.critical) {
                    self.handlePressureChange(to: .critical)
                } else if event.contains(.warning) {
                    self.handlePressureChange(to: .warning)
                }
            }
        }

        source.setCancelHandler {
            // Cleanup if needed
        }

        source.resume()
        memoryPressureSource = source

        // Also register for UIKit memory warning
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handlePressureChange(to: .warning)
            }
        }
    }

    /// Handle a change in memory pressure level
    private func handlePressureChange(to level: PressureLevel) {
        guard level != currentLevel else { return }

        let previousLevel = currentLevel
        currentLevel = level

        logger.warning("Memory pressure changed: \(previousLevel.rawValue) → \(level.rawValue)")

        // Notify all observers
        for callback in observers.values {
            callback(level)
        }

        // Take immediate action based on level
        switch level {
        case .warning:
            handleWarningLevel()
        case .critical:
            handleCriticalLevel()
        case .normal:
            break
        }
    }

    /// Handle warning-level memory pressure
    private func handleWarningLevel() {
        logger.info("Handling warning memory pressure")

        // Clear URL caches
        URLCache.shared.removeAllCachedResponses()

        // Suggest garbage collection
        // Note: In Swift, we can't force GC, but we can clear autoreleased objects
        autoreleasepool {}

        logger.info("Warning-level memory cleanup complete")
    }

    /// Handle critical-level memory pressure
    private func handleCriticalLevel() {
        logger.warning("Handling CRITICAL memory pressure - aggressive cleanup")

        // Clear all caches
        URLCache.shared.removeAllCachedResponses()

        // Clear image caches if using SDWebImage or similar
        // ImageCache.shared.clearMemoryCache()

        // Force autoreleasepool flush
        autoreleasepool {}

        // Log memory stats
        logMemoryUsage()

        logger.warning("Critical-level memory cleanup complete")
    }

    /// Reset to normal level (called when app returns to foreground or memory is freed)
    public func resetToNormal() {
        guard currentLevel != .normal else { return }
        handlePressureChange(to: .normal)
    }

    // MARK: - Observer Management

    /// Add an observer to be notified of memory pressure changes.
    ///
    /// - Parameters:
    ///   - observer: Object to track (weak reference via ObjectIdentifier)
    ///   - callback: Closure called when pressure level changes
    public func addObserver(_ observer: AnyObject, callback: @escaping (PressureLevel) -> Void) {
        let id = ObjectIdentifier(observer)
        observers[id] = callback
        logger.debug("Added memory pressure observer: \(String(describing: type(of: observer)))")
    }

    /// Remove an observer.
    public func removeObserver(_ observer: AnyObject) {
        let id = ObjectIdentifier(observer)
        observers.removeValue(forKey: id)
    }

    // MARK: - Memory Utilities

    /// Get current available memory (approximate)
    public var availableMemory: UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        guard kerr == KERN_SUCCESS else { return 0 }

        let totalPhysical = ProcessInfo.processInfo.physicalMemory
        let usedMemory = UInt64(info.resident_size)
        return totalPhysical > usedMemory ? totalPhysical - usedMemory : 0
    }

    /// Get current memory footprint (approximate)
    public var memoryFootprint: UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kerr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        return kerr == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    /// Log current memory usage
    public func logMemoryUsage() {
        let footprint = memoryFootprint
        let available = availableMemory
        let physical = ProcessInfo.processInfo.physicalMemory

        logger.info("""
        Memory Status:
          Footprint: \(Self.formatBytes(footprint))
          Available: \(Self.formatBytes(available))
          Physical:  \(Self.formatBytes(physical))
          Usage:     \(String(format: "%.1f%%", Double(footprint) / Double(physical) * 100))
        """)
    }

    /// Format bytes as human-readable string
    private static func formatBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .memory
        return formatter.string(fromByteCount: Int64(bytes))
    }

    // MARK: - Recommended Actions

    /// Suggested frame rate reduction factor based on current pressure
    public var frameRateReductionFactor: Double {
        switch currentLevel {
        case .normal: 1.0
        case .warning: 0.5 // Reduce to 50%
        case .critical: 0.25 // Reduce to 25%
        }
    }
}
