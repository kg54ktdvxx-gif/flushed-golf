import FlushedGolfCore
import SwiftUI

// The measured plane line from behind. The preset "corridor" that shared this file (two magenta
// lines per club type, after Golf Fix) was removed on 18 Nov 2026 (owner's decision, stage 4): it
// was drawn only when a swing had no measured line, labelled with a club, even over face-on clips
// whose view wasn't known, so it showed a guess as if it were measured.

// MARK: - AddressShaftLineView

/// The swing plane from behind, measured from this swing at address, as two lines from the ball:
/// - the **shaft line**, through the hands and on up past the golfer (`SwingFinder.Swing.address`
///   and `addressHands`);
/// - the **shoulder line**, through the trail shoulder: the upper edge of the space the club
///   works in (Hogan's "pane of glass" rests on the shoulders).
///
/// Neither needs to be told the club. A driver's shaft sits flatter at address and a wedge's
/// steeper (lie angles run from the high 50s of degrees for a driver to about 64 for a wedge, and
/// the golfer stands nearer with a shorter club), so the lines measured from the picture are
/// flatter or steeper with it. A preset angle for each club, which the corridor below uses, can
/// only be an average golfer's; no published per-club plane angles were found to check its
/// numbers against (17 Nov 2026).
struct AddressShaftLineView: View {
    /// Where the head sat at address, display space [0,1]
    let address: CGPoint?
    /// The middle of the hands at address, display space [0,1]
    let hands: CGPoint?
    /// The trail shoulder at address, display space [0,1]. Nil: no shoulder line.
    var shoulder: CGPoint?
    let videoSize: CGSize
    let videoRect: CGRect
    let isVisible: Bool
    /// How far the line runs, in lengths of the club at address
    var reach: CGFloat = 2.6
    /// Each line's name at its far end ("Shaft at address", "Shoulders"), so the dashed and the
    /// dotted line can be told apart without the Layers sheet (users' feedback, 28 Nov 2026)
    var labelOpacity: Double = 0
    /// The names' size: 1 on the phone; larger on a TV read from across the room
    var labelScale: CGFloat = 1
    /// Where the names may go, in the view's space (the review keeps them below its top buttons)
    var labelArea: CGRect = .infinite

    static let shaftName = "Shaft at address"
    static let shoulderName = "Shoulders"
    /// White and dashed: a reference line, apart from the solid coloured path (whose slow
    /// stretches are blue) and the solid white skeleton
    static let lineColor = Color.white.opacity(0.95)

