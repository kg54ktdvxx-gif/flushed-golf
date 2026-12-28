// MARK: - SwingTiles.swift

// FlushedGolf - What the library is made of: a card for each practice session, with three swing
// tiles across and the club path drawn on each
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md (home), as drawn in R3 ("Home and import"). The tile and
// the path are the design system's (Shared/Design/DesignTiles.swift); this file gives them a swing.

import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - SessionCard

/// One practice session: the day, the time, a line about it, and its swings
struct SessionCard<TileView: View>: View {
    let session: SwingSession
    /// The Starred chip is on: the line says how many of the session's swings are starred
    let starredOnly: Bool
    /// One swing to a row, with what it showed beside it; or three tiles across
    var asRows = false
    /// While selecting: whether every swing shown here is picked, and what picks or unpicks
    /// them all (users' request, 5 Dec 2026: deleting a group of swings should be easier)
    var selectAll: (allPicked: Bool, toggle: () -> Void)?
    /// Opens the session's readout; nil where it has none to open (a filter hides some of its
    /// swings, or swings are being selected)
    var onReadout: (() -> Void)?
    @ViewBuilder let tile: (SwingSession.Tile) -> TileView
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Side by side while they fit; one above the other at the largest text sizes
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    day
                    Spacer(minLength: Design.Space.gap)
                    time
                }
                VStack(alignment: .leading, spacing: 2) {
                    day
                    time
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            if let selectAll {
                // On the summary's line, so the tiles don't move when Select begins; under it
                // only at the largest text sizes
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        summary
                        Spacer(minLength: Design.Space.gap)
                        selectAllButton(selectAll)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        summary
                        selectAllButton(selectAll)
                    }
                }
            } else if let onReadout, CoachPreview.offersCoachScreens {
                Button(action: onReadout) {
                    // Under the summary at the accessibility sizes: beside it, the summary broke into syllables
                    let line = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Design.Space.tight))
                    line {
                        summary
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // The summary's own size: it is on its line
                        HStack(spacing: 4) {
                            Text("Readout")
                            Image(symbol: .forward).accessibilityHidden(true)
                        }
                        .font(Design.TextStyle.detailStrong)
                        .foregroundStyle(Design.Palette.accent)
                        .fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("What this session showed")
                .accessibilityIdentifier("session.readout")
            } else {
                summary
            }

            if asRows {
                LazyVStack(alignment: .leading, spacing: Design.Space.gap) {
                    ForEach(session.tiles) { item in
                        tile(item)
                    }
                }
                .padding(.top, 4)
            } else {
                LazyVGrid(columns: SwingTile.gridColumns, spacing: SwingTile.gridSpacing) {
                    ForEach(session.tiles) { item in
                        tile(item)
                    }
                }
                .padding(.top, 4)
            }
        }
        .designCard(raised: false, padding: Design.Space.gap)
    }

    private var summary: some View {
        // "Average tempo 4:1" moves to the next line whole, except at the accessibility sizes, where
        // it is wider than the card
        let text = session.summary(starredOnly: starredOnly)
        return Text(typeSize.isAccessibilitySize ? text : text.replacingOccurrences(of: "Average tempo ", with: "Average\u{a0}tempo\u{a0}"))
            .font(Design.TextStyle.detail)
            .foregroundStyle(Design.Palette.secondText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func selectAllButton(_ selectAll: (allPicked: Bool, toggle: () -> Void)) -> some View {
        Button(selectAll.allPicked ? "Deselect All" : "Select All", action: selectAll.toggle)
            .font(Design.TextStyle.detailStrong)
            .foregroundStyle(Design.Palette.accent)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityHint(selectAll.allPicked ? "Unpicks this session's swings" : "Picks every swing in this session")
            .accessibilityIdentifier("session.selectAll")
    }

    private var day: some View {
        Text(session.dayTitle)
            .font(Design.TextStyle.sectionTitle)
            .foregroundStyle(Design.Palette.text)
    }

    private var time: some View {
        Text(session.timeRange)
            .font(Design.TextStyle.note)
            .foregroundStyle(Design.Palette.secondText)
    }
}

// MARK: - SwingTile

/// A swing as a tile: its frame, its club path coloured by speed, its number and its tempo
struct SwingTile: View {
    let swing: RecordedSwing
    /// Its number in its day
    let number: Int
    let previews: SwingPreviewStore
    /// While selecting: whether this swing is picked
    var isPicked: Bool?
    /// What a tap does, for VoiceOver
    var hint = "Opens the swing. Touch and hold to star or delete."
    /// As a row: the tile at the leading side, and beside it what the swing showed and what to
    /// work on, the two lines its own screen rests on (the owner, 20 Nov 2026)
    var asRow = false
    /// As a row: the tempos of the library, to set this swing's against the golfer's own
    var ownTempos = OwnTempos()

    /// Three tiles across, wherever swings are shown as a grid
    static var gridColumns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: gridSpacing), count: 3) }
    static var gridSpacing: CGFloat { 11 }

    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let image = SwingThumbnail.image(for: swing)
        let aspect = image.map { $0.size.height > 0 ? $0.size.width / $0.size.height : 1 } ?? Self.fallbackAspect(swing)
        let preview = previews.preview(for: swing)
        let ownCue = asRow && preview?.nothingStandsOut == true ? ownTempos.cue(for: swing) : nil

        HStack(alignment: .top, spacing: Design.Space.gap) {
        DesignSwingTile(
            number: number,
            // In a row the words beside the tile say it
            footer: asRow ? nil : Self.footer(for: swing, preview: preview),
            isStarred: swing.isFavorite,
            isPicked: isPicked,
            progress: swing.isProcessing ? swing.processingProgress : nil
        ) {
            SwingThumbnail(swing: swing, cornerRadius: .zero)
                .overlay {
                    // No path while the swing is analysed again, or when no swing was found: a
                    // clip's every club position is not a swing's path
                    if !swing.isProcessing, let preview, preview.foundSwing, preview.path.count > 1 {
                        GeometryReader { geo in
                            let frame = Self.filledRect(imageAspect: aspect, in: geo.size)
                            DesignClubPath(
                                points: preview.path.map { $0.denormalized(in: frame) }, speeds: preview.speeds, gaps: Set(preview.gaps ?? []),
                                impactIndex: preview.impactIndex, pictureWidth: frame.width
                            )
                        }
                    }
                }
        }
        .frame(width: asRow ? Self.rowTileWidth : nil)
        if asRow {
            RowWords(lines: Self.rowLines(for: swing, number: number, preview: preview, ownCue: ownCue))
        }
        }
        .contentShape(Rectangle())
        .task(id: swing.isProcessing) {
            previews.prepare(swing, aspect: aspect, modelContext: modelContext)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(preview) + (asRow ? Self.spokenFindings(for: swing, preview: preview, ownCue: ownCue) : ""))
        .accessibilityHint(isPicked == nil ? hint : "")
    }

    static var rowTileWidth: CGFloat { 84 }

    /// A row's words: which swing, what it showed, and what to work on
    struct RowLines: Equatable {
        /// "Swing 2 · 13:58 · Irons"
        var title: String
        /// What the swing showed, or what is happening to it
        var finding: String
        /// What to work on; nil where there is nothing to say
        var action: String?
    }

    static func rowLines(for swing: RecordedSwing, number: Int, preview: SwingPreview?, ownCue: String? = nil) -> RowLines {
        var title = ["Swing \(number)", swing.recordedAt.formatted(date: .omitted, time: .shortened)]
        if let club = swing.club { title.append(SwingText.shortClubName(club)) }
        // What the golfer said of it before seeing it, in a practice session ("call it first")
        switch swing.feelCall {
        case "good": title.append("Called good")
        case "not": title.append("Called not good")
        default: break
        }
        let name = title.joined(separator: " · ")
        if swing.isProcessing {
            // Held for a pause or the session's end (28 Nov 2026), or being analysed
            return RowLines(title: name, finding: Self.isWaiting(swing) ? "Waiting to be analysed…" : "Analysing…")
        }
        guard let preview else { return RowLines(title: name, finding: "") }
        guard preview.foundSwing else {
            return RowLines(title: name, finding: "No swing was found in this video.", action: "Open it to see why.")
        }
        let words = Self.words(for: swing, preview: preview, ownCue: ownCue)
        return RowLines(title: name, finding: words.finding ?? "", action: words.action)
    }

    /// The preview's two lines, or the tip against the golfer's own usual tempo in their place, as the
    /// swing's review says them
    private static func words(for swing: RecordedSwing, preview: SwingPreview, ownCue: String?) -> (finding: String?, action: String?) {
        guard let ownCue, let ratio = swing.decodedMetrics?.tempoRatio else { return (preview.finding, preview.action) }
        return (ReviewSummary.offOwnFinding(Double(ratio)), ownCue)
    }

    private static func spokenFindings(for swing: RecordedSwing, preview: SwingPreview?, ownCue: String?) -> String {
        guard !swing.isProcessing, let preview, preview.foundSwing else { return "" }
        // A finding that already ends a sentence ("…the usual range.") takes a space, not a second full stop
        let words = words(for: swing, preview: preview, ownCue: ownCue)
        return [words.finding, words.action].compactMap { $0 }.filter { !$0.isEmpty }.reduce("") { text, part in
            text + (text.last.map { ".!?".contains($0) } == true ? " " : ". ") + part
        }
    }

    /// Held back from analysis for now (a pause between swings, or the session's end)
    static func isWaiting(_ swing: RecordedSwing) -> Bool {
        swing.isProcessing && swing.processingStage == AnalysisPacing.waitingStage
    }

    /// The line at the tile's foot: what is happening to the swing, or its tempo, or its club
    static func footer(for swing: RecordedSwing, preview: SwingPreview?) -> String? {
        if swing.isProcessing { return isWaiting(swing) ? "Waiting" : "Analysing" }
        if let preview, !preview.foundSwing { return "No swing found" }
        if let ratio = swing.decodedMetrics?.tempoRatio, ratio > 0, ratio.isFinite {
            return SwingText.tempo(Double(ratio))
        }
        return swing.club.map(SwingText.shortClubName)
    }

    private func accessibilityText(_ preview: SwingPreview?) -> String {
        var parts = ["Swing \(number)"]
        if let club = swing.club { parts.append(SwingText.shortClubName(club)) }
        parts.append(swing.recordedAt.formatted(date: .omitted, time: .shortened))
        // What the row's title shows is said too
        switch swing.feelCall {
        case "good": parts.append("called good")
        case "not": parts.append("called not good")
        default: break
        }
        if let ratio = swing.decodedMetrics?.tempoRatio, ratio > 0 {
            parts.append(SwingText.tempoSpoken(Double(ratio)))
        }
        if let preview, !preview.foundSwing, !swing.isProcessing { parts.append("no swing found") }
        if swing.isFavorite { parts.append("starred") }
        if swing.isProcessing { parts.append(Self.isWaiting(swing) ? "waiting to be analysed" : "analysing") }
        if let isPicked { parts.append(isPicked ? "selected" : "not selected") }
        return parts.joined(separator: ", ")
    }

    /// Recorded resolution when there is no thumbnail yet; portrait unless clearly landscape
    static func fallbackAspect(_ swing: RecordedSwing) -> CGFloat {
        let size = swing.resolution
        guard size.width > 0, size.height > 0 else { return 9.0 / 16.0 }
        return min(size.width, size.height) / max(size.width, size.height)
    }

    /// Where an image of `imageAspect` (width / height) lands when it fills `size` (scaledToFill).
    /// The thumbnail fills the tile, so the path is mapped through the same fill.
    static func filledRect(imageAspect: CGFloat, in size: CGSize) -> CGRect {
        guard imageAspect > 0, size.width > 0, size.height > 0 else { return CGRect(origin: .zero, size: size) }
        let width = max(size.width, size.height * imageAspect)
        let height = width / imageAspect
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}

