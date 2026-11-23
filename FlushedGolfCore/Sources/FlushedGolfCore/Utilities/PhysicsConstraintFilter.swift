// MARK: - PhysicsConstraintFilter.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Gates club head detections by physical plausibility. All temporal limits are
// expressed in seconds, so the same swing sampled at 30, 60, 120 or 240 fps is
// judged identically. This is the first of the three operations in ClubTrailPostProcessor.

import CoreGraphics
import Foundation
import OSLog

// MARK: - PhysicsConstraintFilter

/// Filters club head detections by physical plausibility.
///
/// Five constraint checks (all in normalized 0-1 coordinates, time in seconds):
/// 1. **Club length bound** — club head must be `minClubRadius`–`maxClubRadius` from the pivot (grip/wrist)
/// 2. **Max displacement** — the jump from the last accepted position cannot exceed `jitterFloor + maxSpeed × Δt`
/// 3. **Phase-aware side constraint** — during toe-up, the club should be on the golfer's trail side
/// 4. **Angular velocity bound** — angular speed around the pivot must not exceed a phase-aware maximum
/// 5. **Direction continuity** — movement direction cannot reverse >120° between closely spaced samples
///
/// Two rules about *synthesised* detections (vision tracker, optical flow: anything not from the
/// detector), added 1 Nov 2026 after the owner's indoor clips:
/// - a synthesised detection that repeats the previous detection's position (within
///   `frozenRepeatEpsilon`) is a tracker that has lost the club and is rejected (`.frozenTracker`);
/// - an accepted synthesised detection never becomes the displacement reference. Only the
///   detector's own positions anchor the gate, so a tracker drifting on the background cannot
///   keep a wrong reference "fresh" and reject the real club when it reappears.
///
/// And a **consensus override** of the displacement check: when `consensusRunLength` consecutive
/// confident detector positions are each within the speed limit of one another but all fail the
/// displacement check against the reference, the reference was wrong (a low-confidence hit on the
/// hands, say) and the run is accepted and becomes the new reference. Without it, clip 1 of
/// 1 Nov 2026 rejected ten consecutive 0.71–0.92 detections at impact for the full
/// `referenceStaleAfter` because three 0.2–0.4 hits on the grip had anchored the gate.
///
/// Also computes a per-detection **plausibility score** (0.0–1.0) for accepted detections.
///
/// Pivot derivation priority: grip center → wrist midpoint → single wrist → previous pivot
public struct PhysicsConstraintFilter: Sendable {
    // MARK: - Configuration

    public struct Configuration: Sendable {
        /// Minimum club head distance from pivot (normalized). Below this, it's likely a grip/hand misdetection.
        public let minClubRadius: Float

        /// Maximum club head distance from pivot (normalized). Above this, it's a false positive.
        public let maxClubRadius: Float
        /// The furthest a head may lie from the pivot when the golfer's own reach is known, in
        /// this filter's measure (shares of the picture, across and down alike). Nil: `maxClubRadius`.
        ///
        /// `maxClubRadius` is half the picture whoever stands in it. At the range, with the
        /// golfer a third of the picture tall, no real head comes near it (none refused on the
        /// 69 range swings of 17 and 20 Nov 2026). At home on 22 Nov, with the golfer 0.45 of
        /// the picture, the club reads up to 0.63 when it lies across the picture: 579 heads on
        /// seven swings were refused as too far, a quarter of all the detector found. How long a
        /// club can read is already judged against the golfer, before this filter, by
        /// `ClubTrailPostProcessor.Reach`; the path stage sets this limit from that.
        public var reachLimit: Float?

        /// Maximum club head speed (normalized units per second). The displacement limit between
        /// two accepted samples is `displacementJitterFloor + maxSpeed × Δt`.
        ///
        /// 30 norm/s. Measured on the owner's 2019 down-the-line driver clip (iPhone XS Max,
        /// 1080p240, golfer ~3.5 m from the camera): the raw YOLO head reached 16 norm/s between
        /// consecutive frames at impact (pipeline frames 555–556) with confidence 0.86–0.93 and a
        /// smooth arc, and the old 8.5 limit stripped the head from frames 556–562, exactly the
        /// impact frames. Scaling 16 norm/s from that ~100 mph swing to a 125 mph swing gives
        /// 20 norm/s; 30 keeps a 1.5× margin. At 240 fps the per-frame limit is 0.02 + 30/240 =
        /// 0.145 of the frame, which still rejects jumps to another object. At sparse sampling
        /// `maxDisplacementCap` takes over. (8.5 reproduced the old 0.283-per-33-ms limit.)
        public let maxSpeed: Float

        /// Displacement allowed regardless of Δt (normalized). Covers detector jitter at dense sampling.
        public let displacementJitterFloor: Float

        /// Maximum allowed displacement regardless of Δt (normalized).
        public let maxDisplacementCap: Float