    /// The far end of a line from `start` through `through`, `reach` times as long as the two are apart
    static func farEnd(from start: CGPoint, through: CGPoint, reach: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (through.x - start.x) * reach, y: start.y + (through.y - start.y) * reach)
    }

    var body: some View {
        if isVisible, let address, let hands {
            Canvas { context, canvasSize in
                let transformer = CoordinateTransformer(videoSize: videoSize, viewRect: videoRect, orientation: .portrait)
                func onScreen(_ point: CGPoint) -> CGPoint {
                    transformer.transform(Point<NormalizedSpace>(x: point.x, y: point.y), to: ViewSpace.self).cgPoint
                }
                let start = onScreen(address)
                let grip = onScreen(hands)
                // Too short to have a direction: the hands were found on top of the head
                guard hypot(grip.x - start.x, grip.y - start.y) > 8 else { return }
                var line = Path()
                line.move(to: start)
                line.addLine(to: Self.farEnd(from: start, through: grip, reach: reach))
                context.clip(to: Path(videoRect))
                context.stroke(line, with: .color(.black.opacity(0.3)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [7, 6]))
                context.stroke(line, with: .color(Self.lineColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 6]))
                // The shoulder line: fainter, and only as far as a little past the shoulder
                if let shoulder {
                    let top = onScreen(shoulder)
                    if hypot(top.x - start.x, top.y - start.y) > 8 {
                        var upper = Path()
                        upper.move(to: start)
                        upper.addLine(to: Self.farEnd(from: start, through: top, reach: 1.25))
                        context.stroke(upper, with: .color(.black.opacity(0.2)), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [3, 6]))
                        context.stroke(upper, with: .color(Self.lineColor.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 6]))
                    }
                }
                let ring = Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8))
                context.stroke(ring, with: .color(Self.lineColor), lineWidth: 1.5)

                guard labelOpacity > 0 else { return }
                let shaftEnd = Self.farEnd(from: start, through: grip, reach: reach)
                let shoulderEnd = shoulder.map { Self.farEnd(from: start, through: onScreen($0), reach: 1.25) }
                // Zoomed, the picture runs past the view: a name goes where the line leaves what is seen
                let seen = videoRect.intersection(CGRect(origin: .zero, size: canvasSize)).intersection(labelArea)
                drawLabels(start: start, shaftEnd: shaftEnd, shoulderEnd: shoulderEnd, within: seen, in: context)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Each line's name, on a dark backing, just past where the line ends (or leaves the picture)
    private func drawLabels(start: CGPoint, shaftEnd: CGPoint, shoulderEnd: CGPoint?, within seen: CGRect, in context: GraphicsContext) {
        func resolved(_ name: String) -> (GraphicsContext.ResolvedText, CGSize) {
            let text = context.resolve(
                Text(name).font(.system(size: 11 * labelScale, weight: .semibold)).foregroundStyle(Color.white)
            )
            let size = text.measure(in: CGSize(width: 400 * labelScale, height: 100 * labelScale))
            return (text, CGSize(width: size.width + 12 * labelScale, height: size.height + 6 * labelScale))
        }
        let shaft = resolved(Self.shaftName)
        let shoulders = resolved(Self.shoulderName)
        let boxes = Self.labelBoxes(
            shaftSize: shaft.1, shoulderSize: shoulders.1, start: start, shaftEnd: shaftEnd, shoulderEnd: shoulderEnd, in: seen
        )
        var label = context
        label.opacity = labelOpacity
        for (box, text) in [(boxes.shaft, shaft.0), (boxes.shoulders, shoulders.0)] {
            guard let box else { continue }
            label.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(.black.opacity(0.6)))
            label.draw(text, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
        }
    }

    // MARK: Where a name goes

    /// The last point of the line from `start` to `end` that is still `inset` inside `rect`, or nil
    /// if no part of it is (Liang–Barsky clipping)
    nonisolated static func visibleEnd(from start: CGPoint, to end: CGPoint, in rect: CGRect, inset: CGFloat) -> CGPoint? {
        let box = rect.insetBy(dx: inset, dy: inset)
        guard box.width > 0, box.height > 0 else { return nil }
        let dx = end.x - start.x, dy = end.y - start.y
        var low: CGFloat = 0, high: CGFloat = 1
        for (p, q) in [(-dx, start.x - box.minX), (dx, box.maxX - start.x), (-dy, start.y - box.minY), (dy, box.maxY - start.y)] {
            if p == 0 {
                if q < 0 { return nil }
            } else {
                let t = q / p
                if p < 0 { low = max(low, t) } else { high = min(high, t) }
            }
        }
        guard low <= high else { return nil }
        return CGPoint(x: start.x + dx * high, y: start.y + dy * high)
    }

    /// Where a name `size` big sits: just past the line's visible far end, in line with it, and
    /// wholly inside `rect`. Nil when the line shows too little of itself to be named.
    nonisolated static func labelBox(size: CGSize, lineFrom start: CGPoint, to end: CGPoint, in rect: CGRect) -> CGRect? {
        guard rect.width >= size.width, rect.height >= size.height,
              let tip = visibleEnd(from: start, to: end, in: rect, inset: 6) else { return nil }
        let length = hypot(tip.x - start.x, tip.y - start.y)
        guard length > 40 else { return nil }
        let along = CGPoint(x: (tip.x - start.x) / length, y: (tip.y - start.y) / length)
        // Just far enough past the tip that the box's edge clears it: where the line, carried on
        // from the box's centre, leaves the box
        let toSide = abs(along.x) > 0.001 ? size.width / 2 / abs(along.x) : .infinity
        let toTopOrBottom = abs(along.y) > 0.001 ? size.height / 2 / abs(along.y) : .infinity
        let clear = min(toSide, toTopOrBottom) + 4
        return placed(CGPoint(x: tip.x + along.x * clear, y: tip.y + along.y * clear), size: size, in: rect)
    }

    /// Both names. If they would overlap, the shoulder line's name moves up clear of the other.
    nonisolated static func labelBoxes(
        shaftSize: CGSize, shoulderSize: CGSize, start: CGPoint, shaftEnd: CGPoint, shoulderEnd: CGPoint?, in rect: CGRect
    ) -> (shaft: CGRect?, shoulders: CGRect?) {
        let shaft = labelBox(size: shaftSize, lineFrom: start, to: shaftEnd, in: rect)
        guard let shoulderEnd, var shoulders = labelBox(size: shoulderSize, lineFrom: start, to: shoulderEnd, in: rect) else {
            return (shaft, nil)
        }
        if let shaft, shaft.intersects(shoulders) {
            // Above the shaft's name if there is room, else below it
            let above = shaft.minY - 4 - shoulders.height / 2
            let below = shaft.maxY + 4 + shoulders.height / 2
            let y = above - shoulders.height / 2 >= rect.minY ? above : below
            shoulders = placed(CGPoint(x: shoulders.midX, y: y), size: shoulderSize, in: rect)
            if shoulders.intersects(shaft) { return (shaft, nil) }
        }
        return (shaft, shoulders)
    }

    /// A box `size` big centred on `centre`, moved wholly inside `rect`
    nonisolated static func placed(_ centre: CGPoint, size: CGSize, in rect: CGRect) -> CGRect {
        let x = min(max(centre.x, rect.minX + size.width / 2), rect.maxX - size.width / 2)
        let y = min(max(centre.y, rect.minY + size.height / 2), rect.maxY - size.height / 2)
        return CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
    }
}
