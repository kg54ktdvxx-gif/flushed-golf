// MARK: - BallFlightService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Service protocol for ball flight detection, tracking, and trajectory estimation.
// Combines computer vision ball detection with physics-based trajectory modeling.

import CoreGraphics
import Foundation
import simd

// MARK: - BallFlightService

/// Service for detecting, tracking, and analyzing golf ball flight.
///
/// # Overview
/// The BallFlightService provides comprehensive ball flight analysis by:
/// 1. Detecting the golf ball in video frames using computer vision
/// 2. Tracking ball positions across frames to build a trajectory
/// 3. Estimating launch conditions from initial ball movement
/// 4. Calculating full trajectory using physics simulation
/// 5. Generating visualization overlays for video export
///
/// # Physics Model
/// Trajectory estimation uses a 6-DOF model accounting for:
/// - Gravity (9.81 m/s²)
/// - Aerodynamic drag (velocity-dependent Cd)
/// - Magnus effect (spin-induced lift)
/// - Wind effects (when provided)
///
/// # Computer Vision
/// Ball detection uses a combination of:
/// - YOLOv8 object detection (golf ball class)
/// - Optical flow for tracking between frames
/// - Kalman filtering for smooth trajectory
public protocol BallFlightService: Sendable {
    /// Whether the ball can be looked for at all: false when the ball detection model isn't in the
    /// app. The pipeline then skips the ball-flight stage and keeps no frames for it.
    var canTrackBall: Bool { get }

    /// Detect golf ball in video frames and track its trajectory.
    ///
    /// - Parameters:
    ///   - frames: Video frames to analyze
    ///   - swingMetrics: Optional swing metrics to improve estimation
    ///   - options: Detection and tracking options
    /// - Returns: Detected ball positions across frames
    func detectBall(
        in frames: [FrameData],
        swingMetrics: SwingMetrics?,
        options: BallDetectionOptions
    ) async throws -> [BallPosition]

    /// Estimate launch conditions from detected ball positions.
    ///
    /// Uses the first few frames of ball flight to calculate
    /// initial velocity, launch angle, and spin estimates.
    ///
    /// - Parameters:
    ///   - positions: Detected ball positions (minimum 3 required)
    ///   - clubType: Club used (affects spin estimation)
    ///   - swingMetrics: Optional metrics for smash factor calculation
    /// - Returns: Estimated launch conditions
    func estimateLaunchConditions(
        from positions: [BallPosition],
        clubType: ClubType,
        swingMetrics: SwingMetrics?
    ) async throws -> LaunchConditions

    /// Calculate full ball flight trajectory from launch conditions.
    ///
    /// Uses physics simulation to predict the complete flight path
    /// including carry, apex, and landing.
    ///
    /// - Parameters:
    ///   - launch: Launch conditions at impact
    ///   - environment: Environmental conditions (wind, altitude, temperature)
    ///   - options: Simulation options
    /// - Returns: Complete trajectory as array of 3D points
    func calculateTrajectory(
        from launch: LaunchConditions,
        environment: EnvironmentConditions,
        options: TrajectoryOptions
    ) async throws -> [SIMD3<Float>]

    /// Perform complete ball flight analysis.
    ///
    /// Combines detection, launch estimation, and trajectory calculation
    /// into a single comprehensive analysis.
    ///
    /// - Parameters:
    ///   - frames: Video frames containing ball flight
    ///   - swingMetrics: Swing metrics for context
    ///   - clubType: Club used for the shot
    ///   - environment: Environmental conditions
    ///   - options: Analysis options
    /// - Returns: Complete ball flight result
    func analyzeBallFlight(
        frames: [FrameData],
        swingMetrics: SwingMetrics?,
        clubType: ClubType,
        environment: EnvironmentConditions,
        options: BallFlightOptions,
        displayOrientation: VideoOrientation
    ) async throws -> BallFlightResult

    /// Generate video overlay data for visualization.
    ///
    /// Creates 2D projection of trajectory for overlaying on video,
    /// along with key positions and metrics for display.
    ///
    /// - Parameters:
    ///   - result: Ball flight analysis result
    ///   - videoSize: Size of the video in pixels
    ///   - style: Visual style for the overlay
    /// - Returns: Overlay data ready for rendering
    func generateOverlay(
        for result: BallFlightResult,
        videoSize: CGSize,
        style: TrailStyle
    ) -> FlightOverlayData

