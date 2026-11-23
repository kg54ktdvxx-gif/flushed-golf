// MARK: - BallFlight.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Ball flight trajectory models for tracking and estimation.
// Provides comprehensive ball flight analytics including carry, apex, and deviation.

import Foundation
import simd

// MARK: - NaN Sanitization Helper

/// Sanitize a Float for JSON encoding — NaN/Inf crash JSONEncoder
private func safeFloat(_ v: Float) -> Float {
    v.isFinite ? v : 0.0
}

private func safeSIMD2(_ v: SIMD2<Float>) -> SIMD2<Float> {
    SIMD2(safeFloat(v.x), safeFloat(v.y))
}

private func safeSIMD3(_ v: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(safeFloat(v.x), safeFloat(v.y), safeFloat(v.z))
}

// MARK: - BallFlightResult

/// Complete ball flight analysis result containing trajectory and metrics.
///
/// # Physics Model
/// Ball flight is modeled using projectile motion with drag and Magnus effect:
/// - Initial velocity from club head speed and smash factor
/// - Launch angle and spin rate determine trajectory shape
/// - Drag coefficient varies with velocity (Re-dependent)
/// - Magnus force from backspin creates lift
///
/// # Research References
/// - TrackMan ball flight laws
/// - FlightScope trajectory modeling
/// - USGA/R&A ball aerodynamics studies
public struct BallFlightResult: Identifiable, Codable, Sendable {
    /// Unique identifier
    public let id: UUID

    /// Timestamp of analysis
    public let analyzedAt: Date

    /// Detected ball positions in video frames
    public let detectedPositions: [BallPosition]

    /// Estimated 3D trajectory points (meters)
    public let trajectoryPoints: [SIMD3<Float>]

    /// Launch conditions at impact
    public let launchConditions: LaunchConditions

    /// Flight metrics (carry, total, apex, etc.)
    public let flightMetrics: FlightMetrics

    /// Landing zone information
    public let landingZone: LandingZone

    /// Confidence score for the overall analysis (0-1)
    public let confidence: Float

    /// Video overlay data for visualization
    public let overlayData: FlightOverlayData

    public init(
        detectedPositions: [BallPosition],
        trajectoryPoints: [SIMD3<Float>],
        launchConditions: LaunchConditions,
        flightMetrics: FlightMetrics,
        landingZone: LandingZone,
        confidence: Float,
        overlayData: FlightOverlayData
    ) {
        self.id = UUID()
        self.analyzedAt = Date()
        self.detectedPositions = detectedPositions
        self.trajectoryPoints = trajectoryPoints
        self.launchConditions = launchConditions
        self.flightMetrics = flightMetrics
        self.landingZone = landingZone
        self.confidence = confidence
        self.overlayData = overlayData
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(analyzedAt, forKey: .analyzedAt)
        try container.encode(detectedPositions, forKey: .detectedPositions)
        try container.encode(trajectoryPoints.map(safeSIMD3), forKey: .trajectoryPoints)
        try container.encode(launchConditions, forKey: .launchConditions)
        try container.encode(flightMetrics, forKey: .flightMetrics)
        try container.encode(landingZone, forKey: .landingZone)
        try container.encode(safeFloat(confidence), forKey: .confidence)
        try container.encode(overlayData, forKey: .overlayData)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case analyzedAt
        case detectedPositions
        case trajectoryPoints
        case launchConditions
        case flightMetrics
        case landingZone
        case confidence
        case overlayData
    }
}

// MARK: - BallPosition

/// A detected ball position in a video frame.
public struct BallPosition: Codable, Sendable {
    /// Frame index where ball was detected
    public let frameIndex: Int

    /// Timestamp in seconds
    public let timestamp: TimeInterval

    /// 2D position in normalized image coordinates (0-1)
    public let position2D: SIMD2<Float>

    /// Estimated 3D position in world coordinates (meters)
    public let position3D: SIMD3<Float>?

    /// Estimated velocity at this point (m/s)
    public let velocity: SIMD3<Float>?

