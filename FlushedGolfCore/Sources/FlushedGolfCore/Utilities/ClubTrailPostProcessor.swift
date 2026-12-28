// MARK: - ClubTrailPostProcessor.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The club-trail post-process: gate → inpaint → smooth, nothing else.
// Every parameter is in seconds or normalized units, so the same physical swing
// sampled at 30, 60, 120 or 240 fps produces the same accepted set and the same
// trail (see ClubTrailPostProcessorTests). It replaces the former 8-layer stack
// (pre-filter, physics filter, Hermite, pose anchor, Kalman refill, One Euro,
// arc gap filler) whose own measurements showed it subtracting accuracy.

import CoreGraphics
import Foundation
import OSLog

// MARK: - ClubTrailPostProcessor

public struct ClubTrailPostProcessor: Sendable {
    // MARK: - Types

    /// One raw Pass 1 club head detection on a processed frame.
    public struct Observation: Sendable, Codable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        /// Club head centre, display space [0,1]
        public let position: CGPoint
        /// Raw detector confidence (never a synthetic value)
        public let confidence: Float
        public let source: ClubDetectionSource
        /// Detector bounding box of the head, kept so write-back preserves its size
        public let headBox: CGRect
        public let gripCenter: CGPoint?
        public let leftWrist: CGPoint?
        public let leftWristConfidence: Float
        public let rightWrist: CGPoint?
        public let rightWristConfidence: Float
        /// Shoulder midpoint X (body midline) for the face-on side constraint; nil for down-the-line
        public let shoulderMidX: Float?
        public let phase: SwingPhase?
        /// A detector head the motion stage's path holds: it is sure of it, runs through it, or
        /// took it from the detector's other proposals (`MotionHeadFinder.Path.held`). The picture
        /// and the path vouch for it, so it is not dropped for a low confidence or for being
        /// close to the hands. Nil (no) in inputs saved before 22 Nov 2026.
        public var heldByMotionPath: Bool?
        /// A detector head taken as the club because it lies where the club was resting, in
        /// place of a more confident proposal that was somewhere else (`RestingClub`). Its place
        /// vouches for it, so it is not dropped for a low confidence: on the swing this was
        /// made for the club at rest read 0.16 to 0.30. Nil (no) in inputs saved before 23 Nov 2026.
        public var seenAtRest: Bool?

