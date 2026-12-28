// MARK: - CaptureProbeRangeSequence.swift

// FlushedGolf - Capture probe range sequence (Phase 0 of Docs/TRACKING_RD_PLAN.md)
//
// The fixed list of clips the owner records at the range, grouped so the phone moves once
// (down the line, then face on) and the club changes once per three clips. Each step pins the
// capture format and shutter; the view model applies them, so the golfer never touches a picker.

// A developer tool, opened only from Settings › Developer in debug builds: left out of release builds.
#if DEBUG
import AVFoundation
import Foundation

// MARK: - CaptureProbeRangeView

@available(iOS 27.0, *)
enum CaptureProbeRangeView: String, CaseIterable {
    /// Camera on the target line, 3–4 m behind the ball, pointing at the target.
    case downTheLine = "dtl"
    /// Camera 3–4 m in front of the golfer, square to the chest, perpendicular to the target line.
    case faceOn = "faceon"

    var title: String {
        switch self {
        case .downTheLine: "From behind"
        case .faceOn: "Face on"
        }
    }

    /// One sentence on where the phone goes, shown under the step and spoken when the view changes.
    var placement: String {
        switch self {
        case .downTheLine: "Phone on the target line, 3 to 4 metres behind the ball, pointing at the target, hip height."
        case .faceOn: "Phone 3 to 4 metres in front of you, square to your chest, hip height."
        }
    }
}

// MARK: - CaptureProbeRangeStep

@available(iOS 27.0, *)
struct CaptureProbeRangeStep: Identifiable, Hashable {
    /// 1-based position in the sequence.
    let number: Int
    let view: CaptureProbeRangeView
    let club: String
    let width: Int
    let height: Int
    let frameRate: Double
    let shutter: CaptureProbeShutter

    var id: Int { number }

    /// Goes into the clip file name and sidecar: "dtl_driver", "faceon_7iron".
    var label: String {
        let clubSlug = club.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
        return "\(view.rawValue)_\(clubSlug)"
    }

    var formatTitle: String { height >= 2160 ? "4K \(Int(frameRate))" : "1080p \(Int(frameRate))" }

    var title: String { "\(club) · \(formatTitle) · \(shutter.label)" }

    /// What the phone says when the step starts. Short, because the golfer is 4 m away.
    var spoken: String {
        let shutterSpoken: String = switch shutter {
        case .auto: "auto"
        case let .fixed(seconds): Self.spokenNumber(Int((1 / seconds).rounded()))
        }
        let formatSpoken = height >= 2160 ? " 4K." : ""
        return "Clip \(number). \(club).\(formatSpoken) \(shutterSpoken)."
    }

    private static func spokenNumber(_ n: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: n), number: .spellOut)
    }

    /// Prefer the 420v pixel format, which is what the production capture path uses; fall back to
    /// any format with the same size and frame rate.
    func matchingFormat(in formats: [CaptureProbeFormat]) -> CaptureProbeFormat? {
        let candidates = formats.filter {
            $0.width == width && $0.height == height && Int($0.maxFrameRate) == Int(frameRate)
        }
        return candidates.first { $0.pixelFormat == "420v" } ?? candidates.first
    }

    // MARK: Sequence

    static let clubs = ["Driver", "7-iron", "Wedge"]

    /// Per view, per club: 1080p240 auto, 1080p240 1/2000, 4K120 1/2000. 18 steps.
    static func sequence() -> [CaptureProbeRangeStep] {
        var steps: [CaptureProbeRangeStep] = []
        for view in CaptureProbeRangeView.allCases {
            for club in clubs {
                steps.append(.init(number: steps.count + 1, view: view, club: club, width: 1920, height: 1080, frameRate: 240, shutter: .auto))
                steps.append(.init(number: steps.count + 1, view: view, club: club, width: 1920, height: 1080, frameRate: 240, shutter: .fixed(1.0 / 2000)))
                steps.append(.init(number: steps.count + 1, view: view, club: club, width: 3840, height: 2160, frameRate: 120, shutter: .fixed(1.0 / 2000)))
            }
        }
        return steps
    }
}

// MARK: - CaptureProbeRunState

/// What the hands-free run is doing. Drawn full screen so it reads from 4 m.
@available(iOS 27.0, *)
enum CaptureProbeRunState: Equatable {
    case idle
    /// Seconds until recording starts.
    case countdown(Int)
    case recording
    /// The next step needs the phone moved; waiting for a tap.
    case waitingForMove
    case finished
}

// MARK: - CaptureProbeVoice

/// Spoken prompts that ignore the ring/silent switch. A range is loud and for down-the-line clips
/// the screen faces the golfer's back, so audio is the primary cue.
@available(iOS 27.0, *)
@MainActor
final class CaptureProbeVoice {
    private let synthesizer = AVSpeechSynthesizer()

    func activate() {
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audio.setActive(true)
    }

    func deactivate() {
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    func say(_ text: String, interrupting: Bool = false) {
        if interrupting { synthesizer.stopSpeaking(at: .immediate) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.volume = 1
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }
}
#endif
