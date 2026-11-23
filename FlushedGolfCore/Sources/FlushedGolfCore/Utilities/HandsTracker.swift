// MARK: - HandsTracker.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Which of the pose's two wrists are the hands on the club.
//
// Everything about the club that needs the hands took them as the middle of the two wrists the
// pose was confident of. Face on that is right: on the two-camera session of 15 Nov 2026 the
// wrists were more than a quarter of the golfer's height apart on 0.1% of a swing's frames. From
// behind it was 24.6%, and on 55 of 91 clips more than one frame in twenty: the lead arm is hidden
// by the body, and the pose puts that wrist on one spot near the hip for most of the swing, with
// a confidence of 0.5–0.8, sometimes above the real wrist's. The "hands" were then half way to
// that spot: 12% of the golfer's height off, jumping there and back from frame to frame. That
// moved the top of the backswing (read from the hands' height) by up to 100 ms between two runs
// of one clip, and fed the wrong hands to the club's reach and to the motion stage.
//
// The two hands hold one club, so two wrists that far apart cannot both be right. Which is right
// is settled by one path through the clip:
//   - a wrist cannot jump (the hands move at most `maxSpeed` golfer heights a second);
//   - the club detector's grip point, when it is sure of the club, is at the hands: with the
//     wrists agreeing it was within 0.15 golfer heights of their middle on 99.5% of frames, and
//     with them apart it was beside one of them on 98.4%;
//   - a frame where neither wrist fits may be skipped, at a cost (both wrists sit on the wrong
//     spot for a few frames now and then);
//   - of two wrists apart, the one that stays on one spot while the other moves is the less
//     likely: the misplaced wrist sat within 0.05 golfer heights of one spot for a median 89%
//     of a clip's disputed frames. Without this the path could be drawn onto it for a stretch
//     the detector does not witness, when the pose is the surer of the wrong wrist.
// Checked by hiding the grip for a stretch and comparing the chosen hands with it: around the top
// from behind the raw middle was more than 0.15 golfer heights from the hidden grip on 10.5% of
// frames, the tracked hands on 1.3%; face on 1.3% and 1.2%. Through the downswing from behind:
// 2.7% and 1.1%.
//
// A frame left with one wrist gets the other placed beside it, by the offset between the two on
// the nearest frames that have both, so the hands' middle does not step sideways by half a
// hand's width each time one wrist drops out.

import CoreGraphics
import Foundation

public struct HandsTracker: Sendable {
    // MARK: - Types

    /// What the pose and the club detector said on one analysed frame
    public struct Frame: Sendable {
        public var index: Int
        public var time: TimeInterval
        /// Display space [0,1]
        public var left: CGPoint?
        public var leftConfidence: Float
        public var right: CGPoint?
        public var rightConfidence: Float
        /// The club detector's grip point on a frame where it is sure of the club; nil otherwise
        public var grip: CGPoint?

        public init(
            index: Int, time: TimeInterval, left: CGPoint?, leftConfidence: Float, right: CGPoint?, rightConfidence: Float, grip: CGPoint? = nil
        ) {
            self.index = index
            self.time = time
            self.left = left
            self.leftConfidence = leftConfidence
            self.right = right
            self.rightConfidence = rightConfidence
            self.grip = grip
        }
    }

    /// The wrists that are the hands on one frame. A wrist that was not is nil with confidence 0.
    public struct Wrists: Sendable, Equatable {
        public var left: CGPoint?
        public var leftConfidence: Float
        public var right: CGPoint?
        public var rightConfidence: Float

        public static let none = Wrists(left: nil, leftConfidence: 0, right: nil, rightConfidence: 0)

        /// The middle of the wrists that are there
        public var middle: CGPoint? {
            switch (left, right) {
            case let (left?, right?): CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
            case let (left?, nil): left
            case let (nil, right?): right
            case (nil, nil): nil
            }
        }
    }

    public struct Summary: Sendable, Equatable, Codable {
        /// Frames with at least one wrist the pose was confident of
        public var frames = 0
        /// Of those, frames whose two wrists were too far apart to both be the hands
        public var apart = 0
        /// Wrists dropped: on a frame with the two apart, or with the only wrist off the path
        public var dropped = 0
        /// Frames left with no hands although the pose gave a wrist
        public var skipped = 0
        /// Wrists placed beside the one that was kept
        public var placed = 0
    }

