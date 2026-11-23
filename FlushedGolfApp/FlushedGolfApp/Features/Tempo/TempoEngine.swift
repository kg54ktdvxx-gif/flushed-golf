// MARK: - TempoEngine.swift

// FlushedGolf - Tempo Training Feature
// iOS tempo engine with audio tones matching watchOS and haptic feedback

import FlushedGolfCore
import Foundation
import os
import UIKit

// MARK: - Tempo Engine

private let tempoLog = Logger(subsystem: "com.flushedgolf.app", category: "tempo")

// MARK: - TempoEngine

@MainActor
@Observable
final class TempoEngine {
    // MARK: - State

    private(set) var isPlaying = false
    private(set) var currentBeat: TempoBeat = .none
    private(set) var swingCount: Int = 0
    private(set) var progress: Double = 0.0 // 0.0 to 1.0 within the full swing sequence

    var selectedPreset: TempoPreset = TempoPreset.defaultPresets.first ?? TempoPreset(name: "Driver", icon: "figure.golf", category: .driver, ratio: 3.0, speedLevel: .standard)
    var delayBetweenSwings: Double = 3.0
    var audioEnabled: Bool = true
    var hapticsEnabled: Bool = true

    // MARK: - Sound

    /// The tones. Started on Play and stopped on Stop, never in the initialiser (stage 7,
    /// 18 Nov 2026: see TempoSound.swift for why)
    private let sound: TempoSound

    private var displayLink: CADisplayLink?
    private var displayLinkProxy: DisplayLinkProxy?
    private var progressStartTime: CFTimeInterval = 0
    private var progressDuration: Double = 0

    // MARK: - Haptics

    private var playTask: Task<Void, Never>?
    private let hapticGenerator = UIImpactFeedbackGenerator(style: .medium)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionHaptic = UISelectionFeedbackGenerator()

    // MARK: - Initialization

    /// Cheap and free of side effects: SwiftUI may make and drop several of these while it
    /// rebuilds the trainer's view.
    init(sound: TempoSound = TempoTones()) {
        self.sound = sound
        sound.onInterrupted = { [weak self] in self?.stop() }
    }

    // No deinit — cleanup is handled by the view calling cleanup() from onDisappear.
    // deinit is nonisolated in Swift 6 and cannot safely access @MainActor state.

    /// Call this when the view disappears: stops the tones, timers and task, and hands the audio
    /// back to other apps.
    func cleanup() {
        tempoLog.info("TempoEngine cleanup — wasPlaying: \(self.isPlaying, privacy: .public), swingCount: \(self.swingCount, privacy: .public)")
        stop()
    }

    // MARK: - Public Methods

    func play() {
        guard !isPlaying else {
            tempoLog.debug("play() ignored — already playing")
            return
        }
        let p = selectedPreset
        let bs = String(format: "%.3f", p.backswingTime)
        let ds = String(format: "%.3f", p.downswingTime)
        let speed = p.speedLevel.displayName
        tempoLog.info(
            "play() — \(p.name, privacy: .public) \(speed, privacy: .public) bs:\(bs, privacy: .public)s ds:\(ds, privacy: .public)s"
        )
        isPlaying = true
        currentBeat = .none
        swingCount = 0
        progress = 0.0

        // Sound if the iPhone can play it now; haptics alone otherwise
        if audioEnabled, !sound.start() {
            audioEnabled = false
        }
        hapticGenerator.prepare()
        heavyHaptic.prepare()

        playTask = Task {
            await playLoop()
        }
    }

    func stop() {
        tempoLog.info("stop() — swingCount: \(self.swingCount, privacy: .public)")
        isPlaying = false
        currentBeat = .none
        progress = 0.0
        stopProgressTimer()
        playTask?.cancel()
        playTask = nil
        sound.stop()
    }

    func toggle() {
        if isPlaying {
            stop()
        } else {
            play()
        }
    }

    func toggleAudio() {
        audioEnabled.toggle()
        // Turned on mid-session: get the sound ready for the next beat
        if audioEnabled, isPlaying, !sound.start() {
            audioEnabled = false
        }
        selectionHaptic.selectionChanged()
    }

    func toggleHaptics() {
        hapticsEnabled.toggle()
        if hapticsEnabled {
            selectionHaptic.selectionChanged()
        }
    }

    func selectPreset(_ preset: TempoPreset) {
        selectedPreset = preset
        selectionHaptic.selectionChanged()
    }

    func nextPreset() {
        let presets = TempoPreset.defaultPresets
        guard !presets.isEmpty,
              let currentIndex = presets.firstIndex(where: { $0.id == selectedPreset.id }) else {
            return
        }
        let nextIndex = (currentIndex + 1) % presets.count
        selectedPreset = presets[nextIndex]
        selectionHaptic.selectionChanged()
    }

    func previousPreset() {
        let presets = TempoPreset.defaultPresets
        guard !presets.isEmpty,
              let currentIndex = presets.firstIndex(where: { $0.id == selectedPreset.id }) else {
            return
        }
        let previousIndex = currentIndex == 0 ? presets.count - 1 : currentIndex - 1
        selectedPreset = presets[previousIndex]
        selectionHaptic.selectionChanged()
    }