    /// Detection confidence (0-1)
    public let confidence: Float

    /// Bounding box in image coordinates
    public let boundingBox: CGRect

    public init(
        frameIndex: Int,
        timestamp: TimeInterval,
        position2D: SIMD2<Float>,
        position3D: SIMD3<Float>? = nil,
        velocity: SIMD3<Float>? = nil,
        confidence: Float,
        boundingBox: CGRect
    ) {
        self.frameIndex = frameIndex
        self.timestamp = timestamp
        self.position2D = position2D
        self.position3D = position3D
        self.velocity = velocity
        self.confidence = confidence
        self.boundingBox = boundingBox
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(frameIndex, forKey: .frameIndex)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(safeSIMD2(position2D), forKey: .position2D)
        try container.encodeIfPresent(position3D.map(safeSIMD3), forKey: .position3D)
        try container.encodeIfPresent(velocity.map(safeSIMD3), forKey: .velocity)
        try container.encode(safeFloat(confidence), forKey: .confidence)
        try container.encode(boundingBox, forKey: .boundingBox)
    }

    private enum CodingKeys: String, CodingKey {
        case frameIndex
        case timestamp
        case position2D
        case position3D
        case velocity
        case confidence
        case boundingBox
    }
}

// MARK: - LaunchConditions

/// Ball launch conditions at the moment of impact.
///
/// These parameters determine the initial state for trajectory calculation.
public struct LaunchConditions: Codable, Sendable {
    /// Ball speed immediately after impact (mph)
    /// Calculated from club head speed × smash factor
    public let ballSpeed: Float

    /// Vertical launch angle (degrees)
    /// Positive = upward, typical driver 10-15°
    public let launchAngle: Float

    /// Horizontal launch angle relative to target (degrees)
    /// Positive = right of target (for right-handed)
    public let launchDirection: Float

    /// Backspin rate (rpm)
    /// Driver: 2000-3000, Wedge: 8000-12000
    public let spinRate: Float

    /// Spin axis tilt (degrees)
    /// 0° = pure backspin, positive = fade/slice spin
    public let spinAxis: Float

    /// Smash factor (ball speed / club speed)
    /// Optimal: 1.45-1.50 for driver
    public let smashFactor: Float

    /// Club head speed at impact (mph)
    public let clubHeadSpeed: Float

    /// Attack angle (degrees)
    /// Negative = descending blow, Positive = ascending
    public let attackAngle: Float?

    /// Club path relative to target line (degrees)
    public let clubPath: Float?

    /// Face angle at impact (degrees)
    public let faceAngle: Float?

    /// Dynamic loft at impact (degrees)
    public let dynamicLoft: Float?

    /// Confidence in the launch condition estimates (0.0 = heuristic guess, 1.0 = measured).
    /// Nil for backward compatibility with existing persisted data.
    public let confidence: Float?

    public init(
        ballSpeed: Float,
        launchAngle: Float,
        launchDirection: Float,
        spinRate: Float,
        spinAxis: Float,
        smashFactor: Float,
        clubHeadSpeed: Float,
        attackAngle: Float? = nil,
        clubPath: Float? = nil,
        faceAngle: Float? = nil,
        dynamicLoft: Float? = nil,
        confidence: Float? = nil
    ) {
        self.ballSpeed = ballSpeed
        self.launchAngle = launchAngle
        self.launchDirection = launchDirection
        self.spinRate = spinRate
        self.spinAxis = spinAxis
        self.smashFactor = smashFactor
        self.clubHeadSpeed = clubHeadSpeed
        self.attackAngle = attackAngle
        self.clubPath = clubPath
        self.faceAngle = faceAngle
        self.dynamicLoft = dynamicLoft
        self.confidence = confidence
    }

    /// Estimated initial ball velocity vector (m/s)
    public var initialVelocity: SIMD3<Float> {
        let speedMPS = ballSpeed * 0.447_04 // mph to m/s
        let launchRad = launchAngle * .pi / 180
        let directionRad = launchDirection * .pi / 180

        return SIMD3<Float>(
            speedMPS * cos(launchRad) * sin(directionRad), // X: lateral
            speedMPS * sin(launchRad), // Y: vertical
            speedMPS * cos(launchRad) * cos(directionRad) // Z: toward target
        )
    }
}

