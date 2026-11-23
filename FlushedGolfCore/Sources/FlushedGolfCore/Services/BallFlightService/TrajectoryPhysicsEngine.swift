// MARK: - TrajectoryPhysicsEngine.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Physics-based golf ball trajectory simulation using 6-DOF model.
// Accounts for gravity, aerodynamic drag, Magnus effect, and wind.

import Foundation
import simd

// MARK: - TrajectoryPhysicsEngine

/// Physics engine for calculating golf ball trajectories.
///
/// # Physics Model
/// Uses a 6-DOF (six degrees of freedom) model with RK4 integration accounting for:
/// - **Gravity**: 9.80665 m/s² (standard)
/// - **Aerodynamic Drag**: Piecewise Cd(Re) drag crisis model (Bearman & Harvey 1976, Smits & Ogg 2004)
/// - **Magnus Effect**: Bearman & Harvey empirical Cl(S) = 0.385·S^0.85 with exponential spin decay (τ=15s)
/// - **Wind**: Proper relative velocity aerodynamics with Hellmann boundary layer gradient
///
/// # Research References
/// - Bearman & Harvey (1976) — Golf ball aerodynamics, drag crisis, lift coefficient
/// - Smits & Ogg (2004) — Golf ball drag at high Reynolds numbers
/// - TrackMan ball flight laws
/// - USGA/R&A ball aerodynamics studies
///
/// # Usage
/// ```swift
/// let engine = TrajectoryPhysicsEngine()
/// let launch = LaunchConditions(ballSpeed: 160, launchAngle: 12, ...)
/// let trajectory = engine.calculateTrajectory(from: launch)
/// let metrics = engine.calculateFlightMetrics(trajectory: trajectory, launch: launch)
/// ```
public struct TrajectoryPhysicsEngine: Sendable {
    // MARK: - Constants

    /// Gravitational acceleration (m/s²)
    private let gravity: Float = 9.80665

    /// Golf ball mass (kg) - USGA standard
    private let ballMass: Float = 0.045_93

    /// Golf ball radius (m) - USGA standard 42.67mm diameter
    private let ballRadius: Float = 0.021_34

    /// Golf ball diameter (m)
    private let ballDiameter: Float = 0.042_67

    /// Golf ball cross-sectional area (m²)
    private var ballArea: Float {
        .pi * ballRadius * ballRadius
    }

    /// Air density at sea level, 15°C / 59°F (kg/m³) — ISA standard atmosphere
    private let standardAirDensity: Float = 1.225

    /// Dynamic viscosity of air at 20°C (kg/(m·s))
    private let dynamicViscosity: Float = 1.81e-5

    /// Spin decay time constant (seconds) — backspin drops ~25-30% over a driver flight.
    /// Research: Smits & Ogg (2004), Bearman & Harvey (1976) suggest τ ≈ 15-20s.
    /// At τ=7s, spin decayed too fast (50% loss in 5s flight), reducing lift unrealistically.
    private let spinDecayTau: Float = 15.0

    /// Dimple lift retention factor for altitude-adjusted Magnus force.
    ///
    /// Golf ball dimples create a turbulent boundary layer that maintains lift more
    /// effectively at reduced air density than smooth-ball theory predicts. At altitude,
    /// drag decreases proportionally with density, but lift decreases LESS because the
    /// dimple-induced turbulence is more robust to density changes.
    ///
    /// This factor blends the actual density toward sea-level density for Magnus
    /// calculations: `effectiveRho = rho + factor * (rhoRef - rho)`
    ///
    /// Value of 0.50 provides moderate lift retention at altitude. Combined with
    /// the dimpled-ball drag curve (flat post-crisis Cd), this produces the
    /// well-established ~6-8% carry increase at Denver (5280 ft).
    ///
    /// References: Aoyama et al. (2013), Smits & Ogg (2004), USGA ball aerodynamics
    private let dimpleLiftRetention: Float = 0.50

    /// Simulation time step (seconds)
    private let timeStep: Float

