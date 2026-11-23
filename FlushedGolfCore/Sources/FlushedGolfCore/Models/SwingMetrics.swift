// MARK: - SwingMetrics.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core swing metrics from biomechanical analysis
// V2: Add ground reaction force estimates
// V3: Add comparative metrics against pro database

import Foundation
import simd

// MARK: - NaN Sanitization Helpers

/// Converts NaN/Inf Float values to nil to prevent JSON encoding failures.
/// JSON doesn't support NaN/Inf, so these must be filtered before encoding.
@inline(__always)
private func sanitize(_ value: Float?) -> Float? {
    guard let v = value, v.isFinite else { return nil }
    return v
}

/// Converts NaN/Inf Float values to a default (0) for non-optional properties.
@inline(__always)
private func sanitize(_ value: Float, default defaultValue: Float = 0) -> Float {
    value.isFinite ? value : defaultValue
}

// MARK: - SwingMetrics

/// Comprehensive golf swing metrics derived from 3D pose analysis.
///
/// All metrics are calculated using deterministic geometry and physics-based
/// algorithms. No machine learning is used for metric calculation - only
/// for initial pose estimation.
///
/// # Metric Categories
/// 1. **Rotational Metrics** - Hip/shoulder turn, X-factor, separation
/// 2. **Timing Metrics** - Tempo, phase durations, sequencing
/// 3. **Postural Metrics** - Spine angle, tilt, sway/slide
/// 4. **Plane Metrics** - Hand path, club path deviation
/// 5. **Speed Metrics** - Club head speed, hand speed, rotational velocities
///
/// # Research References
/// - TPI (Titleist Performance Institute) research on swing mechanics
/// - Sportsbox AI 3D motion capture studies
/// - TrackMan/Foresight launch monitor correlation data
public struct SwingMetrics: Identifiable, Codable, Sendable, Equatable {
    // MARK: - Identification

    /// Unique identifier for this metrics instance
    public let id: UUID

    /// Timestamp when metrics were computed
    public let computedAt: Date

    /// Source swing session ID
    public let swingSessionId: UUID?

    // MARK: - Swing Phase Detection

    /// Detected swing phases with frame indices
    public private(set) var phases: SwingPhases

    /// Total swing duration in seconds
    public private(set) var totalDuration: TimeInterval

    // MARK: - Rotational Metrics (Degrees)

    /// Hip rotation at address (baseline, typically ~0°)
    public let hipRotationAtAddress: Float

    /// Hip rotation at top of backswing
    /// Pro standard: 45° closed (away from target)
    public let hipRotationAtTop: Float

    /// Hip rotation at impact
    /// Pro standard: 36° open (toward target)
    /// Amateur average: 19.5° open
    public let hipRotationAtImpact: Float

    /// Peak hip rotational velocity (degrees/second)
    /// Occurs during transition, typically 350-550°/s for pros
    public let peakHipRotationalVelocity: Float

    /// Frame index of peak hip rotation velocity
    public let peakHipVelocityFrame: Int

    /// Shoulder rotation at address (baseline, typically ~0°)
    public let shoulderRotationAtAddress: Float

    /// Shoulder rotation at top of backswing
    /// Pro standard: 90° or more
    public let shoulderRotationAtTop: Float

    /// Shoulder rotation at impact
    public let shoulderRotationAtImpact: Float

    /// Peak shoulder rotational velocity (degrees/second)
    /// Typically follows peak hip velocity by 0.05-0.1 seconds
    public let peakShoulderRotationalVelocity: Float

    /// Frame index of peak shoulder rotation velocity
    public let peakShoulderVelocityFrame: Int

    // MARK: - X-Factor (Shoulder-Hip Separation)

    /// X-Factor at address (baseline)
    public let xFactorAtAddress: Float

    /// X-Factor at top of backswing (shoulder turn - hip turn)
    /// Pro average: ~45°
    /// Amateur average: ~25°
    ///
    /// Research: X-Factor is the primary predictor of club head speed.
    /// Every 1° increase in X-Factor correlates with ~1.5 mph increase
    /// in club head speed (TPI research).
    public let xFactorAtTop: Float

    /// X-Factor stretch: Maximum X-Factor during early downswing
    /// Often 5-10° greater than X-Factor at top due to hip
    /// leading the downswing while shoulders continue back momentarily.
    public let xFactorStretch: Float

    /// X-Factor at impact
    public let xFactorAtImpact: Float

    // MARK: - Postural Metrics (Degrees)

    /// Spine tilt at address (forward bend)
    /// Typical range: 30-40° from vertical
    public let spineTiltAtAddress: Float

    /// Spine tilt at impact
    /// Should maintain within 5° of address for consistency
    public let spineTiltAtImpact: Float

    /// Change in spine tilt from address to impact
    /// Positive = more bent over, Negative = standing up (loss of posture)
    ///
    /// Pro standard: ±5° change
    /// Fault threshold: >8° indicates loss of posture
    public let spineTiltChange: Float

    /// Spine side bend at address
    public let spineSideBendAtAddress: Float

    /// Spine side bend at impact
    /// Pros typically have 10-15° away from target at impact
    public let spineSideBendAtImpact: Float

    /// Lateral sway at top (pelvis movement away from target)
    /// Measured as ratio of hip width at address (dimensionless).
    /// CaddieSet normative range: mean ≈ -0.5 (negative = away from target).
    public let swayAtTop: Float

    /// Lateral slide at impact (pelvis movement toward target)
    /// Measured as ratio of hip width at address (dimensionless).
    /// CaddieSet normative range: mean ≈ 0.3 (positive = toward target).
    public let slideAtImpact: Float

