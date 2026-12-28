// MARK: - WelcomeView.swift

// FlushedGolf - First open: what the app does, and which way the golfer swings
//
// Three screens, then home: Welcome, a tour of what the app does (25 Nov 2026), which way the golfer swings (redesign R5, 19 Nov 2026; Docs/REDESIGN_PLAN_2026-11-19.md, "R5 as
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
    /// The golfer has been through the screens; the caller marks first open done
    let onFinish: () -> Void

    @State private var page = 0
    @AppStorage("user_handedness") private var handednessRaw = "right"
    @AppStorage("isLeftHanded") private var isLeftHanded = false

    var body: some View {
        ZStack {
            Design.Palette.ground.ignoresSafeArea()

            switch page {
            case 0: welcome
            case 1: tour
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
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(picture: "welcome-walk", symbol: nil, height: geo.size.height * Self.heroShare + geo.safeAreaInsets.top)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Flushed Golf")
                            .font(Design.TextStyle.screenTitle)
                            .foregroundStyle(Design.Palette.text)
                            .accessibilityAddTraits(.isHeader)
                        Text("See your club path, tempo and strike from a single slow-motion video. Everything stays on your iPhone.")
                            .font(Design.TextStyle.body)
                            .foregroundStyle(Design.Palette.secondText)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, Design.Space.tight)
                    }
                    .padding(.horizontal, Design.Space.page)
                    .padding(.top, -28)
                    .padding(.bottom, Design.Space.gap)
                }
            }
            .ignoresSafeArea(edges: .top)
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            mainButton("Get Started") { page = 1 }
                .accessibilityIdentifier("welcome.getStarted")
        }
        .transition(.opacity)
    }

    /// The share of the screen's height a first-open picture fills, edge to edge (the owner,
    /// 25 Nov 2026: much bigger, immersive pictures the first time)
    static let heroShare: CGFloat = 0.62

    /// A picture across the top of the screen, under the status bar, fading into the background;
    /// a symbol on the studio surface where there is no picture yet
    private func hero(picture: String?, symbol: Design.Symbol?, height: CGFloat) -> some View {
        ZStack {
            if let picture {
                Color.clear.overlay {
                    Image(picture)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
            } else if let symbol {
                Design.Palette.surface
                Image(symbol: symbol)
                    .font(Design.TextStyle.heroSymbol)
                    .foregroundStyle(Design.Palette.accent)
            }
            // Into the background, so the words below sit on the picture's own dark
            LinearGradient(
                stops: [
                    .init(color: Design.Palette.ground.opacity(0.35), location: 0),
                    .init(color: .clear, location: 0.18),
                    .init(color: .clear, location: 0.6),
                    .init(color: Design.Palette.ground, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityHidden(true)
    }

    // MARK: Screen 2: the tour

    /// What the app does, a page at a time, swiped at the golfer's own pace (the owner, 25 Nov
    /// 2026: first open spoke only of which hand). Only what the app really does is shown.
    struct TourPage: Identifiable, Equatable {
        let id: Int
        /// One of the owner's pictures (their set of 26 Nov 2026), or nil for a symbol
        let picture: String?
        let symbol: Design.Symbol
        let title: String
        let text: String
    }

    /// Before iOS 27 a TV can only copy the phone, so the tour promises no more than that
    nonisolated static func anywhereText(tvHasOwnScreen: Bool) -> String {
        "At the range, the practice ground or a net at home. " + (tvHasOwnScreen
            ? "Connect an Apple TV and the camera and each replay show on the big screen."
            : "Mirror your iPhone to an Apple TV to watch each replay on the big screen.")
    }

    static let tourPages: [TourPage] = [
        TourPage(
            id: 0, picture: "tour-film", symbol: .film,
            title: "Film Hands-Free",
            text: "Stand your phone behind you or face on, start a session and swing. Each swing is caught and saved by itself."
        ),
        TourPage(
            id: 1, picture: "tour-voice", symbol: .sound,
            title: "Hear Each Swing",
            text: "The phone says when it saw a swing, your tempo and one tip, and tells you if it gets too hot to film fast. Volume buttons or AirPods replay or keep the last swing. Choose the voice in Settings."
        ),
        TourPage(
            id: 2, picture: "tour-import", symbol: .importVideo,
            title: "Analyse Your Own Videos",
            text: "Import swings from Photos. Film in portrait at 60 frames a second or more; slow motion at 120 or 240 shows the club best."
        ),
        TourPage(
            id: 3, picture: "strike-closeup", symbol: .golfer,
            title: "See What Happened",
            text: "Your club path drawn on the video, your tempo against your own, the strike frame by frame, and what to work on."
        ),
        TourPage(
            id: 4, picture: "tour-indoor", symbol: .tv,
            title: "Practise Anywhere, Even Indoors",
            text: anywhereText(tvHasOwnScreen: TVSupport.hasOwnScreen)
        ),
        TourPage(
            id: 5, picture: "tour-share", symbol: .share,
            title: "Save, Compare and Share",
            text: "Star your best swings, compare two side by side, follow your week on the Report Card, and share a swing with its path drawn in."
        ),
    ]

    @State private var tourPage = 0

    private var tour: some View {
        GeometryReader { geo in
            TabView(selection: $tourPage) {
                ForEach(Self.tourPages) { item in
                    tourCard(item, heroHeight: geo.size.height * Self.heroShare + geo.safeAreaInsets.top).tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .topTrailing) {
            Button("Skip") { page = 2 }
                .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                .padding(.trailing, Design.Space.page)
                .padding(.top, Design.Space.tight)
                .accessibilityIdentifier("welcome.tourSkip")
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            mainButton(tourPage == Self.tourPages.count - 1 ? "Continue" : "Next") {
                if tourPage < Self.tourPages.count - 1 {
                    withAnimation { tourPage += 1 }
                } else {
                    page = 2
                }
            }
            .accessibilityIdentifier("welcome.tourNext")
        }
        .transition(.opacity)
    }

    private func tourCard(_ item: TourPage, heroHeight: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(picture: item.picture, symbol: item.picture == nil ? item.symbol : nil, height: heroHeight)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.title)
                        .font(Design.TextStyle.screenTitle)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(item.text)
                        .font(Design.TextStyle.body)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Design.Space.tight)
                }
                .padding(.horizontal, Design.Space.page)
                .padding(.top, -28)
                .padding(.bottom, 56)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Screen 3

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
