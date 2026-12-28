// MARK: - SwingObservations.swift

// FlushedGolf - What this swing shows: measurements stated as facts, not grades
//
// Stage 6 of Docs/LONG_TERM_PLAN_2026-11-18.md, approved by the owner on 18 Nov 2026. Three things
// the app measures well enough to say:
// - **Tempo against 3:1**, from the swing found from the club (takeaway, top, impact). Tour players
//   average about 3:1 backswing to downswing (John Novosel, "Tour Tempo", 2004).
// - **From behind, the downswing against the backswing**: whether the club head came down above
//   the way it went back, below it, or on the same track. Club path only.
// - **From behind, the downswing against the plane lines**: the shaft line, from the ball through
//   the hands at address, and the shoulder line, from the ball through the trail shoulder (Hogan's
//   "pane of glass"). Coming down above the shoulder line is the over-the-top move. Coming down
//   under the shaft line is said as a fact and never called a fault (the owner, 1 Dec 2026):
//   several coaches teach it as the goal, others call it "stuck" (Docs/PLANE_LINES_REVIEW_2026-12-01.md).
//
// Not measured: "plane deviation" from BiomechanicsService, which rests on the stand-in 3D body
// model the audit rates untrustworthy, and the club at the top, which coaches judge by where the
// shaft points (across the line or laid off), something a 2D picture from behind can't show.
//
// All positions are display space [0, 1]. Widths are scaled by the picture's aspect before any
// distance is taken, and distances are given in club lengths at address (ball to hands), so a
// close or far camera, or a driver or a wedge, reads the same.

import CoreGraphics
import Foundation

// MARK: - SwingObservations

public struct SwingObservations: Equatable, Sendable {
    public struct Tempo: Equatable, Sendable {
        public let ratio: Double
        public let backswing: TimeInterval
        public let downswing: TimeInterval
        /// The club, when the golfer said which. A wedge is judged by its own band.
        public let club: SimplifiedClubCategory?

        public init(ratio: Double, backswing: TimeInterval, downswing: TimeInterval, club: SimplifiedClubCategory? = nil) {
            self.ratio = ratio
            self.backswing = backswing
            self.downswing = downswing
            self.club = club
        }

        /// Three bands, wide on purpose. Measured on 18 range clips on 20 Nov 2026, the ratio is
        /// good to about 0.4: the club creeps away from the ball and sits almost still at the top,
        /// so where the backswing starts and ends is partly a matter of definition. Until then the
        /// bands were 2.75 and 3.25, and a 3.6 was coached as slow.
        public enum Band: String, Equatable, Sendable {
            /// Written as under 2½:1 (a wedge: under 2:1)
            case quickBackswing
            /// Written as 2½:1 to 4:1 (a wedge: 2:1 to 3½:1)
            case usual
            /// Written as over 4:1 (a wedge: over 3½:1)
            case slowBackswing
        }

        /// Where "usual" begins and ends for a club. A wedge swing is a shorter swing, and its
        /// backswing takes a smaller share of it: on the owner's range session of 20 Nov 2026 the
        /// wedges and short irons measured 2.2 to 2.4 where the longer clubs measured 3.0 to 3.7,
        /// and nine wedge swings were called "quick backswing" by the one yardstick (the owner:
        /// give wedges their own). Half a step lower at each end is a first estimate from that one
        /// session. With no club given, the general band applies.
        public static func usualRange(for club: SimplifiedClubCategory?) -> ClosedRange<Double> {
            club == .wedges ? 2.0 ... 3.5 : 2.5 ... 4.0
        }

        /// The band is judged on the figure as it is written, to the nearest half, not on the
        /// measurement behind it (the owner, 22 Nov 2026). Judged on the measurement, one figure
        /// was called two ways: of the 70 range and home swings of 17, 20 and 22 Nov, eleven were
        /// written "2½:1", and the nine that measured 2.29 to 2.43 were called a quick backswing
        /// while the two at 2.51 and 2.74 were called usual. So "usual" now reaches a quarter
        /// further at each end than the range's own figures: every swing written 2½:1 to 4:1.
        public var band: Band {
            let usual = Self.usualRange(for: club)
            let shown = Double(Self.halves(in: ratio)) / 2
            return shown < usual.lowerBound ? .quickBackswing : shown > usual.upperBound ? .slowBackswing : .usual
        }