    public struct Configuration: Sendable {
        /// A wrist below this confidence is not looked at
        public var minWristConfidence: Float = 0.3
        /// Two wrists this close are both the hands, golfer heights. Face on they were under 0.11
        /// apart on 99% of frames and over 0.2 on 0.3%.
        public var agree: CGFloat = 0.2
        /// The fastest the hands move in the picture, golfer heights a second
        public var maxSpeed: Double = 10
        /// Movement between two frames that costs nothing whatever the time between them, golfer heights
        public var slack: Double = 0.03
        /// Cost of a jump, per golfer height beyond what the hands could have moved
        public var jumpWeight: Double = 10
        /// The detector's grip point counts for a wrist within this of it, golfer heights
        public var gripNear: Double = 0.12
        /// Cost of a wrist away from the grip, per golfer height beyond `gripNear`, and its ceiling
        public var gripWeight: Double = 10
        public var gripCeiling: Double = 3
        /// Cost of a frame left without hands
        public var skipCost: Double = 0.25
        /// The path may pass over frames for at most this long
        public var maxSkip: TimeInterval = 0.25
        /// A lone wrist's partner is placed from frames with both no further away than this
        public var placeWithin: TimeInterval = 0.3
        /// A wrist is still while within this of where it is, golfer heights, over the frames
        /// this long either side
        public var stillWithin: Double = 0.03
        public var stillWindow: TimeInterval = 0.25
        /// Cost for the stiller of two wrists apart, per unit of the difference between the
        /// shares of that time each spends still. At 0.6 the real wrist lost at the top of the
        /// backswing, where the hands are still too.
        public var stillWeight: Double = 0.2

        public init() {}
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    // MARK: - Tracking

    private enum Kind { case both, left, right }

    private struct Candidate {
        let kind: Kind
        let point: CGPoint
        let cost: Double
    }

    /// The hands on every frame, by frame index.
    ///
    /// - Parameters:
    ///   - frames: Every analysed frame, any order
    ///   - aspect: Width / height of the displayed video
    ///   - golferHeight: The golfer's height in the picture, frame heights
    public func track(_ frames: [Frame], aspect: CGFloat, golferHeight: CGFloat) -> (wrists: [Int: Wrists], summary: Summary) {
        var summary = Summary()
        guard golferHeight > 0, aspect > 0 else {
            return (Dictionary(frames.map { ($0.index, raw($0)) }, uniquingKeysWith: { first, _ in first }), summary)
        }
        let sorted = frames.sorted { $0.time < $1.time }
        func apart(_ a: CGPoint, _ b: CGPoint) -> Double {
            Double(hypot((a.x - b.x) * aspect, a.y - b.y) / golferHeight)
        }
        let floor = configuration.minWristConfidence

        // How much of the time around each frame each wrist stays where it is
        func stillShares(_ wrist: (Frame) -> CGPoint?) -> [Double] {
            let points = sorted.map(wrist)
            var shares = [Double](repeating: 0, count: sorted.count)
            var first = 0
            var last = 0
            for index in sorted.indices {
                guard let here = points[index] else { continue }
                while sorted[index].time - sorted[first].time > configuration.stillWindow { first += 1 }
                last = max(last, index)
                while last + 1 < sorted.count, sorted[last + 1].time - sorted[index].time <= configuration.stillWindow { last += 1 }
                var seen = 0
                var still = 0
                for other in first ... last {
                    guard let there = points[other] else { continue }
                    seen += 1
                    if apart(here, there) <= configuration.stillWithin { still += 1 }
                }
                shares[index] = seen > 0 ? Double(still) / Double(seen) : 0
            }
            return shares
        }
        let leftStill = stillShares { $0.leftConfidence >= floor ? $0.left : nil }
        let rightStill = stillShares { $0.rightConfidence >= floor ? $0.right : nil }

        // What each frame offers
        let offers: [[Candidate]] = sorted.indices.map { index in
            let frame = sorted[index]
            let left = frame.leftConfidence >= floor ? frame.left : nil
            let right = frame.rightConfidence >= floor ? frame.right : nil
            var found: [(Kind, CGPoint, Float)] = []
            if let left, let right, apart(left, right) <= Double(configuration.agree) {
                found.append((.both, CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2), (frame.leftConfidence + frame.rightConfidence) / 2))
            } else {
                if let left { found.append((.left, left, frame.leftConfidence)) }
                if let right { found.append((.right, right, frame.rightConfidence)) }
                if left != nil, right != nil { summary.apart += 1 }
            }
            let disputed = found.count == 2
            return found.map { kind, point, confidence in
                var cost = 0.05 + 0.2 * Double(1 - confidence)
                if disputed {
                    let stiller = kind == .left ? leftStill[index] - rightStill[index] : rightStill[index] - leftStill[index]
                    cost += configuration.stillWeight * max(0, stiller)
                }
                if let grip = frame.grip {
                    cost += min(configuration.gripCeiling, configuration.gripWeight * max(0, apart(point, grip) - configuration.gripNear))
                }
                return Candidate(kind: kind, point: point, cost: cost)
            }
        }
        let live = offers.indices.filter { !offers[$0].isEmpty }
        summary.frames = live.count