    /// Maximum simulation time (seconds)
    private let maxFlightTime: Float

    // MARK: - Initialization

    /// Create a physics engine with specified parameters.
    ///
    /// - Parameters:
    ///   - timeStep: Simulation time step in seconds (default 0.001 for accuracy)
    ///   - maxFlightTime: Maximum flight time in seconds (default 10)
    public init(timeStep: Float = 0.001, maxFlightTime: Float = 10.0) {
        self.timeStep = timeStep
        self.maxFlightTime = maxFlightTime
    }

    // MARK: - Public Methods

    /// Calculate full 3D trajectory from launch conditions.
    ///
    /// - Parameters:
    ///   - launch: Ball launch conditions at impact
    ///   - environment: Environmental conditions (wind, altitude, temp)
    ///   - sampleRate: Points per second to return (default 60 for smooth animation)
    /// - Returns: Array of 3D trajectory points in meters
    public func calculateTrajectory(
        from launch: LaunchConditions,
        environment: EnvironmentConditions = .standard,
        sampleRate: Int = 60
    ) -> Trajectory3D {
        // Convert launch conditions to SI units
        let initialVelocity = launch.initialVelocityMPS
        let omega0 = launch.spinRate * 2 * .pi / 60 // RPM to rad/s
        let spinAxis = launch.spinAxis * .pi / 180 // degrees to radians

        // Spin vector: backspin on X (perpendicular to flight), sidespin on Y (vertical)
        // Positive spin axis = clockwise from above = fade/slice spin
        // Sidespin on Y so cross(spinY, velocityZ) produces lateral X force.
        // (Sidespin on Z would give ~zero Magnus force since velocity is mostly Z.)
        let spinVector0 = SIMD3<Float>(
            -cos(spinAxis) * omega0,
            sin(spinAxis) * omega0,
            0
        )

        // Air density adjusted for conditions
        let airDensity = standardAirDensity * environment.airDensityRatio
        let windSurface = environment.windVector

        // Simulation state
        var position = SIMD3<Float>(0, 0, 0)
        var velocity = initialVelocity
        var time: Float = 0

        // Results
        var points: [SIMD3<Float>] = [position]
        var velocities: [SIMD3<Float>] = [velocity]
        var times: [Float] = [0]

        // Sample interval
        let sampleInterval = 1.0 / Float(sampleRate)
        var nextSampleTime = sampleInterval
        let dt = timeStep

        // Simulate until ball lands or max time (RK4 integration)
        while time < maxFlightTime, position.y >= 0 {
            guard simd_length(velocity) > 0.1 else { break }

            // RK4 stage 1
            let k1v = computeAcceleration(
                pos: position, vel: velocity, t: time,
                rho: airDensity, windSurface: windSurface, spinVector0: spinVector0
            )
            let k1p = velocity

            // RK4 stage 2
            let k2v = computeAcceleration(
                pos: position + 0.5 * dt * k1p, vel: velocity + 0.5 * dt * k1v,
                t: time + 0.5 * dt,
                rho: airDensity, windSurface: windSurface, spinVector0: spinVector0
            )
            let k2p = velocity + 0.5 * dt * k1v

            // RK4 stage 3
            let k3v = computeAcceleration(
                pos: position + 0.5 * dt * k2p, vel: velocity + 0.5 * dt * k2v,
                t: time + 0.5 * dt,
                rho: airDensity, windSurface: windSurface, spinVector0: spinVector0
            )
            let k3p = velocity + 0.5 * dt * k2v

            // RK4 stage 4
            let k4v = computeAcceleration(
                pos: position + dt * k3p, vel: velocity + dt * k3v,
                t: time + dt,
                rho: airDensity, windSurface: windSurface, spinVector0: spinVector0
            )
            let k4p = velocity + dt * k3v

            let pSum: SIMD3<Float> = k1p + 2 * k2p + 2 * k3p + k4p
            let vSum: SIMD3<Float> = k1v + 2 * k2v + 2 * k3v + k4v
            let dtSixth: Float = dt / 6.0
            let nextPosition = position + dtSixth * pSum
            let nextVelocity = velocity + dtSixth * vSum

            // Interpolate exact ground intersection
            if nextPosition.y < 0, position.y >= 0 {
                let fraction = position.y / (position.y - nextPosition.y)
                let landPos = position + fraction * (nextPosition - position)
                let landVel = velocity + fraction * (nextVelocity - velocity)
                let landTime = time + fraction * dt
                points.append(landPos)
                velocities.append(landVel)
                times.append(landTime)
                break
            }

            position = nextPosition
            velocity = nextVelocity
            time += dt

            // Sample at regular intervals
            if time >= nextSampleTime {
                points.append(position)
                velocities.append(velocity)
                times.append(time)
                nextSampleTime += sampleInterval
            }
        }

        // If we exited the loop without landing interpolation, add final point
        if let lastPoint = points.last, lastPoint.y < 0, points.count > 1 {
            let lastAbove = points[points.count - 2]
            let lastBelow = lastPoint
            let t = lastAbove.y / (lastAbove.y - lastBelow.y)
            points[points.count - 1] = lastAbove + (lastBelow - lastAbove) * t
        }

        return Trajectory3D(
            points: points,
            velocities: velocities,
            times: times,
            launchConditions: launch,
            environment: environment
        )
    }

