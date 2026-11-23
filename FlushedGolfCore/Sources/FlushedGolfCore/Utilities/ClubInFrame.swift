import CoreGraphics
import Foundation

// MARK: - ClubInFrame

/// Whether the club head stayed in the picture through a swing, judged from the analysed club
/// path (the head's position in each frame, 0 to 1 across and down the upright picture).
///
/// A club that leaves the picture shows in one of three ways:
///
/// 1. **The path runs along the edge.** When the head goes out slowly the path does not stop: it
///    sits at the picture's edge (`Docs/session_logs/2026-11-17_session_001.md`, "the path runs up
///    the picture's edge when the head leaves the frame"). Measured on 21 Nov 2026 on the 76
///    analysed swings on this Mac (18 range clips of 17 Nov, 51 range swings of 20 Nov, 7
///    two-camera cut-outs of 15 Nov): five paths come within 2% of an edge, for 9 to 161 frames
///    each, and in all five the head is at or past the edge in the video. No other path comes
///    closer than 5.7%. All five left by a side.
/// 2. **The club is cut off.** With the head off the picture the detector still marks a "head":
///    on the shaft, 10 to 17% inside the edge, and as sure of it as of a real one (0.6 to 0.8).
///    The path then looks as if the club stayed in. What gives it away is the box the detector
///    draws round the whole club, which runs to the picture's edge while its head mark does not.
///    Seen on the owner's first session at home (22 Nov 2026): the head off the top of the
///    picture for a third of a second in the backswing, the practice-swing check passed.
/// 3. **The path stops near an edge and starts again.** When the head goes out fast, nothing is
///    found for a while, and the path's last head before the gap (or its first after) is close
///    to the edge and moving to reach it within the gap. The same session, in the follow-through.
///
/// The second and third need more than positions: `judge(_: [Seen])`. `ClubInFrameTests` replays
/// the analysed swings.
public enum ClubInFrame: Sendable, Equatable {
    public enum Side: String, Sendable, CaseIterable {
        case left, right, top, bottom

        /// Where that is, in the words the app says and shows: "on the left", "at the top"
        public var place: String {
            switch self {
            case .left: "on the left"
            case .right: "on the right"
            case .top: "at the top"
            case .bottom: "at the bottom"
            }
        }
    }

    /// The club as it was found on one frame
    public struct Seen: Sendable, Equatable {
        /// The head's middle
        public var position: CGPoint
        /// When the frame was, seconds
        public var time: TimeInterval
        /// The head was measured on this frame (by the detector, or seen in the picture's
        /// change), not filled in between two that were
        public var measured: Bool
        /// The box the detector drew round the whole club, where the head is the detector's own
        public var club: CGRect?

        public init(position: CGPoint, time: TimeInterval, measured: Bool = true, club: CGRect? = nil) {
            self.position = position
            self.time = time
            self.measured = measured
            self.club = club
        }
    }

    /// Too little of a club path to judge
    case noClub
    /// The head reached the picture's edge on these sides, the side it spent longest at first
    case out([Side])
    /// The head stayed in, but came this close to an edge: a fuller swing might not
    case onlyJust(Side)
    case inFrame

    /// The whole swing can be relied on to be in the picture
    public var isOK: Bool {
        switch self {
        case .inFrame, .onlyJust: true
        case .noClub, .out: false
        }
    }

    /// A head whose middle is nearer an edge than this is at it: the head itself is about this
    /// wide in the picture (as a share of the picture's width)
    public static let atEdge: CGFloat = 0.03
    /// Nearer than this is "only just": the measured swings that stayed in came no closer
    /// than 0.057
    public static let close: CGFloat = 0.08
    /// The head must be at an edge in at least this many frames. One frame can be a stray
    /// detection; the swings that left were there for 9 or more.
    public static let fewestFrames = 4
    /// Fewer club positions than this is not a swing's path (a swing at 240 frames a second has
    /// several hundred)
    public static let fewestPositions = 30
    /// A stretch this long with no measured head is one where the club was not followed. Where
    /// it is followed there is a head every frame or two (seconds).
    public static let gap: TimeInterval = 0.04
    /// How the head was moving at one end of such a stretch is read from its measured heads over
    /// this long (seconds)
    public static let run: TimeInterval = 0.03

