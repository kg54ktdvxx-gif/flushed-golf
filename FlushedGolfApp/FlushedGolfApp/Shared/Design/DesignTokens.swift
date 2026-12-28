// MARK: - DesignTokens.swift

// FlushedGolf - The redesign's shared values: colours, radii, spacing and text styles
//
// R4 of Docs/REDESIGN_PLAN_2026-11-19.md. Every redesigned screen takes its values from here and
// its controls from the other files in Shared/Design; `DesignSystemTests` fails a screen that
// brings its own. The values are the "Design language, first pass" board's on the mock-up canvas.
// The old screens keep `AppColors` until they are rebuilt (R5).

import SwiftUI

enum Design {
    /// The colours as numbers, so their contrast can be tested
    enum Hex {
        static let ground: UInt = 0x0B0D0F
        static let surface: UInt = 0x15181B
        static let raised: UInt = 0x1D2125
        static let onSurface: UInt = 0x262B30
        static let text: UInt = 0xF2F4F5
        static let secondText: UInt = 0xA7AFB6
        static let accent: UInt = 0x5BC48A
        static let top: UInt = 0xD4B26A
        static let impact: UInt = 0xFF8A3D
        static let danger: UInt = 0xFF7A6E
        static let pathBack: UInt = 0x8FD3FF
    }

    enum Palette {
        /// The screen
        static let ground = Color(hex: Hex.ground)
        /// Sheets, and cards on the screen
        static let surface = Color(hex: Hex.surface)
        /// Cards on a sheet
        static let raised = Color(hex: Hex.raised)
        /// A plain button on a card
        static let onSurface = Color(hex: Hex.onSurface)
        static let hairline = Color.white.opacity(0.12)
        static let text = Color(hex: Hex.text)
        static let secondText = Color(hex: Hex.secondText)
        /// The one main action on a screen, and what to work on
        static let accent = Color(hex: Hex.accent)
        /// Text and symbols on the accent, and on the white Play button
        static let onAccent = Color(hex: Hex.ground)
        /// A chart's band for what is typical, and the line through its middle
        static let band = Color(hex: Hex.accent, alpha: 0.16)
        static let bandLine = Color(hex: Hex.accent, alpha: 0.5)
        /// The top of the backswing; also a caution
        static let top = Color(hex: Hex.top)
        static let impact = Color(hex: Hex.impact)
        /// Deleting
        static let danger = Color(hex: Hex.danger)
        /// The club path going back
        static let pathBack = Color(hex: Hex.pathBack)
        /// The club path coming down, to impact
        static let pathDown = Color(hex: Hex.impact)
        /// The club path after impact
        static let pathAfter = Color(hex: Hex.text)
        /// The timeline's playhead and the ring round the impact dot
        static let playhead = Color.white
        /// A thin dark edge that keeps a white mark visible on a bright frame
        static let markEdge = Color.black.opacity(0.45)
        /// The dark layer under clear glass on bright video (Apple: 35%)
        static let glassDim = Color.black.opacity(0.35)
        /// The darker layer under words on glass: `text` keeps 4.5:1 on it even over a white sky,
        /// where 35% left the filming checks at about 2.4:1 (25 Dec 2026)
        static let wordsDim = Color.black.opacity(wordsDimAlpha)
        static let wordsDimAlpha = 0.6
        /// Behind a small label on a picture
        static let tagGround = Color(hex: Hex.ground, alpha: 0.78)
        /// Behind the chosen tab in the bottom row
        static let chosen = Color.white.opacity(0.12)
        /// The shade at the foot of a swing tile, under its line of text
        static let tileShade = Color.black.opacity(0.6)
        /// An empty selection ring on a swing tile
        static let pickGround = Color(hex: Hex.ground, alpha: 0.55)
    }

    enum Radius {
        /// A mark on the timeline
        static let mark: CGFloat = 2
        static let strip: CGFloat = 10
        /// A word chip on the video, which stays a capsule's shape when its line wraps
        static let chip: CGFloat = 18
        static let tile: CGFloat = 12
        static let note: CGFloat = 14
        static let card: CGFloat = 20
        static let sheet: CGFloat = 28
        /// The tool column: half its width
        static let column: CGFloat = 31
    }

    enum Space {
        /// From the screen's edges
        static let margin: CGFloat = 16
        /// From the edges of a page of words with no cards: first open
        static let page: CGFloat = 24
        static let gap: CGFloat = 12
        static let tight: CGFloat = 8
        /// The smallest side of anything tapped
        static let target: CGFloat = 44
        /// A control in the bar that stands in for the tab bar while selecting
        static let barControl: CGFloat = 54
    }

    /// The text styles. All but `giant` and `figure` follow the reader's text size.
    enum TextStyle {
        static let screenTitle: Font = .largeTitle.bold()
        static let title: Font = .title2.bold()
        static let sectionTitle: Font = .title3.weight(.semibold)
        static let headline: Font = .headline
        static let body: Font = .body
        static let detail: Font = .subheadline
        static let detailStrong: Font = .subheadline.weight(.semibold)
        static let note: Font = .footnote
        static let label: Font = .caption2.weight(.medium)
        /// A measured number: tempo
        static let number: Font = .largeTitle.bold()
        /// Read from the mat, three metres away: the same size at every text setting
        static let giant: Font = .system(size: 96, weight: .bold)
        /// Read from the mat in the slim bar while filming, which leaves the picture free (the
        /// owner, 25 Nov 2026): the same size at every text setting
        static let large: Font = .system(size: 56, weight: .bold)
        /// A symbol standing in for a picture on a first-open page, until the owner's picture
        /// comes (25 Nov 2026). Fixed, like the picture it stands in for.
        static let heroSymbol: Font = .system(size: 110, weight: .light)
        /// A figure on a card: the golfer on first open's two choices. Fixed, like the card.
        static let figure: Font = .system(size: 72)
    }
}