    // MARK: - Core Physics

    /// Computes the net acceleration vector acting on the ball at a given state.
    ///
    /// Models 6 physical effects:
    /// 1. Gravity
    /// 2. Reynolds-number-dependent drag (piecewise drag crisis model)
    /// 3. Magnus lift (Bearman & Harvey empirical Cl)
    /// 4. Spin decay (exponential τ=7s)
    /// 5. Wind via relative velocity (aerodynamically correct)
    /// 6. Hellmann atmospheric boundary layer wind gradient
    private func computeAcceleration(
        pos: SIMD3<Float>,
        vel: SIMD3<Float>,
        t: Float,
        rho: Float,
        windSurface: SIMD3<Float>,
        spinVector0: SIMD3<Float>
    ) -> SIMD3<Float> {
        // 1. Wind gradient (Hellmann exponent for open terrain)
        // Wind is weaker near ground, stronger at altitude
        let height = max(pos.y, 0.1)
        let windAtHeight = windSurface * powf(height / 10.0, 0.143)

        // 2. Relative velocity (ball speed through the air mass)
        let vRel = vel - windAtHeight
        let vRelMag = simd_length(vRel)

        // At very low relative speed, only gravity acts
        guard vRelMag > 0.1 else {
            return SIMD3<Float>(0, -gravity, 0)
        }

        // 3. Reynolds-number-dependent drag with drag crisis
        let re = rho * vRelMag * ballDiameter / dynamicViscosity
        let cd = dragCoefficient(reynolds: re)

        // Drag force: opposes relative velocity
        let dragAccel = -0.5 * rho * cd * ballArea * vRelMag * vRel / ballMass

        // 4. Magnus force with spin decay and Bearman & Harvey Cl(S)
        // Use dimple-adjusted density: dimples retain lift more than drag at altitude
        let rhoMagnus = rho + dimpleLiftRetention * (standardAirDensity - rho)
        let spinVector = spinVector0 * expf(-t / spinDecayTau)
        let omegaMag = simd_length(spinVector)
        var magnusAccel = SIMD3<Float>(0, 0, 0)

        if omegaMag > 1.0 {
            let spinParam = omegaMag * ballRadius / vRelMag
            // Bearman & Harvey (1976) empirical lift coefficient
            let cl = 0.385 * powf(spinParam, 0.85)

            let magnusDir = simd_normalize(simd_cross(spinVector, vRel))
            // Guard against NaN from parallel spin/velocity vectors
            if !magnusDir.x.isNaN {
                magnusAccel = 0.5 * rhoMagnus * cl * ballArea * vRelMag * vRelMag * magnusDir / ballMass
            }
        }

        // 5. Gravity
        let gravityAccel = SIMD3<Float>(0, -gravity, 0)

        return dragAccel + magnusAccel + gravityAccel
    }

