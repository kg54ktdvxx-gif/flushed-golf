// MARK: - LivePlaneLine.swift

// FlushedGolf - The golfer's own plane line, found live at address
//
// For practice in front of a TV: while the golfer stands still over the ball, the line from the
// club head through the hands is taken from the live picture and held, so it stays on screen
// through the practice swing that follows. It is the same line the swing player draws from a
// recorded swing (`AddressShaftLineView` in the app), found before the swing instead of after it.
//
// The head comes from `LiveClubFinder` and the hands from the live pose check, both in the
// upright picture. `LivePlaneLineReplayTests` plays clips the phone filmed through all three.
//
// What "still at address" means (22 Nov 2026). The rule used to be: the head no further than
// 0.015 of the picture from where it first came to rest, for half a second, and the line was
// drawn from the last reading. Replayed on the seven swings of the owner's first practice in
// front of a TV, that took a line on two. With the golfer filling 0.45 of the picture the club is
// 0.30 of the picture long, and the detector's mark on a head lying still wanders up to 0.06 of
// the club's length (0.018 of the picture) as it settles on one part of the head or another, and
// as the golfer creeps the club: the rule asked for a stiller head than the detector can report,
// and the nearer the golfer, the stiller. So now:
//   - everything is measured against the club's own length in the picture (head to hands), with
//     across and down in the same unit;
//   - the head is at rest when the readings of the last half second lie close about their middle;
//   - the line is drawn from that middle, not from whichever reading came last.

import CoreGraphics
import Foundation

public struct LivePlaneLine: Sendable {
    /// Display space [0,1], y down.
    public struct Line: Sendable, Equatable {
        public var head: CGPoint
        public var hands: CGPoint
        /// The trail shoulder; nil when the pose had none.
        public var shoulder: CGPoint?

        public init(head: CGPoint, hands: CGPoint, shoulder: CGPoint? = nil) {
            self.head = head
            self.hands = hands
            self.shoulder = shoulder
        }
    }

    /// The line last found at address. It is kept until the golfer settles again.
    public private(set) var held: Line?

    /// How long the club head must lie still before the line is taken.
    public static let stillFor: TimeInterval = 0.5
    /// How far a reading of the head may lie from the middle of the half second's readings, as a
    /// share of the club's length in the picture.
    ///
    /// Measured through the live code (`LivePlaneLineReplayTests`, 22 Nov 2026). With the club
    /// at rest, nine readings in ten lay within 0.045 of the middle on the swings filmed at home
    /// (the furthest 0.06) and all within 0.035 on the nine range swings from behind. A tenth of
    /// a second into the takeaway nine in ten are already spread over 0.06 to 0.08, and over
    /// 0.1 a tenth later.
    public static let stillWithin: CGFloat = 0.06
    /// One reading in this many may lie further off. The detector's mark now and then hops to
    /// the shaft for a frame; that is not the head moving.
    public static let oneAstrayIn = 10
    /// The half second and the reading before it must hold this many readings. The app looks
    /// at the picture fifteen times a second while a session waits for a swing but six times a
    /// second before one starts (`CameraService.looksPerSecond`), which is three readings in
    /// the half second and the one before it: asking for five, as this did for two hours on
    /// 22 Nov 2026, no line could be taken before Start.
    public static let fewestReadings = 3
    /// Longer than this between two readings and what the head did meanwhile is not known:
    /// the rest starts again. Two looks at six a second, with room for one that came late.
    public static let longestGap: TimeInterval = 0.4
    /// At address the head is on the ground, well below the hands: by this share of the club's
    /// length in the picture at least. From behind it is 0.71 to 0.86 (driver to wedge on the
    /// range, 0.75 at home); a club held level is near 0.
    public static let headBelowHands: CGFloat = 0.5

    private struct Reading {
        var time: TimeInterval
        var head: CGPoint
        var hands: CGPoint
        var shoulder: CGPoint?
    }

    /// The readings since the head was last lost: each has a head and hands, the head below the
    /// hands. No older than the half second being judged, but for the one before it, which says
    /// the run reaches back that far.
    private var run: [Reading] = []
    /// The time of the newest reading taken in, with a head or without
    private var newest: TimeInterval?

    public init() {}

