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
    /// What the How to Film button adds to it, where no swing was found
    nonisolated static let howToFilmHeight: CGFloat = 20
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
    /// fit above a sheet that isn't there (found 19 Nov 2026). Only the very top counts as refused:
    /// pulled fully up on the iPhone Duo's inner screen held sideways, a real sheet's top is 8 points
    /// down, and a 20-point limit took it away and, under load, left the screen with none (9 Dec 2026).
    nonisolated static func sheetTop(reported: CGFloat?) -> CGFloat? {
        guard let reported, reported >= 1 else { return nil }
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

// MARK: - ReviewZoom

/// Pinch to zoom on the review video (users' feedback, 28 Nov 2026): the video and everything
/// drawn over it are drawn into a larger rect, so lines keep their width and stay sharp. All in the
/// video's own view, whose size is the video's frame on the screen.
nonisolated struct ReviewZoom: Equatable {
    /// The clip is 1080 pixels across: at 4× on a Pro Max each pixel covers about 1.6 points, so
    /// more zoom would only enlarge blur
    static let maxScale: CGFloat = 4
    /// Below this the video is taken to be at 1× (a pinch rarely ends exactly there)
    static let fitTolerance: CGFloat = 0.02

    var scale: CGFloat = 1
    /// Where the zoomed rect's top-left corner sits, in the view (zero or negative)
    var offset: CGSize = .zero

    var isZoomed: Bool { scale > 1 + Self.fitTolerance }

    /// The rect the video is drawn into: never smaller than the view, never leaving a gap at an edge
    func rect(in size: CGSize) -> CGRect {
        let zoom = clamped(in: size)
        return CGRect(x: zoom.offset.width, y: zoom.offset.height, width: size.width * zoom.scale, height: size.height * zoom.scale)
    }

    /// The same zoom kept within 1×…4× and with the picture covering the whole view
    func clamped(in size: CGSize) -> ReviewZoom {
        let scale = min(max(scale, 1), Self.maxScale)
        let minX = size.width - size.width * scale, minY = size.height - size.height * scale
        return ReviewZoom(
            scale: scale,
            offset: CGSize(width: min(max(offset.width, minX), 0), height: min(max(offset.height, minY), 0))
        )
    }

    /// A pinch from `start` by `magnification`: the point of the picture under `anchor` (in the
    /// view) stays under it
    static func pinched(from start: ReviewZoom, by magnification: CGFloat, anchor: CGPoint, in size: CGSize) -> ReviewZoom {
        let newScale = min(max(start.scale * magnification, 1), maxScale)
        // The anchor's place in the unzoomed picture
        let x = (anchor.x - start.offset.width) / start.scale
        let y = (anchor.y - start.offset.height) / start.scale
        let zoom = ReviewZoom(scale: newScale, offset: CGSize(width: anchor.x - x * newScale, height: anchor.y - y * newScale))
        return zoom.clamped(in: size)
    }

    /// A one-finger pan from `start` by `translation`
    static func panned(from start: ReviewZoom, by translation: CGSize, in size: CGSize) -> ReviewZoom {
        ReviewZoom(
            scale: start.scale,
            offset: CGSize(width: start.offset.width + translation.width, height: start.offset.height + translation.height)
        ).clamped(in: size)
    }

    /// "2.4×", as the Camera app writes it
    var label: String {
        let rounded = (scale * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded))×" : String(format: "%.1f×", rounded)
    }
}

// MARK: - ReviewSwipe

/// A sideways swipe on the video at 1× moves to the swing beside this one (users' feedback, 28 Nov
/// 2026). Left: the next swing down the Swings list (older); right: the one above it (newer).
nonisolated enum ReviewSwipe: Equatable {
    case next
    case previous

    /// How far a swipe must go, and how much more sideways than up or down
    static let minimumDistance: CGFloat = 60
    static let sidewaysRatio: CGFloat = 1.5
    /// A right swipe that starts this near the screen's left edge is the system's Back, not ours
    static let backEdge: CGFloat = 28

    /// The swipe a drag makes, if any. `startX` is in the screen's coordinates.
    static func of(translation: CGSize, startX: CGFloat) -> ReviewSwipe? {
        let across = translation.width, down = translation.height
        guard abs(across) >= minimumDistance, abs(across) >= abs(down) * sidewaysRatio else { return nil }
        if across > 0 {
            return startX <= backEdge ? nil : .previous
        }
        return .next
    }

    /// The swing a swipe lands on in `order` (the Swings list, top to bottom), or nil at either end
    /// or when `current` is no longer in the list
    func target(from current: UUID, in order: [UUID]) -> UUID? {
        guard let index = order.firstIndex(of: current) else { return nil }
        let wanted = self == .next ? index + 1 : index - 1
        return order.indices.contains(wanted) ? order[wanted] : nil
    }
}