    /// Calculate flight metrics from a trajectory.
    ///
    /// - Parameters:
    ///   - trajectory: Calculated 3D trajectory
    /// - Returns: Comprehensive flight metrics
    public func calculateFlightMetrics(trajectory: Trajectory3D) -> FlightMetrics {
        let points = trajectory.points
        guard points.count >= 2 else {
            return FlightMetrics.empty
        }

        // Find apex (highest point)
        var apexIndex = 0
        var maxHeight: Float = 0
        for (i, point) in points.enumerated() where point.y > maxHeight {
            maxHeight = point.y
            apexIndex = i
        }

        // Calculate distances (convert to yards)
        let metersToYards: Float = 1.093_61
        let metersToFeet: Float = 3.280_84

        guard let landingPoint = points.last else {
            return FlightMetrics.empty
        }
        let carryDistance = sqrt(landingPoint.x * landingPoint.x + landingPoint.z * landingPoint.z) * metersToYards
        let lateralDeviation = landingPoint.x * metersToYards
        let apexHeight = maxHeight * metersToFeet

        // Time to apex and total flight time
        let timeToApex = trajectory.times[apexIndex]
        let totalFlightTime = trajectory.times.last ?? 0

        // Descent angle at landing
        let descentAngle: Float
        if let lastVelocity = trajectory.velocities.last {
            let horizontalSpeed = sqrt(lastVelocity.x * lastVelocity.x + lastVelocity.z * lastVelocity.z)
            descentAngle = atan2(-lastVelocity.y, horizontalSpeed) * 180 / .pi
        } else {
            descentAngle = 45
        }

        // Landing speed
        let landingSpeed = simd_length(trajectory.velocities.last ?? SIMD3<Float>(0, 0, 0)) * 2.236_94 // m/s to mph

        // Estimate roll based on descent angle and landing speed
        // Steeper descent = less roll, higher speed = more roll
        let rollFactor = max(0, 1 - descentAngle / 60) * (landingSpeed / 50)
        let rollDistance = carryDistance * rollFactor * 0.1 // ~10% of carry max

        let totalDistance = carryDistance + rollDistance

        // Classify shot shape from trajectory
        let shotShape = classifyShotShape(trajectory: trajectory)

        return FlightMetrics(
            carryDistance: carryDistance,
            totalDistance: totalDistance,
            apexHeight: apexHeight,
            timeToApex: timeToApex,
            totalFlightTime: totalFlightTime,
            descentAngle: descentAngle,
            lateralDeviation: lateralDeviation,
            shotShape: shotShape,
            rollDistance: rollDistance,
            landingSpeed: landingSpeed
        )
    }

