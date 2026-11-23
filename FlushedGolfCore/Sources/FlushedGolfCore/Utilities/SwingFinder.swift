// MARK: - SwingFinder.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Finds the swings in a clip from the club head's own motion, and their takeaway, top and impact.
//
// Why not the pose phase labels: on the owner's five range clips of 15 Nov 2026 the labels put impact
// in the wrong place on three (a walk-in, a practice swing, a long lead-in), up to 1,636 frames out.
// The club itself is unambiguous. A full swing is the one moment in a clip where the head:
//   1. rests at address,
//   2. rises well above that resting position,
//   3. comes down far faster than anything else it does, and
//   4. returns to where it rested (the ball).
// Carrying the club, waggles and walking fail at least one of these.
//
// Everything is measured in the image: positions are normalized to the displayed frame, distances are
// in frame heights (x scaled by the aspect ratio), times are the frames' presentation times. Image
// speed is not club speed: down the line the head moves away from the camera through impact, so its
// image speed peaks 20–30 ms before the ball and then drops. Impact is therefore timed by arrival at
// the address position, not by the speed peak (peak −4…−7 frames, closest approach +4…+7 frames,
// first arrival within ±1 frame on the reviewed clips at 211 fps).
//
// How fast and how high a swing must be is measured against the golfer, not the picture
// (`SwingLocator.golferHeight`). The limits were first set on five clips where the golfer stood
// 0.32–0.37 of the picture tall. On the two-camera range session of 15 Nov 2026, with the phones
// further back (0.18–0.41), the finder reported a swing on 123 of 182 clips of real swings, for
// four reasons, each fixed here and held by `SwingFinderTwoCameraTests`:
//   - Down the line the head hardly moves in the picture at the top of the backswing. That pause
//     was taken for the last still moment before the takeaway, so "address" was the top and the
//     head never came back to it (29 clips). A still moment now has to be at the address.
//   - Seen small and fast, the head is lost for a few frames at the ball, and no remaining sample
//     was near enough to the address (7 clips). The path between two neighbouring samples now
//     counts, not only the samples.
//   - When the head was lost in the downswing the fastest thing left was the follow-through or the
//     backswing. That peak failed, and it also stopped every other peak within a second from being
//     tried, the real downswing among them (18 clips). A peak that fails no longer blocks others.
//   - On the smallest golfer a wedge's downswing read 3.6–4.0 picture heights a second against a
//     limit of 4.0 (4 clips).

import CoreGraphics
import Foundation

// MARK: - SwingFinder

extension SwingFinder {
    /// The finder's input from the club-trail observations: the detector's own heads above the
    /// confidence floor (never the tracker fallbacks), each with the middle of the wrists the pose
    /// is confident about. A head taken as the club for lying where the club rested
    /// (`RestingClub`) is in whatever its confidence: its place is what says it is the club.
    ///
    /// - Parameter windows: When given, only observations inside these stretches (seconds) are
    ///   used: the ones analysed on every frame. Mixing them with the sparse frames around them
    ///   lost the swing on IMG_0066 when that was tried (15 Nov 2026).
    /// A wrist the pose is less sure of than this is not counted in the hands
    public static let minWristConfidence: Float = 0.3

    public static func samples(
        from observations: [ClubTrailPostProcessor.Observation],
        minConfidence: Float,
        minWristConfidence: Float = SwingFinder.minWristConfidence,
        within windows: [ClosedRange<TimeInterval>]? = nil
    ) -> [Sample] {
        observations
            .filter { ($0.source == .yolo || $0.source == .motion) && ($0.confidence >= minConfidence || $0.seenAtRest == true) }
            .filter { observation in windows?.contains { $0.contains(observation.timestamp) } ?? true }
            .map { observation in
                var wrists: [CGPoint] = []
                if let left = observation.leftWrist, observation.leftWristConfidence >= minWristConfidence { wrists.append(left) }
                if let right = observation.rightWrist, observation.rightWristConfidence >= minWristConfidence { wrists.append(right) }
                let hands: CGPoint? = wrists.isEmpty ? nil : CGPoint(
                    x: wrists.map(\.x).reduce(0, +) / CGFloat(wrists.count),
                    y: wrists.map(\.y).reduce(0, +) / CGFloat(wrists.count)
                )
                return Sample(frameIndex: observation.frameIndex, time: observation.timestamp, position: observation.position, hands: hands)
            }
    }
}

public struct SwingFinder: Sendable {
    // MARK: - Types

    /// One club head position at a frame's presentation time
    public struct Sample: Sendable, Equatable {
        public let frameIndex: Int
        public let time: TimeInterval
        /// Display space [0,1]
        public let position: CGPoint
        /// Middle of the wrists on this frame when the pose found them, display space [0,1]
        public let hands: CGPoint?

        public init(frameIndex: Int, time: TimeInterval, position: CGPoint, hands: CGPoint? = nil) {
            self.frameIndex = frameIndex
            self.time = time
            self.position = position
            self.hands = hands
        }
    }

    /// The middle of the hands at one moment, whether or not a club head was found then
    public struct HandsSample: Sendable, Equatable, Codable {
        public let time: TimeInterval
        /// Display space [0,1]
        public let position: CGPoint

        public init(time: TimeInterval, position: CGPoint) {
            self.time = time
            self.position = position
        }
    }

    /// Why no swing was found, in the order the finder checks (18 Nov 2026). The app turns it into
    /// a sentence the golfer can act on; until then a clip with no swing showed the phase models'
    /// labels and tempo, which are wrong on three of five clips.
    public enum Miss: String, Sendable, Equatable, Codable {
        /// Too few club heads to follow (fewer than 20 confident detections)
        case clubNotFollowed
        /// The club never moved as fast as a swing
        case noFastMotion
        /// No rest at address before the fast part: the clip starts after the takeaway
        case noAddress
        /// The head did not rise into a backswing, or no top was found
        case noBackswing
        /// The head never came back to where it rested: lost before impact
        case noImpact
        /// Top to impact quicker than any downswing
        case tooQuick
    }