        /// Minimum wrist confidence to use for pivot derivation.
        public let minWristConfidence: Float

        /// Whether to enable phase-aware side constraint.
        public let enableSideConstraint: Bool

        /// How far past the shoulder (on the wrong side) to allow before rejecting (normalized).
        public let sideConstraintMargin: Float

        /// Whether to enable angular velocity constraint (check #4).
        public let enableAngularVelocityConstraint: Bool

        /// Whether to enable direction continuity constraint (check #5).
        public let enableDirectionContinuity: Bool

        /// Direction continuity is only meaningful between closely spaced samples. When the
        /// time since the last accepted sample exceeds this, the check is skipped.
        public let directionContinuityMaxDt: Float

        /// Once this much time has passed since the last accepted sample, the reference
        /// position is stale and a confident detection is accepted as a new reference
        /// (cascade-break). Prevents one early rejection from killing every later detection.
        public let referenceStaleAfter: Float

        /// Whether address exclusion zone is enabled. When true, cascade-break detections
        /// near the address position are rejected after the swing has progressed past address.
        /// This prevents YOLO false positives at the ball/tee from poisoning the trail.
        public let addressExclusionEnabled: Bool

        /// Radius around the address cluster center (normalized coords) within which
        /// cascade-break detections are rejected after the swing has progressed past address.
        public let addressExclusionRadius: CGFloat

        /// Confidence threshold for cascade-break acceptance. Detections below this
        /// confidence cannot reset a stale reference.
        public let cascadeBreakConfidenceThreshold: Float

        /// How long after the first detection to look for address-position samples (seconds).
        public let addressClusterWindow: Float

        /// A synthesised detection within this distance (normalized) of the previous detection is a
        /// frozen tracker and is rejected. 0.003 is a third of a 1080p pixel column; real motion
        /// between consecutive 240 fps frames in a swing is 0.005–0.07.
        public let frozenRepeatEpsilon: Float

        /// Consecutive confident detector positions, each within the speed limit of the previous one,
        /// that override a reference they all disagree with. 3 at 240 fps is 12 ms.
        public let consensusRunLength: Int

        public static let `default` = Configuration()

        public init(
            minClubRadius: Float = 0.04,
            maxClubRadius: Float = 0.50,
            maxSpeed: Float = 30,
            displacementJitterFloor: Float = 0.02,
            maxDisplacementCap: Float = 0.35,
            minWristConfidence: Float = 0.3,
            enableSideConstraint: Bool = true,
            sideConstraintMargin: Float = 0.05,
            enableAngularVelocityConstraint: Bool = true,
            enableDirectionContinuity: Bool = true,
            directionContinuityMaxDt: Float = 0.05,
            referenceStaleAfter: Float = 0.15,
            addressExclusionEnabled: Bool = true,
            addressExclusionRadius: CGFloat = 0.08,
            cascadeBreakConfidenceThreshold: Float = 0.5,
            addressClusterWindow: Float = 1.0,
            frozenRepeatEpsilon: Float = 0.003,
            consensusRunLength: Int = 3
        ) {
            self.frozenRepeatEpsilon = frozenRepeatEpsilon
            self.consensusRunLength = consensusRunLength
            self.minClubRadius = minClubRadius
            self.maxClubRadius = maxClubRadius
            self.maxSpeed = maxSpeed
            self.displacementJitterFloor = displacementJitterFloor
            self.maxDisplacementCap = maxDisplacementCap
            self.minWristConfidence = minWristConfidence
            self.enableSideConstraint = enableSideConstraint
            self.sideConstraintMargin = sideConstraintMargin
            self.enableAngularVelocityConstraint = enableAngularVelocityConstraint
            self.enableDirectionContinuity = enableDirectionContinuity
            self.directionContinuityMaxDt = directionContinuityMaxDt
            self.referenceStaleAfter = referenceStaleAfter
            self.addressExclusionEnabled = addressExclusionEnabled
            self.addressExclusionRadius = addressExclusionRadius
            self.cascadeBreakConfidenceThreshold = cascadeBreakConfidenceThreshold
            self.addressClusterWindow = addressClusterWindow
        }

        /// The checks that hold for any camera view and need no handedness or phase label: club
        /// length from the pivot, speed, frozen trackers. The side, angular-velocity,
        /// direction-continuity and address-exclusion checks are off. Down the line they are
        /// meaningless (screen X is the depth axis); face-on they rest on guesses that have been
        /// wrong on real footage (see `ClubTrailPostProcessor.Configuration.standard`).
        public static let viewIndependent = Configuration(
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            addressExclusionEnabled: false
        )

        /// The former name of `viewIndependent`
        public static let downTheLine = viewIndependent
    }

    // MARK: - Types

