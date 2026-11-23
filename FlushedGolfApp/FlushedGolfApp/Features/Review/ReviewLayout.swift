// MARK: - ReviewLayout.swift

// FlushedGolf - Where things sit on the review screen: the arithmetic, kept apart from the views
//
// R2 of Docs/REDESIGN_PLAN_2026-11-19.md. The video is whole and as large as fits above the
// findings sheet: full width at rest (the plan's target is at least 75% of the screen), shrinking
// as the sheet is pulled up so the swing can be watched while the findings are read.

import CoreGraphics
import Foundation

enum ReviewLayout {
    /// The resting sheet's height at the default text size, above the bottom safe area: the
    /// timeline and one line of findings
    nonisolated static let restSheetHeight: CGFloat = 150
    /// The sheet's height while drawing: the tools, the colours and the two switches
    nonisolated static let drawSheetHeight: CGFloat = 178
    /// What a note adds to the resting sheet at the default text size
    nonisolated static let noteHeight: CGFloat = 78
    /// How far the resting sheet may sit over the bottom of the video, so a portrait clip fills
    /// the screen's width
    nonisolated static let restOverlap: CGFloat = 34
    /// Kept between the video and the sheet once it is pulled up
    nonisolated static let gap: CGFloat = 8
    /// The video never gets shorter than this, however high the sheet goes
    nonisolated static let minimumVideoHeight: CGFloat = 120

    /// The video's frame on a screen of `container`, with the sheet's top edge at `sheetTop`.
    ///
    /// - Parameters:
    ///   - restTop: Where the sheet's top edge is at rest
    ///   - aspect: The video's width over its height, as displayed
    /// - Returns: The whole video, centred across; a portrait video hangs from the top, a
    ///   landscape one sits in the middle of the space above the sheet
    /// The sheet's top edge as it reports it, if that can be a sheet on the screen. A sheet whose
    /// presentation was refused reports the top of the screen, and the video must not shrink to
    /// fit above a sheet that isn't there (found 19 Nov 2026).
    nonisolated static func sheetTop(reported: CGFloat?) -> CGFloat? {
        guard let reported, reported > 20 else { return nil }
        return reported
    }

    nonisolated static func videoFrame(container: CGSize, sheetTop: CGFloat, restTop: CGFloat, aspect: CGFloat) -> CGRect {
        guard container.width > 0, container.height > 0, aspect > 0, aspect.isFinite else { return .zero }
        let top = min(sheetTop, restTop)
        // 1 at rest, 0 once the sheet has risen four overlaps: the overlap eases away as it goes
        let atRest = max(0, 1 - (restTop - top) / (restOverlap * 4))
        let available = max(minimumVideoHeight, top + restOverlap * atRest - gap * (1 - atRest))

        var width = container.width
        var height = width / aspect
        if height > available {
            height = available
            width = height * aspect
        }
        let x = (container.width - width) / 2
        let y = aspect < 1 ? 0 : max(0, (available - height) / 2)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// The widths of the backswing and downswing bars, as shares of the longer of the two
    nonisolated static func tempoBars(back: TimeInterval, down: TimeInterval) -> (back: CGFloat, down: CGFloat) {
        let longest = max(back, down)
        guard longest > 0, back >= 0, down >= 0 else { return (0, 0) }
        return (CGFloat(back / longest), CGFloat(down / longest))
    }

    /// Which part of the swing a moment belongs to, for the path's colour
    enum PathPart: Equatable { case back, down, after }

    nonisolated static func pathPart(time: TimeInterval, top: TimeInterval, impact: TimeInterval) -> PathPart {
        if time <= top + 0.0005 { return .back }
        return time <= impact + 0.0005 ? .down : .after
    }
}
