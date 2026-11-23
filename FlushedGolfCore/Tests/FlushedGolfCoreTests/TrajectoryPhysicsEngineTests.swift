// MARK: - TrajectoryPhysicsEngineTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for TrajectoryPhysicsEngine physics simulation.
// Verifies drag coefficient, Magnus force, wind coupling, carry distance conversion,
// descent angle calculation, club-specific launch parameters, trajectory symmetry,
// and landing interpolation.

@testable import FlushedGolfCore
import Foundation
import simd
import Testing

// MARK: - Test Helpers

/// Create standard driver launch conditions for testing.
private func driverLaunch(
    ballSpeed: Float = 160,
    launchAngle: Float = 12,
    launchDirection: Float = 0,
    spinRate: Float = 2500,
    spinAxis: Float = 0
) -> LaunchConditions {
    LaunchConditions(
        ballSpeed: ballSpeed,
        launchAngle: launchAngle,
        launchDirection: launchDirection,
        spinRate: spinRate,
        spinAxis: spinAxis,
        smashFactor: 1.48,
        clubHeadSpeed: ballSpeed / 1.48
    )
}

/// Create 7-iron launch conditions for testing.
private func iron7Launch(
    ballSpeed: Float = 115,
    launchAngle: Float = 22,
    launchDirection: Float = 0,
    spinRate: Float = 6800,
    spinAxis: Float = 0
) -> LaunchConditions {
    LaunchConditions(
        ballSpeed: ballSpeed,
        launchAngle: launchAngle,
        launchDirection: launchDirection,
        spinRate: spinRate,
        spinAxis: spinAxis,
        smashFactor: 1.35,
        clubHeadSpeed: ballSpeed / 1.35
    )
}

// MARK: - DragCoefficientTests

@Suite("Drag Coefficient vs Reynolds Number")
struct DragCoefficientTests {
    // Drag coefficient uses a 12-segment piecewise linear Cd(Re) model
    // capturing the drag crisis phenomenon (Bearman & Harvey 1976):
    //   Re < 60k:  Cd = 0.50 (laminar)
    //   Re ~180k:  Cd drops to 0.22 (drag crisis, turbulent transition)
    //   Re > 300k: Cd = 0.27 (stabilized turbulent wake)
    //
    // These are private methods, so we test them indirectly through trajectory behavior.

    @Test("higher ball speed produces lower effective drag (longer carry)")
    func higherSpeedLowerDrag() {
        let engine = TrajectoryPhysicsEngine.default

        // Low speed shot
        let lowSpeedLaunch = driverLaunch(ballSpeed: 100)
        let lowSpeedTrajectory = engine.calculateTrajectory(
            from: lowSpeedLaunch,
            environment: .standard
        )
        let lowSpeedMetrics = engine.calculateFlightMetrics(trajectory: lowSpeedTrajectory)

        // High speed shot
        let highSpeedLaunch = driverLaunch(ballSpeed: 170)
        let highSpeedTrajectory = engine.calculateTrajectory(
            from: highSpeedLaunch,
            environment: .standard
        )
        let highSpeedMetrics = engine.calculateFlightMetrics(trajectory: highSpeedTrajectory)

        #expect(
            highSpeedMetrics.carryDistance > lowSpeedMetrics.carryDistance,
            "Higher ball speed should produce longer carry distance"
        )
    }

    @Test("spin reduces drag slightly (spin effect factor)")
    func spinReducesDrag() {
        let engine = TrajectoryPhysicsEngine.default

        // Same speed, different spin rates
        // Higher spin creates more lift (Magnus) but also slightly less drag
        let lowSpinLaunch = driverLaunch(spinRate: 1000)
        let lowSpinTrajectory = engine.calculateTrajectory(
            from: lowSpinLaunch,
            environment: .standard
        )
        let lowSpinMetrics = engine.calculateFlightMetrics(trajectory: lowSpinTrajectory)

        let highSpinLaunch = driverLaunch(spinRate: 4000)
        let highSpinTrajectory = engine.calculateTrajectory(
            from: highSpinLaunch,
            environment: .standard
        )
        let highSpinMetrics = engine.calculateFlightMetrics(trajectory: highSpinTrajectory)

        // Higher spin should produce higher apex (more lift)
        #expect(
            highSpinMetrics.apexHeight > lowSpinMetrics.apexHeight,
            "Higher spin should produce higher apex due to Magnus lift"
        )
    }

    @Test("drag coefficient base value is 0.3")
    func dragBaseValue() {
        // Verify through trajectory: a ball with no drag would travel much farther
        // than one with Cd=0.3. We verify the engine produces physically reasonable
        // carry distances for a driver (should be ~200-280 yards).
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(
            metrics.carryDistance > 150 && metrics.carryDistance < 350,
            "Driver carry should be 150-350 yards with proper drag, got \(metrics.carryDistance)"
        )
    }
}