        // The cheapest path: for each offer, the best way to arrive at it
        var cost: [[Double]] = []
        var back: [[(frame: Int, offer: Int)?]] = []
        cost.reserveCapacity(live.count)
        back.reserveCapacity(live.count)
        for (place, index) in live.enumerated() {
            var costs: [Double] = []
            var backs: [(frame: Int, offer: Int)?] = []
            for offer in offers[index] {
                // Starting here, with everything before passed over
                var best = configuration.skipCost * Double(place)
                var from: (frame: Int, offer: Int)?
                var earlier = place - 1
                while earlier >= 0 {
                    let gap = sorted[index].time - sorted[live[earlier]].time
                    if gap > configuration.maxSkip, earlier < place - 1 { break }
                    for (number, previous) in offers[live[earlier]].enumerated() {
                        let jump = max(0, apart(offer.point, previous.point) - configuration.maxSpeed * gap - configuration.slack)
                        let total = cost[earlier][number] + configuration.skipCost * Double(place - earlier - 1) + configuration.jumpWeight * jump
                        if total < best {
                            best = total
                            from = (earlier, number)
                        }
                    }
                    earlier -= 1
                }
                costs.append(best + offer.cost)
                backs.append(from)
            }
            cost.append(costs)
            back.append(backs)
        }

        var chosen: [Int: Candidate] = [:]
        if let last = live.indices.last {
            var end: (frame: Int, offer: Int)?
            var least = Double.infinity
            for place in max(0, last - 60) ... last {
                for number in cost[place].indices {
                    let total = cost[place][number] + configuration.skipCost * Double(last - place)
                    if total < least {
                        least = total
                        end = (place, number)
                    }
                }
            }
            while let here = end {
                chosen[live[here.frame]] = offers[live[here.frame]][here.offer]
                end = back[here.frame][here.offer]
            }
        }

        // The wrists the path kept
        var kept: [Wrists] = sorted.indices.map { index in
            let frame = sorted[index]
            guard let choice = chosen[index] else {
                if !offers[index].isEmpty {
                    summary.skipped += 1
                    summary.dropped += (frame.leftConfidence >= floor && frame.left != nil ? 1 : 0) + (frame.rightConfidence >= floor && frame.right != nil ? 1 : 0)
                }
                return .none
            }
            let hadBoth = frame.leftConfidence >= floor && frame.left != nil && frame.rightConfidence >= floor && frame.right != nil
            switch choice.kind {
            case .both:
                return Wrists(left: frame.left, leftConfidence: frame.leftConfidence, right: frame.right, rightConfidence: frame.rightConfidence)
            case .left:
                if hadBoth { summary.dropped += 1 }
                return Wrists(left: frame.left, leftConfidence: frame.leftConfidence, right: nil, rightConfidence: 0)
            case .right:
                if hadBoth { summary.dropped += 1 }
                return Wrists(left: nil, leftConfidence: 0, right: frame.right, rightConfidence: frame.rightConfidence)
            }
        }

        // A lone wrist's partner, from the offset between the two on the nearest frames with both
        let pairs = sorted.indices.filter { kept[$0].left != nil && kept[$0].right != nil }
        func offset(_ index: Int, fromLeft: Bool) -> CGVector? {
            guard let left = kept[index].left, let right = kept[index].right else { return nil }
            return fromLeft ? CGVector(dx: right.x - left.x, dy: right.y - left.y) : CGVector(dx: left.x - right.x, dy: left.y - right.y)
        }
        var cursor = 0
        for index in sorted.indices {
            let wrists = kept[index]
            guard (wrists.left == nil) != (wrists.right == nil) else { continue }
            while cursor < pairs.count, pairs[cursor] < index { cursor += 1 }
            let time = sorted[index].time
            let before = cursor > 0 ? pairs[cursor - 1] : nil
            let after = cursor < pairs.count ? pairs[cursor] : nil
            let near = [before, after].compactMap(\.self).filter { abs(sorted[$0].time - time) <= configuration.placeWithin }
            guard let first = near.first else { continue }
            let fromLeft = wrists.left != nil
            guard var move = offset(first, fromLeft: fromLeft) else { continue }
            if near.count == 2, let other = offset(near[1], fromLeft: fromLeft), sorted[near[1]].time > sorted[first].time {
                let share = CGFloat((time - sorted[first].time) / (sorted[near[1]].time - sorted[first].time))
                move = CGVector(dx: move.dx + (other.dx - move.dx) * share, dy: move.dy + (other.dy - move.dy) * share)
            }
            if let left = wrists.left {
                kept[index].right = CGPoint(x: left.x + move.dx, y: left.y + move.dy)
                kept[index].rightConfidence = floor
            } else if let right = wrists.right {
                kept[index].left = CGPoint(x: right.x + move.dx, y: right.y + move.dy)
                kept[index].leftConfidence = floor
            }
            summary.placed += 1
        }

