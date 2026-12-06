// MARK: - StrobePlan.swift

// FlushedGolf - Which moments of a swing become club-head copies in the multi-exposure picture
//
// Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md (the owner: "Yes, start building", 2 Dec 2026).
// Only real marks are used (the detector's or the motion stage's, never a filled-in one), spaced by
// distance along the path rather than by time (by time the copies crowd at the top, where the club
// is slow), and only on swings filmed at 240 frames a second (the owner: "Yes, 240 fps only").
// Positions are display space [0, 1]; distances are in the picture's own proportions, widths scaled
// by its aspect, as `SwingObservations` measures.

import CoreGraphics
import Foundation

public struct StrobePlan: Equatable, Sendable {
    /// Which part of the swing a copy is from: the downswing is drawn over the backswing, which it
    /// retraces above the shoulders from behind (seen on the 240 fps swings of 25 Nov 2026)
    public enum Part: String, Equatable, Sendable {
        case backswing, downswing
    }

    /// One club-head copy: the moment its frame shows, and where the head was
    public struct Copy: Equatable, Sendable {
        public let time: TimeInterval
        public let head: CGPoint
        public let part: Part
        /// Where the grip was, when the detector found it: the shaft runs from the head towards it
        public var grip: CGPoint?
        /// How sure the detector was of the head
        public var confidence: Double = 1
        /// Whether the head was over the golfer, from the tracked body (`StrobeBody`); nil when
        /// that frame's body wasn't measured
        public var onBody: Bool?
    }

    /// A stand-in head where the real one was hidden (behind the golfer's hands and arms, from
    /// behind): the nearest real downswing copy's head, turned to follow the path, at the app's own
    /// estimate of where the head was (the owner, 2 Dec 2026: "Both"). Drawn fainter than a real one.
    public struct Stamp: Equatable, Sendable {
        /// When the hidden head was here
        public let time: TimeInterval
        public let part: Part
        public let head: CGPoint
        /// The real copy whose head is used
        public let from: Copy
        /// How far to turn that head, radians, anticlockwise on screen
        public let rotation: Double
    }

    /// One mark of the club head on an analysed frame
    public struct Mark: Equatable, Sendable {
        public let time: TimeInterval
        public let head: CGPoint
        /// Found by the detector or the motion stage (`ClubDetectionSource.isSeen`), not filled in
        public let isSeen: Bool
        /// The grip on the same frame, when found
        public let grip: CGPoint?
        /// How sure the detector was of the head
        public let confidence: Double
        /// Over the golfer, from the tracked body (`StrobeBody`); nil when not measured
        public let onBody: Bool?

        public init(time: TimeInterval, head: CGPoint, isSeen: Bool, grip: CGPoint? = nil, confidence: Double = 1, onBody: Bool? = nil) {
            self.time = time
            self.head = head
            self.isSeen = isSeen
            self.grip = grip
            self.confidence = confidence
            self.onBody = onBody
        }
    }

    /// Why there is no picture
    public enum Refusal: String, Error, Equatable, Sendable {
        /// Filmed under `minimumFrameRate`: the head is too blurred and too sparse
        case frameRate
        /// The club's length at address can't be measured: no hands found there
        case noClubLength
        /// Fewer than `fewestCopies` copies could be placed
        case tooFew
    }

    public enum Background: String, Equatable, Sendable {
        /// The golfer set up, just before the takeaway
        case address
        /// The golfer at the finish
        case finish
    }

    public struct Configuration: Equatable, Sendable {
        /// Distance between copies, in club lengths at address
        public var spacing: Double = 0.22
        /// The same in the downswing. The club head whips from the top to impact in about 0.1 s and
        /// moves 0.15 to 0.2 club lengths a frame even at 240 fps (25 Nov 2026), so the downswing has
        /// only some 20 frames: nearly every one is used.
        public var downswingSpacing: Double = 0.1
        /// A mark further than this from both neighbours is taken for a false one (the golfer's
        /// shorts, seen on 25 Nov 2026), in club lengths
        public var jumpLimit: Double = 0.6
        /// How long after impact copies go on. None (the owner, 2 Dec 2026: "only show the club head
        /// image from take away to impact. after impact this strobe effect is less effective")
        public var after: TimeInterval = 0
        /// Which frame is the background
        public var background: Background = .finish
        /// The finish frame is this long after impact, as in the owner's reference
        public var finishAfter: TimeInterval = 0.45
        /// The crop round each head, as a share of the club's length either side
        public var cropShare: Double = 0.16
        /// Swings filmed at fewer frames a second have no picture. A 240 fps swing measures 225 to 240
        /// when the warm phone drops frames, so the line is drawn at 200.
        public var minimumFrameRate: Double = 200
        public var fewestCopies = 8
        /// The longest hidden stretch filled with stand-ins, in either half of the swing, and only
        /// where the app has a position for the head; a longer one is left empty rather than
        /// invented (the owner, 2 Dec 2026: "are we able to add extra images to fill in the gaps?")
        public var longestStampedGap: TimeInterval = 0.15

        public init() {}

        /// What the app's Strobe Effect uses: every frame the head was seen, as in the owner's
        /// example (2 Dec 2026), but no closer than 3% of the club's length to the last one (6 Dec
        /// 2026: where the head hardly moves, at the start of the takeaway and at the top, dozens of
        /// copies piled into a solid band; where it moves, every frame is further apart than that).
        /// The one definition the review, the shared video and the checks use.
        public static var review: Configuration {
            var configuration = Configuration()
            configuration.spacing = 0.03
            configuration.downswingSpacing = 0.03
            return configuration
        }
    }

