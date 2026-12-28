// MARK: - AnalysisCacheManager.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Manages loading and caching of swing analysis data.
// Extracted from VideoPlayerViewModel for better separation of concerns.

import CoreMedia
import FlushedGolfCore
import Foundation
import OSLog

private let cacheLogger = Logger(subsystem: "com.flushedgolf.app", category: "AnalysisCache")

// MARK: - AnalysisCacheManager

/// Manages the analysis cache for a recorded swing.
/// Handles loading frame data, poses, club detections, and phase information.
@MainActor
@Observable
final class AnalysisCacheManager {
    // MARK: - Properties

    /// Centralized frame cache containing all analysis results
    private(set) var frameCache: [Int: FrameData] = [:]

    /// Cache version (v1 legacy support removed - all caches are now v2 display space)
    private(set) var cacheVersion: Int = 2

    /// Calculated swing metrics
    private(set) var metrics: SwingMetrics?

    /// Ball flight analysis result
    private(set) var ballFlight: BallFlightResult?

    /// Detected camera view (DTL vs Face-On)
    private(set) var detectedCameraView: DetectedCameraView = .unknown

    /// Camera view detection confidence
    private(set) var cameraViewConfidence: Float = 0

    /// Whether analysis is currently loading
    private(set) var isLoading = false

    /// Error message if loading fails
    var errorMessage: String?

    // MARK: - Cache Configuration

    /// Maximum number of frames to keep with full pixel buffer data.
    /// Frames beyond this limit will have their pixel buffers released.
    /// Set to 0 for no limit (keep all buffers).
    private let maxFramesWithBuffers: Int = 100

    /// Access order for LRU tracking (most recently accessed frame indices)
    @ObservationIgnored
    private var accessOrder: [Int] = []

    // MARK: - Cached Computed Properties

    @ObservationIgnored
    private var cachedPoseKeypoints: [FrameKeypoints] = []

    @ObservationIgnored
    private var cachedPoseKeypointsVersion: Int = -1

    // MARK: - Computed Properties

    /// Whether analysis data is available
    var hasAnalysisData: Bool {
        !frameCache.isEmpty
    }

    /// Whether ball detection data is available
    var hasBallDetectionData: Bool {
        frameCache.values.contains { $0.ball != nil }
    }

    /// Whether ball flight data is available
    var hasBallFlightData: Bool {
        ballFlight != nil
    }

    /// Flattened pose keypoints for all frames (cached)
    var poseKeypoints: [FrameKeypoints] {
        let currentVersion = frameCache.count

        if cachedPoseKeypointsVersion == currentVersion {
            return cachedPoseKeypoints
        }

        let keypoints = frameCache.values
            .sorted { $0.frameIndex < $1.frameIndex }
            .compactMap(\.pose)

        cachedPoseKeypoints = keypoints
        cachedPoseKeypointsVersion = currentVersion

        return keypoints
    }

    /// Shot outcome prediction
    private(set) var shotOutcome: ShotOutcome?

    /// Normative validation result
    private(set) var validationResult: SwingValidationResult?

    /// Pipeline performance metrics (timing, detection rates, per-stage durations)
    private(set) var pipelineMetrics: PipelineMetrics?

    /// Raw Pass 1 club head observations (position, confidence, source) before any
    /// pipeline post-processing. Drawn by the raw-trail developer overlay; the default
    /// trail uses the processed detections in `frameCache`.
    private(set) var rawClubObservations: [Int: RawClubObservation]?

    /// The swing found from the club's own motion (takeaway, top, impact). Nil for analyses saved
    /// before 15 Nov 2026 and for clips with no full swing: then there are no phases and no tempo.
    private(set) var clubSwing: SwingFinder.Swing?

    /// Why no swing was found, for analyses from 18 Nov 2026
    private(set) var swingMiss: SwingFinder.Miss?

    // MARK: - Public Methods