        /// The ratio to the nearest half, which is as fine as it can honestly be given: "3½:1"
        public var written: String { Self.written(ratio) }

        /// The ratio in halves, to the nearest: 7 for 3.6. What is written, read out and judged.
        static func halves(in ratio: Double) -> Int {
            Int((ratio * 2).rounded())
        }

        public static func written(_ ratio: Double) -> String {
            let halves = halves(in: ratio)
            let whole = halves / 2
            return (whole == 0 && halves % 2 == 1 ? "" : "\(whole)") + (halves % 2 == 1 ? "½" : "") + ":1"
        }

        /// For reading out: "3 and a half to 1"
        public static func spoken(_ ratio: Double) -> String {
            let halves = halves(in: ratio)
            let whole = halves / 2
            if halves % 2 == 0 { return "\(whole) to 1" }
            return whole == 0 ? "a half to 1" : "\(whole) and a half to 1"
        }

        /// What the band means, in a few words
        public var verdict: String {
            switch band {
            case .quickBackswing: "Quick backswing"
            case .usual: "In the usual range"
            case .slowBackswing: "Slow backswing"
            }
        }
    }

    /// Where the downswing ran compared with the backswing, at the same heights
    public enum Track: String, Codable, Equatable, Sendable {
        case above, same, below
    }

    public struct DownswingPath: Equatable, Sendable {
        public let track: Track
        /// Mean distance of the downswing from the backswing, club lengths; positive above (outside)
        public let offset: Double
    }

    /// Where the club head ran on the way down, between shoulder and hand height at address
    public enum Zone: String, Codable, Equatable, Sendable {
        case aboveShoulderLine, betweenLines, belowShaftLine
    }

    public struct Plane: Equatable, Sendable {
        /// The zone that held more of the club head's positions in that stretch than either other
        public let zone: Zone
        /// Share of the club head positions in that stretch that were in `zone`
        public let share: Double

        /// A zone outside the lines is called a fault only when the club head was in it for at
        /// least this share of the stretch (the owner, 22 Nov 2026). Until then the zone with
        /// most positions was called, ties going to "over the top": 35% above the shoulder line,
        /// 30% between the lines and 35% below the shaft line read as over the top.
        public static let faultShare = 0.5

        /// Above the shoulder line, when that is where the club head mostly was; nil otherwise.
        /// Under the shaft line is not a fault (the owner, 1 Dec 2026: coaches disagree; several
        /// teach coming down under it), only a fact: `underShaftLine`.
        public var fault: Zone? {
            zone == .aboveShoulderLine && share >= Self.faultShare ? zone : nil
        }

        /// The club head came down under the shaft line for at least half the way: said as a fact
        public var underShaftLine: Bool {
            zone == .belowShaftLine && share >= Self.faultShare
        }
    }

    /// Why a check from behind wasn't made
    public enum Missing: String, Codable, Equatable, Sendable {
        /// `tooFewPoints`: the club head wasn't seen where the check looks (and stayed in the picture)
        case faceOn, viewUnknown, noHands, noShoulder, tooFewPoints
        /// The club head left the picture while the swing was made: there is no path of it, or
        /// none where the check looks
        case clubLeftPicture
    }

    public var tempo: Tempo?
    /// The golfer plays left-handed: the ball's directions in the coaching are mirrored (6 Dec 2026)
    public var isLeftHanded = false
    public var path: DownswingPath?
    public var plane: Plane?
    public var pathMissing: Missing?
    public var planeMissing: Missing?
    /// How the club head left the picture between takeaway and impact (`ClubInFrame.leaving`);
    /// nil when it stayed in. Cut off, nothing is said of the path. Gone to the edge and back,
    /// the checks are made where the head was seen.
    public var leaving: ClubInFrame.Leaving?
    /// The club head was not seen leaving its resting place (`SwingFinder.Swing.startUnseenUntil`):
    /// when the backswing began is not known, so no tempo is given
    public var startNotSeen = false
    /// The clip's frame rate, from its picture; nil when not known. The advice to film at 240
    /// frames a second is given only to a swing filmed slower (the owner, 6 Dec 2026: "Yes, fix
    /// the 240 fps line", after it was shown on swings filmed at 240).
    public var frameRate: Double?

