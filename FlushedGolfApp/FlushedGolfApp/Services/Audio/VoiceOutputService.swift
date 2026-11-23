import AVFoundation
import Combine

/// Text-to-Speech (TTS) output service for delivering coaching insights.
///
/// This is the voice delivery layer — it speaks text aloud using AVSpeechSynthesizer.
/// The coaching *content* comes from `SwingCoachAI` (the analysis brain).
///
/// Handles multi-language support, audio session mixing (ducking), and voice selection.
/// Automatically syncs with LocalizationManager for consistent language experience.
@MainActor
public class VoiceOutputService: NSObject, AVSpeechSynthesizerDelegate, ObservableObject {
    public static let shared = VoiceOutputService()

    private let synthesizer = AVSpeechSynthesizer()
    private var audioSession: AVAudioSession {
        AVAudioSession.sharedInstance()
    }

    @Published public var isSpeaking: Bool = false

    // Config
    private var volume: Float = 1.0
    private var rate: Float = AVSpeechUtteranceDefaultSpeechRate
    private var pitch: Float = 1.0

    /// Voice Selection
    @Published public var selectedVoiceIdentifier: String? {
        didSet {
            UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "selected_coach_voice_id")
        }
    }

    public var availableVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
    }

    override private init() {
        self.selectedVoiceIdentifier = UserDefaults.standard.string(forKey: "selected_coach_voice_id")
        super.init()
        synthesizer.delegate = self
        setupAudioSession()
    }

    /// Returns the appropriate language code for TTS based on LocalizationManager
    /// Maps app language codes to AVSpeechSynthesizer-compatible locale codes
    private func getTTSLanguageCode() -> String {
        let appLanguage = LocalizationManager.shared.currentLanguage

        // Map app language codes to TTS locale codes
        switch appLanguage {
        case "en": return "en-US"
        case "es": return "es-ES"
        case "ja": return "ja-JP"
        case "ko": return "ko-KR"
        case "zh-Hans": return "zh-CN"
        case "de": return "de-DE"
        case "fr": return "fr-FR"
        default: return "en-US"
        }
    }

    private func setupAudioSession() {
        do {
            // Playback category with duckOthers option allows background music to continue at lower volume
            try audioSession.setCategory(.playback, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            AppLog.general.error("Failed to setup audio session: \(error, privacy: .public)")
        }
    }

    /// Speak the given text with language awareness
    /// - Parameters:
    ///   - text: The text to speak
    ///   - languageCode: Optional ISO language code (e.g., "en-US", "es-ES"). Defaults to app's selected language from
    /// LocalizationManager.
    ///   - forceInterrupt: If true, stops current speech immediately before speaking new text.
    public func speak(_ text: String, languageCode: String? = nil, forceInterrupt: Bool = true) {
        if forceInterrupt, synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: text)

        // Voice Selection: Use selected voice or find best match
        // Default to app's selected language for consistent experience
        let code = languageCode ?? getTTSLanguageCode()
        if let voice = findBestVoice(for: code) {
            utterance.voice = voice
        }

        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        utterance.volume = volume

        synthesizer.speak(utterance)
    }

    public func pause() {
        if synthesizer.isSpeaking {
            synthesizer.pauseSpeaking(at: .immediate)
            isSpeaking = false // Update UI state
        }
    }

    public func continueSpeaking() {
        if synthesizer.isPaused {
            synthesizer.continueSpeaking()
            isSpeaking = true
        }
    }

    public func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    // MARK: - Voice Selection Strategy

    private func findBestVoice(for languageCode: String) -> AVSpeechSynthesisVoice? {
        // 1. If user has explicitly selected a voice, use it
        if let id = selectedVoiceIdentifier,
           let selectedVoice = availableVoices.first(where: { $0.identifier == id }) {
            return selectedVoice
        }

        // 2. Try to find a premium/enhanced voice for the specific locale
        let voices = AVSpeechSynthesisVoice.speechVoices()

        // Filter by language
        let localeVoices = voices.filter { $0.language.starts(with: String(languageCode.prefix(2))) }

        // Prefer "premium" quality if available (iOS 16+)
        if let premium = localeVoices.first(where: { $0.quality == .premium }) {
            return premium
        }

        // Fallback to "enhanced"
        if let enhanced = localeVoices.first(where: { $0.quality == .enhanced }) {
            return enhanced
        }

        // Fallback to default for locale
        return AVSpeechSynthesisVoice(language: languageCode)
    }

    // MARK: - AVSpeechSynthesizerDelegate

    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didStart utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            self.isSpeaking = true
        }
    }

    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }

    public nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            self.isSpeaking = false
        }
    }
}
