// MARK: - SwingPlaneConfiguration.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Swing plane visualization configuration and geometry calculations
// Based on TrackMan and TPI research on optimal swing planes

import CoreGraphics
import Foundation
import simd

// MARK: - SimplifiedClubCategory

/// Simplified club categories for user selection before recording
/// Maps to ClubCategory for swing plane calculations
public enum SimplifiedClubCategory: String, Codable, CaseIterable, Sendable {
    case driver = "Driver"
    case irons = "Irons"
    case wedges = "Wedges"

    /// Display name for UI
    public var displayName: String {
        rawValue
    }

    /// Icon name for UI
    public var iconName: String {
        switch self {
        case .driver: "1.circle.fill"
        case .irons: "7.circle.fill"
        case .wedges: "w.circle.fill"
        }
    }

    /// Ideal swing plane angle in degrees from horizontal
    /// Based on TrackMan data for each category
    public var planeAngle: Float {
        switch self {
        case .driver: 48.0 // Driver/Fairway Wood/Hybrid average
        case .irons: 62.0 // Long/Mid/Short Iron average
        case .wedges: 72.0 // Wedge
        }
    }

    /// Ideal angle of attack in degrees
    /// Negative = descending blow, Positive = ascending (driver)
    public var attackAngle: Float {
        switch self {
        case .driver: 2.0 // Slight ascending for tee shots
        case .irons: -4.5 // Descending blow
        case .wedges: -6.5 // Steep descending blow
        }
    }

    /// Plane tolerance in degrees (acceptable deviation)
    public var planeTolerance: Float {
        switch self {
        case .driver: 6.0
        case .irons: 5.0
        case .wedges: 6.0
        }
    }

    /// Convert to detailed ClubCategory for swing plane configuration
    public func toClubCategory() -> ClubCategory {
        switch self {
        case .driver: .driver
        case .irons: .midIron
        case .wedges: .wedge
        }
    }

    /// Create from detailed ClubCategory
    public init(from category: ClubCategory) {
        switch category {
        case .driver, .fairwayWood, .hybrid:
            self = .driver
        case .longIron, .midIron, .shortIron:
            self = .irons
        case .wedge:
            self = .wedges
        }
    }

    /// Create from club name string (for RecordedSwing.club)
    public init?(clubName: String?) {
        guard let name = clubName?.lowercased() else { return nil }
        if name.contains("driver") || name.contains("wood") || name.contains("hybrid") {
            self = .driver
        } else if name.contains("wedge") || name.contains("sw") || name.contains("pw") || name.contains("lw") || name
            .contains("gw") {
            self = .wedges
        } else if name.contains("iron") || name.range(of: #"\d+i?"#, options: .regularExpression) != nil {
            self = .irons
        } else {
            return nil
        }
    }
}

// MARK: - ClubCategory

/// Golf club categories that determine ideal swing plane angles
public enum ClubCategory: String, Codable, CaseIterable, Sendable {
    case driver
    case fairwayWood = "fairway_wood"
    case hybrid
    case longIron = "long_iron" // 3-5 iron
    case midIron = "mid_iron" // 6-8 iron
    case shortIron = "short_iron" // 9-PW
    case wedge // GW, SW, LW

    /// Human-readable display name
    public var displayName: String {
        switch self {
        case .driver: "Driver"
        case .fairwayWood: "Fairway Wood"
        case .hybrid: "Hybrid"
        case .longIron: "Long Iron (3-5)"
        case .midIron: "Mid Iron (6-8)"
        case .shortIron: "Short Iron (9-PW)"
        case .wedge: "Wedge"
        }
    }

    /// Short label for compact UI
    public var shortName: String {
        switch self {
        case .driver: "Driver"
        case .fairwayWood: "FW"
        case .hybrid: "Hybrid"
        case .longIron: "Long"
        case .midIron: "Mid"
        case .shortIron: "Short"
        case .wedge: "Wedge"
        }
    }

    /// SF Symbol icon for the club type
    public var iconName: String {
        switch self {
        case .driver: "1.circle.fill"
        case .fairwayWood: "3.circle.fill"
        case .hybrid: "h.circle.fill"
        case .longIron: "4.circle"
        case .midIron: "7.circle"
        case .shortIron: "9.circle"
        case .wedge: "w.circle"
        }
    }

