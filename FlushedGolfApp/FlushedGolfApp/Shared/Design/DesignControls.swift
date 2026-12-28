// MARK: - DesignControls.swift

// FlushedGolf - The redesign's buttons and the glass controls that float on video
//
// R4 of Docs/REDESIGN_PLAN_2026-11-19.md. Glass is only for controls over video (Apple's
// guidance, Docs/REDESIGN_BRIEF_2026-11-19.md §3); everything else sits on solid surfaces. One
// green button to a screen; every target at least 44 pt.

import SwiftUI

extension View {
    /// Clear glass for a control over video, with the dark layer Apple asks for on bright footage
    func floatingGlass(in shape: some Shape) -> some View {
        background(Design.Palette.glassDim, in: shape)
            .glassEffect(.clear.interactive(), in: shape)
    }

    /// Glass for words over video. Apple: the regular glass where there is text to read; the clear
    /// one only for symbols over a rich picture.
    func readableGlass(in shape: some Shape) -> some View {
        background(Design.Palette.wordsDim, in: shape)
            .glassEffect(.regular, in: shape)
    }
}

// MARK: - Glass, over video

/// A round glass button on the video: back, share
struct GlassRoundButton: View {
    let symbol: Design.Symbol
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassRoundLabel(symbol: symbol)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The face of a round glass button, for a `Menu` label as well
struct GlassRoundLabel: View {
    let symbol: Design.Symbol

    var body: some View {
        Image(symbol: symbol)
            .font(Design.TextStyle.body.weight(.semibold))
            .foregroundStyle(Design.Palette.text)
            .frame(width: Design.Space.target, height: Design.Space.target)
            .floatingGlass(in: Circle())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// One labelled tool in a glass group
struct GlassTool: Identifiable {
    let id: String
    let title: String
    let symbol: Design.Symbol
    /// What VoiceOver says where the title is a short form: "Strobe" is spoken "Strobe Effect"
    var spokenTitle: String? = nil
    /// A tool that stays on (Strobe Effect) is drawn in the accent colour while it is
    var isOn: Bool? = nil
    let action: () -> Void
}

/// Labelled tools in one glass group down the video's trailing edge
struct GlassToolColumn: View {
    let tools: [GlassTool]

    var body: some View {
        VStack(spacing: 2) {
            ForEach(tools) { tool in
                Button(action: tool.action) {
                    VStack(spacing: 3) {
                        Image(symbol: tool.symbol)
                            .font(.title3)
                        Text(tool.title)
                            .font(Design.TextStyle.label)
                    }
                    .foregroundStyle(tool.isOn == true ? Design.Palette.accent : Design.Palette.text)
                    .frame(minWidth: 62, minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.spokenTitle ?? tool.title)
                .accessibilityValue(tool.isOn.map { $0 ? "On" : "Off" } ?? "")
                .accessibilityIdentifier("review.tool.\(tool.id)")
            }
        }
        .padding(.vertical, Design.Space.tight)
        .floatingGlass(in: RoundedRectangle(cornerRadius: Design.Radius.column, style: .continuous))
        // Over the video: grows a little with the text size, then holds
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// A row of small controls in one glass capsule: frame step and speed
struct GlassControlGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 0) { content }
            .buttonStyle(.plain)
            .font(Design.TextStyle.body.weight(.semibold))
            .foregroundStyle(Design.Palette.text)
            .padding(.horizontal, 6)
            .floatingGlass(in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// A word on glass over the video that is tapped: "Done"
struct GlassTextButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Design.TextStyle.body.weight(.semibold))
                .foregroundStyle(Design.Palette.text)
                .padding(.horizontal, 18)
                .frame(minHeight: Design.Space.target)
                .readableGlass(in: Capsule())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// A dashed diagonal: the plane line tool, which must not look like the solid line tool
struct DashedLineGlyph: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 2, y: size.height - 2))
            path.addLine(to: CGPoint(x: size.width - 2, y: 2))
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: 1.9, lineCap: .round, dash: [3, 2.5]))
        }
        .frame(width: 17, height: 17)
    }
}