    /// Vertical hip lift at impact (compared to address)
    /// Positive = hips rising (early extension)
    /// Ideal: within 1 inch of address position
    public let hipLiftAtImpact: Float

    /// Vertical head movement from address to impact (hip-width ratio).
    /// Positive = head moved up, negative = head dropped.
    /// Threshold: magnitude > 0.8 hip-widths triggers fault.
    public let headMovementVertical: Float?

    /// Lateral head movement from address to impact (hip-width ratio).
    /// Positive = toward target, negative = away.
    /// Threshold: magnitude > 0.6 hip-widths triggers fault.
    public let headMovementLateral: Float?

    // MARK: - Timing Metrics

    /// Backswing duration in seconds
    /// Pro average: ~0.8 seconds
    public private(set) var backswingDuration: TimeInterval

    /// Downswing duration in seconds
    /// Pro average: ~0.28 seconds
    public private(set) var downswingDuration: TimeInterval

    /// Tempo ratio (backswing / downswing)
    /// Ideal: 3:1 (range 2.5:1 to 3.5:1)
    ///
    /// Research: Consistent tempo is more important than specific ratio.
    /// Tour players maintain their ratio within ±10% swing to swing.
    public private(set) var tempoRatio: Float

    /// Time from peak hip velocity to impact (seconds)
    /// Ideal: 0.10-0.15 seconds
    public let hipLeadTime: Float

    /// Time from peak shoulder velocity to impact (seconds)
    /// Should occur after hip peak
    public let shoulderLeadTime: Float

    // MARK: - Kinematic Sequence

    /// Sequence quality score (0-100)
    /// Measures proper proximal-to-distal sequencing:
    /// Hips → Torso → Arms → Club
    ///
    /// Research: Proper sequencing is the hallmark of efficient
    /// energy transfer. Pros score 80+, amateurs average 50-60.
    public let kinematicSequenceScore: Float

    /// Order of peak velocities during downswing
    /// Ideal order: [.hips, .torso, .arms, .club]
    public let peakVelocityOrder: [BodySegment]

    /// Whether the sequence is properly ordered
    public var isProperSequence: Bool {
        let ideal: [BodySegment] = [.hips, .torso, .arms, .club]
        return peakVelocityOrder == ideal
    }

    // MARK: - Speed Metrics

    /// Estimated hand speed at impact (mph)
    public let handSpeedAtImpact: Float?

    /// Estimated peak hand speed during downswing (mph)
    public let peakHandSpeed: Float?

    /// Club head speed at impact (mph) - if club tracking available
    /// V2: Populated when club detection model is active
    public let clubHeadSpeedAtImpact: Float?

    /// Peak club head speed (mph)
    public let peakClubHeadSpeed: Float?

    // MARK: - Full Kinetic Sequence Data (Time Series)

    /// Full array of hip rotational velocities (deg/s) for charting
    public let hipVelocities: [Float]?

    /// Full array of shoulder/torso rotational velocities (deg/s) for charting
    public let shoulderVelocities: [Float]?

    /// Full array of arm/hand rotational velocities (deg/s) for charting
    public let armVelocities: [Float]?

    /// Full array of club rotational velocities (deg/s) for charting
    public let clubVelocities: [Float]?

    // MARK: - Impact Location

    /// Calculated impact location on club face
    public let impactLocation: ImpactLocationCalculator.ImpactResult?

    // MARK: - Swing Plane Metrics

    /// Hand path plane angle at address (degrees from horizontal)
    public let handPlaneAngleAtAddress: Float?

    /// Average signed deviation from ideal swing plane (degrees)
    /// Positive = over the plane, Negative = under the plane
    public let averagePlaneDeviation: Float?

    /// Maximum deviation from swing plane during downswing (degrees)
    public let maxPlaneDeviation: Float?

    /// Plane deviation trend: "steep-to-shallow", "shallow-to-steep", "consistent"
    public let planeDeviationTrend: PlaneDeviationTrend?

    // MARK: - Arm Structure Metrics

    /// Wrist angle at P6 (degrees) - for casting detection
    /// Ideal: > 110° (maintaining lag)
    public let wristAngleAtP6: Float?

    /// Lead elbow bend after impact (degrees) - for chicken wing detection
    /// Ideal: < 30° (extended through impact)
    public let leadElbowBendPostImpact: Float?

    /// Trail elbow distance from torso at top — ratio of shoulder width at address.
    /// Dimensionless; CaddieSet expects unit="ratio".
    public let trailElbowDistanceAtTop: Float?

    /// Wrist cupping/extension at top (degrees) - for wrist control detection
    /// Positive = cupped (extended), Negative = bowed (flexed)
    /// Ideal range: -5° to +10°
    public let wristCuppingAtTop: Float?

    /// Trail arm gap from body at transition (inches) - for disconnection detection
    /// Ideal: < 10" (connected)
    public let trailArmGapAtTransition: Float?

    // MARK: - Weight Shift Metrics

    /// Weight distribution on lead leg at top (percentage 0-100)
    /// Ideal: 30-40% (weight loaded on trail side)
    public let weightOnLeadLegAtTop: Float?

    /// Weight distribution on lead leg at impact (percentage 0-100)
    /// Ideal: 80-90% (weight shifted to lead side)
    public let weightOnLeadLegAtImpact: Float?

    /// Maximum vertical center of mass movement (inches)
    /// Ideal: < 2" (stable height)
    public let maxVerticalCoMMovement: Float?

    /// Weight shift to trail leg in backswing (percentage)
    /// Ideal: 60-70% (not > 85%)
    public let maxWeightOnTrailLeg: Float?

