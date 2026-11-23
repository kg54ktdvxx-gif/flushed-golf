// MARK: - SwingFault.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core swing fault detection model
// V2: Add fault correlation analysis (faults that commonly occur together)
// V3: Add personalized fault tendency tracking

import Foundation

// MARK: - SwingFault

/// A detected swing fault with severity, supporting metrics, and explanation.
///
/// All faults are detected using deterministic rules based on geometry
/// and biomechanics research. No machine learning is used for fault
/// detection - only measurable deviations from optimal ranges.
///
/// # Fault Detection Philosophy
/// Each fault has:
/// 1. **Clear threshold** - Measurable deviation from optimal
/// 2. **Biomechanical basis** - Research-backed reason why it matters
/// 3. **Observable effect** - How it manifests in ball flight/contact
/// 4. **Corrective path** - Actionable steps to improve
///
/// # Research References
/// - TPI (Titleist Performance Institute) "Big 12" swing characteristics
/// - Sportsbox AI fault detection methodology
/// - TrackMan/Foresight correlation studies
public struct SwingFault: Identifiable, Codable, Sendable {
    // MARK: - Properties

    /// Unique identifier
    public let id: UUID

    /// Fault type identifier
    public let faultType: SwingFaultType

    /// Severity level (how far from optimal)
    public let severity: FaultSeverity

    /// The metric value that triggered the fault
    public let measuredValue: Float

    /// The threshold that was exceeded
    public let thresholdValue: Float

    /// The optimal/target value
    public let optimalValue: Float

    /// Unit of measurement for display
    public let unit: String

    /// Frame index where fault was most prominent
    public let frameIndex: Int?

    /// Swing phase where fault occurred
    public let phase: SwingPhase

    /// Detailed explanation of why this is a fault
    public let explanation: String

    /// How this fault typically affects ball flight
    public let ballFlightEffect: String

    /// Related faults that often co-occur
    public let relatedFaults: [SwingFaultType]

    // MARK: - Initialization

    public init(
        faultType: SwingFaultType,
        severity: FaultSeverity,
        measuredValue: Float,
        thresholdValue: Float,
        optimalValue: Float,
        unit: String,
        frameIndex: Int? = nil,
        phase: SwingPhase,
        explanation: String,
        ballFlightEffect: String,
        relatedFaults: [SwingFaultType] = []
    ) {
        self.id = UUID()
        self.faultType = faultType
        self.severity = severity
        self.measuredValue = measuredValue
        self.thresholdValue = thresholdValue
        self.optimalValue = optimalValue
        self.unit = unit
        self.frameIndex = frameIndex
        self.phase = phase
        self.explanation = explanation
        self.ballFlightEffect = ballFlightEffect
        self.relatedFaults = relatedFaults
    }

    // MARK: - Computed Properties

    /// How far the measured value is from optimal (as percentage)
    public var deviationPercentage: Float {
        guard optimalValue != 0 else { return 0 }
        return abs(measuredValue - optimalValue) / abs(optimalValue) * 100
    }

    /// Human-readable summary of the fault
    public var summary: String {
        "\(faultType.displayName): \(String(format: "%.1f", measuredValue))\(unit) (optimal: \(String(format: "%.1f", optimalValue))\(unit))"
    }

    /// Actionable corrective drill for this fault
    public var correctiveDrill: String {
        faultType.correctiveDrill
    }
}

// MARK: - SwingFaultType

/// Enumeration of detectable swing faults
///
/// Based on TPI "Big 12" swing characteristics plus additional
/// common amateur faults identified in teaching research.
public enum SwingFaultType: String, Codable, CaseIterable, Sendable {
    // MARK: - Rotational Faults

    /// Club moves outside-in, coming over the plane
    /// Threshold: Plane deviation > +8° (steep) in early downswing
    /// Effect: Pulls, pull-slices, weak cuts
    case overTheTop = "over_the_top"

    /// Insufficient hip rotation at impact
    /// Threshold: Hip open < 20° at impact
    /// Effect: Blocked shots, pushes, loss of power
    case stalledHips = "stalled_hips"

    /// Shoulders out-race hips in downswing
    /// Threshold: Peak shoulder velocity before peak hip velocity
    /// Effect: Over-the-top, loss of power, inconsistent contact
    case earlyShoulderRotation = "early_shoulder_rotation"

