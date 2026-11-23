// MARK: - AnalysisQualityTier.swift

// FlushedGolfCore
// Classifies the completeness of a swing analysis result.

import Foundation

// MARK: - AnalysisQualityTier

/// Classifies the completeness of a swing analysis based on which pipeline
/// stages succeeded and what data is available.
///
/// Tiers are ordered from most complete to least. The tier is computed from
/// the `SwingAnalysisResult` after all pipeline stages finish.
///
/// Usage:
/// ```swift
/// let result = try await pipeline.analyze(...)
/// switch result.qualityTier {
/// case .full3D:   // Show all metrics, 3D skeleton, validation
/// case .partial3D: // Show 3D skeleton but some metrics missing
/// case .twoDOnly: // Show 2D overlays, phases, no 3D
/// case .phasesOnly: // Show phase timeline only
/// case .minimal:  // Very limited data
/// }
/// ```
public enum AnalysisQualityTier: String, Codable, Sendable, Comparable {
    /// All stages succeeded: 3D metrics, biomechanics, validation available.
    case full3D

    /// 3D pose available but some biomechanics metrics missing.
    case partial3D

    /// 3D skipped or failed. 2D phases + club trail available.
    case twoDOnly

    /// Only CNN phases available (thermal critical or major failures).
    case phasesOnly

    /// Very limited data (few frames, no poses).
    case minimal

    /// Numeric ordering for Comparable (higher = better quality).
    private var ordinal: Int {
        switch self {
        case .full3D: 4
        case .partial3D: 3
        case .twoDOnly: 2
        case .phasesOnly: 1
        case .minimal: 0
        }
    }

    public static func < (lhs: AnalysisQualityTier, rhs: AnalysisQualityTier) -> Bool {
        lhs.ordinal < rhs.ordinal
    }
}
