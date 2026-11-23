// MARK: - SIMDCodable.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Provides Codable conformance for simd types that don't have built-in support.
// SIMD2, SIMD3, SIMD4 have Codable conformance in Swift 5.5+, but simd_quatf does not.

import Foundation
import simd

// MARK: - simd_quatf + @retroactive Codable

/// Retroactive Codable conformance for simd_quatf (quaternion).
/// Note: If Apple adds native Codable to simd_quatf in the future, this extension
/// should be removed to avoid conflicts.
extension simd_quatf: @retroactive Codable {
    private enum CodingKeys: String, CodingKey {
        case real // w component (scalar part)
        case ix // x component of imaginary vector
        case iy // y component of imaginary vector
        case iz // z component of imaginary vector
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let real = try container.decode(Float.self, forKey: .real)
        let ix = try container.decode(Float.self, forKey: .ix)
        let iy = try container.decode(Float.self, forKey: .iy)
        let iz = try container.decode(Float.self, forKey: .iz)
        self.init(ix: ix, iy: iy, iz: iz, r: real)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(real.isFinite ? real : 1.0, forKey: .real)
        try container.encode(imag.x.isFinite ? imag.x : 0.0, forKey: .ix)
        try container.encode(imag.y.isFinite ? imag.y : 0.0, forKey: .iy)
        try container.encode(imag.z.isFinite ? imag.z : 0.0, forKey: .iz)
    }
}

// MARK: - simd_float4x4 + @retroactive Codable

/// Retroactive Codable conformance for simd_float4x4 (4x4 matrix).
/// Used for camera transforms and 3D transformations.
extension simd_float4x4: @retroactive Codable {
    private enum CodingKeys: String, CodingKey {
        case columns
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let columnsArray = try container.decode([[Float]].self, forKey: .columns)

        guard columnsArray.count == 4,
              columnsArray.allSatisfy({ $0.count == 4 }) else {
            throw DecodingError.dataCorruptedError(
                forKey: .columns,
                in: container,
                debugDescription: "Expected 4x4 matrix with 4 columns of 4 elements each"
            )
        }

        let col0 = SIMD4<Float>(columnsArray[0][0], columnsArray[0][1], columnsArray[0][2], columnsArray[0][3])
        let col1 = SIMD4<Float>(columnsArray[1][0], columnsArray[1][1], columnsArray[1][2], columnsArray[1][3])
        let col2 = SIMD4<Float>(columnsArray[2][0], columnsArray[2][1], columnsArray[2][2], columnsArray[2][3])
        let col3 = SIMD4<Float>(columnsArray[3][0], columnsArray[3][1], columnsArray[3][2], columnsArray[3][3])

        self.init(col0, col1, col2, col3)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        func safe(_ v: Float) -> Float {
            v.isFinite ? v : 0.0
        }
        let columnsArray: [[Float]] = [
            [safe(columns.0.x), safe(columns.0.y), safe(columns.0.z), safe(columns.0.w)],
            [safe(columns.1.x), safe(columns.1.y), safe(columns.1.z), safe(columns.1.w)],
            [safe(columns.2.x), safe(columns.2.y), safe(columns.2.z), safe(columns.2.w)],
            [safe(columns.3.x), safe(columns.3.y), safe(columns.3.z), safe(columns.3.w)]
        ]
        try container.encode(columnsArray, forKey: .columns)
    }
}

// MARK: - simd_quatf Convenience Extensions

extension simd_quatf {
    /// Identity quaternion (no rotation)
    public static let identity = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    /// Convert to array [w, x, y, z] for legacy compatibility
    public var toArray: [Float] {
        [real, imag.x, imag.y, imag.z]
    }

    /// Create from array [w, x, y, z]
    public static func fromArray(_ array: [Float]) -> simd_quatf? {
        guard array.count >= 4 else { return nil }
        return simd_quatf(ix: array[1], iy: array[2], iz: array[3], r: array[0])
    }

    /// Normalize the quaternion
    public var normalized: simd_quatf {
        simd_normalize(self)
    }

    /// Spherical linear interpolation between two quaternions
    public static func slerp(_ q1: simd_quatf, _ q2: simd_quatf, t: Float) -> simd_quatf {
        simd_slerp(q1, q2, t)
    }
}

// MARK: - SIMD3 Convenience Extensions

extension SIMD3 where Scalar == Float {
    /// Convert to array for legacy compatibility
    public var toArray: [Float] {
        [x, y, z]
    }

    /// Create from array
    public static func fromArray(_ array: [Float]) -> SIMD3<Float>? {
        guard array.count >= 3 else { return nil }
        return SIMD3<Float>(array[0], array[1], array[2])
    }

    /// Zero vector
    public static let zero = SIMD3<Float>(0, 0, 0)

    /// Unit vectors
    public static let unitX = SIMD3<Float>(1, 0, 0)
    public static let unitY = SIMD3<Float>(0, 1, 0)
    public static let unitZ = SIMD3<Float>(0, 0, 1)

    /// Up vector (positive Y)
    public static let up = SIMD3<Float>(0, 1, 0)

    /// Forward vector (positive Z in our coordinate system)
    public static let forward = SIMD3<Float>(0, 0, 1)

    /// Right vector (positive X)
    public static let right = SIMD3<Float>(1, 0, 0)
}

// MARK: - SIMD4 Convenience Extensions

extension SIMD4 where Scalar == Float {
    /// Convert to array for legacy compatibility
    public var toArray: [Float] {
        [x, y, z, w]
    }

    /// Create from array
    public static func fromArray(_ array: [Float]) -> SIMD4<Float>? {
        guard array.count >= 4 else { return nil }
        return SIMD4<Float>(array[0], array[1], array[2], array[3])
    }

    /// Create from SIMD3 with w component
    public init(_ xyz: SIMD3<Float>, w: Float) {
        self.init(xyz.x, xyz.y, xyz.z, w)
    }

    /// Extract XYZ components
    public var xyz: SIMD3<Float> {
        SIMD3<Float>(x, y, z)
    }
}