    func nextSpeed() {
        let allSpeeds = SpeedLevel.allCases
        guard let currentIndex = allSpeeds.firstIndex(of: selectedPreset.speedLevel) else { return }
        let nextIndex = (currentIndex + 1) % allSpeeds.count
        selectedPreset.speedLevel = allSpeeds[nextIndex]
        selectionHaptic.selectionChanged()
    }

    func previousSpeed() {
        let allSpeeds = SpeedLevel.allCases
        guard let currentIndex = allSpeeds.firstIndex(of: selectedPreset.speedLevel) else { return }
        let previousIndex = currentIndex == 0 ? allSpeeds.count - 1 : currentIndex - 1
        selectedPreset.speedLevel = allSpeeds[previousIndex]
        selectionHaptic.selectionChanged()
    }

    func setSpeed(_ speed: SpeedLevel) {
        selectedPreset.speedLevel = speed
        selectionHaptic.selectionChanged()
    }

    // MARK: - DisplayLinkProxy

    /// Weak-reference proxy to break the CADisplayLink → TempoEngine retain cycle.
    /// CADisplayLink strongly retains its target; without this proxy, TempoEngine
    /// can never be deallocated while the display link is active.
    private final class DisplayLinkProxy {
        let callback: () -> Void

        init(callback: @escaping () -> Void) {
            self.callback = callback
        }

        @objc
        func tick() {
            callback()
        }
    }

    // MARK: - Private Methods

    /// Sleep for a precise duration. Uses Task.sleep which respects @MainActor isolation.
    /// Previous DispatchSourceTimer approach crashed on simulator (libdispatch assertion:
    /// continuation resumed from background queue but @MainActor requires main thread).
    private func preciseSleep(seconds: Double) async throws {
        try await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func playLoop() async {
        while isPlaying, !Task.isCancelled {
            await playTempoSequence()

            guard isPlaying, !Task.isCancelled else { break }

            swingCount += 1

            // Delay between swings — precision less critical here
            try? await Task.sleep(for: .seconds(delayBetweenSwings))
        }
    }

    private func playTempoSequence() async {
        guard isPlaying, !Task.isCancelled else { return }

        let backswingTime = selectedPreset.backswingTime
        let downswingTime = selectedPreset.downswingTime
        let totalTime = backswingTime + downswingTime
        let sequenceStart = CACurrentMediaTime()

        tempoLog
            .debug(
                "Sequence \(self.swingCount + 1) start — total: \(String(format: "%.3f", totalTime), privacy: .public)s"
            )

        // Start progress timer
        startProgressTimer(duration: totalTime)

        // Beat 1: Start
        currentBeat = .start
        playFeedback(for: .start)

        try? await preciseSleep(seconds: backswingTime)
        guard isPlaying, !Task.isCancelled else { return }

        // Beat 2: Top
        currentBeat = .top
        playFeedback(for: .top)

        try? await preciseSleep(seconds: downswingTime)
        guard isPlaying, !Task.isCancelled else { return }

        // Beat 3: Impact
        currentBeat = .impact
        playFeedback(for: .impact)

        let actualDuration = CACurrentMediaTime() - sequenceStart
        let drift = actualDuration - totalTime
        let actualStr = String(format: "%.3f", actualDuration)
        let driftMs = String(format: "%+.1f", drift * 1000)
        tempoLog.debug(
            "Sequence \(self.swingCount + 1) done — actual: \(actualStr, privacy: .public)s, drift: \(driftMs, privacy: .public)ms"
        )

        // Brief pause before resetting
        try? await preciseSleep(seconds: 0.3)
        currentBeat = .none
        progress = 0.0
        stopProgressTimer()
    }

    private func startProgressTimer(duration: Double) {
        stopProgressTimer()
        guard duration > 0 else {
            tempoLog.warning("startProgressTimer called with duration=0 — skipping")
            return
        }
        progressDuration = duration
        progressStartTime = CACurrentMediaTime()

        // Use a weak proxy to avoid CADisplayLink retaining self (retain cycle)
        let proxy = DisplayLinkProxy { [weak self] in
            self?.handleDisplayLink()
        }
        displayLinkProxy = proxy
        displayLink = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick))
        displayLink?.add(to: .main, forMode: .common)
    }

    private func handleDisplayLink() {
        guard progressDuration > 0 else {
            progress = 0.0
            return
        }
        let elapsed = CACurrentMediaTime() - progressStartTime
        progress = min(1.0, elapsed / progressDuration)
    }

    private func stopProgressTimer() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    private func playFeedback(for beat: TempoBeat) {
        // Rising tone to start back, a click at the top, a low strike for impact
        if audioEnabled, beat != .none {
            sound.play(beat)
        }

        // Haptic feedback
        if hapticsEnabled {
            switch beat {
            case .start, .top:
                hapticGenerator.impactOccurred()
            case .impact:
                heavyHaptic.impactOccurred()
            case .none:
                break
            }
        }
    }
}