// MARK: - RowWords

/// Beside a swing's tile in a row: its name, what it showed, what to work on
private struct RowWords: View {
    let lines: SwingTile.RowLines

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(lines.title)
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
            if !lines.finding.isEmpty {
                Text(lines.finding)
                    .font(Design.TextStyle.detailStrong)
                    .foregroundStyle(Design.Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let action = lines.action {
                Text(action)
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }
}

// MARK: - SwingThumbnail

/// A swing's first frame, filling whatever space it is given
struct SwingThumbnail: View {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100
        // Address pictures are up to 400 points on their long side (29 Nov 2026): about 360 KB
        // each decoded, so the cache is held to about 24 MB, a few screens of tiles
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    let swing: RecordedSwing
    var cornerRadius: CGFloat = Design.Radius.strip

    var body: some View {
        ZStack {
            if let image = Self.image(for: swing) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .accessibilityHidden(true)
            } else {
                Design.Palette.raised
                Image(symbol: .golfer)
                    .font(.title3)
                    .foregroundStyle(Design.Palette.secondText)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityHidden(true)
    }

    static func image(for swing: RecordedSwing) -> UIImage? {
        let key = swing.id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = swing.thumbnail, let image = UIImage(data: data) else { return nil }
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale * 4)
        cache.setObject(image, forKey: key, cost: cost)
        return image
    }

    /// A swing's picture changed (`SwingPreviewStore.addressPicture`)
    static func forget(_ id: UUID) {
        cache.removeObject(forKey: id.uuidString as NSString)
    }
}
