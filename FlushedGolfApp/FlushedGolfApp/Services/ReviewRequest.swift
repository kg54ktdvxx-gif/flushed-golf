// MARK: - ReviewRequest.swift

// FlushedGolf - When the app asks for an App Store rating (8 Dec 2026)
//
// The app had no ratings in any storefront on 8 Dec 2026 (iTunes lookup, US, UK, IE, AU, CA), and
// search results show stars beside every other swing app. The prompt comes at a moment of value,
// never on launch or after a failure: after the golfer has looked at the club path on three
// different swings, or has seen the Strobe Effect on one. It is asked from the Swings list, after the
// review has closed, and at most once per app version; iOS itself shows it at most three times a
// year and may show nothing. Plan: AppPulse `marketing/organic-plan-2026-12.md`, step 2.

import Foundation

struct ReviewRequest {
    /// Different swings reviewed with a club path drawn before the app asks
    static let swingsWithPath = 3

    private enum Key {
        static let reviewed = "reviewRequest.swingsReviewedWithPath"
        static let strobeSeen = "reviewRequest.strobeSeen"
        static let askedVersion = "reviewRequest.askedForVersion"
    }

    let defaults: UserDefaults
    /// The running app's version (CFBundleShortVersionString)
    let appVersion: String

    init(defaults: UserDefaults = .standard,
         appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        self.defaults = defaults
        self.appVersion = appVersion
    }

    /// A swing's review closed with its club path drawn
    func noteReviewed(swingWithPath id: UUID) {
        var ids = defaults.stringArray(forKey: Key.reviewed) ?? []
        let key = id.uuidString
        guard !ids.contains(key) else { return }
        ids.append(key)
        // Only the count matters; keep the list short
        defaults.set(Array(ids.suffix(Self.swingsWithPath)), forKey: Key.reviewed)
    }

    /// The Strobe Effect was shown on a swing
    func noteStrobeSeen() {
        defaults.set(true, forKey: Key.strobeSeen)
    }

    /// Whether to ask now: enough value seen, and not yet asked in this version
    var shouldAsk: Bool {
        guard !appVersion.isEmpty, defaults.string(forKey: Key.askedVersion) != appVersion else { return false }
        let reviewed = defaults.stringArray(forKey: Key.reviewed)?.count ?? 0
        return reviewed >= Self.swingsWithPath || (defaults.bool(forKey: Key.strobeSeen) && reviewed >= 1)
    }

    /// The prompt was requested: not again until the next version
    func markAsked() {
        defaults.set(appVersion, forKey: Key.askedVersion)
    }

    #if DEBUG
        /// Development only (`--allow-review-prompt`): two swings already counted and nothing asked,
        /// so closing the review of one more swing with a path asks. Seeded inside the app because
        /// writing its preferences from the simulator's command line wasn't reliably seen by it
        /// (8 Dec 2026).
        func prepareForVerification() {
            defaults.set([UUID().uuidString, UUID().uuidString], forKey: Key.reviewed)
            defaults.removeObject(forKey: Key.strobeSeen)
            defaults.removeObject(forKey: Key.askedVersion)
        }
    #endif
}
