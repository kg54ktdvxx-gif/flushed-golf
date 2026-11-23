// MARK: - BiomechanicsService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import Foundation
import os
import simd

// MARK: - BiomechanicsService

/// Service for calculating high-level biomechanical metrics from frame data
public protocol BiomechanicsService: Sendable {
    /// Compute swing metrics from a sequence of frames
    func computeMetrics(frames: [FrameData]) -> SwingMetrics

    /// Refine the impact frame index using kinematic heuristics
    /// (e.g. lowest hand point or max clubhead speed)
    func refineImpactFrame(frames: [FrameData]) -> Int?
}

// MARK: - StandardBiomechanicsService

/// Standard implementation of biomechanics analysis
public final class StandardBiomechanicsService: BiomechanicsService, Sendable {
    public init() {}

    public func computeMetrics(frames: [FrameData]) -> SwingMetrics {
        // 1. Identify Key Frames
        // Select by highest phase confidence (not first match) for more accurate key frames
        let addressCandidates = frames.filter { $0.phase?.phase == .address }
        let topCandidates = frames.filter { $0.phase?.phase == .top }
        let impactCandidates = frames.filter { $0.phase?.phase == .impact }

        let addressF = addressCandidates.max(by: { ($0.phase?.confidence ?? 0) < ($1.phase?.confidence ?? 0) })
        let topF = topCandidates.max(by: { ($0.phase?.confidence ?? 0) < ($1.phase?.confidence ?? 0) })
        let impactF = impactCandidates.max(by: { ($0.phase?.confidence ?? 0) < ($1.phase?.confidence ?? 0) })

        // 2. Build SwingPhases
        let addressFrameIndex = addressF?.frameIndex ?? frames.first?.frameIndex ?? 0

        // Dynamic Fallback: If "Top" is missing, find frame with max shoulder rotation
        let topFrameIndex: Int
        if let top = topF {
            topFrameIndex = top.frameIndex
        } else {
            // Find frame with max shoulder rotation
            // We assume top of backswing has the maximum shoulder turn
            // Scan the first 70% of frames to avoid false positives in follow-through
            let scanLimit = Int(Double(frames.count) * 0.7)
            let candidates = frames.prefix(scanLimit)

            if let maxRotFrame = candidates.max(by: {
                let rot1 = $0.pose3D?.shoulderRotationDegrees ?? 0
                let rot2 = $1.pose3D?.shoulderRotationDegrees ?? 0
                return abs(rot1) < abs(rot2)
            }) {
                topFrameIndex = maxRotFrame.frameIndex
            } else {
                topFrameIndex = 0
            }
        }

        let impactFrameIndex = impactF?.frameIndex ?? frames.last?.frameIndex ?? 0

        // Determine finish frame from phase data instead of always using last frame.
        // Without this, videos with pre/post-swing footage get totalDuration = entire video.
        let finishFrameIndex: Int
        let finishCandidates = frames.filter {
            $0.phase?.phase == .finish || $0.phase?.phase == .followThrough
        }
        if let lastFinish = finishCandidates.last, lastFinish.frameIndex > impactFrameIndex {
            finishFrameIndex = lastFinish.frameIndex
        } else {
            // Fallback: estimate finish as impact + 2x downswing duration (generous)
            let downswingFrames = impactFrameIndex - topFrameIndex
            let estimatedFinish = impactFrameIndex + downswingFrames * 2
            let lastFrameIndex = frames.last?.frameIndex ?? impactFrameIndex
            finishFrameIndex = min(estimatedFinish, lastFrameIndex)
        }

        // Compute totalDuration from address to finish timestamps (not entire video)
        let addressTimestamp = addressF?.timestamp ?? frames.first?.timestamp ?? 0
        let finishFrame = frames.first { $0.frameIndex == finishFrameIndex }
        let finishTimestamp = finishFrame?.timestamp ?? frames.last?.timestamp ?? 0
        let swingDuration = finishTimestamp - addressTimestamp

        // Validate key frame ordering: address < top < impact
        // If ordering is violated, the phase detection was unreliable — return minimal metrics
        if addressFrameIndex >= topFrameIndex || topFrameIndex >= impactFrameIndex {
            FGLog.bio
                .warning(
                    "Key frame ordering violated: address=\(addressFrameIndex), top=\(topFrameIndex), impact=\(impactFrameIndex). Returning minimal metrics."
                )
            return SwingMetrics(
                phases: SwingPhases(
                    address: addressFrameIndex,
                    top: topFrameIndex,
                    impact: impactFrameIndex,
                    finish: finishFrameIndex
                ),
                totalDuration: swingDuration
            )
        }

        let phases = SwingPhases(
            address: addressFrameIndex,
            top: topFrameIndex,
            impact: impactFrameIndex,
            finish: finishFrameIndex
        )

        // Re-fetch standard frames based on resolved indices (in case we used fallback)
        let resolvedTopF = frames.first { $0.frameIndex == topFrameIndex }
        let resolvedAddressF = frames.first { $0.frameIndex == addressFrameIndex }
        let resolvedImpactF = frames.first { $0.frameIndex == impactFrameIndex }

        // Guard: All 3 key frames must have 3D pose data for meaningful biomechanics.
        // Without 3D, metrics would be false zeros that produce invalid CaddieSet z-scores.
        if resolvedAddressF?.pose3D == nil || resolvedTopF?.pose3D == nil || resolvedImpactF?.pose3D == nil {
            FGLog.bio.warning(
                "Missing pose3D on key frames (address=\(resolvedAddressF?.pose3D != nil), top=\(resolvedTopF?.pose3D != nil), impact=\(resolvedImpactF?.pose3D != nil)). Returning minimal metrics."
            )
            return SwingMetrics(phases: phases, totalDuration: swingDuration)
        }

        /// 3. Extract Metrics (Helper: extract Float or 0)
        func val(_ frame: FrameData?, _ keyPath: KeyPath<FrameKeypoints3D, Float?>) -> Float {
            guard let f = frame, let p = f.pose3D else { return 0 }
            return p[keyPath: keyPath] ?? 0
        }

        // Rotational — zero to address baseline so rotations are relative to setup.
        // Raw atan2 values include a camera-dependent offset; subtracting address
        // makes all rotation metrics camera-independent and semantically correct
        // (0° at address, positive = rotation toward target).
        let hipAddrRaw = val(resolvedAddressF, \.hipRotationDegrees)
        let hipAddr: Float = 0 // By definition
        let hipTop = val(resolvedTopF, \.hipRotationDegrees) - hipAddrRaw
        let hipImp = val(resolvedImpactF, \.hipRotationDegrees) - hipAddrRaw

        let shAddrRaw = val(resolvedAddressF, \.shoulderRotationDegrees)
        let shAddr: Float = 0 // By definition
        let shTop = val(resolvedTopF, \.shoulderRotationDegrees) - shAddrRaw
        let shImp = val(resolvedImpactF, \.shoulderRotationDegrees) - shAddrRaw

        // X-Factor (shoulder - hip) — already camera-independent since both
        // contain the same atan2 offset, but re-derive from zeroed values for consistency.
        let xAddr: Float = shAddr - hipAddr // = 0
        let xTop = shTop - hipTop
        let xImp = shImp - hipImp

        // Posture
        let tiltAddr = val(resolvedAddressF, \.spineTiltDegrees)
        let tiltImp = val(resolvedImpactF, \.spineTiltDegrees)
        let sideAddr = val(resolvedAddressF, \.spineSideBendDegrees)
        let sideImp = val(resolvedImpactF, \.spineSideBendDegrees)

        // Speed - Calculate rotational velocities
        let maxHandSpeed = calculateMaxHandSpeed(frames: frames) ?? 0
        let (peakHipVel, peakHipVelFrame) = calculatePeakRotationalVelocity(
            frames: frames,
            keyPath: \.hipRotationDegrees
        )
        let (peakShoulderVel, peakShoulderVelFrame) = calculatePeakRotationalVelocity(
            frames: frames,
            keyPath: \.shoulderRotationDegrees
        )

        // Lateral Movement - Calculate sway and slide, normalized by hip width (dimensionless ratio)
        let hipWidth = calculateHipWidth(frame: resolvedAddressF)
        let rawSway = calculateLateralMovement(from: resolvedAddressF, to: resolvedTopF)
        let rawSlide = calculateLateralMovement(from: resolvedTopF, to: resolvedImpactF)
        let swayAtTop = hipWidth.map { rawSway / $0 } ?? 0
        let slideAtImpact = hipWidth.map { rawSlide / $0 } ?? 0
        let hipLiftAtImpact = calculateVerticalMovement(from: resolvedAddressF, to: resolvedImpactF)

        // Head movement (normalized by hip width for view-agnostic ratios)
        let headMovement = calculateHeadMovement(
            addressFrame: resolvedAddressF,
            impactFrame: resolvedImpactF,
            hipWidth: hipWidth
        )

        // Timing
        _ = calculateTempoRatio(frames: frames) ?? 0 // Calculated but not used in metrics yet
        let backswingDur = calculateDuration(start: resolvedAddressF, end: resolvedTopF)
        let downswingDur = calculateDuration(start: resolvedTopF, end: resolvedImpactF)

        // Kinematic Sequence Analysis
        let kinematicData = calculateKinematicSequence(frames: frames)

        // Swing Plane Deviation Analysis
        let planeDeviationData = calculatePlaneDeviation(
            frames: frames,
            addressFrame: resolvedAddressF,
            topFrame: resolvedTopF,
            impactFrame: resolvedImpactF
        )

        // NEW: Arm Structure Metrics (for casting, chicken wing, flying elbow detection)
        let armStructureData = calculateArmStructureMetrics(
            frames: frames,
            addressFrame: resolvedAddressF,
            topFrame: resolvedTopF,
            impactFrame: resolvedImpactF
        )

        // NEW: Weight Shift Metrics (for reverse pivot, hanging back detection)
        let weightShiftData = calculateWeightShiftMetrics(
            frames: frames,
            addressFrame: resolvedAddressF,
            topFrame: resolvedTopF,
            impactFrame: resolvedImpactF
        )

        // NEW: Lower Body Metrics (for knee splay, loss of knee flex detection)
        let lowerBodyData = calculateLowerBodyMetrics(
            frames: frames,
            addressFrame: resolvedAddressF,
            topFrame: resolvedTopF
        )

        // Mid-downswing (P5) hip rotation for CaddieSet validation
        // P5 is the midpoint between top and impact
        let hipRotP5: Float? = {
            guard let topF = resolvedTopF, let impactF = resolvedImpactF else { return nil }
            let midIndex = (topF.frameIndex + impactF.frameIndex) / 2
            // Find closest frame to midpoint that has 3D pose
            let p5Frame = frames
                .filter { $0.frameIndex > topF.frameIndex && $0.frameIndex < impactF.frameIndex && $0.pose3D != nil }
                .min(by: { abs($0.frameIndex - midIndex) < abs($1.frameIndex - midIndex) })
            guard let rawRot = p5Frame?.pose3D?.hipRotationDegrees else { return nil }
            return rawRot - hipAddrRaw // Zero to address baseline
        }()

        // NEW: X-Factor Stretch (fix hardcoded 0)
        let xFactorStretchValue = calculateXFactorStretch(
            frames: frames,
            topFrame: resolvedTopF,
            impactFrame: resolvedImpactF
        )

        FGLog.bio.info(
            "Biomechanics: hipRot=\(String(format: "%.1f/%.1f/%.1f", hipAddr, hipTop, hipImp))° shRot=\(String(format: "%.1f/%.1f/%.1f", shAddr, shTop, shImp))° xFactor=\(String(format: "%.1f/%.1f/%.1f", xAddr, xTop, xImp))° sway=\(String(format: "%.3f", swayAtTop)) slide=\(String(format: "%.3f", slideAtImpact)) tilt=\(String(format: "%.1f/%.1f", tiltAddr, tiltImp))° handSpeed=\(String(format: "%.1f", maxHandSpeed))m/s kSeq=\(String(format: "%.1f", kinematicData.sequenceScore)) order=\(kinematicData.peakVelocityOrder)"
        )

        return SwingMetrics(
            phases: phases,
            totalDuration: swingDuration,
            hipRotationAtAddress: hipAddr,
            hipRotationAtTop: hipTop,
            hipRotationAtImpact: hipImp,
            peakHipRotationalVelocity: peakHipVel,
            peakHipVelocityFrame: peakHipVelFrame,
            shoulderRotationAtAddress: shAddr,
            shoulderRotationAtTop: shTop,
            shoulderRotationAtImpact: shImp,
            peakShoulderRotationalVelocity: peakShoulderVel,
            peakShoulderVelocityFrame: peakShoulderVelFrame,
            xFactorAtAddress: xAddr,
            xFactorAtTop: xTop,
            xFactorStretch: xFactorStretchValue,
            xFactorAtImpact: xImp,
            spineTiltAtAddress: tiltAddr,
            spineTiltAtImpact: tiltImp,
            spineSideBendAtAddress: sideAddr,
            spineSideBendAtImpact: sideImp,
            swayAtTop: swayAtTop,
            slideAtImpact: slideAtImpact,
            hipLiftAtImpact: hipLiftAtImpact,
            backswingDuration: backswingDur,
            downswingDuration: downswingDur,
            hipLeadTime: kinematicData.hipLeadTime,
            shoulderLeadTime: kinematicData.shoulderLeadTime,
            kinematicSequenceScore: kinematicData.sequenceScore,
            peakVelocityOrder: kinematicData.peakVelocityOrder,
            peakHandSpeed: maxHandSpeed,
            hipVelocities: kinematicData.hipVelocities,
            shoulderVelocities: kinematicData.shoulderVelocities,
            armVelocities: kinematicData.armVelocities,
            clubVelocities: kinematicData.clubVelocities,
            handPlaneAngleAtAddress: planeDeviationData.handPlaneAngleAtAddress,
            averagePlaneDeviation: planeDeviationData.averageDeviation,
            maxPlaneDeviation: planeDeviationData.maxDeviation,
            planeDeviationTrend: planeDeviationData.trend,
            // NEW: Arm Structure Metrics
            wristAngleAtP6: armStructureData.wristAngleAtP6,
            leadElbowBendPostImpact: armStructureData.leadElbowBendPostImpact,
            trailElbowDistanceAtTop: armStructureData.trailElbowDistanceAtTop,
            trailArmGapAtTransition: armStructureData.trailArmGapAtTransition,
            // NEW: Weight Shift Metrics
            weightOnLeadLegAtTop: weightShiftData.weightOnLeadLegAtTop,
            weightOnLeadLegAtImpact: weightShiftData.weightOnLeadLegAtImpact,
            maxVerticalCoMMovement: weightShiftData.maxVerticalCoMMovement,
            maxWeightOnTrailLeg: weightShiftData.maxWeightOnTrailLeg,
            // NEW: Lower Body Metrics
            kneeSeparationIncrease: lowerBodyData.kneeSeparationIncrease,
            trailKneeExtension: lowerBodyData.trailKneeExtension,
            hipRotationAtP5: hipRotP5,
            headMovementVertical: headMovement?.vertical,
            headMovementLateral: headMovement?.lateral
        )
    }

