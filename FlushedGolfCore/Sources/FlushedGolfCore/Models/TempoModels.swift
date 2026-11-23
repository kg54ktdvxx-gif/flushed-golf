// MARK: - TempoModels.swift

// FlushedGolf - Tempo Training Feature
// Shared models for tempo practice across iOS and watchOS

import Foundation

// MARK: - ShotCategory

public enum ShotCategory: String, Codable, CaseIterable, Sendable {
    case driver = "Driver"
    case woods = "Fairway Woods"
    case irons = "Irons"
    case wedges = "Wedges"
    case shortGame = "Short Game"
    case putting = "Putting"

    public var icon: String {
        switch self {
        case .driver: "figure.golf"
        case .woods: "leaf.fill"
        case .irons: "7.circle.fill"
        case .wedges: "arrow.down.right"
        case .shortGame: "arrow.up.right"
        case .putting: "circle.circle"
        }
    }
}

// MARK: - SpeedLevel

// Research basis: Tour Tempo by John Novosel - frame-by-frame analysis of PGA Tour pros
// showed consistent 3:1 backswing-to-downswing ratio across all clubs.
// Frame counts are measured at 30fps video (standard for broadcast golf coverage).
// Examples: Tiger Woods (21/7), Ernie Els (27/9), Nick Price (18/6)

public enum SpeedLevel: String, Codable, CaseIterable, Sendable {
    case beginner2 // 33/11 frames = 1.467 sec total (easiest)
    case beginner1 // 30/10 frames = 1.333 sec total
    case slow // 27/9 frames = 1.2 sec total
    case medium // 24/8 frames = 1.067 sec total
    case standard // 21/7 frames = 0.933 sec total (tour average)
    case fast // 18/6 frames = 0.8 sec total

    /// Backswing frame count at 30fps
    public var backswingFrames: Int {
        switch self {
        case .beginner2: 33
        case .beginner1: 30
        case .slow: 27
        case .medium: 24
        case .standard: 21
        case .fast: 18
        }
    }

    /// Downswing frame count at 30fps
    public var downswingFrames: Int {
        switch self {
        case .beginner2: 11
        case .beginner1: 10
        case .slow: 9
        case .medium: 8
        case .standard: 7
        case .fast: 6
        }
    }

    /// Total swing time in seconds (calculated from frames at 30fps)
    public var totalTime: Double {
        Double(backswingFrames + downswingFrames) / 30.0
    }

    public var displayName: String {
        switch self {
        case .beginner2: "Beginner"
        case .beginner1: "Easy"
        case .slow: "Slow"
        case .medium: "Medium"
        case .standard: "Tour Pro"
        case .fast: "Fast"
        }
    }

    /// Tour Tempo frame notation (backswing frames / downswing frames at 30fps)
    public var tourTempoNotation: String {
        switch self {
        case .beginner2: "33/11"
        case .beginner1: "30/10"
        case .slow: "27/9"
        case .medium: "24/8"
        case .standard: "21/7"
        case .fast: "18/6"
        }
    }

    /// Short description for compact UI
    public var shortName: String {
        switch self {
        case .beginner2: "BEG"
        case .beginner1: "EASY"
        case .slow: "SLO"
        case .medium: "MED"
        case .standard: "TOUR"
        case .fast: "FST"
        }
    }

    /// BPM for the speed level (full swing cycle = one beat)
    public var bpm: Int {
        let total = Double(backswingFrames + downswingFrames) / 30.0
        guard total > 0 else { return 0 }
        return Int(round(60.0 / total))
    }

    /// Description for the speed level
    public var description: String {
        switch self {
        case .beginner2: "Very slow pace for learning the basics"
        case .beginner1: "Relaxed pace for building consistency"
        case .slow: "Comfortable pace for most amateurs"
        case .medium: "Moderate pace for experienced players"
        case .standard: "Tour professional tempo"
        case .fast: "Quick tempo for aggressive players"
        }
    }
}

// MARK: - TempoPreset