    public struct Moment: Sendable, Equatable, Codable {
        public let frameIndex: Int
        public let time: TimeInterval

        public init(frameIndex: Int, time: TimeInterval) {
            self.frameIndex = frameIndex
            self.time = time
        }
    }

    public struct Swing: Sendable, Equatable, Codable {
        /// Where the head sat just before the takeaway, display space [0,1]
        public let address: CGPoint
        /// Last still moment before the backswing
        public let takeaway: Moment
        /// Top of the backswing: the hands at their highest, or where the head's path doubles back
        /// when the hands were not found
        public let top: Moment
        /// The head's first arrival back at the address position; in the pipeline, the strike
        /// itself when the clip's sound has it (`StrikeSound`)
        public let impact: Moment
        /// Fastest image speed of the downswing, frame heights per second
        public let peakImageSpeed: Double
        /// The middle of the hands while the head sat at `address`, display space [0,1]; nil when
        /// the hands were not found there. With `address` it is the shaft's line at address.
        public let addressHands: CGPoint?
        /// Set when the start of the backswing was not seen: the club head was not found for more
        /// than `Configuration.longestUnseenStart` after `takeaway`, the last moment it was seen
        /// at rest, and had left its resting place when it was found again, at this time. The
        /// backswing began somewhere in between, so neither its length nor the tempo is known.
        /// Nil when the start was seen, and in swings stored before 23 Nov 2026.
        public let startUnseenUntil: TimeInterval?

        public init(
            address: CGPoint, takeaway: Moment, top: Moment, impact: Moment, peakImageSpeed: Double, addressHands: CGPoint? = nil,
            startUnseenUntil: TimeInterval? = nil
        ) {
            self.address = address
            self.takeaway = takeaway
            self.top = top
            self.impact = impact
            self.peakImageSpeed = peakImageSpeed
            self.addressHands = addressHands
            self.startUnseenUntil = startUnseenUntil
        }

        /// The same swing with impact at another moment (`StrikeSound`)
        public func with(impact: Moment) -> Swing {
            Swing(
                address: address, takeaway: takeaway, top: top, impact: impact, peakImageSpeed: peakImageSpeed, addressHands: addressHands,
                startUnseenUntil: startUnseenUntil
            )
        }

        /// Whether the club head was seen leaving its resting place: what the backswing's length
        /// and the tempo rest on
        public var startWasSeen: Bool { startUnseenUntil == nil }

        /// From `takeaway` to the top. With the start unseen this is the longest the backswing
        /// can have been: use `timedBackswing`.
        public var backswingDuration: TimeInterval { top.time - takeaway.time }
        /// The backswing's length; nil when its start was not seen
        public var timedBackswing: TimeInterval? { startWasSeen ? backswingDuration : nil }
        public var downswingDuration: TimeInterval { impact.time - top.time }
        /// Backswing time over downswing time, about 3 for most golfers; 0 when there is none to
        /// give (no downswing, or the start of the backswing not seen)
        public var tempoRatio: Double {
            startWasSeen && downswingDuration > 0 ? backswingDuration / downswingDuration : 0
        }
    }