    /// Load analysis data from a recorded swing's persisted data.
    /// JSON decoding is offloaded to a background thread to avoid blocking the UI
    /// (analysis caches can be 500KB-10MB, causing 50-500ms main thread stalls).
    func loadFromSwing(
        posesData: Data?,
        clubsData: Data?,
        phasesData: Data?,
        ballsData: Data?,
        metricsData: Data?,
        poses3DData: Data?,
        analysisResultData: Data?,
        frameRate: Double = 30
    ) async {
        isLoading = true
        defer { isLoading = false }

        // Try V2 architecture first (SwingAnalysisResult) — decode off MainActor
        if let analysisData = analysisResultData {
            do {
                // With no swing found, no phases and no timing (`withoutGuessedPhases`)
                let result = try await Task.detached(priority: .userInitiated) {
                    try JSONDecoder().decode(SwingAnalysisResult.self, from: analysisData).withoutGuessedPhases()
                }.value

                // Assign results on MainActor
                cacheVersion = result.version == 0 ? 1 : result.version
                frameCache = result.frames
                metrics = result.metrics
                clubSwing = result.clubSwing
                swingMiss = result.swingMiss
                ballFlight = result.ballFlight
                shotOutcome = result.shotOutcome
                validationResult = result.validationResult
                pipelineMetrics = result.pipelineMetrics
                rawClubObservations = result.rawClubObservations

                if let view = result.cameraView {
                    detectedCameraView = view
                    cameraViewConfidence = 0.8 // Default confidence for cached results
                }

                // Detect camera view from pose data if not in cache
                if detectedCameraView == .unknown {
                    detectCameraViewFromPoses()
                }

                errorMessage = Self.notice(swing: result.clubSwing, miss: result.swingMiss, error: result.error)

                cacheLogger
                    .info("✅ Loaded V2 analysis cache: \(self.frameCache.count) frames, version \(self.cacheVersion)")
                return
            } catch {
                cacheLogger.warning("Failed to decode V2 analysis result: \(error.localizedDescription)")
            }
        }

        // Fall back to V1 architecture (separate data blobs)
        let hasLegacyData = posesData != nil || clubsData != nil || phasesData != nil || ballsData != nil

        if hasLegacyData {
            loadLegacyData(
                posesData: posesData,
                clubsData: clubsData,
                phasesData: phasesData,
                ballsData: ballsData,
                metricsData: metricsData,
                poses3DData: poses3DData,
                frameRate: frameRate,
                decoder: JSONDecoder()
            )

            // Detect camera view from loaded poses
            detectCameraViewFromPoses()
        } else {
            // No data available at all
            errorMessage = "This swing hasn't been analysed yet. It's analysed when the app next opens; if that fails, import the video again."
            cacheLogger.error("❌ No analysis data available - neither V2 result nor V1 legacy data")
        }
    }

    /// What to say over the video, in golfer words. With no swing found, why and what to change (never
    /// "film closer": the phone may already be too close, which nothing here can tell); with
    /// a swing found, nothing about the body: its measurements are optional, and "too short or
    /// subject is not detected" over a swing whose path and tempo were found misled (18 Nov 2026).
    static func notice(swing: SwingFinder.Swing?, miss: SwingFinder.Miss?, error: SwingAnalysisError?) -> String? {
        if swing != nil {
            guard let error, !bodyOnlyErrors.contains(error.code) else { return nil }
            return error.message
        }
        switch miss {
        case .clubNotFollowed:
            return "No swing found: the club couldn't be followed. Keep the whole club in the picture, in good light."
        case .noFastMotion:
            return "No full swing found: the club never moved at full speed."
        case .noAddress:
            return "No swing found: the clip starts after the takeaway. Start filming with the club resting behind the ball."
        case .noBackswing:
            return "No swing found: the club was lost in the backswing. Keep the whole swing in the picture, in good light."
        case .noImpact:
            return "No swing found: the club was lost before impact. Keep the whole swing in the picture; brighter light helps."
        case .tooQuick:
            return "No swing found: the movement was too quick for a downswing. Film the whole swing in slow motion."
        case nil:
            // Analysed before 18 Nov 2026, when the reason wasn't kept
            return "No swing found in this clip. Import it again to look for the swing with the latest analysis."
        }
    }

