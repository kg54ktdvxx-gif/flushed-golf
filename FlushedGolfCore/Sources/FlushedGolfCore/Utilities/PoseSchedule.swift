// MARK: - PoseSchedule.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Which analysed frames the body pose is run on, and the pose on the frames between.
//
// On a phone the pose and the club detector queue for the same chip: on an iPhone 17 Pro Max a
// frame with both waited 8.3 ms, a frame with the club detector alone 4.5 ms (16 Nov 2026). The
// club detector is wanted on every frame of a fast club. The body is not: it moves a few pixels
// in a frame, and what the club code takes from it (the hands) is steady enough to be read
// between two poses a sixtieth of a second apart. A straight line between them is off by the
// bend of the hands' path over that time: at the downswing's sharpest about 0.006 of the
// golfer's height, two or three pixels.
//
// So the pose runs no more often than every `movingInterval`, and no more often than every
// `settledInterval` once the hands have been still for `settleTime` (standing at address; the
// pause at the top of the backswing is shorter than that, and the top is read from the hands
// there). Every analysed frame without a pose is then given one drawn between its neighbours,
// marked as not measured, so nothing after the main pass meets a frame without a body.

import CoreGraphics
import Foundation

public struct PoseSchedule: Sendable {
    public struct Configuration: Sendable {
        /// The pose is not run more often than this while the hands move, seconds (four frames at 240 a second)
        public var movingInterval: TimeInterval = 1.0 / 60
        /// nor more often than this once they have been still
        public var settledInterval: TimeInterval = 4.0 / 60
        /// Still this long before the longer interval applies
        public var settleTime: TimeInterval = 0.3
        /// The hands are still while they stay within this, frame heights
        public var settledTravel: CGFloat = 0.006
        /// A pose is drawn between two measured ones no further apart than this, seconds
        public var maxFill: TimeInterval = 0.15

        public init() {}
    }

    public let configuration: Configuration
    private var lastRun: TimeInterval?
    private var recent: [(time: TimeInterval, hands: CGPoint)] = []

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Whether the hands have stayed in one place for `settleTime`
    public var isSettled: Bool {
        guard let first = recent.first, let last = recent.last, last.time - first.time >= configuration.settleTime else { return false }
        return recent.allSatisfy { hypot($0.hands.x - last.hands.x, $0.hands.y - last.hands.y) <= configuration.settledTravel }
    }

    /// Whether the pose should be run on a frame at `time`
    public func isDue(at time: TimeInterval) -> Bool {
        guard let lastRun, time >= lastRun else { return true }
        let interval = isSettled ? configuration.settledInterval : configuration.movingInterval
        // A tenth of a frame's slack at 240 a second, so the fourth frame is not missed by rounding
        return time - lastRun >= interval - 0.0005
    }

    /// The pose was run on a frame at `time`; `hands` is the middle of the wrists it found
    public mutating func ran(at time: TimeInterval, hands: CGPoint?) {
        lastRun = time
        guard let hands else {
            // No hands to judge by: not settled until they have been seen still again
            recent.removeAll()
            return
        }
        recent.append((time, hands))
        // Keep what the settled test looks at, and a little more so it has `settleTime` to span
        while let first = recent.first, recent.count > 2, time - first.time > configuration.settleTime + configuration.settledInterval * 1.5 {
            recent.removeFirst()
        }
    }

    // MARK: - Filling

    /// Gives every frame without a pose one drawn between the nearest measured poses before and
    /// after it, when those are no more than `maxFill` apart. Returns how many were filled.
    @discardableResult
    public func fill(_ frames: inout [Int: FrameData]) -> Int {
        let order = frames.keys.sorted()
        let measured = order.filter { frames[$0]?.pose != nil }
        guard measured.count >= 2 else { return 0 }
        var filled = 0
        var next = 0
        for index in order {
            guard let frame = frames[index], frame.pose == nil else { continue }
            while next < measured.count, measured[next] < index { next += 1 }
            guard next > 0, next < measured.count,
                  let before = frames[measured[next - 1]]?.pose, let after = frames[measured[next]]?.pose,
                  let earlier = frames[measured[next - 1]]?.timestamp, let later = frames[measured[next]]?.timestamp,
                  later > earlier, later - earlier <= configuration.maxFill
            else { continue }
            let share = Float((frame.timestamp - earlier) / (later - earlier))
            guard let pose = Self.between(before, after, share: share, frame: frame) else { continue }
            frames[index]?.pose = pose
            filled += 1
        }
        return filled
    }

    /// A pose `share` of the way from one to another: each joint on the line between its two
    /// places, with the lower of its two confidences. Marked smoothed: it was not measured.
    static func between(_ before: FrameKeypoints, _ after: FrameKeypoints, share: Float, frame: FrameData) -> FrameKeypoints? {
        guard before.keypoints.count == after.keypoints.count, !before.keypoints.isEmpty else { return nil }
        let keypoints = zip(before.keypoints, after.keypoints).map { first, second in
            Keypoint2D(position: first.position + (second.position - first.position) * share, confidence: min(first.confidence, second.confidence))
        }
        func mix(_ first: Float, _ second: Float) -> Float { first + (second - first) * share }
        return FrameKeypoints(
            frameId: frame.id,
            frameIndex: frame.frameIndex,
            timestamp: frame.timestamp,
            keypoints: keypoints,
            boundingBox: NormalizedRect(
                x: mix(before.boundingBox.x, after.boundingBox.x), y: mix(before.boundingBox.y, after.boundingBox.y),
                width: mix(before.boundingBox.width, after.boundingBox.width), height: mix(before.boundingBox.height, after.boundingBox.height)
            ),
            isSmoothed: true
        )
    }
}