    public struct Configuration: Sendable {
        /// Neighbours further apart than this are not used for a speed (a gap, not motion)
        public var maxSpeedInterval: TimeInterval = 0.025
        /// A downswing's median image speed must reach this, golfer heights per second. The 182
        /// real swings of the two-camera session reach 18.5 or more; 12 is the 4.0 picture heights
        /// a second the limit was on the first five clips.
        public var minPeakSpeed: Double = 12.0
        /// The golfer's height, frame heights, when the caller could not measure it: the middle of
        /// the first five clips (0.32–0.37), which keeps the limits where they were for them.
        public var assumedGolferHeight: CGFloat = 1.0 / 3.0
        /// Two speed peaks closer than this belong to one swing
        public var minSwingSeparation: TimeInterval = 1.0
        /// The head counts as resting below this speed, frame heights per second
        public var restSpeed: Double = 0.15
        /// The rest at address must last at least this long
        public var minRestDuration: TimeInterval = 0.3
        /// The takeaway is the last moment the head had moved less than `stillDistance` (frame
        /// heights) in the `stillSpan` before it. A span, not frame-to-frame speed: at 240 frames
        /// a second a still head's jitter of a pixel a frame reads as 0.12 frame heights a second,
        /// as fast as a slow takeaway's creep, so a speed rule counted the creep as still. Over
        /// 0.15 s the jitter cancels and the creep adds up. With the speed rule (`restSpeed`, for
        /// 0.05 s) the takeaway was read a median 0.10 s late face-on (up to 0.43 s) and 0.18 s
        /// from behind, on 85–91 swings of 15 Nov 2026; checked by eye on six (19 Nov 2026).
        public var stillSpan: TimeInterval = 0.15
        /// 4 px of a 1920-px-tall picture
        public var stillDistance: CGFloat = 0.0021
        /// The club head may go unfound for this long after the last moment it was seen at rest
        /// and the swing's start still count as seen, seconds. Past it, with the head elsewhere
        /// when it is found again, the backswing began at some unknown moment of the stretch and
        /// no tempo is given: a tenth of a second of backswing is a quarter to a third of a
        /// point of tempo (a downswing takes 0.25 to 0.50 s), and the tempo is written to the
        /// nearest half.
        public var longestUnseenStart: TimeInterval = 0.1
        /// How far before the downswing to look for the rest
        public var addressSearchWindow: TimeInterval = 4.0
        /// The backswing must lift the head at least this far above address, golfer heights (0.15
        /// of the picture on the first five clips). A still moment further than this from where
        /// the head rested is not the address either.
        public var minRise: CGFloat = 0.45
        /// Impact is the first sample this close to the address position, frame heights
        public var arrivalRadius: CGFloat = 0.025
        /// A swing must come at least this close to address after the speed peak
        public var maxMissDistance: CGFloat = 0.06
        /// How long after the speed peak the head may take to reach the ball
        public var impactSearchWindow: TimeInterval = 0.08
        /// The head's path between two neighbouring samples is taken as a straight line when they
        /// are no further apart than this, seconds. At 0.03 three of the two-camera swings were
        /// still missed; at 0.05 none, and every impact stayed within 13 ms of the strike sound.
        public var maxPathGap: TimeInterval = 0.05
        /// From the top to the ball takes at least this long, seconds. On the two-camera session
        /// the 181 swings took 0.25 to 0.50 s (median 0.29). Since the top is read from the hands
        /// on every frame a top is always found, and without this a clip of the golfer moving the
        /// club about (`P6_S01` from behind: hands highest 67 ms before the head was back where it
        /// rested) came out as a swing (17 Nov 2026).
        public var minDownswing: TimeInterval = 0.12
        /// The top is looked for no earlier than this before the speed peak
        public var topSearchWindow: TimeInterval = 0.7
        /// The top compares the head's position this long before and after each moment
        public var reversalWindow: TimeInterval = 0.07
        /// How far before the speed peak the hands are followed to find their highest point
        public var handsSearchWindow: TimeInterval = 1.2
        /// The hands count as at the top while within this of their highest point, frame heights
        public var handsPlateau: CGFloat = 0.008
        /// The top is the highest point of a curve through the hands' heights this long either
        /// side of it; nil for the middle of the plateau (the rule until 16 Nov 2026)
        public var handsFitWindow: TimeInterval? = 0.18
        /// The hands come down about 3.6 times as sharply as they go up (172 swings of the
        /// two-camera session), and a parabola through a lopsided peak sits early: by a median
        /// 20 ms there. The top is therefore moved to the lowest point of a cubic through the
        /// same window, looked for no further than this before and after the parabola's.
        public var handsFitBack: TimeInterval = 0.02
        public var handsFitAhead: TimeInterval = 0.06

        public init() {}