    // MARK: - Club Delivery Metrics

    /// Shaft angle relative to target line at P6 (degrees)
    /// Positive = outside, Negative = inside
    /// Ideal: -2° to +2°
    public let shaftAngleAtP6: Float?

    /// Club direction at top relative to target line (degrees)
    /// Positive = right of target, Negative = left of target
    /// Ideal: -5° to +5° (parallel or slightly right)
    public let clubDirectionAtTop: Float?

    /// Shaft plane angle in transition (degrees from horizontal)
    /// Tracks shallowing/steepening move
    public let shaftPlaneAngleAtTransition: Float?

    // MARK: - Lower Body Metrics

    /// Knee separation increase from address to top (inches)
    /// Ideal: < 4" (knees stay relatively stable)
    public let kneeSeparationIncrease: Float?

    /// Trail knee extension in backswing (degrees)
    /// Positive = straightening, Ideal: < 15°
    public let trailKneeExtension: Float?

    /// Hip rotation at mid-downswing/P5 (degrees open)
    /// For detecting early hip clearing
    public let hipRotationAtP5: Float?

    // MARK: - 3D Data Availability

    /// Whether 3D pose data was available for all key frames (address, top, impact).
    /// When `false`, biomechanical metrics (rotations, sway, etc.) are default zeros
    /// and should NOT be used for CaddieSet validation or coaching insights.
    public let has3DMetrics: Bool

    /// Whether XZ-plane rotation metrics have been suppressed because the camera view
    /// is down-the-line (DTL). DTL 3D poses produce garbage hip/shoulder rotation,
    /// xFactor, spine side bend, and sway/slide because `atan2(z,x)` assumes face-on.
    /// Timing, sagittal spine tilt, and kinematic sequence are preserved.
    public let hasDTLSuppressedMetrics: Bool

    // MARK: - Initialization