    /// Reason a detection was rejected.
    public enum RejectionReason: Sendable, CustomStringConvertible {
        case tooCloseToWrist(radius: Float)
        case tooFarFromWrist(radius: Float)
        case excessiveDisplacement(displacement: Float, limit: Float)
        case wrongSideForPhase(phase: String, clubX: Float, shoulderMidX: Float)
        case excessiveAngularVelocity(angularVelocity: Float, limit: Float, phase: String)
        case directionReversal(dotProduct: Float)
        case addressExclusionZone(distance: Float, radius: Float, highestPhase: String)
        /// A synthesised (tracker) detection repeating the previous detection's position.
        case frozenTracker(repeatOfFrame: Int, distance: Float)

        public var description: String {
            switch self {
            case let .frozenTracker(frame, distance):
                "Frozen tracker (repeats frame \(frame) within \(String(format: "%.4f", distance)))"
            case let .tooCloseToWrist(r):
                "Too close to pivot (r=\(String(format: "%.3f", r)))"
            case let .tooFarFromWrist(r):
                "Too far from pivot (r=\(String(format: "%.3f", r)))"
            case let .excessiveDisplacement(d, limit):
                "Displacement \(String(format: "%.3f", d)) > limit \(String(format: "%.3f", limit))"
            case let .wrongSideForPhase(phase, clubX, shoulderMidX):
                "Wrong side for \(phase) (club x=\(String(format: "%.3f", clubX)), shoulder x=\(String(format: "%.3f", shoulderMidX)))"
            case let .excessiveAngularVelocity(omega, limit, phase):
                "Angular velocity \(String(format: "%.1f", omega)) rad/s > limit \(String(format: "%.1f", limit)) (\(phase))"
            case let .directionReversal(dot):
                "Direction reversal (dot=\(String(format: "%.2f", dot)), threshold=-0.5)"
            case let .addressExclusionZone(dist, radius, phase):
                "Address exclusion zone (dist=\(String(format: "%.3f", dist)) < radius=\(String(format: "%.3f", radius)), highest phase=\(phase))"
            }
        }

        /// Stable short name for grouping in logs and reports.
        public var kind: String {
            switch self {
            case .tooCloseToWrist: "tooClose"
            case .tooFarFromWrist: "tooFar"
            case .excessiveDisplacement: "displacement"
            case .wrongSideForPhase: "wrongSide"
            case .excessiveAngularVelocity: "angularVelocity"
            case .directionReversal: "directionReversal"
            case .addressExclusionZone: "addressZone"
            case .frozenTracker: "frozenTracker"
            }
        }
    }

    /// A detection that was rejected with its reason.
    public struct RejectedDetection: Sendable {
        public let frameIndex: Int
        public let position: CGPoint
        public let reason: RejectionReason
    }

    /// Per-detection plausibility score for accepted detections.
    public struct ScoredDetection: Sendable {
        public let frameIndex: Int
        /// Physics plausibility: 1.0 = perfect, 0.0 = barely passed.
        /// Composed from radius, displacement, and direction continuity sub-scores.
        public let plausibilityScore: Float
    }

    /// Result of filtering a sequence of detections.
    public struct FilterResult: Sendable {
        /// Frame indices that passed all checks (in original order).
        public let acceptedFrameIndices: [Int]

        /// Detections that were rejected with reasons.
        public let rejected: [RejectedDetection]

        /// Number of detections that had no pivot available (passed through unfiltered).
        public let noPivotCount: Int

        /// Plausibility scores for each accepted detection. Same order as `acceptedFrameIndices`.
        public let scoredDetections: [ScoredDetection]

        public var acceptedCount: Int {
            acceptedFrameIndices.count
        }

        public var rejectedCount: Int {
            rejected.count
        }
    }

    /// Input detection for filtering.
    public struct Detection: Sendable {
        public let frameIndex: Int
        /// Presentation time in seconds. Every temporal limit is computed from this, never from frame indices.
        public let timestamp: TimeInterval
        public let clubHeadCenter: CGPoint
        public let confidence: Float
        /// Grip center from YOLO keypoints (preferred pivot).
        public let gripCenter: CGPoint?
        /// Left wrist from body pose.
        public let leftWrist: CGPoint?
        public let leftWristConfidence: Float
        /// Right wrist from body pose.
        public let rightWrist: CGPoint?
        public let rightWristConfidence: Float
        /// Shoulder midpoint X (body midline, display space) for the face-on side constraint;
        /// nil for down-the-line.
        public let shoulderMidX: Float?
        /// Current swing phase (nil if unknown).
        public let phase: SwingPhase?
        /// True for positions that did not come from the detector (vision tracker, optical flow).
        /// They are checked like any detection but never anchor the displacement reference,
        /// and a repeat of the previous position is rejected as a frozen tracker.
        public let isSynthesised: Bool
        /// A detector head the motion stage's path holds (`MotionHeadFinder.Path.held`): never
        /// dropped as too close to the hands
        public let heldByMotionPath: Bool