    /// One live reading. A reading without a club head or hands, or with the head not below the
    /// hands, ends the head's rest and changes nothing else: the held line stays, which is what
    /// carries it through the swing.
    ///
    /// - Parameters:
    ///   - head: The middle of the club head in the upright picture, 0 to 1 across and down
    ///   - hands: The middle of the hands, the same way
    ///   - shoulder: The trail shoulder, the same way
    ///   - time: The reading's time, seconds
    ///   - aspect: The upright picture's width over its height
    public mutating func update(head: CGPoint?, hands: CGPoint?, shoulder: CGPoint?, at time: TimeInterval, aspect: CGFloat = 9.0 / 16.0) {
        // The club is looked for on several frames at once and the looks can end out of order.
        // One from just before the newest already taken in says nothing new, whatever it holds:
        // it must not end a rest, nor join one out of place.
        if let newest, time <= newest, newest - time <= Self.longestGap { return }
        // The clock went back further than that (another session), or the looks stopped a while
        if let newest, time < newest || time - newest > Self.longestGap {
            run.removeAll()
        }
        newest = time

        guard let head, let hands else {
            run.removeAll()
            return
        }
        let length = Self.apart(head, hands, aspect: aspect)
        guard length > 0, head.y - hands.y >= Self.headBelowHands * length else {
            run.removeAll()
            return
        }
        run.append(Reading(time: time, head: head, hands: hands, shoulder: shoulder))

        // Forget what is older than the half second, but for the newest of it
        let from = time - Self.stillFor
        if let reachesBack = run.lastIndex(where: { $0.time <= from }), reachesBack > 0 {
            run.removeFirst(reachesBack)
        }
        guard let first = run.first, first.time <= from, run.count >= Self.fewestReadings else { return }

        let middle = Self.middle(of: run.map(\.head))
        let middleHands = Self.middle(of: run.map(\.hands))
        let allowed = Self.stillWithin * Self.apart(middle, middleHands, aspect: aspect)
        let astray = run.count(where: { Self.apart($0.head, middle, aspect: aspect) > allowed })
        guard astray * Self.oneAstrayIn <= run.count else { return }

        // The shoulder, when the pose had one on most of the readings
        let shoulders = run.compactMap(\.shoulder)
        held = Line(head: middle, hands: middleHands, shoulder: shoulders.count * 2 > run.count ? Self.middle(of: shoulders) : nil)
    }

    public mutating func clear() {
        held = nil
        run.removeAll()
        newest = nil
    }

    // MARK: - Helpers

    /// How far apart two places in the picture are, in picture heights
    static func apart(_ a: CGPoint, _ b: CGPoint, aspect: CGFloat) -> CGFloat {
        hypot((a.x - b.x) * aspect, a.y - b.y)
    }

    /// The middle of some places: the middle value across and the middle value down. One stray
    /// place does not move it.
    static func middle(of points: [CGPoint]) -> CGPoint {
        func middleValue(_ values: [CGFloat]) -> CGFloat {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return 0 }
            let half = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[half - 1] + sorted[half]) / 2 : sorted[half]
        }
        return CGPoint(x: middleValue(points.map(\.x)), y: middleValue(points.map(\.y)))
    }
}

// MARK: - From the live club finder and the pose check

public extension LivePlaneLine {
    /// A wrist or shoulder the pose check is less sure of than this is not used
    static let minJointConfidence: Float = 0.3

    /// One live reading: the club as `LiveClubFinder` read it on a frame, and the body the pose
    /// check found on the newest look (both in the upright picture). The hands are the middle of
    /// the wrists the pose is sure of; the shoulder is the trail shoulder.
    mutating func update(club: LiveClubFinder.Reading, body: FrameKeypoints?, isLeftHanded: Bool) {
        func point(_ joint: Keypoint2D?) -> CGPoint? {
            guard let joint, joint.confidence >= Self.minJointConfidence else { return nil }
            return CGPoint(x: CGFloat(joint.x), y: CGFloat(joint.y))
        }
        let left = point(body?.leftWrist), right = point(body?.rightWrist)
        let hands: CGPoint? = switch (left, right) {
        case let (left?, right?): CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
        case let (one?, nil), let (nil, one?): one
        default: nil
        }
        let shoulder = point(isLeftHanded ? body?.leftShoulder : body?.rightShoulder)
        update(head: club.head, hands: hands, shoulder: shoulder, at: club.timestamp, aspect: club.aspect)
    }
}
