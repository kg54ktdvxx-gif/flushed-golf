// MARK: - CoachReview.swift

// FlushedGolf - Who may read each sentence of the coach's text: approved by the owner, then
// reviewed by a golf coach
//
// Stage 0 of Docs/COACH_PLAN_2026-12-07.md (decision C2, the owner, 7 Dec 2026: "Yes, start stage
// 0"). Coach text new since 1.0.7, starting with the measurement cards, reaches App Store users
// only once a golf coach has reviewed it (decision M4 of the golf research). Until then it shows
// only in the owner's builds: the app compiles those with COACH_PREVIEW (Debug, and the phone's
// Release build) and passes `CoachAudience.owner`. An App Store build passes `.everyone`. The
// text 1.0.7 put on the App Store (`SwingCoaching`) is not gated: it stays until the review.
//
// The review itself is stage 5 of the plan: a register beside the library with each sentence's
// verdict, reviewer, date and reason. A sentence is marked `reviewedByCoach` only from there.

import Foundation

// MARK: - CoachAudience

/// Who the app is built for, as far as the coach's text goes. Every function that hands out
/// gated text takes one, with no default, so no screen can forget it.
public enum CoachAudience: Sendable, Equatable {
    /// App Store builds: only what a golf coach has reviewed
    case everyone
    /// The owner's builds (COACH_PREVIEW): also what the owner approved and a coach hasn't
    /// reviewed yet, marked as a preview where it is shown
    case owner
}

// MARK: - CoachSentence

/// One sentence of the coach's text, word for word as approved, and how far its review has gone
public struct CoachSentence: Hashable, Sendable {
    public enum Review: Hashable, Sendable {
        /// Written for the owner to approve: shown in the owner's builds only, so they can read it
        /// in place before they approve it (stage 1, 7 Dec 2026)
        case draft
        /// The owner approved it, on the date given; a golf coach hasn't reviewed it yet
        case approvedByOwner(String)
        /// A golf coach reviewed it: the review register's entry for it (stage 5)
        case reviewedByCoach(String)
    }

    public let text: String
    public let review: Review

    public init(_ text: String, _ review: Review) {
        self.text = text
        self.review = review
    }

    public var isReviewed: Bool {
        if case .reviewedByCoach = review { true } else { false }
    }

    /// Whether a build for `audience` may show it
    public func isShown(to audience: CoachAudience) -> Bool {
        switch audience {
        case .everyone: isReviewed
        case .owner: true
        }
    }
}
