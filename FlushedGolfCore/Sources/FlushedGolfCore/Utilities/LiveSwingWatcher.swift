// MARK: - LiveSwingWatcher.swift

// FlushedGolf - Decides, from the body in each live frame, when a swing has been made.
//
// This is the decision the camera acts on while filming: save what was just filmed, or don't.
// It can also be run over a video of a real swing, which is how it is tested
// (`LiveSwingReplayTests`, on the 18 swings the owner filmed at the range on 17 Nov 2026).
//
// How it decides (20 Nov 2026). The camera keeps the last few seconds as it goes, so nothing has
// to be noticed early. The watcher waits for the one thing only a swing does, in order:
//
//   1. the hands low and quiet (address),
//   2. the hands high (the top of the backswing),
//   3. the hands low again within 0.8 s (the downswing: this is about impact),
//   4. the hands high again within 1.2 s (the follow-through).
//
// At step 3 it says "swing", and recording begins from a little over a second before the hands left address.
// If step 4 doesn't come, it says "not a swing" and the recording is thrown away. Otherwise the
// recording ends a fixed time after impact.
//
// Heights are measured in the golfer's own size: 0 at the hips, 1 at the shoulders. On the range
// clips the golfer stood about a fifth of the picture tall, and the trigger this replaced measured
// in fractions of the picture as if the golfer filled it: it missed 4 of the 18 swings, noticed
// the rest near the top of the backswing, and never saw a finish.

import CoreGraphics
import Foundation
import Vision

// MARK: - LivePose

/// The few points of the body the watcher follows, in display space (0 to 1, origin top left, y down)
@available(iOS 18, macOS 15, *)
public struct LivePose: Sendable, Equatable {
    /// The wrists that were seen clearly: one or two
    public var wrists: [CGPoint]
    /// Height of the middle of the shoulders
    public var shoulderY: CGFloat
    /// Height of the middle of the hips
    public var hipY: CGFloat

    public init(wrists: [CGPoint], shoulderY: CGFloat, hipY: CGFloat) {
        self.wrists = wrists
        self.shoulderY = shoulderY
        self.hipY = hipY
    }

    /// From Vision's body pose, or nil unless both shoulders, both hips and a wrist are seen
    /// clearly. Vision's points have their origin at the bottom left of the upright picture; these
    /// have it at the top left, like the rest of the app.
    public init?(_ observation: VNHumanBodyPoseObservation, minimumConfidence: Float = 0.3) {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        func seen(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
            guard let point = points[name], point.confidence > minimumConfidence else { return nil }
            return CGPoint(x: point.location.x, y: 1 - point.location.y)
        }
        guard let leftShoulder = seen(.leftShoulder), let rightShoulder = seen(.rightShoulder),
              let leftHip = seen(.leftHip), let rightHip = seen(.rightHip) else { return nil }
        let wrists = [seen(.rightWrist), seen(.leftWrist)].compactMap(\.self)
        guard !wrists.isEmpty else { return nil }
        self.init(wrists: wrists, shoulderY: (leftShoulder.y + rightShoulder.y) / 2, hipY: (leftHip.y + rightHip.y) / 2)
    }
}

// MARK: - LiveSwingWatcher

@available(iOS 18, macOS 15, *)
public struct LiveSwingWatcher: Sendable {
    public struct Configuration: Sendable {
        /// Hands at least this high are "high": the top of the backswing, the follow-through.
        /// 0 is hip height, 1 is shoulder height. On the range clips the top measured 1.1 to 1.6.
        public var high: CGFloat = 0.85
        /// The follow-through counts from a little lower: it is only there to confirm the swing
        public var followThrough: CGFloat = 0.8
        /// Hands at most this high are "low": address, impact. Address measured −0.1 to −0.45.
        public var low: CGFloat = 0.3
        /// Quiet at address: the hands move slower than this many body lengths (hips to shoulders)
        /// a second. A waggle is allowed; a hand passing through at speed is not.
        public var quietSpeed: CGFloat = 2.5
        /// How long the hands must be low and quiet to count as address, seconds
        public var addressTime: TimeInterval = 0.2
        /// Longest from leaving address to the top, seconds. Slow, deliberate backswings fit.
        public var longestBackswing: TimeInterval = 3
        /// Longest from the top to low again, seconds. A full downswing takes about a quarter of
        /// one; a gentle practice swing with no ball takes longer, and is wanted too. A rehearsal
        /// in slow motion is not. (The range clips give the same answer anywhere from 0.5 to 1.2.)
        public var longestDownswing: TimeInterval = 0.8
        /// Looks at the top closer together than this are one visit to the top, seconds
        public var topGap: TimeInterval = 0.5
        /// How long after the downswing the follow-through may take to show, seconds (0.18 to
        /// 0.43 on the range clips; longer for a gentle swing)
        public var followThroughWindow: TimeInterval = 1.2
        /// The earliest the follow-through can count after the downswing, seconds. On the range
        /// clips the hands took 0.18 to 0.43 s to come up the other side.
        public var followThroughDelay: TimeInterval = 0.12
        /// The hands must be seen high at least this many times before the downswing counts. The
        /// tracking sometimes puts a hand in the wrong place for a frame; a real top lasts for
        /// many (5 to 27 looks on the range clips).
        public var looksAtTheTop = 3
        /// Shortest from leaving address to the hands being high, seconds (0.58 or more on the
        /// range clips). Hands that are high at once were lifted, not swung.
        public var shortestBackswing: TimeInterval = 0.3
        /// The file starts this long before the hands left address, seconds
        public var leadIn: TimeInterval = 1.2
        /// The file ends this long after the downswing was seen (about impact), seconds
        public var tail: TimeInterval = 1.6
        /// Width over height of the picture the points are measured in (an upright phone)
        public var aspect: CGFloat = 9.0 / 16.0

