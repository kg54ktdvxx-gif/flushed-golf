// MARK: - FirstSwings.swift

// FlushedGolf - The first five swings of each session, against the training focus (coach plan
// stage 3, W1). What a golfer does at the start of a session, before the feel of the day has
// built up, shows what has stuck from the last one (library entry C3-PRN-002).

import Foundation

public enum FirstSwings {
    /// How many of a session's swings count as its first
    public static let swings = 5
    /// Fewer judged than this among them and nothing is said of the session (the owner, 8 Dec 2026)
    public static let fewestJudged = 3

    /// One session's first swings against the focus
    public struct Tally: Equatable, Sendable {
        public let start: Date
        public let met: Int
        public let judged: Int

        public init(start: Date, met: Int, judged: Int) {
            self.start = start
            self.met = met
            self.judged = judged
        }
    }

    /// `outcomes` are the session's swings filmed the way the focus counts, oldest first. Nil
    /// when fewer than `fewestJudged` of the first `swings` could be judged.
    public static func tally(start: Date, outcomes: [RepOutcome]) -> Tally? {
        let first = outcomes.prefix(swings)
        let judged = first.count { $0 != .notJudged }
        guard judged >= fewestJudged else { return nil }
        return Tally(start: start, met: first.count { $0 == .met }, judged: judged)
    }

    // MARK: Words (W1 of the plan's §5; a draft until the owner has read it in place)

    public enum Words {
        public static let heading = "First five swings of each session"

        /// "4 of 5 last session. These show what has stuck; the rest show how you're hitting it today."
        public static func lastSession(_ tally: Tally) -> CoachSentence {
            CoachSentence("\(tally.met) of \(tally.judged) last session. \(meaning)", .draft)
        }

        static let meaning = "These show what has stuck; the rest show how you're hitting it today."
    }

    /// W1 for the latest session, where a build for `audience` may show it: nil when that
    /// session's first swings gave no tally (`latest` is the tally of the newest session, if any)
    public static func shown(_ latest: Tally?, to audience: CoachAudience) -> String? {
        guard let latest else { return nil }
        let sentence = Words.lastSession(latest)
        return sentence.isShown(to: audience) ? sentence.text : nil
    }

    /// Whether `shown` gives text a golf coach hasn't reviewed yet
    public static func awaitsReview(_ latest: Tally?, for audience: CoachAudience) -> Bool {
        guard let latest, shown(latest, to: audience) != nil else { return false }
        return !Words.lastSession(latest).isReviewed
    }
}
