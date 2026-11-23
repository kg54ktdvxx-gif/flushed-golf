// MARK: - GolfSwingHapticEngine.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// CoreHaptics engine for real-time swing phase feedback

import CoreHaptics
import FlushedGolfCore
import Foundation
import os.log

private let log = Logger(subsystem: "com.flushedgolf.app", category: "Haptics")

// MARK: - GolfSwingHapticEngine

/// Provides haptic feedback for real-time swing practice.
///
/// Uses CoreHaptics to create distinct haptic patterns for each swing phase,
/// helping golfers develop muscle memory through tactile feedback.
///
/// # Haptic Patterns
/// - **Address**: Gentle continuous pulse (settling into position)
/// - **Backswing**: Rising intensity (building power)
/// - **Top**: Sharp transient (transition point)
/// - **Downswing**: Accelerating pulses (building speed)
/// - **Impact**: Strong impact transient
/// - **Follow-through**: Decaying pulse (completing swing)
/// - **Finish**: Soft confirmation pulse
@available(iOS 18, *)
@MainActor
@Observable
final class GolfSwingHapticEngine {
    // MARK: - Properties

    private var engine: CHHapticEngine?
    private var currentPlayer: CHHapticAdvancedPatternPlayer?

    private(set) var isEngineRunning = false
    private(set) var currentPhase: SwingPhase?
    private(set) var lastFeedbackPhase: SwingPhase?

    /// Whether haptic feedback is enabled
    var isEnabled: Bool = true {
        didSet {
            if isEnabled, engine == nil {
                Task { await start() }
            }
        }
    }

    /// Intensity multiplier (0.0 - 1.0)
    var intensityMultiplier: Float = 1.0

    // MARK: - Initialization

