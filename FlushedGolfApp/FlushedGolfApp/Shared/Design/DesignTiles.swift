// MARK: - DesignTiles.swift

// FlushedGolf - A swing as a tile, and the club path as the app's mark
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md (home). The coloured path is the one thing only this app
// draws (plan §3), so it is drawn one way wherever a swing is shown: coloured by speed, with no
// marks on it (the owner, 20 Nov 2026). Until then a tile was blue going back and orange coming
// down, with a ring at the top and a dot at impact.

import SwiftUI

// MARK: - DesignClubPath

/// A swing's club path, drawn small over its picture, the way the swing's own screen draws it
/// (`ClubPathStyle`, 29 Nov 2026): a curve coloured by speed (blue where the club is slow, orange
/// where it is fast) with a soft edge, and the follow-through after impact drawn faint. Until then
/// a tile drew straight lines with a dark edge and the follow-through at full strength, so it did
/// not look like the swing it opened (the owner, 29 Nov 2026).
struct DesignClubPath: View {
    /// The path's points, already placed in the view's own space
    let points: [CGPoint]
    /// Each point's speed against the swing's fastest stretch, 0 to 1
    let speeds: [Double]
    /// The points the club head went unseen before (`SwingPreview.gaps`): the line stops at the
    /// point before each and starts again at it
    var gaps: Set<Int> = []
    /// The point at impact (`SwingPreview.impactIndex`): the path after it is drawn faint
    var impactIndex: Int?
    /// The width of the picture the path is drawn on, for the line's weight
    var pictureWidth: CGFloat = 402
    /// The thinnest the line may be, so it reads on a small tile
    static let minimumLine: CGFloat = 1.6

    var body: some View {
        Canvas { context, _ in
            guard points.count > 1 else { return }
            let strokes = ClubPathStyle.strokes(
                positions: points,
                colours: points.indices.map { ClubPathStyle.speedStep($0 < speeds.count ? speeds[$0] : 0) },
                faded: points.indices.map { index in impactIndex.map { index > $0 } ?? false },
                afterGap: points.indices.map { gaps.contains($0) }
            )
            let line = ClubPathStyle.lineWidth(pictureWidth: pictureWidth, minimum: Self.minimumLine)
            let glow = ClubPathStyle.glowWidth(pictureWidth: pictureWidth, minimum: Self.minimumLine)
            for stroke in strokes {
                let path = Path(stroke.path)
                let strength = stroke.faded ? ClubPathStyle.fadedOpacity : 1
                let colour = TrailColorScheme.relativeSpeedColor(Double(stroke.colour) / 10)
                context.stroke(path, with: .color(colour.opacity(ClubPathStyle.glowOpacity * strength)), style: StrokeStyle(lineWidth: glow, lineCap: .round, lineJoin: .round))
                context.stroke(path, with: .color(colour.opacity(strength)), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - DesignSwingTile

/// A swing on a grid: its picture with the path drawn, its number, and one line at its foot
struct DesignSwingTile<Picture: View>: View {
    /// The swing's number in its day
    var number: Int?
    /// The tempo, or what is happening to the swing ("Analysing")
    var footer: String?
    var isStarred = false
    /// While selecting: whether this swing is picked. Nil when tiles open their swing.
    var isPicked: Bool?
    /// 0 to 1 while the swing is being analysed
    var progress: Double?
    /// The frame, with the path over it
    @ViewBuilder var picture: Picture

    /// Width over height: a portrait video's own shape, so the path lands where the club was
    static var aspect: CGFloat { 9.0 / 16.0 }

    var body: some View {
        ZStack {
            picture
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)

            // While selecting, the ring takes the foot of the tile and the line steps aside
            if isPicked == nil, footer != nil || progress != nil {
                foot
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }

            if let number {
                Text("\(number)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Design.Palette.text)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 22, minHeight: 22)
                    .background(Design.Palette.tagGround, in: Capsule())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            if isStarred {
                Image(symbol: .star)
                    .font(.footnote)
                    .foregroundStyle(Design.Palette.top)
                    .shadow(color: Design.Palette.markEdge, radius: 2)
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            if let isPicked {
                ring(isPicked)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .aspectRatio(Self.aspect, contentMode: .fit)
        .background(Design.Palette.raised)
        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
        // A fixed-size picture: its labels grow a little with the text size, then hold
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var foot: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let footer {
                Text(footer)
                    .font(Design.TextStyle.note.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Design.Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            if let progress {
                DesignProgressBar(fraction: progress)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Design.Space.tight)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(LinearGradient(colors: [.clear, Design.Palette.tileShade], startPoint: .top, endPoint: .bottom))
    }

    private func ring(_ isPicked: Bool) -> some View {
        ZStack {
            Circle()
                .fill(isPicked ? Design.Palette.accent : Design.Palette.pickGround)
            if isPicked {
                Image(symbol: .check)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Design.Palette.onAccent)
            } else {
                Circle()
                    .strokeBorder(Design.Palette.playhead, lineWidth: 1.5)
            }
        }
        .frame(width: 24, height: 24)
    }
}
