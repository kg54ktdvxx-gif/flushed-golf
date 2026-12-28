import CoreGraphics
import Foundation

// MARK: - RestingClub

/// Which of the detector's proposals is the club while it rests before the swing.
///
/// On a swing filmed indoors on 22 Nov 2026 (`auto_swing_1795330951`) the detector's most
/// confident "club" was something else, about a club's length from the club, on 42 frames in
/// four tenths of a second as the swing began, while the club lay where it had been. On 21 of
/// them a second, less confident proposal was on the club. The swing finder is given the most
/// confident only: it read the takeaway from those marks 0.2 s early, and the tempo 3½:1 for a
/// swing of about 2.7:1 (`TestResults/seen-path-2026-11-23/takeaway951`).
///
/// The rule rests on one thing the frames themselves show: **the club is still being seen on
/// its resting place afterwards.** While it is, a mark half the club's length away is not the
/// club (it cannot be there and back between two frames that show it lying still), and a
/// proposal that lies on the resting place is.
///
/// - The club is *seen at rest* on a frame where one of the detector's proposals, the most
///   confident or another, lies on the resting place, with the hands where they were at address.
/// - Up to the last such frame that ends three in a row (one frame could be a look-alike), a
///   frame whose most confident proposal is half the club's length from the resting place or
///   more gets the proposal that lies on it, or, when it has none, no club head at all: the
///   head was not seen there, and the swing finder says so when the start of the backswing
///   falls in such a stretch (`SwingFinder.Swing.startUnseenUntil`).
/// - After that frame nothing is touched: the club has left.
///
/// What it does not use, and why (`TestResults/seen-path-2026-11-23/address_marks.py`, 23 Nov
/// 2026). "The hands have not moved, so the club cannot be far" is false of a takeaway: on the
/// 77 analysed swings it could be measured on, the hands had moved a median 0.09 club lengths
/// when the head was already half a club's length from the ball, 0.03 or less on one in twenty,
/// and nothing at all on one. That test alone would have thrown away the first frames of the
/// backswing on nearly every swing. The hands only bound where the club may be called at rest. Nor is anything chosen by the shape of a path: that
/// failed six times (`Docs/AUDIT_2026-11-22.md`).
///
/// A waggle is the one real movement this takes for wrong marks: the head half a club's length
/// out and back, and the club then seen on its resting place again. Its marks are left out. The
/// takeaway is the last still moment, which comes after them, so it is not moved; and a waggle
/// that runs straight on into the backswing leaves the start unseen, where it used to stretch
/// the backswing by its own length.
public enum RestingClub {
    /// One frame's club as the detector gave it
    public struct Frame: Sendable, Equatable {
        public var index: Int
        public var time: TimeInterval
        /// The head of the frame's club as it stands: the detector's most confident proposal
        public var head: CGPoint
        /// The heads of its other proposals, the most confident first
        public var others: [CGPoint]
        /// The middle of the hands; nil when the pose did not find them
        public var hands: CGPoint?

        public init(index: Int, time: TimeInterval, head: CGPoint, others: [CGPoint] = [], hands: CGPoint?) {
            self.index = index
            self.time = time
            self.head = head
            self.others = others
            self.hands = hands
        }
    }

    public struct Settled: Sendable, Equatable {
        /// For each frame where another proposal is the club: which of its others, 0 for the first
        public var taken: [Int: Int] = [:]
        /// The frames whose mark is not the club, and that have no proposal that is
        public var rejected: Set<Int> = []

        public var isEmpty: Bool { taken.isEmpty && rejected.isEmpty }

        public init(taken: [Int: Int] = [:], rejected: Set<Int> = []) {
            self.taken = taken
            self.rejected = rejected
        }
    }

    /// A mark this far from where the club rested is not the club while the club is still seen
    /// there, in the club's own length as it reads at address
    public static let away = 0.5
    /// A proposal this close to where the club rested lies on it, frame heights: the swing
    /// finder's own measure of the head being back at the ball (`arrivalRadius`)
    public static let onTheClub: CGFloat = 0.025
    /// The club may be called at rest only while the hands are within this of their place at
    /// address, club lengths. It keeps a look-alike by the ball, later in the backswing, from
    /// passing for the club; it says nothing of where the head is (see above).
    public static let handsAtAddress = 0.1
    /// The club is at rest on a frame only when it is seen there on this many frames running
    public static let inARow = 3
    /// How long before the takeaway the frames are looked at, seconds: the stretch the swing's
    /// resting place was read from (`SwingFinder.Configuration.minRestDuration`)
    public static let before: TimeInterval = 0.3

    /// - Parameters:
    ///   - frames: Every frame with a club head of the detector's own, any order
    ///   - swing: The swing as found from those marks: where the club rested, where the hands
    ///     were, and its takeaway. With no hands at address nothing is settled.
    ///   - aspect: Width / height of the picture as shown
    ///   - until: Frames from this time on are left alone. The pipeline passes the start of the
    ///     motion stage's look (`MotionHeadStage.before`), where the picture's own change decides.
    public static func settle(_ frames: [Frame], swing: SwingFinder.Swing, aspect: CGFloat, until: TimeInterval) -> Settled {
        guard let restingHands = swing.addressHands, aspect > 0 else { return Settled() }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot((a.x - b.x) * aspect, a.y - b.y)
        }
        let clubLength = distance(swing.address, restingHands)
        guard clubLength > 0.01 else { return Settled() }

        let stretch = frames
            .filter { $0.time >= swing.takeaway.time - before && $0.time < until }
            .sorted { $0.time < $1.time }
        // The proposal lying on the resting place, if the frame has one: nil for the most
        // confident, else which of the others (the nearest)
        func onTheRestingPlace(_ frame: Frame) -> (isHead: Bool, other: Int?)? {
            if distance(frame.head, swing.address) <= onTheClub { return (true, nil) }
            let nearest = frame.others.indices.min { distance(frame.others[$0], swing.address) < distance(frame.others[$1], swing.address) }
            guard let nearest, distance(frame.others[nearest], swing.address) <= onTheClub else { return nil }
            return (false, nearest)
        }
        let seenAtRest = stretch.map { frame in
            guard let hands = frame.hands, distance(hands, restingHands) < CGFloat(handsAtAddress) * clubLength else { return false }
            return onTheRestingPlace(frame) != nil
        }
        // The last frame that ends a run of sightings at rest
        guard let last = stretch.indices.last(where: { place in
            place + 1 >= inARow && seenAtRest[(place + 1 - inARow) ... place].allSatisfy(\.self)
        }) else { return Settled() }

        var settled = Settled()
        for frame in stretch[...last] where distance(frame.head, swing.address) > CGFloat(away) * clubLength {
            if let other = onTheRestingPlace(frame)?.other {
                settled.taken[frame.index] = other
            } else {
                settled.rejected.insert(frame.index)
            }
        }
        return settled
    }
}