    public init(
        swingSessionId: UUID? = nil,
        phases: SwingPhases,
        totalDuration: TimeInterval,
        hipRotationAtAddress: Float,
        hipRotationAtTop: Float,
        hipRotationAtImpact: Float,
        peakHipRotationalVelocity: Float,
        peakHipVelocityFrame: Int,
        shoulderRotationAtAddress: Float,
        shoulderRotationAtTop: Float,
        shoulderRotationAtImpact: Float,
        peakShoulderRotationalVelocity: Float,
        peakShoulderVelocityFrame: Int,
        xFactorAtAddress: Float,
        xFactorAtTop: Float,
        xFactorStretch: Float,
        xFactorAtImpact: Float,
        spineTiltAtAddress: Float,
        spineTiltAtImpact: Float,
        spineSideBendAtAddress: Float,
        spineSideBendAtImpact: Float,
        swayAtTop: Float,
        slideAtImpact: Float,
        hipLiftAtImpact: Float,
        backswingDuration: TimeInterval,
        downswingDuration: TimeInterval,
        hipLeadTime: Float,
        shoulderLeadTime: Float,
        kinematicSequenceScore: Float,
        peakVelocityOrder: [BodySegment],
        handSpeedAtImpact: Float? = nil,
        peakHandSpeed: Float? = nil,
        clubHeadSpeedAtImpact: Float? = nil,
        peakClubHeadSpeed: Float? = nil,
        hipVelocities: [Float]? = nil,
        shoulderVelocities: [Float]? = nil,
        armVelocities: [Float]? = nil,
        clubVelocities: [Float]? = nil,
        impactLocation: ImpactLocationCalculator.ImpactResult? = nil,
        handPlaneAngleAtAddress: Float? = nil,
        averagePlaneDeviation: Float? = nil,
        maxPlaneDeviation: Float? = nil,
        planeDeviationTrend: PlaneDeviationTrend? = nil,
        wristAngleAtP6: Float? = nil,
        leadElbowBendPostImpact: Float? = nil,
        trailElbowDistanceAtTop: Float? = nil,
        wristCuppingAtTop: Float? = nil,
        trailArmGapAtTransition: Float? = nil,
        weightOnLeadLegAtTop: Float? = nil,
        weightOnLeadLegAtImpact: Float? = nil,
        maxVerticalCoMMovement: Float? = nil,
        maxWeightOnTrailLeg: Float? = nil,
        shaftAngleAtP6: Float? = nil,
        clubDirectionAtTop: Float? = nil,
        shaftPlaneAngleAtTransition: Float? = nil,
        kneeSeparationIncrease: Float? = nil,
        trailKneeExtension: Float? = nil,
        hipRotationAtP5: Float? = nil,
        headMovementVertical: Float? = nil,
        headMovementLateral: Float? = nil,
        has3DMetrics: Bool = true,
        hasDTLSuppressedMetrics: Bool = false
    ) {
        self.id = UUID()
        self.computedAt = Date()
        self.swingSessionId = swingSessionId
        self.phases = phases
        self.totalDuration = totalDuration

        // Rotational (sanitize to prevent NaN in JSON encoding)
        // Non-optional Float: use sanitize(_:default:) which returns Float
        self.hipRotationAtAddress = sanitize(hipRotationAtAddress, default: 0)
        self.hipRotationAtTop = sanitize(hipRotationAtTop, default: 0)
        self.hipRotationAtImpact = sanitize(hipRotationAtImpact, default: 0)
        self.peakHipRotationalVelocity = sanitize(peakHipRotationalVelocity, default: 0)
        self.peakHipVelocityFrame = peakHipVelocityFrame
        self.shoulderRotationAtAddress = sanitize(shoulderRotationAtAddress, default: 0)
        self.shoulderRotationAtTop = sanitize(shoulderRotationAtTop, default: 0)
        self.shoulderRotationAtImpact = sanitize(shoulderRotationAtImpact, default: 0)
        self.peakShoulderRotationalVelocity = sanitize(peakShoulderRotationalVelocity, default: 0)
        self.peakShoulderVelocityFrame = peakShoulderVelocityFrame

        // X-Factor
        self.xFactorAtAddress = sanitize(xFactorAtAddress, default: 0)
        self.xFactorAtTop = sanitize(xFactorAtTop, default: 0)
        self.xFactorStretch = sanitize(xFactorStretch, default: 0)
        self.xFactorAtImpact = sanitize(xFactorAtImpact, default: 0)

        // Postural
        self.spineTiltAtAddress = sanitize(spineTiltAtAddress, default: 0)
        self.spineTiltAtImpact = sanitize(spineTiltAtImpact, default: 0)
        self.spineTiltChange = sanitize(spineTiltAtImpact - spineTiltAtAddress, default: 0)
        self.spineSideBendAtAddress = sanitize(spineSideBendAtAddress, default: 0)
        self.spineSideBendAtImpact = sanitize(spineSideBendAtImpact, default: 0)
        self.swayAtTop = sanitize(swayAtTop, default: 0)
        self.slideAtImpact = sanitize(slideAtImpact, default: 0)
        self.hipLiftAtImpact = sanitize(hipLiftAtImpact, default: 0)
        self.headMovementVertical = sanitize(headMovementVertical)
        self.headMovementLateral = sanitize(headMovementLateral)

        // Timing
        self.backswingDuration = backswingDuration
        self.downswingDuration = downswingDuration
        self.tempoRatio = sanitize(
            downswingDuration > 0 ?
                Float(backswingDuration / downswingDuration) : 0,
            default: 0
        )
        self.hipLeadTime = sanitize(hipLeadTime)
        self.shoulderLeadTime = sanitize(shoulderLeadTime)

        // Kinematic sequence
        self.kinematicSequenceScore = sanitize(kinematicSequenceScore)
        self.peakVelocityOrder = peakVelocityOrder

        // Speed
        self.handSpeedAtImpact = sanitize(handSpeedAtImpact)
        self.peakHandSpeed = sanitize(peakHandSpeed)
        self.clubHeadSpeedAtImpact = sanitize(clubHeadSpeedAtImpact)
        self.peakClubHeadSpeed = sanitize(peakClubHeadSpeed)
        self.hipVelocities = hipVelocities?.map { sanitize($0, default: 0) }
        self.shoulderVelocities = shoulderVelocities?.map { sanitize($0, default: 0) }
        self.armVelocities = armVelocities?.map { sanitize($0, default: 0) }
        self.clubVelocities = clubVelocities?.map { sanitize($0, default: 0) }
        self.impactLocation = impactLocation

        // Plane
        self.handPlaneAngleAtAddress = sanitize(handPlaneAngleAtAddress)
        self.averagePlaneDeviation = sanitize(averagePlaneDeviation)
        self.maxPlaneDeviation = sanitize(maxPlaneDeviation)
        self.planeDeviationTrend = planeDeviationTrend

        // Arm Structure
        self.wristAngleAtP6 = sanitize(wristAngleAtP6)
        self.leadElbowBendPostImpact = sanitize(leadElbowBendPostImpact)
        self.trailElbowDistanceAtTop = sanitize(trailElbowDistanceAtTop)
        self.wristCuppingAtTop = sanitize(wristCuppingAtTop)
        self.trailArmGapAtTransition = sanitize(trailArmGapAtTransition)

        // Weight Shift
        self.weightOnLeadLegAtTop = sanitize(weightOnLeadLegAtTop)
        self.weightOnLeadLegAtImpact = sanitize(weightOnLeadLegAtImpact)
        self.maxVerticalCoMMovement = sanitize(maxVerticalCoMMovement)
        self.maxWeightOnTrailLeg = sanitize(maxWeightOnTrailLeg)

        // Club Delivery
        self.shaftAngleAtP6 = sanitize(shaftAngleAtP6)
        self.clubDirectionAtTop = sanitize(clubDirectionAtTop)
        self.shaftPlaneAngleAtTransition = sanitize(shaftPlaneAngleAtTransition)

        // Lower Body
        self.kneeSeparationIncrease = sanitize(kneeSeparationIncrease)
        self.trailKneeExtension = sanitize(trailKneeExtension)
        self.hipRotationAtP5 = sanitize(hipRotationAtP5)

        // 3D availability
        self.has3DMetrics = has3DMetrics
        self.hasDTLSuppressedMetrics = hasDTLSuppressedMetrics
    }

    /// Minimal initializer for cases where only phase data is available
    /// (e.g., when key frame ordering is invalid or 3D pose data is missing).
    /// Sets `has3DMetrics = false` — CaddieSet validation will be skipped.
    public init(phases: SwingPhases, totalDuration: TimeInterval) {
        self.init(
            phases: phases,
            totalDuration: totalDuration,
            hipRotationAtAddress: 0, hipRotationAtTop: 0, hipRotationAtImpact: 0,
            peakHipRotationalVelocity: 0, peakHipVelocityFrame: 0,
            shoulderRotationAtAddress: 0, shoulderRotationAtTop: 0, shoulderRotationAtImpact: 0,
            peakShoulderRotationalVelocity: 0, peakShoulderVelocityFrame: 0,
            xFactorAtAddress: 0, xFactorAtTop: 0, xFactorStretch: 0, xFactorAtImpact: 0,
            spineTiltAtAddress: 0, spineTiltAtImpact: 0,
            spineSideBendAtAddress: 0, spineSideBendAtImpact: 0,
            swayAtTop: 0, slideAtImpact: 0, hipLiftAtImpact: 0,
            backswingDuration: 0, downswingDuration: 0,
            hipLeadTime: 0, shoulderLeadTime: 0,
            kinematicSequenceScore: 0, peakVelocityOrder: [],
            has3DMetrics: false
        )
    }
}