    /// Insufficient shoulder turn in backswing
    /// Threshold: Shoulder turn < 75° at top
    /// Effect: Short swing, loss of power, armsy swing
    case restrictedShoulderTurn = "restricted_shoulder_turn"

    /// Excessive hip turn in backswing
    /// Threshold: Hip turn > 60° at top
    /// Effect: Loss of coil, power leak, sway
    case overRotatedHips = "over_rotated_hips"

    // MARK: - Postural Faults

    /// Hips thrust toward ball during downswing
    /// Threshold: Hip lift > 1.5" from address at impact
    /// Effect: Thin shots, toe hits, loss of posture
    case earlyExtension = "early_extension"

    /// Spine angle changes significantly during swing
    /// Threshold: Spine tilt change > 8° from address to impact
    /// Effect: Inconsistent contact, topped shots, fat shots
    case lossOfPosture = "loss_of_posture"

    /// Excessive lateral movement away from target in backswing
    /// Threshold: Pelvis moves > 2" away from target
    /// Effect: Reverse pivot, fat shots, loss of power
    case sway

    /// Excessive lateral movement toward target before impact
    /// Threshold: Pelvis slides > 4" toward target
    /// Effect: Blocks, pushes, hanging back
    case slide

    /// Head moves excessively during swing
    /// Threshold: Head movement > 3" vertical or 2" lateral
    /// Effect: Inconsistent contact, loss of balance
    case excessiveHeadMovement = "excessive_head_movement"

    // MARK: - Timing Faults

    /// Improper kinematic sequence in downswing
    /// Threshold: Peak velocity order not hips→torso→arms→club
    /// Effect: Loss of power, inconsistent tempo
    case poorSequencing = "poor_sequencing"

    /// Swing is too fast/rushed
    /// Threshold: Tempo ratio < 2.0:1
    /// Effect: Loss of control, inconsistent contact
    case rushedTempo = "rushed_tempo"

    /// Swing is too slow/deliberate
    /// Threshold: Tempo ratio > 4.5:1
    /// Effect: Loss of power, timing issues
    case slowTempo = "slow_tempo"

    /// Pause too long at top of backswing
    /// Threshold: Pause > 0.3 seconds at top
    /// Effect: Loss of momentum, timing difficulties
    case excessivePauseAtTop = "excessive_pause_at_top"

    // MARK: - Plane Faults

    /// Hands get too far above swing plane
    /// Threshold: Hand path > 8° above reference plane
    /// Effect: Steep attack, divots, slices
    case steepSwingPlane = "steep_swing_plane"

    /// Hands drop too far below swing plane
    /// Threshold: Hand path > 8° below reference plane
    /// Effect: Shallow attack, thin shots, hooks
    case flatSwingPlane = "flat_swing_plane"

    /// Significant plane deviation during swing
    /// Threshold: Plane deviation change > 15° during downswing
    /// Effect: Inconsistent contact, direction issues
    case inconsistentPlane = "inconsistent_plane"

    // MARK: - X-Factor Faults

    /// Insufficient separation between shoulders and hips
    /// Threshold: X-Factor at top < 30°
    /// Effect: Loss of power, armsy swing
    case insufficientXFactor = "insufficient_x_factor"

    /// No increase in X-Factor during transition
    /// Threshold: X-Factor stretch < 3°
    /// Effect: Loss of power, "hitting from the top"
    case noXFactorStretch = "no_x_factor_stretch"

    // MARK: - Arm Structure Faults

    /// Early wrist release / loss of lag
    /// Threshold: Wrist angle < 110° before P6
    /// Effect: Loss of 10-20 yards, weak ball flight
    case casting

    /// Left arm collapses post-impact
    /// Threshold: Lead elbow bend > 30° after impact
    /// Effect: Blocks, loss of power
    case chickenWing = "chicken_wing"

    /// Trail elbow離れ from body
    /// Threshold: Trail elbow > 8" from torso at top
    /// Effect: Steep swing, inconsistent path
    case flyingElbow = "flying_elbow"

    /// Excessive wrist cupping or bowing
    /// Threshold: Wrist extension > 15° or flexion > 20°
    /// Effect: Face control issues
    case wristControl = "wrist_control"

    /// Arms separate from body
    /// Threshold: Trail arm gap > 10" at transition
    /// Effect: Power leak, plane inconsistency
    case disconnection

