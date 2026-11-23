// MARK: - TempoEngineTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for TempoEngine.swift — the state machine driving tempo training.
// Tests observable state transitions, preset management, speed cycling, and
// audio/haptic toggle flags. Hardware-dependent audio/haptics/timing are NOT tested.

@testable import FlushedGolf
import FlushedGolfCore
import Testing

// MARK: - SilentTempoSound

/// Counts what the trainer asks of its sound and plays nothing. Until 18 Nov 2026 every test
/// started a real audio engine and none stopped it, which hung the simulator's audio.
@MainActor
final class SilentTempoSound: TempoSound {
    var onInterrupted: (() -> Void)?
    var canStart = true
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var played: [TempoBeat] = []

    func start() -> Bool {
        starts += 1
        return canStart
    }

    func play(_ beat: TempoBeat) { played.append(beat) }
    func stop() { stops += 1 }
}

// MARK: - TempoSoundLifecycleTests

/// The fault behind "fails when opened a second time" (stage 7, 18 Nov 2026)
@MainActor
struct TempoSoundLifecycleTests {
    @Test
    func `Making a trainer touches no sound`() {
        let sound = SilentTempoSound()
        _ = TempoEngine(sound: sound)
        _ = TempoEngine(sound: sound)
        #expect(sound.starts == 0, "SwiftUI makes and drops trainers while it rebuilds; none may start audio")
    }

    @Test
    func `Play starts the sound and Stop hands it back`() {
        let sound = SilentTempoSound()
        let engine = TempoEngine(sound: sound)
        engine.play()
        #expect(sound.starts == 1)
        engine.stop()
        #expect(sound.stops == 1)
    }

    @Test
    func `Opened, closed and opened again, each trainer sounds`() {
        let first = SilentTempoSound()
        let one = TempoEngine(sound: first)
        one.play()
        one.cleanup()
        let second = SilentTempoSound()
        let two = TempoEngine(sound: second)
        two.play()
        #expect(first.starts == 1 && first.stops >= 1)
        #expect(second.starts == 1)
        #expect(two.isPlaying && two.audioEnabled)
        two.cleanup()
    }

    @Test
    func `A call stops the trainer`() {
        let sound = SilentTempoSound()
        let engine = TempoEngine(sound: sound)
        engine.play()
        sound.onInterrupted?()
        #expect(engine.isPlaying == false)
        #expect(sound.stops >= 1)
    }

    @Test
    func `Sound that cannot start leaves the haptics`() {
        let sound = SilentTempoSound()
        sound.canStart = false
        let engine = TempoEngine(sound: sound)
        engine.play()
        #expect(engine.isPlaying)
        #expect(engine.audioEnabled == false)
        engine.cleanup()
    }

    @Test
    func `Each beat plays its tone`() async throws {
        let sound = SilentTempoSound()
        let engine = TempoEngine(sound: sound)
        engine.setSpeed(.fast)
        await MainThread.waitUntilQuiet()
        engine.play()
        await MainThread.wait(upTo: .seconds(8)) { sound.played.count >= 3 }
        engine.cleanup()
        #expect(Array(sound.played.prefix(3)) == [.start, .top, .impact])
    }
}

// MARK: - TempoEngineInitialStateTests

@MainActor
struct TempoEngineInitialStateTests {
    @Test
    func `Initial state: not playing, no beat, zero count and progress`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.isPlaying == false)
        #expect(engine.currentBeat == .none)
        #expect(engine.swingCount == 0)
        #expect(engine.progress == 0.0)
        engine.cleanup()
    }

    @Test
    func `Initial state: audio and haptics enabled by default`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.audioEnabled == true)
        #expect(engine.hapticsEnabled == true)
        engine.cleanup()
    }

    @Test
    func `Initial state: default preset is first default preset`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.selectedPreset.name == TempoPreset.defaultPresets[0].name)
        engine.cleanup()
    }

    @Test
    func `Initial state: delay between swings is 3 seconds`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.delayBetweenSwings == 3.0)
        engine.cleanup()
    }
}

// MARK: - TempoEnginePlayStopTests