    // MARK: - From positions alone

    public static func judge(_ path: [CGPoint]) -> ClubInFrame {
        let path = path.filter { $0.x.isFinite && $0.y.isFinite }
        guard path.count >= fewestPositions else { return .noClub }

        var atEdgeCount: [Side: Int] = [:]
        // Each position's nearest edge, to find how close the path came without one stray frame
        // deciding it
        var nearest: [(distance: CGFloat, side: Side)] = []
        nearest.reserveCapacity(path.count)
        for point in path {
            let distances = distances(of: point)
            for (side, distance) in distances where distance < atEdge {
                atEdgeCount[side, default: 0] += 1
            }
            if let closest = distances.min(by: { $0.distance < $1.distance }) { nearest.append((closest.distance, closest.side)) }
        }

        let gone = Side.allCases
            .filter { atEdgeCount[$0, default: 0] >= fewestFrames }
            .sorted { atEdgeCount[$0, default: 0] > atEdgeCount[$1, default: 0] }
        if !gone.isEmpty { return .out(gone) }

        // The closest the path came, leaving out its few closest frames
        nearest.sort { $0.distance < $1.distance }
        let closest = nearest[fewestFrames - 1]
        return closest.distance < close ? .onlyJust(closest.side) : .inFrame
    }

    // MARK: - From what was found on each frame

    /// The verdict from the positions, and from the two other ways a club that left shows
    /// (see above): the detector's box round the club reaching an edge its head mark does not,
    /// and the measured heads stopping or starting close to an edge.
    public static func judge(_ path: [Seen]) -> ClubInFrame {
        let path = path.filter { $0.position.x.isFinite && $0.position.y.isFinite && $0.time.isFinite }
            .sorted { $0.time < $1.time }
        let byPosition = judge(path.map(\.position))
        guard byPosition != .noClub else { return .noClub }

        var sides: [Side] = []
        if case let .out(alongTheEdge) = byPosition { sides = alongTheEdge }
        for side in cutOff(path) + acrossAGap(path) where !sides.contains(side) {
            sides.append(side)
        }
        return sides.isEmpty ? byPosition : .out(sides)
    }

    /// The sides on which the detector's box round the club reaches the picture's edge while its
    /// head mark is inside, on `fewestFrames` frames or more: the side with the most first.
    ///
    /// Only the side the head mark is towards counts (the half of the box it lies in): it is the
    /// club's far end that goes out. At address indoors the detector's box took in the golfer as
    /// well and ran to the picture's left edge, with the head down by the right foot.
    ///
    /// - Parameter inside: how far inside that edge the head mark must be to count. From
    ///   `atEdge`, any head not itself at the edge. From `close`, only a "head" marked well
    ///   inside the picture: not the club's head at all (see `leaving`).
    static func cutOff(_ path: [Seen], headInsideBy inside: CGFloat = atEdge) -> [Side] {
        var frames: [Side: Int] = [:]
        for seen in path {
            guard let club = seen.club, club.width > 0, club.height > 0 else { continue }
            let box: [Side: CGFloat] = [.left: club.minX, .right: 1 - club.maxX, .top: club.minY, .bottom: 1 - club.maxY]
            let headTowards: [Side: Bool] = [
                .left: seen.position.x < club.midX, .right: seen.position.x > club.midX,
                .top: seen.position.y < club.midY, .bottom: seen.position.y > club.midY
            ]
            for (side, distance) in distances(of: seen.position)
                where distance >= inside && (box[side] ?? 1) < atEdge && headTowards[side] == true {
                frames[side, default: 0] += 1
            }
        }
        return Side.allCases.filter { frames[$0, default: 0] >= fewestFrames }
            .sorted { frames[$0, default: 0] > frames[$1, default: 0] }
    }

    // MARK: - Where the head's mark was on the picture's border

    /// A head mark nearer the picture's border than this may not be where the head is. The
    /// detector cannot mark a head beyond the picture, so one whose middle has gone past the
    /// border is marked on it, where the club crosses it.
    ///
    /// Looked at on frames, 23 Nov 2026 (`TestResults/seen-path-2026-11-23/drawn/edge_close_ups.jpg`).
    /// With the mark 1% and 1.5% inside the border the head was in the picture, whole, and the
    /// mark on it: a head seen. With the mark on the border the head was half out or more on
    /// three frames of three swings, and wholly out on two frames of a fourth (face on,
    /// `P2_S13_faceon`), where the mark slid a fifth of the picture's height up the border while
    /// the head went round outside. Which of these it is cannot be told from the mark.
    public static let onBorder: CGFloat = 0.01