        public init(
            frameIndex: Int,
            timestamp: TimeInterval,
            clubHeadCenter: CGPoint,
            confidence: Float,
            gripCenter: CGPoint? = nil,
            leftWrist: CGPoint? = nil,
            leftWristConfidence: Float = 0,
            rightWrist: CGPoint? = nil,
            rightWristConfidence: Float = 0,
            shoulderMidX: Float? = nil,
            phase: SwingPhase? = nil,
            isSynthesised: Bool = false,
            heldByMotionPath: Bool = false
        ) {
            self.isSynthesised = isSynthesised
            self.heldByMotionPath = heldByMotionPath
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.clubHeadCenter = clubHeadCenter
            self.confidence = confidence
            self.gripCenter = gripCenter
            self.leftWrist = leftWrist
            self.leftWristConfidence = leftWristConfidence
            self.rightWrist = rightWrist
            self.rightWristConfidence = rightWristConfidence
            self.shoulderMidX = shoulderMidX
            self.phase = phase
        }
    }

    // MARK: - Properties

    public let configuration: Configuration
    public let handedness: GolferHandedness

    // MARK: - Initialization

    public init(
        configuration: Configuration = .default,
        handedness: GolferHandedness = .rightHanded
    ) {
        self.configuration = configuration
        self.handedness = handedness
    }

    // MARK: - Public Methods

    /// Filter a sequence of club head detections by physical constraints.
    ///
    /// Detections are checked in time order. The displacement check uses the
    /// last *accepted* position and timestamp as reference (not the last input).
    ///
    /// - Parameter detections: Detections sorted by frame index / timestamp.
    /// - Returns: Filter result with accepted indices, rejected detections, and plausibility scores.
    /// The fastest a real club head crosses the picture, normalized units a second (it reached 16
    /// at impact on the clip the speed limit was set from)
    static let fastestHead: Float = 20