// MARK: - FlightMetrics

/// Calculated flight metrics describing the ball's trajectory.
public struct FlightMetrics: Codable, Sendable {
    /// Carry distance in yards (air distance to first landing)
    public let carryDistance: Float

    /// Total distance in yards (carry + roll)
    public let totalDistance: Float

    /// Maximum height of ball flight in feet
    public let apexHeight: Float

    /// Time to apex in seconds
    public let timeToApex: Float

    /// Total flight time in seconds
    public let totalFlightTime: Float

    /// Descent angle at landing (degrees)
    public let descentAngle: Float

    /// Lateral deviation from target line in yards
    /// Positive = right (for right-handed golfer)
    public let lateralDeviation: Float

    /// Curve type classification
    public let shotShape: ShotShape

    /// Estimated roll distance in yards
    public let rollDistance: Float

    /// Ball speed at landing (mph)
    public let landingSpeed: Float

    public init(
        carryDistance: Float,
        totalDistance: Float,
        apexHeight: Float,
        timeToApex: Float,
        totalFlightTime: Float,
        descentAngle: Float,
        lateralDeviation: Float,
        shotShape: ShotShape,
        rollDistance: Float,
        landingSpeed: Float
    ) {
        self.carryDistance = carryDistance
        self.totalDistance = totalDistance
        self.apexHeight = apexHeight
        self.timeToApex = timeToApex
        self.totalFlightTime = totalFlightTime
        self.descentAngle = descentAngle
        self.lateralDeviation = lateralDeviation
        self.shotShape = shotShape
        self.rollDistance = rollDistance
        self.landingSpeed = landingSpeed
    }

    /// Formatted carry distance string
    public var formattedCarry: String {
        String(format: "%.0f yds", carryDistance)
    }

    /// Formatted total distance string
    public var formattedTotal: String {
        String(format: "%.0f yds", totalDistance)
    }

    /// Formatted apex height string
    public var formattedApex: String {
        String(format: "%.0f ft", apexHeight)
    }
}

// MARK: - LandingZone

// Note: ShotShape is defined in Models/Fitting/ShotShape.swift

/// Information about where the ball lands.
public struct LandingZone: Codable, Sendable {
    /// Landing position in 3D (meters from origin)
    public let position: SIMD3<Float>

    /// Landing position in yards from origin
    public let distanceYards: Float

    /// Lateral offset in yards (positive = right)
    public let lateralOffsetYards: Float

    /// Dispersion category
    public let dispersion: DispersionCategory

    /// Estimated landing zone radius (uncertainty)
    public let uncertaintyRadius: Float

    public init(
        position: SIMD3<Float>,
        distanceYards: Float,
        lateralOffsetYards: Float,
        dispersion: DispersionCategory,
        uncertaintyRadius: Float
    ) {
        self.position = position
        self.distanceYards = distanceYards
        self.lateralOffsetYards = lateralOffsetYards
        self.dispersion = dispersion
        self.uncertaintyRadius = uncertaintyRadius
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(safeSIMD3(position), forKey: .position)
        try container.encode(safeFloat(distanceYards), forKey: .distanceYards)
        try container.encode(safeFloat(lateralOffsetYards), forKey: .lateralOffsetYards)
        try container.encode(dispersion, forKey: .dispersion)
        try container.encode(safeFloat(uncertaintyRadius), forKey: .uncertaintyRadius)
    }

    private enum CodingKeys: String, CodingKey {
        case position
        case distanceYards
        case lateralOffsetYards
        case dispersion
        case uncertaintyRadius
    }
}

// MARK: - DispersionCategory

/// Categories for shot dispersion quality.
public enum DispersionCategory: String, Codable, Sendable {
    case excellent // < 5 yards offline
    case good // 5-10 yards offline
    case acceptable // 10-20 yards offline
    case poor // 20-30 yards offline
    case miss // > 30 yards offline

