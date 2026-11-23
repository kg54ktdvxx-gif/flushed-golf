// MARK: - SwingLocator.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Finds roughly when the swings in a clip happen, from a sparse look at the club head, so that only
// those few seconds need analysing on every frame.
//
// `SwingFinder` needs the head on every frame or every second frame: at the 30 or so samples a
// second the app used to analyse, it finds no swing at all. Analysing a whole slow-motion clip on
// every frame works but took 120 s for a 25 s clip on an iPhone 17 Pro Max and drove it to a Serious
// thermal state (15 Nov 2026). Most of such a clip is the golfer walking up and standing over the
// ball.
//
// The locator does not need precision. A full swing is the only time the club head travels more
// than about the golfer's own height in a third of a second; a backswing, a waggle or walking in
// with the club covers a fraction of that. So it adds up how far the head travelled in each third
// of a second and reports the moments where that peaks, each as a window wide enough to hold the
// address before the swing and the follow-through after it.
//
// Travel is measured against the golfer, not the picture. Until 15 Nov 2026 the limit was 0.75 of
// the picture's height, set on five clips where the golfer stood 0.32–0.37 of the picture tall. On
// a two-camera range session the same day, with the phones further back (0.18–0.41), that limit
// found 71 of 91 real swings face on and 20 of 91 down the line: the swing was never analysed on
// every frame, so no path was drawn.
//
// The golfer's height is from the eyes to the ankles (`golferHeight(of:)`). The body pose's box is
// not used: it has a tenth of the picture added on every side, so a golfer half the size has a box
// two thirds the size.

import CoreGraphics
import Foundation

public struct SwingLocator: Sendable {
    // MARK: - Types

    /// One sparse club head position
    public struct Sample: Sendable, Equatable, Codable {
        public let time: TimeInterval
        /// Display space [0,1]
        public let position: CGPoint

        public init(time: TimeInterval, position: CGPoint) {
            self.time = time
            self.position = position
        }
    }

    /// A moment where the head's travel peaks
    public struct Candidate: Sendable, Equatable {
        /// End of the third of a second with the most travel; impact is within it or just before
        public let time: TimeInterval
        /// How far the head travelled in that stretch, frame heights
        public let travel: CGFloat
    }

    public struct Configuration: Sendable {
        /// Length of the stretch travel is added up over, seconds. A downswing and the first part of
        /// the follow-through fit in it.
        public var span: TimeInterval = 0.3
        /// Least travel in one `span` for a full swing, in golfer heights. On 121 moments from the
        /// two-camera session of 15 Nov 2026, at every 8th frame, the 91 real swings read 3.1 or
        /// more face on and 1.3 or more down the line; the other 30 moments read at most 1.2 face
        /// on and 1.0 down the line. The limit sits well under the lowest real swing, because a
        /// missed swing gets no path at all, while a moment let through by mistake only costs a
        /// few seconds of analysis.
        public var minTravel: CGFloat = 1.0
        /// The golfer's height, frame heights, when no body was seen on the first look: the middle
        /// of the five range clips of 15 Nov 2026 (0.32–0.37).
        public var assumedBodyHeight: CGFloat = 1.0 / 3.0
        /// A second moment counts only if its travel is at least this share of the strongest one's.
        /// On those five clips a practice swing reads 0.86 or more of the real one, and the busiest
        /// other moment (a waggle, walking in) 0.49 or less, although that is still up to 1.5 times
        /// the golfer's height: above the lowest real swing seen from further back. So the
        /// strongest moment is judged against the golfer, and any other against the strongest. The
        /// cost: in a clip with two real swings, one whose head was mostly lost on the first look
        /// can be dropped.
        public var minShareOfStrongest: CGFloat = 0.6
        /// A step between two samples further apart than this is not counted, seconds: the head was
        /// lost in between and a straight line across the gap says little.
        public var maxStep: TimeInterval = 0.25
        /// Peaks closer together than this are one swing, seconds
        public var minSeparation: TimeInterval = 1.5
        /// How long before the peak a window starts, seconds: the longest backswing and downswing,
        /// plus the stillness at address the swing finder looks for.
        public var lead: TimeInterval = 3.0
        /// How long after the peak a window ends, seconds: the follow-through to the finish, which
        /// the path is drawn for. It was 1.0 until 15 Nov 2026. From further back and down the
        /// line the first look can lose the head for the whole downswing, so the peak is the
        /// backswing, most of a second before impact (two driver swings of the two-camera session,
        /// peaks 0.8 s before the strike): a 1.0 s tail then ended the window 0.15 s after impact.
        public var tail: TimeInterval = 2.0
        /// At most this many swings are reported, the ones with the most travel
        public var maxSwings = 2

        public init() {}
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    // MARK: - Locating