    /// Holding angle too long
    /// Threshold: Wrist angle > 145° at P6
    /// Effect: Blocks, open face
    case excessiveLag = "excessive_lag"

    // MARK: - Weight Shift Faults

    /// Weight stays on lead leg in backswing
    /// Threshold: >60% weight on lead leg at top
    /// Effect: Major power killer
    case reversePivot = "reverse_pivot"

    /// Weight on trail leg at impact
    /// Threshold: <75% weight on lead leg at impact
    /// Effect: Thin shots, poor compression
    case hangingBack = "hanging_back"

    /// Vertical center of mass movement
    /// Threshold: CoM rise > 2" during swing
    /// Effect: Inconsistent contact
    case jumping

    /// Too much lateral movement
    /// Threshold: >85% weight shift to trail leg
    /// Effect: Reverse transfer issues
    case excessiveSway = "excessive_sway"

    // MARK: - Club Delivery Faults

    /// Club too far inside
    /// Threshold: Shaft > 6° inside at P6
    /// Effect: Blocks, over-correction hooks
    case stuck

    /// Club points left at top
    /// Threshold: >15° left of target at top
    /// Effect: Pulls, over-the-top compensation
    case laidOff = "laid_off"

    /// Club points right at top
    /// Threshold: >15° right of target at top
    /// Effect: Blocks, hooks from inside path
    case acrossTheLine = "across_the_line"

    /// Shaft too flat in transition
    /// Threshold: Requires hand manipulation at impact
    case shallowTransition = "shallow_transition"

    // MARK: - Lower Body Faults

    /// Knees move apart excessively
    /// Threshold: Knee separation increase > 4"
    /// Effect: Rotation loss, stability issues
    case kneeSplay = "knee_splay"

    /// Standing up in backswing
    /// Threshold: Trail knee extension > 15°
    /// Effect: Reverse pivot trigger
    case lossOfRightKneeFlex = "loss_of_right_knee_flex"

    /// Hips clear too early
    /// Threshold: Hips 45° open before P5
    /// Effect: Over-the-top, pulls
    case spinningOut = "spinning_out"

    // MARK: - Display Properties

    /// Human-readable display name
    public var displayName: String {
        switch self {
        case .overTheTop: "Over the Top"
        case .stalledHips: "Stalled Hips"
        case .earlyShoulderRotation: "Early Shoulder Rotation"
        case .restrictedShoulderTurn: "Restricted Shoulder Turn"
        case .overRotatedHips: "Over-Rotated Hips"
        case .earlyExtension: "Early Extension"
        case .lossOfPosture: "Loss of Posture"
        case .sway: "Sway"
        case .slide: "Slide"
        case .excessiveHeadMovement: "Excessive Head Movement"
        case .poorSequencing: "Poor Sequencing"
        case .rushedTempo: "Rushed Tempo"
        case .slowTempo: "Slow Tempo"
        case .excessivePauseAtTop: "Excessive Pause at Top"
        case .steepSwingPlane: "Steep Swing Plane"
        case .flatSwingPlane: "Flat Swing Plane"
        case .inconsistentPlane: "Inconsistent Plane"
        case .insufficientXFactor: "Insufficient X-Factor"
        case .noXFactorStretch: "No X-Factor Stretch"
        case .casting: "Casting"
        case .chickenWing: "Chicken Wing"
        case .flyingElbow: "Flying Elbow"
        case .wristControl: "Poor Wrist Control"
        case .disconnection: "Disconnection"
        case .excessiveLag: "Excessive Lag"
        case .reversePivot: "Reverse Pivot"
        case .hangingBack: "Hanging Back"
        case .jumping: "Jumping"
        case .excessiveSway: "Excessive Sway"
        case .stuck: "Stuck"
        case .laidOff: "Laid Off"
        case .acrossTheLine: "Across the Line"
        case .shallowTransition: "Shallow Transition"
        case .kneeSplay: "Knee Splay"
        case .lossOfRightKneeFlex: "Loss of Right Knee Flex"
        case .spinningOut: "Spinning Out"
        }
    }