        public init(
            frameIndex: Int,
            timestamp: TimeInterval,
            position: CGPoint,
            confidence: Float,
            source: ClubDetectionSource,
            headBox: CGRect,
            gripCenter: CGPoint? = nil,
            leftWrist: CGPoint? = nil,
            leftWristConfidence: Float = 0,
            rightWrist: CGPoint? = nil,
            rightWristConfidence: Float = 0,
            shoulderMidX: Float? = nil,
            phase: SwingPhase? = nil,
            heldByMotionPath: Bool? = nil,
            seenAtRest: Bool? = nil
        ) {
            self.heldByMotionPath = heldByMotionPath
            self.seenAtRest = seenAtRest
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.position = position
            self.confidence = confidence
            self.source = source
            self.headBox = headBox
            self.gripCenter = gripCenter
            self.leftWrist = leftWrist
            self.leftWristConfidence = leftWristConfidence
            self.rightWrist = rightWrist
            self.rightWristConfidence = rightWristConfidence
            self.shoulderMidX = shoulderMidX
            self.phase = phase
        }
    }

    /// A processed frame with no head detection that may receive an inpainted point.
    public struct Target: Sendable, Codable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let pivot: CGPoint?

        public init(frameIndex: Int, timestamp: TimeInterval, pivot: CGPoint? = nil) {
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.pivot = pivot
        }
    }

    /// One point of the processed trail.
    public struct Point: Sendable, Equatable {
        public let frameIndex: Int
        public let timestamp: TimeInterval
        public let position: CGPoint
        /// Measured points keep their raw confidence; inpainted points carry the decayed endpoint confidence
        public let confidence: Float
        /// The measured source, or `.interpolated` for inpainted points
        public let source: ClubDetectionSource
        /// Detector box for measured points; nil for inpainted
        public let headBox: CGRect?

        public var isMeasured: Bool { source != .interpolated }
    }

    public struct Result: Sendable {
        /// Trail points sorted by frame index
        public let points: [Point]
        public let rejected: [PhysicsConstraintFilter.RejectedDetection]
        /// Frames whose detection passed the gate but sat off the curve its neighbours make
        public let strayFrames: [Int]
        /// Frames whose detection was further from the hands than a club can be (`Reach`)
        public let beyondReachFrames: [Int]
        public let belowConfidenceFloor: Int
        public let noPivot: Int
        public let inpainted: Int
        public let gapsSkipped: Int
        /// Frames whose head was dropped because a club could not be there at that moment and at
        /// the ball when the strike was heard (`Strike`)
        public var awayFromStrikeFrames: [Int] = []
        /// Takeaway frames whose head jumped off its neighbours' length (`TakeawayLength`)
        public var offTakeawayLengthFrames: [Int] = []

        public var measuredCount: Int { points.count(where: \.isMeasured) }

        /// Rejections grouped by reason kind, for logs and reports
        public var rejectionBreakdown: [String: Int] {
            Dictionary(grouping: rejected, by: { $0.reason.kind }).mapValues(\.count)
        }
    }

    /// How far from the hands a club head can be, measured against the golfer.
    ///
    /// The gate has a club-length check of its own, but it measures from the detector's grip point
    /// when there is one, and against the picture: up to half its height. On the two-camera
    /// session of 15 Nov 2026, with the golfer 0.18–0.41 of the picture tall, a detection on the
    /// top of a pole behind him (grip and head together) passed it and drew a spike in the
    /// follow-through. This check measures from the wrists the body pose found, in golfer heights,
    /// so the detector cannot vouch for itself.
    public struct Reach: Sendable {
        /// The golfer's height in the picture, frame heights (`SwingLocator.golferHeight`)
        public var golferHeight: CGFloat
        /// Width / height of the displayed video
        public var aspect: CGFloat
        /// Furthest a head may be from the middle of the wrists, golfer heights. On that session
        /// real heads reach 1.2 face on (a 5 wood level with the hands) and 1.29 down the line,
        /// where the head swings towards the camera; the pole was 1.2–1.8 away, depending on where
        /// the phone stood. No one limit separates the two, so when the swing is known the limit
        /// is set from its own club (`measuring`), and this is only the ceiling.
        public var maxReach: CGFloat = Reach.ceiling
        /// Wrists the pose is less sure of than this are not measured from
        public var minWristConfidence: Float = 0.3

        /// No club reads longer than this, golfer heights
        public static let ceiling: CGFloat = 1.4
        /// A head may be this many times the club's measured length from the hands: room for the
        /// wrists not being the grip, and for the head coming nearer the camera than it did going
        /// back. At 1.1 real heads were dropped on the two-camera session (36 at the top of one
        /// iron setup down the line); at 1.2 none down the line and none on the three face-on
        /// setups with nothing behind the golfer, and 775 on the pole and at the picture's edge.
        public static let clubLengthMargin: CGFloat = 1.2

        public init(golferHeight: CGFloat, aspect: CGFloat) {
            self.golferHeight = golferHeight
            self.aspect = aspect
        }

        /// The limit set from the swing's own club: the longest it read on the way back, when the
        /// detector is at its surest and the club passes square to the camera (face on) or
        /// nearest to it (down the line).
        ///
        /// - Parameters:
        ///   - observations: The clip's raw heads
        ///   - backswing: Takeaway to top, seconds
        /// - Returns: The same check with `maxReach` at `clubLengthMargin` times the club's
        ///   length, never above the ceiling; unchanged when the backswing holds fewer than 20
        ///   sure heads with wrists.
        public func measuring(
            _ observations: [Observation],
            backswing: ClosedRange<TimeInterval>,
            minConfidence: Float = 0.5
        ) -> Reach {
            guard let clubLength = clubLength(observations, backswing: backswing, minConfidence: minConfidence) else { return self }
            var measured = self
            measured.maxReach = min(Self.ceiling, Self.clubLengthMargin * clubLength)
            return measured
        }

        /// The club's length in golfer heights: the longest the detector's sure heads read from
        /// the hands on the way back. Nil when the backswing holds fewer than 20 of them with wrists.
        public func clubLength(
            _ observations: [Observation],
            backswing: ClosedRange<TimeInterval>,
            minConfidence: Float = 0.5
        ) -> CGFloat? {
            let during = observations.filter { backswing.contains($0.timestamp) }.sorted { $0.timestamp < $1.timestamp }
            let reaches = during
                .filter { $0.source == .yolo && $0.confidence >= minConfidence }
                .compactMap { reach(of: $0) }
            // Twenty heads, or most of the frames the backswing holds when that is fewer (it is
            // two dozen frames at 24 a second). Frames, not heads found: ten heads at the start
            // of a slow-motion backswing say nothing about the rest of it.
            let frames = Int(((backswing.upperBound - backswing.lowerBound) / SwingFinder.finestSpacing(during.map(\.timestamp))).rounded()) + 1
            guard reaches.count >= max(5, min(20, frames * 6 / 10)) else { return nil }
            // The longest reading that five neighbouring frames agree on: one stray head on
            // something else does not set the club's length
            let steady = reaches.indices.map { index -> CGFloat in
                let window = reaches[max(0, index - 2) ... min(reaches.count - 1, index + 2)].sorted()
                return window[window.count / 2]
            }
            return steady.max()
        }

        /// The club's length in golfer heights as it reads at address: the middle reading of the
        /// detector's sure heads in the 0.6 s before the takeaway, when the club is still, clearly
        /// seen, and nearly side on to either camera. Nil with fewer than 10 of them with wrists.
        ///
        /// `clubLength` reads 1.4 to 1.7 times too long when the detector spends the backswing on
        /// something behind the golfer (a net post, on every iron setup from behind on 15 Nov
        /// 2026); this does not, and spread 0.2–2.9% within a setup. It is the size the motion
        /// stage works from. The reach limit keeps `clubLength`: from behind, a real head comes
        /// towards the camera on the way back and reads longer than it did at address.
        public func addressLength(
            _ observations: [Observation],
            takeaway: TimeInterval,
            minConfidence: Float = 0.5
        ) -> CGFloat? {
            let window = observations.filter { $0.timestamp >= takeaway - 0.6 && $0.timestamp <= takeaway - 0.05 }
                .sorted { $0.timestamp < $1.timestamp }
            let reaches = window
                .filter { $0.source == .yolo && $0.confidence >= minConfidence }
                .compactMap { reach(of: $0) }
                .sorted()
            // Ten heads, or most of the frames the clip has in that half second when it has fewer
            let frames = Int((0.55 / SwingFinder.finestSpacing(window.map(\.timestamp))).rounded()) + 1
            guard reaches.count >= max(4, min(10, frames * 7 / 10)) else { return nil }
            return reaches[reaches.count / 2]
        }

        /// The head's distance from the hands in golfer heights; nil when the pose found no wrist
        public func reach(of observation: Observation) -> CGFloat? {
            var wrists: [CGPoint] = []
            if let left = observation.leftWrist, observation.leftWristConfidence >= minWristConfidence { wrists.append(left) }
            if let right = observation.rightWrist, observation.rightWristConfidence >= minWristConfidence { wrists.append(right) }
            guard !wrists.isEmpty, golferHeight > 0 else { return nil }
            let hands = CGPoint(
                x: wrists.map(\.x).reduce(0, +) / CGFloat(wrists.count),
                y: wrists.map(\.y).reduce(0, +) / CGFloat(wrists.count)
            )
            return hypot((observation.position.x - hands.x) * aspect, observation.position.y - hands.y) / golferHeight
        }
    }

    /// Face on, during the takeaway, a head whose distance from the hands jumps away from the
    /// heads either side of it is on something else: the club's shadow, or part-way down the shaft.
    ///
    /// Found 17 Nov 2026 on the owner's face-on wedge (range clip, low sun behind the golfer): at
    /// frames 118 and 120 the detector put the head on the club's shadow on the grass (confidence
    /// 0.75 and 0.82), and at 123–124 part-way down the shaft (0.33 and 0.59). With five of six
    /// frames wrong the stray finder could not see them, and the drawn takeaway turned a corner
    /// the club never made. As a share of the club's address length, from the wrists: 1.24 and
    /// 1.28 on the shadow, 0.74 and 0.87 on the shaft, against 1.03–1.07 for the heads around them.
    ///
    /// Measured against the neighbours, not the address length. A fixed band (0.88–1.15 of it)
    /// dropped 23 real heads of a face-on driver, whose wide takeaway reads up to 1.24 for 25
    /// frames running, and 8 real ones on the 15 Nov driver at full extension. The median of five
    /// heads (two either side) follows a run of real heads and ignores a lone jump: on the nine
    /// face-on range clips and the 15 Nov driver it dropped 0–4 heads a clip, every one checked
    /// on the frames being on the shadow or the shaft. A shadow held for three frames or more
    /// carries the median and stays: that needs the detector itself to learn shadows.
    ///
    /// Up to the end of toe-up only; later the club turns towards the camera and real heads read
    /// short. Face-on only: down the line the club points at the camera halfway back.
    public struct TakeawayLength: Sendable {
        /// Takeaway to the end of toe-up (60% of takeaway → top, as the phases split it), seconds
        public var window: ClosedRange<TimeInterval>
        /// The club's length at address, golfer heights (`Reach.addressLength`): the unit the
        /// distances are compared in
        public var addressLength: CGFloat
        /// The measuring stick: wrists, golfer height, aspect
        public var reach: Reach
        /// Dropped: heads further than this (share of the address length) from the median of
        /// themselves and the two heads either side
        public var tolerance: CGFloat = 0.10

        public init(window: ClosedRange<TimeInterval>, addressLength: CGFloat, reach: Reach) {
            self.window = window
            self.addressLength = addressLength
            self.reach = reach
        }

        /// The check for a found swing, face on; nil when the address length cannot be read
        public static func measuring(
            _ observations: [Observation], swing: SwingFinder.Swing, reach: Reach
        ) -> TakeawayLength? {
            guard let length = reach.addressLength(observations, takeaway: swing.takeaway.time), length > 0 else { return nil }
            let topStart = swing.top.time - 0.05
            let end = swing.takeaway.time + 0.6 * (topStart - swing.takeaway.time)
            guard end > swing.takeaway.time else { return nil }
            return TakeawayLength(window: swing.takeaway.time ... end, addressLength: length, reach: reach)
        }

        /// Frames of the heads in the window that jump off their neighbours' length
        public func offLengthFrames(in observations: [Observation]) -> [Int] {
            let measured: [(frame: Int, share: CGFloat)] = observations
                .filter { window.contains($0.timestamp) }
                .sorted { $0.timestamp < $1.timestamp }
                .compactMap { observation in reach.reach(of: observation).map { (observation.frameIndex, $0 / addressLength) } }
            guard measured.count >= 5 else { return [] }
            return measured.indices.compactMap { index in
                let neighbourhood = measured[max(0, index - 2) ... min(measured.count - 1, index + 2)]
                guard neighbourhood.count == 5 else { return nil }
                let median = neighbourhood.map(\.share).sorted()[2]
                return abs(measured[index].share - median) > tolerance ? measured[index].frame : nil
            }
        }
    }

    public struct Configuration: Sendable {
        /// When false the gate still runs and reports rejections, but removes nothing
        public var gateEnabled: Bool
        /// Heads further from the hands than a club can be are dropped before the gate. Nil when
        /// the golfer's height is not known: nothing is dropped.
        public var reach: Reach?
        /// Only the detector's own positions are measurements. The vision-tracker and optical-flow
        /// fallbacks are dropped before the gate: on the swing set (15 Nov 2026) every one of them
        /// after the detector lost the club was the last position repeated with fading confidence,
        /// up to 17 frames in a row at confidence 0.5.
        public var detectorOnly: Bool
        /// Observations below this raw confidence are dropped before the gate
        public var minConfidence: Float
        public var gate: PhysicsConstraintFilter.Configuration
        /// Kept detections that disagree with the curve their neighbours make are dropped after
        /// the gate and filled like any other missing frame (`StrayPointFinder`)
        public var strays: StrayPointFinder.Configuration
        public var inpaint: TemporalClubInterpolator.Configuration
        public var smooth: ConfidenceWeightedTrailSmoother.Configuration
        /// Head box size for inpainted points (normalized)
        public var inpaintedHeadBoxSize: CGFloat

        /// The strike, when the clip's sound gave its moment. Nil: nothing is assumed about impact.
        public var strike: Strike?

        /// Filled-in frames of a slow clip go on the arc the head makes about the hands
        /// (`onArc`). For a camera face on to the golfer only.
        public var fillsOnArc = false

        /// Face on: takeaway heads that jump off their neighbours' length are dropped
        /// (`TakeawayLength`). Nil: no such check.
        public var takeawayLength: TakeawayLength?

        public init(
            gateEnabled: Bool = true,
            detectorOnly: Bool = true,
            minConfidence: Float = 0.30,
            gate: PhysicsConstraintFilter.Configuration = .default,
            strays: StrayPointFinder.Configuration = .init(enabled: false),
            inpaint: TemporalClubInterpolator.Configuration = .default,
            smooth: ConfidenceWeightedTrailSmoother.Configuration = .default,
            inpaintedHeadBoxSize: CGFloat = 0.04
        ) {
            self.gateEnabled = gateEnabled
            self.detectorOnly = detectorOnly
            self.minConfidence = minConfidence
            self.gate = gate
            self.strays = strays
            self.inpaint = inpaint
            self.smooth = smooth
            self.inpaintedHeadBoxSize = inpaintedHeadBoxSize
        }

        /// The pipeline configuration, the same for every camera view.
        ///
        /// The gate keeps the checks that need no guess about the clip: club length from the hands,
        /// speed, and frozen trackers. The side, angular-velocity, direction and address-zone checks
        /// depend on the camera view, the golfer's handedness and the pose phase labels all being
        /// right. On IMG_0070 of the swing set the view was guessed face-on and the golfer
        /// left-handed (he is neither), and those checks removed 179 good detections from a swing
        /// the detector had seen on every frame. They stay available in `PhysicsConstraintFilter`
        /// but are off until a face-on clip set shows they help.
        ///
        /// - Parameter aspect: Width / height of the displayed video, for the stray-point step.
        /// - Parameters:
        ///   - golferHeight: The golfer's height in the picture, frame heights, for the reach
        ///     check. Nil when not measured: that check is left out.
        ///   - swing: The clip's observations and its found swing, when there is one: the reach
        ///     check is then set from the swing's own club (`Reach.measuring`).
        ///   - strikeHeardAt: The moment of impact when the clip's sound gave it (`Strike`). Nil
        ///     when the sound was not used.
        ///   - faceOn: The camera faces the golfer: gaps in a slow clip are filled on the head's
        ///     arc about the hands (`fillsOnArc`). The one thing here that follows the view; a
        ///     wrong guess costs the filled-in frames of clips below slow motion and nothing else.
        public static func standard(
            minConfidence: Float,
            gateEnabled: Bool = true,
            aspect: CGFloat = 1,
            golferHeight: CGFloat? = nil,
            swing: (observations: [Observation], found: SwingFinder.Swing)? = nil,
            faceOn: Bool = false,
            strikeHeardAt: TimeInterval? = nil
        ) -> Configuration {
            var configuration = Configuration(
                gateEnabled: gateEnabled,
                minConfidence: minConfidence,
                gate: .viewIndependent,
                strays: .init(aspect: aspect),
                // A point good enough to keep as a measurement is good enough to anchor a fill
                inpaint: .init(minEndpointConfidence: minConfidence, checkRadius: false)
            )
            // The line is drawn through as much path wherever the head is: 0.4 golfer heights per
            // kernel width, between the 20 ms the smoother always had (the fast part is unchanged)
            // and 200 ms, and widening by no more than 0.2 s for each second away from a fast stretch.
            //
            // 15 Nov 2026, detector heads only: 0.1 golfer heights and 60 ms took the wiggle on the
            // slow stretches of the two-camera session from 6.4% to 0.8% (extra path length over a
            // heavily smoothed copy).
            // 16 Nov 2026, with the heads seen in the picture's change (`MotionHeadFinder`), which
            // scatter differently: the line on the way back turned 144 degrees for each golfer
            // height of path with those settings and 78 with these, for 1.6 px further from the
            // detector's heads on fast frames, 2.2 px at impact and 2.6 px at the top (of 1920).
            // Beside Swing Replay's line on one iron swing from behind, ours turned 128 degrees
            // over the backswing where theirs turned 60; with these, 75, and the two lines are a
            // median 3.7 px apart. Wider still (0.6 golfer heights, 250 ms) matched their
            // smoothness and sat 1.7 px from their line, but 7 px further from the detector's
            // head at impact: not taken, the line has to land on the ball.
            var following = ConfidenceWeightedTrailSmoother.Configuration.Adaptive(
                travel: 0.4 * (golferHeight ?? SwingFinder.Configuration().assumedGolferHeight),
                minSigma: configuration.smooth.sigma,
                maxSigma: 0.20,
                aspect: aspect
            )
            following.widthGrowth = 0.2
            configuration.smooth.adaptive = following
            configuration.fillsOnArc = faceOn
            if let strikeHeardAt, let swing, let golferHeight {
                configuration.strike = Strike(time: strikeHeardAt, ball: swing.found.address, golferHeight: golferHeight, aspect: aspect)
            }
            configuration.reach = golferHeight.map { height in
                let reach = Reach(golferHeight: height, aspect: aspect)
                guard let swing else { return reach }
                return reach.measuring(swing.observations, backswing: swing.found.takeaway.time ... swing.found.top.time)
            }
            // The gate's own limit on the club's length is half the picture, which a golfer near
            // the camera passes with the club lying across it. Where the golfer's reach is known
            // the gate takes its limit from that: the reach in picture heights, as far as it can
            // read in the gate's measure, which does not shrink across to match down (a head level
            // with the hands reads 16/9 as far in an upright picture). Never less than the gate's own.
            if let reach = configuration.reach, aspect > 0 {
                configuration.gate.reachLimit = max(configuration.gate.maxClubRadius, Float(reach.maxReach * reach.golferHeight / aspect))
            }
            if faceOn, let swing, let golferHeight {
                configuration.takeawayLength = TakeawayLength.measuring(
                    swing.observations, swing: swing.found, reach: Reach(golferHeight: golferHeight, aspect: aspect)
                )
            }
            return configuration
        }
    }

    // MARK: - Properties

    public let configuration: Configuration
    public let handedness: GolferHandedness

    public init(configuration: Configuration = Configuration(), handedness: GolferHandedness = .rightHanded) {
        self.configuration = configuration
        self.handedness = handedness
    }

    // MARK: - The strike

    /// The one moment of a swing at which the club head's place is known without seeing it: when
    /// the strike is heard the head is at the ball.
    ///
    /// The detector loses a fast head in the blur of a clip at 24 or 30 frames a second, and the
    /// motion stage, with nothing sure to hold on to, has put heads on the golfer's hip on the very
    /// frame of the strike; the drawn path then turned round at hip height and never reached the
    /// ball (the owner's 30 frames a second clip of 17 Nov 2026: three such heads, the nearest to
    /// the strike 0.33 of the picture's height from the ball 13 ms before it). Two things follow
    /// from the strike, and nothing else is assumed:
    /// - A head measured near that moment must be somewhere a club could get to the ball from, or
    ///   have come from it, in the time between: within `fastest` × that time of the ball, and
    ///   `slack` for where exactly the head sat at address. Further away it is not the club.
    /// - The path passes through the ball at that moment. It is a point the gap filler draws
    ///   through, between frames if that is when the strike was; no frame is given a head it did
    ///   not have, only frames with no head of their own are filled.
    ///
    /// Used only when the sound gave the moment (`StrikeSound`): the picture's own impact is read
    /// off the path, and a wrong path would then vouch for itself.
    public struct Strike: Sendable, Equatable {
        /// When the head was at the ball, seconds
        public var time: TimeInterval
        /// Where the head sat at address, display space [0,1]
        public var ball: CGPoint
        public var golferHeight: CGFloat
        public var aspect: CGFloat
        /// The fastest a club head goes, golfer heights a second: 55 m/s, more than a long
        /// driver's, over the 1.55 m from eyes to ankles. Seen at an angle it can only be slower.
        public var fastest: CGFloat = 36
        /// How far from the ball the head may be at the moment itself, golfer heights
        public var slack: CGFloat = 0.12
        /// Heads further from the moment than this are not judged, seconds
        public var window: TimeInterval = 0.15

        public init(time: TimeInterval, ball: CGPoint, golferHeight: CGFloat, aspect: CGFloat) {
            self.time = time
            self.ball = ball
            self.golferHeight = golferHeight
            self.aspect = aspect
        }

        /// How far a head is from the ball, golfer heights
        public func distance(of position: CGPoint) -> CGFloat {
            hypot((position.x - ball.x) * aspect, position.y - ball.y) / golferHeight
        }

        /// Whether a club could have its head at `position` at `time`
        public func allows(_ position: CGPoint, at time: TimeInterval) -> Bool {
            let apart = abs(time - self.time)
            guard apart <= window else { return true }
            return distance(of: position) <= slack + fastest * CGFloat(apart)
        }
    }

    // MARK: - Filling in on an arc

    /// Where filled-in frames belong when the frames are far apart and the camera is face on: on
    /// the arc the club head makes about the hands.
    ///
    /// The filler draws a curve through the heads either side of a gap. At 240 frames a second
    /// they are a few centimetres apart and any curve will do. At 24 the head is a third of the
    /// way round its circle from one frame to the next and the curve cuts across the circle. The
    /// hands are known on the missing frame, and face on the head's distance and direction from
    /// them change steadily: those are what is read across the gap.
    ///
    /// Measured on the two-camera cut-outs re-encoded at 60, 30 and 24 frames a second, against
    /// the path of the 240 originals (16 Nov 2026, the filled points from the top to a quarter of
    /// a second after impact; few of them: 33–40, 10 and 11): the filler's points were a median
    /// 52, 100 and 101 px out (90th percentile 177, 128, 205), these 56, 58 and 61 (124, 126, 90).
    ///
    /// Not from behind. There the club swings towards the camera, its head passes the hands in
    /// the picture rather than going round them, and the same points were 115–265 px out against
    /// the filler's 20–144. From behind the filler's error is the heads either side of the gap
    /// being wrong (a median 74–200 px out when one was more than 30 px off, 11–33 px when neither was).
    ///
    /// Only for clips whose measured heads are more than 12 ms apart at their closest, and only
    /// where the hands are known at both ends and on the frame itself.
    static func onArc(
        filled: [TemporalClubInterpolator.Detection],
        accepted: [TemporalClubInterpolator.Detection],
        pivots: [Int: CGPoint?],
        aspect: CGFloat
    ) -> [Int: CGPoint] {
        let known = accepted.sorted { $0.timestamp < $1.timestamp }
        let gaps = zip(known, known.dropFirst()).map { $1.timestamp - $0.timestamp }.filter { $0 > 1e-6 }.sorted()
        guard !filled.isEmpty, known.count >= 2, !gaps.isEmpty, gaps[gaps.count / 20] > 0.012 else { return [:] }
        /// Direction and distance of a head from the hands, sideways distances in the picture's own proportions
        func polar(_ detection: TemporalClubInterpolator.Detection) -> (angle: Double, radius: Double)? {
            guard let pivot = detection.pivot else { return nil }
            let dx = Double((detection.position.x - pivot.x) * aspect), dy = Double(detection.position.y - pivot.y)
            return (atan2(dy, dx), hypot(dx, dy))
        }
        func turn(_ from: Double, _ to: Double) -> Double { atan2(sin(to - from), cos(to - from)) }
        /// How fast the club was turning between two measured heads, radians a second
        func rate(_ first: Int, _ second: Int) -> Double? {
            guard known.indices.contains(first), known.indices.contains(second),
                  let from = polar(known[first]), let to = polar(known[second])
            else { return nil }
            let apart = known[second].timestamp - known[first].timestamp
            return apart > 1e-6 && apart <= 0.15 ? turn(from.angle, to.angle) / apart : nil
        }
        var result: [Int: CGPoint] = [:]
        for target in filled {
            guard let hands = pivots[target.frameIndex] ?? nil,
                  let next = known.firstIndex(where: { $0.timestamp > target.timestamp }), next > 0
            else { continue }
            let before = known[next - 1], after = known[next]
            let apart = after.timestamp - before.timestamp
            guard let start = polar(before), let end = polar(after), apart > 1e-6 else { continue }
            // Two directions say how far the club turned only up to a whole turn. Across a gap at
            // the bottom of a swing it can be more than half of one, and the short way round is
            // then the wrong way: the turn nearest what its rate of turning either side makes it
            var swept = turn(start.angle, end.angle)
            let rates = [rate(next - 2, next - 1), rate(next, next + 1)].compactMap(\.self)
            if !rates.isEmpty {
                let expected = rates.reduce(0, +) / Double(rates.count) * apart
                swept = [swept - 2 * .pi, swept, swept + 2 * .pi].min { abs($0 - expected) < abs($1 - expected) } ?? swept
            }
            let share = (target.timestamp - before.timestamp) / apart
            let angle = start.angle + share * swept
            let radius = start.radius + share * (end.radius - start.radius)
            result[target.frameIndex] = CGPoint(x: hands.x + CGFloat(radius * cos(angle)) / aspect, y: hands.y + CGFloat(radius * sin(angle)))
        }
        return result
    }

    // MARK: - Processing

    /// Gate, inpaint and smooth the observations.
    ///
    /// - Parameters:
    ///   - observations: Raw head detections, any order.
    ///   - targets: Processed frames without a head that may be inpainted.
    ///   - frameRate: Capture rate, used only for logging.
    ///   - joining: Stretches, seconds, the path is joined across however long they are (`HeadAcrossTheBody`).
    public func process(
        _ observations: [Observation], targets: [Target], frameRate: Double, joining: [ClosedRange<TimeInterval>] = []
    ) -> Result {
        let sorted = observations.sorted { $0.frameIndex < $1.frameIndex }

        // Detector positions only, then the confidence floor
        let detected = configuration.detectorOnly ? sorted.filter { $0.source == .yolo || $0.source == .motion } : sorted
        // (a head the motion path holds stays, however faint: at the top of the backswing from
        // behind the club points at the camera and the real head reads 0.17 to 0.28)
        // (and so does the club at rest, taken for its place: `Observation.seenAtRest`)
        let aboveFloor = detected.filter { $0.confidence >= configuration.minConfidence || $0.heldByMotionPath == true || $0.seenAtRest == true }
        let belowFloor = detected.count - aboveFloor.count

        // Op 0: nothing further from the hands than a club reaches
        var beyondReach: [Int] = []
        if let reach = configuration.reach, configuration.gateEnabled {
            beyondReach = aboveFloor.filter { (reach.reach(of: $0) ?? 0) > reach.maxReach }.map(\.frameIndex)
        }
        // Face on, during the takeaway: no head that jumps off its neighbours' length (`TakeawayLength`)
        var offLength: [Int] = []
        if let check = configuration.takeawayLength, configuration.gateEnabled {
            offLength = check.offLengthFrames(in: aboveFloor.filter { !beyondReach.contains($0.frameIndex) })
        }
        let beyondReachSet = Set(beyondReach).union(offLength)
        let confident = beyondReachSet.isEmpty ? aboveFloor : aboveFloor.filter { !beyondReachSet.contains($0.frameIndex) }

        // Op 1: gate
        let gate = PhysicsConstraintFilter(configuration: configuration.gate, handedness: handedness)
        let detections = confident.map { obs in
            PhysicsConstraintFilter.Detection(
                frameIndex: obs.frameIndex,
                timestamp: obs.timestamp,
                clubHeadCenter: obs.position,
                confidence: obs.confidence,
                gripCenter: obs.gripCenter,
                leftWrist: obs.leftWrist,
                leftWristConfidence: obs.leftWristConfidence,
                rightWrist: obs.rightWrist,
                rightWristConfidence: obs.rightWristConfidence,
                shoulderMidX: obs.shoulderMidX,
                phase: obs.phase,
                isSynthesised: obs.source != .yolo,
                heldByMotionPath: obs.heldByMotionPath == true
            )
        }
        let gateResult = gate.filter(detections)
        let gated: [Observation] = if configuration.gateEnabled {
            {
                let acceptedSet = Set(gateResult.acceptedFrameIndices)
                return confident.filter { acceptedSet.contains($0.frameIndex) }
            }()
        } else {
            confident
        }

        // Op 1b: drop the detections their neighbours do not back up
        let strayFrames = Set(
            StrayPointFinder(configuration: configuration.strays)
                .strays(in: gated.map { StrayPointFinder.Sample(time: $0.timestamp, position: $0.position) })
                .map { gated[$0].frameIndex }
        )
        let backedUp = strayFrames.isEmpty ? gated : gated.filter { !strayFrames.contains($0.frameIndex) }

        // Op 1c: when the strike is heard the head is at the ball (`Strike`)
        var awayFromStrike: [Int] = []
        if let strike = configuration.strike, configuration.gateEnabled {
            awayFromStrike = backedUp.filter { !strike.allows($0.position, at: $0.timestamp) }.map(\.frameIndex)
        }
        let accepted = awayFromStrike.isEmpty ? backedUp : backedUp.filter { !awayFromStrike.contains($0.frameIndex) }

        // Op 2: inpaint short gaps at the processed frames that have no head
        var pivotByFrame: [Int: CGPoint] = [:]
        var lastPivot: CGPoint?
        for obs in accepted {
            let pivot = PhysicsConstraintFilter.derivePivot(
                gripCenter: obs.gripCenter,
                leftWrist: obs.leftWrist,
                leftWristConfidence: obs.leftWristConfidence,
                rightWrist: obs.rightWrist,
                rightWristConfidence: obs.rightWristConfidence,
                minWristConfidence: configuration.gate.minWristConfidence,
                fallback: lastPivot
            )
            pivotByFrame[obs.frameIndex] = pivot
            lastPivot = pivot ?? lastPivot
        }
        let interpolator = TemporalClubInterpolator(config: configuration.inpaint)
        // (a faint head the motion path holds is as good an end for a gap as one the detector is
        // sure of: without this the frames beside it are left empty)
        let endpointFloor = configuration.inpaint.minEndpointConfidence
        var interpolationInput = accepted.map { obs in
            TemporalClubInterpolator.Detection(
                frameIndex: obs.frameIndex,
                timestamp: obs.timestamp,
                position: obs.position,
                confidence: obs.heldByMotionPath == true ? max(obs.confidence, endpointFloor) : obs.confidence,
                isInterpolated: false,
                pivot: pivotByFrame[obs.frameIndex]
            )
        }
        // The ball at the moment of the strike is a point the filler draws through. It sits
        // between two frames unless a frame falls on the moment, so the filler works on doubled
        // frame numbers and the point takes the odd one between (its times are the real ones).
        // Not needed where a kept head is already at the ball within a millisecond of the moment.
        var strikePlace: Int?
        if let strike = configuration.strike, configuration.gateEnabled,
           !accepted.contains(where: { abs($0.timestamp - strike.time) <= 0.001 }),
           let before = accepted.last(where: { $0.timestamp < strike.time }),
           accepted.contains(where: { $0.timestamp > strike.time }) {
            let place = 2 * before.frameIndex + 1
            strikePlace = place
            interpolationInput = interpolationInput.map {
                TemporalClubInterpolator.Detection(
                    frameIndex: 2 * $0.frameIndex, timestamp: $0.timestamp, position: $0.position, confidence: $0.confidence,
                    isInterpolated: false, pivot: $0.pivot
                )
            }
            let at = interpolationInput.firstIndex { $0.frameIndex > place } ?? interpolationInput.count
            interpolationInput.insert(
                TemporalClubInterpolator.Detection(
                    frameIndex: place, timestamp: strike.time, position: strike.ball, confidence: 1, isInterpolated: false, pivot: nil
                ),
                at: at
            )
        }
        // Every frame without a kept measurement can be filled: frames the detector saw nothing on,
        // and frames whose head was dropped (a tracker fallback, low confidence, or the gate).
        // Leaving the dropped ones out made any gap that contained one unfillable in part.
        let acceptedFrames = Set(accepted.map(\.frameIndex))
        var fillable: [Int: TemporalClubInterpolator.Target] = [:]
        for target in targets where !acceptedFrames.contains(target.frameIndex) {
            fillable[target.frameIndex] = TemporalClubInterpolator.Target(frameIndex: target.frameIndex, timestamp: target.timestamp, pivot: target.pivot)
        }
        for obs in sorted where !acceptedFrames.contains(obs.frameIndex) && fillable[obs.frameIndex] == nil {
            let pivot = PhysicsConstraintFilter.derivePivot(
                gripCenter: nil,
                leftWrist: obs.leftWrist,
                leftWristConfidence: obs.leftWristConfidence,
                rightWrist: obs.rightWrist,
                rightWristConfidence: obs.rightWristConfidence,
                minWristConfidence: configuration.gate.minWristConfidence,
                fallback: nil
            )
            fillable[obs.frameIndex] = TemporalClubInterpolator.Target(frameIndex: obs.frameIndex, timestamp: obs.timestamp, pivot: pivot)
        }
        let inpainted: TemporalClubInterpolator.InterpolationResult
        if let strikePlace {
            let doubled = fillable.values.map { TemporalClubInterpolator.Target(frameIndex: 2 * $0.frameIndex, timestamp: $0.timestamp, pivot: $0.pivot) }
            let drawn = interpolator.interpolate(interpolationInput, targets: doubled, joining: joining)
            // Back to the clip's own frames, without the point between them
            inpainted = TemporalClubInterpolator.InterpolationResult(
                allDetections: drawn.allDetections.filter { $0.frameIndex != strikePlace }.map {
                    TemporalClubInterpolator.Detection(
                        frameIndex: $0.frameIndex / 2, timestamp: $0.timestamp, position: $0.position, confidence: $0.confidence,
                        isInterpolated: $0.isInterpolated, pivot: $0.pivot
                    )
                },
                interpolatedCount: drawn.interpolatedCount, gapsFilled: drawn.gapsFilled, gapsSkipped: drawn.gapsSkipped
            )
            interpolationInput = interpolationInput.filter { $0.frameIndex != strikePlace }.map {
                TemporalClubInterpolator.Detection(
                    frameIndex: $0.frameIndex / 2, timestamp: $0.timestamp, position: $0.position, confidence: $0.confidence,
                    isInterpolated: false, pivot: $0.pivot
                )
            }
        } else {
            inpainted = interpolator.interpolate(interpolationInput, targets: Array(fillable.values), joining: joining)
        }

        // Face on, on a slow clip, a filled-in frame is put on the arc the head makes about the
        // hands, not on a curve through its neighbours alone (`onArc`)
        let arcs = configuration.fillsOnArc ? Self.onArc(
            filled: inpainted.allDetections.filter { !acceptedFrames.contains($0.frameIndex) },
            accepted: interpolationInput, pivots: fillable.mapValues(\.pivot), aspect: configuration.strays.aspect
        ) : [:]

        // Assemble points with real confidence and source
        let observationByFrame = Dictionary(uniqueKeysWithValues: accepted.map { ($0.frameIndex, $0) })
        let points: [Point] = inpainted.allDetections.map { det in
            let det = arcs[det.frameIndex].map {
                TemporalClubInterpolator.Detection(
                    frameIndex: det.frameIndex, timestamp: det.timestamp, position: $0, confidence: det.confidence,
                    isInterpolated: det.isInterpolated, pivot: det.pivot
                )
            } ?? det
            if let obs = observationByFrame[det.frameIndex] {
                return Point(
                    frameIndex: det.frameIndex,
                    timestamp: det.timestamp,
                    position: det.position,
                    confidence: obs.confidence,
                    source: obs.source,
                    headBox: obs.headBox
                )
            }
            return Point(
                frameIndex: det.frameIndex,
                timestamp: det.timestamp,
                position: det.position,
                confidence: det.confidence,
                source: .interpolated,
                headBox: nil
            )
        }

        // Op 3: smooth positions; confidence and source are untouched
        let smoother = ConfidenceWeightedTrailSmoother(configuration: configuration.smooth)
        let smoothed = smoother.smooth(points)

        FGLog.pipeline.info(
            "🏌️ ClubTrailPostProcessor @\(Int(frameRate)) fps: \(observations.count) observations → \(belowFloor) below conf \(String(format: "%.2f", configuration.minConfidence)), \(beyondReach.count) beyond reach, \(offLength.count) off the takeaway length, \(gateResult.rejectedCount) rejected\(configuration.gateEnabled ? "" : " (gate off: kept)"), \(gateResult.noPivotCount) no pivot, \(strayFrames.count) strays, \(accepted.count) kept, \(inpainted.interpolatedCount) inpainted in \(inpainted.gapsFilled) gaps (\(inpainted.gapsSkipped) skipped)"
        )

        var result = Result(
            points: smoothed,
            rejected: gateResult.rejected,
            strayFrames: strayFrames.sorted(),
            beyondReachFrames: beyondReach.sorted(),
            belowConfidenceFloor: belowFloor,
            noPivot: gateResult.noPivotCount,
            inpainted: inpainted.interpolatedCount,
            gapsSkipped: inpainted.gapsSkipped
        )
        result.awayFromStrikeFrames = awayFromStrike.sorted()
        result.offTakeawayLengthFrames = offLength.sorted()
        return result
    }
}