    /// Filmed at 240 frames a second: within the 5% the review allows when it names the rate
    /// (`ReviewFindingsContent.nominalRate`)
    public var filmedAt240: Bool { (frameRate ?? 0) >= 240 * 0.95 }

    public init(
        tempo: Tempo? = nil, path: DownswingPath? = nil, plane: Plane? = nil, pathMissing: Missing? = nil, planeMissing: Missing? = nil,
        leaving: ClubInFrame.Leaving? = nil, startNotSeen: Bool = false
    ) {
        self.leaving = leaving
        self.startNotSeen = startNotSeen
        self.tempo = tempo
        self.path = path
        self.plane = plane
        self.pathMissing = pathMissing
        self.planeMissing = planeMissing
    }

    /// A check from behind is made only where at least this many of the head's stored positions
    /// in its stretch were seen, and no more than `maxFilledShare` of them filled in. Set on 25 Nov
    /// 2026 on the 61 swings of that day's session and the 66 test swings from behind
    /// (`TestResults/phone-2026-11-25-range-session/said`): with 4, a track finding is left on 1 of 60
    /// and 11 of 66; the checks themselves need 5 heights (track) and 3 points (plane).
    public static let minSeenPoints = 4
    public static let maxFilledShare = 1.0 / 3.0

    /// How much of the downswing's stored head positions were seen, 0 to 1; nil when not known
    public var downswingSeen: Double?

    /// What each check from behind had to go on, kept so a library's swings can be asked why a
    /// check wasn't made (`SessionReadoutTableTests`, 8 Dec 2026). Nil where the check never
    /// got as far as counting.
    public struct Counted: Equatable, Sendable {
        /// The whole way down
        public var down: SeenCount?
        /// The track: both ways between 30% and 70% of the way up, and whether the two could be
        /// compared at any height there
        public var trackBack: SeenCount?
        public var trackDown: SeenCount?
        public var trackCompared = false
        /// The plane: the way down from shoulder to hand height, and whether the head went
        /// unseen through any of it
        public var plane: SeenCount?
        public var planeOutOfSight: Bool?
    }

    public var counted = Counted()

    /// Within this many club lengths of the backswing is "the same track"
    public static let sameTrack = 0.10
    /// How far past a plane line, in club lengths, counts as over it
    public static let lineTolerance = 0.03
}

// MARK: - Measuring

public extension SwingObservations {
    /// One club head position at a frame's presentation time
    struct PathPoint: Equatable, Sendable {
        public let position: CGPoint
        public let time: TimeInterval
        /// The club head was not seen between the point before this one and this one
        /// (`TrailPoint.afterGap`): nothing is measured across the two
        public let afterGap: Bool
        /// Whether the analysis saw the head on this frame (true) or filled it in between frames
        /// where it was seen (false); nil for a point the drawing put between two stored ones,
        /// which is not counted
        public let seen: Bool?
        public init(position: CGPoint, time: TimeInterval, afterGap: Bool = false, seen: Bool? = nil) {
            self.position = position
            self.time = time
            self.afterGap = afterGap
            self.seen = seen
        }
    }

    /// The stored head positions in a stretch: seen, and filled in between seen ones
    public struct SeenCount: Equatable, Sendable {
        public var seen = 0
        public var filled = 0
        public var total: Int { seen + filled }
        /// Enough of the head was seen there for a check to say something (the owner, 25 Nov 2026:
        /// the card said the same of most swings; it read one to five points, mostly filled in).
        /// With nothing known of what was seen (a path from before the points carried it), as before.
        public var isEnough: Bool {
            total == 0 || (seen >= SwingObservations.minSeenPoints && Double(filled) <= SwingObservations.maxFilledShare * Double(total))
        }
    }

