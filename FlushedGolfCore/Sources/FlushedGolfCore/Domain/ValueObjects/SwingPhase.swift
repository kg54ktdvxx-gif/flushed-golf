// MARK: - SwingPhase.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import CoreGraphics
import Foundation

/// Golf swing phases based on 8-event annotation scheme.
public enum SwingPhase: Int, CaseIterable, Codable, Sendable {
    case address = 1
    case toeUp = 2 // Early backswing - club parallel to ground
    case midBackswing = 3
    case top = 4 // Top of backswing
    case midDownswing = 5
    case impact = 6
    case followThrough = 7
    case finish = 8
    case background = 0 // No swing detected (before/after swing)

    /// Phase labels in ML model output order (index 0 = background, 1 = address, ..., 8 = finish).
    /// Used by CNN and TCN post-processors to map model output indices to SwingPhase values.
    /// This is the SINGLE SOURCE OF TRUTH for phase label ordering — do not duplicate elsewhere.
    public static let modelOutputOrder: [SwingPhase] = [
        .background, .address, .toeUp, .midBackswing, .top,
        .midDownswing, .impact, .followThrough, .finish
    ]

    /// Display name for UI
    public var displayName: String {
        switch self {
        case .address: "Address"
        case .toeUp: "Toe Up"
        case .midBackswing: "Mid Backswing"
        case .top: "Top"
        case .midDownswing: "Mid Downswing"
        case .impact: "Impact"
        case .followThrough: "Follow Through"
        case .finish: "Finish"
        case .background: "Background"
        }
    }

    /// Short description of this phase
    public var description: String {
        switch self {
        case .address:
            "Setup position before the swing begins"
        case .toeUp:
            "Early backswing - club shaft parallel to ground"
        case .midBackswing:
            "Halfway through backswing rotation"
        case .top:
            "Maximum backswing rotation - transition point"
        case .midDownswing:
            "Halfway through downswing - club dropping"
        case .impact:
            "Club contacts ball - critical moment"
        case .followThrough:
            "Post-impact extension through the ball"
        case .finish:
            "Final balanced position"
        case .background:
            "No swing phase detected"
        }
    }

    /// Whether this phase is part of the backswing
    public var isBackswing: Bool {
        switch self {
        case .address, .toeUp, .midBackswing, .top:
            true
        default:
            false
        }
    }

    /// Whether this phase is part of the downswing
    public var isDownswing: Bool {
        switch self {
        case .midDownswing, .impact:
            true
        default:
            false
        }
    }

    /// Whether this phase involves fast club/body motion where temporal density matters.
    /// During these phases club head speed exceeds ~60mph and frame skipping should be reduced.
    public var isFastMotion: Bool {
        switch self {
        case .midDownswing, .impact, .followThrough:
            true
        default:
            false
        }
    }

    /// Whether this is a key phase for metric calculation
    public var isKeyPhase: Bool {
        switch self {
        case .address, .top, .impact, .finish:
            true
        default:
            false
        }
    }

    /// Initialize from model label (e.g., "address", "impact")
    public init?(modelLabel: String) {
        let label = modelLabel.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        switch label {
        case "address": self = .address
        case "toe_up", "toeup", "toe-up": self = .toeUp
        case "mid_backswing", "midbackswing", "mid-back": self = .midBackswing
        case "top": self = .top
        case "mid_downswing", "middownswing", "mid-down": self = .midDownswing
        case "impact": self = .impact
        case "follow_through", "followthrough", "mid-follow": self = .followThrough
        case "finish": self = .finish
        case "background": self = .background
        default: return nil
        }
    }

    /// Allowed next phases in a valid golf swing sequence
    public var validNextPhases: Set<SwingPhase> {
        switch self {
        case .background: [.background, .address] // Can transition to address
        case .address: [.address, .toeUp, .midBackswing, .top]
        case .toeUp: [.toeUp, .midBackswing, .top]
        case .midBackswing: [.midBackswing, .top, .midDownswing]
        case .top: [.top, .midDownswing, .impact]
        case .midDownswing: [.midDownswing, .impact, .followThrough]
        case .impact: [.impact, .followThrough, .finish]
        case .followThrough: [.followThrough, .finish]
        case .finish: [.finish, .background] // Can transition to background
        }
    }

    /// Whether this phase can transition to another phase
    public func canTransition(to next: SwingPhase) -> Bool {
        validNextPhases.contains(next)
    }

    /// Color associated with this phase for visualization
    public var trailColor: CGColor {
        switch self {
        case .background:
            CGColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 0.3) // Dark gray
        case .address:
            CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 0.5)
        case .toeUp, .midBackswing:
            CGColor(red: 0.0, green: 1.0, blue: 1.0, alpha: 0.8) // Cyan
        case .top:
            CGColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0) // Blue
        case .midDownswing, .impact:
            CGColor(red: 1.0, green: 0.5, blue: 0.0, alpha: 1.0) // Orange
        case .followThrough, .finish:
            CGColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 0.8) // Red
        }
    }
}