// MARK: - ClubTrailInputs

/// Everything the club-trail stage was given for one clip: the raw head observations, the frames
/// without one, and the settings that came from the clip. Saving it (PipelineDiagnostics
/// `--dump-trail-inputs`) lets the stage and everything after it be replayed in milliseconds,
/// without the video or the models; the swing-set fixtures in the Core tests are these files.
/// Seconds the main pass spent, summed over the frames the models ran on. The three models run
/// side by side on a frame, so their own times add up to more than `models`, the time the frame
/// waited for all of them.
public struct FrameSeconds: Sendable, Codable, Equatable {
    public var frames = 0
    /// Of those, the frames the body pose was run on (`PoseSchedule`)
    public var poses = 0
    public var pose = 0.0
    public var club = 0.0
    public var phase = 0.0
    /// Waiting for the three models, a frame at a time
    public var models = 0.0
    /// The tracker and optical-flow fallbacks after them, and keeping their reference pictures
    public var trackers = 0.0

    public init() {}
}

public struct ClubTrailInputs: Sendable, Codable {
    public static let currentVersion = 1

    public var version = ClubTrailInputs.currentVersion
    /// Nominal capture rate. Frame times are in the observations and targets.
    public let frameRate: Double
    public let isDTL: Bool
    public let handedness: GolferHandedness
    public let minConfidence: Float
    public var observations: [ClubTrailPostProcessor.Observation]
    public var targets: [ClubTrailPostProcessor.Target]
    /// The stretches analysed on every frame (`SwingLocator`), seconds. Nil when the whole clip
    /// was, as in the saved swing set. The swing is looked for inside these only: outside them
    /// the frames are too far apart for `SwingFinder`.
    public var denseWindows: [ClosedRange<TimeInterval>]?
    /// What `SwingLocator` was given to choose those windows: the club head on the sparse first
    /// look, found on the whole picture with no help from the pose. Nil when there was no such look.
    public var locatorSamples: [SwingLocator.Sample]?
    /// The golfer's height on that first look, frame heights: what `SwingLocator` measured the
    /// head's travel against. Nil when no body was seen, and in inputs saved before 15 Nov 2026.
    public var locatorBodyHeight: CGFloat?
    /// The golfer's height over the analysed frames, frame heights (`SwingLocator.golferHeight`):
    /// what `SwingFinder` measures the swing's speed and rise against. Nil when no body was seen,
    /// and in inputs saved before this was added.
    public var golferHeight: CGFloat?
    /// What the motion stage did (`MotionHeadStage`): its heads are in `observations` with the
    /// source `motion`, and the detector heads it dropped are not. Nil when it was switched off,
    /// and in inputs saved before 16 Nov 2026.
    public var motionHeads: MotionHeadSummary?
    /// How long the first look for the swings took (`SwingLocator`), seconds: it reads the whole
    /// clip once before the main pass reads it again. Nil when there was no such look.
    public var firstLookSeconds: Double?
    /// Where the main pass's time went
    public var frameSeconds: FrameSeconds?
    /// What `HandsTracker` did with the pose's wrists
    public var hands: HandsTracker.Summary?
    /// The hands on every analysed frame of the stretches the swing is looked for in, for the top
    /// of the backswing (`SwingFinder.findSwings(hands:)`). Nil in inputs saved before the evening
    /// of 16 Nov 2026: the hands the observations carry are used.
    public var handsPath: [SwingFinder.HandsSample]?
    /// What `StrikeSound` heard and whether impact was taken from it
    public var strikeSound: StrikeSound.Summary?
    /// On how many frames the detector proposed more than one club, and on how many another
    /// than its most confident became the club (`MotionHeadStage`). Nil when it never proposed
    /// more than one, and in inputs saved before the others were kept.
    public var proposals: ClubProposalSummary?
    /// Those frames, with every proposal and which is the club
    public var proposalFrames: [ClubProposalFrame]?
    /// The stretches across the golfer's body the path is joined over (`HeadAcrossTheBody`), seconds;
    /// their unsure heads are not in `observations`. Nil with none, and in inputs saved before 25 Dec 2026.
    public var joinedStretches: [ClosedRange<TimeInterval>]?
    /// What the motion stage found head-like on each frame it looked at (diagnostics only)
    public var motionCandidates: [MotionCandidateFrame]?