    public func filter(_ detections: [Detection]) -> FilterResult {
        guard !detections.isEmpty else {
            return FilterResult(acceptedFrameIndices: [], rejected: [], noPivotCount: 0, scoredDetections: [])
        }

        // The cap on a jump whatever the time between: `maxDisplacementCap`, or as far as a real
        // head goes between two frames where the frames themselves are far apart. On a clip at 24
        // frames a second that is most of the picture, and with the cap at 0.35 the gate dropped
        // the true heads either side of impact (16 Nov 2026). A 240 clip keeps 0.35.
        let gaps = zip(detections, detections.dropFirst()).map { Float($1.timestamp - $0.timestamp) }.filter { $0 > 1e-6 }.sorted()
        let finest = gaps.isEmpty ? 0 : gaps[gaps.count / 20]
        let displacementCap = max(configuration.maxDisplacementCap, Self.fastestHead * finest)

        var acceptedIndices: [Int] = []
        var scored: [ScoredDetection] = []
        var rejected: [RejectedDetection] = []
        var noPivotCount = 0
        var lastAcceptedPosition: CGPoint?
        var lastAcceptedTimestamp: TimeInterval?
        var lastPivot: CGPoint?
        // Last movement direction for direction continuity (check #5)
        var lastDirection: (dx: Float, dy: Float)?
        // Radii for median computation (used in scoring)
        var acceptedRadii: [Float] = []
        // Last angle relative to pivot for angular velocity (check #4)
        var lastAngle: Float?
        var lastAngleTimestamp: TimeInterval?
        var lastAnglePivot: CGPoint?
        // Highest swing phase seen (for address exclusion zone)
        var highestPhaseRawValue: Int = 0
        // Previous input position, any source: a synthesised repeat of it is a frozen tracker.
        var previousDetection: Detection?
        // Confident detector positions rejected for displacement that agree with one another.
        // When the run reaches `consensusRunLength` the reference was wrong and the run is accepted.
        var pendingRun: [(detection: Detection, radius: Float)] = []

        // Address cluster center from the first second of address-like detections.
        // Used to reject cascade-break false positives at the ball/tee position
        // during fast swing phases where YOLO detects the stationary address-area
        // object instead of the motion-blurred club head.
        let addressClusterCenter: CGPoint? = {
            guard configuration.addressExclusionEnabled, let first = detections.first else { return nil }
            var positions: [CGPoint] = []
            let maxSamples = 10
            for det in detections {
                guard Float(det.timestamp - first.timestamp) <= configuration.addressClusterWindow else { break }
                if det.phase == nil || det.phase == .address || det.phase == .background {
                    positions.append(det.clubHeadCenter)
                }
                if positions.count >= maxSamples { break }
                // Stop collecting once we see a swing phase
                if let p = det.phase, p.rawValue >= SwingPhase.toeUp.rawValue { break }
            }
            guard positions.count >= 3 else { return nil }
            let avgX = positions.map(\.x).reduce(0, +) / CGFloat(positions.count)
            let avgY = positions.map(\.y).reduce(0, +) / CGFloat(positions.count)
            return CGPoint(x: avgX, y: avgY)
        }()

        for detection in detections {
            // Frozen tracker: a synthesised position that repeats the previous input position.
            // Vision tracking returns its last box with decaying confidence once the club has left
            // it, and optical flow at a background point moves nothing; both look exactly like this.
            if detection.isSynthesised, let previous = previousDetection {
                let fdx = Float(detection.clubHeadCenter.x - previous.clubHeadCenter.x)
                let fdy = Float(detection.clubHeadCenter.y - previous.clubHeadCenter.y)
                let repeatDistance = sqrtf(fdx * fdx + fdy * fdy)
                if repeatDistance < configuration.frozenRepeatEpsilon {
                    rejected.append(RejectedDetection(
                        frameIndex: detection.frameIndex,
                        position: detection.clubHeadCenter,
                        reason: .frozenTracker(repeatOfFrame: previous.frameIndex, distance: repeatDistance)
                    ))
                    previousDetection = detection
                    continue
                }
            }
            previousDetection = detection
            // Derive pivot point: grip → wrist midpoint → single wrist → previous pivot
            let pivot = derivePivot(from: detection, fallback: lastPivot)

            guard let currentPivot = pivot else {
                // No pivot available — pass through unfiltered with neutral score
                noPivotCount += 1
                acceptedIndices.append(detection.frameIndex)
                scored.append(ScoredDetection(frameIndex: detection.frameIndex, plausibilityScore: 0.5))
                lastAcceptedPosition = detection.clubHeadCenter
                lastAcceptedTimestamp = detection.timestamp
                continue
            }
            lastPivot = currentPivot

            // Check 1: Club length bound
            let dx = Float(detection.clubHeadCenter.x - currentPivot.x)
            let dy = Float(detection.clubHeadCenter.y - currentPivot.y)
            let radius = sqrtf(dx * dx + dy * dy)

            // A head this near the hands is usually the hands. Not when the motion stage's path
            // holds it: from behind, at the top of the backswing, the club points at the camera
            // and its head is drawn just above the hands. On the range swings of 17 and 20 Nov
            // 2026 the path held 19 of the 195 heads this check dropped: 18 at the top, and one
            // of the 104 marks on the hands in the backswing and downswing.
            if radius < configuration.minClubRadius, !detection.heldByMotionPath {
                rejected.append(RejectedDetection(
                    frameIndex: detection.frameIndex,
                    position: detection.clubHeadCenter,
                    reason: .tooCloseToWrist(radius: radius)
                ))
                continue
            }

            if radius > (configuration.reachLimit ?? configuration.maxClubRadius) {
                rejected.append(RejectedDetection(
                    frameIndex: detection.frameIndex,
                    position: detection.clubHeadCenter,
                    reason: .tooFarFromWrist(radius: radius)
                ))
                continue
            }

            // Check 2: Max displacement from last accepted position, scaled by elapsed time
            var displacement: Float = 0
            var displacementLimit: Float = displacementCap
            var dtSinceAccepted: Float = .infinity
            if let lastPos = lastAcceptedPosition, let lastTime = lastAcceptedTimestamp {
                dtSinceAccepted = max(0, Float(detection.timestamp - lastTime))
                let ddx = Float(detection.clubHeadCenter.x - lastPos.x)
                let ddy = Float(detection.clubHeadCenter.y - lastPos.y)
                displacement = sqrtf(ddx * ddx + ddy * ddy)

                displacementLimit = min(
                    configuration.displacementJitterFloor + configuration.maxSpeed * dtSinceAccepted,
                    displacementCap
                )

                if displacement > displacementLimit {
                    // CASCADE-BREAK: once the reference is older than `referenceStaleAfter`,
                    // a confident detection becomes the new reference. Otherwise every later
                    // detection would be compared against a position from long ago.
                    //
                    // Phase-aware confidence gate: relax during impact/downswing where
                    // motion blur drops YOLO confidence to 0.30-0.40 but detections are valid.
                    let effectiveCascadeThreshold: Float = {
                        if let phase = detection.phase,
                           phase == .midDownswing || phase == .impact || phase == .followThrough {
                            return min(configuration.cascadeBreakConfidenceThreshold, 0.30)
                        }
                        return configuration.cascadeBreakConfidenceThreshold
                    }()
                    if dtSinceAccepted >= configuration.referenceStaleAfter,
                       detection.confidence >= effectiveCascadeThreshold {
                        // ADDRESS EXCLUSION ZONE: after early backswing, reject cascade-break
                        // candidates near the address cluster (likely ball/tee false positive).
                        if configuration.addressExclusionEnabled,
                           highestPhaseRawValue >= SwingPhase.midBackswing.rawValue,
                           let addrCenter = addressClusterCenter {
                            let addrDx = Float(detection.clubHeadCenter.x - addrCenter.x)
                            let addrDy = Float(detection.clubHeadCenter.y - addrCenter.y)
                            let addrDist = sqrtf(addrDx * addrDx + addrDy * addrDy)
                            if addrDist < Float(configuration.addressExclusionRadius) {
                                rejected.append(RejectedDetection(
                                    frameIndex: detection.frameIndex,
                                    position: detection.clubHeadCenter,
                                    reason: .addressExclusionZone(
                                        distance: addrDist,
                                        radius: Float(configuration.addressExclusionRadius),
                                        highestPhase: SwingPhase(rawValue: highestPhaseRawValue)?.displayName ?? "unknown"
                                    )
                                ))
                                continue
                            }
                        }

                        // PHASE-AWARE GUARD: the club cannot return to address during an active swing.
                        if highestPhaseRawValue >= SwingPhase.midBackswing.rawValue,
                           let phase = detection.phase,
                           phase == .address || phase == .background {
                            rejected.append(RejectedDetection(
                                frameIndex: detection.frameIndex,
                                position: detection.clubHeadCenter,
                                reason: .addressExclusionZone(
                                    distance: 0,
                                    radius: Float(configuration.addressExclusionRadius),
                                    highestPhase: SwingPhase(rawValue: highestPhaseRawValue)?.displayName ?? "unknown"
                                )
                            ))
                            continue
                        }

                        // New reference: direction and angular references are meaningless after a gap
                        lastDirection = nil
                        lastAngle = nil
                        lastAngleTimestamp = nil
                        lastAnglePivot = nil
                        // Fall through to remaining checks (radius already passed)
                    } else {
                        rejected.append(RejectedDetection(
                            frameIndex: detection.frameIndex,
                            position: detection.clubHeadCenter,
                            reason: .excessiveDisplacement(displacement: displacement, limit: displacementLimit)
                        ))

                        // CONSENSUS OVERRIDE: confident detector positions that agree with one
                        // another but not with the reference. Synthesised positions never count.
                        if !detection.isSynthesised, detection.confidence >= effectiveCascadeThreshold {
                            if let last = pendingRun.last {
                                let runDt = Float(detection.timestamp - last.detection.timestamp)
                                let rdx = Float(detection.clubHeadCenter.x - last.detection.clubHeadCenter.x)
                                let rdy = Float(detection.clubHeadCenter.y - last.detection.clubHeadCenter.y)
                                let runDisplacement = sqrtf(rdx * rdx + rdy * rdy)
                                let runLimit = min(
                                    configuration.displacementJitterFloor + configuration.maxSpeed * max(runDt, 0),
                                    displacementCap
                                )
                                let consistent = runDt > 0 && runDt <= configuration.directionContinuityMaxDt && runDisplacement <= runLimit
                                if consistent {
                                    pendingRun.append((detection, radius))
                                } else {
                                    pendingRun = [(detection, radius)]
                                }
                            } else {
                                pendingRun = [(detection, radius)]
                            }

                            if pendingRun.count >= configuration.consensusRunLength {
                                let runFrames = Set(pendingRun.map(\.detection.frameIndex))
                                rejected.removeAll { runFrames.contains($0.frameIndex) }
                                for member in pendingRun {
                                    acceptedIndices.append(member.detection.frameIndex)
                                    // The run passed every check except displacement against a reference it has
                                    // just replaced; it carries the floor score a bare displacement pass would get.
                                    scored.append(ScoredDetection(frameIndex: member.detection.frameIndex, plausibilityScore: 0.5))
                                    acceptedRadii.append(member.radius)
                                    if let phase = member.detection.phase {
                                        highestPhaseRawValue = max(highestPhaseRawValue, phase.rawValue)
                                    }
                                }
                                let newest = pendingRun[pendingRun.count - 1].detection
                                let previousMember = pendingRun[pendingRun.count - 2].detection
                                lastDirection = (
                                    dx: Float(newest.clubHeadCenter.x - previousMember.clubHeadCenter.x),
                                    dy: Float(newest.clubHeadCenter.y - previousMember.clubHeadCenter.y)
                                )
                                lastAcceptedPosition = newest.clubHeadCenter
                                lastAcceptedTimestamp = newest.timestamp
                                lastAngle = nil
                                lastAngleTimestamp = nil
                                lastAnglePivot = nil
                                pendingRun.removeAll()
                            }
                        } else {
                            pendingRun.removeAll()
                        }
                        continue
                    }
                }
            }

            // Check 3: Phase-aware side constraint
            if configuration.enableSideConstraint,
               let phase = detection.phase,
               let shoulderMidX = detection.shoulderMidX {
                if let rejection = checkSideConstraint(
                    clubX: Float(detection.clubHeadCenter.x),
                    shoulderMidX: shoulderMidX,
                    phase: phase
                ) {
                    rejected.append(RejectedDetection(
                        frameIndex: detection.frameIndex,
                        position: detection.clubHeadCenter,
                        reason: rejection
                    ))
                    continue
                }
            }

            // Check 4: Angular velocity bound
            let currentAngle = atan2f(dy, dx)
            if configuration.enableAngularVelocityConstraint,
               let prevAngle = lastAngle,
               let prevAngleTime = lastAngleTimestamp,
               let prevPivot = lastAnglePivot {
                let dt = Float(detection.timestamp - prevAngleTime)

                // Also check the pivot hasn't jumped too far (then the angular comparison is unreliable)
                let pivotDx = Float(currentPivot.x - prevPivot.x)
                let pivotDy = Float(currentPivot.y - prevPivot.y)
                let pivotDist = sqrtf(pivotDx * pivotDx + pivotDy * pivotDy)
                let pivotStable = pivotDist < 0.1 // Pivot shouldn't jump >10% of frame

                if dt > 0.0005, pivotStable {
                    // Angular displacement, handling wraparound
                    var angleDiff = currentAngle - prevAngle
                    if angleDiff > .pi { angleDiff -= 2 * .pi }
                    if angleDiff < -.pi { angleDiff += 2 * .pi }
                    let angularVelocity = abs(angleDiff / dt)

                    let maxOmega = maxAngularVelocity(for: detection.phase)
                    if angularVelocity > maxOmega {
                        rejected.append(RejectedDetection(
                            frameIndex: detection.frameIndex,
                            position: detection.clubHeadCenter,
                            reason: .excessiveAngularVelocity(
                                angularVelocity: angularVelocity,
                                limit: maxOmega,
                                phase: detection.phase?.displayName ?? "unknown"
                            )
                        ))
                        continue
                    }
                }
            }

            // Check 5: Direction continuity (only between closely spaced samples)
            var directionDot: Float = 1.0
            if configuration.enableDirectionContinuity,
               dtSinceAccepted <= configuration.directionContinuityMaxDt,
               let lastPos = lastAcceptedPosition,
               let prevDir = lastDirection {
                let ddx = Float(detection.clubHeadCenter.x - lastPos.x)
                let ddy = Float(detection.clubHeadCenter.y - lastPos.y)
                let dist = sqrtf(ddx * ddx + ddy * ddy)

                // Only check direction if there's meaningful movement
                if dist > 0.01 {
                    let curDirX = ddx / dist
                    let curDirY = ddy / dist
                    let prevLen = sqrtf(prevDir.dx * prevDir.dx + prevDir.dy * prevDir.dy)

                    if prevLen > 0 {
                        let prevNormX = prevDir.dx / prevLen
                        let prevNormY = prevDir.dy / prevLen
                        directionDot = prevNormX * curDirX + prevNormY * curDirY

                        // cos(120°) = -0.5 → reject if direction reversed >120°
                        if directionDot < -0.5 {
                            rejected.append(RejectedDetection(
                                frameIndex: detection.frameIndex,
                                position: detection.clubHeadCenter,
                                reason: .directionReversal(dotProduct: directionDot)
                            ))
                            continue
                        }
                    }
                }
            }

            // All checks passed — compute plausibility score
            let medianRadius = acceptedRadii.isEmpty
                ? (configuration.minClubRadius + configuration.maxClubRadius) / 2
                : acceptedRadii.sorted()[acceptedRadii.count / 2]
            let radiusScore = max(0, 1.0 - abs(radius - medianRadius) / configuration.maxClubRadius)
            let displacementScore = displacementLimit > 0
                ? max(0, 1.0 - displacement / displacementLimit)
                : 1.0
            let directionScore = (directionDot + 1.0) / 2.0 // Map [-1,1] to [0,1]
            let plausibility = min(radiusScore, displacementScore) * directionScore

            acceptedIndices.append(detection.frameIndex)
            scored.append(ScoredDetection(
                frameIndex: detection.frameIndex,
                plausibilityScore: plausibility
            ))
            acceptedRadii.append(radius)

            // Track swing progression for address exclusion zone
            if let phase = detection.phase {
                highestPhaseRawValue = max(highestPhaseRawValue, phase.rawValue)
            }

            // An accepted detection ends any pending consensus run.
            pendingRun.removeAll()

            // Update tracking state for next iteration. Synthesised positions are kept as points
            // but never become the reference: only the detector anchors the gate.
            guard !detection.isSynthesised else { continue }
            if let lastPos = lastAcceptedPosition {
                let ddx = Float(detection.clubHeadCenter.x - lastPos.x)
                let ddy = Float(detection.clubHeadCenter.y - lastPos.y)
                let dist = sqrtf(ddx * ddx + ddy * ddy)
                if dist > 0.005 {
                    lastDirection = (dx: ddx, dy: ddy)
                }
            }
            lastAcceptedPosition = detection.clubHeadCenter
            lastAcceptedTimestamp = detection.timestamp
            lastAngle = currentAngle
            lastAngleTimestamp = detection.timestamp
            lastAnglePivot = currentPivot
        }

        return FilterResult(
            acceptedFrameIndices: acceptedIndices,
            rejected: rejected,
            noPivotCount: noPivotCount,
            scoredDetections: scored
        )
    }