    /// Export shareable video clip with flight analytics overlay.
    ///
    /// - Parameters:
    ///   - videoURL: Source video URL
    ///   - result: Ball flight analysis result
    ///   - options: Export options (format, quality, overlays)
    /// - Returns: URL to exported video with overlay
    func exportFlightClip(
        videoURL: URL,
        result: BallFlightResult,
        options: FlightExportOptions
    ) async throws -> URL
}

// MARK: - BallDetectionOptions

/// Options for ball detection in video frames.
public struct BallDetectionOptions: Sendable {
    /// Minimum confidence threshold for ball detection (0-1)
    public let confidenceThreshold: Float

    /// Whether to use optical flow for tracking between detections
    public let useOpticalFlow: Bool

    /// Whether to apply Kalman filtering for smooth trajectory
    public let useKalmanFilter: Bool

    /// Maximum number of frames to search for ball after impact
    public let maxSearchFrames: Int

    /// Region of interest to focus detection (normalized coordinates)
    public let regionOfInterest: CGRect?

    /// Frame rate for temporal analysis
    public let frameRate: Double

    public init(
        confidenceThreshold: Float = 0.5,
        useOpticalFlow: Bool = true,
        useKalmanFilter: Bool = true,
        maxSearchFrames: Int = 60,
        regionOfInterest: CGRect? = nil,
        frameRate: Double = 120
    ) {
        self.confidenceThreshold = confidenceThreshold
        self.useOpticalFlow = useOpticalFlow
        self.useKalmanFilter = useKalmanFilter
        self.maxSearchFrames = maxSearchFrames
        self.regionOfInterest = regionOfInterest
        self.frameRate = frameRate
    }

    public static let `default` = Self()
}

// MARK: - EnvironmentConditions

/// Environmental conditions affecting ball flight.
public struct EnvironmentConditions: Codable, Sendable {
    /// Wind speed in mph
    public let windSpeed: Float

    /// Wind direction in degrees (0 = into, 90 = left-to-right, 180 = downwind)
    public let windDirection: Float

    /// Temperature in Fahrenheit
    public let temperature: Float

    /// Altitude in feet above sea level
    public let altitude: Float

    /// Relative humidity (0-100)
    public let humidity: Float

    /// Barometric pressure in inches of mercury
    public let pressure: Float

    public init(
        windSpeed: Float = 0,
        windDirection: Float = 0,
        temperature: Float = 70,
        altitude: Float = 0,
        humidity: Float = 50,
        pressure: Float = 29.92
    ) {
        self.windSpeed = windSpeed
        self.windDirection = windDirection
        self.temperature = temperature
        self.altitude = altitude
        self.humidity = humidity
        self.pressure = pressure
    }

    /// Standard conditions (no wind, sea level, 70°F)
    public static let standard = Self()

    /// Air density ratio compared to standard conditions (1.225 kg/m³).
    ///
    /// Uses the ideal gas law with Buck equation for humidity correction:
    /// - Converts altitude from feet to meters for barometric formula
    /// - Converts temperature from °F to °C/K
    /// - Computes saturation vapor pressure via Buck equation
    /// - Applies moist air density: rho = (P - 0.378·Pv) / (Rd·T)
    public var airDensityRatio: Float {
        let tempC = (temperature - 32) * 5.0 / 9.0
        let tempK = tempC + 273.15
        guard tempK > 0 else { return 1.0 }

        let altitudeMeters = altitude * 0.3048
        let gasConstantDryAir: Float = 287.058 // J/(kg·K)
        let gravity: Float = 9.80665

        // Convert sea-level pressure (inHg) to Pa, then to station pressure
        let seaLevelPa = pressure * 3386.39
        let stationPa = seaLevelPa * expf(-gravity * altitudeMeters / (gasConstantDryAir * tempK))

        // Saturation vapor pressure (Buck equation)
        let pSat: Float = if tempC >= 0 {
            611.21 * expf((18.678 - tempC / 234.5) * (tempC / (257.14 + tempC)))
        } else {
            611.21 * expf(17.368 * tempC / (238.88 + tempC))
        }
        let pVapor = (humidity / 100.0) * pSat

        // Moist air density (0.378 accounts for water vapor being lighter than dry air)
        let rho = (stationPa - 0.378 * pVapor) / (gasConstantDryAir * tempK)
        let standardDensity: Float = 1.225
        return rho / standardDensity
    }

    /// Wind vector in m/s (X = lateral, Z = toward target)
    public var windVector: SIMD3<Float> {
        let speedMPS = windSpeed * 0.447_04
        let directionRad = windDirection * .pi / 180
        return SIMD3<Float>(
            speedMPS * sin(directionRad), // Lateral component
            0, // No vertical wind
            -speedMPS * cos(directionRad) // Into/downwind component
        )
    }
}

