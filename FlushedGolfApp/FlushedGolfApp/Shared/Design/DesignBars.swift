// MARK: - DesignBars.swift

// FlushedGolf - The bar that stands in for the tab bar while swings are being selected
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md (home). The app's own row of tabs, Import and Film was
// here for a few hours on 19 Nov 2026; the owner rejected it, and the tabs are the system's.

import SwiftUI

// MARK: - The bar while selecting

/// One thing to do with what is selected
struct DesignBarAction: Identifiable {
    let id: String
    let title: String
    let symbol: Design.Symbol
    var tint: Color = Design.Palette.text
    var isEnabled = true
    /// Read by VoiceOver when the action can't be used yet
    var hint: String?
    let action: () -> Void
}

/// What can be done with the selected swings: a symbol with its name under it for each
struct DesignActionBar: View {
    let actions: [DesignBarAction]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(actions) { item in
                Button(action: item.action) {
                    VStack(spacing: 3) {
                        Image(symbol: item.symbol)
                            .font(.title3)
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(Design.TextStyle.label.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(item.tint)
                    .opacity(item.isEnabled ? 1 : 0.5)
                    .frame(maxWidth: .infinity, minHeight: Design.Space.barControl)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.isEnabled)
                .accessibilityHint(item.hint ?? "")
                .accessibilityIdentifier(item.id)
            }
        }
        .padding(.horizontal, Design.Space.tight)
        .padding(.vertical, 4)
        .background(Design.Palette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Design.Palette.hairline, lineWidth: 0.5))
        .padding(.horizontal, Design.Space.margin)
        .padding(.top, Design.Space.tight)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}