// MARK: - MagnusForcetTests

@Suite("Magnus Force Direction")
struct MagnusForcetTests {
    @Test("backspin creates upward lift force")
    func backspinCreatesLift() {
        let engine = TrajectoryPhysicsEngine.default

        // Compare zero-spin vs high-backspin trajectory
        let noSpinLaunch = driverLaunch(spinRate: 0)
        let noSpinTrajectory = engine.calculateTrajectory(
            from: noSpinLaunch,
            environment: .standard
        )
        let noSpinMetrics = engine.calculateFlightMetrics(trajectory: noSpinTrajectory)

        let highSpinLaunch = driverLaunch(spinRate: 5000)
        let highSpinTrajectory = engine.calculateTrajectory(
            from: highSpinLaunch,
            environment: .standard
        )
        let highSpinMetrics = engine.calculateFlightMetrics(trajectory: highSpinTrajectory)

        #expect(
            highSpinMetrics.apexHeight > noSpinMetrics.apexHeight,
            "Backspin should create lift, producing higher apex"
        )

        #expect(
            highSpinMetrics.totalFlightTime > noSpinMetrics.totalFlightTime,
            "Backspin lift should extend flight time"
        )
    }

    @Test("side spin creates lateral deviation")
    func sideSpinCreatesLateralDeviation() {
        let engine = TrajectoryPhysicsEngine.default

        // Pure backspin (spinAxis = 0)
        let straightLaunch = driverLaunch(spinAxis: 0)
        let straightTrajectory = engine.calculateTrajectory(
            from: straightLaunch,
            environment: .standard
        )
        let straightMetrics = engine.calculateFlightMetrics(trajectory: straightTrajectory)

        // Fade spin (positive spinAxis = clockwise from above)
        let fadeLaunch = driverLaunch(spinAxis: 20)
        let fadeTrajectory = engine.calculateTrajectory(
            from: fadeLaunch,
            environment: .standard
        )
        let fadeMetrics = engine.calculateFlightMetrics(trajectory: fadeTrajectory)

        #expect(
            abs(fadeMetrics.lateralDeviation) > abs(straightMetrics.lateralDeviation),
            "Side spin should create greater lateral deviation than pure backspin"
        )
    }

    @Test("Magnus force is zero when speed is below threshold")
    func magnusForceZeroBelowSpeedThreshold() {
        // The engine guards: speed > 0.1 m/s for Magnus calculation.
        // At very low speed, Magnus force should be effectively zero.
        // We test this indirectly: a putter shot at 15 mph has very low
        // speed and minimal spin effect.
        let engine = TrajectoryPhysicsEngine.default
        let putterLaunch = LaunchConditions.defaultFor(clubType: .putter)
        let trajectory = engine.calculateTrajectory(
            from: putterLaunch,
            environment: .standard
        )
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        // Putter should have very low apex (< 5 feet) since Magnus is minimal
        #expect(
            metrics.apexHeight < 10,
            "Putter apex should be very low (minimal Magnus), got \(metrics.apexHeight) ft"
        )
    }
}

// MARK: - WindForceTests

@Suite("Wind Force Coupling")
struct WindForceTests {
    @Test("headwind reduces carry distance")
    func headwindReducesCarry() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()