// MARK: - SwingPhases

/// Detected swing phase frame indices
///
/// Based on 8-event annotation scheme.
/// Frame indices are relative to the analyzed video segment.
public struct SwingPhases: Codable, Sendable, Equatable {
    /// Address/setup frame
    public let address: Int

    /// Early backswing (club parallel to ground)
    public let toeUp: Int?

    /// Mid-backswing
    public let midBackswing: Int?

    /// Top of backswing (maximum rotation)
    public let top: Int

    /// Mid-downswing
    public let midDownswing: Int?

    /// Impact frame
    public let impact: Int

    /// Follow-through
    public let followThrough: Int?

    /// Finish position
    public let finish: Int?

    public init(
        address: Int,
        toeUp: Int? = nil,
        midBackswing: Int? = nil,
        top: Int,
        midDownswing: Int? = nil,
        impact: Int,
        followThrough: Int? = nil,
        finish: Int? = nil
    ) {
        self.address = address
        self.toeUp = toeUp
        self.midBackswing = midBackswing
        self.top = top
        self.midDownswing = midDownswing
        self.impact = impact
        self.followThrough = followThrough
        self.finish = finish
    }

    /// Duration from address to top in frames.
    /// Clamped to 0 if phases are misordered.
    public var backswingFrames: Int {
        max(0, top - address)
    }

    /// Duration from top to impact in frames.
    /// Clamped to 0 if phases are misordered.
    public var downswingFrames: Int {
        max(0, impact - top)
    }
}

// MARK: - BodySegment

/// Body segments for kinematic sequence analysis
public enum BodySegment: String, Codable, CaseIterable, Sendable {
    case hips
    case torso
    case arms
    case club

    /// Display name
    public var displayName: String {
        switch self {
        case .hips: "Hips"
        case .torso: "Torso"
        case .arms: "Arms"
        case .club: "Club"
        }
    }
}

// MARK: - PlaneDeviationTrend

/// Trend of swing plane deviation through the swing
public enum PlaneDeviationTrend: String, Codable, Sendable {
    /// Started steep, moved to shallow (common amateur pattern)
    case steepToShallow = "steep_to_shallow"

    /// Started shallow, moved to steep
    case shallowToSteep = "shallow_to_steep"

    /// Maintained consistent plane throughout
    case consistent

    /// Erratic deviation pattern
    case erratic

    /// Human-readable description
    public var description: String {
        switch self {
        case .steepToShallow:
            "Steep to shallow - club drops under plane during downswing"

        case .shallowToSteep:
            "Shallow to steep - club moves over plane (over-the-top)"

        case .consistent:
            "Consistent plane maintained throughout swing"

        case .erratic:
            "Inconsistent plane deviation pattern"
        }
    }
}

// MARK: - SwingMetrics Convenience Extensions

extension SwingMetrics {
    /// Create a new SwingMetrics with club speed values added.
    ///
    /// Since SwingMetrics is immutable, this creates a copy with the speed values set.
    ///
    /// - Parameters:
    ///   - speedAtImpact: Club head speed at impact (mph)
    ///   - peakSpeed: Peak club head speed (mph)
    ///   - impactLocation: Impact location on club face
    /// - Returns: New SwingMetrics with club speed values
    /// Create a new SwingMetrics with swing plane deviation values added.
    ///
    /// - Parameters:
    ///   - averageDeviation: Average plane deviation in degrees
    ///   - maxDeviation: Maximum plane deviation in degrees
    ///   - trend: Direction trend of plane deviation
    /// - Returns: New SwingMetrics with swing plane values
    public func withSwingPlane(
        averageDeviation: Float,
        maxDeviation: Float,
        trend: PlaneDeviationTrend
    ) -> SwingMetrics {
        SwingMetrics(
            swingSessionId: swingSessionId,
            phases: phases,
            totalDuration: totalDuration,
            hipRotationAtAddress: hipRotationAtAddress,
            hipRotationAtTop: hipRotationAtTop,
            hipRotationAtImpact: hipRotationAtImpact,
            peakHipRotationalVelocity: peakHipRotationalVelocity,
            peakHipVelocityFrame: peakHipVelocityFrame,
            shoulderRotationAtAddress: shoulderRotationAtAddress,
            shoulderRotationAtTop: shoulderRotationAtTop,
            shoulderRotationAtImpact: shoulderRotationAtImpact,
            peakShoulderRotationalVelocity: peakShoulderRotationalVelocity,
            peakShoulderVelocityFrame: peakShoulderVelocityFrame,
            xFactorAtAddress: xFactorAtAddress,
            xFactorAtTop: xFactorAtTop,
            xFactorStretch: xFactorStretch,
            xFactorAtImpact: xFactorAtImpact,
            spineTiltAtAddress: spineTiltAtAddress,
            spineTiltAtImpact: spineTiltAtImpact,
            spineSideBendAtAddress: spineSideBendAtAddress,
            spineSideBendAtImpact: spineSideBendAtImpact,
            swayAtTop: swayAtTop,
            slideAtImpact: slideAtImpact,
            hipLiftAtImpact: hipLiftAtImpact,
            backswingDuration: backswingDuration,
            downswingDuration: downswingDuration,
            hipLeadTime: hipLeadTime,
            shoulderLeadTime: shoulderLeadTime,
            kinematicSequenceScore: kinematicSequenceScore,
            peakVelocityOrder: peakVelocityOrder,
            handSpeedAtImpact: handSpeedAtImpact,
            peakHandSpeed: peakHandSpeed,
            clubHeadSpeedAtImpact: clubHeadSpeedAtImpact,
            peakClubHeadSpeed: peakClubHeadSpeed,
            hipVelocities: hipVelocities,
            shoulderVelocities: shoulderVelocities,
            armVelocities: armVelocities,
            clubVelocities: clubVelocities,
            impactLocation: impactLocation,
            handPlaneAngleAtAddress: handPlaneAngleAtAddress,
            averagePlaneDeviation: averageDeviation,
            maxPlaneDeviation: maxDeviation,
            planeDeviationTrend: trend,
            wristAngleAtP6: wristAngleAtP6,
            leadElbowBendPostImpact: leadElbowBendPostImpact,
            trailElbowDistanceAtTop: trailElbowDistanceAtTop,
            wristCuppingAtTop: wristCuppingAtTop,
            trailArmGapAtTransition: trailArmGapAtTransition,
            weightOnLeadLegAtTop: weightOnLeadLegAtTop,
            weightOnLeadLegAtImpact: weightOnLeadLegAtImpact,
            maxVerticalCoMMovement: maxVerticalCoMMovement,
            maxWeightOnTrailLeg: maxWeightOnTrailLeg,
            shaftAngleAtP6: shaftAngleAtP6,
            clubDirectionAtTop: clubDirectionAtTop,
            shaftPlaneAngleAtTransition: shaftPlaneAngleAtTransition,
            kneeSeparationIncrease: kneeSeparationIncrease,
            trailKneeExtension: trailKneeExtension,
            hipRotationAtP5: hipRotationAtP5,
            headMovementVertical: headMovementVertical,
            headMovementLateral: headMovementLateral,
            has3DMetrics: has3DMetrics,
            hasDTLSuppressedMetrics: hasDTLSuppressedMetrics
        )
    }

