// MARK: - MathUtilitiesTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for MathUtilities.swift — foundational math functions used by
// every pipeline service. Covers angle conversion, normalization, vector ops,
// statistics, interpolation, and quaternion/euler conversions.

@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Angle Conversion Tests

@Suite("Angle Conversion")
struct AngleConversionTests {
    @Test("radiansToDegrees: zero returns zero")
    func radiansToDegrees_zero() {
        #expect(radiansToDegrees(0) == 0)
    }

    @Test("radiansToDegrees: pi returns 180")
    func radiansToDegrees_pi() {
        #expect(abs(radiansToDegrees(.pi) - 180.0) < 0.001)
    }

    @Test("radiansToDegrees: negative pi returns -180")
    func radiansToDegrees_negativePi() {
        #expect(abs(radiansToDegrees(-.pi) - (-180.0)) < 0.001)
    }

    @Test("radiansToDegrees: 2*pi returns 360")
    func radiansToDegrees_twoPi() {
        #expect(abs(radiansToDegrees(2 * .pi) - 360.0) < 0.001)
    }

    @Test("degreesToRadians: zero returns zero")
    func degreesToRadians_zero() {
        #expect(degreesToRadians(0) == 0)
    }

    @Test("degreesToRadians: 180 returns pi")
    func degreesToRadians_180() {
        #expect(abs(degreesToRadians(180) - .pi) < 0.001)
    }

    @Test("degreesToRadians: -180 returns -pi")
    func degreesToRadians_negative180() {
        #expect(abs(degreesToRadians(-180) - (-.pi)) < 0.001)
    }

    @Test("degreesToRadians: 360 returns 2*pi")
    func degreesToRadians_360() {
        #expect(abs(degreesToRadians(360) - 2 * .pi) < 0.001)
    }

    @Test("Round-trip: degrees → radians → degrees preserves value")
    func roundTrip() {
        let original: Float = 137.5
        let result = radiansToDegrees(degreesToRadians(original))
        #expect(abs(result - original) < 0.001)
    }
}

// MARK: - Normalize Angle Tests

@Suite("normalizeAngle")
struct NormalizeAngleTests {
    @Test("0 stays 0")
    func zero() {
        #expect(normalizeAngle(0) == 0)
    }

    @Test("360 becomes 0")
    func fullRotation() {
        #expect(abs(normalizeAngle(360)) < 0.001)
    }

    @Test("-360 becomes 0")
    func negativeFullRotation() {
        #expect(abs(normalizeAngle(-360)) < 0.001)
    }

    @Test("180 stays 180")
    func halfRotation() {
        #expect(abs(normalizeAngle(180) - 180) < 0.001)
    }

    @Test("-180 stays -180")
    func negativeHalfRotation() {
        #expect(abs(normalizeAngle(-180) - (-180)) < 0.001)
    }

    @Test("540 becomes 180")
    func overRotation() {
        #expect(abs(normalizeAngle(540) - 180) < 0.001)
    }

    @Test("-270 becomes 90")
    func negativeOverRotation() {
        #expect(abs(normalizeAngle(-270) - 90) < 0.001)
    }

    @Test("-540 becomes -180")
    func negativeLargeAngle() {
        #expect(abs(normalizeAngle(-540) - (-180)) < 0.001)
    }

    @Test("181 wraps to -179")
    func justOverBoundary() {
        #expect(abs(normalizeAngle(181) - (-179)) < 0.001)
    }
}

// MARK: - angleBetween Tests

@Suite("angleBetween")
struct AngleBetweenTests {
    @Test("Parallel vectors: angle is 0")
    func parallel() {
        let v1 = SIMD3<Float>(1, 0, 0)
        let v2 = SIMD3<Float>(2, 0, 0)
        #expect(abs(angleBetween(v1, v2)) < 0.001)
    }

    @Test("Orthogonal vectors: angle is 90")
    func orthogonal() {
        let v1 = SIMD3<Float>(1, 0, 0)
        let v2 = SIMD3<Float>(0, 1, 0)
        #expect(abs(angleBetween(v1, v2) - 90.0) < 0.01)
    }

    @Test("Antiparallel vectors: angle is 180")
    func antiparallel() {
        let v1 = SIMD3<Float>(1, 0, 0)
        let v2 = SIMD3<Float>(-1, 0, 0)
        #expect(abs(angleBetween(v1, v2) - 180.0) < 0.01)
    }