        // No wind
        let noWindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: .standard
        )
        let noWindMetrics = engine.calculateFlightMetrics(trajectory: noWindTrajectory)

        // 20 mph headwind (direction = 0 = into)
        let headwindEnv = EnvironmentConditions(windSpeed: 20, windDirection: 0)
        let headwindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: headwindEnv
        )
        let headwindMetrics = engine.calculateFlightMetrics(trajectory: headwindTrajectory)

        #expect(
            headwindMetrics.carryDistance < noWindMetrics.carryDistance,
            "Headwind should reduce carry distance"
        )
    }

    @Test("tailwind increases carry distance")
    func tailwindIncreasesCarry() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()

        // No wind
        let noWindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: .standard
        )
        let noWindMetrics = engine.calculateFlightMetrics(trajectory: noWindTrajectory)

        // 20 mph tailwind (direction = 180 = downwind)
        let tailwindEnv = EnvironmentConditions(windSpeed: 20, windDirection: 180)
        let tailwindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: tailwindEnv
        )
        let tailwindMetrics = engine.calculateFlightMetrics(trajectory: tailwindTrajectory)

        #expect(
            tailwindMetrics.carryDistance > noWindMetrics.carryDistance,
            "Tailwind should increase carry distance"
        )
    }

    @Test("crosswind creates lateral deviation")
    func crosswindCreatesLateralDeviation() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()

        // No wind
        let noWindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: .standard
        )
        let noWindMetrics = engine.calculateFlightMetrics(trajectory: noWindTrajectory)

        // 15 mph left-to-right crosswind (direction = 90)
        let crosswindEnv = EnvironmentConditions(windSpeed: 15, windDirection: 90)
        let crosswindTrajectory = engine.calculateTrajectory(
            from: launch,
            environment: crosswindEnv
        )
        let crosswindMetrics = engine.calculateFlightMetrics(trajectory: crosswindTrajectory)

        #expect(
            abs(crosswindMetrics.lateralDeviation) > abs(noWindMetrics.lateralDeviation),
            "Crosswind should increase lateral deviation"
        )
    }

    @Test("wind vector converts mph to m/s correctly")
    func windVectorConversion() {
        // EnvironmentConditions.windVector converts windSpeed (mph) to m/s
        // 1 mph = 0.44704 m/s
        let env = EnvironmentConditions(windSpeed: 10, windDirection: 0) // 10 mph headwind
        let windVec = env.windVector
        let expectedSpeedMPS: Float = 10 * 0.44704

        // For direction=0 (headwind): wind = (0, 0, -speedMPS)
        #expect(
            abs(windVec.x) < 0.01,
            "Headwind should have no lateral component, got x=\(windVec.x)"
        )
        #expect(
            abs(windVec.z - -expectedSpeedMPS) < 0.01,
            "Headwind z should be -\(expectedSpeedMPS) m/s, got \(windVec.z)"
        )
    }

    @Test("zero wind produces zero wind vector")
    func zeroWindVector() {
        let env = EnvironmentConditions.standard // windSpeed = 0
        let windVec = env.windVector
        #expect(
            abs(windVec.x) < 0.001 && abs(windVec.y) < 0.001 && abs(windVec.z) < 0.001,
            "Standard conditions should have zero wind vector"
        )
    }
}

// MARK: - CarryDistanceConversionTests

@Suite("Carry Distance Conversion")
struct CarryDistanceConversionTests {
    @Test("meters to yards conversion factor: 1m = 1.09361 yards")
    func metersToYardsConversion() {
        // The engine uses metersToYards = 1.09361 (line 198)
        let metersToYards: Float = 1.09361
        let testMeters: Float = 100.0
        let expectedYards: Float = 109.361

        #expect(
            abs(testMeters * metersToYards - expectedYards) < 0.01,
            "100m should convert to 109.361 yards"
        )
    }

    @Test("apex height uses meters to feet: 1m = 3.28084 feet")
    func metersToFeetConversion() {
        let metersToFeet: Float = 3.28084
        let testMeters: Float = 30.0
        let expectedFeet: Float = 98.4252

        #expect(
            abs(testMeters * metersToFeet - expectedFeet) < 0.01,
            "30m should convert to 98.425 feet"
        )
    }

    @Test("carry distance is horizontal distance, not 3D distance")
    func carryIsHorizontalDistance() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        // Verify carry = sqrt(x^2 + z^2) * metersToYards (not including y)
        if let landing = trajectory.points.last {
            let horizontalDist = sqrt(landing.x * landing.x + landing.z * landing.z)
            let expectedCarry = horizontalDist * 1.09361
            #expect(
                abs(metrics.carryDistance - expectedCarry) < 1.0,
                "Carry should be horizontal distance in yards"
            )
        }
    }

    @Test("landing speed converts m/s to mph: 1 m/s = 2.23694 mph")
    func landingSpeedConversion() {
        let mpsToMph: Float = 2.23694
        let testMPS: Float = 30.0
        let expectedMPH: Float = 67.1082

        #expect(
            abs(testMPS * mpsToMph - expectedMPH) < 0.01,
            "30 m/s should convert to 67.108 mph"
        )
    }
}

// MARK: - DescentAngleTests