    public init(
        frameRate: Double,
        isDTL: Bool,
        handedness: GolferHandedness,
        minConfidence: Float,
        observations: [ClubTrailPostProcessor.Observation],
        targets: [ClubTrailPostProcessor.Target],
        denseWindows: [ClosedRange<TimeInterval>]? = nil,
        locatorSamples: [SwingLocator.Sample]? = nil,
        locatorBodyHeight: CGFloat? = nil,
        golferHeight: CGFloat? = nil
    ) {
        self.denseWindows = denseWindows
        self.locatorSamples = locatorSamples
        self.locatorBodyHeight = locatorBodyHeight
        self.golferHeight = golferHeight
        self.frameRate = frameRate
        self.isDTL = isDTL
        self.handedness = handedness
        self.minConfidence = minConfidence
        self.observations = observations
        self.targets = targets
    }
}

// MARK: - ConfidenceWeightedTrailSmoother

/// Zero-phase, confidence-weighted local quadratic regression in time (LOESS, degree 2).
///
/// Each point is re-estimated from its neighbours within ±`window` seconds, weighted by
/// `confidence × exp(−(Δt/σ)²/2)`. A quadratic preserves circular arcs to second order,
/// so the swing arc is not shrunk the way a moving average or a constant-acceleration
/// Kalman filter shrinks it. With three or fewer in-window points the quadratic interpolates
/// them exactly, so the output is the identity: at 30 Hz nothing moves, and the samples next
/// to a gap or a rejected detection are never pulled toward their remaining neighbour.
public struct ConfidenceWeightedTrailSmoother: Sendable {
    public struct Configuration: Sendable {
        /// Gaussian kernel width in seconds
        public var sigma: TimeInterval
        /// Hard cutoff: neighbours further than this in time are ignored
        public var window: TimeInterval
        /// Extra weight multiplier for inpainted points so they do not pull measurements
        public var inpaintedWeight: Float
        /// When set, the kernel's width follows the head's speed instead of staying at `sigma`
        public var adaptive: Adaptive?

