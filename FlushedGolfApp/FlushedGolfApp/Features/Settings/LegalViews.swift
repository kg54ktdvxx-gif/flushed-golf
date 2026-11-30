import SwiftUI

// MARK: - PrivacyPolicyView

/// The privacy policy, in the app (App Store guideline 5.1.1(i) asks for it to be reachable in the
/// app as well as from the App Store). Rewritten 18 Nov 2026 when analytics was removed: the old text
/// described accounts, cloud sync and analytics the app doesn't have.
///
/// The same text is published at https://kg54ktdvxx-gif.github.io/flushedgolf-privacy/ (repository
/// `kg54ktdvxx-gif/flushedgolf-privacy`, since 23 Nov 2026), the address for App Store Connect. Keep the
/// two in step, and update `effectiveDate` whenever the text changes.
struct PrivacyPolicyView: View {
    static let effectiveDate = "23 November 2026"
    /// The app's own support address (the owner, 23 Nov 2026), also on the policy's web page
    static let contactEmail = "busiest-21.qualm@icloud.com"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Effective \(Self.effectiveDate)")
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)

                section(
                    "The short version",
                    "Flushed Golf has no account and no server. Your videos, and everything the app works out from them, stay on your iPhone. We don't collect, see or sell any of it."
                )
                section(
                    "What the app keeps on your iPhone",
                    """
                    • The swing videos you film or import, with their sound.
                    • What the app measures from them: body pose, club path, phases and tempo.
                    • Your drawings and notes, and your settings, such as which hand you swing with.
                    """
                )
                section(
                    "Camera, microphone and Photos",
                    """
                    • Camera: to film your swing.
                    • Microphone: to hear the strike, which times impact. The sound is saved with the video.
                    • Photos: only when you import a video, to read the full slow-motion original of the video you picked.
                    You can turn any of these off in Settings › Apps › Flushed Golf.
                    """
                )
                section(
                    "Nothing is sent anywhere",
                    "The app sends nothing to us or anyone else: no analytics, no crash reports, no advertising and no tracking. All analysis runs on your iPhone. Videos only leave it when you share one yourself, to the app or person you choose."
                )
                section(
                    "Backups",
                    "Like your other apps' data, your swings are included in your iPhone's iCloud or computer backup if you have backups turned on. That backup is yours, under Apple's terms; we can't see it."
                )
                section(
                    "Deleting your data",
                    "Delete a swing from Swings, or everything from Settings › Delete All Swings. Deleting the app removes all of it."
                )
                section(
                    "Children",
                    "The app collects nothing from anyone, children included."
                )
                section(
                    "Changes",
                    "If this policy changes, the new version will be in the app and at its web address, with a new date."
                )
                section(
                    "Questions",
                    "Email \(Self.contactEmail)."
                )
            }
            .padding(.horizontal, Design.Space.page)
            .padding(.vertical, Design.Space.gap)
        }
        .background(Design.Palette.surface)
        .navigationTitle("Privacy Policy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Text(body)
                .font(Design.TextStyle.body)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    NavigationStack { PrivacyPolicyView() }
}
