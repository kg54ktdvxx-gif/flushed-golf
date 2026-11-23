// MARK: - ShotShape.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Shot shape classification for ball flight and fitting.

import Foundation

// MARK: - ShotShape

/// Classification of ball flight curve.
///
/// Shot shape is determined by launch direction and curve amount,
/// based on club path and face angle at impact.
public enum ShotShape: String, Codable, CaseIterable, Sendable {
    case straight
    case fade
    case draw
    case slice
    case hook
    case push
    case pull
    case pushFade = "push_fade"
    case pushDraw = "push_draw"
    case pullFade = "pull_fade"
    case pullDraw = "pull_draw"

    /// Display name for UI
    public var displayName: String {
        switch self {
        case .straight: "Straight"
        case .fade: "Fade"
        case .draw: "Draw"
        case .slice: "Slice"
        case .hook: "Hook"
        case .push: "Push"
        case .pull: "Pull"
        case .pushFade: "Push Fade"
        case .pushDraw: "Push Draw"
        case .pullFade: "Pull Fade"
        case .pullDraw: "Pull Draw"
        }
    }

    /// Emoji representation for quick visual
    public var emoji: String {
        switch self {
        case .straight: "➡️"
        case .fade, .pushFade: "↗️"
        case .draw, .pullDraw: "↖️"
        case .slice: "⤴️"
        case .hook: "⤵️"
        case .push: "↘️"
        case .pull: "↙️"
        case .pushDraw: "↪️"
        case .pullFade: "↩️"
        }
    }

    /// Whether this is a controlled shape (fade/draw) vs problematic (slice/hook)
    public var isControlled: Bool {
        switch self {
        case .straight, .fade, .draw:
            true

        case .slice, .hook:
            false

        case .push, .pull, .pushFade, .pushDraw, .pullFade, .pullDraw:
            true
        }
    }

    /// Typical miss pattern for golfers
    public var missPattern: String {
        switch self {
        case .straight: "Centered"
        case .fade: "Slight right (RH golfer)"
        case .draw: "Slight left (RH golfer)"
        case .slice: "Hard right (RH golfer)"
        case .hook: "Hard left (RH golfer)"
        case .push: "Right of target, straight"
        case .pull: "Left of target, straight"
        case .pushFade: "Starts right, curves right"
        case .pushDraw: "Starts right, curves left"
        case .pullFade: "Starts left, curves right"
        case .pullDraw: "Starts left, curves left"
        }
    }

    /// Classify shot shape from launch direction and curve
    /// - Parameters:
    ///   - launchDirection: Initial direction in degrees (positive = right)
    ///   - lateralDeviation: Final deviation from target (positive = right)
    ///   - curveAmount: Amount of curve in degrees
    /// - Returns: Classified shot shape
    public static func classify(
        launchDirection: Float,
        lateralDeviation: Float,
        curveAmount: Float
    ) -> Self {
        let startRight = launchDirection > 2
        let startLeft = launchDirection < -2
        let curvesRight = curveAmount > 3
        let curvesLeft = curveAmount < -3

        // Straight shot
        if abs(launchDirection) <= 2, abs(lateralDeviation) <= 5 {
            return .straight
        }

        // Started right
        if startRight {
            if curvesLeft { return .pushDraw }
            if curvesRight { return .pushFade }
            return .push
        }

        // Started left
        if startLeft {
            if curvesRight { return .pullFade }
            if curvesLeft { return .pullDraw }
            return .pull
        }

        // Started straight
        if curvesRight {
            return abs(curveAmount) > 10 ? .slice : .fade
        }
        if curvesLeft {
            return abs(curveAmount) > 10 ? .hook : .draw
        }

        return .straight
    }
}
