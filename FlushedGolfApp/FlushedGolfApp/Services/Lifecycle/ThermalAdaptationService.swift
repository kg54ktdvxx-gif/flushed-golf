// MARK: - ThermalAdaptationService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Monitors device thermal state and adapts camera capture frame rate
// to prevent thermal throttling and forced shutdowns.

import Foundation
import os

// MARK: - ThermalAdaptationServiceProtocol

/// Protocol for thermal adaptation — monitors thermal state and provides
/// recommended capture frame rates.
///
/// Conforming types must be `Sendable` and NOT MainActor-isolated.
public protocol ThermalAdaptationServiceProtocol: Sendable {
    /// The current thermal state
    var currentThermalState: ProcessInfo.ThermalState { get async }

    /// The recommended capture frame rate for the current thermal state
    var recommendedFrameRate: Double { get async }

    /// Start monitoring thermal state changes
    func startMonitoring() async

    /// Stop monitoring thermal state changes
    func stopMonitoring() async

    /// Add an observer to be notified of thermal-driven frame rate changes.
    /// The callback receives the new recommended frame rate.
    /// Returns an ID that can be used to remove the observer.
    func addObserver(callback: @escaping @Sendable (Double) -> Void) async -> UUID

    /// Remove an observer by ID.
    func removeObserver(id: UUID) async
}

// MARK: - ThermalAdaptationService

/// Actor-based service that monitors `ProcessInfo.ThermalState` and recommends
/// camera capture frame rate reductions to prevent thermal shutdown.
///
/// ## Frame Rate Tiers
/// | Thermal State | Target FPS | Rationale |
/// |---|---|---|
/// | `.nominal` | 240 | Full quality slow-motion |
/// | `.fair` | 120 | Mild throttle, still good slow-mo |
/// | `.serious` | 60 | Significant reduction, real-time only |
/// | `.critical` | 30 | Bare minimum to prevent shutdown |
///
/// ## Architecture
/// - **Actor-isolated** for thread safety (not MainActor — this is a background service)
/// - **Protocol + impl + factory** per project conventions
/// - Observers are notified with the new recommended frame rate
/// - Integrates with `CameraService.adjustCaptureFrameRate(_:)` for lightweight rate changes
public actor ThermalAdaptationService: ThermalAdaptationServiceProtocol {
    // MARK: - Singleton

    public static let shared = ThermalAdaptationService()

    // MARK: - Types

    /// Maps thermal states to recommended capture frame rates
    public enum ThermalTier: Sendable, CustomStringConvertible, Equatable {
        case nominal
        case fair
        case serious
        case critical

        public var recommendedFrameRate: Double {
            switch self {
            case .nominal: AppConfiguration.Capture.defaultFrameRate // 240
            case .fair: AppConfiguration.Capture.thermalFairFrameRate // 240: held
            case .serious: AppConfiguration.Capture.thermalSeriousFrameRate // 120
            case .critical: AppConfiguration.Capture.thermalCriticalFrameRate // 60 (filming blocked)
            }
        }

        public var description: String {
            switch self {
            case .nominal: "Nominal (\(Int(recommendedFrameRate))fps)"
            case .fair: "Fair (\(Int(recommendedFrameRate))fps)"
            case .serious: "Serious (\(Int(recommendedFrameRate))fps)"
            case .critical: "Critical (\(Int(recommendedFrameRate))fps)"
            }
        }

        public init(from thermalState: ProcessInfo.ThermalState) {
            switch thermalState {
            case .nominal: self = .nominal
            case .fair: self = .fair
            case .serious: self = .serious
            case .critical: self = .critical
            @unknown default: self = .nominal
            }
        }
    }

    // MARK: - Properties

    /// Current thermal tier (derived from last known thermal state)
    public private(set) var currentTier: ThermalTier = .nominal

    /// Logger
    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "Thermal")

    /// Observers keyed by UUID
    private var observers: [UUID: @Sendable (Double) -> Void] = [:]

    /// NotificationCenter observation token
    private var notificationObservation: (any NSObjectProtocol)?

    /// Whether monitoring is active
    private var isMonitoring = false

    /// The user's preferred max frame rate (so we never go above what they selected)
    private var userPreferredFrameRate: Double = AppConfiguration.Capture.defaultFrameRate

    // MARK: - Initialization

    private init() {}

    // MARK: - ThermalAdaptationServiceProtocol

    public var currentThermalState: ProcessInfo.ThermalState {
        ProcessInfo.processInfo.thermalState
    }

    public var recommendedFrameRate: Double {
        min(currentTier.recommendedFrameRate, userPreferredFrameRate)
    }

    /// Start monitoring thermal state changes via NotificationCenter.
    /// Safe to call multiple times — subsequent calls are no-ops.
    public func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        // Read initial state
        let initialState = ProcessInfo.processInfo.thermalState
        let initialTier = ThermalTier(from: initialState)
        currentTier = initialTier
        logger.info("Thermal monitoring started — initial state: \(initialTier.description)")

        // Subscribe to thermal state changes on main queue
        notificationObservation = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task {
                await self.handleThermalStateChange()
            }
        }
    }

    /// Stop monitoring thermal state changes.
    public func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false

        if let observation = notificationObservation {
            NotificationCenter.default.removeObserver(observation)
            notificationObservation = nil
        }

        logger.info("Thermal monitoring stopped")
    }

    /// Set the user's preferred maximum frame rate.
    /// The recommended frame rate will never exceed this value.
    public func setUserPreferredFrameRate(_ frameRate: Double) {
        userPreferredFrameRate = frameRate
        logger.debug("User preferred frame rate set to \(Int(frameRate))fps")
    }

    // MARK: - Observer Management

    public func addObserver(callback: @escaping @Sendable (Double) -> Void) -> UUID {
        let id = UUID()
        observers[id] = callback
        logger.debug("Added thermal observer: \(id)")
        return id
    }

    public func removeObserver(id: UUID) {
        observers.removeValue(forKey: id)
        logger.debug("Removed thermal observer: \(id)")
    }

    // MARK: - Private

    private func handleThermalStateChange() {
        let state = ProcessInfo.processInfo.thermalState
        let newTier = ThermalTier(from: state)
        let previousTier = currentTier

        guard newTier != previousTier else { return }

        currentTier = newTier
        let newFrameRate = min(newTier.recommendedFrameRate, userPreferredFrameRate)

        switch newTier {
        case .nominal:
            logger.info("Thermal state → Nominal: restoring \(Int(newFrameRate))fps")
        case .fair:
            logger.warning("Thermal state → Fair: filming at \(Int(newFrameRate))fps")
        case .serious:
            logger.error("Thermal state → Serious: reducing to \(Int(newFrameRate))fps")
        case .critical:
            logger.fault("Thermal state → CRITICAL: emergency reduction to \(Int(newFrameRate))fps")
        }

        // Notify all observers of the new recommended frame rate
        let callbacks = Array(observers.values)
        for callback in callbacks {
            callback(newFrameRate)
        }
    }
}

// MARK: - Factory Extension

extension ThermalAdaptationServiceProtocol where Self == ThermalAdaptationService {
    /// Standard thermal adaptation service (singleton)
    public static var standard: ThermalAdaptationService {
        .shared
    }
}
