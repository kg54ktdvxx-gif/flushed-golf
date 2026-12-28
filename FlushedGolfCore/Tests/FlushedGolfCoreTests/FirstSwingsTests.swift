// MARK: - FirstSwingsTests.swift

// FlushedGolf - The first five swings of a session against the focus: which swings, and when
// nothing is said.

import Foundation
import Testing
@testable import FlushedGolfCore

@Suite("First swings")
struct FirstSwingsTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Only the first five swings count, however many follow")
    func firstFiveOnly() {
        let outcomes: [RepOutcome] = [.met, .missed, .met, .met, .missed, .met, .met, .met]
        #expect(FirstSwings.tally(start: start, outcomes: outcomes) == .init(start: start, met: 3, judged: 5))
    }

    @Test("A swing that couldn't be judged is one of the five, and isn't counted either way")
    func notJudgedTakesAPlace() {
        let outcomes: [RepOutcome] = [.met, .notJudged, .missed, .notJudged, .met, .met]
        #expect(FirstSwings.tally(start: start, outcomes: outcomes) == .init(start: start, met: 2, judged: 3))
    }

    @Test("Fewer than three judged among the five: nothing is said, even with judged swings later")
    func tooFewJudged() {
        let outcomes: [RepOutcome] = [.met, .notJudged, .notJudged, .met, .notJudged, .met, .met, .met]
        #expect(FirstSwings.tally(start: start, outcomes: outcomes) == nil)
        #expect(FirstSwings.tally(start: start, outcomes: [.met, .met]) == nil)
        #expect(FirstSwings.tally(start: start, outcomes: [.met, .missed, .met]) != nil)
    }

    @Test("W1 as the plan words it, in the owner's builds only until a coach has reviewed it")
    func words() {
        let tally = FirstSwings.Tally(start: start, met: 4, judged: 5)
        #expect(FirstSwings.shown(tally, to: .owner)
            == "4 of 5 last session. These show what has stuck; the rest show how you're hitting it today.")
        #expect(FirstSwings.shown(tally, to: .everyone) == nil)
        #expect(FirstSwings.shown(nil, to: .owner) == nil)
        #expect(FirstSwings.awaitsReview(tally, for: .owner))
        #expect(!FirstSwings.awaitsReview(tally, for: .everyone))
    }
}