        /// A kernel that spans the same stretch of path wherever the head is, rather than the same
        /// stretch of time: wide where the head is slow, narrow where it is fast.
        ///
        /// One width in time cannot suit a swing. The detector's point wanders a few pixels on a
        /// head that is barely moving, so the backswing and the top need many frames averaged to
        /// draw a clean line; through impact the head crosses a third of the golfer's height in the
        /// 20 ms the fixed kernel spans, and a curve fitted over that much arc sits inside it.
        public struct Adaptive: Sendable {
            /// How much path one kernel width should span, frame heights
            public var travel: CGFloat
            /// Narrowest and widest kernel, seconds
            public var minSigma: TimeInterval
            public var maxSigma: TimeInterval
            /// The window is this many kernel widths either side
            public var windowWidths: Double = 2.5
            /// The head's speed is read between the points nearest this far either side, seconds
            public var speedBaseline: TimeInterval = 0.02
            /// and, with none that near, between the nearest point each side if it is within this
            public var nearestNeighbour: TimeInterval = 0.12
            /// How fast the kernel may widen from one moment to the next, seconds of width per
            /// second of time
            public var widthGrowth: Double = 0.3
            /// Width / height of the displayed video
            public var aspect: CGFloat

            public init(travel: CGFloat, minSigma: TimeInterval, maxSigma: TimeInterval, aspect: CGFloat) {
                self.travel = travel
                self.minSigma = minSigma
                self.maxSigma = maxSigma
                self.aspect = aspect
            }
        }