    public var displayName: String {
        rawValue.capitalized
    }

    public var colorName: String {
        switch self {
        case .excellent: "green"
        case .good: "blue"
        case .acceptable: "yellow"
        case .poor: "orange"
        case .miss: "red"
        }
    }

    public static func categorize(lateralDeviation: Float) -> Self {
        let deviation = abs(lateralDeviation)
        switch deviation {
        case 0 ..< 5: return .excellent
        case 5 ..< 10: return .good
        case 10 ..< 20: return .acceptable
        case 20 ..< 30: return .poor
        default: return .miss
        }
    }
}

// MARK: - FlightOverlayData

/// Data for rendering ball flight overlay on video.
public struct FlightOverlayData: Codable, Sendable {
    /// 2D trajectory points for video overlay (normalized coordinates)
    public let trajectoryPoints2D: [SIMD2<Float>]

    /// Key positions for annotation (impact, apex, landing)
    public let keyPositions: [KeyFlightPosition]

    /// Metrics to display in overlay
    public let displayMetrics: [OverlayMetric]

    /// Trail style configuration
    public let trailStyle: TrailStyle

    /// Animation duration for playback
    public let animationDuration: TimeInterval

    public init(
        trajectoryPoints2D: [SIMD2<Float>],
        keyPositions: [KeyFlightPosition],
        displayMetrics: [OverlayMetric],
        trailStyle: TrailStyle,
        animationDuration: TimeInterval
    ) {
        self.trajectoryPoints2D = trajectoryPoints2D
        self.keyPositions = keyPositions
        self.displayMetrics = displayMetrics
        self.trailStyle = trailStyle
        self.animationDuration = animationDuration
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(trajectoryPoints2D.map(safeSIMD2), forKey: .trajectoryPoints2D)
        try container.encode(keyPositions, forKey: .keyPositions)
        try container.encode(displayMetrics, forKey: .displayMetrics)
        try container.encode(trailStyle, forKey: .trailStyle)
        try container.encode(animationDuration, forKey: .animationDuration)
    }

    private enum CodingKeys: String, CodingKey {
        case trajectoryPoints2D
        case keyPositions
        case displayMetrics
        case trailStyle
        case animationDuration
    }
}

// MARK: - KeyFlightPosition

/// Key positions in the ball flight for annotation.
public struct KeyFlightPosition: Codable, Sendable {
    public let type: PositionType
    public let position2D: SIMD2<Float>
    public let position3D: SIMD3<Float>
    public let timestamp: TimeInterval
    public let label: String

    public enum PositionType: String, Codable, Sendable {
        case impact
        case apex
        case landing
        case quarterFlight = "quarter_flight"
        case halfFlight = "half_flight"
    }

    public init(
        type: PositionType,
        position2D: SIMD2<Float>,
        position3D: SIMD3<Float>,
        timestamp: TimeInterval,
        label: String
    ) {
        self.type = type
        self.position2D = position2D
        self.position3D = position3D
        self.timestamp = timestamp
        self.label = label
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type, forKey: .type)
        try container.encode(safeSIMD2(position2D), forKey: .position2D)
        try container.encode(safeSIMD3(position3D), forKey: .position3D)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(label, forKey: .label)
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case position2D
        case position3D
        case timestamp
        case label
    }
}

// MARK: - OverlayMetric

/// A metric to display in the video overlay.
public struct OverlayMetric: Codable, Sendable {
    public let name: String
    public let value: String
    public let unit: String
    public let position: OverlayPosition

    public enum OverlayPosition: String, Codable, Sendable {
        case topLeft = "top_left"
        case topRight = "top_right"
        case bottomLeft = "bottom_left"
        case bottomRight = "bottom_right"
        case atApex = "at_apex"
        case atLanding = "at_landing"
    }

    public init(name: String, value: String, unit: String, position: OverlayPosition) {
        self.name = name
        self.value = value
        self.unit = unit
        self.position = position
    }
}

