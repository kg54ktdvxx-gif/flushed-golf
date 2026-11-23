// MARK: - Logger.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Centralized logging using os.Logger for production-quality debugging

import OSLog

/// Centralized logging for FlushedGolfCore
public enum FGLog {
    // MARK: - Subsystem

    private static let subsystem = "com.flushedgolf.core"

    // MARK: - Category Loggers

    /// ML model loading and inference
    public static let ml = Logger(subsystem: subsystem, category: "ml")

    /// Ball detection and tracking
    public static let ball = Logger(subsystem: subsystem, category: "ball")

    /// Club detection service
    public static let club = Logger(subsystem: subsystem, category: "club")

    /// Swing phase detection
    public static let phase = Logger(subsystem: subsystem, category: "phase")

    /// Ball flight trajectory
    public static let flight = Logger(subsystem: subsystem, category: "flight")

    /// Biomechanics analysis
    public static let bio = Logger(subsystem: subsystem, category: "biomechanics")

    /// Equipment fitting
    public static let fitting = Logger(subsystem: subsystem, category: "fitting")

    /// Video processing
    public static let video = Logger(subsystem: subsystem, category: "video")

    /// Pipeline orchestration and flow control
    public static let pipeline = Logger(subsystem: subsystem, category: "pipeline")

    /// Weather conditions and range finder
    public static let weather = Logger(subsystem: subsystem, category: "weather")

    /// Optical flow and VTFrameProcessor operations
    public static let flow = Logger(subsystem: subsystem, category: "opticalFlow")

    /// General/uncategorized
    public static let general = Logger(subsystem: subsystem, category: "general")

    // MARK: - Signpost Logs (for Instruments profiling)

    /// Signpost log for pipeline performance intervals
    public static let pipelineSignpost = OSSignposter(subsystem: subsystem, category: "pipeline")

    /// Signpost log for ML inference intervals
    public static let mlSignpost = OSSignposter(subsystem: subsystem, category: "ml")

    /// Signpost log for video/playback performance
    public static let videoSignpost = OSSignposter(subsystem: subsystem, category: "video")
}
