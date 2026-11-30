// MARK: - DesignSurfaces.swift

// FlushedGolf - The redesign's surfaces: cards, grouped rows, notes, tags, empty states, numbers
//
// R4 of Docs/REDESIGN_PLAN_2026-11-19.md.

import SwiftUI

extension View {
    /// A card: `raised` on a sheet, plain surface on the screen
    func designCard(raised: Bool = true, padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                raised ? Design.Palette.raised : Design.Palette.surface,
                in: RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous)
            )
    }
}

/// A hairline between rows
struct DesignHairline: View {
    var body: some View {
        Rectangle()
            .fill(Design.Palette.hairline)
            .frame(height: 0.5)
    }
}

/// Rows in one card, with a hairline between each
struct DesignGroup<Content: View>: View {
    var raised = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { DesignHairline() }
                    row
                }
            }
        }
        .padding(.horizontal, Design.Space.margin)
        .padding(.vertical, 2)
        .background(
            raised ? Design.Palette.raised : Design.Palette.surface,
            in: RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous)
        )
    }
}

/// One row: a symbol, a title with a line under it, and something at the trailing side
struct DesignRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    var symbol: Design.Symbol?
    var tint: Color = Design.Palette.text
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Design.Space.gap) {
            if let symbol {
                Image(symbol: symbol)
                    .font(.title3)
                    .foregroundStyle(Design.Palette.accent)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Design.TextStyle.body)
                    .foregroundStyle(tint)
                if let subtitle {
                    Text(subtitle)
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, Design.Space.tight)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

extension DesignRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: Design.Symbol? = nil, tint: Color = Design.Palette.text) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, tint: tint) { EmptyView() }
    }
}

/// A value at a row's trailing side, with the arrow that says it opens something
struct DesignRowValue: View {
    var text: String?
    var opens = true

    var body: some View {
        HStack(spacing: 6) {
            if let text {
                Text(text)
                    .font(Design.TextStyle.body)
                    .foregroundStyle(Design.Palette.secondText)
            }
            if opens {
                Image(symbol: .forward)
                    .font(Design.TextStyle.note.weight(.semibold))
                    .foregroundStyle(Design.Palette.secondText)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A small label on a picture: "Top", "Coming down"
struct DesignTag: View {
    let text: String
    var tint: Color = Design.Palette.text

    var body: some View {
        Text(text)
            .font(Design.TextStyle.label.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, Design.Space.tight)
            .padding(.vertical, 2)
            .background(Design.Palette.tagGround, in: Capsule())
    }
}

/// Something the golfer should know, with a way to put it away
struct DesignNote: View {
    let text: String
    var symbol: Design.Symbol = .warning
    var tint: Color = Design.Palette.top
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(symbol: symbol)
                .foregroundStyle(tint)
            Text(text)
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(symbol: .close)
                        .font(Design.TextStyle.note.weight(.semibold))
                        .foregroundStyle(Design.Palette.secondText)
                        .frame(minWidth: Design.Space.target, minHeight: 28, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
        }
        .padding(.horizontal, Design.Space.gap)
        .padding(.vertical, 10)
        .background(Design.Palette.raised, in: RoundedRectangle(cornerRadius: Design.Radius.note, style: .continuous))
    }
}

/// A screen with nothing on it yet: what it is for, and what to do
struct DesignEmptyState<Actions: View>: View {
    let symbol: Design.Symbol
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: Design.Space.tight) {
            Image(symbol: symbol)
                .font(.largeTitle)
                .foregroundStyle(Design.Palette.secondText)
                .accessibilityHidden(true)
            Text(title)
                .font(Design.TextStyle.sectionTitle)
                .foregroundStyle(Design.Palette.text)
            Text(message)
                .font(Design.TextStyle.detail)
                .foregroundStyle(Design.Palette.secondText)
                .multilineTextAlignment(.center)
            actions
                .padding(.top, Design.Space.tight)
        }
        .frame(maxWidth: 300)
    }
}

extension DesignEmptyState where Actions == EmptyView {
    init(symbol: Design.Symbol, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

/// A number read from the mat, with what it counts under it
struct DesignBigNumber: View {
    let value: String
    let label: String
    /// `Design.TextStyle.giant`, or `large` in the slim bar while filming
    var font: Font = Design.TextStyle.giant

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value)
                .font(font)
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(Design.Palette.text)
            Text(label)
                .font(Design.TextStyle.headline)
                .foregroundStyle(Design.Palette.secondText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) \(label)")
    }
}

/// How far a known amount of work has got
struct DesignProgressBar: View {
    /// 0 to 1
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Design.Palette.raised)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Design.Palette.accent)
                        .frame(width: geo.size.width * min(1, max(0, fraction)))
                }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((min(1, max(0, fraction)) * 100).rounded())) percent")
    }
}

// MARK: - Panels

/// A panel at the foot of a full-screen picture, shaped like the review screen's sheet: what is
/// happening, and the one thing to do. It runs on under the home indicator.
struct DesignPanel<Content: View>: View {
    var spacing: CGFloat = Design.Space.gap
    /// Over the camera's picture: the picture shows through, darkened enough for the words
    /// (the owner, 25 Nov 2026: the filming controls hid the framing)
    var seeThrough = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(.horizontal, Design.Space.margin)
        .padding(.top, 18)
        .padding(.bottom, Design.Space.tight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = UnevenRoundedRectangle(
                topLeadingRadius: Design.Radius.sheet, topTrailingRadius: Design.Radius.sheet, style: .continuous
            )
            Group {
                if seeThrough {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(Design.Palette.ground.opacity(0.45)))
                } else {
                    shape.fill(Design.Palette.surface)
                }
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }
}

// MARK: - Sheets

extension View {
    /// A sheet's frame: its title, a close at the leading side, the sheet's surface behind it.
    /// A button at the trailing side belongs only where there is something to confirm.
    func designSheet(title: String, onClose: @escaping () -> Void) -> some View {
        NavigationStack {
            self
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: onClose) {
                            Image(symbol: .close)
                        }
                        // Plain: the green is for the sheet's one action, where it has one
                        .tint(Design.Palette.text)
                        .accessibilityLabel("Close")
                        .accessibilityIdentifier("sheet.close")
                    }
                }
        }
        .presentationBackground(Design.Palette.surface)
        .environment(\.colorScheme, .dark)
    }
}
