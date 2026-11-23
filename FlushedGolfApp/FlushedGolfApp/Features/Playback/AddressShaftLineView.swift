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
    /// White and dashed: a reference line, apart from the solid coloured path (whose slow
    /// stretches are blue) and the solid white skeleton
    static let lineColor = Color.white.opacity(0.95)

    /// The far end of a line from `start` through `through`, `reach` times as long as the two are apart
    static func farEnd(from start: CGPoint, through: CGPoint, reach: CGFloat) -> CGPoint {
        CGPoint(x: start.x + (through.x - start.x) * reach, y: start.y + (through.y - start.y) * reach)
    }

    var body: some View {
        if isVisible, let address, let hands {
            Canvas { context, _ in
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
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