    @Test("Same direction, different magnitude: angle is 0")
    func sameDirectionDifferentMag() {
        let v1 = SIMD3<Float>(3, 4, 0)
        let v2 = SIMD3<Float>(6, 8, 0)
        #expect(abs(angleBetween(v1, v2)) < 0.01)
    }
}

// MARK: - projectOntoPlane Tests

@Suite("projectOntoPlane")
struct ProjectOntoPlaneTests {
    @Test("Project onto XY plane removes Z component")
    func projectOntoXY() {
        let vector = SIMD3<Float>(3, 4, 5)
        let normal = SIMD3<Float>(0, 0, 1)
        let result = projectOntoPlane(vector, planeNormal: normal)
        #expect(abs(result.x - 3) < 0.001)
        #expect(abs(result.y - 4) < 0.001)
        #expect(abs(result.z) < 0.001)
    }

    @Test("Vector already in plane is unchanged")
    func vectorInPlane() {
        let vector = SIMD3<Float>(3, 4, 0)
        let normal = SIMD3<Float>(0, 0, 1)
        let result = projectOntoPlane(vector, planeNormal: normal)
        #expect(abs(result.x - 3) < 0.001)
        #expect(abs(result.y - 4) < 0.001)
        #expect(abs(result.z) < 0.001)
    }

    @Test("Vector aligned with normal projects to zero")
    func vectorAlignedWithNormal() {
        let vector = SIMD3<Float>(0, 0, 5)
        let normal = SIMD3<Float>(0, 0, 1)
        let result = projectOntoPlane(vector, planeNormal: normal)
        #expect(simd_length(result) < 0.001)
    }
}

// MARK: - signedAngle Tests

@Suite("signedAngle")
struct SignedAngleTests {
    @Test("Positive rotation around Z axis")
    func positiveRotation() {
        let from = SIMD3<Float>(1, 0, 0)
        let to = SIMD3<Float>(0, 1, 0)
        let axis = SIMD3<Float>(0, 0, 1)
        let angle = signedAngle(from, to, axis: axis)
        #expect(abs(angle - 90.0) < 0.01)
    }

    @Test("Negative rotation around Z axis")
    func negativeRotation() {
        let from = SIMD3<Float>(0, 1, 0)
        let to = SIMD3<Float>(1, 0, 0)
        let axis = SIMD3<Float>(0, 0, 1)
        let angle = signedAngle(from, to, axis: axis)
        #expect(abs(angle - (-90.0)) < 0.01)
    }

    @Test("Zero angle for same vector")
    func zeroAngle() {
        let v = SIMD3<Float>(1, 0, 0)
        let axis = SIMD3<Float>(0, 0, 1)
        let angle = signedAngle(v, v, axis: axis)
        #expect(abs(angle) < 0.01)
    }
}

// MARK: - Statistics Tests

@Suite("Statistics")
struct StatisticsTests {
    @Test("mean: empty array returns 0")
    func meanEmpty() {
        #expect(mean([]) == 0)
    }

    @Test("mean: single element returns itself")
    func meanSingle() {
        #expect(mean([42.0]) == 42.0)
    }

    @Test("mean: [1, 2, 3, 4, 5] returns 3")
    func meanMultiple() {
        #expect(abs(mean([1, 2, 3, 4, 5]) - 3.0) < 0.001)
    }

    @Test("standardDeviation: single element returns 0")
    func stddevSingle() {
        #expect(standardDeviation([5.0]) == 0)
    }

    @Test("standardDeviation: known values")
    func stddevKnown() {
        // Population: [2, 4, 4, 4, 5, 5, 7, 9], mean=5
        // Sample variance = sum((xi-5)^2)/7 = 32/7 = 4.571
        // Sample stddev = sqrt(4.571) = 2.138
        let values: [Float] = [2, 4, 4, 4, 5, 5, 7, 9]
        let result = standardDeviation(values)
        #expect(abs(result - 2.138) < 0.01)
    }

    @Test("standardDeviation: empty array returns 0")
    func stddevEmpty() {
        #expect(standardDeviation([]) == 0)
    }

    @Test("median: odd count returns middle")
    func medianOdd() {
        #expect(median([3, 1, 2]) == 2.0)
    }

    @Test("median: even count returns average of two middle")
    func medianEven() {
        #expect(abs(median([1, 2, 3, 4]) - 2.5) < 0.001)
    }

    @Test("median: empty returns 0")
    func medianEmpty() {
        #expect(median([]) == 0)
    }

    @Test("median: single element returns itself")
    func medianSingle() {
        #expect(median([7]) == 7)
    }
}

// MARK: - Interpolation Tests

