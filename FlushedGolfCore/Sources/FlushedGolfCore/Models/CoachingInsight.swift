// MARK: - CoachingInsight.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core coaching insight model
// V2: Add progressive coaching (insights build on previous sessions)
// V3: Add multimedia coaching (voice cues, video overlays)

import Foundation

// MARK: - CoachingInsight

/// Human-readable coaching insight derived from swing analysis.
///
/// Each insight is designed to be:
/// 1. **Explainable** - Clear reasoning why the metric matters
/// 2. **Actionable** - Specific tips the golfer can implement
/// 3. **Comparative** - Shows how the golfer compares to pros
/// 4. **Progressive** - Tracks improvement over time when history available
///
/// # Design Philosophy
/// Coaching insights translate complex biomechanics into language
/// a recreational golfer can understand and act on. No jargon without
/// explanation, no numbers without context.
public struct CoachingInsight: Identifiable, Codable, Sendable {
    // MARK: - Properties

    /// Unique identifier
    public let id: UUID

    /// The metric this insight relates to
    public let metricName: String

    /// Machine-readable metric identifier
    public let metricKey: MetricKey

    /// The measured value from the golfer's swing
    public let measuredValue: Float

    /// Unit of measurement for display
    public let unit: String

    /// Priority/importance of this insight (1 = highest)
    public let priority: Int

    /// Category for organizing insights
    public let category: InsightCategory

    /// Why this metric matters explained in plain language
    public let whyItMatters: String

    /// Specific actionable tips to improve
    public let actionableTips: [String]

    /// Professional reference range
    public let proRange: MetricRange

    /// Amateur average for comparison
    public let amateurAverage: Float?

    /// Trend compared to previous swings (if history available)
    public let trend: MetricTrend?

    /// Related swing fault (if any)
    public let relatedFault: SwingFaultType?

    /// Severity of the issue (if applicable)
    public let severity: InsightSeverity

    /// Short summary for quick display
    public let summary: String

    /// Detailed explanation for expanded view
    public let detailedExplanation: String

    // MARK: - Initialization

    public init(
        metricName: String,
        metricKey: MetricKey,
        measuredValue: Float,
        unit: String,
        priority: Int,
        category: InsightCategory,
        whyItMatters: String,
        actionableTips: [String],
        proRange: MetricRange,
        amateurAverage: Float? = nil,
        trend: MetricTrend? = nil,
        relatedFault: SwingFaultType? = nil,
        severity: InsightSeverity,
        summary: String,
        detailedExplanation: String
    ) {
        self.id = UUID()
        self.metricName = metricName
        self.metricKey = metricKey
        self.measuredValue = measuredValue
        self.unit = unit
        self.priority = priority
        self.category = category
        self.whyItMatters = whyItMatters
        self.actionableTips = actionableTips
        self.proRange = proRange
        self.amateurAverage = amateurAverage
        self.trend = trend
        self.relatedFault = relatedFault
        self.severity = severity
        self.summary = summary
        self.detailedExplanation = detailedExplanation
    }

    // MARK: - Computed Properties

    /// Is the measured value within pro range?
    public var isWithinProRange: Bool {
        measuredValue >= proRange.min && measuredValue <= proRange.max
    }

    /// How far from pro range (negative if below, positive if above)
    public var deviationFromProRange: Float {
        if measuredValue < proRange.min {
            return measuredValue - proRange.min
        } else if measuredValue > proRange.max {
            return measuredValue - proRange.max
        }
        return 0
    }

    /// Percentage into the pro range (0% = at min, 100% = at max, >100% = above)
    public var proRangePercentage: Float {
        guard proRange.max > proRange.min else { return 0 }
        return (measuredValue - proRange.min) / (proRange.max - proRange.min) * 100
    }

    /// Formatted measured value with unit
    public var formattedValue: String {
        String(format: "%.1f%@", measuredValue, unit)
    }

    /// Formatted pro range
    public var formattedProRange: String {
        String(format: "%.1f%@ - %.1f%@", proRange.min, unit, proRange.max, unit)
    }
}

// MARK: - MetricKey

/// Machine-readable identifiers for metrics
public enum MetricKey: String, Codable, CaseIterable, Sendable {
    // Rotational
    case hipRotationTop = "hip_rotation_top"
    case hipRotationImpact = "hip_rotation_impact"
    case shoulderRotationTop = "shoulder_rotation_top"
    case shoulderRotationImpact = "shoulder_rotation_impact"
    case peakHipVelocity = "peak_hip_velocity"
    case peakShoulderVelocity = "peak_shoulder_velocity"

    // X-Factor
    case xFactorTop = "x_factor_top"
    case xFactorStretch = "x_factor_stretch"
    case xFactorImpact = "x_factor_impact"

    // Posture
    case spineTiltAddress = "spine_tilt_address"
    case spineTiltChange = "spine_tilt_change"
    case spineSideBend = "spine_side_bend"
    case sway
    case slide
    case hipLift = "hip_lift"

    // Timing
    case tempoRatio = "tempo_ratio"
    case backswingDuration = "backswing_duration"
    case downswingDuration = "downswing_duration"
    case kinematicSequence = "kinematic_sequence"

    // Plane
    case planeDeviation = "plane_deviation"
    case planeConsistency = "plane_consistency"