    /// Ideal swing plane angle in degrees from horizontal
    /// Based on TrackMan data and TPI research
    ///
    /// These angles represent the plane the club shaft should travel on
    /// during the downswing, measured from the ground at the ball position.
    ///
    /// Note: Updated driver from 45° to 48° based on TrackMan amateur averages (Jan 2026)
    public var idealPlaneAngle: Float {
        switch self {
        case .driver: 48.0 // TrackMan amateur average: 45-50°, median ~48°
        case .fairwayWood: 51.0
        case .hybrid: 54.0
        case .longIron: 57.0
        case .midIron: 62.0
        case .shortIron: 67.0
        case .wedge: 72.0
        }
    }

    /// Acceptable deviation from ideal plane (± degrees)
    /// Tour players typically stay within ±3°, amateurs ±5-8°
    public var planeToleranceDegrees: Float {
        switch self {
        case .driver: 6.0 // More tolerance for driver
        case .fairwayWood: 5.0
        case .hybrid: 5.0
        case .longIron: 5.0
        case .midIron: 5.0
        case .shortIron: 5.0
        case .wedge: 6.0 // Wedges have more variability
        }
    }

    /// Ideal angle of attack in degrees
    /// Negative = descending blow, Positive = ascending (driver only)
    public var idealAttackAngle: Float {
        switch self {
        case .driver: 3.0 // Ascending hit off tee
        case .fairwayWood: -1.0 // Slight descending
        case .hybrid: -2.0
        case .longIron: -3.0
        case .midIron: -4.5
        case .shortIron: -5.5
        case .wedge: -6.5 // Steep descending blow
        }
    }

    /// Typical ball position (0 = center, -1 = back foot, +1 = front foot)
    public var typicalBallPosition: Float {
        switch self {
        case .driver: 0.7 // Forward, off front heel
        case .fairwayWood: 0.4
        case .hybrid: 0.2
        case .longIron: 0.1
        case .midIron: 0.0 // Center
        case .shortIron: -0.1
        case .wedge: -0.2 // Slightly back
        }
    }
}

// MARK: - SwingPlaneConfiguration

/// Configuration for swing plane visualization overlay
public struct SwingPlaneConfiguration: Codable, Sendable, Equatable {
    // MARK: - Properties

    /// Selected club category
    public var clubCategory: ClubCategory

    /// Custom plane angle override (nil = use club default)
    public var customPlaneAngle: Float?

    /// Custom tolerance override (nil = use club default)
    public var customTolerance: Float?

    /// Length of plane lines as percentage of video height (0-1)
    public var lineLength: Float

    /// Whether to show the tolerance corridor fill
    public var showCorridor: Bool

    /// Whether to show the ideal center line
    public var showCenterLine: Bool

    /// Whether to show angle labels
    public var showAngleLabels: Bool

    /// Line opacity (0-1)
    public var lineOpacity: Float

    /// Corridor fill opacity (0-1)
    public var corridorOpacity: Float

    // MARK: - Computed Properties

    /// Effective plane angle (custom or club default)
    public var effectivePlaneAngle: Float {
        customPlaneAngle ?? clubCategory.idealPlaneAngle
    }

    /// Effective tolerance (custom or club default)
    public var effectiveTolerance: Float {
        customTolerance ?? clubCategory.planeToleranceDegrees
    }

    /// Inner (shallower) plane angle
    public var innerPlaneAngle: Float {
        effectivePlaneAngle - effectiveTolerance
    }

    /// Outer (steeper) plane angle
    public var outerPlaneAngle: Float {
        effectivePlaneAngle + effectiveTolerance
    }

    // MARK: - Initialization

    public init(
        clubCategory: ClubCategory = .midIron,
        customPlaneAngle: Float? = nil,
        customTolerance: Float? = nil,
        lineLength: Float = 0.7,
        showCorridor: Bool = true,
        showCenterLine: Bool = true,
        showAngleLabels: Bool = false,
        lineOpacity: Float = 0.9,
        corridorOpacity: Float = 0.15
    ) {
        self.clubCategory = clubCategory
        self.customPlaneAngle = customPlaneAngle
        self.customTolerance = customTolerance
        self.lineLength = lineLength
        self.showCorridor = showCorridor
        self.showCenterLine = showCenterLine
        self.showAngleLabels = showAngleLabels
        self.lineOpacity = lineOpacity
        self.corridorOpacity = corridorOpacity
    }

    // MARK: - Presets

    /// Default configuration for general use
    public static let `default` = SwingPlaneConfiguration()

    /// Minimal visualization (just the corridor lines)
    public static let minimal = SwingPlaneConfiguration(
        showCorridor: false,
        showCenterLine: false,
        showAngleLabels: false,
        lineOpacity: 0.8
    )

