// MARK: - TempoSound.swift

// FlushedGolf - The Tempo trainer's three tones, with the iPhone's audio held only while it plays
//
// Stage 7 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026). Until then TempoEngine started an
// audio engine in its initialiser. TempoTrainerView holds it as `@State`, and SwiftUI evaluates
// that initial value every time it rebuilds the view, keeping the first and dropping the rest, so
// every rebuild started another audio engine that nothing ever stopped. The trainer failed when
// opened a second time, and its tests hung the simulator's audio ("RPC timeout", "overload").
// Now the engine is built on Play and torn down, with the audio session handed back, on Stop.

import AVFoundation
import FlushedGolfCore
import os

private let soundLog = Logger(subsystem: "com.flushedgolf.app", category: "tempo")

// MARK: - TempoSound

/// What the trainer needs from its sound. The app uses `TempoTones`; tests use a silent one.
@MainActor
protocol TempoSound: AnyObject {
    /// Get ready to play. False when the iPhone can't play it now: the trainer then runs on
    /// haptics alone.
    func start() -> Bool
    func play(_ beat: TempoBeat)
    /// Stop and hand the audio back to other apps
    func stop()
    /// Called when something outside took the sound away, such as a phone call
    var onInterrupted: (() -> Void)? { get set }
}

// MARK: - TempoTones

@MainActor
final class TempoTones: TempoSound {
    var onInterrupted: (() -> Void)?

    private var engine: AVAudioEngine?
    private var players: [TempoBeat: AVAudioPlayerNode] = [:]
    private var observers: [NSObjectProtocol] = []

    private static let sampleRate: Double = 44100
    /// Mono, as the buffers are. Letting the engine choose made it stereo, which crashes when a
    /// mono buffer is scheduled ("channelCount mismatch").
    private static let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)

    /// The three tones, made once: start rises C5 to E5, top is a short A5 click, impact a loud A4
    private static let buffers: [TempoBeat: AVAudioPCMBuffer] = {
        var made: [TempoBeat: AVAudioPCMBuffer] = [:]
        made[.start] = tone([(523.25, 0.08), (659.25, 0.08)], volume: 0.5, release: 0.015)
        made[.top] = tone([(880, 0.06)], volume: 0.5, release: 0.02)
        made[.impact] = tone([(440, 0.1)], volume: 0.7, release: 0.02)
        return made
    }()

    nonisolated init() {}

    func start() -> Bool {
        if let engine, engine.isRunning { return true }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            try buildEngine()
            observe()
            return true
        } catch {
            soundLog.error("Tempo sound could not start: \(error.localizedDescription, privacy: .public)")
            stop()
            return false
        }
    }

    func play(_ beat: TempoBeat) {
        guard let engine, engine.isRunning, let player = players[beat], let buffer = Self.buffers[beat] else { return }
        player.stop()
        player.scheduleBuffer(buffer, completionHandler: nil)
        player.play()
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers = []
        tearDownEngine()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Engine

    private func buildEngine() throws {
        tearDownEngine()
        let engine = AVAudioEngine()
        var players: [TempoBeat: AVAudioPlayerNode] = [:]
        for beat in [TempoBeat.start, .top, .impact] {
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: Self.format)
            players[beat] = player
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        self.players = players
    }

    private func tearDownEngine() {
        players.values.forEach { $0.stop() }
        engine?.stop()
        engine = nil
        players = [:]
    }

    /// A route or configuration change (AirPods, a speaker, the camera having used the
    /// microphone) stops the engine: build it again. An interruption (a call) ends the session.
    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.engine != nil else { return }
                soundLog.info("Tempo sound: audio configuration changed, rebuilding")
                do { try self.buildEngine() } catch {
                    soundLog.error("Tempo sound rebuild failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            MainActor.assumeIsolated {
                guard began, let self else { return }
                soundLog.info("Tempo sound: interrupted")
                self.onInterrupted?()
            }
        })
    }

    // MARK: - Tones

    /// Sine tones one after another, each with a 5 ms attack and a short release
    private static func tone(_ parts: [(frequency: Double, duration: Double)], volume: Float, release: Double) -> AVAudioPCMBuffer? {
        let total = parts.reduce(0) { $0 + AVAudioFrameCount(sampleRate * $1.duration) }
        guard let format, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = total
        var offset = 0
        for part in parts {
            let count = Int(sampleRate * part.duration)
            let step = 2.0 * Double.pi * part.frequency / sampleRate
            for frame in 0 ..< count {
                let time = Double(frame) / sampleRate
                var envelope = 1.0
                if time < 0.005 {
                    envelope = time / 0.005
                } else if time > part.duration - release {
                    envelope = max(0, (part.duration - time) / release)
                }
                samples[offset + frame] = Float(sin(step * Double(frame)) * envelope * Double(volume))
            }
            offset += count
        }
        return buffer
    }
}
