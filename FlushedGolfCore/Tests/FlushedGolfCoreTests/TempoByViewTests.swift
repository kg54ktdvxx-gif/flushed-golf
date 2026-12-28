// MARK: - TempoByViewTests.swift

// FlushedGolf - Tempo compared only within one camera view (stage 1 of the coach plan, decision
// C4, 7 Dec 2026): which view a comparison keeps to, how a view is written, and that the new
// sentences are drafts the owner's builds show and App Store builds don't

@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Tempo by view")
struct TempoByViewTests {
    /// The drafts, word for word as the owner is shown them on 7 Dec 2026 (V1, W2, W3 of the plan's
    /// §5). Approving one turns it into `approvedByOwner` here and in `TempoByView.Words`.
    static let drafts: Set<String> = [
        "Face on, the same swing reads a higher tempo than from behind, so it's compared only with your face-on swings.",
        "Counted from swings filmed from behind. Face on, the same swing reads a higher tempo.",
        "Counted from swings filmed face on. From behind, the same swing reads a lower tempo.",
        "The shaded band is your own usual: the middle half of your last 30 days' swings filmed from behind.",
        "The shaded band is your own usual: the middle half of your last 30 days' swings filmed face on.",
    ]

    @Test("A comparison keeps to the view with more swings, from behind on a tie, and never to an unset view while one is set")
    func theMainView() {
        #expect(TempoByView.mainView([.downTheLine, .faceOn, .faceOn]) == .faceOn)
        #expect(TempoByView.mainView([.downTheLine, .faceOn]) == .downTheLine)
        #expect(TempoByView.mainView([.unknown, .unknown, .faceOn]) == .faceOn)
        #expect(TempoByView.mainView([.unknown]) == nil)
        #expect(TempoByView.mainView([]) == nil)
    }

    @Test("A view is written as the golfer would say it")
    func theWords() {
        #expect(TempoByView.swings(24, .downTheLine) == "24 swings filmed from behind")
        #expect(TempoByView.swings(1, .faceOn) == "1 swing filmed face on")
        #expect(TempoByView.swings(3, .unknown) == "3 swings with no view set")
    }

    @Test("The new sentences are drafts: the owner's builds show them, App Store builds show none")
    func theDraftsAreGated() {
        let all = TempoByView.Words.all
        #expect(Set(all.map(\.text)) == Self.drafts, "the app's sentences and the drafts shown to the owner differ")
        #expect(all.count == Self.drafts.count)
        #expect(all.allSatisfy { $0.review == .draft && !$0.isReviewed })
        for sentence in all {
            #expect(TempoByView.shown(sentence, to: .everyone) == nil, "an App Store build would show \(sentence.text)")
            #expect(TempoByView.shown(sentence, to: .owner) == sentence.text)
        }
        // A view with no sentence of its own has none
        #expect(TempoByView.Words.focusCounted(.unknown) == nil)
        #expect(TempoByView.Words.band(.unknown) == nil)
        #expect(TempoByView.Words.focusCounted(.faceOn)?.text.hasPrefix("Counted from swings filmed face on") == true)
        #expect(TempoByView.Words.band(.downTheLine)?.text.hasSuffix("filmed from behind.") == true)
    }

    @Test("A draft reaches only the owner's builds; approved, still only theirs; reviewed, everyone's")
    func theReviewStates() {
        let draft = CoachSentence("draft", .draft)
        #expect(!draft.isShown(to: .everyone))
        #expect(draft.isShown(to: .owner))
        #expect(!draft.isReviewed)
        #expect(!CoachSentence("approved", .approvedByOwner("7 Dec 2026")).isShown(to: .everyone))
        #expect(CoachSentence("reviewed", .reviewedByCoach("register entry")).isShown(to: .everyone))
    }
}