    // MARK: - Helper Methods

    public func refineImpactFrame(frames: [FrameData]) -> Int? {
        // Heuristic: Impact is typically where the hands/club are closest to the ground (Min Y)
        // or where vertical velocity changes sign (Bottom of arc).

        // 1. Narrow search to frames labeled "Impact" or "Downswing"
        let candidates = frames.enumerated().filter { _, frame in
            guard let p = frame.phase?.phase else { return false }
            return p == .midDownswing || p == .impact || p == .followThrough
        }

        guard !candidates.isEmpty else { return nil }

        // 2. Find frame with minimum Hand Y position (Cartesian Y is Up)
        // If Y is up, minimum Y is closest to ground.
        var minHeight: Float = .greatestFiniteMagnitude
        var bestFrameIndex: Int?

        for (index, frame) in candidates {
            if let pose3D = frame.pose3D, let midHand = pose3D.midHand {
                if midHand.y < minHeight {
                    minHeight = midHand.y
                    bestFrameIndex = index
                }
            }
        }

        return bestFrameIndex
    }

    private func calculateMaxHandSpeed(frames: [FrameData]) -> Float? {
        var maxSpeed: Float = 0
        for frame in frames {
            if let pose3D = frame.pose3D,
               let lWrist = pose3D.leftWrist, let rWrist = pose3D.rightWrist,
               let lSpeed = lWrist.speedMPH, let rSpeed = rWrist.speedMPH {
                let avg = (lSpeed + rSpeed) / 2.0
                if avg > maxSpeed {
                    maxSpeed = avg
                }
            }
        }
        return maxSpeed > 0 ? maxSpeed : nil
    }