    /// Estimate launch conditions from detected trajectory points.
    ///
    /// Uses curve fitting to estimate initial velocity, launch angle, and spin.
    ///
    /// - Parameters:
    ///   - detectedPoints: Detected 2D trajectory points (normalized)
    ///   - frameRate: Video frame rate
    ///   - videoSize: Video dimensions for denormalization
    ///   - cameraDistance: Estimated camera distance from ball (meters)
    ///   - clubType: Club used (for spin estimation)
    /// - Returns: Estimated launch conditions
    public func estimateLaunchConditions(
        from detectedPoints: [CGPoint],
        frameRate: Float,
        videoSize: CGSize,
        cameraDistance: Float = 5.0,
        clubType: ClubType = .unknown
    ) -> LaunchConditions {
        guard detectedPoints.count >= 3 else {
            return LaunchConditions.defaultFor(clubType: clubType)
        }

        // Convert normalized points to approximate real-world coordinates
        // Assuming camera is perpendicular to ball flight (down-the-line view)
        let points3D = detectedPoints.enumerated().map { i, p -> SIMD3<Float> in
            // X: lateral position (normalized width -> meters)
            // Y: height (normalized height -> meters)
            // Z: distance toward target (estimated from frame index)
            let x = Float(p.x - 0.5) * cameraDistance * 2 // Assume ~10m visible width
            let y = Float(1 - p.y) * cameraDistance * 1.5 // Assume ~7.5m visible height
            let z = Float(i) / frameRate * 50 // Rough estimate: 50 m/s average speed
            return SIMD3<Float>(x, y, z)
        }

        // Estimate initial velocity from first few points
        guard points3D.count >= 2 else {
            return LaunchConditions.defaultFor(clubType: clubType)
        }

        let dt = 1.0 / frameRate
        let initialVelocity = (points3D[1] - points3D[0]) / dt
        let ballSpeed = simd_length(initialVelocity) * 2.236_94 // m/s to mph

        // Calculate launch angle
        let horizontalSpeed = sqrt(initialVelocity.x * initialVelocity.x + initialVelocity.z * initialVelocity.z)
        let launchAngle = atan2(initialVelocity.y, horizontalSpeed) * 180 / .pi

        // Calculate launch direction
        let launchDirection = atan2(initialVelocity.x, initialVelocity.z) * 180 / .pi

        // Estimate spin from trajectory curvature (rough approximation)
        let spinRate = estimateSpinRate(clubType: clubType, launchAngle: launchAngle)

        // Estimate club head speed from ball speed (using typical smash factors)
        let smashFactor = clubType.typicalSmashFactor
        let clubHeadSpeed = ballSpeed / smashFactor

        return LaunchConditions(
            ballSpeed: max(50, min(200, ballSpeed)), // Clamp to reasonable range
            launchAngle: max(-5, min(60, launchAngle)),
            launchDirection: max(-30, min(30, launchDirection)),
            spinRate: spinRate,
            spinAxis: 0, // Assume pure backspin without more data
            smashFactor: smashFactor,
            clubHeadSpeed: clubHeadSpeed,
            attackAngle: nil,
            clubPath: nil,
            faceAngle: nil,
            dynamicLoft: nil
        )
    }

    // MARK: - Private Methods

    /// Piecewise linear drag coefficient modeling the drag crisis for dimpled golf balls.
    ///
    /// Dimples trip the laminar→turbulent boundary layer transition at much lower
    /// Reynolds numbers than smooth spheres (~Re 80K-120K vs ~180K for smooth).
    /// Post-crisis, Cd stabilizes at ~0.24 across all golf-relevant Re values.
    ///
    /// The old model used smooth-ball crisis timing (Re ~180K), causing drag at
    /// altitude (lower Re) to remain artificially high, producing incorrect
    /// altitude-carry predictions (Denver shorter than sea level).
    ///
    /// Data: Bearman & Harvey (1976) dimpled ball data, Smits & Ogg (2004),
    /// USGA ball aerodynamic studies. Post-crisis Cd ~0.22-0.25 for dimpled balls.
    private func dragCoefficient(reynolds re: Float) -> Float {
        // Pre-crisis laminar regime (very low speed, rarely encountered in golf)
        if re < 60000 { return 0.50 }
        // Dimpled ball transition (begins much earlier than smooth balls)
        if re < 80000 { return 0.50 + (0.40 - 0.50) * (re - 60000) / 20000 }
        if re < 100_000 { return 0.40 + (0.30 - 0.40) * (re - 80000) / 20000 }
        // Crisis completion
        if re < 120_000 { return 0.30 + (0.24 - 0.30) * (re - 100_000) / 20000 }
        // Post-crisis: stable for dimpled balls across all golf-relevant Re
        return 0.24
    }