        public static let `default` = Configuration()

        public init(
            sigma: TimeInterval = 0.020,
            window: TimeInterval = 0.050,
            inpaintedWeight: Float = 0.5,
            adaptive: Adaptive? = nil
        ) {
            self.sigma = sigma
            self.window = window
            self.inpaintedWeight = inpaintedWeight
            self.adaptive = adaptive
        }
    }

    public let configuration: Configuration

    public init(configuration: Configuration = .default) {
        self.configuration = configuration
    }

    public func smooth(_ points: [ClubTrailPostProcessor.Point]) -> [ClubTrailPostProcessor.Point] {
        guard points.count >= 2, configuration.window > 0, configuration.sigma > 0 else { return points }
        let sorted = points.sorted { $0.frameIndex < $1.frameIndex }
        let sigmas = kernelWidths(for: sorted)

        return sorted.enumerated().map { index, point in
            // Gather in-window neighbours (the point itself included)
            var taus: [Double] = []
            var xs: [Double] = []
            var ys: [Double] = []
            var weights: [Double] = []

            // The window test tolerates rounding so a neighbour exactly `window` away is
            // treated the same whichever direction time runs (keeps the filter zero-phase)
            let sigma = sigmas?[index] ?? configuration.sigma
            let window = (configuration.adaptive.map { $0.windowWidths * sigma } ?? configuration.window) + 1e-9
            var j = index
            while j >= 0, point.timestamp - sorted[j].timestamp <= window {
                append(sorted[j], relativeTo: point, sigma: sigma, into: &taus, &xs, &ys, &weights)
                j -= 1
            }
            j = index + 1
            while j < sorted.count, sorted[j].timestamp - point.timestamp <= window {
                append(sorted[j], relativeTo: point, sigma: sigma, into: &taus, &xs, &ys, &weights)
                j += 1
            }

            // Fewer than four points: the quadratic would interpolate them exactly, so skip the fit
            guard taus.count >= 4,
                  let qx = Self.weightedQuadraticAtZero(taus, xs, weights),
                  let qy = Self.weightedQuadraticAtZero(taus, ys, weights)
            else { return point }
            let fitted = (x: qx, y: qy)

            return ClubTrailPostProcessor.Point(
                frameIndex: point.frameIndex,
                timestamp: point.timestamp,
                position: CGPoint(x: fitted.x, y: fitted.y),
                confidence: point.confidence,
                source: point.source,
                headBox: point.headBox
            )
        }
    }