    private func calculateTempoRatio(frames: [FrameData]) -> Float? {
        guard let startFrame = frames.first(where: { $0.phase?.phase == .address || $0.phase?.phase == .toeUp }),
              let topFrame = frames.first(where: { $0.phase?.phase == .top }),
              let impactFrame = frames.first(where: { $0.phase?.phase == .impact }) else {
            return nil
        }

        let backswingTime = topFrame.timestamp - startFrame.timestamp
        let downswingTime = impactFrame.timestamp - topFrame.timestamp

        guard downswingTime > 0.05 else { return nil } // Avoid div by zero

        return Float(backswingTime / downswingTime)
    }

    private func calculateDuration(start: FrameData?, end: FrameData?) -> TimeInterval {
        guard let s = start, let e = end else { return 0 }
        return e.timestamp - s.timestamp
    }

    /// Calculate peak rotational velocity for a given rotation metric
    /// Returns (peakVelocity in deg/s, frameIndex)
    private func calculatePeakRotationalVelocity(
        frames: [FrameData],
        keyPath: KeyPath<FrameKeypoints3D, Float?>
    ) -> (Float, Int) {
        var peakVelocity: Float = 0
        var peakFrame = 0

        // Calculate velocity between consecutive frames using finite differences
        for i in 1 ..< frames.count {
            guard let pose1 = frames[i - 1].pose3D,
                  let pose2 = frames[i].pose3D,
                  let angle1 = pose1[keyPath: keyPath],
                  let angle2 = pose2[keyPath: keyPath] else {
                continue
            }

            let dt = frames[i].timestamp - frames[i - 1].timestamp
            guard dt > 0.001 else { continue } // Minimum 1ms to prevent Inf from subnormal Float division

            // Angular velocity = change in angle / time
            let angularVelocity = abs((angle2 - angle1) / Float(dt))

            if angularVelocity > peakVelocity {
                peakVelocity = angularVelocity
                peakFrame = frames[i].frameIndex
            }
        }

        return (peakVelocity, peakFrame)
    }

    /// Calculate lateral (X-axis) movement between two frames.
    /// Returns signed displacement (positive = toward target, negative = away).
    /// Normalized by hip width downstream to produce dimensionless ratio for CaddieSet.
    private func calculateLateralMovement(from start: FrameData?, to end: FrameData?) -> Float {
        guard let startPose = start?.pose3D,
              let endPose = end?.pose3D,
              let startHip = startPose.midHip,
              let endHip = endPose.midHip else {
            return 0
        }

        // Signed lateral movement — preserves direction for coaching insights
        return endHip.x - startHip.x
    }

    /// Calculate vertical (Y-axis) movement between two frames
    /// Returns displacement in meters (positive = up, negative = down)
    private func calculateVerticalMovement(from start: FrameData?, to end: FrameData?) -> Float {
        guard let startPose = start?.pose3D,
              let endPose = end?.pose3D,
              let startHip = startPose.midHip,
              let endHip = endPose.midHip else {
            return 0
        }

        // Vertical movement is Y-axis displacement
        return endHip.y - startHip.y
    }

    /// Hip width at a given frame (3D distance between left and right hip, meters).
    /// Used to normalize sway/slide into dimensionless body-width ratios.
    private func calculateHipWidth(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let lHip = pose.leftHip?.position,
              let rHip = pose.rightHip?.position else { return nil }
        let d = simd_distance(lHip, rHip)
        return d > 1e-6 ? d : nil
    }

    /// Head movement from address to impact, normalized by hip width.
    /// Returns vertical (Y-axis) and lateral (X-axis) displacement as hip-width ratios.
    private func calculateHeadMovement(
        addressFrame: FrameData?,
        impactFrame: FrameData?,
        hipWidth: Float?
    ) -> (vertical: Float, lateral: Float)? {
        guard let addrHead = addressFrame?.pose3D?.head?.position,
              let impHead = impactFrame?.pose3D?.head?.position,
              let hw = hipWidth, hw > 1e-6 else {
            return nil
        }
        let vertical = (impHead.y - addrHead.y) / hw
        let lateral = (impHead.x - addrHead.x) / hw
        return (vertical, lateral)
    }

    /// Shoulder width at a given frame (3D distance between left and right shoulder, meters).
    /// Used to normalize trail elbow distance into a dimensionless body-width ratio.
    private func calculateShoulderWidth(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let lShoulder = pose.leftShoulder?.position,
              let rShoulder = pose.rightShoulder?.position else { return nil }
        let d = simd_distance(lShoulder, rShoulder)
        return d > 1e-6 ? d : nil
    }