    /// Classify shot shape from trajectory lateral movement
    private func classifyShotShape(trajectory: Trajectory3D) -> ShotShape {
        guard trajectory.points.count >= 3 else { return .straight }

        let points = trajectory.points

        // Initial direction (first 10% of flight)
        let earlyIndex = max(1, points.count / 10)
        let earlyX = points[earlyIndex].x - points[0].x
        let earlyZ = points[earlyIndex].z - points[0].z
        let launchDirection = atan2(earlyX, earlyZ) * 180 / .pi

        // Final lateral position
        guard let lastPoint = points.last else {
            return .straight
        }
        let finalX = lastPoint.x
        let lateralDeviation = finalX * 1.093_61 // Convert to yards

        // Curve amount (compare early direction to final position)
        let curveAmount = lateralDeviation - launchDirection * abs(lateralDeviation) / 30

        return ShotShape.classify(
            launchDirection: launchDirection,
            lateralDeviation: lateralDeviation,
            curveAmount: curveAmount
        )
    }

    /// Estimate spin rate based on club type and launch angle.
    /// Returns typical backspin RPM for the given club.
    public func estimateSpinRate(clubType: ClubType, launchAngle: Float) -> Float {
        // Typical spin rates by club
        switch clubType {
        case .driver:
            2500

        case .wood3, .wood5:
            3500

        case .hybrid:
            4500

        case .iron3, .iron4, .iron5:
            5500

        case .iron6, .iron7:
            6500

        case .iron8, .iron9:
            7500

        case .pitchingWedge:
            9000

        case .gapWedge, .sandWedge:
            10000

        case .lobWedge:
            11000

        case .putter:
            500

        case .unknown:
            // Estimate from launch angle
            2000 + launchAngle * 200
        }
    }
}

// MARK: - Trajectory3D

/// Complete 3D trajectory with metadata
public struct Trajectory3D: Sendable, Codable {
    /// 3D points in meters (origin = launch position)
    /// X = lateral (positive = right for RH golfer)
    /// Y = vertical (positive = up)
    /// Z = toward target (positive = forward)
    public let points: [SIMD3<Float>]

    /// Velocity at each point (m/s)
    public let velocities: [SIMD3<Float>]

    /// Time at each point (seconds from launch)
    public let times: [Float]

    /// Original launch conditions
    public let launchConditions: LaunchConditions

    /// Environmental conditions used
    public let environment: EnvironmentConditions

    /// Number of trajectory points
    public var count: Int {
        points.count
    }

    /// Landing position
    public var landingPoint: SIMD3<Float>? {
        points.last
    }

    /// Apex (highest) point
    public var apexPoint: SIMD3<Float>? {
        points.max { $0.y < $1.y }
    }

    /// Apex index
    public var apexIndex: Int? {
        points.indices.max { points[$0].y < points[$1].y }
    }

    /// Convert to 2D points for overlay (XZ plane, bird's eye view).
    /// COORDINATE SPACE: Returns world-space meters projected to 2D, NOT normalized. Caller must scale.
    public func toBirdsEyeView() -> [CGPoint] {
        points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.z)) }
    }

    /// Convert to 2D points for overlay (XY plane, side view).
    /// COORDINATE SPACE: Returns world-space meters projected to 2D, NOT normalized. Caller must scale.
    public func toSideView() -> [CGPoint] {
        points.map { CGPoint(x: CGFloat($0.z), y: CGFloat($0.y)) }
    }

    /// Convert to normalized 2D points for video overlay
    /// - Parameters:
    ///   - viewWidth: View width in points
    ///   - viewHeight: View height in points
    ///   - scale: Meters per point (default: auto-calculate)
    public func toNormalizedOverlay(viewWidth: CGFloat, viewHeight: CGFloat) -> [CGPoint] {
        guard !points.isEmpty else { return [] }

        // Find bounds
        let maxZ = points.map(\.z).max() ?? 1
        let maxY = points.map(\.y).max() ?? 1

        // Scale to fit view (side view: Z->X, Y->Y)
        return points.map { point in
            let x = CGFloat(point.z / maxZ) * viewWidth * 0.9 + viewWidth * 0.05
            let y = viewHeight - CGFloat(point.y / maxY) * viewHeight * 0.8 - viewHeight * 0.1
            return CGPoint(x: x, y: y)
        }
    }
}