        /// For a first, rough find on a clip whose frames are too far apart for the detector to
        /// show the downswing (anything below slow motion): the head need not be seen back at the
        /// ball, nor quite as fast. It only says where to look for the club in what moves between
        /// frames; the swing is then found again, by the full rules, from what that sees.
        public static var rough: Configuration {
            var configuration = Configuration()
            configuration.maxMissDistance = 0.4
            configuration.minPeakSpeed *= 0.6
            return configuration
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    // MARK: - Finding

    /// Every full swing in the samples, in time order.
    ///
    /// - Parameters:
    ///   - samples: Club head positions, any order. Wrong single points are tolerated; they are
    ///     removed by a running median before anything is measured.
    ///   - aspect: Width / height of the displayed video.
    ///   - golferHeight: The golfer's height in the picture, frame heights
    ///     (`SwingLocator.golferHeight`). Nil when not measured: `assumedGolferHeight` is used.
    ///   - hands: The hands on every analysed frame, for the top of the backswing. Empty: the
    ///     hands the samples carry, which are only the frames a head was found on. From behind
    ///     the head is hidden behind the golfer around the top, and on a clip at 24 or 30 frames
    ///     a second that left too few hands to read a top from: two of 47 swings were lost to it
    ///     (16 Nov 2026).
    ///   - explain: Told why each fast moment was not a swing, for the diagnostics
    ///   - missed: Told why each fast moment was not a swing, as a `Miss`; fastest moment first
    public func findSwings(
        in samples: [Sample], aspect: CGFloat, golferHeight: CGFloat? = nil, hands: [HandsSample] = [],
        explain: ((String) -> Void)? = nil,
        missed: ((Miss) -> Void)? = nil
    ) -> [Swing] {
        let sorted = samples.sorted { $0.time < $1.time }
        guard sorted.count >= 20, aspect > 0 else {
            explain?("only \(sorted.count) samples")
            missed?(.clubNotFollowed)
            return []
        }
        let golfer = golferHeight ?? configuration.assumedGolferHeight
        var minPeakSpeed = configuration.minPeakSpeed * Double(golfer)
        let minRise = configuration.minRise * golfer

        let times = sorted.map(\.time)
        // How close together the samples are where they are closest: 4 ms on a 240 frames a
        // second clip analysed on every frame of the fast part, 42 ms at 24. The running medians
        // below were set in samples at 240 (five of them, 17 ms); at 24 five samples are a fifth
        // of a second, which is most of a downswing, so they shrink to the same stretch of time.
        let finest = Self.finestSpacing(times)
        let handsSeries = hands.isEmpty
            ? sorted.compactMap { sample in sample.hands.map { HandsSample(time: sample.time, position: $0) } }
            : hands.sorted { $0.time < $1.time }
        let handsFinest = hands.isEmpty ? finest : Self.finestSpacing(handsSeries.map(\.time))
        let radius = max(0, min(2, Int((0.0085 / finest).rounded(.down))))
        let positions = Self.medianFiltered(sorted.map(\.position), radius: radius)
        // Neighbours count for a speed up to `maxSpeedInterval` apart, or two frames and a half
        // where the frames themselves are further apart than that (one frame without a head in
        // a five-frame downswing must not leave its fastest stretch without a speed)
        let speedInterval = max(configuration.maxSpeedInterval, 2.6 * finest)
        // Samples this far apart are a slow clip's, not a slow-motion one's
        let coarse = finest > configuration.maxSpeedInterval / 2
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot((a.x - b.x) * aspect, a.y - b.y)
        }

        // Image speed between neighbours, then a median of five so one bad pair cannot make a peak
        var raw = [Double?](repeating: nil, count: sorted.count)
        for index in 1 ..< sorted.count {
            let dt = times[index] - times[index - 1]
            if dt > 0, dt <= speedInterval {
                raw[index] = Double(distance(positions[index], positions[index - 1])) / dt
            }
        }
        let speeds: [Double?] = raw.indices.map { index in
            let window = raw[max(0, index - radius) ... min(raw.count - 1, index + radius)].compactMap(\.self)
            return window.count >= min(3, 2 * radius + 1) ? window.sorted()[window.count / 2] : nil
        }

        // Rest is read off a median of five whatever the frame rate: it lasts a third of a second
        // or more, and without the median one jumpy head at 60 frames a second broke every
        // address into pieces too short to count. (At 240 this is the same series as `speeds`.)
        let restSpeeds: [Double?] = raw.indices.map { index in
            let window = raw[max(0, index - 2) ... min(raw.count - 1, index + 2)].compactMap(\.self)
            return window.count >= min(3, raw.count) ? window.sorted()[window.count / 2] : nil
        }

        // Between frames 33 or 42 ms apart the head goes a third of the way round its arc, and
        // the straight line it is measured along is shorter than the arc by up to a sixth
        if coarse { minPeakSpeed *= 0.85 }

        // Fast moments, fastest first. Each is tried as a downswing; one that passes claims
        // `minSwingSeparation` either side, one that fails claims nothing, so a faster moment that
        // is not a downswing (the follow-through, when the head was lost coming down) cannot hide
        // the downswing next to it.
        let fast = speeds.indices
            .filter { (speeds[$0] ?? 0) >= minPeakSpeed }
            .sorted { (speeds[$0] ?? 0) > (speeds[$1] ?? 0) }

        if fast.isEmpty {
            missed?(.noFastMotion)
            explain?(String(
                format: "nothing fast enough: fastest %.2f frame heights a second, %.2f needed (samples %.0f ms apart at their closest)",
                speeds.compactMap(\.self).max() ?? 0, minPeakSpeed, finest * 1000
            ))
        }
        var swings: [Swing] = []
        var claimed: [TimeInterval] = []
        for peak in fast where !claimed.contains(where: { abs($0 - times[peak]) < configuration.minSwingSeparation }) {
            guard let peakSpeed = speeds[peak],
                  let rest = restRun(before: peak, times: times, speeds: restSpeeds)
            else {
                missed?(.noAddress)
                explain?(String(format: "peak at %.3f s: no rest of %.1f s in the %.0f s before it", times[peak], configuration.minRestDuration, configuration.addressSearchWindow))
                continue
            }
            // The stance may shift before the swing starts, so this first address is only used to
            // check there is a backswing and to bound the search for the top
            let stance = Self.medianPoint(Array(positions[rest]))

            // 2. The backswing lifts the head well above address
            let highest = positions[rest.upperBound ... peak].map(\.y).min() ?? stance.y
            guard stance.y - highest >= minRise else {
                missed?(.noBackswing)
                explain?(String(format: "peak at %.3f s: the head rose %.3f above where it rested, %.3f needed", times[peak], stance.y - highest, minRise))
                continue
            }

            // Top: the hands at their highest; without hands, where the head's path doubles back
            let byHands = handsHighest(before: times[peak], after: times[rest.upperBound], hands: handsSeries, finest: handsFinest)
                .flatMap { time in
                    (rest.upperBound ..< peak).min { abs(times[$0] - time) < abs(times[$1] - time) }.map { (index: $0, time: time) }
                }
            guard let top = byHands?.index
                ?? reversal(
                    before: peak, after: rest.upperBound, times: times, positions: positions, distance: distance,
                    isAwayFromAddress: { distance(positions[$0], stance) > minRise }
                )
            else {
                missed?(.noBackswing)
                explain?(String(format: "peak at %.3f s: no top of the backswing found before it", times[peak]))
                continue
            }
            let topMoment = byHands.map { Self.moment(at: $0.time, times: times, frames: sorted.map(\.frameIndex)) }
                ?? Moment(frameIndex: sorted[top].frameIndex, time: times[top])

            // Takeaway: the last still moment before the backswing, with the head still where it
            // rested. (Down the line the head is as still in the picture at the top of the
            // backswing as it is at address.) Address is where the head sat just before the
            // takeaway, which is where the ball is
            var takeaway = lastStillMoment(
                before: top, notBefore: rest.lowerBound, times: times, positions: positions, distance: distance,
                isAtAddress: { distance(positions[$0], stance) <= minRise }
            ) ?? rest.upperBound
            // Was the head seen leaving? A stretch with no head after the last still moment hides
            // the start. Found again where it was, it was still at rest then; found elsewhere,
            // the backswing began somewhere in the stretch.
            var startUnseenUntil: TimeInterval?
            while takeaway + 1 < top, times[takeaway + 1] - times[takeaway] > configuration.longestUnseenStart {
                guard distance(positions[takeaway + 1], positions[takeaway]) < configuration.stillDistance else {
                    startUnseenUntil = times[takeaway + 1]
                    break
                }
                takeaway += 1
            }
            let settled = (rest.lowerBound ... takeaway).filter { times[takeaway] - times[$0] <= configuration.minRestDuration }
            let address = Self.medianPoint(settled.map { positions[$0] })
            let settledHands = settled.compactMap { sorted[$0].hands }
            let addressHands = settledHands.count >= 3 ? Self.medianPoint(settledHands) : nil

            // 4. The head comes back to address; impact is its first arrival
            guard let impact = arrival(
                at: address,
                // On a slow clip the fastest sample may be the one after the ball: start two frames back
                from: coarse ? (0 ... peak).first { times[peak] - times[$0] <= 2 * finest + 1e-6 } ?? peak : peak,
                after: peak,
                times: times, frames: sorted.map(\.frameIndex), positions: positions, aspect: aspect,
                finest: finest
            ) else {
                let nearest = (peak ..< times.count).filter { times[$0] - times[peak] <= max(configuration.impactSearchWindow, 3 * finest) }
                    .map { distance(positions[$0], address) }.min() ?? -1
                missed?(.noImpact)
                explain?(String(format: "peak at %.3f s: the head did not come back to where it rested (nearest sample %.3f frame heights away)", times[peak], nearest))
                continue
            }

            guard impact.time - topMoment.time >= configuration.minDownswing else {
                missed?(.tooQuick)
                explain?(String(
                    format: "peak at %.3f s: %.0f ms from the top to the ball, a swing takes %.0f or more",
                    times[peak], (impact.time - topMoment.time) * 1000, configuration.minDownswing * 1000
                ))
                continue
            }

            claimed.append(times[peak])
            swings.append(Swing(
                address: address,
                takeaway: Moment(frameIndex: sorted[takeaway].frameIndex, time: times[takeaway]),
                top: topMoment,
                impact: impact,
                peakImageSpeed: peakSpeed,
                addressHands: addressHands,
                startUnseenUntil: startUnseenUntil
            ))
        }
        return swings.sorted { $0.impact.time < $1.impact.time }
    }