// MARK: - TrailStyle

/// Visual style for the trajectory trail.
public struct TrailStyle: Codable, Sendable {
    public let color: TrailColor
    public let width: Float
    public let fadeTrail: Bool
    public let showDots: Bool
    public let dotSpacing: Int

    public enum TrailColor: String, Codable, Sendable {
        case white
        case yellow
        case gradient
        case speedBased = "speed_based"
    }

    public init(
        color: TrailColor = .yellow,
        width: Float = 3.0,
        fadeTrail: Bool = true,
        showDots: Bool = true,
        dotSpacing: Int = 5
    ) {
        self.color = color
        self.width = width
        self.fadeTrail = fadeTrail
        self.showDots = showDots
        self.dotSpacing = dotSpacing
    }

    public static let `default` = Self()
}

// MARK: - ClubType Extension for Ball Flight

extension ClubType {
    /// Typical launch angle range for this club
    public var typicalLaunchAngle: ClosedRange<Float> {
        switch self {
        case .driver: 10 ... 15
        case .wood3: 12 ... 16
        case .wood5: 14 ... 18
        case .hybrid: 16 ... 20
        case .iron3, .iron4: 16 ... 20
        case .iron5, .iron6: 20 ... 24
        case .iron7, .iron8: 24 ... 28
        case .iron9: 28 ... 32
        case .pitchingWedge: 32 ... 36
        case .gapWedge, .sandWedge: 35 ... 42
        case .lobWedge: 40 ... 50
        case .putter: 0 ... 5
        case .unknown: 0 ... 45
        }
    }

    /// Typical carry distance for amateur male golfers (yards)
    public var typicalAmateurCarry: ClosedRange<Float> {
        switch self {
        case .driver: 200 ... 230
        case .wood3: 180 ... 210
        case .wood5: 170 ... 195
        case .hybrid: 160 ... 185
        case .iron3, .iron4: 150 ... 175
        case .iron5: 140 ... 165
        case .iron6: 130 ... 155
        case .iron7: 120 ... 145
        case .iron8: 110 ... 135
        case .iron9: 100 ... 125
        case .pitchingWedge: 90 ... 115
        case .gapWedge: 80 ... 105
        case .sandWedge: 70 ... 95
        case .lobWedge: 50 ... 75
        case .putter: 0 ... 0
        case .unknown: 0 ... 250
        }
    }

    /// Create ClubType from a club name string
    public static func from(clubName: String) -> ClubType {
        let lowercased = clubName.lowercased()

        // Check for exact match first
        if let exact = ClubType(rawValue: lowercased.replacingOccurrences(of: " ", with: "_")) {
            return exact
        }

        // Pattern matching for common variations
        if lowercased.contains("driver") { return .driver }
        if lowercased.contains("3 wood") || lowercased.contains("3w") { return .wood3 }
        if lowercased.contains("5 wood") || lowercased.contains("5w") { return .wood5 }
        if lowercased.contains("hybrid") { return .hybrid }
        if lowercased.contains("3 iron") || lowercased.contains("3i") { return .iron3 }
        if lowercased.contains("4 iron") || lowercased.contains("4i") { return .iron4 }
        if lowercased.contains("5 iron") || lowercased.contains("5i") { return .iron5 }
        if lowercased.contains("6 iron") || lowercased.contains("6i") { return .iron6 }
        if lowercased.contains("7 iron") || lowercased.contains("7i") { return .iron7 }
        if lowercased.contains("8 iron") || lowercased.contains("8i") { return .iron8 }
        if lowercased.contains("9 iron") || lowercased.contains("9i") { return .iron9 }
        if lowercased.contains("pw") || lowercased.contains("pitching") { return .pitchingWedge }
        if lowercased.contains("gw") || lowercased.contains("gap") { return .gapWedge }
        if lowercased.contains("sw") || lowercased.contains("sand") { return .sandWedge }
        if lowercased.contains("lw") || lowercased.contains("lob") { return .lobWedge }
        if lowercased.contains("putter") { return .putter }

        return .unknown
    }
}