/// A word or two on the video: a check passed, a thing to put right. The words are always in the
/// text's own colour, to be read over a bright sky; the colour is the symbol's, or a dot's.
struct GlassChip: View {
    let text: String
    var symbol: Design.Symbol?
    var tint: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(symbol: symbol)
                    .foregroundStyle(tint ?? Design.Palette.text)
            } else if let tint {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
            }
            Text(text)
        }
        .font(Design.TextStyle.detailStrong)
        .foregroundStyle(Design.Palette.text)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 36)
        // A capsule for a word or two; a longer line wraps, and its corners stay as round
        .readableGlass(in: RoundedRectangle(cornerRadius: Design.Radius.chip, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The face of a choice on the video that opens a menu: "From Behind · Irons"
struct GlassMenuLabel: View {
    let title: String
    /// False where it only says what was chosen (while a session runs)
    var opens = true

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(Design.TextStyle.detailStrong)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if opens {
                Image(symbol: .down)
                    .font(Design.TextStyle.label.weight(.bold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Design.Palette.text)
        .padding(.horizontal, 16)
        .frame(minHeight: Design.Space.target)
        .readableGlass(in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: - Buttons on solid surfaces

/// The capsule buttons: one green one to a screen, the rest plain
struct DesignCapsuleButtonStyle: ButtonStyle {
    enum Kind {
        /// The screen's one main action
        case primary
        /// A plain button on the screen or a sheet
        case secondary
        /// A plain button on a card
        case onSurface
        /// Deleting
        case danger
    }

    var kind: Kind = .primary
    /// A small button inside a row ("Open")
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, compact: compact, configuration: configuration)
    }

    /// The button's face. A view of its own so it can read whether the button can be used: one
    /// that can't is plain and faint, whatever its kind (the green Start before the camera is ready).
    private struct Face: View {
        let kind: Kind
        let compact: Bool
        let configuration: Configuration

        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font((compact ? Design.TextStyle.detail : Design.TextStyle.body).weight(.semibold))
                .foregroundStyle(isEnabled ? foreground : Design.Palette.text)
                .padding(.horizontal, compact ? 16 : 22)
                .frame(minHeight: compact ? 34 : 50)
                .background(isEnabled ? background : Design.Palette.raised, in: Capsule())
                .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.45)
                .frame(minHeight: Design.Space.target)
                .contentShape(Rectangle())
        }

        private var foreground: Color {
            switch kind {
            case .primary: Design.Palette.onAccent
            case .secondary, .onSurface: Design.Palette.text
            case .danger: Design.Palette.danger
            }
        }

        private var background: Color {
            switch kind {
            case .primary: Design.Palette.accent
            case .secondary, .danger: Design.Palette.raised
            case .onSurface: Design.Palette.onSurface
            }
        }
    }
}

/// A round button on a solid surface: close, back, settings
struct PlainRoundButton: View {
    let symbol: Design.Symbol
    let label: String
    var tint: Color = Design.Palette.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol: symbol)
                .font(Design.TextStyle.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: Design.Space.target, height: Design.Space.target)
                .background(Design.Palette.raised, in: Circle())
                .overlay(Circle().strokeBorder(Design.Palette.hairline, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Play and pause: the white round button beside a timeline
struct DesignPlayButton: View {
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol: isPlaying ? .pause : .play)
                .font(.title3)
                .foregroundStyle(Design.Palette.onAccent)
                .frame(width: Design.Space.target, height: Design.Space.target)
                .background(Design.Palette.text, in: Circle())
        }
        .buttonStyle(.plain)
        // The button stays its size, so its symbol does too
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

/// The one big control of a screen that plays something: start, and stop
struct DesignBigPlayButton: View {
    let isPlaying: Bool
    let startLabel: String
    let stopLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol: isPlaying ? .pause : .play)
                .font(.title)
                .foregroundStyle(Design.Palette.onAccent)
                .frame(width: 76, height: 76)
                .background(Design.Palette.accent, in: Circle())
        }
        .buttonStyle(.plain)
        // The button stays its size, so its symbol does too
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityLabel(isPlaying ? stopLabel : startLabel)
    }
}

/// A filter chip: All, Driver, Irons
struct DesignChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Design.TextStyle.detailStrong)
                .foregroundStyle(isSelected ? Design.Palette.onAccent : Design.Palette.text)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(isSelected ? Design.Palette.text : Design.Palette.surface, in: Capsule())
                .frame(minHeight: Design.Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A search field on the screen: the magnifier, the words, and a way to clear them
struct DesignSearchField: View {
    @Binding var text: String
    /// What can be searched for: "Club, date or note"
    let prompt: String

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Design.Space.tight) {
            Image(symbol: .search)
                .foregroundStyle(Design.Palette.secondText)
                .accessibilityHidden(true)
            TextField("Search", text: $text, prompt: Text(prompt).foregroundStyle(Design.Palette.secondText))
                .font(Design.TextStyle.body)
                .foregroundStyle(Design.Palette.text)
                .tint(Design.Palette.accent)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(symbol: .clear)
                        .foregroundStyle(Design.Palette.secondText)
                        .frame(minWidth: 28, minHeight: Design.Space.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Design.Space.target)
        .background(Design.Palette.surface, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { isFocused = true }
    }
}

/// A choice of two or three ways to show the same thing: Side by Side, Overlaid
struct DesignSegments<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isChosen = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(Design.TextStyle.detailStrong)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(isChosen ? Design.Palette.text : Design.Palette.secondText)
                        .padding(.horizontal, Design.Space.gap)
                        .frame(minHeight: 36)
                        .background(isChosen ? Design.Palette.onSurface : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Design.Palette.surface, in: Capsule())
        .frame(minHeight: Design.Space.target)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