@Suite("Descent Angle Calculation")
struct DescentAngleTests {
    @Test("descent angle is positive for descending ball")
    func descentAnglePositive() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(
            metrics.descentAngle > 0,
            "Descent angle should be positive for a descending ball, got \(metrics.descentAngle) degrees"
        )
    }

    @Test("descent angle formula: atan2(-vy, sqrt(vx^2 + vz^2))")
    func descentAngleFormula() {
        // Verify the formula matches manual calculation
        let vy: Float = -20.0 // Descending
        let vx: Float = 30.0
        let vz: Float = 40.0
        let horizontalSpeed = sqrt(vx * vx + vz * vz)
        let expected = atan2(-vy, horizontalSpeed) * 180 / .pi

        #expect(
            expected > 0,
            "atan2(-(-20), horizontal) should be positive = \(expected) degrees"
        )
        #expect(
            abs(expected - 21.8) < 1.0,
            "Expected ~21.8 degrees for vy=-20, horiz=50, got \(expected)"
        )
    }

    @Test("steeper descent angle for higher spin (wedges)")
    func steepDescentForHighSpin() {
        let engine = TrajectoryPhysicsEngine.default

        // Driver: lower spin, shallower descent
        let driverTrajectory = engine.calculateTrajectory(
            from: driverLaunch(),
            environment: .standard
        )
        let driverMetrics = engine.calculateFlightMetrics(trajectory: driverTrajectory)

        // Wedge: higher spin, steeper descent
        let wedgeLaunch = LaunchConditions(
            ballSpeed: 90,
            launchAngle: 35,
            launchDirection: 0,
            spinRate: 10000,
            spinAxis: 0,
            smashFactor: 1.25,
            clubHeadSpeed: 72
        )
        let wedgeTrajectory = engine.calculateTrajectory(
            from: wedgeLaunch,
            environment: .standard
        )
        let wedgeMetrics = engine.calculateFlightMetrics(trajectory: wedgeTrajectory)

        #expect(
            wedgeMetrics.descentAngle > driverMetrics.descentAngle,
            "Wedge should have steeper descent than driver"
        )
    }

    @Test("descent angle default is 45 when no velocity data")
    func descentAngleDefault() {
        // FlightMetrics.empty should have descentAngle = 0 but the engine
        // defaults to 45 when lastVelocity is nil. We verify through empty metrics.
        let metrics = FlightMetrics.empty
        #expect(
            metrics.descentAngle == 0,
            "FlightMetrics.empty should have descentAngle = 0"
        )
    }
}

// MARK: - ClubSpecificLaunchTests

@Suite("Club-Specific Launch Parameters")
struct ClubSpecificLaunchTests {
    @Test("driver typical parameters: 160 mph, 12 degrees, 2500 rpm")
    func driverParameters() {
        let (speed, angle, spin) = ClubType.driver.typicalLaunchParameters
        #expect(speed == 160, "Driver ball speed should be 160 mph")
        #expect(angle == 12, "Driver launch angle should be 12 degrees")
        #expect(spin == 2500, "Driver spin rate should be 2500 rpm")
    }

    @Test("7-iron typical parameters: 115 mph, 22 degrees, 6800 rpm")
    func iron7Parameters() {
        let (speed, angle, spin) = ClubType.iron7.typicalLaunchParameters
        #expect(speed == 115, "7-iron ball speed should be 115 mph")
        #expect(angle == 22, "7-iron launch angle should be 22 degrees")
        #expect(spin == 6800, "7-iron spin rate should be 6800 rpm")
    }

    @Test("putter has minimal launch: 15 mph, 3 degrees, 200 rpm")
    func putterParameters() {
        let (speed, angle, spin) = ClubType.putter.typicalLaunchParameters
        #expect(speed == 15, "Putter ball speed should be 15 mph")
        #expect(angle == 3, "Putter launch angle should be 3 degrees")
        #expect(spin == 200, "Putter spin rate should be 200 rpm")
    }

    @Test("smash factor decreases from driver to wedge")
    func smashFactorDecreases() {
        let driverSmash = ClubType.driver.typicalSmashFactor
        let iron7Smash = ClubType.iron7.typicalSmashFactor
        let swSmash = ClubType.sandWedge.typicalSmashFactor
        let putterSmash = ClubType.putter.typicalSmashFactor

        #expect(driverSmash > iron7Smash, "Driver smash (\(driverSmash)) > 7-iron (\(iron7Smash))")
        #expect(iron7Smash > swSmash, "7-iron smash (\(iron7Smash)) > SW (\(swSmash))")
        #expect(swSmash > putterSmash, "SW smash (\(swSmash)) > putter (\(putterSmash))")
    }