    /// Calculate kinematic sequence data including arm velocities and timing
    private func calculateKinematicSequence(frames: [FrameData]) -> KinematicSequenceData {
        var hipVels: [Float] = []
        var shoulderVels: [Float] = []
        var armVels: [Float] = []
        var clubVels: [Float] = []

        var peakHipVel: Float = 0
        var peakShoulderVel: Float = 0
        var peakArmVel: Float = 0
        var peakClubVel: Float = 0

        // Calculate velocities for each frame
        for i in 1 ..< frames.count {
            let prevFrame = frames[i - 1]
            let currFrame = frames[i]
            let dt = currFrame.timestamp - prevFrame.timestamp

            guard dt > 0.001, // Minimum 1ms to prevent Inf from subnormal Float division
                  let prevPose = prevFrame.pose3D,
                  let currPose = currFrame.pose3D else {
                hipVels.append(0)
                shoulderVels.append(0)
                armVels.append(0)
                clubVels.append(0)
                continue
            }

            // Hip velocity (angular)
            let hipVel: Float
            if let prevHip = prevPose.hipRotationDegrees,
               let currHip = currPose.hipRotationDegrees {
                hipVel = abs((currHip - prevHip) / Float(dt))
                if hipVel > peakHipVel {
                    peakHipVel = hipVel
                }
            } else {
                hipVel = 0
            }
            hipVels.append(hipVel)

            // Shoulder velocity (angular)
            let shoulderVel: Float
            if let prevShoulder = prevPose.shoulderRotationDegrees,
               let currShoulder = currPose.shoulderRotationDegrees {
                shoulderVel = abs((currShoulder - prevShoulder) / Float(dt))
                if shoulderVel > peakShoulderVel {
                    peakShoulderVel = shoulderVel
                }
            } else {
                shoulderVel = 0
            }
            shoulderVels.append(shoulderVel)

            // Arm velocity (angular: shoulder-elbow-wrist angle change in deg/s)
            // Using angular velocity for consistent units across all segments
            let armVel: Float
            if let prevLShoulder = prevPose.leftShoulder,
               let currLShoulder = currPose.leftShoulder,
               let prevLElbow = prevPose.leftElbow,
               let currLElbow = currPose.leftElbow,
               let prevLWrist = prevPose.leftWrist,
               let currLWrist = currPose.leftWrist {
                // Calculate arm swing angle from shoulder-elbow-wrist plane
                let prevVec1 = prevLShoulder.position - prevLElbow.position
                let prevVec2 = prevLWrist.position - prevLElbow.position
                let currVec1 = currLShoulder.position - currLElbow.position
                let currVec2 = currLWrist.position - currLElbow.position

                // Guard against zero-length vectors to prevent NaN from simd_normalize
                let prevVec1Len = simd_length(prevVec1)
                let prevVec2Len = simd_length(prevVec2)
                let currVec1Len = simd_length(currVec1)
                let currVec2Len = simd_length(currVec2)

                if prevVec1Len > 1e-6, prevVec2Len > 1e-6, currVec1Len > 1e-6, currVec2Len > 1e-6 {
                    // Normalize vectors
                    let prevNorm1 = prevVec1 / prevVec1Len
                    let prevNorm2 = prevVec2 / prevVec2Len
                    let currNorm1 = currVec1 / currVec1Len
                    let currNorm2 = currVec2 / currVec2Len

                    // Calculate dot products and clamp to valid range for acos
                    let prevDot = simd_dot(prevNorm1, prevNorm2)
                    let currDot = simd_dot(currNorm1, currNorm2)
                    let prevDotClamped = min(1, max(-1, prevDot))
                    let currDotClamped = min(1, max(-1, currDot))

                    // Convert to degrees
                    let prevAngle = acos(prevDotClamped) * (180.0 / .pi)
                    let currAngle = acos(currDotClamped) * (180.0 / .pi)

                    armVel = abs((currAngle - prevAngle) / Float(dt))
                    if armVel > peakArmVel {
                        peakArmVel = armVel
                    }
                } else {
                    armVel = 0
                }
            } else {
                armVel = 0
            }
            armVels.append(armVel)

            // Club velocity (angular: wrist-to-clubhead angle change in deg/s)
            // Uses club head position relative to wrist to compute angular velocity.
            // COORDINATE SPACE: Both club.boundingBox and 2D wrist (Keypoint2D) are
            // display-space [0,1]. The 3D wrist (Joint3D) is in meters — DO NOT mix.
            let clubVel: Float
            if let prevClub = prevFrame.club?.clubHead,
               let currClub = currFrame.club?.clubHead,
               let prevWrist2D = prevFrame.pose?.leftWrist,
               let currWrist2D = currFrame.pose?.leftWrist {
                // Club angle relative to vertical through the wrist (all display-space)
                let prevClubX = Float(prevClub.boundingBox.midX) - prevWrist2D.x
                let prevClubY = Float(prevClub.boundingBox.midY) - prevWrist2D.y
                let currClubX = Float(currClub.boundingBox.midX) - currWrist2D.x
                let currClubY = Float(currClub.boundingBox.midY) - currWrist2D.y

                let prevAngle = atan2(prevClubX, prevClubY) * (180.0 / .pi)
                let currAngle = atan2(currClubX, currClubY) * (180.0 / .pi)

                clubVel = abs((currAngle - prevAngle) / Float(dt))
                if clubVel > peakClubVel {
                    peakClubVel = clubVel
                }
            } else {
                clubVel = 0
            }
            clubVels.append(clubVel)
        }

        // Calculate sequence score (0-100)
        let idealOrder: [BodySegment] = [.hips, .torso, .arms, .club]

        // Apply smoothing to velocities before scoring and peak identification
        let smoothedHips = smoothVelocities(hipVels)
        let smoothedShoulders = smoothVelocities(shoulderVels)
        let smoothedArms = smoothVelocities(armVels)
        let smoothedClub = smoothVelocities(clubVels)

        // Re-identify peaks on smoothed data
        let peakH = findPeak(smoothedHips)
        let peakS = findPeak(smoothedShoulders)
        let peakA = findPeak(smoothedArms)
        let peakC = findPeak(smoothedClub)

        var peakTimings: [(segment: BodySegment, frame: Int)] = []
        if peakH.value > 0 { peakTimings.append((.hips, peakH.index)) }
        if peakS.value > 0 { peakTimings.append((.torso, peakS.index)) }
        if peakA.value > 0 { peakTimings.append((.arms, peakA.index)) }
        if peakC.value > 0 { peakTimings.append((.club, peakC.index)) }

        // Sort by frame index to get temporal order
        peakTimings.sort { $0.frame < $1.frame }
        let peakVelocityOrder = peakTimings.map(\.segment)

        let sequenceScore = calculateSequenceScore(actual: peakVelocityOrder, ideal: idealOrder)

        // Calculate lead times (time from peak to impact)
        let impactFrame = frames.firstIndex { $0.phase?.phase == .impact } ?? frames.count - 1
        let impactTime = frames[impactFrame].timestamp

        let hipLeadTime: Float = if peakH.index < frames.count {
            Float(impactTime - frames[peakH.index].timestamp)
        } else {
            0
        }

        let shoulderLeadTime: Float = if peakS.index < frames.count {
            Float(impactTime - frames[peakS.index].timestamp)
        } else {
            0
        }

        return KinematicSequenceData(
            hipVelocities: smoothedHips,
            shoulderVelocities: smoothedShoulders,
            armVelocities: smoothedArms,
            clubVelocities: smoothedClub,
            peakVelocityOrder: peakVelocityOrder,
            sequenceScore: sequenceScore,
            hipLeadTime: hipLeadTime,
            shoulderLeadTime: shoulderLeadTime
        )
    }

    private func smoothVelocities(_ vels: [Float], windowSize: Int = 5) -> [Float] {
        guard vels.count >= windowSize else { return vels }
        var smoothed = [Float]()
        let halfWindow = windowSize / 2

        for i in 0 ..< vels.count {
            let start = max(0, i - halfWindow)
            let end = min(vels.count - 1, i + halfWindow)
            let window = vels[start ... end]
            smoothed.append(window.reduce(0, +) / Float(window.count))
        }
        return smoothed
    }

    private func findPeak(_ vels: [Float]) -> (value: Float, index: Int) {
        guard let maxVal = vels.max(), let maxIdx = vels.firstIndex(of: maxVal) else {
            return (0, 0)
        }
        return (maxVal, maxIdx)
    }

    /// Calculate sequence score based on how closely actual matches ideal
    private func calculateSequenceScore(actual: [BodySegment], ideal: [BodySegment]) -> Float {
        guard !actual.isEmpty else { return 0 }

        // Perfect match = 100
        if actual == ideal {
            return 100
        }

        // Score based on number of segments in correct order
        var score: Float = 0
        var lastIdealIndex = -1

        for segment in actual {
            if let idealIndex = ideal.firstIndex(of: segment) {
                if idealIndex > lastIdealIndex {
                    // Segment appears in correct relative order
                    score += 25 // 25 points per correctly ordered segment
                    lastIdealIndex = idealIndex
                }
            }
        }

        return min(score, 100)
    }
}

// MARK: - KinematicSequenceData