    /// Moments where the head's travel peaks above `minTravel`, strongest first.
    /// - Parameters:
    ///   - aspect: Width / height of the displayed video.
    ///   - bodyHeight: The golfer's height in the picture, frame heights (`golferHeight(of:)`
    ///     on a handful of frames, then `bodyHeight(from:)`). Nil when no body was seen:
    ///     `assumedBodyHeight` is used.
    public func candidates(in samples: [Sample], aspect: CGFloat, bodyHeight: CGFloat? = nil) -> [Candidate] {
        let least = configuration.minTravel * (bodyHeight ?? configuration.assumedBodyHeight)
        let sorted = samples.sorted { $0.time < $1.time }
        guard sorted.count >= 3 else { return [] }

        // A median of three removes a single stray detection, which would otherwise read as a
        // jump there and a jump back
        let points = Self.medianOfThree(sorted.map(\.position))

        // Travel between neighbouring samples, then the running total over `span`
        var steps = [CGFloat](repeating: 0, count: sorted.count)
        for index in 1 ..< sorted.count where sorted[index].time - sorted[index - 1].time <= configuration.maxStep {
            let dx = (points[index].x - points[index - 1].x) * aspect
            let dy = points[index].y - points[index - 1].y
            steps[index] = (dx * dx + dy * dy).squareRoot()
        }
        var travel = [CGFloat](repeating: 0, count: sorted.count)
        var first = 0
        var total: CGFloat = 0
        for index in sorted.indices {
            total += steps[index]
            while sorted[index].time - sorted[first].time > configuration.span {
                first += 1
                total -= steps[first]
            }
            travel[index] = total
        }

        // Strongest peaks first, each claiming `minSeparation` either side
        var found: [Candidate] = []
        for index in sorted.indices.sorted(by: { travel[$0] > travel[$1] }) {
            guard travel[index] >= least else { break }
            if let strongest = found.first, travel[index] < configuration.minShareOfStrongest * strongest.travel { break }
            let time = sorted[index].time
            if found.contains(where: { abs($0.time - time) < configuration.minSeparation }) { continue }
            found.append(Candidate(time: time, travel: travel[index]))
        }
        return found
    }

    /// The stretches of the clip to analyse on every frame: one around each of the strongest
    /// `maxSwings` candidates, overlapping ones joined, in time order. Empty when no swing was seen.
    public func windows(
        in samples: [Sample],
        aspect: CGFloat,
        bodyHeight: CGFloat? = nil
    ) -> [ClosedRange<TimeInterval>] {
        let ranges = candidates(in: samples, aspect: aspect, bodyHeight: bodyHeight)
            .prefix(configuration.maxSwings)
            .map { ($0.time - configuration.lead) ... ($0.time + configuration.tail) }
            .sorted { $0.lowerBound < $1.lowerBound }
        var joined: [ClosedRange<TimeInterval>] = []
        for range in ranges {
            if let last = joined.last, range.lowerBound <= last.upperBound {
                joined[joined.count - 1] = last.lowerBound ... max(last.upperBound, range.upperBound)
            } else {
                joined.append(range)
            }
        }
        return joined
    }

    /// The golfer's height on one frame, frame heights: from the eyes to the ankles (the middle of
    /// the head points the pose is confident about to the middle of the ankles). Nil when either
    /// end was not found. Bent over the ball a golfer measures less than standing; the limits that
    /// use this were set on golfers at address and swinging.
    public static func golferHeight(of pose: FrameKeypoints, minConfidence: Float = 0.3) -> CGFloat? {
        func middle(_ joints: [KeypointIndex]) -> Float? {
            let found = joints
                .compactMap { $0.rawValue < pose.keypoints.count ? pose.keypoints[$0.rawValue] : nil }
                .filter { $0.confidence >= minConfidence }
            return found.isEmpty ? nil : found.map(\.y).reduce(0, +) / Float(found.count)
        }
        guard let head = middle([.nose, .leftEye, .rightEye, .leftEar, .rightEar]),
              let ankles = middle([.leftAnkle, .rightAnkle])
        else { return nil }
        return CGFloat(abs(ankles - head))
    }

    /// The golfer's height in the picture from `golferHeight(of:)` on a handful of frames: their
    /// median, so a frame where the pose lost the legs or caught someone walking past does not set
    /// the scale. Nil with fewer than three, or when the result is not a plausible figure (under a
    /// twentieth of the picture or taller than it).
    public static func bodyHeight(from heights: [CGFloat]) -> CGFloat? {
        let usable = heights.filter { $0.isFinite && $0 > 0 }.sorted()
        guard usable.count >= 3 else { return nil }
        let median = usable[usable.count / 2]
        return (0.05 ... 1.0).contains(median) ? median : nil
    }

    static func medianOfThree(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        func middle(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat) -> CGFloat { max(min(a, b), min(max(a, b), c)) }
        var result = points
        for index in 1 ..< points.count - 1 {
            result[index] = CGPoint(
                x: middle(points[index - 1].x, points[index].x, points[index + 1].x),
                y: middle(points[index - 1].y, points[index].y, points[index + 1].y)
            )
        }
        return result
    }
}