@MainActor
struct TempoEnginePlayStopTests {
    @Test
    func `play() sets isPlaying to true`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        #expect(engine.isPlaying == true)
        engine.cleanup()
    }

    @Test
    func `Double play() is idempotent — guard prevents re-entry`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.play() // Should be guarded
        #expect(engine.isPlaying == true)
        #expect(engine.swingCount == 0) // Not reset by second play
        engine.cleanup()
    }

    @Test
    func `stop() resets playback state (isPlaying, currentBeat, progress)`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.stop()
        #expect(engine.isPlaying == false)
        #expect(engine.currentBeat == .none)
        #expect(engine.progress == 0.0)
        // Note: swingCount is NOT reset by stop() — only by play().
        // This is intentional: stop mid-session preserves the count.
        engine.cleanup()
    }

    @Test
    func `play() resets swingCount to zero`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        // swingCount starts at 0 on play()
        #expect(engine.swingCount == 0)
        engine.cleanup()
    }

    @Test
    func `toggle() flips from not playing to playing`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.toggle()
        #expect(engine.isPlaying == true)
        engine.cleanup()
    }

    @Test
    func `toggle() twice returns to not playing`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.toggle()
        engine.toggle()
        #expect(engine.isPlaying == false)
        engine.cleanup()
    }
}

// MARK: - TempoEnginePresetTests

@MainActor
struct TempoEnginePresetTests {
    @Test
    func `selectPreset changes the selected preset`() throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        let wedges = try #require(TempoPreset.defaultPresets.first { $0.name == "Wedges" })
        engine.selectPreset(wedges)
        #expect(engine.selectedPreset.name == "Wedges")
        engine.cleanup()
    }

    @Test
    func `nextPreset advances to next preset`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        // Start with first preset (Driver)
        engine.selectPreset(TempoPreset.defaultPresets[0])
        engine.nextPreset()
        #expect(engine.selectedPreset.name == TempoPreset.defaultPresets[1].name)
        engine.cleanup()
    }

    @Test
    func `nextPreset wraps from last to first`() throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        let lastPreset = try #require(TempoPreset.defaultPresets.last)
        engine.selectPreset(lastPreset)
        engine.nextPreset()
        #expect(engine.selectedPreset.name == TempoPreset.defaultPresets[0].name)
        engine.cleanup()
    }

    @Test
    func `previousPreset goes to previous preset`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.selectPreset(TempoPreset.defaultPresets[1])
        engine.previousPreset()
        #expect(engine.selectedPreset.name == TempoPreset.defaultPresets[0].name)
        engine.cleanup()
    }

    @Test
    func `previousPreset wraps from first to last`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.selectPreset(TempoPreset.defaultPresets[0])
        engine.previousPreset()
        #expect(engine.selectedPreset.name == TempoPreset.defaultPresets.last!.name)
        engine.cleanup()
    }
}

// MARK: - TempoEngineSpeedTests

@MainActor
struct TempoEngineSpeedTests {
    @Test
    func `nextSpeed: standard → fast`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.setSpeed(.standard)
        engine.nextSpeed()
        #expect(engine.selectedPreset.speedLevel == .fast)
        engine.cleanup()
    }

    @Test
    func `nextSpeed wraps from last to first`() throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        try engine.setSpeed(#require(SpeedLevel.allCases.last))
        engine.nextSpeed()
        #expect(engine.selectedPreset.speedLevel == SpeedLevel.allCases.first!)
        engine.cleanup()
    }

    @Test
    func `previousSpeed cycles backward`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.setSpeed(.medium)
        engine.previousSpeed()
        // medium is index 3, previous is index 2 (slow)
        #expect(engine.selectedPreset.speedLevel == .slow)
        engine.cleanup()
    }

    @Test
    func `previousSpeed wraps from first to last`() throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        try engine.setSpeed(#require(SpeedLevel.allCases.first))
        engine.previousSpeed()
        #expect(engine.selectedPreset.speedLevel == SpeedLevel.allCases.last!)
        engine.cleanup()
    }

    @Test
    func `setSpeed sets exact speed level`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.setSpeed(.fast)
        #expect(engine.selectedPreset.speedLevel == .fast)
        engine.cleanup()
    }
}

// MARK: - TempoEngineToggleTests

@MainActor
struct TempoEngineToggleTests {
    @Test
    func `toggleAudio flips audioEnabled`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.audioEnabled == true)
        engine.toggleAudio()
        #expect(engine.audioEnabled == false)
        engine.toggleAudio()
        #expect(engine.audioEnabled == true)
        engine.cleanup()
    }

    @Test
    func `toggleHaptics flips hapticsEnabled`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.hapticsEnabled == true)
        engine.toggleHaptics()
        #expect(engine.hapticsEnabled == false)
        engine.toggleHaptics()
        #expect(engine.hapticsEnabled == true)
        engine.cleanup()
    }
}

// MARK: - TempoEngineCrashFixTests