    /// Brief description of the fault
    public var briefDescription: String {
        switch self {
        case .overTheTop:
            "Club swings outside-in across the target line"

        case .stalledHips:
            "Hips don't rotate enough through impact"

        case .earlyShoulderRotation:
            "Shoulders start rotating before hips lead"

        case .restrictedShoulderTurn:
            "Shoulders don't turn enough in backswing"

        case .overRotatedHips:
            "Hips turn too much in backswing"

        case .earlyExtension:
            "Hips thrust toward ball during downswing"

        case .lossOfPosture:
            "Spine angle changes during swing"

        case .sway:
            "Lower body moves away from target in backswing"

        case .slide:
            "Lower body slides too much toward target"

        case .excessiveHeadMovement:
            "Head moves excessively during swing"

        case .poorSequencing:
            "Body segments don't fire in proper order"

        case .rushedTempo:
            "Swing tempo is too fast"

        case .slowTempo:
            "Swing tempo is too slow"

        case .excessivePauseAtTop:
            "Too long of a pause at top of backswing"

        case .steepSwingPlane:
            "Hands move above the ideal swing plane"

        case .flatSwingPlane:
            "Hands move below the ideal swing plane"

        case .inconsistentPlane:
            "Swing plane changes significantly during swing"

        case .insufficientXFactor:
            "Not enough separation between shoulders and hips"

        case .noXFactorStretch:
            "X-Factor doesn't increase during transition"

        case .casting:
            "Early wrist release loses lag and power"

        case .chickenWing:
            "Lead arm collapses after impact"

        case .flyingElbow:
            "Trail elbow離れs away from body"

        case .wristControl:
            "Wrist cupping or bowing affects clubface"

        case .disconnection:
            "Arms separate from body rotation"

        case .excessiveLag:
            "Holding wrist angle too long"

        case .reversePivot:
            "Weight stays on front leg in backswing"

        case .hangingBack:
            "Weight remains on back leg at impact"

        case .jumping:
            "Vertical movement during swing"

        case .excessiveSway:
            "Excessive lateral movement in backswing"

        case .stuck:
            "Club approaches too far from inside"

        case .laidOff:
            "Club points left of target at top"

        case .acrossTheLine:
            "Club points right of target at top"

        case .shallowTransition:
            "Club shaft drops too flat in transition"

        case .kneeSplay:
            "Knees spread apart excessively"

        case .lossOfRightKneeFlex:
            "Trail knee straightens in backswing"

        case .spinningOut:
            "Hips rotate too early in downswing"
        }
    }

