// MARK: - NormativeRange.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// CaddieSet-derived normative ranges for biomechanics validation.

import Foundation

// MARK: - CaddieSetNormativeData

/// Top-level container for CaddieSet normative range data loaded from JSON.
public struct CaddieSetNormativeData: Codable, Sendable {
    public let version: String
    public let computedFrom: String
    public let computedDate: String
    public let featureCount: Int
    public let note: String
    public let features: [FeatureNormativeRange]
}

// MARK: - PercentileRange

/// Percentile-based range for a single biomechanical feature.
public struct PercentileRange: Codable, Sendable {
    public let p10: Float
    public let p25: Float
    public let median: Float
    public let p75: Float
    public let p90: Float
    public let mean: Float
    public let stdDev: Float
    public let sampleCount: Int
}

// MARK: - FeatureNormativeRange

/// Normative range entry for one CaddieSet feature at a specific phase/view.
public struct FeatureNormativeRange: Codable, Sendable {
    public let featureId: String
    public let phase: Int
    public let phaseName: String
    public let featureName: String
    public let swingMetric: String
    public let view: String
    public let desiredDirection: String
    public let coachingHint: String
    public let unit: String
    public let sampleCount: Int
    public let clubRanges: [String: PercentileRange]
}

// MARK: - ValidationRating

/// Traffic-light rating for a single feature score.
public enum ValidationRating: String, Codable, Sendable {
    case green // Within p25-p75 (normal range)
    case yellow // Within p10-p25 or p75-p90 (slightly outside)
    case red // Below p10 or above p90 (significantly outside)
}

// MARK: - ValidationSeverity

/// Validation severity for coaching insights.
public enum ValidationSeverity: String, Codable, Sendable {
    case info
    case warning
    case critical
}

// MARK: - FeatureValidationScore

/// Score for a single biomechanical feature against normative ranges.
public struct FeatureValidationScore: Codable, Sendable {
    public let featureId: String
    public let swingMetric: String
    public let phaseName: String
    public let measuredValue: Float
    public let percentileRank: Float
    public let rating: ValidationRating
    public let zScore: Float
    public let unit: String

    public init(
        featureId: String,
        swingMetric: String,
        phaseName: String,
        measuredValue: Float,
        percentileRank: Float,
        rating: ValidationRating,
        zScore: Float,
        unit: String
    ) {
        self.featureId = featureId
        self.swingMetric = swingMetric
        self.phaseName = phaseName
        self.measuredValue = measuredValue
        self.percentileRank = percentileRank
        self.rating = rating
        self.zScore = zScore
        self.unit = unit
    }

    /// Human-readable feature name for UI display
    public var displayName: String {
        Self.displayNames[swingMetric] ?? swingMetric
    }

    /// Human-readable phase name for UI display
    public var displayPhaseName: String {
        Self.phaseDisplayNames[phaseName] ?? phaseName.capitalized
    }

    /// Unit symbol for display (e.g., "°" instead of "degrees")
    public var displayUnit: String {
        switch unit {
        case "degrees": "°"
        case "ratio": ""
        default: unit
        }
    }

    /// Formatted measured value with unit
    public var formattedValue: String {
        if unit == "ratio" {
            String(format: "%.2f", measuredValue)
        } else {
            String(format: "%.1f%@", measuredValue, displayUnit)
        }
    }

    private static let displayNames: [String: String] = [
        "shoulderRotationAtAddress": "Shoulder Rotation",
        "spineTiltAtAddress": "Spine Tilt",
        "hipRotationAtTop": "Hip Turn",
        "swayAtTop": "Hip Sway",
        "trailElbowDistanceAtTop": "Trail Elbow Distance",
        "shoulderRotationAtTop": "Shoulder Turn",
        "hipRotationAtP5": "Hip Rotation",
        "slideAtImpact": "Hip Slide",
        "shoulderRotationAtImpact": "Shoulder Rotation",
        "spineTiltAtImpact": "Spine Tilt",
        "leadElbowBendPostImpact": "Lead Arm Extension",
    ]

    private static let phaseDisplayNames: [String: String] = [
        "address": "Address",
        "top": "Top",
        "midDownswing": "Transition",
        "impact": "Impact",
        "followThrough": "Follow-Through",
    ]
}

// MARK: - CategoryValidationScore

/// Category score (setup, backswing, impact, etc.)
public struct CategoryValidationScore: Codable, Sendable {
    public let category: String
    public let score: Float
    public let featureCount: Int

    public init(category: String, score: Float, featureCount: Int) {
        self.category = category
        self.score = score
        self.featureCount = featureCount
    }
}

// MARK: - ValidationInsight

/// Validation insight generated from comparing a metric against CaddieSet norms.
public struct ValidationInsight: Codable, Sendable {
    public let featureId: String
    public let severity: ValidationSeverity
    public let message: String
    public let phaseName: String

    public init(featureId: String, severity: ValidationSeverity, message: String, phaseName: String) {
        self.featureId = featureId
        self.severity = severity
        self.message = message
        self.phaseName = phaseName
    }
}

// MARK: - SwingValidationResult

/// Complete validation result comparing a swing against CaddieSet norms.
public struct SwingValidationResult: Codable, Sendable {
    public let overallScore: Float
    public let categoryScores: [CategoryValidationScore]
    public let featureScores: [FeatureValidationScore]
    public let coachingInsights: [ValidationInsight]
    public let comparedAgainst: String
    public let featuresEvaluated: Int

    public init(
        overallScore: Float,
        categoryScores: [CategoryValidationScore],
        featureScores: [FeatureValidationScore],
        coachingInsights: [ValidationInsight],
        comparedAgainst: String,
        featuresEvaluated: Int
    ) {
        self.overallScore = overallScore
        self.categoryScores = categoryScores
        self.featureScores = featureScores
        self.coachingInsights = coachingInsights
        self.comparedAgainst = comparedAgainst
        self.featuresEvaluated = featuresEvaluated
    }
}