    /// - Parameters:
    ///   - swing: the swing found from the club. Nil: nothing to say.
    ///   - path: the club head path the review draws, any order. Where a point is `afterGap`
    ///     the head was not seen since the point before: the track is compared only at heights
    ///     where both ways were seen, and the plane is given only when the head was seen all
    ///     the way down from shoulder to hand height.
    ///   - shoulder: the trail shoulder at address, from the pose
    ///   - addressGrip: the club's grip at address, from the club detector. Used for the hands when
    ///     the pose did not find them: the grip is in the hands, so the line from the ball through
    ///     it is the shaft line itself, and the track check then needs nothing from the body.
    ///   - aspect: width over height of the picture as shown
    ///   - leaving: how the club head left the picture during the swing (`ClubInFrame.leaving`).
    ///     Cut off, the path is not measured, whatever `path` holds: the marks it was made from
    ///     are not the head's.
    ///   - frameRate: the clip's frame rate, from its picture, when known
    static func measure(
        swing: SwingFinder.Swing?,
        path: [PathPoint],
        shoulder: CGPoint?,
        addressGrip: CGPoint? = nil,
        view: DetectedCameraView,
        aspect: CGFloat,
        club: SimplifiedClubCategory? = nil,
        leaving: ClubInFrame.Leaving? = nil,
        isLeftHanded: Bool = false,
        frameRate: Double? = nil
    ) -> SwingObservations? {
        guard let swing else { return nil }
        var result = SwingObservations()
        result.isLeftHanded = isLeftHanded
        result.frameRate = frameRate
        if let backswing = swing.timedBackswing, backswing > 0, swing.downswingDuration > 0 {
            result.tempo = Tempo(ratio: swing.tempoRatio, backswing: backswing, downswing: swing.downswingDuration, club: club)
        }
        result.startNotSeen = !swing.startWasSeen
        result.leaving = leaving
        /// Neither check from behind was made, for one reason
        func without(_ reason: Missing) -> SwingObservations {
            result.pathMissing = reason
            result.planeMissing = reason
            return result
        }
        if let leaving, !leaving.hasPath { return without(.clubLeftPicture) }
        // Why a check that finds too little to go on found it: the head was out of the picture
        let unseen: Missing = leaving == nil ? .tooFewPoints : .clubLeftPicture

        switch view {
        case .faceOn: return without(.faceOn)
        case .unknown: return without(.viewUnknown)
        case .downTheLine: break
        }
        guard let handsAtAddress = swing.addressHands ?? addressGrip else { return without(.noHands) }

        let scale = max(aspect, 0.01)
        func shown(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale, y: point.y) }
        let ball = shown(swing.address)
        let hands = shown(handsAtAddress)
        let clubLength = hypot(hands.x - ball.x, hands.y - ball.y)
        guard clubLength > 0.01 else { return without(.noHands) }

        let sorted = path.sorted { $0.time < $1.time }
        // A stretch with no points at all is enough only for a path saved before its points
        // said whether the head was seen. Until 8 Dec 2026 it was enough for any path: a check
        // was "made" with nothing where it looks (one of the owner's 28 Nov swings, and one of
        // the kept 240 fps clips).
        let knowsSeen = sorted.contains { $0.seen != nil }
        func enough(_ count: SeenCount) -> Bool { count.total == 0 ? !knowsSeen : count.isEnough }
        let backswing = seenStretches(sorted, from: swing.takeaway.time, to: swing.top.time, shown: shown)
        let downswing = seenStretches(sorted, from: swing.top.time, to: swing.impact.time, shown: shown)

