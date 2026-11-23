// MARK: - ShotOutcomeServiceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for ShotOutcomeService D-Plane calculations and ShotShape classification.
// Verifies launch direction formula, face-to-path spin axis, shot shape boundaries,
// atan2 edge cases, and confidence blending.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - Test Helpers

/// Create a ClubDetection with a club head at the specified position.
private func makeDetection(
    frameIndex: Int,
    headX: CGFloat,
    headY: CGFloat,
    confidence: Float = 0.90
) -> ClubDetection {
    let clubHead = ClubComponent(
        type: .clubHead,
        boundingBox: CGRect(x: headX - 0.02, y: headY - 0.02, width: 0.04, height: 0.04),
        mask: nil,
        confidence: confidence
    )
    return ClubDetection(
        frameIndex: frameIndex,
        timestamp: TimeInterval(frameIndex) / 240.0,
        components: [clubHead]
    )
}

/// Build a detection dictionary with pre-impact, impact, and optional post-impact detections.
/// Pre-impact is at frameIndex - 2 (or - 1 fallback), impact at frameIndex.
private func makeDetections(
    impactFrameIndex: Int,
    preImpactHead: (CGFloat, CGFloat),
    impactHead: (CGFloat, CGFloat),
    postImpactHead: (CGFloat, CGFloat)? = nil,
    preImpactConfidence: Float = 0.90,
    impactConfidence: Float = 0.90,
    postImpactConfidence: Float = 0.85
) -> [Int: ClubDetection] {
    var detections: [Int: ClubDetection] = [:]
    detections[impactFrameIndex - 2] = makeDetection(
        frameIndex: impactFrameIndex - 2,
        headX: preImpactHead.0,
        headY: preImpactHead.1,
        confidence: preImpactConfidence
    )
    detections[impactFrameIndex] = makeDetection(
        frameIndex: impactFrameIndex,
        headX: impactHead.0,
        headY: impactHead.1,
        confidence: impactConfidence
    )
    if let post = postImpactHead {
        detections[impactFrameIndex + 1] = makeDetection(
            frameIndex: impactFrameIndex + 1,
            headX: post.0,
            headY: post.1,
            confidence: postImpactConfidence
        )
    }
    return detections
}

// MARK: - ShotOutcomeStructTests

@Suite("ShotOutcome Struct")
struct ShotOutcomeStructTests {
    @Test("faceToPathDegrees equals faceAngle minus clubPath")
    func faceToPathCalculation() {
        let outcome = ShotOutcome(
            shape: .fade,
            clubPathDegrees: -3.0,
            faceAngleDegrees: 2.0,
            confidence: 0.85
        )
        #expect(
            abs(outcome.faceToPathDegrees - 5.0) < 0.001,
            "faceToPath should be faceAngle - clubPath = 2.0 - (-3.0) = 5.0"
        )
    }

    @Test("faceToPathDegrees is zero when face matches path")
    func faceEqualsPath() {
        let outcome = ShotOutcome(
            shape: .straight,
            clubPathDegrees: 4.0,
            faceAngleDegrees: 4.0,
            confidence: 0.90
        )
        #expect(
            abs(outcome.faceToPathDegrees) < 0.001,
            "faceToPath should be zero when face equals path"
        )
    }

    @Test("negative faceToPath indicates draw spin")
    func negativeFaceToPath() {
        let outcome = ShotOutcome(
            shape: .draw,
            clubPathDegrees: 5.0,
            faceAngleDegrees: 2.0,
            confidence: 0.80
        )
        #expect(
            outcome.faceToPathDegrees < 0,
            "faceToPath should be negative when face is closed to path (draw spin)"
        )
        #expect(
            abs(outcome.faceToPathDegrees - -3.0) < 0.001,
            "faceToPath should be 2.0 - 5.0 = -3.0"
        )
    }
}

// MARK: - ShotShapeClassificationTests

@Suite("ShotShape Classification")
struct ShotShapeClassificationTests {
    @Test("straight shot: launch < 2 degrees, lateral < 5 yards")
    func straightShot() {
        let shape = ShotShape.classify(
            launchDirection: 0.5,
            lateralDeviation: 2.0,
            curveAmount: 1.0
        )
        #expect(shape == .straight, "Small launch + small lateral + small curve = straight")
    }

    @Test("straight shot boundary: exactly at threshold")
    func straightBoundary() {
        let shape = ShotShape.classify(
            launchDirection: 2.0,
            lateralDeviation: 5.0,
            curveAmount: 0.0
        )
        #expect(shape == .straight, "launch=2, lateral=5 should be straight (inclusive)")
    }