    // Speed
    case handSpeed = "hand_speed"
    case clubHeadSpeed = "club_head_speed"

    /// Display name for the metric
    public var displayName: String {
        switch self {
        case .hipRotationTop: "Hip Turn at Top"
        case .hipRotationImpact: "Hip Open at Impact"
        case .shoulderRotationTop: "Shoulder Turn at Top"
        case .shoulderRotationImpact: "Shoulder Position at Impact"
        case .peakHipVelocity: "Peak Hip Speed"
        case .peakShoulderVelocity: "Peak Shoulder Speed"
        case .xFactorTop: "X-Factor at Top"
        case .xFactorStretch: "X-Factor Stretch"
        case .xFactorImpact: "X-Factor at Impact"
        case .spineTiltAddress: "Spine Tilt at Address"
        case .spineTiltChange: "Spine Tilt Change"
        case .spineSideBend: "Spine Side Bend"
        case .sway: "Sway"
        case .slide: "Slide"
        case .hipLift: "Hip Lift"
        case .tempoRatio: "Tempo Ratio"
        case .backswingDuration: "Backswing Time"
        case .downswingDuration: "Downswing Time"
        case .kinematicSequence: "Kinematic Sequence"
        case .planeDeviation: "Plane Deviation"
        case .planeConsistency: "Plane Consistency"
        case .handSpeed: "Hand Speed"
        case .clubHeadSpeed: "Club Head Speed"
        }
    }
}

// MARK: - InsightCategory

/// Categories for organizing coaching insights
public enum InsightCategory: String, Codable, CaseIterable, Sendable {
    case power
    case accuracy
    case consistency
    case efficiency
    case timing

    public var displayName: String {
        switch self {
        case .power: "Power"
        case .accuracy: "Accuracy"
        case .consistency: "Consistency"
        case .efficiency: "Efficiency"
        case .timing: "Timing"
        }
    }

    public var description: String {
        switch self {
        case .power:
            "Metrics related to generating club head speed and distance"

        case .accuracy:
            "Metrics affecting shot direction and start line"

        case .consistency:
            "Metrics impacting shot-to-shot repeatability"

        case .efficiency:
            "Metrics measuring how well you transfer energy"

        case .timing:
            "Metrics related to tempo and sequencing"
        }
    }

    /// Icon name for UI
    public var iconName: String {
        switch self {
        case .power: "bolt.fill"
        case .accuracy: "target"
        case .consistency: "repeat"
        case .efficiency: "flame.fill"
        case .timing: "metronome"
        }
    }
}

// MARK: - InsightSeverity

/// How urgent/important the insight is
public enum InsightSeverity: String, Codable, Comparable, Sendable {
    /// Positive reinforcement - doing well
    case positive

    /// Informational - neutral observation
    case informational

    /// Attention needed - room for improvement
    case attention

    /// Critical - significant issue affecting performance
    case critical

    public var numericValue: Int {
        switch self {
        case .positive: 0
        case .informational: 1
        case .attention: 2
        case .critical: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.numericValue < rhs.numericValue
    }

    public var colorName: String {
        switch self {
        case .positive: "green"
        case .informational: "blue"
        case .attention: "orange"
        case .critical: "red"
        }
    }
}

// MARK: - MetricRange

/// A range for a metric with min/max values
public struct MetricRange: Codable, Sendable {
    public let min: Float
    public let max: Float
    public let unit: String

    public init(min: Float, max: Float, unit: String = "") {
        self.min = min
        self.max = max
        self.unit = unit
    }

    /// Midpoint of the range
    public var midpoint: Float {
        (min + max) / 2
    }

    /// Width of the range
    public var width: Float {
        max - min
    }

    /// Check if value is within range
    public func contains(_ value: Float) -> Bool {
        value >= min && value <= max
    }
}

// MARK: - MetricTrend

/// Trend information comparing current swing to history
public struct MetricTrend: Codable, Sendable {
    /// Direction of the trend
    public let direction: TrendDirection

    /// Percentage change from previous average
    public let percentageChange: Float

    /// Number of swings in the comparison
    public let comparisonCount: Int

    /// Comparison period description
    public let periodDescription: String

    public init(
        direction: TrendDirection,
        percentageChange: Float,
        comparisonCount: Int,
        periodDescription: String
    ) {
        self.direction = direction
        self.percentageChange = percentageChange
        self.comparisonCount = comparisonCount
        self.periodDescription = periodDescription
    }

    /// Human-readable trend description
    public var description: String {
        let changeStr = String(format: "%.1f%%", abs(percentageChange))
        switch direction {
        case .improving:
            return "Improved \(changeStr) from \(periodDescription)"

        case .declining:
            return "Declined \(changeStr) from \(periodDescription)"

        case .stable:
            return "Stable compared to \(periodDescription)"
        }
    }
}

// MARK: - TrendDirection

/// Direction of a metric trend
public enum TrendDirection: String, Codable, Sendable {
    case improving
    case declining
    case stable

    public var iconName: String {
        switch self {
        case .improving: "arrow.up.right"
        case .declining: "arrow.down.right"
        case .stable: "arrow.right"
        }
    }

    public var colorName: String {
        switch self {
        case .improving: "green"
        case .declining: "red"
        case .stable: "gray"
        }
    }
}