// MARK: - TrajectoryOptions

/// Options for trajectory calculation.
public struct TrajectoryOptions: Sendable {
    /// Time step for simulation in seconds
    public let timeStep: Float

    /// Maximum simulation time in seconds
    public let maxFlightTime: Float

    /// Whether to include roll estimation
    public let estimateRoll: Bool

    /// Level of detail for trajectory points
    public let detailLevel: DetailLevel

    public enum DetailLevel: Sendable {
        case low // ~20 points
        case medium // ~50 points
        case high // ~100 points
        case full // Every simulation step
    }

    public init(
        timeStep: Float = 0.01,
        maxFlightTime: Float = 10.0,
        estimateRoll: Bool = true,
        detailLevel: DetailLevel = .medium
    ) {
        self.timeStep = timeStep
        self.maxFlightTime = maxFlightTime
        self.estimateRoll = estimateRoll
        self.detailLevel = detailLevel
    }

    public static let `default` = Self()
}

// MARK: - BallFlightOptions

/// Combined options for complete ball flight analysis.
public struct BallFlightOptions: Sendable {
    public let detection: BallDetectionOptions
    public let trajectory: TrajectoryOptions

    public init(
        detection: BallDetectionOptions = .default,
        trajectory: TrajectoryOptions = .default
    ) {
        self.detection = detection
        self.trajectory = trajectory
    }

    public static let `default` = Self()
}

// MARK: - FlightExportOptions

/// Options for exporting flight video clips.
public struct FlightExportOptions: Sendable {
    /// Output video format
    public let format: VideoFormat

    /// Output quality
    public let quality: VideoQuality

    /// Whether to include trajectory overlay
    public let includeTrajectory: Bool

    /// Whether to include metrics overlay
    public let includeMetrics: Bool

    /// Metrics to display
    public let metricsToShow: [MetricType]

    /// Trail visual style
    public let trailStyle: TrailStyle

    /// Whether to add slow motion at impact
    public let slowMotionImpact: Bool

    /// Slow motion factor (2x, 4x, etc.)
    public let slowMotionFactor: Float

    public enum VideoFormat: String, Sendable {
        case mp4
        case mov
        case gif
    }

    public enum VideoQuality: String, Sendable {
        case low // 480p
        case medium // 720p
        case high // 1080p
        case original
    }

    public enum MetricType: String, Sendable {
        case ballSpeed = "ball_speed"
        case launchAngle = "launch_angle"
        case spinRate = "spin_rate"
        case carryDistance = "carry"
        case totalDistance = "total"
        case apexHeight = "apex"
        case shotShape = "shot_shape"
    }

    public init(
        format: VideoFormat = .mp4,
        quality: VideoQuality = .high,
        includeTrajectory: Bool = true,
        includeMetrics: Bool = true,
        metricsToShow: [MetricType] = [.carryDistance, .ballSpeed, .shotShape],
        trailStyle: TrailStyle = .default,
        slowMotionImpact: Bool = false,
        slowMotionFactor: Float = 2.0
    ) {
        self.format = format
        self.quality = quality
        self.includeTrajectory = includeTrajectory
        self.includeMetrics = includeMetrics
        self.metricsToShow = metricsToShow
        self.trailStyle = trailStyle
        self.slowMotionImpact = slowMotionImpact
        self.slowMotionFactor = slowMotionFactor
    }

    public static let `default` = Self()
}

// MARK: - BallFlightServiceError

/// Errors that can occur during ball flight analysis.
public enum BallFlightServiceError: Error, LocalizedError {
    case noBallDetected
    case insufficientPositions(count: Int, required: Int)
    case invalidLaunchConditions(reason: String)
    case trajectoryCalculationFailed(reason: String)
    case videoExportFailed(reason: String)
    case detectionModelNotLoaded
    case invalidVideoFrames

    public var errorDescription: String? {
        switch self {
        case .noBallDetected:
            "Could not detect golf ball in video frames"

        case let .insufficientPositions(count, required):
            "Insufficient ball positions: \(count) detected, \(required) required"

        case let .invalidLaunchConditions(reason):
            "Invalid launch conditions: \(reason)"

        case let .trajectoryCalculationFailed(reason):
            "Trajectory calculation failed: \(reason)"

        case let .videoExportFailed(reason):
            "Video export failed: \(reason)"

        case .detectionModelNotLoaded:
            "Ball detection model not loaded"

        case .invalidVideoFrames:
            "Invalid or empty video frames provided"
        }
    }
}

public extension BallFlightService {
    var canTrackBall: Bool { true }
}