@Suite("Interpolation")
struct InterpolationTests {
    @Test("lerp: t=0 returns a")
    func lerpAtZero() {
        #expect(lerp(10, 20, t: 0) == 10)
    }

    @Test("lerp: t=1 returns b")
    func lerpAtOne() {
        #expect(lerp(10, 20, t: 1) == 20)
    }

    @Test("lerp: t=0.5 returns midpoint")
    func lerpAtHalf() {
        #expect(abs(lerp(10, 20, t: 0.5) - 15.0) < 0.001)
    }

    @Test("smoothStep: below edge0 returns 0")
    func smoothStepBelowEdge() {
        #expect(smoothStep(0, 1, x: -0.5) == 0)
    }

    @Test("smoothStep: above edge1 returns 1")
    func smoothStepAboveEdge() {
        #expect(smoothStep(0, 1, x: 1.5) == 1)
    }

    @Test("smoothStep: at midpoint returns 0.5")
    func smoothStepMidpoint() {
        #expect(abs(smoothStep(0, 1, x: 0.5) - 0.5) < 0.001)
    }

    @Test("smoothStep: at edge0 returns 0")
    func smoothStepAtEdge0() {
        #expect(smoothStep(0, 1, x: 0) == 0)
    }

    @Test("smoothStep: at edge1 returns 1")
    func smoothStepAtEdge1() {
        #expect(smoothStep(0, 1, x: 1) == 1)
    }
}

// MARK: - Catmull-Rom Spline Tests

@Suite("catmullRomSpline")
struct CatmullRomSplineTests {
    @Test("t=0 returns p1")
    func atZero() {
        let p0 = SIMD3<Float>(0, 0, 0)
        let p1 = SIMD3<Float>(1, 0, 0)
        let p2 = SIMD3<Float>(2, 1, 0)
        let p3 = SIMD3<Float>(3, 0, 0)
        let result = catmullRomSpline(p0: p0, p1: p1, p2: p2, p3: p3, t: 0)
        #expect(simd_distance(result, p1) < 0.01)
    }

    @Test("t=1 returns p2")
    func atOne() {
        let p0 = SIMD3<Float>(0, 0, 0)
        let p1 = SIMD3<Float>(1, 0, 0)
        let p2 = SIMD3<Float>(2, 1, 0)
        let p3 = SIMD3<Float>(3, 0, 0)
        let result = catmullRomSpline(p0: p0, p1: p1, p2: p2, p3: p3, t: 1)
        #expect(simd_distance(result, p2) < 0.01)
    }
}

// MARK: - Quaternion / Euler Tests

@Suite("Quaternion and Euler")
struct QuaternionEulerTests {
    @Test("Identity rotation: 0 degrees around any axis")
    func identityRotation() {
        let q = quaternionFromAxisAngle(axis: SIMD3<Float>(0, 0, 1), angleDegrees: 0)
        // Identity quaternion: real=1, imag=(0,0,0)
        #expect(abs(q.real - 1.0) < 0.001)
        #expect(simd_length(q.imag) < 0.001)
    }

    @Test("90-degree rotation around Z axis")
    func rotation90Z() {
        let q = quaternionFromAxisAngle(axis: SIMD3<Float>(0, 0, 1), angleDegrees: 90)
        // Should rotate (1,0,0) to (0,1,0)
        let v = SIMD3<Float>(1, 0, 0)
        let rotated = q.act(v)
        #expect(abs(rotated.x) < 0.01)
        #expect(abs(rotated.y - 1.0) < 0.01)
        #expect(abs(rotated.z) < 0.01)
    }

    @Test("Euler round-trip: 90-degree yaw")
    func eulerRoundTrip() {
        let q = quaternionFromAxisAngle(axis: SIMD3<Float>(0, 0, 1), angleDegrees: 90)
        let euler = eulerAnglesFromQuaternion(q)
        // Yaw (Z) should be ~90 degrees
        #expect(abs(euler.z - 90.0) < 0.1)
        // Roll and Pitch should be ~0
        #expect(abs(euler.x) < 0.1)
        #expect(abs(euler.y) < 0.1)
    }

    @Test("Euler round-trip: 45-degree pitch")
    func eulerRoundTripPitch() {
        let q = quaternionFromAxisAngle(axis: SIMD3<Float>(0, 1, 0), angleDegrees: 45)
        let euler = eulerAnglesFromQuaternion(q)
        // Pitch (Y) should be ~45 degrees
        #expect(abs(euler.y - 45.0) < 0.1)
    }
}