    public func withClubSpeed(
        speedAtImpact: Float?,
        peakSpeed: Float?,
        impactLocation: ImpactLocationCalculator.ImpactResult? = nil
    ) -> SwingMetrics {
        SwingMetrics(
            swingSessionId: swingSessionId,
            phases: phases,
            totalDuration: totalDuration,
            hipRotationAtAddress: hipRotationAtAddress,
            hipRotationAtTop: hipRotationAtTop,
            hipRotationAtImpact: hipRotationAtImpact,
            peakHipRotationalVelocity: peakHipRotationalVelocity,
            peakHipVelocityFrame: peakHipVelocityFrame,
            shoulderRotationAtAddress: shoulderRotationAtAddress,
            shoulderRotationAtTop: shoulderRotationAtTop,
            shoulderRotationAtImpact: shoulderRotationAtImpact,
            peakShoulderRotationalVelocity: peakShoulderRotationalVelocity,
            peakShoulderVelocityFrame: peakShoulderVelocityFrame,
            xFactorAtAddress: xFactorAtAddress,
            xFactorAtTop: xFactorAtTop,
            xFactorStretch: xFactorStretch,
            xFactorAtImpact: xFactorAtImpact,
            spineTiltAtAddress: spineTiltAtAddress,
            spineTiltAtImpact: spineTiltAtImpact,
            spineSideBendAtAddress: spineSideBendAtAddress,
            spineSideBendAtImpact: spineSideBendAtImpact,
            swayAtTop: swayAtTop,
            slideAtImpact: slideAtImpact,
            hipLiftAtImpact: hipLiftAtImpact,
            backswingDuration: backswingDuration,
            downswingDuration: downswingDuration,
            hipLeadTime: hipLeadTime,
            shoulderLeadTime: shoulderLeadTime,
            kinematicSequenceScore: kinematicSequenceScore,
            peakVelocityOrder: peakVelocityOrder,
            handSpeedAtImpact: handSpeedAtImpact,
            peakHandSpeed: peakHandSpeed,
            clubHeadSpeedAtImpact: speedAtImpact ?? clubHeadSpeedAtImpact,
            peakClubHeadSpeed: peakSpeed ?? peakClubHeadSpeed,
            hipVelocities: hipVelocities,
            shoulderVelocities: shoulderVelocities,
            armVelocities: armVelocities,
            clubVelocities: clubVelocities,
            impactLocation: impactLocation,
            handPlaneAngleAtAddress: handPlaneAngleAtAddress,
            averagePlaneDeviation: averagePlaneDeviation,
            maxPlaneDeviation: maxPlaneDeviation,
            planeDeviationTrend: planeDeviationTrend,
            wristAngleAtP6: wristAngleAtP6,
            leadElbowBendPostImpact: leadElbowBendPostImpact,
            trailElbowDistanceAtTop: trailElbowDistanceAtTop,
            wristCuppingAtTop: wristCuppingAtTop,
            trailArmGapAtTransition: trailArmGapAtTransition,
            weightOnLeadLegAtTop: weightOnLeadLegAtTop,
            weightOnLeadLegAtImpact: weightOnLeadLegAtImpact,
            maxVerticalCoMMovement: maxVerticalCoMMovement,
            maxWeightOnTrailLeg: maxWeightOnTrailLeg,
            shaftAngleAtP6: shaftAngleAtP6,
            clubDirectionAtTop: clubDirectionAtTop,
            shaftPlaneAngleAtTransition: shaftPlaneAngleAtTransition,
            kneeSeparationIncrease: kneeSeparationIncrease,
            trailKneeExtension: trailKneeExtension,
            hipRotationAtP5: hipRotationAtP5,
            headMovementVertical: headMovementVertical,
            headMovementLateral: headMovementLateral,
            has3DMetrics: has3DMetrics,
            hasDTLSuppressedMetrics: hasDTLSuppressedMetrics
        )
    }