    /// The kernel width at each point when the configuration is adaptive: `travel` over the
    /// head's speed there, within the limits. Nil when it is not.
    ///
    /// A width may also not exceed a neighbour's by more than `widthGrowth` of the time between
    /// them, so the wide kernel of a slow stretch narrows as it nears a fast one instead of
    /// reaching into it: the top of the backswing is not averaged with the start of the
    /// downswing.
    private func kernelWidths(for sorted: [ClubTrailPostProcessor.Point]) -> [TimeInterval]? {
        guard let adaptive = configuration.adaptive, adaptive.travel > 0 else { return nil }
        func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
            Double(hypot((a.x - b.x) * adaptive.aspect, a.y - b.y))
        }
        // Speed at each point, between the furthest neighbours within the baseline either side
        var speeds = [Double](repeating: 0, count: sorted.count)
        var first = 0
        var last = 0
        for index in sorted.indices {
            let time = sorted[index].timestamp
            while time - sorted[first].timestamp > adaptive.speedBaseline + 1e-9 { first += 1 }
            last = max(last, index)
            while last + 1 < sorted.count, sorted[last + 1].timestamp - time <= adaptive.speedBaseline + 1e-9 { last += 1 }
            // Where the points are further apart than the baseline (a clip at 24 or 30 frames a
            // second), the nearest one each side: with none, the speed read as nothing, the kernel
            // took its widest and a five-frame downswing was smoothed flat (16 Nov 2026)
            var first = first, last = last
            if first == index, index > 0, time - sorted[index - 1].timestamp <= adaptive.nearestNeighbour { first = index - 1 }
            if last == index, index + 1 < sorted.count, sorted[index + 1].timestamp - time <= adaptive.nearestNeighbour { last = index + 1 }
            let span = sorted[last].timestamp - sorted[first].timestamp
            speeds[index] = span > 0 ? distance(sorted[first].position, sorted[last].position) / span : 0
        }
        var widths: [TimeInterval] = speeds.map { speed in
            let width = speed > 0 ? Double(adaptive.travel) / speed : adaptive.maxSigma
            return min(adaptive.maxSigma, max(adaptive.minSigma, width))
        }
        // Forwards then backwards: no width more than a neighbour's plus its share of the gap
        guard widths.count >= 2 else { return widths }
        for index in 1 ..< widths.count {
            widths[index] = min(widths[index], widths[index - 1] + adaptive.widthGrowth * (sorted[index].timestamp - sorted[index - 1].timestamp))
        }
        for index in stride(from: widths.count - 2, through: 0, by: -1) {
            widths[index] = min(widths[index], widths[index + 1] + adaptive.widthGrowth * (sorted[index + 1].timestamp - sorted[index].timestamp))
        }
        return widths
    }

    private func append(
        _ neighbour: ClubTrailPostProcessor.Point,
        relativeTo point: ClubTrailPostProcessor.Point,
        sigma: TimeInterval,
        into taus: inout [Double], _ xs: inout [Double], _ ys: inout [Double], _ weights: inout [Double]
    ) {
        let tau = neighbour.timestamp - point.timestamp
        let kernel = exp(-0.5 * (tau / sigma) * (tau / sigma))
        var weight = Double(max(neighbour.confidence, 0.01)) * kernel
        if !neighbour.isMeasured { weight *= Double(configuration.inpaintedWeight) }
        taus.append(tau)
        xs.append(Double(neighbour.position.x))
        ys.append(Double(neighbour.position.y))
        weights.append(weight)
    }

    /// Weighted least-squares fit of a + b·τ + c·τ², returning the value at τ = 0.
    /// Returns nil when the normal equations are ill-conditioned (e.g. all τ equal).
    static func weightedQuadraticAtZero(_ taus: [Double], _ values: [Double], _ weights: [Double]) -> Double? {
        // Scale τ to milliseconds so the normal matrix is well conditioned
        var s0 = 0.0, s1 = 0.0, s2 = 0.0, s3 = 0.0, s4 = 0.0
        var r0 = 0.0, r1 = 0.0, r2 = 0.0
        for i in 0 ..< taus.count {
            let t = taus[i] * 1000
            let w = weights[i]
            let v = values[i]
            let t2 = t * t
            s0 += w; s1 += w * t; s2 += w * t2; s3 += w * t2 * t; s4 += w * t2 * t2
            r0 += w * v; r1 += w * t * v; r2 += w * t2 * v
        }
        // Solve [s0 s1 s2; s1 s2 s3; s2 s3 s4] · [a b c] = [r0 r1 r2] for a (Cramer's rule)
        let det = s0 * (s2 * s4 - s3 * s3) - s1 * (s1 * s4 - s3 * s2) + s2 * (s1 * s3 - s2 * s2)
        guard abs(det) > 1e-9 * max(1, s0 * s2 * s4) else { return nil }
        let detA = r0 * (s2 * s4 - s3 * s3) - s1 * (r1 * s4 - s3 * r2) + s2 * (r1 * s3 - s2 * r2)
        let a = detA / det
        return a.isFinite ? a : nil
    }
}