    public let copies: [Copy]
    /// Stand-ins across short hidden stretches of the downswing
    public let stamps: [Stamp]
    /// The moment the background frame shows
    public let backgroundTime: TimeInterval
    /// Half the side of each square crop, in the picture's heights
    public let cropHalfHeight: Double
    /// The club's length at address, in the picture's heights (widths scaled by its aspect)
    public let clubLength: Double
    /// How far down the picture the hands were at address (0 at the top, 1 at the bottom): a
    /// head below it is down by the ground, where its shadow falls beside it (6 Dec 2026)
    public var handsHeight: CGFloat = 1

    /// The plan for a swing, or why there is none.
    /// - Parameters:
    ///   - marks: the club head on every analysed frame, any order
    ///   - frameRate: the clip's measured frames a second
    ///   - aspect: the picture's width over its height, as shown
    public static func make(
        swing: SwingFinder.Swing,
        marks: [Mark],
        frameRate: Double,
        aspect: CGFloat,
        configuration: Configuration = Configuration()
    ) -> Result<StrobePlan, Refusal> {
        guard frameRate >= configuration.minimumFrameRate else { return .failure(.frameRate) }
        // The hands at address; without them (an import whose pose missed them) the grip in the
        // still third of a second before the takeaway, as the swing's own checks do
        // (`SwingPreview.observations`): the grip is in the hands (seen on the simulator, 2 Dec 2026)
        let grips = marks.filter { $0.time >= swing.takeaway.time - 0.3 && $0.time <= swing.takeaway.time }.compactMap(\.grip)
        let addressGrip: CGPoint? = grips.count >= 3 ? CGPoint(
            x: grips.map(\.x).sorted()[grips.count / 2], y: grips.map(\.y).sorted()[grips.count / 2]
        ) : nil
        guard let hands = swing.addressHands ?? addressGrip else { return .failure(.noClubLength) }
        let scale = max(aspect, 0.01)
        func shown(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale, y: point.y) }
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            let p = shown(a), q = shown(b)
            return Double(hypot(p.x - q.x, p.y - q.y))
        }
        let length = distance(swing.address, hands)
        guard length > 0.01 else { return .failure(.noClubLength) }

        let end = swing.impact.time + configuration.after
        let inSwing = marks
            .filter { $0.time >= swing.takeaway.time && $0.time <= end && !ClubInFrame.isOnBorder($0.head) }
            .sorted { $0.time < $1.time }
        let seen = inSwing.filter(\.isSeen)

        // A mark far from both of its neighbours is a false one
        let limit = configuration.jumpLimit * length
        let kept = seen.indices.filter { index in
            let neighbours = [index - 1, index + 1].filter { seen.indices.contains($0) }
            guard !neighbours.isEmpty else { return true }
            return neighbours.contains { distance(seen[$0].head, seen[index].head) <= limit }
        }.map { seen[$0] }

        // Filled-in marks in a short hidden stretch of the downswing, between two seen ones: where a
        // stand-in may go
        var hidden: [Mark] = []
        for (before, after) in zip(kept, kept.dropFirst()) where after.time - before.time <= configuration.longestStampedGap {
            hidden += inSwing.filter { !$0.isSeen && $0.time > before.time && $0.time < after.time }
        }
        let walk = (kept + hidden).sorted { $0.time < $1.time }

        // Along the path, a copy (or a stand-in) each `spacing` club lengths
        var copies: [Copy] = []
        var stampMarks: [(index: Int, mark: Mark)] = []
        var last: CGPoint?
        for (index, mark) in walk.enumerated() where last.map({
            distance($0, mark.head) >= (mark.time < swing.top.time ? configuration.spacing : configuration.downswingSpacing) * length
        }) ?? true {
            if mark.isSeen {
                copies.append(Copy(
                    time: mark.time, head: mark.head, part: mark.time < swing.top.time ? .backswing : .downswing,
                    grip: mark.grip, confidence: mark.confidence, onBody: mark.onBody
                ))
            } else {
                stampMarks.append((index, mark))
            }
            last = mark.head
        }

        // The path's direction at a point of the walk, on screen (y up), from its neighbours
        func direction(at index: Int) -> Double {
            let a = walk[max(index - 1, 0)].head, b = walk[min(index + 1, walk.count - 1)].head
            return atan2(Double(-(b.y - a.y)), Double((b.x - a.x) * scale))
        }
        let stamps: [Stamp] = stampMarks.compactMap { item in
            let part: Part = item.mark.time < swing.top.time ? .backswing : .downswing
            let samePart = copies.filter { $0.part == part }
            guard let source = samePart.min(by: { abs($0.time - item.mark.time) < abs($1.time - item.mark.time) }),
                  let sourceIndex = walk.firstIndex(where: { $0.time == source.time }) else { return nil }
            var turn = direction(at: item.index) - direction(at: sourceIndex)
            turn = atan2(sin(turn), cos(turn))
            return Stamp(time: item.mark.time, part: part, head: item.mark.head, from: source, rotation: turn)
        }
        guard copies.count >= configuration.fewestCopies else { return .failure(.tooFew) }
        return .success(StrobePlan(
            copies: copies,
            stamps: stamps,
            backgroundTime: configuration.background == .finish
                ? swing.impact.time + configuration.finishAfter
                : max(0, swing.takeaway.time - 0.1),
            cropHalfHeight: configuration.cropShare * length,
            clubLength: length,
            handsHeight: hands.y
        ))
    }
}