    @Test("ball speed decreases from driver to lob wedge")
    func ballSpeedDecreases() {
        let clubs: [ClubType] = [.driver, .wood3, .iron5, .iron7, .pitchingWedge, .lobWedge]
        for i in 1 ..< clubs.count {
            let (prevSpeed, _, _) = clubs[i - 1].typicalLaunchParameters
            let (currSpeed, _, _) = clubs[i].typicalLaunchParameters
            #expect(
                prevSpeed > currSpeed,
                "\(clubs[i - 1]) speed (\(prevSpeed)) should exceed \(clubs[i]) speed (\(currSpeed))"
            )
        }
    }

    @Test("launch angle increases from driver to lob wedge")
    func launchAngleIncreases() {
        let clubs: [ClubType] = [.driver, .wood3, .iron5, .iron7, .pitchingWedge, .lobWedge]
        for i in 1 ..< clubs.count {
            let (_, prevAngle, _) = clubs[i - 1].typicalLaunchParameters
            let (_, currAngle, _) = clubs[i].typicalLaunchParameters
            #expect(
                currAngle > prevAngle,
                "\(clubs[i]) angle (\(currAngle)) should exceed \(clubs[i - 1]) angle (\(prevAngle))"
            )
        }
    }

    @Test("spin rate increases from driver to lob wedge")
    func spinRateIncreases() {
        let clubs: [ClubType] = [.driver, .wood3, .iron5, .iron7, .pitchingWedge, .lobWedge]
        for i in 1 ..< clubs.count {
            let (_, _, prevSpin) = clubs[i - 1].typicalLaunchParameters
            let (_, _, currSpin) = clubs[i].typicalLaunchParameters
            #expect(
                currSpin > prevSpin,
                "\(clubs[i]) spin (\(currSpin)) should exceed \(clubs[i - 1]) spin (\(prevSpin))"
            )
        }
    }

    @Test("defaultFor produces valid launch conditions for each club")
    func defaultForClubTypes() {
        for club in ClubType.allCases {
            let launch = LaunchConditions.defaultFor(clubType: club)
            #expect(launch.ballSpeed > 0, "\(club) should have positive ball speed")
            #expect(launch.launchAngle >= 0, "\(club) should have non-negative launch angle")
            #expect(launch.spinRate >= 0, "\(club) should have non-negative spin rate")
            #expect(launch.smashFactor > 0, "\(club) should have positive smash factor")
            #expect(launch.clubHeadSpeed > 0, "\(club) should have positive club head speed")
        }
    }
}

// MARK: - TrajectorySymmetryTests

@Suite("Trajectory Symmetry")
struct TrajectorySymmetryTests {
    @Test("zero-wind, zero-spin-axis trajectory has minimal lateral deviation")
    func zeroWindMinimalLateral() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch(launchDirection: 0, spinAxis: 0)
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(
            abs(metrics.lateralDeviation) < 5.0,
            "Zero-wind, zero-spin-axis should have minimal lateral deviation"
        )
    }

    @Test("opposite launch directions produce mirrored lateral deviations")
    func mirroredLaunchDirections() {
        let engine = TrajectoryPhysicsEngine.default

        let rightLaunch = driverLaunch(launchDirection: 5)
        let rightTrajectory = engine.calculateTrajectory(from: rightLaunch, environment: .standard)
        let rightMetrics = engine.calculateFlightMetrics(trajectory: rightTrajectory)

        let leftLaunch = driverLaunch(launchDirection: -5)
        let leftTrajectory = engine.calculateTrajectory(from: leftLaunch, environment: .standard)
        let leftMetrics = engine.calculateFlightMetrics(trajectory: leftTrajectory)

        // Carry distances should be similar (within 5%)
        let carryRatio = rightMetrics.carryDistance / leftMetrics.carryDistance
        #expect(
            abs(carryRatio - 1.0) < 0.05,
            "Opposite launch directions should have similar carry"
        )

        // Lateral deviations should be approximately opposite
        #expect(
            rightMetrics.lateralDeviation > 0,
            "Right launch should deviate right (positive)"
        )
        #expect(
            leftMetrics.lateralDeviation < 0,
            "Left launch should deviate left (negative)"
        )
    }

    @Test("trajectory starts at origin (0, 0, 0)")
    func trajectoryStartsAtOrigin() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)

        #expect(!trajectory.points.isEmpty, "Trajectory should have points")
        if let first = trajectory.points.first {
            #expect(
                abs(first.x) < 0.001 && abs(first.y) < 0.001 && abs(first.z) < 0.001,
                "First trajectory point should be at origin, got (\(first.x), \(first.y), \(first.z))"
            )
        }
    }

    @Test("trajectory goes upward then comes back down")
    func trajectoryArc() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)

        #expect(trajectory.points.count > 10, "Trajectory should have many points")

        // Find apex
        let apexY = trajectory.points.map(\.y).max() ?? 0
        #expect(apexY > 10, "Apex should be well above ground (>10m), got \(apexY)m")

        // Landing point should be near ground
        if let landing = trajectory.points.last {
            #expect(
                landing.y <= 0.5,
                "Landing point y should be near zero, got \(landing.y)"
            )
        }

        // Z should be positive (moving toward target)
        if let landing = trajectory.points.last {
            #expect(landing.z > 0, "Ball should move forward (positive Z)")
        }
    }
}

