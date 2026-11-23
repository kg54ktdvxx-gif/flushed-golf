// MARK: - SetupGuideView.swift

// FlushedGolf - How to film: where the phone goes, and why the camera and microphone are needed
//
// Shown once before the camera first opens, and again from the camera's ? and from Settings
// (Docs/APP_EXPERIENCE_PLAN_2026-11-17.md §3.2). The first time, its last line says what iOS is
// about to ask and why, so the system prompts arrive with a reason (Apple HIG, Privacy: a primer
// with one button that leads to the system alert).

import SwiftUI

// MARK: - SetupGuide

enum SetupGuide {
    /// Set once the golfer has been through the guide before the camera
    static let seenKey = "setup_guide_seen"
}

// MARK: - SetupGuideView

/// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("How to
/// film"). Before the first film it is a screen of its own, with "Not now" as a close at the
/// leading side and one green button, "Open the Camera". As help it is a sheet with the one close;
/// a Done standing alone has gone.
struct SetupGuideView: View {
    enum Mode {
        /// Before the camera opens for the first time: ends with the permission reasons
        case beforeFirstFilm
        /// From the camera's ? and from Settings
        case help
    }

    let mode: Mode
    /// "Open the Camera" (first time) or the sheet's close (help)
    let onDone: () -> Void
    /// Closes without filming (first time only)
    var onCancel: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch mode {
        case .help:
            ScrollView {
                guide
                    .padding(.horizontal, Design.Space.margin)
                    .padding(.vertical, Design.Space.gap)
            }
            .designSheet(title: "How to Film", onClose: onDone)
        case .beforeFirstFilm:
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    if let onCancel {
                        PlainRoundButton(symbol: .close, label: "Not now", action: onCancel)
                            .accessibilityIdentifier("setupGuide.cancel")
                    }
                    Text("How to Film")
                        .font(Design.TextStyle.screenTitle)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    guide
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.top, Design.Space.tight)
                .padding(.bottom, Design.Space.gap)
            }
            .background(Design.Palette.ground.ignoresSafeArea())
            .safeAreaBar(edge: .bottom, spacing: 0) {
                Button(action: onDone) {
                    Text("Open the Camera")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DesignCapsuleButtonStyle())
                .padding(.horizontal, Design.Space.margin)
                .padding(.vertical, Design.Space.tight)
                .accessibilityIdentifier("setupGuide.done")
            }
            .environment(\.colorScheme, .dark)
        }
    }

    /// The guide itself: the two views, where the phone goes, and before the first film what
    /// iPhone is about to ask
    private var guide: some View {
        VStack(alignment: .leading, spacing: Design.Space.gap) {
            // One picture of where the phone goes for each view (the owner's, 20 Nov 2026), in
            // place of a drawn diagram on each card and three photographs of the swing in frame
            Image("setup-diagram")
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous))
                .accessibilityLabel("A golfer at address with two places for the phone, each about 3 metres away at hip height: behind the hands on the target line, and opposite the chest")
                .accessibilityIdentifier("setupGuide.picture")

            Text("Pick a view. Both work; film the same one each time to compare swings.")
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)

            // Side by side; one above the other at the largest text sizes
            if textSize.isAccessibilitySize {
                VStack(spacing: 10) { viewCards }
            } else {
                HStack(alignment: .top, spacing: 10) { viewCards }
            }

            Tip(
                symbol: .framing,
                text: "About 3 metres away, at hip height, with your whole swing in the frame. The camera checks this before you start."
            )
            Tip(symbol: .level, text: "Keep the phone level and still: a tripod, your bag or a ball box all work.")
            Tip(
                symbol: .slowMotion,
                text: "The app films in slow motion itself. For a video you already have, use Slo-mo in the Camera app."
            )

            if mode == .beforeFirstFilm {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Next, iPhone Asks for Two Things")
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                    Text("**Camera** to film your swing. **Microphone** to hear the strike, which times impact exactly. Video and sound stay on this iPhone.")
                        .font(Design.TextStyle.detail)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .designCard(raised: false)
            }
        }
    }

    @ViewBuilder
    private var viewCards: some View {
        ViewCard(
            title: "From Behind",
            detail: "Behind your hands, looking down the target line. Shows the swing plane.",
            isFromBehind: true,
            raised: mode == .help
        )
        ViewCard(
            title: "Face On",
            detail: "Opposite your chest, level with the ball. Shows the strike and weight shift.",
            isFromBehind: false,
            raised: mode == .help
        )
    }
}

// MARK: - ViewCard

/// One way to film, with the view from above: the target line running left to right, the ball on
/// it, the golfer standing below it, and where the phone goes
private struct ViewCard: View {
    let title: String
    let detail: String
    /// From behind: the phone on the target line behind the golfer. Face on: across the ball from
    /// the golfer's chest.
    let isFromBehind: Bool
    /// On a sheet the card is the raised surface
    let raised: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.tight) {
            Text(title)
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.text)
            Text(detail)
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .designCard(raised: raised, padding: Design.Space.gap)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tip

private struct Tip: View {
    let symbol: Design.Symbol
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.gap) {
            Image(symbol: symbol)
                .font(.title3)
                .foregroundStyle(Design.Palette.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(text)
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