// MARK: - The detector's proposals

/// A frame on which the club detector proposed more than one club, and which of them is the club
/// (`MotionHeadStage`): for the diagnostics
/// What the motion stage found head-like on one frame, for the diagnostics (2 Dec 2026: was the real
/// head seen beyond detector marks that slid down the shaft?). Written only by
/// `PipelineDiagnostics --dump-trail-inputs`; nothing in the app reads it.
public struct MotionCandidateFrame: Sendable, Codable, Equatable {
    public struct Candidate: Sendable, Codable, Equatable {
        /// Display space (0…1 across and down)
        public var position: CGPoint
        public var density: Double
        public var shaft: Double
    }

    public var frameIndex: Int
    public var candidates: [Candidate]
}

public struct ClubProposalFrame: Sendable, Codable, Equatable {
    public struct Proposal: Sendable, Codable, Equatable {
        /// The head, display space (0…1 across and down)
        public var position: CGPoint
        public var confidence: Float
        /// Share of the pixels around it that were changing between frames; nil where the motion
        /// stage did not look (outside the swing, or when it was not used)
        public var support: Double?

        public init(position: CGPoint, confidence: Float, support: Double? = nil) {
            self.position = position
            self.confidence = confidence
            self.support = support
        }
    }

    public var frameIndex: Int
    public var time: TimeInterval
    /// The most confident first
    public var proposals: [Proposal]
    /// Which is the club head: 0, the most confident, unless the motion stage took another
    public var taken: Int

    public init(frameIndex: Int, time: TimeInterval, proposals: [Proposal], taken: Int = 0) {
        self.frameIndex = frameIndex
        self.time = time
        self.proposals = proposals
        self.taken = taken
    }
}

public struct ClubProposalSummary: Sendable, Codable, Equatable {
    /// Frames on which the detector proposed more than one club with a head
    public var withSeveral: Int
    /// Of those, frames where another than the most confident is the club
    public var changed: Int
    /// Of `changed`, the frames where it is the club for lying where the club rested before the
    /// swing (`RestingClub`). Nil in inputs saved before 23 Nov 2026.
    public var changedAtRest: Int?
    /// Frames before the swing whose only mark was not the club, and lost it (`RestingClub`).
    /// Nil in inputs saved before 23 Nov 2026.
    public var notTheClubAtRest: Int?

    public init(withSeveral: Int = 0, changed: Int = 0, changedAtRest: Int? = nil, notTheClubAtRest: Int? = nil) {
        self.withSeveral = withSeveral
        self.changed = changed
        self.changedAtRest = changedAtRest
        self.notTheClubAtRest = notTheClubAtRest
    }
}
