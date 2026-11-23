// MARK: - PipelineWarning.swift

// FlushedGolfCore
// Non-fatal pipeline warning for conditions that degrade analysis quality
// but don't prevent result generation.

import Foundation

// MARK: - PipelineWarning

/// A non-fatal warning emitted by the analysis pipeline.
///
/// Warnings indicate degraded quality without preventing results — for example,
/// when TCN falls back to CNN, 3D lifting is skipped due to thermal pressure,
/// or ball flight analysis fails. The UI can display these to help users
/// understand why certain metrics may be missing or less accurate.
public struct PipelineWarning: Sendable, Codable, Equatable {
    /// Machine-readable warning code (e.g. "BALL_FLIGHT_FAILED", "TCN_FALLBACK_TO_CNN").
    public let code: String

    /// Human-readable description of the warning.
    public let message: String

    /// Pipeline stage that generated the warning (e.g. "phase_refinement", "ball_flight").
    public let stage: String

    public init(code: String, message: String, stage: String) {
        self.code = code
        self.message = message
        self.stage = stage
    }
}