    /// Full analysis mode with all indicators
    public static let detailed = SwingPlaneConfiguration(
        showCorridor: true,
        showCenterLine: true,
        showAngleLabels: true,
        lineOpacity: 1.0,
        corridorOpacity: 0.2
    )
}

// MARK: - SwingPlaneGeometry

/// Geometry calculations for swing plane visualization
public struct SwingPlaneGeometry: Sendable {
    /// Calculate endpoint of a line from origin at given angle
    /// - Parameters:
    ///   - origin: Starting point (ball position)
    ///   - angleDegrees: Angle from horizontal in degrees
    ///   - length: Line length in pixels
    ///   - flipY: Whether Y axis is inverted (true for screen coordinates)
    ///   - flipX: Whether X axis is inverted (true for face-on right-hander view)
    /// - Returns: End point of the line
    ///
    /// For face-on view of right-handed golfer: flipX=true, flipY=true
    /// The swing plane extends from ball position UP and to the LEFT
    public static func lineEndpoint(
        from origin: CGPoint,
        angleDegrees: Float,
        length: CGFloat,
        flipY: Bool = true,
        flipX: Bool = true // Default true: plane goes LEFT for face-on right-hander
    ) -> CGPoint {
        let angleRadians = Double(angleDegrees) * .pi / 180.0
        let dx = length * cos(angleRadians)
        let dy = length * sin(angleRadians)

        // In screen coordinates:
        // - Y increases downward, so subtract dy to go "up"
        // - For face-on right-hander, plane goes LEFT, so subtract dx
        return CGPoint(
            x: flipX ? origin.x - dx : origin.x + dx,
            y: flipY ? origin.y - dy : origin.y + dy
        )
    }

    /// Calculate if a point is within the swing plane corridor
    /// - Parameters:
    ///   - point: Point to check (e.g., hand position)
    ///   - ballPosition: Ball position (origin of plane lines)
    ///   - config: Swing plane configuration
    /// - Returns: Tuple of (isOnPlane, deviationDegrees)
    public static func checkPointOnPlane(
        point: CGPoint,
        ballPosition: CGPoint,
        config: SwingPlaneConfiguration
    ) -> (isOnPlane: Bool, deviation: Float) {
        // Calculate angle from ball to point
        let dx = point.x - ballPosition.x
        let dy = ballPosition.y - point.y // Flip Y for screen coords

        // Only check points above the ball (dy > 0)
        guard dy > 0 else {
            return (false, 0)
        }

        let angleRadians = atan2(dy, dx)
        let angleDegrees = Float(angleRadians * 180.0 / .pi)

        // Calculate deviation from ideal plane
        let deviation = angleDegrees - config.effectivePlaneAngle
        let isOnPlane = abs(deviation) <= config.effectiveTolerance

        return (isOnPlane, deviation)
    }

    /// Estimate ground line Y position from ankle keypoints
    /// - Parameters:
    ///   - leftAnkle: Left ankle position (normalized 0-1)
    ///   - rightAnkle: Right ankle position (normalized 0-1)
    ///   - videoHeight: Video height for conversion
    /// - Returns: Estimated ground Y position in pixels
    public static func estimateGroundY(
        leftAnkle: SIMD2<Float>?,
        rightAnkle: SIMD2<Float>?,
        videoHeight: CGFloat
    ) -> CGFloat {
        // Use the lower ankle position + small offset for ground
        let leftY = leftAnkle?.y ?? 0.95
        let rightY = rightAnkle?.y ?? 0.95
        let maxY = max(leftY, rightY)

        // Add small offset below ankles for ground (about 3% of height)
        let groundNormalized = min(maxY + 0.03, 1.0)
        return CGFloat(groundNormalized) * videoHeight
    }

    /// Create path for swing plane corridor (filled area between lines)
    /// - Parameters:
    ///   - origin: Ball position
    ///   - innerAngle: Inner (shallower) angle in degrees
    ///   - outerAngle: Outer (steeper) angle in degrees
    ///   - length: Line length in pixels
    /// - Returns: CGPath for the corridor
    public static func corridorPath(
        origin: CGPoint,
        innerAngle: Float,
        outerAngle: Float,
        length: CGFloat
    ) -> CGPath {
        let innerEnd = lineEndpoint(from: origin, angleDegrees: innerAngle, length: length)
        let outerEnd = lineEndpoint(from: origin, angleDegrees: outerAngle, length: length)

        let path = CGMutablePath()
        path.move(to: origin)
        path.addLine(to: innerEnd)
        path.addLine(to: outerEnd)
        path.closeSubpath()

        return path
    }
}