    /// Whether a head mark here is on the picture's border, so that the head may be outside it
    public static func isOnBorder(_ point: CGPoint) -> Bool {
        distances(of: point).contains { $0.distance < onBorder }
    }

    /// The stretches of a path in which the head's mark was on the picture's border: every run
    /// of `fewestFrames` positions or more in a row there, as ranges of the path's own indices.
    /// Fewer in a row can be a stray detection, or a head passing that was seen before and after.
    public static func runsOnBorder(_ path: [CGPoint]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for (index, point) in path.enumerated() {
            if isOnBorder(point) {
                if start == nil { start = index }
            } else if let from = start {
                if index - from >= fewestFrames { runs.append(from ..< index) }
                start = nil
            }
        }
        if let from = start, path.count - from >= fewestFrames { runs.append(from ..< path.count) }
        return runs
    }

    /// The sides the head's mark was on through its runs on the border, the side it was on longest first
    static func sidesOfRunsOnBorder(_ path: [CGPoint]) -> [Side] {
        var frames: [Side: Int] = [:]
        for run in runsOnBorder(path) {
            for point in path[run] {
                if let nearest = distances(of: point).min(by: { $0.distance < $1.distance }) { frames[nearest.side, default: 0] += 1 }
            }
        }
        return Side.allCases.filter { frames[$0, default: 0] > 0 }
            .sorted { frames[$0, default: 0] > frames[$1, default: 0] }
    }

    /// The sides the head went out by, or came back in from, across a stretch with no measured
    /// head: it was within `close` of the edge at that end of the stretch, and moving fast
    /// enough to reach the edge (or to have come from it) within the stretch
    static func acrossAGap(_ path: [Seen]) -> [Side] {
        let heads = path.filter(\.measured)
        var sides: [Side] = []
        for index in heads.indices.dropLast() {
            let before = heads[index], after = heads[index + 1]
            let length = after.time - before.time
            guard length > gap else { continue }
            // How the head was moving into the stretch, and out of it
            let into = heads[...index].suffix(10).filter { before.time - $0.time <= run }
            let outOf = heads[(index + 1)...].prefix(10).filter { $0.time - after.time <= run }
            for (end, moving, heading) in [(before, Array(into), 1.0), (after, Array(outOf), -1.0)] {
                guard let first = moving.first, let last = moving.last, last.time > first.time else { continue }
                let seconds = last.time - first.time
                let across = Double(last.position.x - first.position.x) / seconds
                let down = Double(last.position.y - first.position.y) / seconds
                let towards: [Side: Double] = [.left: -across, .right: across, .top: -down, .bottom: down]
                for (side, distance) in distances(of: end.position) where distance < close {
                    // Towards the edge going in to the stretch; away from it coming out
                    let speed = heading * (towards[side] ?? 0)
                    if speed > 0, Double(distance) / speed <= length, !sides.contains(side) { sides.append(side) }
                }
            }
        }
        return sides
    }

    private static func distances(of point: CGPoint) -> [(side: Side, distance: CGFloat)] {
        [(.left, point.x), (.right, 1 - point.x), (.top, point.y), (.bottom, 1 - point.y)]
    }
}

// MARK: - While the swing itself was made

public extension ClubInFrame.Seen {
    /// The club as the analysis stored it on one frame; nil when it has no head. The box round
    /// the whole club is taken only where the head is the detector's own: a head found from the
    /// picture's change, or filled in, has no box that goes with it.
    init?(_ club: ClubDetection) {
        guard let head = club.clubHead else { return nil }
        self.init(
            position: head.center, time: club.timestamp,
            measured: club.source == .yolo || club.source == .motion,
            club: club.source == .yolo ? club.wholeClub?.boundingBox : nil
        )
    }
}