    // MARK: - Pivot

    /// Derive the pivot point (approximate wrist/grip position).
    ///
    /// Priority: grip center → wrist midpoint → single wrist → fallback (previous pivot).
    static func derivePivot(
        gripCenter: CGPoint?,
        leftWrist: CGPoint?,
        leftWristConfidence: Float,
        rightWrist: CGPoint?,
        rightWristConfidence: Float,
        minWristConfidence: Float,
        fallback: CGPoint?
    ) -> CGPoint? {
        // Best: grip center from YOLO keypoints
        if let grip = gripCenter {
            return grip
        }

        // Good: midpoint of both wrists
        let leftValid = leftWristConfidence >= minWristConfidence
        let rightValid = rightWristConfidence >= minWristConfidence

        if leftValid, rightValid, let lw = leftWrist, let rw = rightWrist {
            return CGPoint(x: (lw.x + rw.x) / 2, y: (lw.y + rw.y) / 2)
        }

        // Acceptable: single wrist
        if leftValid, let lw = leftWrist {
            return lw
        }
        if rightValid, let rw = rightWrist {
            return rw
        }

        // Fallback: previous pivot
        return fallback
    }

    private func derivePivot(from detection: Detection, fallback: CGPoint?) -> CGPoint? {
        Self.derivePivot(
            gripCenter: detection.gripCenter,
            leftWrist: detection.leftWrist,
            leftWristConfidence: detection.leftWristConfidence,
            rightWrist: detection.rightWrist,
            rightWristConfidence: detection.rightWristConfidence,
            minWristConfidence: configuration.minWristConfidence,
            fallback: fallback
        )
    }

