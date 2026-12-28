// MARK: - ReviewRequestTests.swift

// FlushedGolf - When the app asks for an App Store rating (`ReviewRequest`, 8 Dec 2026)

@testable import FlushedGolf
import Foundation
import Testing

@Suite("Review request")
final class ReviewRequestTests {
    /// A private defaults suite per test, never the app's own settings. Named after the test, not
    /// at random: iOS keeps a suite's emptied file, so random names left four new files in the
    /// app's Preferences folder on every run (8 Dec 2026). Tests run in parallel, so one per test.
    private var suiteNames: [String] = []

    deinit {
        for name in suiteNames { UserDefaults().removePersistentDomain(forName: name) }
    }

    private func request(version: String = "1.0.8", test: String = #function) -> (ReviewRequest, UserDefaults) {
        let name = "ReviewRequestTests.\(test.prefix { $0 != "(" })"
        suiteNames.append(name)
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (ReviewRequest(defaults: defaults, appVersion: version), defaults)
    }

    @Test("Asks after three different swings with a path, not before, and the same swing counts once")
    func threeSwings() {
        let (r, _) = request()
        let first = UUID()
        r.noteReviewed(swingWithPath: first)
        r.noteReviewed(swingWithPath: first)
        r.noteReviewed(swingWithPath: UUID())
        #expect(!r.shouldAsk)
        r.noteReviewed(swingWithPath: UUID())
        #expect(r.shouldAsk)
    }

    @Test("The Strobe Effect plus one swing is enough; the Strobe Effect alone is not")
    func strobe() {
        let (r, _) = request()
        r.noteStrobeSeen()
        #expect(!r.shouldAsk)
        r.noteReviewed(swingWithPath: UUID())
        #expect(r.shouldAsk)
    }

    @Test("Once asked, not again in the same version; a new version may ask again")
    func oncePerVersion() {
        let (r, defaults) = request(version: "1.0.8")
        (0..<3).forEach { _ in r.noteReviewed(swingWithPath: UUID()) }
        r.markAsked()
        #expect(!r.shouldAsk)
        #expect(ReviewRequest(defaults: defaults, appVersion: "1.0.9").shouldAsk)
    }

    @Test("No version, no prompt")
    func noVersion() {
        let (r, _) = request(version: "")
        (0..<3).forEach { _ in r.noteReviewed(swingWithPath: UUID()) }
        #expect(!r.shouldAsk)
    }
}
