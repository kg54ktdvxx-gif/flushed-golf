// AudioFeedbackService.swift
// FlushedGolfApp
//
// Audio feedback for recording triggers - countdown beeps and confirmations

import AVFoundation
import Foundation

/// Service for playing audio feedback during recording trigger flow
@MainActor
@Observable
final class AudioFeedbackService {
    // MARK: - Types

    enum SoundType {
        case handDetected // Soft confirmation when hand signal detected
        case countdownBeep // Regular beep during countdown
        case countdownFinal // Final beep before recording
        case recordingStarted // Recording has begun
        case recordingStopped // Recording complete
        case swingSaved // Swing saved successfully — rising double-beep confirmation
    }

    enum CountdownState: Equatable {
        case idle
        case counting(remaining: Int)
        case complete
    }

    // MARK: - Properties

    private(set) var countdownState: CountdownState = .idle
    private(set) var isPlaying = false

    private var audioPlayer: AVAudioPlayer?
    private var speechSynthesizer: AVSpeechSynthesizer?
    private var countdownTask: Task<Void, Never>?

    /// Volume for sound effects (0.0 - 1.0)
    var volume: Float = 0.8

    /// Whether to use voice announcements
    var useVoice: Bool = true

    // MARK: - Initialization

    /// It plays through whatever audio the screen has set up. It used to switch the phone to
    /// playback only when it was made, which the filming screen then had to undo before the
    /// camera started: filming's audio is set in one place (`FilmAudio`), and nothing else sets it.
    init() {}

    // MARK: - Public Methods

    /// Play a single sound effect
    func playSound(_ type: SoundType) {
        Task {
            await playSoundAsync(type)
        }
    }

    /// Start countdown with beeps
    /// - Parameters:
    ///   - seconds: Number of seconds to count down (default 3)
    ///   - onComplete: Callback when countdown finishes
    func startCountdown(seconds: Int = 3, onComplete: @escaping () -> Void) {
        // Cancel any existing countdown
        countdownTask?.cancel()

        countdownState = .counting(remaining: seconds)

        countdownTask = Task { @MainActor in
            // Initial voice announcement
            if useVoice {
                speak("Ready")
                try? await Task.sleep(for: .milliseconds(600))
            }

            // Countdown beeps
            for remaining in (1 ... seconds).reversed() {
                guard !Task.isCancelled else { return }

                countdownState = .counting(remaining: remaining)

                if remaining == 1 {
                    await playSoundAsync(.countdownFinal)
                } else {
                    await playSoundAsync(.countdownBeep)
                }

                // Wait before next beep (or recording)
                if remaining > 1 {
                    try? await Task.sleep(for: .seconds(1))
                } else {
                    // Shorter delay before final action
                    try? await Task.sleep(for: .milliseconds(800))
                }
            }

            guard !Task.isCancelled else { return }

            countdownState = .complete
            await playSoundAsync(.recordingStarted)

            onComplete()
        }
    }

    /// Cancel an in-progress countdown
    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownState = .idle
    }

    /// Play confirmation that hand signal was detected
    func playHandDetectedConfirmation() {
        playSound(.handDetected)
        if useVoice {
            speak("Signal detected")
        }
    }

    /// Play recording stopped sound
    func playRecordingStopped() {
        playSound(.recordingStopped)
    }

    /// Speak a phrase
    func speak(_ text: String) {
        if speechSynthesizer == nil {
            speechSynthesizer = AVSpeechSynthesizer()
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.1 // Slightly faster
        utterance.volume = volume
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")

        speechSynthesizer?.speak(utterance)
    }

    // MARK: - Private Methods

    private func playSoundAsync(_ type: SoundType) async {
        isPlaying = true
        defer { isPlaying = false }

        // Generate tone using AudioToolbox for reliability
        let (frequency, duration): (Double, Double) = switch type {
        case .handDetected:
            (880, 0.15) // A5 - short confirmation

        case .countdownBeep:
            (660, 0.2) // E5 - regular beep

        case .countdownFinal:
            (880, 0.3) // A5 - longer final beep

        case .recordingStarted:
            (1047, 0.25) // C6 - high start tone

        case .recordingStopped:
            (523, 0.3) // C5 - lower stop tone

        case .swingSaved:
            (0, 0) // Handled below as double-beep
        }

        if type == .swingSaved {
            // Rising double-beep: 880 Hz then 1047 Hz — distinct "ding-ding!" confirmation
            playTone(frequency: 880, duration: 0.12)
            try? await Task.sleep(for: .milliseconds(60))
            playTone(frequency: 1047, duration: 0.15)
        } else {
            playTone(frequency: frequency, duration: duration)
        }

        // Wait for sound to complete
        try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
    }

    private func playTone(frequency: Double, duration: Double) {
        let sampleRate: Double = 44100
        let samples = Int(sampleRate * duration)

        var audioData = [Float](repeating: 0, count: samples)

        // Generate sine wave with fade in/out
        let fadeLength = min(samples / 10, 1000)

        for i in 0 ..< samples {
            let time = Double(i) / sampleRate
            var amplitude = sin(2.0 * .pi * frequency * time)

            // Apply fade envelope
            if i < fadeLength {
                amplitude *= Double(i) / Double(fadeLength)
            } else if i > samples - fadeLength {
                amplitude *= Double(samples - i) / Double(fadeLength)
            }

            audioData[i] = Float(amplitude * Double(volume))
        }

        // Create audio buffer and play
        playBuffer(audioData, sampleRate: sampleRate)
    }

    private func playBuffer(_ samples: [Float], sampleRate: Double) {
        // Create WAV data in memory
        let wavData = createWAVData(samples: samples, sampleRate: Int(sampleRate))

        do {
            audioPlayer = try AVAudioPlayer(data: wavData)
            audioPlayer?.volume = volume
            audioPlayer?.play()
        } catch {
            appWarning(.general,"⚠️ AudioFeedbackService: Failed to play audio: \(error)")
            // Fallback to system sound
            AudioServicesPlaySystemSound(1057) // System beep
        }
    }

    private func createWAVData(samples: [Float], sampleRate: Int) -> Data {
        var data = Data()

        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate * Int(numChannels) * Int(bitsPerSample / 8))
        let blockAlign = numChannels * bitsPerSample / 8
        let subchunk2Size = UInt32(samples.count * Int(bitsPerSample / 8))
        let chunkSize = 36 + subchunk2Size

        // RIFF header
        data.append(contentsOf: "RIFF".utf8)
        data.append(contentsOf: withUnsafeBytes(of: chunkSize.littleEndian) { Array($0) })
        data.append(contentsOf: "WAVE".utf8)

        // fmt subchunk
        data.append(contentsOf: "fmt ".utf8)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian) { Array($0) }) // PCM
        data.append(contentsOf: withUnsafeBytes(of: numChannels.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(sampleRate).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: byteRate.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: blockAlign.littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: bitsPerSample.littleEndian) { Array($0) })

        // data subchunk
        data.append(contentsOf: "data".utf8)
        data.append(contentsOf: withUnsafeBytes(of: subchunk2Size.littleEndian) { Array($0) })

        // Convert float samples to 16-bit PCM
        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let int16Value = Int16(clamped * Float(Int16.max))
            data.append(contentsOf: withUnsafeBytes(of: int16Value.littleEndian) { Array($0) })
        }

        return data
    }
}