    // MARK: - Private Methods

    /// Maximum angular velocity (rad/s) for a given swing phase, with 1.5x safety margin.
    ///
    /// Derived from: max amateur club speed ~120mph = 54m/s.
    /// At ~1m arm length → peak angular velocity ~54 rad/s.
    /// Safety margin: 1.5x to avoid rejecting valid fast swings.
    private func maxAngularVelocity(for phase: SwingPhase?) -> Float {
        guard let phase else { return 90.0 } // Generous default
        switch phase {
        case .address, .background: return 7.5 // Nearly static
        case .toeUp: return 22.5 // Slow takeaway
        case .midBackswing: return 37.5 // Moderate
        case .top: return 15.0 // Transition
        case .midDownswing: return 105.0 // Fast
        case .impact: return 120.0 // Peak speed
        case .followThrough: return 90.0 // Decelerating
        case .finish: return 22.5 // Slowing to stop
        }
    }

    /// Check the phase-aware side constraint (off in the pipeline: `Configuration.viewIndependent`).
    ///
    /// During toe-up (the first part of the backswing) the club should be on the golfer's trail
    /// side. No other phase is checked. Face-on means the camera looks at the golfer's face, so
    /// the image is the golfer's mirror: a right-hander's trail side is **screen left**. Before
    /// 17 Nov 2026 this check had the sides swapped and rejected every correct backswing head on
    /// screen left (owner's 15 Nov face-on driver, frames 592–640). Later phases have no fixed
    /// side face-on: the head crosses over late in the backswing, points at the target at the
    /// top, and wraps behind the head within ~0.15 s of impact; checking them on that clip
    /// rejected only correct heads (3 late in the backswing, 12 in the follow-through).
    ///
    /// The reference is the shoulder midpoint (body midline). It only rejects when the club is
    /// more than `sideConstraintMargin` past the midline on the lead side.
    private func checkSideConstraint(
        clubX: Float,
        shoulderMidX: Float,
        phase: SwingPhase
    ) -> RejectionReason? {
        guard phase == .toeUp else { return nil }
        // Screen direction of the trail side: -1 = screen left (right-hander), +1 = screen right
        let trailSign: Float = handedness == .rightHanded ? -1 : 1
        let towardsTrail = (clubX - shoulderMidX) * trailSign
        if towardsTrail < -configuration.sideConstraintMargin {
            return .wrongSideForPhase(phase: phase.displayName, clubX: clubX, shoulderMidX: shoulderMidX)
        }
        return nil
    }
}