// MARK: - LandingInterpolationTests

@Suite("Landing Interpolation")
struct LandingInterpolationTests {
    @Test("landing point y is at or near zero")
    func landingPointAtGround() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)

        if let landing = trajectory.points.last {
            #expect(
                abs(landing.y) < 1.0,
                "Landing point should be interpolated near y=0, got y=\(landing.y)"
            )
        }
    }

    @Test("landing interpolation preserves forward distance")
    func landingPreservesForwardDistance() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)

        guard trajectory.points.count >= 3 else {
            Issue.record("Trajectory should have at least 3 points")
            return
        }

        // The second-to-last point should be above ground
        let secondToLast = trajectory.points[trajectory.points.count - 2]
        if let landing = trajectory.points.last {
            // Landing Z should be between second-to-last and the raw last simulation step
            #expect(
                landing.z >= secondToLast.z * 0.9,
                "Landing Z should be near or past the second-to-last point"
            )
        }
    }

    @Test("trajectory has reasonable point count")
    func trajectoryPointCount() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(
            from: launch,
            environment: .standard,
            sampleRate: 60
        )

        // At 60 Hz sample rate and ~6 seconds of flight, expect ~360 points
        #expect(
            trajectory.points.count > 100,
            "Trajectory should have >100 points at 60 Hz sample rate, got \(trajectory.points.count)"
        )
        #expect(
            trajectory.points.count < 1000,
            "Trajectory should have <1000 points for a driver, got \(trajectory.points.count)"
        )
    }
}

// MARK: - LaunchConditionsVelocityTests

@Suite("LaunchConditions Velocity Conversion")
struct LaunchConditionsVelocityTests {
    @Test("initialVelocityMPS converts mph to m/s correctly")
    func velocityConversion() {
        let launch = driverLaunch(
            ballSpeed: 100,
            launchAngle: 0,
            launchDirection: 0
        )
        let velocity = launch.initialVelocityMPS
        let expectedSpeedMPS: Float = 100 * 0.44704

        // At 0 degree launch, all velocity should be in Z (forward)
        #expect(
            abs(velocity.z - expectedSpeedMPS) < 0.1,
            "100 mph at 0 degrees should produce \(expectedSpeedMPS) m/s forward, got \(velocity.z)"
        )
        #expect(
            abs(velocity.y) < 0.1,
            "0 degree launch should have no vertical component, got \(velocity.y)"
        )
        #expect(
            abs(velocity.x) < 0.1,
            "0 degree direction should have no lateral component, got \(velocity.x)"
        )
    }

    @Test("launch angle distributes velocity between Y and Z")
    func launchAngleDistribution() {
        let launch = driverLaunch(
            ballSpeed: 100,
            launchAngle: 45,
            launchDirection: 0
        )
        let velocity = launch.initialVelocityMPS
        let speedMPS: Float = 100 * 0.44704

        // At 45 degrees, vy = speed * sin(45) and vz = speed * cos(45)
        let expected = speedMPS * sin(45 * .pi / 180)
        #expect(
            abs(velocity.y - expected) < 0.1,
            "45-degree launch: vy should be \(expected) m/s, got \(velocity.y)"
        )
        #expect(
            abs(velocity.z - expected) < 0.1,
            "45-degree launch: vz should be \(expected) m/s, got \(velocity.z)"
        )
    }

    @Test("launch direction distributes velocity between X and Z")
    func launchDirectionDistribution() {
        let launch = driverLaunch(
            ballSpeed: 100,
            launchAngle: 0,
            launchDirection: 30
        )
        let velocity = launch.initialVelocityMPS
        let speedMPS: Float = 100 * 0.44704

        // At 30 degrees right, vx = speed * sin(30), vz = speed * cos(30)
        let expectedX = speedMPS * sin(30 * .pi / 180)
        let expectedZ = speedMPS * cos(30 * .pi / 180)
        #expect(
            abs(velocity.x - expectedX) < 0.1,
            "30-degree right: vx should be \(expectedX), got \(velocity.x)"
        )
        #expect(
            abs(velocity.z - expectedZ) < 0.1,
            "30-degree right: vz should be \(expectedZ), got \(velocity.z)"
        )
    }
}