    /// Problems with the body measurements only (`PipelineStageBiomechanics`)
    private static let bodyOnlyErrors: Set<String> = ["INSUFFICIENT_FRAMES", "POSE3D_FAILED", "THERMAL_SKIP_3D"]

    /// Detect camera view (DTL vs Face-On) from pose data
    private func detectCameraViewFromPoses() {
        let poseFrames = frameCache.values
            .filter { $0.pose != nil }
            .sorted { $0.frameIndex < $1.frameIndex }
            .compactMap(\.pose)

        guard poseFrames.count >= 5 else { return }

        let detector = CameraViewDetector()
        let result = detector.detectView(from: poseFrames)

        detectedCameraView = result.view
        cameraViewConfidence = result.confidence
    }

    /// Find the closest frame data for a given timestamp
    func findFrame(at timestamp: TimeInterval, tolerance: TimeInterval = 0.016) -> FrameData? {
        guard !frameCache.isEmpty else { return nil }

        return frameCache.values.min {
            abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp)
        }
    }

    /// Get frame data for a specific frame index.
    /// Tracks access for LRU management.
    func frame(at index: Int) -> FrameData? {
        if let frame = frameCache[index] {
            recordAccess(index)
            return frame
        }
        return nil
    }

    /// Get all club detections sorted by frame index
    func sortedClubDetections() -> [ClubDetection] {
        frameCache.values
            .sorted { $0.frameIndex < $1.frameIndex }
            .compactMap(\.club)
    }

    /// Get all phase detections sorted by frame index
    func sortedPhaseDetections() -> [SwingPhaseDetection] {
        frameCache.values
            .sorted { $0.frameIndex < $1.frameIndex }
            .compactMap(\.phase)
    }

    /// Clear the frame cache and reset all state
    func clearCache() {
        frameCache.removeAll()
        accessOrder.removeAll()
        cachedPoseKeypoints.removeAll()
        cachedPoseKeypointsVersion = -1
        metrics = nil
        ballFlight = nil
        shotOutcome = nil
        validationResult = nil
        pipelineMetrics = nil
        rawClubObservations = nil
        clubSwing = nil
        swingMiss = nil
        errorMessage = nil
        cacheLogger.info("🗑️ Cache cleared")
    }

    /// Memory pressure response - release pixel buffers for non-recent frames
    func reduceMemoryFootprint() {
        guard maxFramesWithBuffers > 0, accessOrder.count > maxFramesWithBuffers else { return }

        // Keep only the most recently accessed frames with pixel buffers
        let framesToRelease = Set(accessOrder.dropFirst(maxFramesWithBuffers))

        for index in framesToRelease {
            guard let frame = frameCache[index], frame.pixelBuffer != nil else { continue }
            frameCache[index] = frame.strippingPixelBuffer()
        }

        cacheLogger
            .info("📉 Released pixel buffers for \(framesToRelease.count) frames (keeping \(self.maxFramesWithBuffers))")
    }

    // MARK: - LRU Tracking

    /// Record frame access for LRU ordering
    private func recordAccess(_ index: Int) {
        // Move to front if already in list
        if let existingIdx = accessOrder.firstIndex(of: index) {
            accessOrder.remove(at: existingIdx)
        }
        accessOrder.insert(index, at: 0)
    }

    // MARK: - Private Methods

    private func loadLegacyData(
        posesData: Data?,
        clubsData: Data?,
        phasesData: Data?,
        ballsData: Data?,
        metricsData: Data?,
        poses3DData: Data?,
        frameRate: Double,
        decoder: JSONDecoder
    ) {
        // Note: Legacy data was V1 (raw frame space) but we treat it as V2 since
        // v1 support has been removed. Any remaining v1 caches will have incorrect
        // coordinates, but the app is not released so this is acceptable.
        cacheVersion = 2

        var poses: [FrameKeypoints] = []
        var clubs: [ClubDetection] = []
        var phases: [SwingPhaseDetection] = []
        var balls: [BallDetection] = []
        var poses3D: [FrameKeypoints3D] = []

        // Decode each data type
        if let data = posesData {
            do {
                poses = try decoder.decode([FrameKeypoints].self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode poses: \(error.localizedDescription)")
            }
        }

        if let data = clubsData {
            do {
                clubs = try decoder.decode([ClubDetection].self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode clubs: \(error.localizedDescription)")
            }
        }

        if let data = phasesData {
            do {
                phases = try decoder.decode([SwingPhaseDetection].self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode phases: \(error.localizedDescription)")
            }
        }

        if let data = ballsData {
            do {
                balls = try decoder.decode([BallDetection].self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode balls: \(error.localizedDescription)")
            }
        }

        if let data = poses3DData {
            do {
                poses3D = try decoder.decode([FrameKeypoints3D].self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode 3D poses: \(error.localizedDescription)")
            }
        }

        if let data = metricsData {
            do {
                metrics = try decoder.decode(SwingMetrics.self, from: data)
            } catch {
                cacheLogger.warning("Failed to decode metrics: \(error.localizedDescription)")
            }
        }

        // Build unified frame cache from legacy data
        buildFrameCache(
            poses: poses,
            clubs: clubs,
            phases: phases,
            balls: balls,
            poses3D: poses3D,
            frameRate: frameRate
        )

        // Check if we actually loaded any data
        if frameCache.isEmpty, poses.isEmpty, clubs.isEmpty, phases.isEmpty, balls.isEmpty {
            errorMessage = "Analysis data could not be loaded. Please re-analyze the swing."
            cacheLogger.error("❌ Failed to load any analysis data from legacy cache")
        } else {
            cacheLogger.info("✅ Loaded V1 legacy cache: \(self.frameCache.count) frames")
        }
    }

    private func buildFrameCache(
        poses: [FrameKeypoints],
        clubs: [ClubDetection],
        phases: [SwingPhaseDetection],
        balls: [BallDetection],
        poses3D: [FrameKeypoints3D],
        frameRate: Double
    ) {
        // Index all data by frame
        let posesByFrame = Dictionary(poses.map { ($0.frameIndex, $0) }, uniquingKeysWith: { $1 })
        let clubsByFrame = Dictionary(clubs.map { ($0.frameIndex, $0) }, uniquingKeysWith: { $1 })
        let phasesByFrame = Dictionary(phases.map { ($0.frameIndex, $0) }, uniquingKeysWith: { $1 })
        let ballsByFrame = Dictionary(balls.map { ($0.frameIndex, $0) }, uniquingKeysWith: { $1 })
        let poses3DByFrame = Dictionary(poses3D.map { ($0.frameIndex, $0) }, uniquingKeysWith: { $1 })

        // Collect all unique frame indices
        let allFrameIndices = Set(
            poses.map(\.frameIndex) +
                clubs.map(\.frameIndex) +
                phases.map(\.frameIndex) +
                balls.map(\.frameIndex) +
                poses3D.map(\.frameIndex)
        )

        // Build frame cache
        for frameIndex in allFrameIndices {
            let pose = posesByFrame[frameIndex]
            let club = clubsByFrame[frameIndex]
            let phase = phasesByFrame[frameIndex]
            let ball = ballsByFrame[frameIndex]
            let pose3D = poses3DByFrame[frameIndex]

            let timestamp = pose?.timestamp ?? club?.timestamp ?? phase?.timestamp ?? ball?.timestamp ?? 0

            frameCache[frameIndex] = FrameData(
                frameIndex: frameIndex,
                timestamp: timestamp,
                presentationTime: CMTime(seconds: timestamp, preferredTimescale: 600),
                pixelBuffer: nil,
                frameRate: frameRate,
                pose: pose,
                pose3D: pose3D,
                club: club,
                phase: phase,
                ball: ball
            )
        }
    }

    // MARK: - Frame Cache Update Methods

    /// Update a frame's 3D pose data (used during biomechanics analysis)
    func updateFrame(at index: Int, pose3D: FrameKeypoints3D) {
        guard var existing = frameCache[index] else { return }
        existing.pose3D = pose3D
        frameCache[index] = existing
    }

    /// Update metrics (used after biomechanics analysis)
    func updateMetrics(_ newMetrics: SwingMetrics) {
        metrics = newMetrics
    }
}