    /// The swing to show when a clip holds more than one: the last full swing. A practice swing
    /// comes before the real one, and its image speed can match it.
    public func findMainSwing(
        in samples: [Sample], aspect: CGFloat, golferHeight: CGFloat? = nil, hands: [HandsSample] = []
    ) -> Swing? {
        findSwings(in: samples, aspect: aspect, golferHeight: golferHeight, hands: hands).last
    }

    /// Why `findMainSwing` finds nothing in these samples: the reason for the fastest moment, which
    /// is the one most likely to be the swing. Nil when a swing is found.
    public func whyNoSwing(
        in samples: [Sample], aspect: CGFloat, golferHeight: CGFloat? = nil, hands: [HandsSample] = []
    ) -> Miss? {
        var first: Miss?
        let swings = findSwings(in: samples, aspect: aspect, golferHeight: golferHeight, hands: hands, missed: { miss in
            if first == nil { first = miss }
        })
        return swings.isEmpty ? (first ?? .noFastMotion) : nil
    }

    // MARK: - Helpers

    /// Walking back from the top, the first sample near address where the head had moved less
    /// than `stillDistance` since `stillSpan` before it: the takeaway. A golfer often resettles
    /// the club behind the ball a moment before starting back, so the longest rest is not always
    /// the last one; and down the line the head is as still at the top as at address, which
    /// `isAtAddress` leaves out.
    private func lastStillMoment(
        before top: Int,
        notBefore start: Int,
        times: [TimeInterval],
        positions: [CGPoint],
        distance: (CGPoint, CGPoint) -> CGFloat,
        isAtAddress: (Int) -> Bool
    ) -> Int? {
        let span = configuration.stillSpan
        var index = top
        while index >= start {
            // The latest sample at least `span` earlier, if it is not much more than that earlier
            // (across a stretch with no head there is nothing to compare)
            var earlier = index - 1
            while earlier >= 0, times[index] - times[earlier] < span { earlier -= 1 }
            if earlier >= 0, times[index] - times[earlier] <= 1.5 * span, isAtAddress(index),
               distance(positions[index], positions[earlier]) < configuration.stillDistance {
                return index
            }
            index -= 1
        }
        return nil
    }