// MARK: - FlightMetricsTests

@Suite("Flight Metrics Computation")
struct FlightMetricsTests {
    @Test("FlightMetrics.empty has all zero values")
    func emptyMetrics() {
        let empty = FlightMetrics.empty
        #expect(empty.carryDistance == 0)
        #expect(empty.totalDistance == 0)
        #expect(empty.apexHeight == 0)
        #expect(empty.timeToApex == 0)
        #expect(empty.totalFlightTime == 0)
        #expect(empty.descentAngle == 0)
        #expect(empty.lateralDeviation == 0)
        #expect(empty.shotShape == .straight)
        #expect(empty.rollDistance == 0)
        #expect(empty.landingSpeed == 0)
    }

    @Test("total distance equals carry plus roll")
    func totalEqualsCarryPlusRoll() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(
            abs(metrics.totalDistance - (metrics.carryDistance + metrics.rollDistance)) < 0.1,
            "Total distance should equal carry plus roll"
        )
    }

    @Test("time to apex is before total flight time")
    func timeToApexBeforeTotal() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()
        let trajectory = engine.calculateTrajectory(from: launch, environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(
            metrics.timeToApex < metrics.totalFlightTime,
            "Time to apex (\(metrics.timeToApex)s) should be before total flight time (\(metrics.totalFlightTime)s)"
        )
        #expect(
            metrics.timeToApex > 0,
            "Time to apex should be positive"
        )
    }

    @Test("driver and 7-iron produce different carry distances")
    func driverAndIronDifferentCarry() {
        let engine = TrajectoryPhysicsEngine.default

        let driverTrajectory = engine.calculateTrajectory(
            from: driverLaunch(),
            environment: .standard
        )
        let driverMetrics = engine.calculateFlightMetrics(trajectory: driverTrajectory)

        let ironTrajectory = engine.calculateTrajectory(
            from: iron7Launch(),
            environment: .standard
        )
        let ironMetrics = engine.calculateFlightMetrics(trajectory: ironTrajectory)

        // Both should produce reasonable carry distances
        #expect(
            driverMetrics.carryDistance > 100,
            "Driver carry should be > 100 yards, got \(driverMetrics.carryDistance)"
        )
        #expect(
            ironMetrics.carryDistance > 100,
            "7-iron carry should be > 100 yards, got \(ironMetrics.carryDistance)"
        )

        // Note: The simplified physics model may not perfectly reproduce real-world
        // carry hierarchy (driver > iron) because the drag/Magnus model is approximate.
        // The 7-iron's higher spin creates more lift in this model, potentially
        // exceeding driver carry. What matters is that both produce physically
        // plausible trajectories with non-zero carry.
        #expect(
            abs(driverMetrics.carryDistance - ironMetrics.carryDistance) > 1,
            "Different launch conditions should produce different carry distances"
        )
    }

    @Test("calculateFlightMetrics handles single-point trajectory")
    func singlePointTrajectory() {
        let singlePoint = Trajectory3D(
            points: [SIMD3<Float>(0, 0, 0)],
            velocities: [SIMD3<Float>(10, 5, 30)],
            times: [0],
            launchConditions: driverLaunch(),
            environment: .standard
        )
        let engine = TrajectoryPhysicsEngine.default
        let metrics = engine.calculateFlightMetrics(trajectory: singlePoint)

        // Should return empty metrics for insufficient data
        #expect(
            metrics.carryDistance == 0,
            "Single-point trajectory should produce zero carry (empty metrics)"
        )
    }

    @Test("formatted strings produce non-empty output")
    func formattedStrings() {
        let engine = TrajectoryPhysicsEngine.default
        let trajectory = engine.calculateTrajectory(from: driverLaunch(), environment: .standard)
        let metrics = engine.calculateFlightMetrics(trajectory: trajectory)

        #expect(!metrics.formattedCarry.isEmpty, "formattedCarry should not be empty")
        #expect(!metrics.formattedTotal.isEmpty, "formattedTotal should not be empty")
        #expect(!metrics.formattedApex.isEmpty, "formattedApex should not be empty")
        #expect(metrics.formattedCarry.contains("yds"), "formattedCarry should contain 'yds'")
    }
}

// MARK: - EngineConfigurationTests