    /// Create a new SwingMetrics with XZ-plane rotation metrics suppressed for DTL views.
    ///
    /// Zeroes: hip/shoulder rotation, xFactor, spine side bend, sway, slide, hip lift,
    /// lead times, kinematic sequence, hip rotation at P5.
    /// Preserves: phases, timing (durations, tempo), sagittal spine tilt, speed, plane,
    /// arm structure, weight shift, club delivery.
    public func withDTLSuppression() -> SwingMetrics {
        SwingMetrics(
            swingSessionId: swingSessionId,
            phases: phases,
            totalDuration: totalDuration,
            // XZ-plane rotations → zero (atan2(z,x) is meaningless for DTL)
            hipRotationAtAddress: 0,
            hipRotationAtTop: 0,
            hipRotationAtImpact: 0,
            peakHipRotationalVelocity: 0,
            peakHipVelocityFrame: 0,
            shoulderRotationAtAddress: 0,
            shoulderRotationAtTop: 0,
            shoulderRotationAtImpact: 0,
            peakShoulderRotationalVelocity: 0,
            peakShoulderVelocityFrame: 0,
            // xFactor (hip-shoulder separation in XZ plane) → zero
            xFactorAtAddress: 0,
            xFactorAtTop: 0,
            xFactorStretch: 0,
            xFactorAtImpact: 0,
            // Sagittal spine tilt preserved (Y-axis dominant, somewhat view-agnostic)
            spineTiltAtAddress: spineTiltAtAddress,
            spineTiltAtImpact: spineTiltAtImpact,
            // Spine side bend → zero (XZ-plane lateral lean)
            spineSideBendAtAddress: 0,
            spineSideBendAtImpact: 0,
            // Sway/slide → zero (lateral displacement in XZ plane)
            swayAtTop: 0,
            slideAtImpact: 0,
            hipLiftAtImpact: 0,
            // Timing preserved (frame-based, view-agnostic)
            backswingDuration: backswingDuration,
            downswingDuration: downswingDuration,
            // Lead times → zero (depend on rotational velocity peaks)
            hipLeadTime: 0,
            shoulderLeadTime: 0,
            // Kinematic sequence → zero (depends on rotational velocities)
            kinematicSequenceScore: 0,
            peakVelocityOrder: [],
            // Speed preserved (club trail-based, view-agnostic)
            handSpeedAtImpact: handSpeedAtImpact,
            peakHandSpeed: peakHandSpeed,
            clubHeadSpeedAtImpact: clubHeadSpeedAtImpact,
            peakClubHeadSpeed: peakClubHeadSpeed,
            // Velocity arrays → nil (rotational)
            hipVelocities: nil,
            shoulderVelocities: nil,
            armVelocities: nil,
            clubVelocities: clubVelocities,
            impactLocation: impactLocation,
            // Plane preserved (club trail-based)
            handPlaneAngleAtAddress: handPlaneAngleAtAddress,
            averagePlaneDeviation: averagePlaneDeviation,
            maxPlaneDeviation: maxPlaneDeviation,
            planeDeviationTrend: planeDeviationTrend,
            // Arm structure preserved (joint angles, view-agnostic)
            wristAngleAtP6: wristAngleAtP6,
            leadElbowBendPostImpact: leadElbowBendPostImpact,
            trailElbowDistanceAtTop: trailElbowDistanceAtTop,
            wristCuppingAtTop: wristCuppingAtTop,
            trailArmGapAtTransition: trailArmGapAtTransition,
            // Weight shift → nil (depends on 3D CoM in XZ plane)
            weightOnLeadLegAtTop: nil,
            weightOnLeadLegAtImpact: nil,
            maxVerticalCoMMovement: nil,
            maxWeightOnTrailLeg: nil,
            // Club delivery preserved
            shaftAngleAtP6: shaftAngleAtP6,
            clubDirectionAtTop: clubDirectionAtTop,
            shaftPlaneAngleAtTransition: shaftPlaneAngleAtTransition,
            // Knee metrics → nil (depend on 3D lateral separation)
            kneeSeparationIncrease: nil,
            trailKneeExtension: nil,
            // Hip rotation at P5 → nil (XZ-plane rotation)
            hipRotationAtP5: nil,
            // Head vertical preserved (Y-axis, view-agnostic), lateral → nil (XZ-plane)
            headMovementVertical: headMovementVertical,
            headMovementLateral: nil,
            has3DMetrics: has3DMetrics,
            hasDTLSuppressedMetrics: true
        )
    }
}

// MARK: - Whether the body measurements can be shown