/// Helper struct to hold kinematic sequence calculation results
private struct KinematicSequenceData {
    let hipVelocities: [Float]
    let shoulderVelocities: [Float]
    let armVelocities: [Float]
    let clubVelocities: [Float]
    let peakVelocityOrder: [BodySegment]
    let sequenceScore: Float
    let hipLeadTime: Float
    let shoulderLeadTime: Float
}

// MARK: - PlaneDeviationData

/// Helper struct to hold swing plane deviation calculation results
private struct PlaneDeviationData {
    let handPlaneAngleAtAddress: Float?
    let averageDeviation: Float?
    let maxDeviation: Float?
    let trend: PlaneDeviationTrend?

    static let empty = PlaneDeviationData(
        handPlaneAngleAtAddress: nil,
        averageDeviation: nil,
        maxDeviation: nil,
        trend: nil
    )
}

// MARK: - ArmStructureMetricsData

/// Helper struct to hold arm structure calculation results
/// Used for fault detection: casting, chicken wing, flying elbow, disconnection
private struct ArmStructureMetricsData {
    /// Wrist angle at P6 (mid-downswing) in degrees - for casting detection
    /// Pro standard: > 110° indicates maintained lag
    let wristAngleAtP6: Float?

    /// Lead elbow bend after impact in degrees - for chicken wing detection
    /// Pro standard: < 30° (arm should stay extended through impact)
    let leadElbowBendPostImpact: Float?

    /// Trail elbow distance from spine at top in inches - for flying elbow detection
    /// Pro standard: < 8" (elbow stays connected to body)
    let trailElbowDistanceAtTop: Float?

    /// Trail arm gap from body at transition in inches - for disconnection detection
    /// Pro standard: < 10" (arm stays connected during transition)
    let trailArmGapAtTransition: Float?

    static let empty = ArmStructureMetricsData(
        wristAngleAtP6: nil,
        leadElbowBendPostImpact: nil,
        trailElbowDistanceAtTop: nil,
        trailArmGapAtTransition: nil
    )
}

// MARK: - WeightShiftMetricsData

/// Helper struct to hold weight shift calculation results
/// Used for fault detection: reverse pivot, hanging back
private struct WeightShiftMetricsData {
    /// Percentage of weight on lead leg at top (0-100)
    /// Pro standard: 30-40% at top (weight loads on trail side)
    let weightOnLeadLegAtTop: Float?

    /// Percentage of weight on lead leg at impact (0-100)
    /// Pro standard: 80-90% at impact (weight transfers to lead side)
    let weightOnLeadLegAtImpact: Float?

    /// Maximum vertical center of mass movement in inches
    /// Pro standard: < 2" (maintain stable height through swing)
    let maxVerticalCoMMovement: Float?

    /// Maximum weight on trail leg during backswing (0-100)
    /// Pro standard: 60-70% (not excessive)
    let maxWeightOnTrailLeg: Float?

    static let empty = WeightShiftMetricsData(
        weightOnLeadLegAtTop: nil,
        weightOnLeadLegAtImpact: nil,
        maxVerticalCoMMovement: nil,
        maxWeightOnTrailLeg: nil
    )
}

// MARK: - LowerBodyMetricsData

/// Helper struct to hold lower body calculation results
/// Used for fault detection: knee splay, loss of knee flex
private struct LowerBodyMetricsData {
    /// Knee separation increase from address to top in inches
    /// Pro standard: < 4" (knees stay relatively stable)
    let kneeSeparationIncrease: Float?

    /// Trail knee extension (straightening) during backswing in degrees
    /// Pro standard: < 15° (maintain flex for stability)
    let trailKneeExtension: Float?

    static let empty = LowerBodyMetricsData(
        kneeSeparationIncrease: nil,
        trailKneeExtension: nil
    )
}

// MARK: - Arm Structure Calculations

extension StandardBiomechanicsService {
    /// Calculate arm structure metrics for fault detection
    ///
    /// Metrics calculated:
    /// - `wristAngleAtP6`: Angle between forearm and hand vectors at mid-downswing
    /// - `leadElbowBendPostImpact`: Lead arm elbow angle after impact
    /// - `trailElbowDistanceAtTop`: Trail elbow distance from torso at top
    /// - `trailArmGapAtTransition`: Trail arm gap from body at transition
    ///
    /// - Parameters:
    ///   - frames: All frame data
    ///   - addressFrame: Frame at address position
    ///   - topFrame: Frame at top of backswing
    ///   - impactFrame: Frame at impact
    /// - Returns: Arm structure metrics data
    private func calculateArmStructureMetrics(
        frames: [FrameData],
        addressFrame: FrameData?,
        topFrame: FrameData?,
        impactFrame: FrameData?
    ) -> ArmStructureMetricsData {
        // Find P6 frame (mid-downswing) - 50% between top and impact
        let p6Frame = findP6Frame(topFrame: topFrame, impactFrame: impactFrame, frames: frames)

        // Find post-impact frame (first frame after impact)
        let postImpactFrame = findPostImpactFrame(impactFrame: impactFrame, frames: frames)

        // Find transition frame (early downswing, ~20% from top to impact)
        let transitionFrame = findTransitionFrame(topFrame: topFrame, impactFrame: impactFrame, frames: frames)

        // 1. Wrist angle at P6 (for casting detection)
        let wristAngleAtP6 = calculateWristAngle(frame: p6Frame)

        // 2. Lead elbow bend post-impact (for chicken wing detection)
        let leadElbowBendPostImpact = calculateLeadElbowBend(frame: postImpactFrame)

        // 3. Trail elbow distance at top (for flying elbow detection)
        let trailElbowDistanceAtTop = calculateTrailElbowDistance(frame: topFrame, addressFrame: addressFrame)

        // 4. Trail arm gap at transition (for disconnection detection)
        let trailArmGapAtTransition = calculateTrailArmGap(frame: transitionFrame)

        // Log metrics for debugging
        FGLog.bio
            .debug(
                "Arm Structure: wristP6=\(wristAngleAtP6 ?? -1)° elbowBend=\(leadElbowBendPostImpact ?? -1)° trailElbow=\(trailElbowDistanceAtTop ?? -1)\" armGap=\(trailArmGapAtTransition ?? -1)\""
            )

        return ArmStructureMetricsData(
            wristAngleAtP6: wristAngleAtP6,
            leadElbowBendPostImpact: leadElbowBendPostImpact,
            trailElbowDistanceAtTop: trailElbowDistanceAtTop,
            trailArmGapAtTransition: trailArmGapAtTransition
        )
    }

    /// Find P6 frame (mid-downswing) - approximately 50% between top and impact
    private func findP6Frame(topFrame: FrameData?, impactFrame: FrameData?, frames: [FrameData]) -> FrameData? {
        guard let topTime = topFrame?.timestamp,
              let impactTime = impactFrame?.timestamp else { return nil }

        let midTime = (topTime + impactTime) / 2
        return frames.min(by: { abs($0.timestamp - midTime) < abs($1.timestamp - midTime) })
    }

    /// Find first frame after impact
    private func findPostImpactFrame(impactFrame: FrameData?, frames: [FrameData]) -> FrameData? {
        guard let impactTime = impactFrame?.timestamp else { return nil }

        return frames
            .filter { $0.timestamp > impactTime }
            .min(by: { $0.timestamp < $1.timestamp })
    }

    /// Find transition frame (~20% from top to impact)
    private func findTransitionFrame(topFrame: FrameData?, impactFrame: FrameData?, frames: [FrameData]) -> FrameData? {
        guard let topTime = topFrame?.timestamp,
              let impactTime = impactFrame?.timestamp else { return nil }

        let transitionTime = topTime + (impactTime - topTime) * 0.2
        return frames.min(by: { abs($0.timestamp - transitionTime) < abs($1.timestamp - transitionTime) })
    }