    /// The head's first arrival back at `address` after the speed peak: the first sample within
    /// `arrivalRadius` of it, or the first stretch of path between two neighbouring samples that
    /// passes that close. When nothing comes that close, the closest approach, if within
    /// `maxMissDistance`. Nil when the head never returns: not a swing.
    ///
    /// From behind this is 19–35 ms before the ball is struck (six clips read by eye, 16 Nov 2026):
    /// the head comes at the ball along the camera's line of sight and is at the ball's place in
    /// the picture long before it is at the ball. Tried against the strike sound and not kept: a
    /// radius measured against the golfer (2–4 frames early still), the closest point of a
    /// straight line through the approach (no better), the first closest approach (nearer on
    /// average, up to 29 ms apart between runs of one clip and three swings lost). The pipeline
    /// takes impact from the strike's sound when the clip has it (`StrikeSound`); this is what is
    /// left when it has not.
    ///
    /// When the head was lost at the ball the moment is between two samples, on a frame with no
    /// sample of its own: its frame and time are read off the straight line between them. Taking
    /// the nearer sample instead put impact 12–16 ms early on four driver swings of the two-camera
    /// session, against the strike sound.
    private func arrival(
        at address: CGPoint,
        from start: Int,
        after peak: Int,
        times: [TimeInterval],
        frames: [Int],
        positions: [CGPoint],
        aspect: CGFloat,
        finest: TimeInterval
    ) -> Moment? {
        func scaled(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * aspect, y: point.y) }
        let target = scaled(address)
        // At a low frame rate the head is two or three frames from the speed peak to the ball,
        // and two neighbouring frames are further apart than `maxPathGap`
        let searchWindow = max(configuration.impactSearchWindow, 3 * finest)
        // (two frames and a half: on a slow clip the frame at the ball itself often has no head,
        // and the line then runs from the frame before it to the frame after)
        let pathGap = max(configuration.maxPathGap, 2.6 * finest)
        var closest: (moment: Moment, distance: CGFloat, allowed: CGFloat)?
        // The window runs from the speed peak wherever the search starts: counted from two frames
        // back it ended before the ball on a clip at 60 frames a second with the two frames at
        // the ball missing (P8_S03 face on, 16 Nov 2026)
        for index in start ..< times.count {
            guard times[index] - times[peak] <= searchWindow else { break }
            let here = scaled(positions[index])
            var nearest = (moment: Moment(frameIndex: frames[index], time: times[index]), distance: hypot(here.x - target.x, here.y - target.y))
            // A straight line between two samples cuts inside the head's arc: by a third of its
            // length where the head goes a third of the way round between them. Next to nothing at 240 frames a second;
            // at 24, where the head covers the golfer's height between frames, more than `maxMissDistance`
            var allowed = configuration.maxMissDistance
            // The path on to the next sample, when the two are close enough in time for a straight
            // line between them to mean something
            if index + 1 < times.count, times[index + 1] - times[index] <= pathGap + 1e-6 {
                let next = scaled(positions[index + 1])
                let along = CGPoint(x: next.x - here.x, y: next.y - here.y)
                let lengthSquared = along.x * along.x + along.y * along.y
                allowed = max(allowed, 0.35 * sqrt(lengthSquared))
                if lengthSquared > 0 {
                    let share = max(0, min(1, ((target.x - here.x) * along.x + (target.y - here.y) * along.y) / lengthSquared))
                    let distance = hypot(here.x + share * along.x - target.x, here.y + share * along.y - target.y)
                    if distance < nearest.distance {
                        let frame = Double(frames[index]) + Double(share) * Double(frames[index + 1] - frames[index])
                        nearest = (
                            Moment(frameIndex: Int(frame.rounded()), time: times[index] + Double(share) * (times[index + 1] - times[index])),
                            distance
                        )
                    }
                }
            }
            if nearest.distance <= configuration.arrivalRadius { return nearest.moment }
            if nearest.distance < (closest?.distance ?? .infinity) { closest = (nearest.moment, nearest.distance, allowed) }
        }
        guard let closest, closest.distance <= closest.allowed else { return nil }
        return closest.moment
    }

    /// The frame and time of a moment between samples, the frame number read off its neighbours
    public static func moment(at time: TimeInterval, times: [TimeInterval], frames: [Int]) -> Moment {
        guard let after = times.firstIndex(where: { $0 >= time }) else {
            return Moment(frameIndex: frames.last ?? 0, time: time)
        }
        guard after > 0, times[after] > times[after - 1] else { return Moment(frameIndex: frames[after], time: time) }
        let share = (time - times[after - 1]) / (times[after] - times[after - 1])
        let frame = Double(frames[after - 1]) + share * Double(frames[after] - frames[after - 1])
        return Moment(frameIndex: Int(frame.rounded()), time: time)
    }

    /// The top of the backswing from the hands: the middle of the stretch where they are within
    /// `handsPlateau` of their highest point. On the five reviewed clips this is within three frames
    /// of the top read by eye (211 fps), closer than anything measured on the head, whose image
    /// path wanders and crosses itself around the top.
    ///
    /// Since 16 Nov 2026 (`handsFitWindow`): the highest point of a curve through the hands'
    /// heights around that moment instead (a parabola for steadiness, then a cubic near it for
    /// the peak's lopsidedness). The plateau's ends are wherever the wrists' jitter
    /// crosses a line, and the same swing analysed twice gave tops up to 58 ms apart face on.
    private func handsHighest(
        before peak: TimeInterval, after restEnd: TimeInterval, hands: [HandsSample], finest: TimeInterval
    ) -> TimeInterval? {
        let candidates = hands.filter { $0.time >= restEnd && $0.time < peak && peak - $0.time <= configuration.handsSearchWindow }
        // Twenty samples at 240 frames a second; half a second's worth where frames are fewer
        guard candidates.count >= max(8, min(20, Int(0.5 / finest))) else { return nil }
        // Running median of nine (34 ms at 240 frames a second, and no longer than that at any
        // rate) so one bad wrist cannot be the highest point
        let reach = max(0, min(4, Int((0.017 / finest).rounded(.down))))
        let heights = candidates.map(\.position.y)
        let smoothed: [CGFloat] = heights.indices.map { index in
            let window = heights[max(0, index - reach) ... min(heights.count - 1, index + reach)].sorted()
            return window[window.count / 2]
        }
        guard let highest = smoothed.indices.min(by: { smoothed[$0] < smoothed[$1] }) else { return nil }
        if let window = configuration.handsFitWindow {
            // Wide enough to hold the ten points the curve needs where frames are few
            let half = max(window, 5 * finest)
            let sampleTimes = candidates.map(\.time)
            let values = heights.map { Double($0) }
            let steady = Self.fittedLowest(times: sampleTimes, values: values, start: candidates[highest].time, half: half)
            return Self.cubicLowest(
                times: sampleTimes, values: values, centre: steady, half: half,
                back: configuration.handsFitBack, ahead: configuration.handsFitAhead
            )
        }
        var first = highest
        var last = highest
        while first > 0, smoothed[first - 1] - smoothed[highest] <= configuration.handsPlateau { first -= 1 }
        while last + 1 < smoothed.count, smoothed[last + 1] - smoothed[highest] <= configuration.handsPlateau { last += 1 }
        let middle = (candidates[first].time + candidates[last].time) / 2
        return candidates[first ... last].min { abs($0.time - middle) < abs($1.time - middle) }?.time
    }

