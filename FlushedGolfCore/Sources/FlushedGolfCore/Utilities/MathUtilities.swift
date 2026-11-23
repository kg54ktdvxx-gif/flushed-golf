// MARK: - MathUtilities.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import Foundation
import simd

// MARK: - Angle Utilities

/// Convert radians to degrees
public func radiansToDegrees(_ radians: Float) -> Float {
    radians * 180.0 / .pi
}

/// Convert degrees to radians
public func degreesToRadians(_ degrees: Float) -> Float {
    degrees * .pi / 180.0
}

/// Normalize angle to [-180, 180] range
public func normalizeAngle(_ degrees: Float) -> Float {
    var angle = degrees.truncatingRemainder(dividingBy: 360.0)
    if angle > 180 { angle -= 360 }
    if angle < -180 { angle += 360 }
    return angle
}

// MARK: - Vector Utilities

/// Calculate angle between two 3D vectors (degrees)
public func angleBetween(_ v1: SIMD3<Float>, _ v2: SIMD3<Float>) -> Float {
    let dot = simd_dot(simd_normalize(v1), simd_normalize(v2))
    return radiansToDegrees(acos(min(1, max(-1, dot))))
}

/// Project vector onto plane defined by normal
public func projectOntoPlane(_ vector: SIMD3<Float>, planeNormal: SIMD3<Float>) -> SIMD3<Float> {
    let n = simd_normalize(planeNormal)
    return vector - simd_dot(vector, n) * n
}

/// Compute signed angle between vectors around an axis (degrees)
public func signedAngle(_ from: SIMD3<Float>, _ to: SIMD3<Float>, axis: SIMD3<Float>) -> Float {
    let unsignedAngle = angleBetween(from, to)
    let cross = simd_cross(from, to)
    let sign = simd_dot(cross, axis) >= 0 ? 1.0 : -1.0
    return Float(sign) * unsignedAngle
}

// MARK: - Rotation Utilities

/// Create rotation quaternion from axis-angle
public func quaternionFromAxisAngle(axis: SIMD3<Float>, angleDegrees: Float) -> simd_quatf {
    simd_quatf(angle: degreesToRadians(angleDegrees), axis: simd_normalize(axis))
}

/// Extract euler angles (degrees) from quaternion
public func eulerAnglesFromQuaternion(_ q: simd_quatf) -> SIMD3<Float> {
    // Roll (x-axis rotation)
    let sinRollCosP = 2 * (q.real * q.imag.x + q.imag.y * q.imag.z)
    let cosRollCosP = 1 - 2 * (q.imag.x * q.imag.x + q.imag.y * q.imag.y)
    let roll = atan2(sinRollCosP, cosRollCosP)

    // Pitch (y-axis rotation)
    let sinp = 2 * (q.real * q.imag.y - q.imag.z * q.imag.x)
    let pitch: Float = if abs(sinp) >= 1 {
        copysign(.pi / 2, sinp)
    } else {
        asin(sinp)
    }

    // Yaw (z-axis rotation)
    let sinYawCosP = 2 * (q.real * q.imag.z + q.imag.x * q.imag.y)
    let cosYawCosP = 1 - 2 * (q.imag.y * q.imag.y + q.imag.z * q.imag.z)
    let yaw = atan2(sinYawCosP, cosYawCosP)

    return SIMD3<Float>(
        radiansToDegrees(roll),
        radiansToDegrees(pitch),
        radiansToDegrees(yaw)
    )
}

// MARK: - Statistics Utilities

/// Calculate mean of values
public func mean(_ values: [Float]) -> Float {
    guard !values.isEmpty else { return 0 }
    return values.reduce(0, +) / Float(values.count)
}

/// Calculate standard deviation
public func standardDeviation(_ values: [Float]) -> Float {
    guard values.count > 1 else { return 0 }
    let avg = mean(values)
    let variance = values.map { pow($0 - avg, 2) }.reduce(0, +) / Float(values.count - 1)
    return sqrt(variance)
}

/// Calculate median
public func median(_ values: [Float]) -> Float {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let mid = sorted.count / 2
    if sorted.count.isMultiple(of: 2) {
        return (sorted[mid - 1] + sorted[mid]) / 2
    }
    return sorted[mid]
}

// MARK: - Interpolation

/// Linear interpolation
public func lerp(_ a: Float, _ b: Float, t: Float) -> Float {
    a + (b - a) * t
}

/// Smooth step interpolation
public func smoothStep(_ edge0: Float, _ edge1: Float, x: Float) -> Float {
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

/// Catmull-Rom spline interpolation for smooth curves
public func catmullRomSpline(
    p0: SIMD3<Float>,
    p1: SIMD3<Float>,
    p2: SIMD3<Float>,
    p3: SIMD3<Float>,
    t: Float,
    alpha: Float = 0.5 // Centripetal (0.5) recommended for smooth trails
) -> SIMD3<Float> {
    let t01 = pow(simd_distance(p0, p1), alpha)
    let t12 = pow(simd_distance(p1, p2), alpha)
    let t23 = pow(simd_distance(p2, p3), alpha)

    let m1 = (p2 - p0) / (t01 + t12) - (p2 - p1) / t12
    let m2 = (p3 - p1) / (t12 + t23) - (p3 - p2) / t23

    let a = 2 * (p1 - p2) + t12 * (m1 + m2)
    let b = -3 * (p1 - p2) - t12 * (2 * m1 + m2)
    let c = t12 * m1
    let d = p1

    let tNorm = t
    return a * pow(tNorm, 3) + b * pow(tNorm, 2) + c * tNorm + d
}