extension SwingMetrics {
    /// Whether the body measurements are fit to be judged and shown as a swing report, faults and
    /// coaching. False for a swing filmed from behind and for one with no body measurements.
    ///
    /// From behind, the rotation values are suppressed and the rest come from a geometric stand-in
    /// for the 3D model, which is not in the app. On the owner's four from-behind range clips
    /// (15 Nov 2026) spine tilt at address read 7°, 59°, 136° and 39° for one golfer, and from such
    /// numbers the rules raised severe faults (steep plane, chicken wing, head movement) and the
    /// on-device coach wrote that the swing was "not a functional swing"
    /// (Docs/FEATURE_AUDIT_2026-11-15.md). Hidden at the owner's decision until the body
    /// measurements have been checked against something. Timing (tempo, backswing, downswing) is
    /// not affected: it comes from the club and is shown either way. Face-on measurements have not
    /// been checked either; there was no face-on clip to check them on.
    ///
    /// Face-on, the values must also be plausible (`implausibleBodyMetrics`). On the owner's 15 Nov
    /// face-on driver the geometric stand-in gave shoulder turn, hip turn and X-factor of exactly
    /// 0° and a spine tilt of 89° at address (17 Nov 2026).
    public var supportsBodyReport: Bool {
        has3DMetrics && !hasDTLSuppressedMetrics && implausibleBodyMetrics().isEmpty
    }

    /// Plausible ranges for the body metrics that summarise a full swing. Typical full-swing
    /// values are shoulder turn ~80–110°, hip turn ~35–55°, X-factor ~30–55° at the top and a
    /// forward spine tilt ~30–45° at address; the ranges are deliberately wide so only physically
    /// meaningless values fail. Exactly 0 fails too: it is what the biomechanics service writes
    /// when it could not compute a value.
    public enum BodyPlausibility {
        public static let shoulderRotationAtTop: ClosedRange<Float> = 20 ... 150
        public static let hipRotationAtTop: ClosedRange<Float> = 5 ... 90
        public static let xFactorAtTop: ClosedRange<Float> = 1 ... 90
        public static let spineTiltAtAddress: ClosedRange<Float> = 10 ... 65
        public static let spineTiltAtImpact: ClosedRange<Float> = 5 ... 70
    }

    /// Names and values of body metrics outside `BodyPlausibility`. Empty when there are no body
    /// metrics to judge (`has3DMetrics` false) or the rotations were suppressed (down the line),
    /// where `supportsBodyReport` is false anyway.
    public func implausibleBodyMetrics() -> [(name: String, value: Float)] {
        guard has3DMetrics, !hasDTLSuppressedMetrics else { return [] }
        let checks: [(String, Float, ClosedRange<Float>)] = [
            ("shoulderRotationAtTop", abs(shoulderRotationAtTop), BodyPlausibility.shoulderRotationAtTop),
            ("hipRotationAtTop", abs(hipRotationAtTop), BodyPlausibility.hipRotationAtTop),
            ("xFactorAtTop", abs(xFactorAtTop), BodyPlausibility.xFactorAtTop),
            ("spineTiltAtAddress", spineTiltAtAddress, BodyPlausibility.spineTiltAtAddress),
            ("spineTiltAtImpact", spineTiltAtImpact, BodyPlausibility.spineTiltAtImpact),
        ]
        return checks.filter { !$0.1.isFinite || !$0.2.contains($0.1) }.map { ($0.0, $0.1) }
    }
}

// MARK: - Swing timing from the club

extension SwingMetrics {
    /// The same metrics with no swing timing: backswing, downswing and tempo zero, so every screen
    /// shows "—". For a clip where no swing was found from the club (`SwingFinder.Miss`): the
    /// timing the pose phase labels gave was wrong on three of five clips, and still reached the
    /// Swings tiles, Progress and the spoken tempo (Docs/APP_STATUS_AUDIT_2026-11-18.md, finding 3).
    public func withoutSwingTiming() -> SwingMetrics {
        var copy = self
        copy.backswingDuration = 0
        copy.downswingDuration = 0
        copy.tempoRatio = 0
        return copy
    }

    /// The same metrics with the swing's timing taken from the club's own motion (`SwingFinder`):
    /// takeaway, top and impact frames, backswing and downswing time, and tempo.
    ///
    /// The timing in metrics built from the pose phase labels was wrong on three of five range
    /// clips, and is zero whenever the body measurements fall back to the minimal form, which left
    /// the tempo blank on the Swings cards, the Progress chart and the Practice voice while the
    /// player showed the right one (15 Nov 2026). Everything measured from the body is untouched.
    ///
    /// A swing whose start was not seen (`SwingFinder.Swing.startUnseenUntil`) has no backswing
    /// time and no tempo: both are left at zero, which every reader takes as "none".
    public func withSwingTiming(from swing: SwingFinder.Swing) -> SwingMetrics {
        var copy = self
        let backswing = max(0, swing.timedBackswing ?? 0)
        let downswing = max(0, swing.downswingDuration)
        copy.backswingDuration = backswing
        copy.downswingDuration = downswing
        copy.tempoRatio = downswing > 0 ? Float(backswing / downswing) : 0
        // In-between marks from the pose labels are kept only where they still fall in order
        func kept(_ frame: Int?, after lower: Int, before upper: Int) -> Int? {
            frame.flatMap { $0 > lower && $0 < upper ? $0 : nil }
        }
        let takeaway = swing.takeaway.frameIndex, top = swing.top.frameIndex, impact = swing.impact.frameIndex
        copy.phases = SwingPhases(
            address: takeaway,
            toeUp: kept(phases.toeUp, after: takeaway, before: top),
            midBackswing: kept(phases.midBackswing, after: takeaway, before: top),
            top: top,
            midDownswing: kept(phases.midDownswing, after: top, before: impact),
            impact: impact,
            followThrough: phases.followThrough.flatMap { $0 > impact ? $0 : nil },
            finish: phases.finish.flatMap { $0 > impact ? $0 : nil }
        )
        copy.totalDuration = max(totalDuration, backswing + downswing)
        return copy
    }
}