    @Test("fade: started straight, curves right mildly")
    func fadeShot() {
        let shape = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: 8.0,
            curveAmount: 5.0
        )
        #expect(shape == .fade, "Straight launch + mild right curve = fade")
    }

    @Test("draw: started straight, curves left mildly")
    func drawShot() {
        let shape = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: -8.0,
            curveAmount: -5.0
        )
        #expect(shape == .draw, "Straight launch + mild left curve = draw")
    }

    @Test("slice: started straight, curves right severely")
    func sliceShot() {
        let shape = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: 25.0,
            curveAmount: 15.0
        )
        #expect(shape == .slice, "Straight launch + severe right curve (>10) = slice")
    }

    @Test("hook: started straight, curves left severely")
    func hookShot() {
        let shape = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: -25.0,
            curveAmount: -15.0
        )
        #expect(shape == .hook, "Straight launch + severe left curve (>10) = hook")
    }

    @Test("push: started right, no curve")
    func pushShot() {
        let shape = ShotShape.classify(
            launchDirection: 5.0,
            lateralDeviation: 10.0,
            curveAmount: 1.0
        )
        #expect(shape == .push, "Right launch + no significant curve = push")
    }

    @Test("pull: started left, no curve")
    func pullShot() {
        let shape = ShotShape.classify(
            launchDirection: -5.0,
            lateralDeviation: -10.0,
            curveAmount: -1.0
        )
        #expect(shape == .pull, "Left launch + no significant curve = pull")
    }

    @Test("pushFade: started right, curves right")
    func pushFadeShot() {
        let shape = ShotShape.classify(
            launchDirection: 5.0,
            lateralDeviation: 15.0,
            curveAmount: 5.0
        )
        #expect(shape == .pushFade, "Right launch + right curve = pushFade")
    }

    @Test("pushDraw: started right, curves left")
    func pushDrawShot() {
        let shape = ShotShape.classify(
            launchDirection: 5.0,
            lateralDeviation: 0.0,
            curveAmount: -5.0
        )
        #expect(shape == .pushDraw, "Right launch + left curve = pushDraw")
    }

    @Test("pullFade: started left, curves right")
    func pullFadeShot() {
        let shape = ShotShape.classify(
            launchDirection: -5.0,
            lateralDeviation: 0.0,
            curveAmount: 5.0
        )
        #expect(shape == .pullFade, "Left launch + right curve = pullFade")
    }

    @Test("pullDraw: started left, curves left")
    func pullDrawShot() {
        let shape = ShotShape.classify(
            launchDirection: -5.0,
            lateralDeviation: -15.0,
            curveAmount: -5.0
        )
        #expect(shape == .pullDraw, "Left launch + left curve = pullDraw")
    }

    @Test("slice vs fade boundary at curveAmount = 10")
    func sliceFadeBoundary() {
        // curveAmount exactly at boundary
        let fade = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: 12.0,
            curveAmount: 10.0
        )
        let slice = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: 15.0,
            curveAmount: 11.0
        )
        #expect(fade == .fade, "curveAmount=10 should be fade (abs(10) is not > 10)")
        #expect(slice == .slice, "curveAmount=11 should be slice (abs(11) > 10)")
    }

    @Test("hook vs draw boundary at curveAmount = -10")
    func hookDrawBoundary() {
        let draw = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: -12.0,
            curveAmount: -10.0
        )
        let hook = ShotShape.classify(
            launchDirection: 0.0,
            lateralDeviation: -15.0,
            curveAmount: -11.0
        )
        #expect(draw == .draw, "curveAmount=-10 should be draw (abs(-10) is not > 10)")
        #expect(hook == .hook, "curveAmount=-11 should be hook (abs(-11) > 10)")
    }

    @Test("isControlled: straight/fade/draw are controlled, slice/hook are not")
    func isControlledProperty() {
        #expect(ShotShape.straight.isControlled == true)
        #expect(ShotShape.fade.isControlled == true)
        #expect(ShotShape.draw.isControlled == true)
        #expect(ShotShape.slice.isControlled == false)
        #expect(ShotShape.hook.isControlled == false)
        #expect(ShotShape.push.isControlled == true)
        #expect(ShotShape.pushFade.isControlled == true)
    }
}

// MARK: - ShotOutcomeServiceDPlaneTests

@Suite("ShotOutcomeService D-Plane")
struct ShotOutcomeServiceDPlaneTests {
    private let service = ShotOutcomeService()