    /// Calculate wrist lag angle (forearm-to-club shaft) in degrees.
    /// This is the angle between the lead forearm and the club shaft,
    /// measured at the wrist. Higher = more lag maintained.
    /// ~90° at top (fully cocked), ~170-180° at impact (released).
    ///
    /// Falls back to elbow angle if club data is unavailable.
    private func calculateWristAngle(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let elbow = pose.leftElbow?.position,
              let wrist = pose.leftWrist?.position else { return nil }

        // Forearm vector: elbow to wrist
        let forearmVec = wrist - elbow
        let forearmLen = simd_length(forearmVec)
        guard forearmLen > 1e-6 else { return nil }
        let forearmDir = forearmVec / forearmLen

        // Primary: use club shaft vector (grip → head) for true wrist lag
        if let club = pose.club {
            let clubVec = club.head - club.grip
            let clubLen = simd_length(clubVec)
            if clubLen > 1e-6 {
                let clubDir = clubVec / clubLen

                // Angle between forearm and club shaft at the wrist
                let dotProduct = simd_dot(forearmDir, clubDir)
                let clampedDot = max(-1.0, min(1.0, dotProduct))
                let angleRadians = acos(clampedDot)
                return angleRadians * (180.0 / .pi)
            }
            // Club data exists but shaft is degenerate (head ≈ grip) — fall through to elbow angle
        }

        // Fallback: elbow angle (shoulder-elbow-wrist) when no club data.
        // This is NOT wrist lag but is the best approximation without club tracking.
        FGLog.bio.debug("calculateWristAngle: no club data, falling back to elbow angle (not true wrist lag)")
        guard let shoulder = pose.leftShoulder?.position else { return nil }
        let upperArmVec = elbow - shoulder
        let upperArmLen = simd_length(upperArmVec)
        guard upperArmLen > 1e-6 else { return nil }
        let upperArmDir = upperArmVec / upperArmLen

        let dotProduct = simd_dot(upperArmDir, forearmDir)
        let clampedDot = max(-1.0, min(1.0, dotProduct))
        let angleRadians = acos(clampedDot)
        return angleRadians * (180.0 / .pi)
    }

    /// Calculate lead elbow bend angle post-impact
    /// Returns angle in degrees - higher = more bent (chicken wing)
    private func calculateLeadElbowBend(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let shoulder = pose.leftShoulder?.position,
              let elbow = pose.leftElbow?.position,
              let wrist = pose.leftWrist?.position else { return nil }

        // Calculate 3-point angle at elbow
        let upperArmVec = shoulder - elbow
        let upperArmLen = simd_length(upperArmVec)
        guard upperArmLen > 1e-6 else { return nil }
        let upperArm = upperArmVec / upperArmLen

        let forearmVec = wrist - elbow
        let forearmLen = simd_length(forearmVec)
        guard forearmLen > 1e-6 else { return nil }
        let forearm = forearmVec / forearmLen

        let dotProduct = simd_dot(upperArm, forearm)
        let clampedDot = max(-1.0, min(1.0, dotProduct))
        let angleRadians = acos(clampedDot)
        let angleDegrees = angleRadians * (180.0 / .pi)

        // Return bend angle (180 - straight arm angle)
        // 0° = perfectly straight, higher = more bent
        return 180.0 - angleDegrees
    }

    /// Calculate trail elbow distance from spine/torso at top of backswing.
    /// Returns distance as a ratio of shoulder width (dimensionless).
    /// `addressFrame` provides the reference shoulder width for normalization.
    private func calculateTrailElbowDistance(frame: FrameData?, addressFrame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let trailElbow = pose.rightElbow?.position,
              let chest = pose.chest?.position else { return nil }

        let distance = simd_distance(trailElbow, chest)

        // Normalize by shoulder width at address (dimensionless ratio)
        guard let shoulderWidth = calculateShoulderWidth(frame: addressFrame),
              shoulderWidth > 1e-6 else { return nil }
        return distance / shoulderWidth
    }

    /// Calculate trail arm gap from body at transition
    /// Returns distance in inches
    private func calculateTrailArmGap(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let trailElbow = pose.rightElbow?.position,
              let trailHip = pose.rightHip?.position,
              let trailShoulder = pose.rightShoulder?.position else { return nil }

        // Calculate distance from elbow to the torso plane (hip-shoulder line)
        // Using point-to-line distance in 3D
        let hipToShoulder = trailShoulder - trailHip
        let hipToShoulderLength = simd_length(hipToShoulder)

        // Guard against zero-length vector (would produce NaN from division)
        guard hipToShoulderLength > 1e-6 else { return nil }

        let hipToElbow = trailElbow - trailHip

        // Cross product gives perpendicular vector
        let crossProduct = simd_cross(hipToShoulder, hipToElbow)
        let distance = simd_length(crossProduct) / hipToShoulderLength

        // Convert from meters to inches
        return distance * 39.37
    }
}

// MARK: - Weight Shift Calculations

extension StandardBiomechanicsService {
    /// Calculate weight shift metrics for fault detection
    ///
    /// Metrics calculated:
    /// - `weightOnLeadLegAtTop`: Percentage of weight on lead leg at top (30-40% ideal)
    /// - `weightOnLeadLegAtImpact`: Percentage at impact (80-90% ideal)
    /// - `maxVerticalCoMMovement`: Maximum vertical center of mass movement
    /// - `maxWeightOnTrailLeg`: Peak trail leg loading in backswing
    ///
    /// - Parameters:
    ///   - frames: All frame data
    ///   - addressFrame: Frame at address position
    ///   - topFrame: Frame at top of backswing
    ///   - impactFrame: Frame at impact
    /// - Returns: Weight shift metrics data
    private func calculateWeightShiftMetrics(
        frames: [FrameData],
        addressFrame: FrameData?,
        topFrame: FrameData?,
        impactFrame: FrameData?
    ) -> WeightShiftMetricsData {
        // 1. Weight on lead leg at top
        let weightAtTop = calculateWeightOnLeadLeg(frame: topFrame)

        // 2. Weight on lead leg at impact
        let weightAtImpact = calculateWeightOnLeadLeg(frame: impactFrame)

        // 3. Maximum vertical CoM movement through swing
        let maxVerticalMovement = calculateMaxVerticalCoMMovement(
            frames: frames,
            addressFrame: addressFrame
        )

        // 4. Maximum weight on trail leg (inverse of lead leg min)
        let maxWeightOnTrail = calculateMaxWeightOnTrailLeg(
            frames: frames,
            addressFrame: addressFrame,
            topFrame: topFrame
        )

        // Log metrics for debugging
        FGLog.bio
            .debug(
                "Weight Shift: leadAtTop=\(weightAtTop ?? -1)% leadAtImpact=\(weightAtImpact ?? -1)% vertCoM=\(maxVerticalMovement ?? -1)\" trailMax=\(maxWeightOnTrail ?? -1)%"
            )

        return WeightShiftMetricsData(
            weightOnLeadLegAtTop: weightAtTop,
            weightOnLeadLegAtImpact: weightAtImpact,
            maxVerticalCoMMovement: maxVerticalMovement,
            maxWeightOnTrailLeg: maxWeightOnTrail
        )
    }

    /// Calculate weight distribution on lead leg as percentage (0-100)
    /// Uses center of mass projection onto stance line
    private func calculateWeightOnLeadLeg(frame: FrameData?) -> Float? {
        guard let pose = frame?.pose3D,
              let com = pose.centerOfMass,
              let leftAnkle = pose.leftAnkle?.position,
              let rightAnkle = pose.rightAnkle?.position else { return nil }

        // Project CoM onto stance line (left ankle to right ankle)
        // For a right-handed golfer: left = lead, right = trail
        let stanceLine = leftAnkle - rightAnkle
        let stanceLength = simd_length(stanceLine)

        guard stanceLength > 0.01 else { return 50.0 } // Feet too close together

        let stanceDirection = stanceLine / stanceLength
        let comToTrail = com - rightAnkle

        // Project CoM position onto stance line
        let projection = simd_dot(comToTrail, stanceDirection)

        // Normalize to percentage (0 = all trail, 100 = all lead)
        let percentage = (projection / stanceLength) * 100.0

        // Clamp to 0-100 range
        return max(0, min(100, percentage))
    }