    /// The time at which a parabola through the values within `half` of it is lowest, started at
    /// `start` and re-centred until it settles. Points far off the curve count for little (a
    /// wrist the pose misplaced for a frame). Image y grows downwards, so the hands' highest
    /// point is the lowest value.
    static func fittedLowest(times: [TimeInterval], values: [Double], start: TimeInterval, half: TimeInterval) -> TimeInterval {
        var centre = start
        for _ in 0 ..< 4 {
            let used = times.indices.filter { abs(times[$0] - centre) <= half }
            guard used.count >= 8 else { return centre }
            // Time in units of the window, so the sums stay near one
            let offsets = used.map { (times[$0] - centre) / half }
            let heights = used.map { values[$0] }
            var weights = [Double](repeating: 1, count: used.count)
            var curve: (a: Double, b: Double, c: Double)?
            for _ in 0 ..< 3 {
                guard let fitted = Self.parabola(offsets, heights, weights) else { break }
                curve = fitted
                let residuals = offsets.indices.map { heights[$0] - (fitted.a * offsets[$0] * offsets[$0] + fitted.b * offsets[$0] + fitted.c) }
                let scale = residuals.map(abs).sorted()[residuals.count / 2] * 1.4826 + 1e-6
                weights = residuals.map { 1 / (1 + ($0 / (2.5 * scale)) * ($0 / (2.5 * scale))) }
            }
            guard let curve, curve.a > 1e-9 else { return centre }
            let move = max(-1, min(1, -curve.b / (2 * curve.a))) * half
            centre += move
            if abs(move) < 0.002 { break }
        }
        return centre
    }

    /// The time at which a cubic through the values within `half` of `centre` is lowest, looked
    /// for from `back` before `centre` to `ahead` after it. A cubic follows a peak that is
    /// sharper on one side; on its own it is less steady than the parabola (the same swing
    /// analysed three ways gave tops up to 125 ms apart against 45), so it only refines it.
    static func cubicLowest(
        times: [TimeInterval], values: [Double], centre: TimeInterval, half: TimeInterval, back: TimeInterval, ahead: TimeInterval
    ) -> TimeInterval {
        let used = times.indices.filter { abs(times[$0] - centre) <= half }
        guard used.count >= 10, half > 0, back >= 0, ahead >= 0 else { return centre }
        let offsets = used.map { (times[$0] - centre) / half }
        let heights = used.map { values[$0] }
        var weights = [Double](repeating: 1, count: used.count)
        var curve: [Double]?
        func value(_ fitted: [Double], _ x: Double) -> Double { ((fitted[0] * x + fitted[1]) * x + fitted[2]) * x + fitted[3] }
        for _ in 0 ..< 3 {
            // Normal equations for x³, x², x, 1, each point counted by its weight squared
            var matrix = [[Double]](repeating: [Double](repeating: 0, count: 5), count: 4)
            for index in offsets.indices {
                let x = offsets[index]
                let basis = [x * x * x, x * x, x, 1]
                let weight = weights[index] * weights[index]
                for row in 0 ..< 4 {
                    for column in 0 ..< 4 { matrix[row][column] += weight * basis[row] * basis[column] }
                    matrix[row][4] += weight * basis[row] * heights[index]
                }
            }
            guard let fitted = Self.solved(matrix) else { break }
            curve = fitted
            let residuals = offsets.indices.map { heights[$0] - value(fitted, offsets[$0]) }
            let scale = residuals.map(abs).sorted()[residuals.count / 2] * 1.4826 + 1e-6
            weights = residuals.map { 1 / (1 + ($0 / (2.5 * scale)) * ($0 / (2.5 * scale))) }
        }
        guard let curve else { return centre }
        let from = -back / half
        let to = ahead / half
        var best = (x: 0.0, value: Double.infinity)
        for step in 0 ... 160 {
            let x = from + (to - from) * Double(step) / 160
            let here = value(curve, x)
            if here < best.value { best = (x, here) }
        }
        return centre + best.x * half
    }

    /// Solves a small set of linear equations given as rows of coefficients with the right-hand
    /// side last; nil when they do not have one answer
    private static func solved(_ equations: [[Double]]) -> [Double]? {
        var rows = equations
        let count = rows.count
        for column in 0 ..< count {
            guard let pivot = (column ..< count).max(by: { abs(rows[$0][column]) < abs(rows[$1][column]) }),
                  abs(rows[pivot][column]) > 1e-12
            else { return nil }
            rows.swapAt(column, pivot)
            for row in 0 ..< count where row != column {
                let factor = rows[row][column] / rows[column][column]
                guard factor != 0 else { continue }
                for entry in column ... count { rows[row][entry] -= factor * rows[column][entry] }
            }
        }
        return (0 ..< count).map { rows[$0][count] / rows[$0][$0] }
    }

    /// Weighted least-squares parabola a·x² + b·x + c
    private static func parabola(_ x: [Double], _ y: [Double], _ w: [Double]) -> (a: Double, b: Double, c: Double)? {
        var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0, t0 = 0.0, t1 = 0.0, t2 = 0.0
        for index in x.indices {
            // The fit minimises the sum of (w·residual)², as the reference script does
            let weight = w[index] * w[index], value = x[index], squared = value * value
            s0 += weight; s1 += weight * value; s2 += weight * squared; s3 += weight * squared * value; s4 += weight * squared * squared
            t0 += weight * y[index]; t1 += weight * value * y[index]; t2 += weight * squared * y[index]
        }
        // [s4 s3 s2; s3 s2 s1; s2 s1 s0] · [a b c] = [t2 t1 t0]
        let determinant = s4 * (s2 * s0 - s1 * s1) - s3 * (s3 * s0 - s1 * s2) + s2 * (s3 * s1 - s2 * s2)
        guard abs(determinant) > 1e-12 else { return nil }
        let a = (t2 * (s2 * s0 - s1 * s1) - s3 * (t1 * s0 - s1 * t0) + s2 * (t1 * s1 - s2 * t0)) / determinant
        let b = (s4 * (t1 * s0 - t0 * s1) - t2 * (s3 * s0 - s1 * s2) + s2 * (s3 * t0 - s2 * t1)) / determinant
        let c = (s4 * (s2 * t0 - s1 * t1) - s3 * (s3 * t0 - s2 * t1) + t2 * (s3 * s1 - s2 * s2)) / determinant
        return (a, b, c)
    }

