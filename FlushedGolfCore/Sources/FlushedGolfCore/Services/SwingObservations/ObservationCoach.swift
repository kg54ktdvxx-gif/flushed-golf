// MARK: - ObservationCoach.swift

// FlushedGolf - Coaching from what was measured: Apple's on-device model when it is available,
// the app's written coaching otherwise
//
// Stage 6 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026), the owner's choice in the interview:
// "what's measured, on-device AI", with a fixed-text fallback so it always works. The model sees
// only the measured facts, the one thing to work on (SwingCoaching.focus) and the written cause as
// background. It writes the cause for this golfer and picks a drill from the app's own library;
// the cue is always the written one. So it cannot coach from things the app did not see or
// invent a drill. SwingCoachAI, the older coach, is built on the stand-in 3D body faults and stays unused.

import Foundation
#if canImport(FoundationModels)
    import FoundationModels
#endif

// MARK: - ObservationCoach

public enum ObservationCoach {
    /// Whether Apple's on-device model can write the coaching on this device now
    public static var isModelAvailable: Bool {
        #if canImport(FoundationModels)
            if #available(iOS 26, macOS 26, *) {
                return SystemLanguageModel.default.isAvailable
            }
        #endif
        return false
    }

    /// The model's coaching when it is available and answers sensibly; the written coaching
    /// otherwise. Never throws.
    public static func coach(_ observations: SwingObservations) async -> CoachingNote {
        let written = SwingCoaching.written(for: observations)
        // Nothing to work on, or tempo: the written note already gives the golfer's own numbers
        // both ways. Asked about tempo, the model merged "quick back, or slow down" into "and"
        // (18 Nov 2026), claiming more than was measured.
        guard ![.keep, .tempoQuick, .tempoSlow, .clubLeftPicture].contains(written.focus) else { return written }
        #if canImport(FoundationModels)
            if #available(iOS 26, macOS 26, *), SystemLanguageModel.default.isAvailable {
                if let modelNote = try? await modelCoaching(observations, written: written) {
                    return modelNote
                }
            }
        #endif
        return written
    }

    // MARK: - Prompt

    static let instructions = """
    You are a golf coach writing for one golfer about one swing they filmed on their iPhone. \
    You are given what was measured, the one thing to work on, and what coaches usually see behind it. \
    Explain that one thing for this golfer, using their own numbers. Do not invent causes: stay with the \
    background given, and where it gives more than one possible cause, keep them all. Tempo and the club's track are separate measurements; never say one causes the other. \
    Never state anything that was not measured, such as the grip, the club face, the body or where the ball \
    went. Write plain British English, warm and direct, with no exclamation marks and no grades.
    """

    /// What the model is asked, in words
    static func prompt(_ observations: SwingObservations, written: CoachingNote) -> String {
        let facts = SwingCoaching.facts(observations).map { "- \($0)" }.joined(separator: "\n")
        let drills = written.drills.map { "- \($0.rawValue) (\($0.title)): \($0.instructions)" }.joined(separator: "\n")
        return """
        Measured on this swing:
        \(facts)

        The one thing to work on: \(focusDescription(written.focus)).

        What coaches usually see behind it: \(written.cause)
        A cue coaches use: \(written.cue)

        Write the cause for this golfer in one or two sentences, and give the id of the one of these drills \
        that suits them best:
        \(drills)
        """
    }

    static func focusDescription(_ focus: CoachingNote.Focus) -> String {
        switch focus {
        case .overTheTop: "the club coming down above the line from the ball through the shoulder (over the top)"
        case .fromInside: "the club coming down below the line from the ball through the hands (from too far inside)"
        case .downAboveBack: "the club coming down above the path it went back on"
        case .tempoQuick: "the downswing taking a bigger share of the swing than in a 3:1 tempo"
        case .tempoSlow: "the backswing taking more than three times as long as the downswing"
        case .keep: "nothing stands out"
        case .clubLeftPicture: "the club head leaving the picture, so nothing about its path was measured"
        }
    }

    /// The model's answer made safe: its cause only if it is there and not too long, its drill only
    /// if it is one of the drills offered. The cue is always the written one: on 18 Nov 2026 the
    /// model's own cues described the fault instead of what to do ("Backswing takes more time.",
    /// "Club should come down below line."), while its causes, given the background, were good.
    static func checked(cause: String, drillID: String?, written: CoachingNote) -> CoachingNote? {
        let cause = cause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cause.isEmpty, cause.count <= 400 else { return nil }
        let chosen = written.drills.first { $0.rawValue == drillID }
        // The chosen drill first, then the other one offered
        let drills = chosen.map { [$0] + written.drills.filter { $0 != chosen } } ?? written.drills
        return CoachingNote(focus: written.focus, cause: cause, cue: written.cue, drills: drills, source: .onDeviceModel)
    }

    #if canImport(FoundationModels)
        @available(iOS 26, macOS 26, *)
        @Generable
        struct ModelAnswer {
            @Guide(description: "The most likely cause of the thing to work on, in one or two sentences, using only the measurements given")
            var cause: String
            @Guide(description: "The id of the chosen drill: tempoTrainer, countIt, headcoverOutside, pumpDrill, headcoverInside or feetTogether")
            var drill: String
        }

        @available(iOS 26, macOS 26, *)
        private static func modelCoaching(_ observations: SwingObservations, written: CoachingNote) async throws -> CoachingNote? {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: prompt(observations, written: written),
                generating: ModelAnswer.self,
                options: GenerationOptions(temperature: 0.3)
            )
            let answer = response.content
            return checked(cause: answer.cause, drillID: answer.drill, written: written)
        }
    #endif
}