        // Outside, away from the golfer: the way from the hands to the ball
        let outside: CGFloat = ball.x >= hands.x ? 1 : -1
        let wholeDown = seenCount(sorted, from: swing.top.time, to: swing.impact.time, shown: shown)
        result.counted.down = wholeDown
        if wholeDown.total > 0 { result.downswingSeen = Double(wholeDown.seen) / Double(wholeDown.total) }
        // The top: the highest the club head went on the way back
        if let top = backswing.joined().min(by: { $0.y < $1.y }),
           let compared = compareTracks(backswing: backswing, downswing: downswing, ball: ball, top: top, outside: outside, clubLength: clubLength) {
            // Compared only where enough of both ways was seen at the heights read
            let rise = top.y - ball.y
            let band = (min(ball.y + rise * 0.3, ball.y + rise * 0.7), max(ball.y + rise * 0.3, ball.y + rise * 0.7))
            let back = seenCount(sorted, from: swing.takeaway.time, to: swing.top.time, heights: band, shown: shown)
            let down = seenCount(sorted, from: swing.top.time, to: swing.impact.time, heights: band, shown: shown)
            result.counted.trackBack = back
            result.counted.trackDown = down
            result.counted.trackCompared = true
            if enough(back), enough(down) {
                result.path = compared
            } else {
                result.pathMissing = unseen
            }
        } else {
            result.pathMissing = unseen
        }