    /// Actionable corrective drill recommendation
    ///
    /// Each drill is a named, research-backed practice exercise sourced from
    /// TPI (Titleist Performance Institute), Sportsbox AI teaching methodology,
    /// and standard PGA teaching professional curriculum.
    public var correctiveDrill: String {
        switch self {
        // MARK: Rotational Drills

        case .overTheTop:
            "Pump Drill: From the top, drop your hands straight down toward your trail hip pocket before rotating. Repeat 10 times without a ball, then hit half-speed shots."

        case .stalledHips:
            "Step-Through Drill: After impact, step your trail foot forward past your lead foot. This forces hip rotation through the ball. Start with pitch shots and work up to full swings."

        case .earlyShoulderRotation:
            "Pause-and-Press Drill: Make a full backswing, pause for one count, then start the downswing by pressing your lead foot into the ground before turning your shoulders."

        case .restrictedShoulderTurn:
            "Cross-Arms Rotation Drill: Cross your arms on your chest and rotate back until your lead shoulder is under your chin. Hold for 2 seconds. Repeat 20 times daily to build thoracic mobility."

        case .overRotatedHips:
            "Trail Foot Restriction Drill: Place a golf ball under the outside edge of your trail foot. This limits hip rotation while still allowing a full shoulder turn, building proper coil."

        // MARK: Postural Drills

        case .earlyExtension:
            "Chair Drill: Set up with your glutes lightly touching a chair or wall. Maintain contact through impact. If your hips leave the surface, you're early extending."

        case .lossOfPosture:
            "Alignment Stick Spine Drill: Hold an alignment stick along your spine at address so it touches your head, upper back, and tailbone. Maintain contact during backswing rotation."

        case .sway:
            "Trail Hip Brace Drill: Place an alignment stick in the ground just outside your trail hip. Make backswings loading into your trail hip without touching the stick. Feel rotational, not lateral, loading."

        case .slide:
            "Lead Foot Flare Drill: Flare your lead foot 30-45° open at address. Hit balls focusing on rotating around your lead leg rather than sliding past it. The flare enables hip clearance."

        case .excessiveHeadMovement:
            "Shadow Drill: Practice in sunlight watching your shadow. Keep your head shadow stationary from address through impact. Alternatively, have a partner hold a club above your head as a reference point."

        // MARK: Timing Drills

        case .poorSequencing:
            "Step Drill: Start with feet together. Step your lead foot toward the target to initiate the downswing, then rotate. This trains the ground-up kinematic sequence: feet, hips, torso, arms."

        case .rushedTempo:
            "Whoosh Drill: Turn a club upside down and swing it. The whoosh should happen at or just past the ball position, not before. Count '1' on the backswing, '2-and' on the downswing."

        case .slowTempo:
            "Metronome Drill: Use a metronome app set to 72-76 BPM. Start the backswing on one beat and impact on the next. Tour average is a 3:1 backswing-to-downswing ratio."

        case .excessivePauseAtTop:
            "Continuous Swing Drill: Make practice swings with no pause at the top. Think of the transition as a U-turn — the downswing starts before the backswing fully completes. Hit balls at 70% effort."

        // MARK: Plane Drills

        case .steepSwingPlane:
            "Under-the-Noodle Drill: Angle a pool noodle from the ball upward and right. Practice swinging under the noodle on the downswing to shallow your path into the ball."

        case .flatSwingPlane:
            "Wall Drill: Stand with your trail hip 6 inches from a wall. Make backswings keeping your hands close to the wall. This prevents an overly flat, inside takeaway."

        case .inconsistentPlane:
            "Two-Tee Gate Drill: Place two tees 6 inches apart just outside the ball on the target line. Swing through the gate without hitting the tees to groove a consistent path."

        // MARK: X-Factor Drills

        case .insufficientXFactor:
            "Split-Stance Drill: Take your stance with your lead foot 12 inches ahead of normal. Make full swings — the offset forces greater shoulder-hip separation and builds core coil."

        case .noXFactorStretch:
            "Lower Body Lead Drill: From the top, start the downswing by pressing your lead foot into the ground while your shoulders continue turning back momentarily. Feel the stretch across your core before unwinding."

        // MARK: Arm Structure Drills

        case .casting:
            "Lag Towel Drill: Tuck a small towel under your trail armpit. Make half-speed swings keeping the towel trapped until your hands reach hip height in the downswing. This preserves wrist hinge naturally."

        case .chickenWing:
            "Lead Arm Connection Drill: Place a towel or glove under your lead armpit. Swing through impact without dropping it. This maintains the connection between your lead arm and body through the hitting zone."

        case .flyingElbow:
            "Trail Armpit Drill: Place a headcover under your trail armpit at the top of the backswing. Make three-quarter swings keeping it trapped. Your trail elbow should point down, not outward."

        case .wristControl:
            "Preset Impact Drill: At address, preset a slightly bowed lead wrist — the position you want at impact. Make slow half-swings maintaining that wrist angle through the hitting zone."

        case .disconnection:
            "Towel Connection Drill: Wrap a towel around your chest and trap both upper arms against it. Make three-quarter swings. Your arms and body should move as a connected unit."

        case .excessiveLag:
            "Release Drill: Make slow-motion swings focusing on fully releasing the wrist angle through the hitting zone. The club should be fully extended at the ball, not two feet past it. Gradually increase speed."

        // MARK: Weight Shift Drills

        case .reversePivot:
            "Step-Back Drill: Start with feet together. On the backswing, step your trail foot back and load 80% of your weight onto it. This trains proper trail-side loading and eliminates forward weight lean."

        case .hangingBack:
            "Finish Balance Drill: After every swing, hold your finish for 3 seconds with 90%+ weight on your lead foot. Your trail toe should barely touch the ground. If you can't balance, your weight didn't transfer."

        case .jumping:
            "Level Turn Drill: Place a club across your shoulders and rotate while keeping your head height constant. Use a doorframe as a height reference. Focus on rotating level rather than pushing up through impact."

        case .excessiveSway:
            "Hip Bumper Drill: Place an alignment stick in the ground just outside your trail hip at address. Make backswings without touching the stick to limit lateral loading to rotational loading."

        // MARK: Club Delivery Drills

        case .stuck:
            "Trail Elbow Forward Drill: In the downswing, feel your trail elbow move in front of your trail hip rather than behind it. Hit half-speed shots with the feeling of throwing a sidearm pitch toward the target."

        case .laidOff:
            "Shaft Parallel Checkpoint Drill: At the top, have a partner verify the shaft points parallel to your target line. If it points left, feel the club more across the line by hinging your wrists more vertically during the takeaway."

        case .acrossTheLine:
            "Takeaway Path Drill: Place a headcover 18 inches behind the ball on the target line. On the takeaway, swing the club over the headcover. This prevents an excessively inside takeaway that leads to crossing."

        case .shallowTransition:
            "Steepen Transition Drill: From the top, feel your hands move slightly outward away from your body before dropping. This steepens the shaft to a more neutral position before delivery."

        // MARK: Lower Body Drills

        case .kneeSplay:
            "Ball Squeeze Drill: Place a small ball or rolled towel between your knees at address. Maintain light pressure throughout the backswing. This keeps knee width stable and promotes rotational rather than lateral movement."

        case .lossOfRightKneeFlex:
            "Trail Knee Flex Drill: At address, set a slight bend in your trail knee. During the backswing, maintain that flex while rotating — think of your trail leg as a post you rotate around, not a leg you straighten."

        case .spinningOut:
            "Post-Up Drill: On the downswing, feel your lead leg straighten and brace as your hips rotate. The rotation should happen around your lead leg, not ahead of it. Hit half-speed shots exaggerating the bracing feel."
        }
    }

