// MARK: - SwingHistory.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Version: V1 - Core swing history tracking
// V2: Add session-based grouping and practice mode detection
// V3: Add multi-device sync and cloud backup

import Foundation

// MARK: - SwingSession

/// A single swing analysis session
public struct SwingSession: Identifiable, Codable, Sendable {
    /// Unique identifier
    public let id: UUID

    /// When the swing was recorded
    public let date: Date

    /// Source video URL (local file)
    public let videoURL: URL?

    /// Computed metrics for this swing
    public let metrics: SwingMetrics?

    /// Detected faults
    public let detectedFaults: [SwingFault]

    /// Coaching insights generated
    public let insights: [CoachingInsight]

    /// Club used (if known)
    public let clubType: ClubType?

    /// Optional notes from user
    public var userNotes: String?

    /// Duration of the video analyzed
    public let videoDuration: TimeInterval?

    /// Number of frames analyzed
    public let framesAnalyzed: Int?

    public init(
        date: Date = Date(),
        videoURL: URL? = nil,
        metrics: SwingMetrics? = nil,
        detectedFaults: [SwingFault] = [],
        insights: [CoachingInsight] = [],
        clubType: ClubType? = nil,
        userNotes: String? = nil,
        videoDuration: TimeInterval? = nil,
        framesAnalyzed: Int? = nil
    ) {
        self.id = UUID()
        self.date = date
        self.videoURL = videoURL
        self.metrics = metrics
        self.detectedFaults = detectedFaults
        self.insights = insights
        self.clubType = clubType
        self.userNotes = userNotes
        self.videoDuration = videoDuration
        self.framesAnalyzed = framesAnalyzed
    }
}

// MARK: - ClubType

/// Golf club types for session tagging
public enum ClubType: String, Codable, CaseIterable, Sendable {
    case driver
    case wood3 = "3_wood"
    case wood5 = "5_wood"
    case hybrid
    case iron3 = "3_iron"
    case iron4 = "4_iron"
    case iron5 = "5_iron"
    case iron6 = "6_iron"
    case iron7 = "7_iron"
    case iron8 = "8_iron"
    case iron9 = "9_iron"
    case pitchingWedge = "pitching_wedge"
    case gapWedge = "gap_wedge"
    case sandWedge = "sand_wedge"
    case lobWedge = "lob_wedge"
    case putter
    case unknown

    public var displayName: String {
        switch self {
        case .driver: "Driver"
        case .wood3: "3 Wood"
        case .wood5: "5 Wood"
        case .hybrid: "Hybrid"
        case .iron3: "3 Iron"
        case .iron4: "4 Iron"
        case .iron5: "5 Iron"
        case .iron6: "6 Iron"
        case .iron7: "7 Iron"
        case .iron8: "8 Iron"
        case .iron9: "9 Iron"
        case .pitchingWedge: "Pitching Wedge"
        case .gapWedge: "Gap Wedge"
        case .sandWedge: "Sand Wedge"
        case .lobWedge: "Lob Wedge"
        case .putter: "Putter"
        case .unknown: "Unknown"
        }
    }

    /// Map from YOLO v4 model class index to a broad ClubType category.
    ///
    /// Model classes: 0=driver, 1=iron, 2=wedge, 3=putter.
    /// Returns a representative type for each category (iron7 for irons,
    /// pitchingWedge for wedges). Specific club selection requires user input.
    public static func fromModelClassIndex(_ index: Int) -> ClubType? {
        switch index {
        case 0: .driver
        case 1: .iron7 // Generic iron (model doesn't distinguish iron numbers)
        case 2: .pitchingWedge // Generic wedge
        case 3: .putter
        default: nil
        }
    }

    /// Broad category name matching the v4 model's 4-class output.
    public var modelCategoryName: String {
        switch self {
        case .driver: "driver"
        case .wood3, .wood5, .hybrid: "driver" // Woods/hybrids closest to driver category
        case .iron3, .iron4, .iron5, .iron6, .iron7, .iron8, .iron9: "iron"
        case .pitchingWedge, .gapWedge, .sandWedge, .lobWedge: "wedge"
        case .putter: "putter"
        case .unknown: "unknown"
        }
    }

    /// Standard club length in meters for 3D tracking
    public var standardLengthMeters: Float {
        switch self {
        case .driver: 1.143 // 45"
        case .wood3, .wood5: 1.092 // 43"
        case .hybrid: 1.016 // 40"
        case .iron3, .iron4, .iron5: 0.991 // 39"
        case .iron6, .iron7: 0.940 // 37"
        case .iron8, .iron9: 0.914 // 36"
        case .pitchingWedge, .gapWedge, .sandWedge, .lobWedge: 0.889 // 35"
        case .putter: 0.864 // 34"
        case .unknown: 0.940 // Default to mid-iron
        }
    }
}

