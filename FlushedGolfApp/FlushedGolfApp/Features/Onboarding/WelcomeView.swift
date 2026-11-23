// MARK: - WelcomeView.swift

// FlushedGolf - First open: what the app does, and which way the golfer swings
//
// Two screens, then home (redesign R5, 19 Nov 2026; Docs/REDESIGN_PLAN_2026-11-19.md, "R5 as
// built", first open). Film and Import are in home's bottom row, once. There is no sample swing:
// the app ships no real video (the owner, 19 Nov 2026), so home starts empty and says what to do.
//
// Until then there were three screens (Docs/APP_EXPERIENCE_PLAN_2026-11-17.md §3.1): the third
// asked "How do you want to start?" with the same three choices home then showed again. Before
// that OnboardingViewV4 promised "AI-powered analysis that sees what the eye can't", said nothing
// about filming and asked for analytics consent. Nothing is asked that the app doesn't use: the
// club is asked per session or import, and permissions when the camera first opens (How to Film
// says why first).

import SwiftUI

// MARK: - WelcomeView

struct WelcomeView: View {
    /// The golfer has been through both screens; the caller marks first open done
    let onFinish: () -> Void

    @State private var page = 0
    @AppStorage("user_handedness") private var handednessRaw = "right"
    @AppStorage("isLeftHanded") private var isLeftHanded = false

    var body: some View {
        ZStack {
            Design.Palette.ground.ignoresSafeArea()

            switch page {
            case 0: welcome
            default: hand
            }
        }
        .animation(.easeInOut(duration: 0.25), value: page)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Screen 1

    /// The owner's photograph (their choice on 19 Nov 2026),
    /// the app's name, and one sentence on what it does
    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Design.Palette.surface
                    .aspectRatio(3 / 4, contentMode: .fit)
                    .overlay {
                        Image("welcome-walk")
                            .resizable()
                            .scaledToFill()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Design.Radius.sheet, style: .continuous))
                    .accessibilityHidden(true)

                Text("Flushed Golf")
                    .font(Design.TextStyle.screenTitle)
                    .foregroundStyle(Design.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 28)
                Text("See your club path, tempo and strike from a single slow-motion video. Everything stays on your iPhone.")
                    .font(Design.TextStyle.body)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Design.Space.tight)
            }
            .padding(.horizontal, Design.Space.page)
            .padding(.top, Design.Space.tight)
            .padding(.bottom, Design.Space.gap)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            mainButton("Get Started") { page = 1 }
                .accessibilityIdentifier("welcome.getStarted")
        }
        .transition(.opacity)
    }

    // MARK: Screen 2

    private var hand: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Which Way Do You Swing?")
                    .font(Design.TextStyle.screenTitle)
                    .foregroundStyle(Design.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("So the club path and phases read the right way round.")
                    .font(Design.TextStyle.body)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Design.Space.tight)

                HStack(spacing: Design.Space.gap) {
                    handOption("Right-Handed", value: "right")
                    handOption("Left-Handed", value: "left")
                }
                .padding(.top, 36)

                Text("You can change this in Settings.")
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .padding(.top, 20)
            }
            .padding(.horizontal, Design.Space.page)
            .padding(.top, 72)
            .padding(.bottom, Design.Space.gap)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom, spacing: 0) {
            mainButton("Continue", action: onFinish)
                .accessibilityIdentifier("welcome.continue")
        }
        .transition(.opacity)
    }

    private func handOption(_ title: String, value: String) -> some View {
        let isSelected = (handednessRaw == "left" ? "left" : "right") == value
        let shape = RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous)
        return Button {
            handednessRaw = value
            isLeftHanded = value == "left"
        } label: {
            VStack(spacing: 0) {
                // The owner's pictures (20 Nov 2026): a golfer standing to the ball each way round,
                // seen from behind the hands, as the camera sees a swing filmed from behind
                Image(value == "left" ? "hand-left" : "hand-right")
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: 210)
                    .clipped()
                    .opacity(isSelected ? 1 : 0.6)
                    .accessibilityHidden(true)
                Text(title)
                    .font(Design.TextStyle.headline)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, Design.Space.gap)
                    .padding(.horizontal, Design.Space.tight)
            }
            .foregroundStyle(isSelected ? Design.Palette.text : Design.Palette.secondText)
            .frame(maxWidth: .infinity)
            .background(Design.Palette.surface, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? Design.Palette.accent : Design.Palette.hairline, lineWidth: isSelected ? 2 : 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("welcome.hand.\(value)")
    }

    // MARK: Pieces

    /// The screen's one green button, across the foot
    private func mainButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(DesignCapsuleButtonStyle())
        .padding(.horizontal, Design.Space.page)
        .padding(.vertical, Design.Space.tight)
    }
}