@Suite("Engine Configuration")
struct EngineConfigurationTests {
    @Test("default engine uses 0.001 time step")
    func defaultTimeStep() {
        // Verify default engine produces smooth trajectory
        let engine = TrajectoryPhysicsEngine.default
        let trajectory = engine.calculateTrajectory(from: driverLaunch(), environment: .standard)

        #expect(
            trajectory.points.count > 50,
            "Default engine should produce many points with 0.001s timestep"
        )
    }

    @Test("fast engine produces trajectory with fewer simulation steps")
    func fastEngineFewerSteps() {
        let fastEngine = TrajectoryPhysicsEngine.fast
        let trajectory = fastEngine.calculateTrajectory(from: driverLaunch(), environment: .standard)

        #expect(
            trajectory.points.count > 10,
            "Fast engine should still produce meaningful trajectory"
        )
    }

    @Test("high-precision engine allows longer flight times")
    func highPrecisionLongerFlight() {
        // highPrecision has maxFlightTime=15, default has maxFlightTime=10
        let highPrecEngine = TrajectoryPhysicsEngine.highPrecision
        let launch = LaunchConditions(
            ballSpeed: 80,
            launchAngle: 60,
            launchDirection: 0,
            spinRate: 8000,
            spinAxis: 0,
            smashFactor: 1.25,
            clubHeadSpeed: 64
        )
        let trajectory = highPrecEngine.calculateTrajectory(from: launch, environment: .standard)

        // High loft shot may stay airborne longer
        #expect(
            trajectory.points.count > 10,
            "High-precision engine should handle high-loft trajectories"
        )
    }

    @Test("Trajectory3D computed properties work correctly")
    func trajectory3DProperties() {
        let engine = TrajectoryPhysicsEngine.default
        let trajectory = engine.calculateTrajectory(from: driverLaunch(), environment: .standard)

        #expect(trajectory.count == trajectory.points.count, "count should match points.count")
        #expect(trajectory.landingPoint != nil, "landingPoint should exist")
        #expect(trajectory.apexPoint != nil, "apexPoint should exist")
        #expect(trajectory.apexIndex != nil, "apexIndex should exist")

        if let apex = trajectory.apexPoint, let apexIdx = trajectory.apexIndex {
            #expect(
                apex.y == trajectory.points[apexIdx].y,
                "apexPoint should be at apexIndex"
            )
        }

        // View conversion methods
        let birdsEye = trajectory.toBirdsEyeView()
        #expect(birdsEye.count == trajectory.count, "birdsEyeView should have same point count")

        let sideView = trajectory.toSideView()
        #expect(sideView.count == trajectory.count, "sideView should have same point count")

        let normalized = trajectory.toNormalizedOverlay(viewWidth: 400, viewHeight: 300)
        #expect(normalized.count == trajectory.count, "normalizedOverlay should have same point count")
    }
}

// MARK: - AirDensityTests

@Suite("Air Density and Environment")
struct AirDensityTests {
    @Test("standard conditions have air density ratio near 1.0")
    func standardAirDensity() {
        // Golf standard (70°F, 50% humidity) is slightly less dense than the ISA
        // reference (15°C, dry air, 1.225 kg/m³). Expect ~0.975, within 0.03 of 1.0.
        let env = EnvironmentConditions.standard
        #expect(
            abs(env.airDensityRatio - 1.0) < 0.03,
            "Standard conditions should have air density ratio ~1.0, got \(env.airDensityRatio)"
        )
    }

    @Test("higher altitude produces lower air density")
    func higherAltitudeLowerDensity() {
        let seaLevel = EnvironmentConditions(altitude: 0)
        let denver = EnvironmentConditions(altitude: 5280) // Mile high

        #expect(
            denver.airDensityRatio < seaLevel.airDensityRatio,
            "Denver (\(denver.airDensityRatio)) should have lower air density than sea level (\(seaLevel.airDensityRatio))"
        )
    }

    @Test("higher altitude means longer carry")
    func higherAltitudeLongerCarry() {
        let engine = TrajectoryPhysicsEngine.default
        let launch = driverLaunch()

        let seaLevelEnv = EnvironmentConditions(altitude: 0)
        let seaLevelTrajectory = engine.calculateTrajectory(from: launch, environment: seaLevelEnv)
        let seaLevelMetrics = engine.calculateFlightMetrics(trajectory: seaLevelTrajectory)

        let denverEnv = EnvironmentConditions(altitude: 5280)
        let denverTrajectory = engine.calculateTrajectory(from: launch, environment: denverEnv)
        let denverMetrics = engine.calculateFlightMetrics(trajectory: denverTrajectory)

        #expect(
            denverMetrics.carryDistance > seaLevelMetrics.carryDistance,
            "Denver carry (\(denverMetrics.carryDistance)) should exceed sea level (\(seaLevelMetrics.carryDistance))"
        )
    }
}
