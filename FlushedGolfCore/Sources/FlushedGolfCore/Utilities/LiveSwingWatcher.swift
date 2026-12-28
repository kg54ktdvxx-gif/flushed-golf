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
        /// Hands above this, soon after address, may be the start of a swing: look often from here
        /// (`wantsCloseLooks`). Lower than `low`: with 0.3 one of the 51 swings of 20 Nov 2026 was
        /// missed at fifteen looks a second in between.
        public var closeLooksAbove: CGFloat = 0.1
        /// Over the ball (`isOverTheBall`): the hands at most this much higher than at the last
        /// swing's address, in the length of the golfer's trunk there. On 20 Nov 2026, 46 waits
        /// between swings: about 0 to 0.1 once settled to the ball, 0.2 to 0.6 raking over the next.
        public var handsAboveLastAddress: CGFloat = 0.15
        /// Or the trunk, hips to shoulders in the picture, at most this much longer than there: the
        /// golfer is bent over again. Where a wrist is put in the wrong place the hands can mislead.
        public var trunkOverLastAddress: CGFloat = 0.05
        /// Or the hands this low whatever the last address was: a driver after an iron is held higher
        /// (from behind, the two wrists' middle: −0.17 and −0.43 on 17 Nov 2026, −0.07 to −0.15 and
        /// −0.21 to −0.35 on 8 Dec). Higher than this and the tempo goes unsaid more often.
        public var handsAtAnyAddress: CGFloat = -0.08
        /// Width over height of the picture the points are measured in (an upright phone)
        public var aspect: CGFloat = 9.0 / 16.0

        public init() {}

        /// The camera's. With few looks at address the end of address is noticed about 0.2 s later
        /// (`LookRate`), so the file starts that much sooner: what is filmed before the takeaway
        /// stays as it was at sixty looks a second (at least 0.8 s on the 18 range swings).
        public static var camera: Configuration {
            var configuration = Configuration()
            configuration.leadIn += 0.2
            return configuration
        }
    }

    /// How often the camera looks for the body while it waits for a swing, looks a second. Until
    /// 25 Dec 2026 it was sixty throughout, one of the things that warm the phone. Measured on the
    /// saved body tracks (53 recordings, 99 swings, 22 minutes of range session: the session log of
    /// that day; `LiveSwingReplayTests` keeps 23 of them, 69 swings): no swing is missed at these,
    /// also with each look up to twice as late as asked, and the range session takes a third of the
    /// looks. A steady 20 or 30 missed swings when looks came late.
    public enum LookRate {
        /// A swing may be under way (`wantsCloseLooks`)
        public static let close: Double = 60
        /// Otherwise
        public static let waiting: Double = 15
        /// Otherwise, on a warm phone in Eco Mode. At ten, with looks coming late, 28 of 70,500
        /// plays missed a swing; at twelve and fifteen none did.
        public static let waitingWarm: Double = 12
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

    /// The last second's sizes of the body (hips to shoulders), for a steady scale; at least ten,
    /// so one odd look after a gap does not set it. By age, not a count of looks: sixty looks are
    /// four seconds at fifteen a second, and a golfer who walked in and swung at once was still
    /// measured at the size they had near the phone (found in review, 25 Dec 2026).
    private var bodySizes: [(time: TimeInterval, size: CGFloat)] = []
    private var bodySize: CGFloat?
    private var tooSmallSince: TimeInterval?
    private var lastLook: TimeInterval?

    private var lowSince: TimeInterval?
    /// The last moment the hands were at address
    private var addressUntil: TimeInterval?
    private var lastHigh: TimeInterval?
    private var looksHigh = 0
    private var previous: (time: TimeInterval, height: CGFloat, across: CGFloat)?

    /// How the golfer stands: how far the lower wrist is above the hips, and hips to shoulders, both
    /// in the picture's height. The lower wrist, not the middle of the two: at 3 of the 51 addresses
    /// of 20 Nov 2026 the body check put the other one by the chest.
    private struct Stance {
        var hands: CGFloat
        var trunk: CGFloat
    }

    /// The last second of looks at address
    private var addressLooks: [(time: TimeInterval, stance: Stance)] = []
    /// The address of the swing under way, until its follow-through shows it was one
    private var stanceOfThisSwing: Stance?
    /// The address of the last swing made
    private var lastStance: Stance?
    /// The last look that measured the golfer found them standing as at their last address
    private var standsAsAtLastAddress = true

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// True from the downswing until the file is finished or thrown away
    public var isRecording: Bool { phase != .watching }

    /// A swing may be under way: the hands have left address, are at the top or are coming down, or
    /// the follow-through is awaited. The camera looks often only then (25 Dec 2026, to keep the
    /// phone cooler): walking, waiting, standing at address with the hands below
    /// `closeLooksAbove` and the tail of a swing need few looks.
    public var wantsCloseLooks: Bool {
        switch phase {
        case .confirming: return true
        case .recording: return false
        case .watching:
            guard let now = lastLook else { return false }
            if let high = lastHigh, now - high <= configuration.longestDownswing { return true }
            guard let address = addressUntil, now - address <= configuration.longestBackswing,
                  let height = lastHandsHeight else { return false }
            return height > configuration.closeLooksAbove
        }
    }

    /// The hands are low and quiet. Every address is this, but so is raking the next ball over or
    /// standing with the club at rest: about 80% of the time between swings (20 Nov 2026).
    public var isInAddress: Bool { addressStability >= configuration.addressTime }

    /// The golfer has settled over the ball: low and quiet, and standing as they did for their last
    /// swing. The voice keeps quiet then (`PracticeVoice`). Until 25 Dec 2026 it went by
    /// `isInAddress`, and on 8 Dec 18 of 31 tempos were never said. Before the first swing there is
    /// nothing to compare with, and it is the same as `isInAddress`.
    public var isOverTheBall: Bool { isInAddress && standsAsAtLastAddress }

    /// How long the hands have been low and quiet, seconds (as of the last frame)
    public private(set) var addressStability: TimeInterval = 0

    public var requiredAddressStability: TimeInterval { configuration.addressTime }

    /// The hands' height at the last look that measured them (0 hips, 1 shoulders), for the log
    public private(set) var lastHandsHeight: CGFloat?

    /// A frame was looked at. Pass the pose when one was found, nil when not: time still passes,
    /// so a recording ends on time even if the golfer leaves the picture.
    public mutating func frame(pose: LivePose?, timestamp: TimeInterval) -> Event {
        lastLook = timestamp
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
                lastStance = stanceOfThisSwing ?? lastStance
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
                if addressStability >= configuration.addressTime {
                    addressUntil = timestamp
                    addressLooks.append((timestamp, hands.stance))
                    addressLooks.removeAll { timestamp - $0.time > 1 }
                }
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
                stanceOfThisSwing = Self.middle(of: addressLooks.map(\.stance))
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
    private mutating func measure(_ pose: LivePose?, at timestamp: TimeInterval) -> (height: CGFloat, speed: CGFloat, stance: Stance)? {
        guard let pose else { return nil }
        let size = pose.hipY - pose.shoulderY
        if let known = bodySize, size < 0.5 * known {
            // Bent right over (teeing a ball, picking one up): not a swing, and the tracking jumps
            // about. Such looks don't change the golfer's size either, unless they go on so long
            // (three seconds) that the size itself must have been wrong.
            previous = nil
            let since = tooSmallSince ?? timestamp
            tooSmallSince = since
            if timestamp - since > 3, size > 0.01 {
                bodySizes = [(timestamp, size)]
                bodySize = size
                tooSmallSince = nil
            }
            return nil
        }
        tooSmallSince = nil
        guard size > 0.01 else { return nil }
        bodySizes.append((timestamp, size))
        while bodySizes.count > 10, timestamp - bodySizes[0].time > 0.99 { bodySizes.removeFirst() }
        let bodySize = bodySizes.map(\.size).sorted()[bodySizes.count / 2]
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
        let lowest = pose.wrists.map(\.y).max() ?? pose.hipY
        let stance = Stance(hands: pose.hipY - lowest, trunk: size)
        standsAsAtLastAddress = isLikeLastAddress(stance)
        return (height, speed, stance)
    }

    private func isLikeLastAddress(_ stance: Stance) -> Bool {
        guard let last = lastStance, last.trunk > 0 else { return true }
        let highest = max(last.hands / last.trunk + configuration.handsAboveLastAddress, configuration.handsAtAnyAddress)
        return stance.hands / last.trunk <= highest
            || stance.trunk / last.trunk - 1 <= configuration.trunkOverLastAddress
    }

    /// The middle value of each, so one odd look does not count
    private static func middle(of stances: [Stance]) -> Stance? {
        guard !stances.isEmpty else { return nil }
        return Stance(
            hands: stances.map(\.hands).sorted()[stances.count / 2],
            trunk: stances.map(\.trunk).sorted()[stances.count / 2]
        )
    }

    /// A session starts: the phone or the golfer may stand elsewhere, so the last address is forgotten
    public mutating func startSession() {
        reset()
        lastStance = nil
        standsAsAtLastAddress = true
    }

    /// Forget the swing in progress and look for the next address. The body's size and the last
    /// swing's address are kept.
    public mutating func reset() {
        phase = .watching
        lowSince = nil
        addressStability = 0
        addressUntil = nil
        lastHigh = nil
        looksHigh = 0
        previous = nil
        addressLooks = []
        stanceOfThisSwing = nil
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