    /// Calculate maximum vertical center of mass movement from address
    /// Returns distance in inches
    private func calculateMaxVerticalCoMMovement(
        frames: [FrameData],
        addressFrame: FrameData?
    ) -> Float? {
        guard let addressCoM = addressFrame?.pose3D?.centerOfMass else { return nil }

        var maxDeviation: Float = 0

        for frame in frames {
            guard let com = frame.pose3D?.centerOfMass else { continue }
            let verticalDiff = abs(com.y - addressCoM.y)
            maxDeviation = max(maxDeviation, verticalDiff)
        }

        // Convert from meters to inches
        return maxDeviation * 39.37
    }

    /// Calculate maximum weight on trail leg during backswing
    /// Returns percentage (0-100)
    private func calculateMaxWeightOnTrailLeg(
        frames: [FrameData],
        addressFrame: FrameData?,
        topFrame: FrameData?
    ) -> Float? {
        guard let addressIndex = addressFrame?.frameIndex,
              let topIndex = topFrame?.frameIndex else { return nil }

        // Only look at backswing frames
        let backswingFrames = frames.filter {
            $0.frameIndex >= addressIndex && $0.frameIndex <= topIndex
        }

        var minLeadWeight: Float = 100

        for frame in backswingFrames {
            if let leadWeight = calculateWeightOnLeadLeg(frame: frame) {
                minLeadWeight = min(minLeadWeight, leadWeight)
            }
        }

        // Trail weight = 100 - lead weight
        return 100 - minLeadWeight
    }
}

// MARK: - Lower Body Calculations

extension StandardBiomechanicsService {
    /// Calculate lower body metrics for fault detection
    ///
    /// Metrics calculated:
    /// - `kneeSeparationIncrease`: Knee separation change from address to top
    /// - `trailKneeExtension`: Trail knee straightening during backswing
    ///
    /// - Parameters:
    ///   - frames: All frame data
    ///   - addressFrame: Frame at address position
    ///   - topFrame: Frame at top of backswing
    /// - Returns: Lower body metrics data
    private func calculateLowerBodyMetrics(
        frames: [FrameData],
        addressFrame: FrameData?,
        topFrame: FrameData?
    ) -> LowerBodyMetricsData {
        // 1. Knee separation increase
        let kneeSeparationIncrease = calculateKneeSeparationChange(
            addressFrame: addressFrame,
            topFrame: topFrame
        )

        // 2. Trail knee extension
        let trailKneeExtension = calculateTrailKneeExtension(
            addressFrame: addressFrame,
            topFrame: topFrame
        )

        // Log metrics for debugging
        FGLog.bio.debug("Lower Body: kneeSep=\(kneeSeparationIncrease ?? -1)\" trailKnee=\(trailKneeExtension ?? -1)°")

        return LowerBodyMetricsData(
            kneeSeparationIncrease: kneeSeparationIncrease,
            trailKneeExtension: trailKneeExtension
        )
    }

    /// Calculate knee separation change from address to top
    /// Returns change in inches (positive = knees moved apart)
    private func calculateKneeSeparationChange(
        addressFrame: FrameData?,
        topFrame: FrameData?
    ) -> Float? {
        guard let addressPose = addressFrame?.pose3D,
              let topPose = topFrame?.pose3D,
              let addrLeftKnee = addressPose.leftKnee?.position,
              let addrRightKnee = addressPose.rightKnee?.position,
              let topLeftKnee = topPose.leftKnee?.position,
              let topRightKnee = topPose.rightKnee?.position else { return nil }

        let addressSeparation = simd_distance(addrLeftKnee, addrRightKnee)
        let topSeparation = simd_distance(topLeftKnee, topRightKnee)

        // Convert difference from meters to inches
        return (topSeparation - addressSeparation) * 39.37
    }

    /// Calculate trail knee extension (straightening) during backswing
    /// Returns angle change in degrees (positive = straightening)
    private func calculateTrailKneeExtension(
        addressFrame: FrameData?,
        topFrame: FrameData?
    ) -> Float? {
        let addressAngle = calculateKneeAngle(frame: addressFrame, isTrailLeg: true)
        let topAngle = calculateKneeAngle(frame: topFrame, isTrailLeg: true)

        guard let addrAngle = addressAngle, let topAngle else { return nil }

        // Extension = increase in angle (straightening)
        // At address, knee should be flexed (~30°), at top might straighten
        return topAngle - addrAngle
    }

    /// Calculate knee angle (3-point angle at knee joint)
    /// Returns angle in degrees (0 = fully bent, 180 = straight)
    private func calculateKneeAngle(frame: FrameData?, isTrailLeg: Bool) -> Float? {
        guard let pose = frame?.pose3D else { return nil }

        let hip: SIMD3<Float>?
        let knee: SIMD3<Float>?
        let ankle: SIMD3<Float>?

        if isTrailLeg {
            // Right leg for right-handed golfer
            hip = pose.rightHip?.position
            knee = pose.rightKnee?.position
            ankle = pose.rightAnkle?.position
        } else {
            // Left leg
            hip = pose.leftHip?.position
            knee = pose.leftKnee?.position
            ankle = pose.leftAnkle?.position
        }

        guard let h = hip, let k = knee, let a = ankle else { return nil }

        // Calculate 3-point angle at knee
        let thighVec = h - k
        let thighLen = simd_length(thighVec)
        guard thighLen > 1e-6 else { return nil }
        let thigh = thighVec / thighLen

        let shinVec = a - k
        let shinLen = simd_length(shinVec)
        guard shinLen > 1e-6 else { return nil }
        let shin = shinVec / shinLen

        let dotProduct = simd_dot(thigh, shin)
        let clampedDot = max(-1.0, min(1.0, dotProduct))
        let angleRadians = acos(clampedDot)

        return angleRadians * (180.0 / .pi)
    }
}

// MARK: - X-Factor Stretch Calculation

extension StandardBiomechanicsService {
    /// Calculate X-Factor stretch (increase in X-Factor during transition)
    ///
    /// X-Factor stretch occurs when hips begin rotating toward target while
    /// shoulders continue turning back, momentarily increasing the separation.
    ///
    /// - Parameters:
    ///   - frames: All frame data
    ///   - topFrame: Frame at top of backswing
    ///   - impactFrame: Frame at impact
    /// - Returns: X-Factor stretch in degrees (positive = good stretch)
    private func calculateXFactorStretch(
        frames: [FrameData],
        topFrame: FrameData?,
        impactFrame: FrameData?
    ) -> Float {
        guard let topIndex = topFrame?.frameIndex,
              let impactIndex = impactFrame?.frameIndex,
              let xFactorAtTop = topFrame?.pose3D?.xFactor else { return 0 }

        // Scan early downswing (first 30% of downswing) for peak X-Factor
        let downswingDuration = impactIndex - topIndex
        let transitionEnd = topIndex + Int(Float(downswingDuration) * 0.3)

        let transitionFrames = frames.filter {
            $0.frameIndex >= topIndex && $0.frameIndex <= transitionEnd
        }

        // X-Factor is signed: positive = shoulders more rotated than hips (backswing).
        // At transition, hips start opening while shoulders stay closed, so X-Factor
        // (shoulder - hip) increases. Stretch = peak X-Factor in transition - X-Factor at top.
        var maxXFactor: Float = xFactorAtTop

        for frame in transitionFrames {
            if let xFactor = frame.pose3D?.xFactor {
                maxXFactor = max(maxXFactor, xFactor)
            }
        }

        // X-Factor stretch = peak X-Factor in transition minus X-Factor at top
        // Positive stretch = good sequencing (hips leading shoulders)
        let stretch = maxXFactor - xFactorAtTop

        FGLog.bio.debug("X-Factor Stretch: \(stretch)° (ideal: 5-10°)")

        return stretch
    }
}