    init() {
        // Check if haptics are supported
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            log.info("Device does not support haptics")
            return
        }
    }

    // MARK: - Engine Control

    /// Start the haptic engine
    func start() async {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }

        do {
            let engine = try CHHapticEngine()

            // Configure engine
            engine.playsHapticsOnly = true
            engine.isMutedForAudio = true

            // Handle engine stopped
            engine.stoppedHandler = { [weak self] reason in
                Task { @MainActor in
                    self?.isEngineRunning = false
                    log.debug("Engine stopped: \(String(describing: reason))")
                }
            }

            // Handle engine reset
            engine.resetHandler = { [weak self] in
                Task { @MainActor in
                    do {
                        try await self?.engine?.start()
                        self?.isEngineRunning = true
                    } catch {
                        log.error("Failed to restart engine: \(error.localizedDescription)")
                    }
                }
            }

            // Start engine
            try await engine.start()
            self.engine = engine
            self.isEngineRunning = true

            log.info("Engine started successfully")
        } catch {
            log.error("Failed to create engine: \(error.localizedDescription)")
        }
    }

    /// Stop the haptic engine
    func stop() {
        try? currentPlayer?.cancel()
        currentPlayer = nil
        engine?.stop { [weak self] _ in
            Task { @MainActor in
                self?.isEngineRunning = false
            }
        }
    }

    // MARK: - Phase Feedback

    /// Play haptic feedback for a swing phase
    func playPhase(_ phase: SwingPhase) {
        guard isEnabled, isEngineRunning, let engine else { return }

        // Don't repeat the same phase
        guard phase != lastFeedbackPhase else { return }

        currentPhase = phase
        lastFeedbackPhase = phase

        do {
            // Stop any current pattern
            try? currentPlayer?.cancel()

            // Create pattern for this phase
            let pattern = try createPattern(for: phase)

            // Create and start player
            let player = try engine.makeAdvancedPlayer(with: pattern)
            currentPlayer = player
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            log.error("Failed to play pattern for \(String(describing: phase)): \(error.localizedDescription)")
        }
    }

    /// Play a simple feedback pulse (for general notifications)
    func playFeedbackPulse(intensity: Float = 0.7, sharpness: Float = 0.5) {
        guard isEnabled, isEngineRunning, let engine else { return }

        do {
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * intensityMultiplier),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ],
                relativeTime: 0
            )

            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            log.error("Failed to play feedback pulse: \(error.localizedDescription)")
        }
    }

    /// Reset for next swing
    func reset() {
        try? currentPlayer?.cancel()
        currentPlayer = nil
        currentPhase = nil
        lastFeedbackPhase = nil
    }

    // MARK: - Pattern Creation

    private func createPattern(for phase: SwingPhase) throws -> CHHapticPattern {
        switch phase {
        case .background:
            // No haptic for background (no swing)
            try CHHapticPattern(events: [], parameters: [])

        case .address:
            try createAddressPattern()

        case .toeUp:
            try createToeUpPattern()

        case .midBackswing:
            try createMidBackswingPattern()

        case .top:
            try createTopPattern()

        case .midDownswing:
            try createMidDownswingPattern()

        case .impact:
            try createImpactPattern()

        case .followThrough:
            try createFollowThroughPattern()

        case .finish:
            try createFinishPattern()
        }
    }

    // MARK: - Phase Patterns

    /// Address: Gentle continuous pulse - settling into position
    private func createAddressPattern() throws -> CHHapticPattern {
        let intensity = AppConfiguration.Haptics.scrubTickIntensity * intensityMultiplier

        let events = [
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(
                        parameterID: .hapticSharpness,
                        value: AppConfiguration.Haptics.softSharpness - 0.1
                    )
                ],
                relativeTime: 0,
                duration: TimeInterval(AppConfiguration.Haptics.transientDecay + 0.05)
            )
        ]

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Toe Up: Rising intensity - starting the backswing
    private func createToeUpPattern() throws -> CHHapticPattern {
        let baseIntensity = 0.4 * intensityMultiplier

        let events = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: baseIntensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                ],
                relativeTime: 0
            ),
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: baseIntensity * 0.6),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)
                ],
                relativeTime: 0.05,
                duration: 0.1
            )
        ]

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Mid Backswing: Building momentum
    private func createMidBackswingPattern() throws -> CHHapticPattern {
        let intensity = 0.5 * intensityMultiplier

        var events: [CHHapticEvent] = []

        // Two quick pulses indicating building momentum
        for i in 0 ..< 2 {
            events.append(CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity + Float(i) * 0.1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ],
                relativeTime: Double(i) * 0.08
            ))
        }

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Top: Sharp transient - critical transition point
    private func createTopPattern() throws -> CHHapticPattern {
        let intensity = AppConfiguration.Haptics.successIntensity * intensityMultiplier

        let events = [
            // Strong transient marking the top
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(
                        parameterID: .hapticSharpness,
                        value: AppConfiguration.Haptics.sharpSharpness
                    )
                ],
                relativeTime: 0
            ),
            // Brief hold
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * 0.4),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.5)
                ],
                relativeTime: TimeInterval(AppConfiguration.Haptics.transientDecay - 0.07),
                duration: 0.08
            )
        ]

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Mid Downswing: Accelerating pulses - building speed
    private func createMidDownswingPattern() throws -> CHHapticPattern {
        let intensity = 0.6 * intensityMultiplier

        var events: [CHHapticEvent] = []

        // Three accelerating pulses
        let timings: [Double] = [0, 0.05, 0.09] // Accelerating intervals
        let intensities: [Float] = [0.6, 0.75, 0.9]

        for (i, time) in timings.enumerated() {
            events.append(CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * intensities[i]),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.6 + Float(i) * 0.1)
                ],
                relativeTime: time
            ))
        }

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Impact: Strong impact transient - the moment of truth
    private func createImpactPattern() throws -> CHHapticPattern {
        let intensity = min(1.0, AppConfiguration.Haptics.impactIntensity * intensityMultiplier)

        let events = [
            // Primary impact - maximum intensity
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(
                        parameterID: .hapticSharpness,
                        value: AppConfiguration.Haptics.sharpSharpness + 0.2
                    )
                ],
                relativeTime: 0
            ),
            // Secondary resonance
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * 0.5),
                    CHHapticEventParameter(
                        parameterID: .hapticSharpness,
                        value: AppConfiguration.Haptics.sharpSharpness - 0.1
                    )
                ],
                relativeTime: TimeInterval(AppConfiguration.Haptics.transientDecay - 0.07)
            )
        ]

        return try CHHapticPattern(events: events, parameters: [])
    }

    /// Follow Through: Decaying pulse - completing the motion
    private func createFollowThroughPattern() throws -> CHHapticPattern {
        let intensity = 0.5 * intensityMultiplier

        let events = [
            CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)
                ],
                relativeTime: 0,
                duration: 0.15
            )
        ]

        // Add decay curve
        let decay = CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
                CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: intensity),
                CHHapticParameterCurve.ControlPoint(relativeTime: 0.15, value: 0.1)
            ],
            relativeTime: 0
        )

        return try CHHapticPattern(events: events, parameterCurves: [decay])
    }

    /// Finish: Soft confirmation pulse - swing complete
    private func createFinishPattern() throws -> CHHapticPattern {
        let intensity = AppConfiguration.Haptics.countdownTickIntensity * intensityMultiplier

        let events = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: AppConfiguration.Haptics.softSharpness)
                ],
                relativeTime: 0
            ),
            // Second soft pulse as confirmation
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * 0.5),
                    CHHapticEventParameter(
                        parameterID: .hapticSharpness,
                        value: AppConfiguration.Haptics.softSharpness - 0.1
                    )
                ],
                relativeTime: TimeInterval(AppConfiguration.Haptics.transientDecay)
            )
        ]

        return try CHHapticPattern(events: events, parameters: [])
    }
}