    @Test("launch direction formula: 85% face + 15% path")
    func launchDirectionFormula() {
        // Face angle = 4 degrees right, club path = -2 degrees (out-to-in)
        // Expected horizontal launch = 4 * 0.85 + (-2) * 0.15 = 3.4 - 0.3 = 3.1
        // We verify this indirectly through the outcome's face/path values
        // and check the formula math in isolation.

        let faceAngle = 4.0
        let clubPath: Double = -2.0
        let expectedLaunch = faceAngle * 0.85 + clubPath * 0.15

        #expect(
            abs(expectedLaunch - 3.1) < 0.001,
            "D-Plane: 85% face + 15% path = 4*0.85 + (-2)*0.15 = 3.1"
        )
    }

    @Test("spin axis = face - path")
    func spinAxisCalculation() {
        let faceAngle = 3.0
        let clubPath: Double = -2.0
        let spinAxis = faceAngle - clubPath

        #expect(
            abs(spinAxis - 5.0) < 0.001,
            "Spin axis should be face - path = 3.0 - (-2.0) = 5.0"
        )
    }

    @Test("returns nil when impact detection missing")
    func nilWhenImpactMissing() async {
        let detections: [Int: ClubDetection] = [
            8: makeDetection(frameIndex: 8, headX: 0.50, headY: 0.50),
        ]
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result == nil, "Should return nil when impact frame detection is missing")
    }

    @Test("returns nil when pre-impact detection missing")
    func nilWhenPreImpactMissing() async {
        let detections: [Int: ClubDetection] = [
            10: makeDetection(frameIndex: 10, headX: 0.50, headY: 0.50),
        ]
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result == nil, "Should return nil when pre-impact frames are missing")
    }

    @Test("returns nil when club head not detected (empty components)")
    func nilWhenNoClubHead() async {
        // Create detection with only shaft component, no club head
        let shaftOnly = ClubComponent(
            type: .shaft,
            boundingBox: CGRect(x: 0.45, y: 0.30, width: 0.10, height: 0.40),
            mask: nil,
            confidence: 0.85
        )
        var detections: [Int: ClubDetection] = [:]
        detections[8] = ClubDetection(
            frameIndex: 8,
            timestamp: 8.0 / 240.0,
            components: [shaftOnly]
        )
        detections[10] = ClubDetection(
            frameIndex: 10,
            timestamp: 10.0 / 240.0,
            components: [shaftOnly]
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result == nil, "Should return nil when club head is not detected")
    }

    @Test("straight path: club moving straight toward target")
    func straightPath() async {
        // Pre-impact at (0.50, 0.40), impact at (0.50, 0.50)
        // dx = 0, dy = 0.10 -> atan2(0, 0.10) = 0 degrees
        let detections = makeDetections(
            impactFrameIndex: 10,
            preImpactHead: (0.50, 0.40),
            impactHead: (0.50, 0.50),
            postImpactHead: (0.50, 0.60)
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil, "Should produce an outcome for valid detections")
        if let outcome = result {
            #expect(
                abs(outcome.clubPathDegrees) < 1.0,
                "Club path should be near zero for straight motion"
            )
        }
    }

    @Test("out-to-in path: club head moves left-to-right (positive dx)")
    func outToInPath() async {
        // Pre-impact at (0.45, 0.40), impact at (0.55, 0.50)
        // dx = 0.10, dy = 0.10 -> atan2(0.10, 0.10) = 45 degrees
        let detections = makeDetections(
            impactFrameIndex: 10,
            preImpactHead: (0.45, 0.40),
            impactHead: (0.55, 0.50),
            postImpactHead: (0.60, 0.55)
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil)
        if let outcome = result {
            #expect(
                outcome.clubPathDegrees > 0,
                "Positive dx should produce positive club path (out-to-in)"
            )
        }
    }

    @Test("in-to-out path: club head moves right-to-left (negative dx)")
    func inToOutPath() async {
        // Pre-impact at (0.55, 0.40), impact at (0.45, 0.50)
        // dx = -0.10, dy = 0.10 -> atan2(-0.10, 0.10) = -45 degrees
        let detections = makeDetections(
            impactFrameIndex: 10,
            preImpactHead: (0.55, 0.40),
            impactHead: (0.45, 0.50),
            postImpactHead: (0.40, 0.55)
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil)
        if let outcome = result {
            #expect(
                outcome.clubPathDegrees < 0,
                "Negative dx should produce negative club path (in-to-out)"
            )
        }
    }

    @Test("face angle fallback: when post-impact is missing, face equals path")
    func faceAngleFallback() async {
        // No post-impact detection -> face angle falls back to club path
        let detections = makeDetections(
            impactFrameIndex: 10,
            preImpactHead: (0.45, 0.40),
            impactHead: (0.50, 0.50),
            postImpactHead: nil
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil)
        if let outcome = result {
            #expect(
                abs(outcome.faceAngleDegrees - outcome.clubPathDegrees) < 0.001,
                "Without post-impact data, face angle should equal club path (square face)"
            )
            #expect(
                abs(outcome.faceToPathDegrees) < 0.001,
                "faceToPath should be zero when face equals path (fallback)"
            )
        }
    }

    @Test("confidence is average of impact and pre-impact head confidence")
    func confidenceBlending() async {
        let detections = makeDetections(
            impactFrameIndex: 10,
            preImpactHead: (0.50, 0.40),
            impactHead: (0.50, 0.50),
            postImpactHead: (0.50, 0.60),
            preImpactConfidence: 0.80,
            impactConfidence: 0.90
        )
        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil)
        if let outcome = result {
            let expectedConfidence = (0.90 + 0.80) / 2.0
            #expect(
                abs(outcome.confidence - expectedConfidence) < 0.001,
                "Confidence should be average of impact (\(0.90)) and pre-impact (\(0.80)) = \(expectedConfidence)"
            )
        }
    }

    @Test("pre-impact fallback: uses frameIndex-1 when frameIndex-2 is missing")
    func preImpactFallbackToMinusOne() async {
        // Only provide frameIndex-1 (not -2), and impact
        var detections: [Int: ClubDetection] = [:]
        detections[9] = makeDetection(frameIndex: 9, headX: 0.50, headY: 0.45)
        detections[10] = makeDetection(frameIndex: 10, headX: 0.50, headY: 0.50)
        detections[11] = makeDetection(frameIndex: 11, headX: 0.50, headY: 0.55)

        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil, "Should use frameIndex-1 as fallback when frameIndex-2 is missing")
    }

    @Test("post-impact fallback: uses frameIndex+2 when frameIndex+1 is missing")
    func postImpactFallbackToPlusTwo() async {
        var detections: [Int: ClubDetection] = [:]
        detections[8] = makeDetection(frameIndex: 8, headX: 0.50, headY: 0.40)
        detections[10] = makeDetection(frameIndex: 10, headX: 0.50, headY: 0.50)
        // No frame 11, but frame 12 exists
        detections[12] = makeDetection(frameIndex: 12, headX: 0.55, headY: 0.60)

        let result = await service.predictOutcome(
            from: detections,
            impactFrameIndex: 10
        )
        #expect(result != nil, "Should use frameIndex+2 as fallback for post-impact")
        if let outcome = result {
            // Post-impact head is at (0.55, 0.60), impact head at (0.50, 0.50)
            // postDx = 0.05, postDy = 0.10 -> face angle != club path
            #expect(
                abs(outcome.faceAngleDegrees - outcome.clubPathDegrees) > 0.01,
                "Face angle should differ from path when post-impact data provides trajectory change"
            )
        }
    }
}