// MARK: - Plane Deviation Calculation

extension StandardBiomechanicsService {
    /// Calculate swing plane deviation metrics from downswing hand positions
    ///
    /// Algorithm:
    /// 1. Compute reference plane from address frame (shoulder-to-hand line)
    /// 2. For each downswing frame, calculate hand deviation from this plane
    /// 3. Aggregate into average, max, and trend
    ///
    /// - Parameters:
    ///   - frames: All frame data
    ///   - addressFrame: Frame at address position
    ///   - topFrame: Frame at top of backswing
    ///   - impactFrame: Frame at impact
    /// - Returns: Plane deviation metrics
    private func calculatePlaneDeviation(
        frames: [FrameData],
        addressFrame: FrameData?,
        topFrame: FrameData?,
        impactFrame: FrameData?
    ) -> PlaneDeviationData {
        // Need 3D pose data and key frames
        guard let addrPose = addressFrame?.pose3D,
              let _ = topFrame?.pose3D,
              let _ = impactFrame?.pose3D,
              let addrHand = addrPose.midHand,
              let addrShoulder = addrPose.midShoulder else {
            return .empty
        }

        // 1. Calculate hand plane angle at address (degrees from horizontal)
        // This is the angle from shoulder to hand relative to horizontal
        let shoulderToHand = addrHand - addrShoulder
        let horizontalDistance = sqrt(shoulderToHand.x * shoulderToHand.x + shoulderToHand.z * shoulderToHand.z)
        let verticalDistance = -shoulderToHand.y // Y is up, so negate for "down to hand"
        let handPlaneAngle = atan2(verticalDistance, horizontalDistance) * (180.0 / .pi)

        // 2. Compute reference swing plane from address pose using actual 3D body orientation
        // The plane passes through the shoulder-hand line and its normal is perpendicular
        // to the swing direction in 3D space (not just 2D projection).
        let planePoint = addrHand

        // Use actual shoulder orientation to define the swing plane:
        // The plane contains the shoulder-to-hand vector and the shoulder-line vector,
        // so its normal is their cross product.
        let shoulderLine: SIMD3<Float>
        if let leftShoulder = addrPose.leftShoulder?.position,
           let rightShoulder = addrPose.rightShoulder?.position {
            let shoulderDiff = leftShoulder - rightShoulder
            let shoulderLength = simd_length(shoulderDiff)
            // Guard against zero-length vector (would produce NaN)
            if shoulderLength > 1e-6 {
                shoulderLine = shoulderDiff / shoulderLength
            } else {
                shoulderLine = SIMD3<Float>(1, 0, 0)
            }
        } else {
            // Fallback: assume shoulders along X axis
            shoulderLine = SIMD3<Float>(1, 0, 0)
        }

        // Guard against zero-length shoulderToHand vector
        let shoulderToHandLength = simd_length(shoulderToHand)
        guard shoulderToHandLength > 1e-6 else {
            return PlaneDeviationData(
                handPlaneAngleAtAddress: handPlaneAngle,
                averageDeviation: nil,
                maxDeviation: nil,
                trend: nil
            )
        }
        let swingDirection = shoulderToHand / shoulderToHandLength

        // Cross product of parallel/anti-parallel vectors is zero - guard against NaN
        let crossProduct = simd_cross(swingDirection, shoulderLine)
        let crossLength = simd_length(crossProduct)
        guard crossLength > 1e-6 else {
            return PlaneDeviationData(
                handPlaneAngleAtAddress: handPlaneAngle,
                averageDeviation: nil,
                maxDeviation: nil,
                trend: nil
            )
        }
        let planeNormal = crossProduct / crossLength

        // 3. Get downswing frames (from top to impact)
        let topFrameIndex = topFrame?.frameIndex ?? 0
        let impactFrameIndex = impactFrame?.frameIndex ?? frames.count

        let downswingFrames = frames.filter { frame in
            frame.frameIndex >= topFrameIndex && frame.frameIndex <= impactFrameIndex
        }

        guard downswingFrames.count >= 3 else {
            return PlaneDeviationData(
                handPlaneAngleAtAddress: handPlaneAngle,
                averageDeviation: nil,
                maxDeviation: nil,
                trend: nil
            )
        }

        // 4. Calculate deviation for each downswing frame
        var deviations: [Float] = []

        for frame in downswingFrames {
            guard let handPos = frame.pose3D?.midHand else { continue }

            // Signed distance from hand to plane
            let toHand = handPos - planePoint
            let signedDistance = simd_dot(toHand, planeNormal)

            // Convert distance to angular deviation using actual arm length from pose
            let armLength = simd_distance(addrShoulder, addrHand)
            let effectiveArmLength = max(armLength, 0.3) // Minimum 0.3m to prevent division issues
            let angularDeviation = atan(signedDistance / effectiveArmLength) * (180.0 / .pi)

            deviations.append(angularDeviation)
        }

        guard !deviations.isEmpty else {
            return PlaneDeviationData(
                handPlaneAngleAtAddress: handPlaneAngle,
                averageDeviation: nil,
                maxDeviation: nil,
                trend: nil
            )
        }

        // 5. Calculate aggregate metrics
        let averageDeviation = deviations.reduce(0, +) / Float(deviations.count)
        let maxDeviation = deviations.map { abs($0) }.max() ?? 0

        // 6. Analyze trend
        let trend = analyzePlaneDeviationTrend(deviations: deviations)

        return PlaneDeviationData(
            handPlaneAngleAtAddress: handPlaneAngle,
            averageDeviation: averageDeviation,
            maxDeviation: maxDeviation,
            trend: trend
        )
    }

    /// Analyze the trend of plane deviations through the downswing
    /// - Parameter deviations: Array of deviation values from top to impact
    /// - Returns: The deviation trend pattern
    private func analyzePlaneDeviationTrend(deviations: [Float]) -> PlaneDeviationTrend {
        guard deviations.count >= 5 else { return .consistent }

        // Split into first half and second half
        let midpoint = deviations.count / 2
        let firstHalf = Array(deviations.prefix(midpoint))
        let secondHalf = Array(deviations.suffix(deviations.count - midpoint))

        let firstAvg = firstHalf.reduce(0, +) / Float(firstHalf.count)
        let secondAvg = secondHalf.reduce(0, +) / Float(secondHalf.count)
        let change = secondAvg - firstAvg

        // Calculate variance to detect erratic patterns
        let variance = deviations.map { pow($0 - (deviations.reduce(0, +) / Float(deviations.count)), 2) }
            .reduce(0, +) / Float(deviations.count)
        let stdDev = sqrt(variance)

        // High variance indicates erratic pattern
        if stdDev > 8.0 {
            return .erratic
        }

        // Determine trend direction
        if abs(change) < 3.0 {
            return .consistent
        } else if change > 5.0 {
            // Started shallow (negative), moved steep (positive)
            return .shallowToSteep
        } else if change < -5.0 {
            // Started steep (positive), moved shallow (negative)
            return .steepToShallow
        } else {
            return .consistent
        }
    }
}

// MARK: - Factory Extension

extension BiomechanicsService where Self == StandardBiomechanicsService {
    /// Create default biomechanics service
    public static var standard: StandardBiomechanicsService {
        StandardBiomechanicsService()
    }
}
