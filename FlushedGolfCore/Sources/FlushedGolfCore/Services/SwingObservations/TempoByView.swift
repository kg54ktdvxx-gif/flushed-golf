// MARK: - TempoByView.swift

// FlushedGolf - Tempo is compared only within one camera view
//
// Stage 1 of Docs/COACH_PLAN_2026-12-07.md (decision C4, the owner, 7 Dec 2026: "One view only").
// The same swing reads a higher tempo face on than from behind: from behind, the first part of a
// slow takeaway moves along the camera's line of sight. Five swings filmed by both cameras at once
// read 0.4 to 3.3 higher face on (Docs/AUDIT_2026-11-22.md §2.1). So "against your usual", a tempo
// focus's reps and the Report Card each keep to one view. A swing's own tempo, and its verdict
// against the app's range, are the same in every view.

import Foundation

public enum TempoByView {
    /// The view a comparison keeps to when the golfer films both: the one with more swings, from
    /// behind on a tie. Swings with no view set don't decide it; nil when no swing has a view.
    public static func mainView(_ views: [DetectedCameraView]) -> DetectedCameraView? {
        let behind = views.count { $0 == .downTheLine }
        let faceOn = views.count { $0 == .faceOn }
        if behind == 0, faceOn == 0 { return nil }
        return faceOn > behind ? .faceOn : .downTheLine
    }

    /// "filmed from behind", "filmed face on", "with no view set": after "24 swings"
    public static func filmed(_ view: DetectedCameraView) -> String {
        switch view {
        case .downTheLine: "filmed from behind"
        case .faceOn: "filmed face on"
        case .unknown: "with no view set"
        }
    }

    /// "24 swings filmed from behind", "1 swing filmed face on"
    public static func swings(_ count: Int, _ view: DetectedCameraView) -> String {
        "\(count) \(count == 1 ? "swing" : "swings") \(filmed(view))"
    }

    /// The sentence's text where a build for `audience` may show it
    public static func shown(_ sentence: CoachSentence?, to audience: CoachAudience) -> String? {
        guard let sentence, sentence.isShown(to: audience) else { return nil }
        return sentence.text
    }

    // MARK: Words (drafts for the owner, 7 Dec 2026: V1, W2, W3 of the plan's §5)

    public enum Words {
        /// V1: the review's "against your usual", for a swing filmed face on
        public static let faceOnUsual = CoachSentence(
            "Face on, the same swing reads a higher tempo than from behind, so it's compared only with your face-on swings.", .draft
        )

        /// W2: the focus screen, for a tempo focus counted from one view
        public static func focusCounted(_ view: DetectedCameraView) -> CoachSentence? {
            switch view {
            case .downTheLine: focusFromBehind
            case .faceOn: focusFaceOn
            case .unknown: nil
            }
        }

        /// W3: under the Report Card's tempo chart, when it shades the golfer's own usual
        public static func band(_ view: DetectedCameraView) -> CoachSentence? {
            switch view {
            case .downTheLine: bandFromBehind
            case .faceOn: bandFaceOn
            case .unknown: nil
            }
        }

        static let focusFromBehind = CoachSentence(
            "Counted from swings filmed from behind. Face on, the same swing reads a higher tempo.", .draft
        )
        static let focusFaceOn = CoachSentence(
            "Counted from swings filmed face on. From behind, the same swing reads a lower tempo.", .draft
        )
        static let bandFromBehind = CoachSentence(
            "The shaded band is your own usual: the middle half of your last 30 days' swings filmed from behind.", .draft
        )
        static let bandFaceOn = CoachSentence(
            "The shaded band is your own usual: the middle half of your last 30 days' swings filmed face on.", .draft
        )

        /// Every sentence here, for the tests
        public static let all: [CoachSentence] = [faceOnUsual, focusFromBehind, focusFaceOn, bandFromBehind, bandFaceOn]
    }
}