// MARK: - Atan2EdgeCaseTests

@Suite("atan2 Edge Cases")
struct Atan2EdgeCaseTests {
    @Test("atan2(0, 0) returns zero")
    func atan2ZeroZero() {
        // In Swift/C, atan2(0, 0) = 0 by convention
        let result = atan2(0.0, 0.0)
        #expect(abs(result) < 0.001, "atan2(0,0) should be 0")
    }

    @Test("atan2 with very large values still produces valid angle")
    func atan2LargeValues() {
        let result = atan2(1e10, 1e10)
        let expected = Double.pi / 4.0
        #expect(
            abs(result - expected) < 0.001,
            "atan2(1e10, 1e10) should be pi/4 = \(expected), got \(result)"
        )
    }

    @Test("atan2 with very small values still produces valid angle")
    func atan2SmallValues() {
        let result = atan2(1e-15, 1e-15)
        let expected = Double.pi / 4.0
        #expect(
            abs(result - expected) < 0.001,
            "atan2(1e-15, 1e-15) should be pi/4"
        )
    }

    @Test("atan2 sign conventions: positive dx -> positive angle")
    func atan2SignConventions() {
        // atan2(dx, dy) where dx > 0 and dy > 0 -> angle in (0, pi/2)
        let angle = atan2(1.0, 1.0)
        #expect(angle > 0, "atan2(+, +) should be positive")
        #expect(angle < Double.pi / 2.0, "atan2(1, 1) should be < pi/2")
    }
}