// MARK: - LaunchConditions Extensions

extension LaunchConditions {
    /// Initial velocity vector in m/s
    public var initialVelocityMPS: SIMD3<Float> {
        let speedMPS = ballSpeed * 0.447_04 // mph to m/s
        let launchRad = launchAngle * .pi / 180
        let directionRad = launchDirection * .pi / 180

        return SIMD3<Float>(
            speedMPS * cos(launchRad) * sin(directionRad), // X: lateral
            speedMPS * sin(launchRad), // Y: vertical
            speedMPS * cos(launchRad) * cos(directionRad) // Z: toward target
        )
    }

    /// Default launch conditions for a given club type
    public static func defaultFor(clubType: ClubType) -> LaunchConditions {
        let (speed, angle, spin) = clubType.typicalLaunchParameters

        return LaunchConditions(
            ballSpeed: speed,
            launchAngle: angle,
            launchDirection: 0,
            spinRate: spin,
            spinAxis: 0,
            smashFactor: clubType.typicalSmashFactor,
            clubHeadSpeed: speed / clubType.typicalSmashFactor,
            attackAngle: nil,
            clubPath: nil,
            faceAngle: nil,
            dynamicLoft: nil
        )
    }
}

// MARK: - ClubType Extensions

extension ClubType {
    /// Typical smash factor for this club
    public var typicalSmashFactor: Float {
        switch self {
        case .driver: 1.48
        case .wood3, .wood5: 1.45
        case .hybrid: 1.40
        case .iron3, .iron4, .iron5: 1.38
        case .iron6, .iron7: 1.35
        case .iron8, .iron9: 1.33
        case .pitchingWedge, .gapWedge: 1.30
        case .sandWedge, .lobWedge: 1.25
        case .putter: 1.0
        case .unknown: 1.40
        }
    }

    /// Typical launch parameters (ball speed mph, launch angle degrees, spin rpm)
    public var typicalLaunchParameters: (Float, Float, Float) {
        switch self {
        case .driver: (160, 12, 2500)
        case .wood3: (150, 14, 3200)
        case .wood5: (145, 16, 3800)
        case .hybrid: (140, 18, 4200)
        case .iron3: (135, 16, 4500)
        case .iron4: (130, 17, 4800)
        case .iron5: (125, 18, 5200)
        case .iron6: (120, 20, 6000)
        case .iron7: (115, 22, 6800)
        case .iron8: (110, 25, 7500)
        case .iron9: (105, 28, 8200)
        case .pitchingWedge: (100, 32, 9000)
        case .gapWedge: (95, 35, 9500)
        case .sandWedge: (88, 38, 10000)
        case .lobWedge: (80, 42, 10500)
        case .putter: (15, 3, 200)
        case .unknown: (130, 18, 5000)
        }
    }
}

// MARK: - FlightMetrics Extensions

extension FlightMetrics {
    /// Empty metrics for error cases
    public static let empty = FlightMetrics(
        carryDistance: 0,
        totalDistance: 0,
        apexHeight: 0,
        timeToApex: 0,
        totalFlightTime: 0,
        descentAngle: 0,
        lateralDeviation: 0,
        shotShape: .straight,
        rollDistance: 0,
        landingSpeed: 0
    )
}

// MARK: - Factory Extension

extension TrajectoryPhysicsEngine {
    /// Default physics engine
    public static var `default`: TrajectoryPhysicsEngine {
        TrajectoryPhysicsEngine()
    }

    /// High-precision physics engine (slower but more accurate)
    public static var highPrecision: TrajectoryPhysicsEngine {
        TrajectoryPhysicsEngine(timeStep: 0.0001, maxFlightTime: 15.0)
    }

    /// Fast physics engine (for real-time preview)
    public static var fast: TrajectoryPhysicsEngine {
        TrajectoryPhysicsEngine(timeStep: 0.01, maxFlightTime: 8.0)
    }
}