    /// Category grouping for UI organization
    public var category: FaultCategory {
        switch self {
        case .overTheTop, .stalledHips, .earlyShoulderRotation,
             .restrictedShoulderTurn, .overRotatedHips, .spinningOut:
            .rotation

        case .earlyExtension, .lossOfPosture, .sway, .slide,
             .excessiveHeadMovement:
            .posture

        case .poorSequencing, .rushedTempo, .slowTempo, .excessivePauseAtTop:
            .timing

        case .steepSwingPlane, .flatSwingPlane, .inconsistentPlane:
            .plane

        case .insufficientXFactor, .noXFactorStretch:
            .xFactor

        case .casting, .chickenWing, .flyingElbow, .wristControl,
             .disconnection, .excessiveLag:
            .armStructure

        case .reversePivot, .hangingBack, .jumping, .excessiveSway:
            .weightShift

        case .stuck, .laidOff, .acrossTheLine, .shallowTransition:
            .clubDelivery

        case .kneeSplay, .lossOfRightKneeFlex:
            .lowerBody
        }
    }
}

// MARK: - FaultCategory

/// Categories for organizing faults in UI
public enum FaultCategory: String, Codable, CaseIterable, Sendable {
    case rotation
    case posture
    case timing
    case plane
    case xFactor = "x_factor"
    case armStructure = "arm_structure"
    case weightShift = "weight_shift"
    case clubDelivery = "club_delivery"
    case lowerBody = "lower_body"

    public var displayName: String {
        switch self {
        case .rotation: "Rotation"
        case .posture: "Posture"
        case .timing: "Timing"
        case .plane: "Swing Plane"
        case .xFactor: "X-Factor"
        case .armStructure: "Arm Structure"
        case .weightShift: "Weight Shift"
        case .clubDelivery: "Club Delivery"
        case .lowerBody: "Lower Body"
        }
    }
}

// MARK: - FaultSeverity

/// Severity level of a detected fault
public enum FaultSeverity: String, Codable, Comparable, Sendable {
    /// Minor deviation, within acceptable range for most golfers
    case minor

    /// Moderate deviation, should be addressed for improvement
    case moderate

    /// Significant deviation, likely causing consistent issues
    case significant

    /// Severe deviation, major contributor to poor ball striking
    case severe

    /// Numeric value for comparison (higher = more severe)
    public var numericValue: Int {
        switch self {
        case .minor: 1
        case .moderate: 2
        case .significant: 3
        case .severe: 4
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.numericValue < rhs.numericValue
    }

    /// Display color (for UI)
    public var colorName: String {
        switch self {
        case .minor: "yellow"
        case .moderate: "orange"
        case .significant: "red"
        case .severe: "darkRed"
        }
    }
}

// Note: SwingPhase enum is defined in SwingPhaseService/SwingPhaseService.swift
// with Int raw values (0-8)