@MainActor
struct TempoEngineCrashFixTests {
    @Test
    func `cleanup() is safe when not playing`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        #expect(engine.isPlaying == false)
        engine.cleanup() // Should not crash
        #expect(engine.isPlaying == false)
        #expect(engine.currentBeat == .none)
        #expect(engine.progress == 0.0)
    }

    @Test
    func `cleanup() is safe when playing`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        #expect(engine.isPlaying == true)
        engine.cleanup() // Should not crash — replaces old deinit path
        #expect(engine.isPlaying == false)
        #expect(engine.currentBeat == .none)
    }

    @Test
    func `cleanup() can be called multiple times without crash`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.cleanup()
        engine.cleanup() // Second call should be safe
        #expect(engine.isPlaying == false)
    }

    @Test
    func `stop() while playing clears display link and task`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.stop()
        // progress should be reset to 0 (display link stopped)
        #expect(engine.progress == 0.0)
        #expect(engine.currentBeat == .none)
        engine.cleanup()
    }

    @Test
    func `Rapid play/stop cycling does not crash`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        for _ in 0 ..< 20 {
            engine.play()
            engine.stop()
        }
        #expect(engine.isPlaying == false)
        engine.cleanup()
    }

    @Test
    func `Rapid toggle cycling does not crash`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        for _ in 0 ..< 20 {
            engine.toggle()
        }
        // After even number of toggles, should be stopped
        #expect(engine.isPlaying == false)
        engine.cleanup()
    }

    @Test
    func `play() after cleanup() restarts correctly`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.cleanup()
        #expect(engine.isPlaying == false)
        // Should be able to restart (audio engine re-initialized on play)
        engine.play()
        #expect(engine.isPlaying == true)
        engine.cleanup()
    }

    @Test
    func `Preset change while playing does not crash`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.nextPreset()
        engine.nextPreset()
        engine.previousPreset()
        #expect(engine.isPlaying == true)
        engine.cleanup()
    }

    @Test
    func `Speed change while playing does not crash`() {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.play()
        engine.setSpeed(.fast)
        engine.setSpeed(.beginner2)
        engine.nextSpeed()
        engine.previousSpeed()
        #expect(engine.isPlaying == true)
        engine.cleanup()
    }
}

// MARK: - TempoEngineTimingTests

@MainActor
struct TempoEngineTimingTests {
    @Test
    func `One full tempo sequence completes with correct beat transitions`() async throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        // Use the fastest speed for a quick test
        engine.setSpeed(.fast) // 18/6 frames = 0.8s total
        await MainThread.waitUntilQuiet()
        engine.play()

        #expect(engine.isPlaying == true)

        // One sequence is 0.6 s back, 0.2 s down and a 0.3 s pause; waited for, not slept through
        await MainThread.wait(upTo: .seconds(8)) { engine.swingCount >= 1 }

        // After at least one complete sequence, swingCount should have incremented
        #expect(engine.swingCount >= 1, "Expected at least 1 completed swing, got \(engine.swingCount)")

        engine.cleanup()
    }

    @Test
    func `Progress stays within 0...1 range during playback`() async throws {
        let engine = TempoEngine(sound: SilentTempoSound())
        engine.setSpeed(.fast)
        engine.play()

        // Sample progress several times during a sequence
        for _ in 0 ..< 5 {
            try await Task.sleep(for: .milliseconds(100))
            #expect(engine.progress >= 0.0, "progress should be >= 0, got \(engine.progress)")
            #expect(engine.progress <= 1.0, "progress should be <= 1, got \(engine.progress)")
        }

        engine.cleanup()
    }
}

// MARK: - MainThread

/// The engine keeps time on the main thread. In a full run XCTest's 203 tests hold the main
/// thread for about 1.7 s while Swift Testing's tests have already started, so a test that
/// slept 1.5 s and then looked found that nothing had ticked (21 Nov 2026: three suites failed
/// in every full run and passed alone). Timed tests wait for the main thread first, and wait
/// for what they expect instead of for a length of time.
@MainActor
enum MainThread {
    /// Returns once three short sleeps in a row have come back on time
    static func waitUntilQuiet() async {
        let clock = ContinuousClock()
        var onTime = 0
        for _ in 0 ..< 500 where onTime < 3 {
            let before = clock.now
            try? await Task.sleep(for: .milliseconds(20))
            onTime = clock.now - before < .milliseconds(60) ? onTime + 1 : 0
        }
    }

    /// Returns when `condition` holds, or after `limit`
    static func wait(upTo limit: Duration, until condition: () -> Bool) async {
        let clock = ContinuousClock()
        let end = clock.now + limit
        while !condition(), clock.now < end {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