    /// The top of the backswing from the head alone: the moment its path doubles back on itself.
    ///
    /// Seen from the camera the head barely moves for 0.1–0.2 s around the top, so "the slowest
    /// frame" is any frame of that pause, and detector jitter decides which. A reversal is sharper:
    /// the head's position a little before and a little after the turn are the same place, because it
    /// retraces its path, whatever the camera angle. The top is the sample where the positions
    /// `reversalWindow` before and after are closest together. On the reviewed clips this lands 1–6
    /// frames from the top read by eye (211 fps).
    private func reversal(
        before peak: Int,
        after restEnd: Int,
        times: [TimeInterval],
        positions: [CGPoint],
        distance: (CGPoint, CGPoint) -> CGFloat,
        isAwayFromAddress: (Int) -> Bool
    ) -> Int? {
        let window = configuration.reversalWindow
        var best: (index: Int, gap: CGFloat)?
        var earlier = restEnd
        var later = restEnd
        for index in restEnd ..< peak {
            let lead = times[peak] - times[index]
            guard lead <= configuration.topSearchWindow, lead >= window, isAwayFromAddress(index) else { continue }
            // Nearest samples to `window` before and after, moving two cursors forward with the index
            while earlier + 1 <= index, abs(times[earlier + 1] - (times[index] - window)) <= abs(times[earlier] - (times[index] - window)) {
                earlier += 1
            }
            later = max(later, index)
            while later + 1 < times.count, abs(times[later + 1] - (times[index] + window)) <= abs(times[later] - (times[index] + window)) {
                later += 1
            }
            // Both ends must really be about a window away, or a gap in the detections would pass as a reversal
            guard abs(times[index] - times[earlier] - window) <= window / 2,
                  abs(times[later] - times[index] - window) <= window / 2
            else { continue }
            let gap = distance(positions[earlier], positions[later])
            if gap < (best?.gap ?? .infinity) { best = (index, gap) }
        }
        return best?.index
    }

    /// 1. The longest stretch of the head at rest in the window before the downswing
    private func restRun(before peak: Int, times: [TimeInterval], speeds: [Double?]) -> ClosedRange<Int>? {
        var best: ClosedRange<Int>?
        var start: Int?
        func close(at end: Int) {
            guard let runStart = start, end >= runStart else { return }
            let duration = times[end] - times[runStart]
            if duration >= configuration.minRestDuration,
               duration > (best.map { times[$0.upperBound] - times[$0.lowerBound] } ?? 0) {
                best = runStart ... end
            }
        }
        var last = peak
        for index in 0 ..< peak where times[peak] - times[index] <= configuration.addressSearchWindow {
            // The downswing itself is never part of the rest
            guard times[peak] - times[index] >= 0.4 else { break }
            if let speed = speeds[index], speed < configuration.restSpeed {
                if start == nil { start = index }
                last = index
            } else {
                close(at: last)
                start = nil
            }
        }
        close(at: last)
        return best
    }

    /// Coordinate-wise running median over `radius` samples either side (five in all at the
    /// default): keeps smooth motion, drops single wrong points
    static func medianFiltered(_ points: [CGPoint], radius: Int = 2) -> [CGPoint] {
        guard radius > 0, points.count >= 2 * radius + 1 else { return points }
        return points.indices.map { index in
            let window = points[max(0, index - radius) ... min(points.count - 1, index + radius)]
            return medianPoint(Array(window))
        }
    }

    /// The gap between neighbouring samples where they are closest together (the twentieth
    /// smallest of every hundred gaps, so a few doubled timestamps do not set it)
    static func finestSpacing(_ times: [TimeInterval]) -> TimeInterval {
        let gaps = zip(times, times.dropFirst()).map { $1 - $0 }.filter { $0 > 1e-6 }.sorted()
        guard !gaps.isEmpty else { return 1.0 / 240 }
        return max(1.0 / 480, gaps[gaps.count / 20])
    }

    static func medianPoint(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let xs = points.map(\.x).sorted()
        let ys = points.map(\.y).sorted()
        return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
    }
}

// MARK: - Review window

public extension SwingFinder.Swing {
    /// The part of a clip the player opens on, loops and spreads its timeline over: from a little
    /// before the takeaway to the follow-through. A range clip is mostly standing and teeing up
    /// (the swing is 1.0 s of 24.7 s on the owner's clips, 15 Nov 2026), and on a timeline of
    /// the whole clip the downswing was 6 points wide.
    /// - Parameters:
    ///   - clipDuration: Length of the clip, seconds. Zero or less when not yet known: the window
    ///     is then not cut off at the end.
    ///   - lead: Address kept before the takeaway, seconds
    ///   - tail: Follow-through kept after impact, seconds
    func reviewWindow(
        clipDuration: TimeInterval,
        lead: TimeInterval = 0.5,
        tail: TimeInterval = 1.0
    ) -> ClosedRange<TimeInterval> {
        let start = max(0, takeaway.time - lead)
        var end = impact.time + tail
        if clipDuration > 0 { end = min(end, clipDuration) }
        return start ... max(end, start)
    }
}
