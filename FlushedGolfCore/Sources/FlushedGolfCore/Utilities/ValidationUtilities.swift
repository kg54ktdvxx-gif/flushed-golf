// MARK: - ValidationUtilities.swift

// FlushedGolfCore - The result of a validation check
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Used by the phase state machine (`SwingPhaseService+StateMachine.swift`). The pose, club and ball
// validators that were here were never called and were removed on 18 Nov 2026.

import Foundation

// MARK: - ValidationResult

/// Result of a validation check
public struct ValidationResult: Sendable {
    /// Whether the validation passed
    public let isValid: Bool

    /// List of validation issues (empty if valid)
    public let issues: [String]

    /// Warning-only issues (doesn't fail validation)
    public var warnings: [String] {
        issues.filter { $0.contains("Low confidence") || $0.contains("Warning") }
    }

    /// Critical issues (fails validation)
    public var errors: [String] {
        issues.filter { !warnings.contains($0) }
    }

    public init(isValid: Bool, issues: [String]) {
        self.isValid = isValid
        self.issues = issues
    }
}
