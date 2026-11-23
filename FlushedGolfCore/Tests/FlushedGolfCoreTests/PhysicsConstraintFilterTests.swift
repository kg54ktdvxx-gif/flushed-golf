// MARK: - PhysicsConstraintFilterTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for PhysicsConstraintFilter

import CoreGraphics
@testable import FlushedGolfCore
import XCTest

@available(iOS 18, macOS 15, *)
final class PhysicsConstraintFilterTests: XCTestCase {
    // MARK: - Helpers

    /// Reference sampling rate for the synthetic sequences: `frame` maps to `frame / 240` seconds
    /// unless `timestamp` is given. All limits are in seconds, so the tests state elapsed time explicitly.
    private let fps: Double = 240

    private func makeDetection(
        frame: Int,
        timestamp: TimeInterval? = nil,
        clubX: CGFloat,
        clubY: CGFloat,
        confidence: Float = 0.9,
        gripCenter: CGPoint? = nil,
        leftWrist: CGPoint? = CGPoint(x: 0.5, y: 0.5),
        leftWristConf: Float = 0.9,
        rightWrist: CGPoint? = CGPoint(x: 0.5, y: 0.5),
        rightWristConf: Float = 0.9,
        shoulderMidX: Float? = nil,
        phase: SwingPhase? = nil,
        synthesised: Bool = false
    ) -> PhysicsConstraintFilter.Detection {
        PhysicsConstraintFilter.Detection(
            frameIndex: frame,
            timestamp: timestamp ?? Double(frame) / fps,
            clubHeadCenter: CGPoint(x: clubX, y: clubY),
            confidence: confidence,
            gripCenter: gripCenter,
            leftWrist: leftWrist,
            leftWristConfidence: leftWristConf,
            rightWrist: rightWrist,
            rightWristConfidence: rightWristConf,
            shoulderMidX: shoulderMidX,
            phase: phase,
            isSynthesised: synthesised
        )
    }

    // MARK: - 1. Empty Input

    func testEmptyInputReturnsEmptyResult() {
        let filter = PhysicsConstraintFilter()
        let result = filter.filter([])

        XCTAssertEqual(result.acceptedCount, 0)
        XCTAssertEqual(result.rejectedCount, 0)
        XCTAssertEqual(result.noPivotCount, 0)
    }

    // MARK: - 2. Club Length Bound — Accepted

    func testClubWithinRadiusBoundsAccepted() {
        let filter = PhysicsConstraintFilter()
        // Wrist midpoint at (0.5, 0.5), club head at (0.7, 0.5) → radius = 0.2
        let detection = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        let result = filter.filter([detection])

        XCTAssertEqual(result.acceptedCount, 1)
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 3. Club Length Bound — Too Close

    func testClubTooCloseToWristRejected() {
        let filter = PhysicsConstraintFilter()
        // Wrist midpoint at (0.5, 0.5), club head at (0.52, 0.5) → radius = 0.02 < 0.08
        let detection = makeDetection(frame: 0, clubX: 0.52, clubY: 0.5)
        let result = filter.filter([detection])

        XCTAssertEqual(result.acceptedCount, 0)
        XCTAssertEqual(result.rejectedCount, 1)
        if case let .tooCloseToWrist(r) = result.rejected.first?.reason {
            XCTAssertLessThan(r, 0.08)
        } else {
            XCTFail("Expected tooCloseToWrist rejection")
        }
    }

    /// The same head, when the motion stage's path holds it, is the club pointing at the camera
    /// (the top of the backswing from behind), not the hands: it stays
    func testClubCloseToWristThatTheMotionPathHoldsIsKept() {
        let filter = PhysicsConstraintFilter()
        let held = PhysicsConstraintFilter.Detection(
            frameIndex: 0, timestamp: 0, clubHeadCenter: CGPoint(x: 0.52, y: 0.5), confidence: 0.9,
            leftWrist: CGPoint(x: 0.5, y: 0.5), leftWristConfidence: 0.9,
            rightWrist: CGPoint(x: 0.5, y: 0.5), rightWristConfidence: 0.9,
            heldByMotionPath: true
        )
        let result = filter.filter([held])

        XCTAssertEqual(result.acceptedCount, 1)
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 4. Club Length Bound — Too Far

    func testClubTooFarFromWristRejected() {
        let filter = PhysicsConstraintFilter()
        // Wrist midpoint at (0.5, 0.5), club head at (0.05, 0.05) → radius ≈ 0.636 > 0.50
        let detection = makeDetection(frame: 0, clubX: 0.05, clubY: 0.05)
        let result = filter.filter([detection])

        XCTAssertEqual(result.acceptedCount, 0)
        XCTAssertEqual(result.rejectedCount, 1)
        if case let .tooFarFromWrist(r) = result.rejected.first?.reason {
            XCTAssertGreaterThan(r, 0.50)
        } else {
            XCTFail("Expected tooFarFromWrist rejection")
        }
    }

    /// A golfer near the camera: the club lying across the picture reads further than half of it
    /// from the hands. On the owner's seven home swings of 22 Nov 2026 (golfer 0.45 of the picture)
    /// 579 heads were refused as too far by the limit of half the picture, with the furthest real
    /// head at 0.63. With the golfer's reach known, the limit follows the reach.
    func testAClubAcrossThePictureIsKeptWhenTheGolfersReachAllowsIt() {
        // Hands at (0.5, 0.5); the head level with them, 0.60 of the picture's width away
        let across = makeDetection(frame: 0, clubX: 0.5 + 0.60, clubY: 0.5)

        XCTAssertEqual(PhysicsConstraintFilter().filter([across]).acceptedCount, 0, "half the picture, whoever stands in it")

        // As the path stage sets the gate for a golfer 0.45 of an upright picture tall
        let standard = ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: 9.0 / 16.0, golferHeight: 0.45)
        let limit = try? XCTUnwrap(standard.gate.reachLimit)
        XCTAssertGreaterThan(limit ?? 0, 0.63, "the furthest real head of 22 Nov must pass")
        XCTAssertEqual(PhysicsConstraintFilter(configuration: standard.gate).filter([across]).acceptedCount, 1)

        // The golfer's height not known: the gate keeps its own limit
        XCTAssertNil(ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: 9.0 / 16.0).gate.reachLimit)
        // A small golfer far away: never tighter than the gate's own
        let far = ClubTrailPostProcessor.Configuration.standard(minConfidence: 0.3, aspect: 9.0 / 16.0, golferHeight: 0.15)
        XCTAssertGreaterThanOrEqual(far.gate.reachLimit ?? 0, far.gate.maxClubRadius)
    }