public extension ClubInFrame {
    /// How the club head left the picture while a swing was made
    enum Leaving: Sendable, Equatable {
        /// The head went to the picture's edge and came back, and its marks show where: they run
        /// to the border, sit on it, and start again from it. The path is drawn up to the border
        /// and from it (`ClubTrailProcessor.buildTrail`), with nothing between.
        case toTheEdge([Side])
        /// The club was cut off by the edge while a "head" went on being marked well inside the
        /// picture. Which of the marks are the head's cannot be told, so no path is drawn.
        case cutOff([Side])

        /// The sides it left by, the one it was at longest first
        public var sides: [Side] {
            switch self {
            case let .toTheEdge(sides), let .cutOff(sides): sides
            }
        }

        /// Whether any of the swing's path can be drawn
        public var hasPath: Bool {
            if case .toTheEdge = self { true } else { false }
        }
    }

    /// How the club head left the picture between the swing's takeaway and its impact; nil when
    /// it stayed in, or when there is too little of a path to say.
    ///
    /// Why this matters (22 Nov 2026). On the owner's swings filmed indoors the head was outside
    /// the picture from early in the backswing until just before impact. The detector went on
    /// marking a "head" all the while (on the shaft where it left the picture, on the golfer's
    /// shirt, on his shorts), the marks were joined up, and the app drew a path of long straight
    /// lines across the picture and coached from it. Where the head is not in the picture there
    /// is no path of it to draw.
    ///
    /// Two kinds of leaving, told apart on the 83 analysed swings on this Mac (23 Nov 2026,
    /// `TestResults/seen-path-2026-11-23`). Seven leave between takeaway and impact.
    ///
    /// - **Cut off** (the two filmed indoors in which a swing was found). The detector's box
    ///   round the club runs to the edge while its "head" is marked 8% to 39% inside it, on 11
    ///   and 17 frames. Those frames are a few among many that look like any other, so where
    ///   the head went out and came back cannot be told: the whole swing has no path.
    /// - **To the edge** (three range swings of 20 Nov framed too tightly on the right, two of
    ///   the two-camera cut-outs). The marks follow the head to the edge and back; on the frames
    ///   where the box reaches the edge the head mark is never more than 8% inside it. The marks
    ///   away from the border are the head's own. Until 23 Nov these five lost their whole path
    ///   too. On four of them the mark sits on the border itself (`onBorder`) for four frames
    ///   or more in a row, 0.01 to 0.18 s, and the path has a gap there; on the fifth
    ///   (`IMG_0218_swing12`) it never does, the head stayed in sight, and nothing is said.
    ///
    /// What happens after impact is left out: a head that leaves in the follow-through takes
    /// nothing from the path up to the ball.
    ///
    /// With no swing found, every club position in the clip is drawn, so the whole clip is
    /// judged.
    ///
    /// An analysis stored before 22 Nov 2026 holds no box round the club, so a club cut off by
    /// the edge cannot be seen in it: the two indoor swings as the phone stored them read as
    /// having stayed in. They have to be analysed again.
    static func leaving(during swing: SwingFinder.Swing?, clubs: [ClubDetection]) -> Leaving? {
        leaving(clubs.compactMap(Seen.init), from: swing?.takeaway.time, to: swing?.impact.time)
    }

    /// The same from what was seen on each frame, between two times; nil for no limit at that end
    internal static func leaving(_ seen: [Seen], from: TimeInterval?, to: TimeInterval?) -> Leaving? {
        let during = seen
            .filter { $0.position.x.isFinite && $0.position.y.isFinite && $0.time.isFinite }
            .filter { one in from.map { one.time >= $0 } ?? true && to.map { one.time <= $0 } ?? true }
            .sorted { $0.time < $1.time }
        guard case let .out(sides) = judge(during), !sides.isEmpty else { return nil }
        // A "head" marked well inside the picture while the club runs out of it
        if !cutOff(during, headInsideBy: close).isEmpty { return .cutOff(sides) }
        // The marks themselves on the border, or stopping beside it and starting again
        let onTheBorder = sidesOfRunsOnBorder(during.map(\.position))
        let toTheEdge = onTheBorder + acrossAGap(during).filter { !onTheBorder.contains($0) }
        // Neither: the head came to the edge, its box touching it, and stayed in sight.
        return toTheEdge.isEmpty ? nil : .toTheEdge(toTheEdge)
    }
}