        public init() {}
    }

    public enum Event: Sendable, Equatable {
        case nothing
        /// The downswing has been seen: start the file, from `from` (a second before the hands
        /// left address) or as near to it as was kept.
        case started(from: TimeInterval)
        /// The follow-through came: it was a swing. Tell the golfer.
        case confirmed
        /// No follow-through: throw the file away
        case cancelled
        /// The tail has run: finish the file
        case finished
    }

    private enum Phase: Equatable {
        case watching
        case confirming(trigger: TimeInterval)
        case recording(trigger: TimeInterval)
    }

    public let configuration: Configuration
    private var phase = Phase.watching

    /// Recent sizes of the body (hips to shoulders), for a steady scale
    private var bodySizes: [CGFloat] = []
    private var bodySize: CGFloat?
    private var looksTooSmall = 0

    private var lowSince: TimeInterval?
    /// The last moment the hands were at address
    private var addressUntil: TimeInterval?
    private var lastHigh: TimeInterval?
    private var looksHigh = 0
    private var previous: (time: TimeInterval, height: CGFloat, across: CGFloat)?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// True from the downswing until the file is finished or thrown away
    public var isRecording: Bool { phase != .watching }

    /// The golfer is standing to the ball: hands low and quiet
    public var isInAddress: Bool { addressStability >= configuration.addressTime }

    /// How long the hands have been low and quiet, seconds (as of the last frame)
    public private(set) var addressStability: TimeInterval = 0

    public var requiredAddressStability: TimeInterval { configuration.addressTime }

    /// The hands' height at the last look that measured them (0 hips, 1 shoulders), for the log
    public private(set) var lastHandsHeight: CGFloat?

    /// A frame was looked at. Pass the pose when one was found, nil when not: time still passes,
    /// so a recording ends on time even if the golfer leaves the picture.
    public mutating func frame(pose: LivePose?, timestamp: TimeInterval) -> Event {
        // Time limits first: they hold whether or not a body is seen
        switch phase {
        case let .confirming(trigger) where timestamp - trigger > configuration.followThroughWindow:
            reset()
            return .cancelled
        case let .recording(trigger) where timestamp - trigger >= configuration.tail:
            reset()
            return .finished
        default:
            break
        }

        guard let hands = measure(pose, at: timestamp) else { return .nothing }

        switch phase {
        case let .confirming(trigger):
            if hands.height >= configuration.followThrough, timestamp - trigger >= configuration.followThroughDelay {
                phase = .recording(trigger: trigger)
                return .confirmed
            }
            return .nothing

        case .recording:
            return .nothing

        case .watching:
            // 1. Address: low and quiet for a moment
            if hands.height <= configuration.low, hands.speed < configuration.quietSpeed {
                let since = lowSince ?? timestamp
                lowSince = since
                addressStability = timestamp - since
                if addressStability >= configuration.addressTime { addressUntil = timestamp }
            } else {
                lowSince = nil
                addressStability = 0
            }
            // 2. The top: high, not long after address
            if hands.height >= configuration.high, let address = addressUntil,
               timestamp - address <= configuration.longestBackswing,
               timestamp - address >= configuration.shortestBackswing {
                // Looks close together are one visit to the top
                if let high = lastHigh, timestamp - high <= configuration.topGap {
                    looksHigh += 1
                } else {
                    looksHigh = 1
                }
                lastHigh = timestamp
            }
            // 3. The downswing: low again, soon after being high
            if let high = lastHigh, timestamp > high, hands.height <= configuration.low,
               timestamp - high <= configuration.longestDownswing, looksHigh >= configuration.looksAtTheTop {
                let from = (addressUntil ?? high) - configuration.leadIn
                phase = .confirming(trigger: timestamp)
                lowSince = nil
                addressStability = 0
                addressUntil = nil
                lastHigh = nil
                looksHigh = 0
                return .started(from: from)
            }
            return .nothing
        }
    }