    // MARK: - 5. Max Displacement — Accepted

    func testSmallDisplacementBetweenFramesAccepted() {
        let filter = PhysicsConstraintFilter()
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        // displacement 0.02 ≤ limit 0.02 + 8.5 × (1/240) = 0.055
        let d2 = makeDetection(frame: 1, clubX: 0.72, clubY: 0.5)
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.acceptedCount, 2)
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 6. Max Displacement — Rejected

    func testExcessiveDisplacementRejected() {
        let filter = PhysicsConstraintFilter()
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        // 4 ms later it has jumped 0.25 (> 0.02 + 30/240 = 0.145 limit for that Δt); the
        // reference is fresh (< referenceStaleAfter) so no cascade-break
        let d2 = makeDetection(frame: 1, clubX: 0.95, clubY: 0.5)
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.acceptedCount, 1)
        XCTAssertEqual(result.rejectedCount, 1)
        if case let .excessiveDisplacement(d, limit) = result.rejected.first?.reason {
            XCTAssertGreaterThan(d, limit)
        } else {
            XCTFail("Expected excessiveDisplacement rejection")
        }
    }

    // MARK: - 7. Displacement Limit Scales with Elapsed Time

    func testDisplacementLimitScalesWithElapsedTime() {
        // Explicit 8.5 norm/s so the test exercises the Δt scaling, not the displacement cap.
        let filter = PhysicsConstraintFilter(configuration: .init(maxSpeed: 8.5))
        let d0 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        // 0.15 in 4 ms exceeds 0.02 + 8.5/240 = 0.055 → rejected
        let fast = filter.filter([d0, makeDetection(frame: 1, clubX: 0.85, clubY: 0.5)])
        XCTAssertEqual(fast.acceptedCount, 1)
        // Same displacement = 0.15 but 16.7 ms later → limit = 0.02 + 8.5 × 0.0167 = 0.16
        let slow = filter.filter([d0, makeDetection(frame: 4, clubX: 0.85, clubY: 0.5)])
        XCTAssertEqual(slow.acceptedCount, 2, "0.15 displacement should be within the 0.16 limit for 16.7 ms")
    }

    func testDriverImpactSpeedAcceptedByDefault() {
        // Measured on the owner's 2019 DTL driver clip at 240 fps: the raw YOLO head moved
        // 0.066 of the frame between pipeline frames 555 and 556 (16 norm/s) with confidence
        // 0.86–0.93. The default gate must keep such frames; 8.5 norm/s stripped the head from
        // the impact frames 556–562.
        let filter = PhysicsConstraintFilter()
        var detections: [PhysicsConstraintFilter.Detection] = []
        // Arc of radius 0.30 around the hands at (0.5, 0.4): 0.06 of the frame per 240 fps step
        // (14.4 norm/s; 0.2 rad per step = 48 rad/s, under the impact angular limit).
        let pivot = CGPoint(x: 0.5, y: 0.4)
        for frame in 0 ..< 8 {
            let angle = 2.0 + 0.2 * Double(frame)
            detections.append(makeDetection(
                frame: frame,
                clubX: pivot.x + 0.30 * cos(angle),
                clubY: pivot.y + 0.30 * sin(angle),
                leftWrist: pivot, rightWrist: pivot,
                phase: .impact
            ))
        }
        let result = filter.filter(detections)
        XCTAssertEqual(result.rejectedCount, 0, "a continuous 14–16 norm/s arc at impact is a real driver, not a jump")
        XCTAssertEqual(result.acceptedCount, detections.count)
    }

    // MARK: - Synthesised detections (1 Nov 2026, owner's indoor clips)

    func testFrozenTrackerRepeatsAreRejected() {
        // Clip 1 frames 738–780: the vision tracker returned (0.753, 0.638) for 40 frames with
        // decaying confidence after the club had left. A synthesised repeat of the previous
        // position is rejected; a synthesised position that moves is still a candidate.
        let filter = PhysicsConstraintFilter(configuration: .downTheLine)
        let result = filter.filter([
            makeDetection(frame: 0, clubX: 0.70, clubY: 0.50),
            makeDetection(frame: 1, clubX: 0.70, clubY: 0.50, confidence: 0.6, synthesised: true),
            makeDetection(frame: 2, clubX: 0.7005, clubY: 0.50, confidence: 0.5, synthesised: true),
            makeDetection(frame: 3, clubX: 0.72, clubY: 0.50, confidence: 0.5, synthesised: true),
        ])
        XCTAssertEqual(result.acceptedFrameIndices, [0, 3])
        XCTAssertEqual(result.rejected.map(\.reason.kind), ["frozenTracker", "frozenTracker"])
    }

    func testSynthesisedDetectionsNeverAnchorTheReference() {
        // Tight limit so the two candidate references give different verdicts:
        // 8.5 norm/s, 25 ms after frame 0 → limit 0.02 + 8.5 × 0.025 = 0.2325.
        let filter = PhysicsConstraintFilter(configuration: .init(
            maxSpeed: 8.5,
            enableSideConstraint: false, enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false, addressExclusionEnabled: false
        ))
        var detections = [makeDetection(frame: 0, clubX: 0.60, clubY: 0.50)]
        // Optical flow drifting the wrong way, 0.01 per frame (not frozen, so accepted as points)
        for frame in 1 ... 5 {
            detections.append(makeDetection(frame: frame, clubX: 0.60 - 0.01 * CGFloat(frame), clubY: 0.50, confidence: 0.5, synthesised: true))
        }
        // The detector's next real position: 0.20 from frame 0 (accepted), 0.25 from the last
        // synthesised point (would be rejected if that point had become the reference).
        detections.append(makeDetection(frame: 6, clubX: 0.80, clubY: 0.50, confidence: 0.9))
        let result = filter.filter(detections)
        XCTAssertEqual(result.acceptedFrameIndices, [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(result.rejectedCount, 0)
    }

    func testConsensusRunOverridesWrongReference() {
        // Clip 1 frames 706–732: a 0.4-confidence hit on the hands anchored the gate; the real
        // head then reappeared 0.4 of the frame away and ten 0.7–0.9 detections were rejected
        // for the whole referenceStaleAfter. Three mutually consistent confident detections
        // must replace the reference instead.
        let filter = PhysicsConstraintFilter(configuration: .downTheLine)
        let result = filter.filter([
            makeDetection(frame: 0, clubX: 0.30, clubY: 0.50, confidence: 0.4),
            makeDetection(frame: 1, clubX: 0.70, clubY: 0.50, confidence: 0.9),
            makeDetection(frame: 2, clubX: 0.72, clubY: 0.50, confidence: 0.9),
            makeDetection(frame: 3, clubX: 0.74, clubY: 0.50, confidence: 0.9),
            makeDetection(frame: 4, clubX: 0.76, clubY: 0.50, confidence: 0.9),
        ])
        XCTAssertEqual(result.acceptedFrameIndices, [0, 1, 2, 3, 4])
        XCTAssertEqual(result.rejectedCount, 0)
    }

    func testInconsistentConfidentHitsDoNotOverride() {
        // Three confident hits that disagree with the reference AND with one another are noise.
        let filter = PhysicsConstraintFilter(configuration: .downTheLine)
        let result = filter.filter([
            makeDetection(frame: 0, clubX: 0.30, clubY: 0.50, confidence: 0.9),
            makeDetection(frame: 1, clubX: 0.70, clubY: 0.50, confidence: 0.9),
            makeDetection(frame: 2, clubX: 0.70, clubY: 0.90, confidence: 0.9),
            makeDetection(frame: 3, clubX: 0.95, clubY: 0.50, confidence: 0.9),
        ])
        XCTAssertEqual(result.acceptedFrameIndices, [0])
        XCTAssertEqual(result.rejectedCount, 3)
    }

    func testDisplacementLimitIsIndependentOfFrameIndex() {
        // The same two samples 16.7 ms apart must be judged the same whether they are
        // 4 frames apart at 240 fps or 1 frame apart at 60 fps.
        let filter = PhysicsConstraintFilter()
        let at240 = filter.filter([
            makeDetection(frame: 0, timestamp: 0, clubX: 0.7, clubY: 0.5),
            makeDetection(frame: 4, timestamp: 4.0 / 240, clubX: 0.85, clubY: 0.5),
        ])
        let at60 = filter.filter([
            makeDetection(frame: 0, timestamp: 0, clubX: 0.7, clubY: 0.5),
            makeDetection(frame: 1, timestamp: 1.0 / 60, clubX: 0.85, clubY: 0.5),
        ])
        XCTAssertEqual(at240.acceptedCount, 2)
        XCTAssertEqual(at60.acceptedCount, 2)

        // And 4 ms apart it is a jump at either rate
        let fast = filter.filter([
            makeDetection(frame: 0, timestamp: 0, clubX: 0.7, clubY: 0.5),
            makeDetection(frame: 1, timestamp: 1.0 / 240, clubX: 0.85, clubY: 0.5),
        ])
        XCTAssertEqual(fast.rejectedCount, 1)
    }

    // MARK: - 8–9. Phase-Aware Side Constraint (face-on: the image is the golfer's mirror)

    /// Face-on, a right-hander's trail side is screen LEFT. The owner's 15 Nov 2026 driver had
    /// correct backswing heads at x 0.25–0.30 with the shoulder midpoint at ~0.47; the old rule
    /// rejected all of them. Values here are taken from that clip.
    func testRightHanderBackswingOnScreenLeftAccepted() {
        let filter = PhysicsConstraintFilter(handedness: .rightHanded)
        let detection = makeDetection(frame: 0, clubX: 0.26, clubY: 0.5, shoulderMidX: 0.47, phase: .toeUp)
        XCTAssertEqual(filter.filter([detection]).acceptedCount, 1)
    }

    func testRightHanderBackswingWellOnLeadSideRejected() {
        let filter = PhysicsConstraintFilter(handedness: .rightHanded)
        // Lead side is screen right: 0.70 is 0.23 past the midline
        let detection = makeDetection(frame: 0, clubX: 0.70, clubY: 0.3, shoulderMidX: 0.47, phase: .toeUp)
        let result = filter.filter([detection])
        XCTAssertEqual(result.rejectedCount, 1)
        if case .wrongSideForPhase = result.rejected.first?.reason {} else {
            XCTFail("Expected wrongSideForPhase, got \(String(describing: result.rejected.first?.reason))")
        }
    }

    func testLeftHanderIsTheMirrorImage() {
        let filter = PhysicsConstraintFilter(handedness: .leftHanded)
        let backswingOK = makeDetection(frame: 0, clubX: 1 - 0.26, clubY: 0.5, shoulderMidX: 1 - 0.47, phase: .toeUp)
        XCTAssertEqual(filter.filter([backswingOK]).acceptedCount, 1)
        let backswingWrong = makeDetection(frame: 0, clubX: 1 - 0.70, clubY: 0.3, shoulderMidX: 1 - 0.47, phase: .toeUp)
        XCTAssertEqual(filter.filter([backswingWrong]).rejectedCount, 1)
    }

    /// Face-on, the club crosses towards the target late in the backswing, points at it at the
    /// top, and wraps behind the head to the trail side after impact. Only toe-up is checked.
    func testOnlyToeUpIsSideChecked() {
        let filter = PhysicsConstraintFilter(handedness: .rightHanded)
        // 15 Nov clip, frame 760 (mid backswing, crossing over): x 0.60, midline 0.47
        let lateBackswing = makeDetection(frame: 0, clubX: 0.60, clubY: 0.25, shoulderMidX: 0.47, phase: .midBackswing)
        XCTAssertEqual(filter.filter([lateBackswing]).acceptedCount, 1)
        let top = makeDetection(frame: 0, clubX: 0.62, clubY: 0.3, shoulderMidX: 0.47, phase: .top)
        XCTAssertEqual(filter.filter([top]).acceptedCount, 1)
        let followThrough = makeDetection(frame: 0, clubX: 0.32, clubY: 0.25, shoulderMidX: 0.49, phase: .followThrough)
        XCTAssertEqual(filter.filter([followThrough]).acceptedCount, 1)
        let finish = makeDetection(frame: 0, clubX: 0.28, clubY: 0.3, shoulderMidX: 0.49, phase: .finish)
        XCTAssertEqual(filter.filter([finish]).acceptedCount, 1)
    }

    // MARK: - 10. Pivot Derivation — Grip Preferred Over Wrists

    func testGripCenterPreferredOverWrists() {
        let filter = PhysicsConstraintFilter()
        // Grip at (0.4, 0.4), wrists at (0.5, 0.5)
        // Club at (0.6, 0.4) → radius from grip = 0.2 (accepted)
        // If wrists were used: radius from (0.5,0.5) to (0.6,0.4) ≈ 0.14 (also accepted)
        // Test by putting club in a position accepted from grip but rejected from wrists
        // Club at (0.78, 0.4) → from grip (0.4,0.4) = 0.38 (accepted < 0.50)
        //                     → from wrists (0.9,0.9) = ridiculous
        let detection = PhysicsConstraintFilter.Detection(
            frameIndex: 0,
            timestamp: 0,
            clubHeadCenter: CGPoint(x: 0.78, y: 0.4),
            confidence: 0.9,
            gripCenter: CGPoint(x: 0.4, y: 0.4),
            leftWrist: CGPoint(x: 0.9, y: 0.9),
            leftWristConfidence: 0.9,
            rightWrist: CGPoint(x: 0.9, y: 0.9),
            rightWristConfidence: 0.9,
            shoulderMidX: nil,
            phase: nil
        )
        let result = filter.filter([detection])

        XCTAssertEqual(result.acceptedCount, 1, "Should use grip center (0.4,0.4) not wrists (0.9,0.9)")
    }

    // MARK: - 11. No Pivot Available — Pass Through

    func testNoPivotPassesThrough() {
        let filter = PhysicsConstraintFilter()
        let detection = PhysicsConstraintFilter.Detection(
            frameIndex: 0,
            timestamp: 0,
            clubHeadCenter: CGPoint(x: 0.5, y: 0.5),
            confidence: 0.9,
            gripCenter: nil,
            leftWrist: nil,
            leftWristConfidence: 0,
            rightWrist: nil,
            rightWristConfidence: 0,
            shoulderMidX: nil,
            phase: nil
        )
        let result = filter.filter([detection])

        XCTAssertEqual(result.acceptedCount, 1)
        XCTAssertEqual(result.noPivotCount, 1)
    }

    // MARK: - 12. All Rejected Returns Empty Accepted List

    func testAllRejectedReturnsEmptyAccepted() {
        let filter = PhysicsConstraintFilter()
        // All too close to wrist
        let detections = (0 ..< 5).map { i in
            makeDetection(frame: i, clubX: 0.51, clubY: 0.5) // radius = 0.01 < 0.08
        }
        let result = filter.filter(detections)

        XCTAssertEqual(result.acceptedCount, 0)
        XCTAssertEqual(result.rejectedCount, 5)
        // All should be tooCloseToWrist
        for rejected in result.rejected {
            if case .tooCloseToWrist = rejected.reason {
                // Expected
            } else {
                XCTFail("Expected tooCloseToWrist, got \(rejected.reason)")
            }
        }
    }

    // MARK: - 13. Plausibility Scores Returned for Accepted Detections

    func testPlausibilityScoresReturnedForAcceptedDetections() {
        let filter = PhysicsConstraintFilter()
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        let d2 = makeDetection(frame: 1, clubX: 0.72, clubY: 0.5)
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.scoredDetections.count, 2)
        // Both should have plausibility > 0
        for scored in result.scoredDetections {
            XCTAssertGreaterThan(scored.plausibilityScore, 0)
            XCTAssertLessThanOrEqual(scored.plausibilityScore, 1.0)
        }
    }

    // MARK: - 14. Plausibility Score Higher for Smooth Motion

    func testPlausibilityScoreHigherForSmoothMotion() {
        let filter = PhysicsConstraintFilter()
        // Smooth motion: consistent direction, small displacement
        let detections = (0 ..< 5).map { i in
            makeDetection(frame: i, clubX: 0.7 + CGFloat(i) * 0.01, clubY: 0.5)
        }
        let result = filter.filter(detections)

        XCTAssertEqual(result.acceptedCount, 5)
        // Later detections with established direction should score well
        if let lastScore = result.scoredDetections.last {
            XCTAssertGreaterThan(lastScore.plausibilityScore, 0.5, "Smooth motion should score high")
        }
    }

    // MARK: - 15. Angular Velocity Rejection at Address Phase

    func testAngularVelocityRejectsWildJumpAtAddress() {
        // At address, max angular velocity is 7.5 rad/s (very slow).
        // A moderate angular change that passes displacement but fails angular velocity.
        let config = PhysicsConstraintFilter.Configuration(
            maxSpeed: 40, // Raise the displacement limit (0.02 + 40/240 = 0.19) so it doesn't reject first
            enableAngularVelocityConstraint: true,
            enableDirectionContinuity: false // Disable so we isolate angular velocity
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Pivot at (0.5, 0.5). First detection at angle ~0 (right of pivot), radius 0.2
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5, phase: .address)
        // Second detection rotated ~60 degrees (1.05 rad) in 1 frame at 240fps
        // angular velocity = 1.05 / (1/240) = 252 rad/s >> 7.5 (address limit)
        // displacement = 0.2 (within raised limit of 0.15... actually that's over 0.15)
        // Use a smaller rotation: ~30 degrees (0.52 rad)
        // Club at radius 0.2 from pivot, angle offset 0.52 rad
        // displacement = 2 * 0.2 * sin(0.52/2) ≈ 0.103 < 0.15
        // angular velocity = 0.52 / (1/240) = 125 rad/s >> 7.5
        let angle: CGFloat = 0.52
        let d2 = makeDetection(
            frame: 1,
            clubX: 0.5 + 0.2 * cos(angle),
            clubY: 0.5 + 0.2 * sin(angle),
            phase: .address
        )
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.acceptedCount, 1, "First detection accepted")
        XCTAssertEqual(result.rejectedCount, 1, "Angular velocity violation at address should be rejected")
        if case .excessiveAngularVelocity = result.rejected.first?.reason {
            // Expected
        } else {
            XCTFail("Expected excessiveAngularVelocity, got \(String(describing: result.rejected.first?.reason))")
        }
    }

    // MARK: - 16. Angular Velocity Allows Fast Downswing Motion

    func testAngularVelocityAllowsFastDownswing() {
        // At midDownswing, max angular velocity is 105 rad/s.
        // A moderate angular change should pass.
        let config = PhysicsConstraintFilter.Configuration(
            maxSpeed: 20, // displacement 0.06 in 4 ms needs a limit above 0.06 (0.02 + 20/240 = 0.103)
            enableAngularVelocityConstraint: true
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Pivot at (0.5, 0.5). First at angle 0 (right), radius 0.2
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5, phase: .midDownswing)
        // Second at angle ~0.3 radians (~17 degrees rotation), 1 frame later
        // angular velocity = 0.3 / (1/240) = 72 rad/s < 105
        let clubX2 = 0.5 + 0.2 * cos(0.3) // ≈ 0.691
        let clubY2 = 0.5 + 0.2 * sin(0.3) // ≈ 0.559
        let d2 = makeDetection(frame: 1, clubX: clubX2, clubY: clubY2, phase: .midDownswing)
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.acceptedCount, 2, "Moderate rotation during downswing should be accepted")
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 17. Angular Velocity Uses Elapsed Time

    func testAngularVelocityUsesElapsedTime() {
        // The same 0.52 rad rotation at address is 125 rad/s over 4 ms but 1 rad/s over 0.5 s.
        let config = PhysicsConstraintFilter.Configuration(
            enableAngularVelocityConstraint: true,
            enableDirectionContinuity: false
        )
        let filter = PhysicsConstraintFilter(configuration: config)
        let angle: CGFloat = 0.52
        let d1 = makeDetection(frame: 0, timestamp: 0, clubX: 0.7, clubY: 0.5, phase: .address)
        let d2 = makeDetection(
            frame: 1,
            timestamp: 0.5,
            clubX: 0.5 + 0.2 * cos(angle),
            clubY: 0.5 + 0.2 * sin(angle),
            phase: .address
        )
        let result = filter.filter([d1, d2])

        XCTAssertEqual(result.acceptedCount, 2, "1 rad/s at address is well under the 7.5 rad/s limit")
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 18. Direction Continuity Rejects Sharp Reversal

    func testDirectionContinuityRejectsSharpReversal() {
        let config = PhysicsConstraintFilter.Configuration(
            maxSpeed: 40, // Raise the displacement limit so it doesn't reject first
            enableDirectionContinuity: true
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Three detections: moving right, then suddenly moving left (180° reversal)
        let d1 = makeDetection(frame: 0, clubX: 0.6, clubY: 0.5)
        let d2 = makeDetection(frame: 1, clubX: 0.7, clubY: 0.5) // Moving right
        let d3 = makeDetection(frame: 2, clubX: 0.6, clubY: 0.5) // Reversed to left (dot = -1.0)
        let result = filter.filter([d1, d2, d3])

        XCTAssertEqual(result.acceptedCount, 2, "First two accepted")
        XCTAssertEqual(result.rejectedCount, 1, "Third should be rejected for direction reversal")
        if case .directionReversal = result.rejected.first?.reason {
            // Expected
        } else {
            XCTFail("Expected directionReversal, got \(String(describing: result.rejected.first?.reason))")
        }
    }

    // MARK: - 19. Direction Continuity Allows Gradual Curve

    func testDirectionContinuityAllowsGradualCurve() {
        let config = PhysicsConstraintFilter.Configuration(
            enableDirectionContinuity: true
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Gradual arc: each step changes direction by ~30°, well under 120° threshold
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        let d2 = makeDetection(frame: 1, clubX: 0.72, clubY: 0.51)  // Right + slightly up
        let d3 = makeDetection(frame: 2, clubX: 0.73, clubY: 0.53)  // Curving upward
        let d4 = makeDetection(frame: 3, clubX: 0.73, clubY: 0.55)  // More upward
        let result = filter.filter([d1, d2, d3, d4])

        XCTAssertEqual(result.acceptedCount, 4, "Gradual curve should all be accepted")
        XCTAssertEqual(result.rejectedCount, 0)
    }

    func testDirectionContinuitySkippedWhenSamplesAreFarApart() {
        // A reversal 100 ms after the last accepted sample is not a detector glitch: between
        // sparse samples the club can legitimately change direction (top of the backswing).
        let config = PhysicsConstraintFilter.Configuration(
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: true,
            directionContinuityMaxDt: 0.05
        )
        let filter = PhysicsConstraintFilter(configuration: config)
        let d1 = makeDetection(frame: 0, timestamp: 0.0, clubX: 0.6, clubY: 0.5)
        let d2 = makeDetection(frame: 1, timestamp: 0.1, clubX: 0.7, clubY: 0.5) // Moving right
        let d3 = makeDetection(frame: 2, timestamp: 0.2, clubX: 0.6, clubY: 0.5) // Reversed, 100 ms later
        let result = filter.filter([d1, d2, d3])

        XCTAssertEqual(result.acceptedCount, 3, "Reversal across a 100 ms gap must not be rejected")
    }

    // MARK: - 20. Scored Detections Match Accepted Count

    func testScoredDetectionsMatchAcceptedCount() {
        let filter = PhysicsConstraintFilter()
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        let d2 = makeDetection(frame: 1, clubX: 0.51, clubY: 0.5) // Too close = rejected
        let d3 = makeDetection(frame: 2, clubX: 0.72, clubY: 0.5)
        let result = filter.filter([d1, d2, d3])

        XCTAssertEqual(result.scoredDetections.count, result.acceptedCount,
                        "Scored detections should match accepted count exactly")
        // Verify frame indices match
        XCTAssertEqual(result.scoredDetections.map(\.frameIndex), result.acceptedFrameIndices)
    }

    // MARK: - 21. Address Exclusion: Cascade-Break at Address Rejected After MidBackswing

    func testCascadeBreakAtAddressPositionRejectedAfterMidBackswing() {
        // Reproduces the exact bug: YOLO detects ball/tee at the address position
        // with high confidence (0.92) during the fast downswing. After 5+ consecutive
        // displacement rejections, the cascade-break would normally accept this
        // detection. The address exclusion zone should reject it instead.
        //
        // Real coordinates from device log (Mar 12, 2026):
        //   Address position: ~(0.62, 0.71)
        //   False positive at frame 220: HEAD=(0.620, 0.708) — snapped back to address
        //   Real downswing point at frame 200: HEAD=(0.25, 0.25)
        //
        //   Key: the last accepted detection must be FAR from address and more than
        //   referenceStaleAfter in the past, so the false positive fails the displacement
        //   check and enters cascade-break.
        let config = PhysicsConstraintFilter.Configuration(
            maxDisplacementCap: 0.35,
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            referenceStaleAfter: 0.15
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Wrist at (0.5, 0.5) for all detections (default from makeDetection).
        // Address cluster: 3 detections near (0.62, 0.71)
        let a1 = makeDetection(frame: 0, clubX: 0.62, clubY: 0.71, phase: .address)
        let a2 = makeDetection(frame: 1, clubX: 0.621, clubY: 0.711, phase: .address)
        let a3 = makeDetection(frame: 2, clubX: 0.619, clubY: 0.709, phase: .address)

        // Gradual movement away from address — each step within displacement limit.
        // This moves the last accepted position far from address so the false
        // positive at (0.62, 0.71) will fail displacement and enter cascade-break.
        let b1 = makeDetection(frame: 10, clubX: 0.55, clubY: 0.60, phase: .midBackswing)
        let b2 = makeDetection(frame: 20, clubX: 0.45, clubY: 0.50, phase: .top)
        let b3 = makeDetection(frame: 30, clubX: 0.35, clubY: 0.40, phase: .midDownswing)
        let b4 = makeDetection(frame: 40, clubX: 0.28, clubY: 0.30, phase: .midDownswing)

        // Downswing detections far from b4: at frame 100 the reference (frame 40, 0.25 s
        // earlier) is stale, so r1 is accepted as a new reference by cascade-break and
        // r2–r5 follow it.
        // Position (0.20, 0.80): r = sqrt(0.3²+0.3²) = 0.424 ✓, dist from b4 = 0.51 > 0.35 cap
        let r1 = makeDetection(frame: 100, clubX: 0.20, clubY: 0.80, phase: .midDownswing)
        let r2 = makeDetection(frame: 101, clubX: 0.21, clubY: 0.80, phase: .midDownswing)
        let r3 = makeDetection(frame: 102, clubX: 0.20, clubY: 0.81, phase: .midDownswing)
        let r4 = makeDetection(frame: 103, clubX: 0.21, clubY: 0.81, phase: .midDownswing)
        let r5 = makeDetection(frame: 104, clubX: 0.20, clubY: 0.82, phase: .midDownswing)

        // False positive: ball/tee at address position, high confidence.
        // Distance from r5 (0.20, 0.82): ≈ 0.43 > 0.35 cap, and r5 is 0.48 s old,
        // confidence 0.92 → enters cascade-break. Address exclusion should reject this.
        let falsePositive = makeDetection(
            frame: 220, clubX: 0.620, clubY: 0.708,
            confidence: 0.92, phase: .midDownswing
        )

        let result = filter.filter([a1, a2, a3, b1, b2, b3, b4, r1, r2, r3, r4, r5, falsePositive])

        // The false positive should be rejected by address exclusion zone
        let fpRejection = result.rejected.first(where: { $0.frameIndex == 220 })
        XCTAssertNotNil(fpRejection, "False positive at address position should be rejected")
        if case let .addressExclusionZone(dist, radius, _) = fpRejection?.reason {
            XCTAssertLessThan(dist, radius, "Detection should be within exclusion radius")
        } else {
            XCTFail("Expected addressExclusionZone rejection for frame 220, got \(String(describing: fpRejection?.reason))")
        }
    }

    // MARK: - 22. Address Exclusion: Early Address Detections Still Work

    func testEarlyAddressDetectionsStillWorkNormally() {
        // Before the swing progresses past address, detections near the address
        // position should be accepted normally (no exclusion zone active yet).
        let config = PhysicsConstraintFilter.Configuration(
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // 5 address-phase detections — all should be accepted
        let detections = (0 ..< 5).map { i in
            makeDetection(
                frame: i,
                clubX: 0.62 + CGFloat(i) * 0.002,
                clubY: 0.71 + CGFloat(i) * 0.001,
                phase: .address
            )
        }
        let result = filter.filter(detections)

        XCTAssertEqual(result.acceptedCount, 5, "All address detections should be accepted before swing progresses")
        XCTAssertEqual(result.rejectedCount, 0)
    }

    // MARK: - 23. Address Exclusion: Non-Address Cascade-Break Still Works

    func testCascadeBreakAtNonAddressPositionStillWorks() {
        // A legitimate cascade-break at a position far from the address cluster
        // should still work — the exclusion zone only blocks address-area detections.
        let config = PhysicsConstraintFilter.Configuration(
            maxDisplacementCap: 0.35,
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            referenceStaleAfter: 0.15
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Address cluster at (0.62, 0.71)
        let a1 = makeDetection(frame: 0, clubX: 0.62, clubY: 0.71, phase: .address)
        let a2 = makeDetection(frame: 1, clubX: 0.621, clubY: 0.711, phase: .address)
        let a3 = makeDetection(frame: 2, clubX: 0.619, clubY: 0.709, phase: .address)

        // Accepted midBackswing (establishes phase progression)
        let b1 = makeDetection(frame: 10, clubX: 0.65, clubY: 0.65, phase: .midBackswing)

        // 6 far-away detections → displacement rejections → cascade-break condition
        let r1 = makeDetection(frame: 50, clubX: 0.35, clubY: 0.32, phase: .midDownswing)
        let r2 = makeDetection(frame: 51, clubX: 0.34, clubY: 0.31, phase: .midDownswing)
        let r3 = makeDetection(frame: 52, clubX: 0.33, clubY: 0.30, phase: .midDownswing)
        let r4 = makeDetection(frame: 53, clubX: 0.32, clubY: 0.29, phase: .midDownswing)
        let r5 = makeDetection(frame: 54, clubX: 0.31, clubY: 0.28, phase: .midDownswing)

        // Legitimate cascade-break: high-confidence detection FAR from address (0.35, 0.32)
        // Distance from address (0.62, 0.71) ≈ 0.47 >> exclusion radius 0.08
        let legitimate = makeDetection(
            frame: 200, clubX: 0.35, clubY: 0.32,
            confidence: 0.92, phase: .midDownswing
        )

        let result = filter.filter([a1, a2, a3, b1, r1, r2, r3, r4, r5, legitimate])

        // The legitimate detection should be ACCEPTED via cascade-break
        XCTAssertTrue(
            result.acceptedFrameIndices.contains(200),
            "Cascade-break at non-address position should still work"
        )
    }

    // MARK: - 24. Address Exclusion: Phase Guard Rejects Address Phase After Progression

    func testPhaseGuardRejectsAddressPhaseAfterProgression() {
        // Even if a detection is NOT near the address cluster spatially,
        // it should be rejected by cascade-break if tagged as .address phase
        // after the swing has progressed past midBackswing.
        let config = PhysicsConstraintFilter.Configuration(
            maxDisplacementCap: 0.35,
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            referenceStaleAfter: 0.15
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // Address cluster at (0.62, 0.71)
        let a1 = makeDetection(frame: 0, clubX: 0.62, clubY: 0.71, phase: .address)
        let a2 = makeDetection(frame: 1, clubX: 0.621, clubY: 0.711, phase: .address)
        let a3 = makeDetection(frame: 2, clubX: 0.619, clubY: 0.709, phase: .address)

        // Accepted midBackswing
        let b1 = makeDetection(frame: 10, clubX: 0.65, clubY: 0.65, phase: .midBackswing)

        // 6 displacement rejections
        let r1 = makeDetection(frame: 50, clubX: 0.35, clubY: 0.32, phase: .midDownswing)
        let r2 = makeDetection(frame: 51, clubX: 0.34, clubY: 0.31, phase: .midDownswing)
        let r3 = makeDetection(frame: 52, clubX: 0.33, clubY: 0.30, phase: .midDownswing)
        let r4 = makeDetection(frame: 53, clubX: 0.32, clubY: 0.29, phase: .midDownswing)
        let r5 = makeDetection(frame: 54, clubX: 0.31, clubY: 0.28, phase: .midDownswing)

        // Detection tagged as .address phase at a DIFFERENT position (not near the cluster:
        // 0.13 from it, outside the 0.08 exclusion radius), far enough from r5 (0.61 > 0.35 cap)
        // and late enough (0.69 s) to enter cascade-break. It must still be rejected because
        // the .address phase is impossible mid-swing.
        let badPhase = makeDetection(
            frame: 220, clubX: 0.75, clubY: 0.70,
            confidence: 0.92, phase: .address
        )

        let result = filter.filter([a1, a2, a3, b1, r1, r2, r3, r4, r5, badPhase])

        let rejection = result.rejected.first(where: { $0.frameIndex == 220 })
        XCTAssertNotNil(rejection, "Address-phase detection should be rejected after swing progression")
        if case .addressExclusionZone = rejection?.reason {
            // Expected — phase guard caught it
        } else {
            XCTFail("Expected addressExclusionZone rejection, got \(String(describing: rejection?.reason))")
        }
    }

    // MARK: - 25. Configurable Cascade-Break Confidence Threshold

    func testCascadeBreakConfidenceThresholdConfigurable() {
        // With a raised confidence threshold (0.8), a 0.7-confidence detection far from a
        // stale reference must not become the new reference, while a 0.9 one does.
        let config = PhysicsConstraintFilter.Configuration(
            maxDisplacementCap: 0.35,
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            referenceStaleAfter: 0.15,
            cascadeBreakConfidenceThreshold: 0.8
        )
        let filter = PhysicsConstraintFilter(configuration: config)

        // First accepted detection
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)

        // 0.5 s later and 0.39 away: stale reference, displacement over the cap,
        // but 0.7 confidence is below the 0.8 threshold → rejected
        let lowConf = makeDetection(frame: 120, clubX: 0.35, clubY: 0.32, confidence: 0.7)

        // Same place 4 ms later at 0.9 confidence → accepted as the new reference
        let highConf = makeDetection(frame: 121, clubX: 0.35, clubY: 0.32, confidence: 0.9)

        let result = filter.filter([d1, lowConf, highConf])

        XCTAssertFalse(
            result.acceptedFrameIndices.contains(120),
            "Detection at 0.7 confidence should not trigger cascade-break with 0.8 threshold"
        )
        if case .excessiveDisplacement = result.rejected.first(where: { $0.frameIndex == 120 })?.reason {
            // Expected
        } else {
            XCTFail("Expected excessiveDisplacement for frame 120, got \(String(describing: result.rejected.first?.reason))")
        }
        XCTAssertTrue(result.acceptedFrameIndices.contains(121), "0.9 confidence resets the stale reference")
    }

    func testCascadeBreakRequiresStaleReference() {
        // A confident far-away detection only 4 ms after the last accepted one is a glitch,
        // not a new reference, however confident it is.
        let config = PhysicsConstraintFilter.Configuration(
            enableSideConstraint: false,
            enableAngularVelocityConstraint: false,
            enableDirectionContinuity: false,
            referenceStaleAfter: 0.15
        )
        let filter = PhysicsConstraintFilter(configuration: config)
        let d1 = makeDetection(frame: 0, clubX: 0.7, clubY: 0.5)
        let glitch = makeDetection(frame: 1, clubX: 0.35, clubY: 0.32, confidence: 0.99)
        let result = filter.filter([d1, glitch])

        XCTAssertEqual(result.acceptedFrameIndices, [0])
        XCTAssertEqual(result.rejected.first?.reason.kind, "displacement")
    }
}