        var result: [Int: Wrists] = [:]
        for index in sorted.indices { result[sorted[index].index] = kept[index] }
        return (result, summary)
    }

    /// The wrists as the pose gave them, for when there is nothing to measure against
    private func raw(_ frame: Frame) -> Wrists {
        Wrists(left: frame.left, leftConfidence: frame.leftConfidence, right: frame.right, rightConfidence: frame.rightConfidence)
    }
}

// MARK: - Frames between tracked ones

public extension HandsTracker {
    /// The tracked hands, with every other frame given wrists on the line between the tracked
    /// frames before and after it, when those are no more than `within` seconds apart and both
    /// have that wrist. A wrist read this way has the lower of its two confidences.
    static func filled(
        _ tracked: [Int: Wrists], measured: [(index: Int, time: TimeInterval)], frames: [(index: Int, time: TimeInterval)], within: TimeInterval
    ) -> [Int: Wrists] {
        let known = measured.sorted { $0.time < $1.time }
        guard known.count >= 2 else { return tracked }
        var result = tracked
        var next = 0
        for frame in frames.sorted(by: { $0.time < $1.time }) where tracked[frame.index] == nil {
            while next < known.count, known[next].time < frame.time { next += 1 }
            guard next > 0, next < known.count else { continue }
            let before = known[next - 1], after = known[next]
            guard after.time > before.time, after.time - before.time <= within,
                  let first = tracked[before.index], let second = tracked[after.index]
            else { continue }
            let share = CGFloat((frame.time - before.time) / (after.time - before.time))
            func between(_ a: CGPoint?, _ b: CGPoint?) -> CGPoint? {
                guard let a, let b else { return nil }
                return CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
            }
            let left = between(first.left, second.left)
            let right = between(first.right, second.right)
            result[frame.index] = Wrists(
                left: left, leftConfidence: left == nil ? 0 : min(first.leftConfidence, second.leftConfidence),
                right: right, rightConfidence: right == nil ? 0 : min(first.rightConfidence, second.rightConfidence)
            )
        }
        return result
    }
}

// MARK: - Club-trail observations

public extension HandsTracker {
    /// The detector's grip point counts as a witness when its head is at least this sure
    static let sureGrip: Float = 0.5

    /// The observations with their wrists replaced by the hands, tracked over the observations'
    /// own frames. For saved inputs (`--replay-trails`) and tests; the pipeline tracks over every
    /// analysed frame, the ones without a club head among them.
    func cleaned(
        _ observations: [ClubTrailPostProcessor.Observation], aspect: CGFloat, golferHeight: CGFloat?
    ) -> [ClubTrailPostProcessor.Observation] {
        guard let golferHeight else { return observations }
        let frames = observations.map { observation in
            Frame(
                index: observation.frameIndex, time: observation.timestamp,
                left: observation.leftWrist, leftConfidence: observation.leftWristConfidence,
                right: observation.rightWrist, rightConfidence: observation.rightWristConfidence,
                grip: observation.source == .yolo && observation.confidence >= Self.sureGrip ? observation.gripCenter : nil
            )
        }
        let hands = track(frames, aspect: aspect, golferHeight: golferHeight).wrists
        return observations.map { observation in
            guard let wrists = hands[observation.frameIndex] else { return observation }
            return ClubTrailPostProcessor.Observation(
                frameIndex: observation.frameIndex, timestamp: observation.timestamp, position: observation.position,
                confidence: observation.confidence, source: observation.source, headBox: observation.headBox,
                gripCenter: observation.gripCenter,
                leftWrist: wrists.left, leftWristConfidence: wrists.leftConfidence,
                rightWrist: wrists.right, rightWristConfidence: wrists.rightConfidence,
                shoulderMidX: observation.shoulderMidX, phase: observation.phase,
                heldByMotionPath: observation.heldByMotionPath, seenAtRest: observation.seenAtRest
            )
        }
    }
}