    /// The hands' height in body lengths above the hips, and how fast they are moving
    private mutating func measure(_ pose: LivePose?, at timestamp: TimeInterval) -> (height: CGFloat, speed: CGFloat)? {
        guard let pose else { return nil }
        let size = pose.hipY - pose.shoulderY
        if let known = bodySize, size < 0.5 * known {
            // Bent right over (teeing a ball, picking one up): not a swing, and the tracking jumps
            // about. Such looks don't change the golfer's size either, unless they go on so long
            // (three seconds) that the size itself must have been wrong.
            previous = nil
            looksTooSmall += 1
            if looksTooSmall > 180, size > 0.01 {
                bodySizes = [size]
                bodySize = size
                looksTooSmall = 0
            }
            return nil
        }
        looksTooSmall = 0
        guard size > 0.01 else { return nil }
        bodySizes.append(size)
        if bodySizes.count > 60 { bodySizes.removeFirst() }
        let bodySize = bodySizes.sorted()[bodySizes.count / 2]
        self.bodySize = bodySize
        let count = CGFloat(pose.wrists.count)
        let height = pose.wrists.reduce(0) { $0 + (pose.hipY - $1.y) } / count / bodySize
        let across = pose.wrists.reduce(0) { $0 + $1.x } / count * configuration.aspect / bodySize
        var speed: CGFloat = 0
        if let previous, timestamp > previous.time {
            let moved = ((height - previous.height) * (height - previous.height) + (across - previous.across) * (across - previous.across)).squareRoot()
            speed = moved / CGFloat(timestamp - previous.time)
        }
        previous = (timestamp, height, across)
        lastHandsHeight = height
        return (height, speed)
    }

    /// Forget the swing in progress and look for the next address. The body's size is kept.
    public mutating func reset() {
        phase = .watching
        lowSince = nil
        addressStability = 0
        addressUntil = nil
        lastHigh = nil
        looksHigh = 0
        previous = nil
    }
}

// MARK: - LiveSwingTrack

/// The looks at one swing, saved as text: what the pose check found in each. The replay of the
/// range clips writes these (`LiveSwingReplayTests`), so the watcher can be tried on real swings in
/// a moment, and so filming can be run in the simulator, where the pose check itself can't run.
@available(iOS 18, macOS 15, *)
public enum LiveSwingTrack {
    public typealias Look = (time: TimeInterval, pose: LivePose?)

    /// One look as a line: the time, how many wrists were seen, the two wrists (zeros for one not
    /// seen), then the heights of the shoulders and the hips. A look that found no body is the
    /// time alone.
    public static func line(time: TimeInterval, pose: LivePose?) -> String {
        guard let pose else { return String(format: "%.4f", time) }
        let first = pose.wrists.first ?? .zero
        let second = pose.wrists.count > 1 ? pose.wrists[1] : .zero
        return String(
            format: "%.4f,%d,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f",
            time, pose.wrists.count, first.x, first.y, second.x, second.y, pose.shoulderY, pose.hipY
        )
    }

    public static func looks(from text: String) -> [Look] {
        text.split(separator: "\n").compactMap { row -> Look? in
            let values = row.split(separator: ",").compactMap { Double($0) }
            guard let time = values.first else { return nil }
            guard values.count == 8 else { return (time, nil) }
            var wrists = [CGPoint(x: values[2], y: values[3])]
            if values[1] > 1 { wrists.append(CGPoint(x: values[4], y: values[5])) }
            return (time, LivePose(wrists: wrists, shoulderY: values[6], hipY: values[7]))
        }
    }

    /// The look nearest `time`, if one is within a hundredth of a second
    public static func look(at time: TimeInterval, in looks: [Look]) -> Look? {
        var low = 0
        var high = looks.count
        while low < high {
            let middle = (low + high) / 2
            if looks[middle].time < time { low = middle + 1 } else { high = middle }
        }
        let candidates = [low - 1, low].filter { looks.indices.contains($0) }
        guard let nearest = candidates.min(by: { abs(looks[$0].time - time) < abs(looks[$1].time - time) }),
              abs(looks[nearest].time - time) <= 0.01 else { return nil }
        return looks[nearest]
    }
}

// MARK: - GolferSight

/// Whether the camera has lost sight of the golfer: no body in any look for a few seconds.
/// A session that waits for a swing it cannot see should say so.
@available(iOS 18, macOS 15, *)
public struct GolferSight: Sendable {
    /// How long with no body in the picture before the golfer counts as out of sight, seconds
    public var patience: TimeInterval

    public private(set) var isOutOfSight = false
    private var lastSeen: TimeInterval?
    private var firstLook: TimeInterval?

    public init(patience: TimeInterval = 5) {
        self.patience = patience
    }

    /// One look. Returns the new answer when it changes, nil when it stays as it was.
    public mutating func look(sawBody: Bool, at time: TimeInterval) -> Bool? {
        if firstLook == nil { firstLook = time }
        if sawBody {
            lastSeen = time
            guard isOutOfSight else { return nil }
            isOutOfSight = false
            return false
        }
        guard !isOutOfSight, let since = lastSeen ?? firstLook, time - since >= patience else { return nil }
        isOutOfSight = true
        return true
    }

    public mutating func reset() {
        isOutOfSight = false
        lastSeen = nil
        firstLook = nil
    }
}