public struct TempoPreset: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let icon: String
    public let category: ShotCategory
    public let ratio: Double // 3.0 for 3:1, 2.0 for 2:1
    public var speedLevel: SpeedLevel

    /// Computed timing (in seconds) - derived directly from frame counts for accuracy
    /// Note: For 3:1 ratio presets, these match the SpeedLevel frame counts exactly.
    /// For 2:1 ratio presets (pitch, chip, putt), we scale proportionally.
    public var backswingTime: Double {
        Double(backswingFrames) / 30.0
    }

    public var downswingTime: Double {
        Double(downswingFrames) / 30.0
    }

    public var totalSwingTime: Double {
        backswingTime + downswingTime
    }

    public var ratioDisplay: String {
        "\(Int(ratio)):1"
    }

    /// Beats per minute — tempo expressed as a metronome BPM
    /// One "beat" = one full swing cycle (backswing + downswing)
    /// Formula: BPM = 60 / totalSwingTime
    public var bpm: Int {
        guard totalSwingTime > 0 else { return 0 }
        return Int(round(60.0 / totalSwingTime))
    }

    /// Backswing frames at 30fps - scaled by ratio if not 3:1
    public var backswingFrames: Int {
        if ratio == 3.0 {
            // Full swing: use exact Tour Tempo frame counts
            return speedLevel.backswingFrames
        } else {
            // Short game (2:1 ratio): recalculate proportionally
            let totalFrames = speedLevel.backswingFrames + speedLevel.downswingFrames
            return Int(round(Double(totalFrames) * (ratio / (ratio + 1))))
        }
    }

    /// Downswing frames at 30fps - scaled by ratio if not 3:1
    public var downswingFrames: Int {
        if ratio == 3.0 {
            // Full swing: use exact Tour Tempo frame counts
            return speedLevel.downswingFrames
        } else {
            // Short game (2:1 ratio): recalculate proportionally
            let totalFrames = speedLevel.backswingFrames + speedLevel.downswingFrames
            return Int(round(Double(totalFrames) * (1 / (ratio + 1))))
        }
    }

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String,
        category: ShotCategory,
        ratio: Double,
        speedLevel: SpeedLevel
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.category = category
        self.ratio = ratio
        self.speedLevel = speedLevel
    }
}

// MARK: - Default Presets

extension TempoPreset {
    public static let defaultPresets: [TempoPreset] = [
        TempoPreset(
            name: "Driver",
            icon: "figure.golf",
            category: .driver,
            ratio: 3.0,
            speedLevel: .standard
        ),
        TempoPreset(
            name: "Irons",
            icon: "7.circle.fill",
            category: .irons,
            ratio: 3.0,
            speedLevel: .standard
        ),
        TempoPreset(
            name: "Wedges",
            icon: "arrow.down.right",
            category: .wedges,
            ratio: 3.0,
            speedLevel: .medium
        ),
        TempoPreset(
            name: "Pitch",
            icon: "arrow.up.right",
            category: .shortGame,
            ratio: 2.0,
            speedLevel: .slow
        ),
        TempoPreset(
            name: "Chip",
            icon: "arrow.up.forward",
            category: .shortGame,
            ratio: 2.0,
            speedLevel: .slow
        ),
        TempoPreset(
            name: "Putt",
            icon: "circle.circle",
            category: .putting,
            ratio: 2.0,
            speedLevel: .beginner1
        )
    ]

    public static let watchPresets: [TempoPreset] = [
        TempoPreset(
            name: "Driver",
            icon: "figure.golf",
            category: .driver,
            ratio: 3.0,
            speedLevel: .standard
        ),
        TempoPreset(
            name: "Irons",
            icon: "7.circle.fill",
            category: .irons,
            ratio: 3.0,
            speedLevel: .standard
        ),
        TempoPreset(
            name: "Wedges",
            icon: "arrow.down.right",
            category: .wedges,
            ratio: 3.0,
            speedLevel: .medium
        ),
        TempoPreset(
            name: "Pitch",
            icon: "arrow.up.right",
            category: .shortGame,
            ratio: 2.0,
            speedLevel: .slow
        )
    ]
}

// MARK: - TempoBeat

public enum TempoBeat: Int, CaseIterable, Sendable {
    case none = 0
    case start = 1 // Begin backswing
    case top = 2 // Top of backswing
    case impact = 3 // Ball strike

    public var label: String {
        switch self {
        case .none: ""
        case .start: "START"
        case .top: "TOP"
        case .impact: "HIT"
        }
    }

    public var description: String {
        switch self {
        case .none: ""
        case .start: "Take it back"
        case .top: "Transition"
        case .impact: "Strike!"
        }
    }
}
