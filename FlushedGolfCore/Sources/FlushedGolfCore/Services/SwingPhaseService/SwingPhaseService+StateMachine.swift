// MARK: - SwingPhaseService+StateMachine.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// State machine for validating golf swing phase sequences

import Foundation

// MARK: - SwingPhaseStateMachine

/// State machine for validating golf swing phase sequences.
///
/// This validates that swing phases occur in the correct biomechanical order:
/// Address → ToeUp → MidBackswing → Top → MidDownswing → Impact → FollowThrough → Finish
///
/// # Flexibility
/// The state machine allows:
/// - Staying in the same phase (repeated detections)
/// - Skipping intermediate phases (e.g., toeUp to top directly)
/// - Low-confidence detections that don't affect state
///
/// # Usage
/// ```swift
/// var stateMachine = SwingPhaseStateMachine()
/// for detection in detections {
///     let result = stateMachine.process(detection)
///     if case .invalid = result {
///         // Handle invalid transition
///     }
/// }
/// ```
public struct SwingPhaseStateMachine: Sendable {
    // MARK: - Types

    /// Result of processing a phase detection
    public enum TransitionResult: Sendable {
        /// Valid transition
        case valid
        /// Phase stayed the same
        case unchanged
        /// Invalid transition (includes from/to phases)
        case invalid(from: SwingPhase, to: SwingPhase)
        /// Low confidence detection, ignored
        case ignored(reason: String)
    }

    /// Complete validation result for a sequence
    public struct ValidationResult: Sendable {
        /// Whether the overall sequence is valid
        public let isValid: Bool
        /// Number of valid transitions
        public let validTransitions: Int
        /// Number of invalid transitions
        public let invalidTransitions: Int
        /// Details of invalid transitions (frame index, from, to)
        public let violations: [(frameIndex: Int, from: SwingPhase, to: SwingPhase)]
        /// Whether all key phases are present
        public let hasAllKeyPhases: Bool
        /// Missing key phases
        public let missingKeyPhases: [SwingPhase]
        /// Recommended corrected sequence (if corrections applied)
        public let correctedSequence: [SwingPhaseDetection]?
    }

    // MARK: - Configuration

    /// Minimum confidence to consider a detection
    public var minimumConfidence: Float = 0.3

    /// Maximum backward step allowed (for noise tolerance)
    /// 0 = no backward steps allowed
    /// 1 = one step back OK (e.g., top->midBackswing might be noise)
    public var allowedBackwardSteps: Int = 1

    // MARK: - State

    /// Current phase in the state machine
    public private(set) var currentPhase: SwingPhase?

    /// Number of times current phase has been seen consecutively
    public private(set) var currentPhaseCount: Int = 0

    // MARK: - Initialization

    public init(
        minimumConfidence: Float = 0.3,
        allowedBackwardSteps: Int = 1
    ) {
        self.minimumConfidence = minimumConfidence
        self.allowedBackwardSteps = allowedBackwardSteps
    }

    // MARK: - State Machine Operations

    /// Process a single phase detection.
    ///
    /// - Parameter detection: The phase detection to process
    /// - Returns: Result of the transition
    public mutating func process(_ detection: SwingPhaseDetection) -> TransitionResult {
        // Skip low confidence detections
        guard detection.confidence >= minimumConfidence else {
            return .ignored(reason: "Low confidence: \(detection.confidence)")
        }

        let newPhase = detection.phase

        // First detection
        guard let current = currentPhase else {
            currentPhase = newPhase
            currentPhaseCount = 1
            return .valid
        }

        // Same phase
        if newPhase == current {
            currentPhaseCount += 1
            return .unchanged
        }

        // Check if transition is valid
        if current.canTransition(to: newPhase) {
            currentPhase = newPhase
            currentPhaseCount = 1
            return .valid
        }

        // Check if it's a tolerable backward step
        let stepBack = current.rawValue - newPhase.rawValue
        if stepBack > 0, stepBack <= allowedBackwardSteps {
            // Allow small backward steps as noise
            return .ignored(reason: "Backward step within tolerance: \(stepBack)")
        }

        // Invalid transition
        return .invalid(from: current, to: newPhase)
    }

    /// Reset the state machine to initial state
    public mutating func reset() {
        currentPhase = nil
        currentPhaseCount = 0
    }

    // MARK: - Sequence Validation

    /// Validate a complete sequence of detections.
    ///
    /// - Parameters:
    ///   - detections: The phase detections to validate
    ///   - correctIfPossible: Whether to attempt correction of invalid transitions
    /// - Returns: Validation result with details
    public static func validate(
        _ detections: [SwingPhaseDetection],
        correctIfPossible: Bool = false
    ) -> ValidationResult {
        var stateMachine = Self()

        var validCount = 0
        var invalidCount = 0
        var violations: [(frameIndex: Int, from: SwingPhase, to: SwingPhase)] = []
        var correctedDetections: [SwingPhaseDetection] = []

        for detection in detections {
            let result = stateMachine.process(detection)

            switch result {
            case .valid, .unchanged:
                validCount += 1
                correctedDetections.append(detection)

            case let .invalid(from, to):
                invalidCount += 1
                violations.append((detection.frameIndex, from, to))

                if correctIfPossible {
                    // Correct by using the expected next phase based on previous
                    let correctedPhase = from.validNextPhases.min { $0.rawValue < $1.rawValue }
                        ?? from
                    let corrected = SwingPhaseDetection(
                        frameIndex: detection.frameIndex,
                        timestamp: detection.timestamp,
                        phase: correctedPhase,
                        confidence: detection.confidence * 0.5, // Reduce confidence
                        boundingBox: detection.boundingBox,
                        allConfidences: detection.allConfidences
                    )
                    correctedDetections.append(corrected)
                } else {
                    correctedDetections.append(detection)
                }

            case .ignored:
                // Still include in output but don't count as transition
                correctedDetections.append(detection)
            }
        }

        // Check for key phases
        let phasesPresent = Set(detections.map(\.phase))
        let keyPhases: [SwingPhase] = [.address, .top, .impact]
        let missingKey = keyPhases.filter { !phasesPresent.contains($0) }
        let hasAllKey = missingKey.isEmpty

        // Check temporal ordering of key phases
        let isKeyOrderCorrect: Bool = if let addressIdx = detections.firstIndex(where: { $0.phase == .address }),
                                         let topIdx = detections.firstIndex(where: { $0.phase == .top }),
                                         let impactIdx = detections.firstIndex(where: { $0.phase == .impact }) {
            addressIdx < topIdx && topIdx < impactIdx
        } else {
            false
        }

        let isValid = invalidCount == 0 && hasAllKey && isKeyOrderCorrect

        return ValidationResult(
            isValid: isValid,
            validTransitions: validCount,
            invalidTransitions: invalidCount,
            violations: violations,
            hasAllKeyPhases: hasAllKey,
            missingKeyPhases: missingKey,
            correctedSequence: correctIfPossible ? correctedDetections : nil
        )
    }
}