        guard let shoulder = shoulder.map(shown) else {
            result.planeMissing = .noShoulder
            return result
        }
        // A share of the way down from shoulder to hand height cannot be given for a head that
        // was out of sight for part of it
        let outOfSight = unseenOnTheWayDown(
            sorted, top: swing.top.time, impact: swing.impact.time, from: min(shoulder.y, hands.y), to: max(shoulder.y, hands.y)
        )
        let planeSeen = seenCount(
            sorted, from: swing.top.time, to: swing.impact.time, heights: (min(shoulder.y, hands.y), max(shoulder.y, hands.y)), shown: shown
        )
        result.counted.plane = planeSeen
        result.counted.planeOutOfSight = outOfSight
        if !outOfSight, enough(planeSeen) {
            result.plane = planeZone(downswing: Array(downswing.joined()), ball: ball, hands: hands, shoulder: shoulder, clubLength: clubLength)
        }
        if result.plane == nil { result.planeMissing = unseen }
        return result
    }

    /// The stored head positions between two times, and between two heights when given (the
    /// picture's own y, smaller is higher): how many were seen and how many filled in
    internal static func seenCount(
        _ sorted: [PathPoint], from start: TimeInterval, to end: TimeInterval, heights: (CGFloat, CGFloat)? = nil, shown: (CGPoint) -> CGPoint
    ) -> SeenCount {
        var count = SeenCount()
        for point in sorted where point.time >= start && point.time <= end {
            guard let seen = point.seen else { continue }
            if let heights {
                let y = shown(point.position).y
                guard y >= heights.0, y <= heights.1 else { continue }
            }
            if seen { count.seen += 1 } else { count.filled += 1 }
        }
        return count
    }

    /// The path between two times as the stretches the head was seen in, one after another: a
    /// point that comes after a gap begins a new one
    internal static func seenStretches(
        _ sorted: [PathPoint], from start: TimeInterval, to end: TimeInterval, shown: (CGPoint) -> CGPoint
    ) -> [[CGPoint]] {
        var stretches: [[CGPoint]] = []
        for point in sorted where point.time >= start && point.time <= end {
            if point.afterGap || stretches.isEmpty { stretches.append([]) }
            stretches[stretches.count - 1].append(shown(point.position))
        }
        return stretches
    }

    /// Whether the club head went unseen through any of the heights between `upper` and `lower`
    /// (the picture's own y, smaller is higher) on the way down. The plane is where the head ran
    /// from shoulder to hand height: a share of that stretch cannot be given for a head that was
    /// out of sight for part of it.
    ///
    /// A gap that began before the top came down from above everything seen; one that ends
    /// after impact went on down to the ball.
    internal static func unseenOnTheWayDown(
        _ path: [PathPoint], top: TimeInterval, impact: TimeInterval, from upper: CGFloat, to lower: CGFloat
    ) -> Bool {
        for index in path.indices.dropFirst() where path[index].afterGap {
            let before = path[index - 1], after = path[index]
            guard after.time > top, before.time < impact else { continue }
            let start = before.time >= top ? before.position.y : -CGFloat.infinity
            let end = after.time <= impact ? after.position.y : CGFloat.infinity
            if max(start, end) >= upper, min(start, end) <= lower { return true }
        }
        return false
    }

    /// Downswing against backswing at nine heights from 30% to 70% of the way from address up to
    /// the top, where both paths are clear of the impact zone and of the turn at the top
    ///
    /// Each way is given as the stretches the head was seen in. A height is compared only where
    /// a stretch itself crosses it: nothing is read off a line across a gap between two.
    internal static func compareTracks(
        backswing: [[CGPoint]], downswing: [[CGPoint]], ball: CGPoint, top: CGPoint, outside: CGFloat, clubLength: CGFloat
    ) -> DownswingPath? {
        let rise = top.y - ball.y
        guard abs(rise) > 0.02 else { return nil }
        var offsets: [Double] = []
        for step in 0 ..< 9 {
            let height = ball.y + rise * (0.3 + 0.05 * CGFloat(step))
            guard let back = backswing.lazy.compactMap({ crossing($0, at: height, first: true) }).first,
                  let down = downswing.reversed().lazy.compactMap({ crossing($0, at: height, first: false) }).first else { continue }
            offsets.append(Double((down - back) * outside / clubLength))
        }
        guard offsets.count >= 5 else { return nil }
        let mean = offsets.reduce(0, +) / Double(offsets.count)
        let track: Track = mean > sameTrack ? .above : mean < -sameTrack ? .below : .same
        return DownswingPath(track: track, offset: mean)
    }

    /// Where the club head ran on the way down while it was between shoulder and hand height
    internal static func planeZone(downswing: [CGPoint], ball: CGPoint, hands: CGPoint, shoulder: CGPoint, clubLength: CGFloat) -> Plane? {
        let upper = min(shoulder.y, hands.y)
        let lower = max(shoulder.y, hands.y)
        let stretch = downswing.filter { $0.y >= upper && $0.y <= lower }
        guard stretch.count >= 3 else { return nil }
        var counts: [Zone: Int] = [:]
        for point in stretch {
            let pastShoulderLine = Double(distanceAbove(point, from: ball, through: shoulder) / clubLength)
            let pastShaftLine = Double(distanceAbove(point, from: ball, through: hands) / clubLength)
            let zone: Zone = pastShoulderLine > lineTolerance ? .aboveShoulderLine
                : pastShaftLine < -lineTolerance ? .belowShaftLine
                : .betweenLines
            counts[zone, default: 0] += 1
        }
        // Most positions; on a tie the order above wins (over the top first)
        let order: [Zone] = [.aboveShoulderLine, .belowShaftLine, .betweenLines]
        var zone = order[0]
        for candidate in order.dropFirst() where (counts[candidate] ?? 0) > (counts[zone] ?? 0) {
            zone = candidate
        }
        return Plane(zone: zone, share: Double(counts[zone] ?? 0) / Double(stretch.count))
    }

    /// Signed distance of `point` from the line from `start` through `through`: positive above it
    /// (towards the top of the picture), in the same units as the points
    internal static func distanceAbove(_ point: CGPoint, from start: CGPoint, through: CGPoint) -> CGFloat {
        let dx = through.x - start.x
        let dy = through.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return 0 }
        let cross = dx * (point.y - start.y) - dy * (point.x - start.x)
        // A point straight up from the line (y decreasing) has cross = -dx · 1
        let upSign: CGFloat = dx == 0 ? 1 : (-dx > 0 ? 1 : -1)
        return cross / length * upSign
    }

    /// Where `path` crosses the height `y`: its first crossing, or its last
    internal static func crossing(_ path: [CGPoint], at y: CGFloat, first: Bool) -> CGFloat? {
        guard path.count >= 2 else { return nil }
        var found: CGFloat?
        for index in 0 ..< path.count - 1 {
            let a = path[index]
            let b = path[index + 1]
            guard (a.y - y) * (b.y - y) <= 0, a.y != b.y else { continue }
            let share = (y - a.y) / (b.y - a.y)
            let x = a.x + share * (b.x - a.x)
            if first { return x }
            found = x
        }
        return found
    }
}
