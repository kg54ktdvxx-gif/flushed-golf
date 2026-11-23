// MARK: - TrailAccuracyTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Trail accuracy tests: run the full pipeline on 240fps ground truth videos
// and compare detected club head positions against human-annotated positions.
//
// Tests three axes:
// 1. Position accuracy — how close are detections to ground truth?
// 2. Coverage — what % of annotated frames have a pipeline detection?
// 3. Phase boundary accuracy — do pipeline phase transitions match GT?
//
// Ground truth: TestVideos/GroundTruth/*_clubhead_gt.json (tracked in git)
// Videos: TestVideoCatalog.testFootageDirectory (TestVideos/ or $FLUSHEDGOLF_TEST_VIDEOS;
//         the clips are gitignored, so the whole suite is skipped when none match a GT file)
//
// Run: swift test --filter TrailAccuracyTests

import AVFoundation
import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - TrailAccuracyTests

@Suite(
    "Trail Accuracy Tests",
    .enabled(
        if: TrailAccuracyFootage.isAvailable,
        "No test video matches a TestVideos/GroundTruth/*_clubhead_gt.json file. \(TestFootage.enableHint)"
    )
)
struct TrailAccuracyTests {
    // MARK: - Configuration

    enum Thresholds {
        /// Maximum normalized distance for a detection to count as "correct"
        #if os(iOS)
        static let positionTolerance: CGFloat = 0.05 // 5% — tight, ANE helps
        #else
        static let positionTolerance: CGFloat = 0.08 // 8% — matches MLRegressionTests, no ANE on macOS
        #endif

        /// Minimum % of GT visible frames that must have a pipeline detection.
        /// Note: At 240fps with skip=7, the pipeline only processes 1/8th of frames,
        /// so coverage against GT is inherently low (~12% max theoretical).
        #if os(iOS)
        static let minCoverage: Float = 0.04 // ~4% = pipeline processes 12% of frames × ~40% detection rate
        #else
        static let minCoverage: Float = 0.03
        #endif

        /// Minimum % of frames within position tolerance (among detected frames)
        #if os(iOS)
        static let minPositionAccuracy: Float = 0.50
        #else
        static let minPositionAccuracy: Float = 0.10 // macOS: no ANE, CGImage artifacts
        #endif

        /// Maximum frame error for phase transitions (at 240fps, ±10 frames = ±42ms)
        static let phaseTransitionTolerance = 10

        /// Minimum smoothness score (1.0 = perfectly smooth, lower = jittery)
        static let minSmoothness: Float = 0.60
    }

    // MARK: - Per-Video Result

    private struct VideoResult {
        let videoName: String
        let clubType: String
        let gtFrames: Int
        let detectedFrames: Int
        let withinTolerance: Int
        let totalPositionError: CGFloat
        let phaseResults: [PhaseResult]
        let smoothnessScore: Float
        /// Per-source breakdown: count + summed error against GT for each tier.
        /// Lets us see which tier (.yolo, .visionTracker, .opticalFlow, etc.) is
        /// contributing the worst drift — added by W1.5.
        let perSource: [ClubDetectionSource: (count: Int, totalError: CGFloat)]

        var coverage: Float {
            gtFrames > 0 ? Float(detectedFrames) / Float(gtFrames) : 0
        }

        var positionAccuracy: Float {
            detectedFrames > 0 ? Float(withinTolerance) / Float(detectedFrames) : 0
        }

        var meanError: CGFloat {
            detectedFrames > 0 ? totalPositionError / CGFloat(detectedFrames) : 0
        }
    }

    private struct PhaseResult {
        let phaseName: String
        let gtFrame: Int
        let detectedFrame: Int?
        let frameError: Int?
    }

    // MARK: - Video/GT Discovery

    /// See `TrailAccuracyFootage` (file scope, so the `@Suite` trait can reference it).
    private var gtDirectory: URL { TrailAccuracyFootage.gtDirectory }

    private func discoverGTFiles() -> [URL] {
        TrailAccuracyFootage.discoverGTFiles()
    }

    private func loadGT(from url: URL) throws -> ClubHeadGT {
        try TrailAccuracyFootage.loadGT(from: url)
    }

    private func videoURL(for gt: ClubHeadGT) -> URL? {
        TrailAccuracyFootage.videoURL(for: gt)
    }

    // MARK: - Pipeline Execution

    private func runPipeline(
        on videoURL: URL,
        clubType: ClubType = .unknown,
        physicsFilterEnabled: Bool = true
    ) async throws -> SwingAnalysisResult {
        // Use the same production pipeline the app uses — auto-selects
        // YOLOPoseClubDetectionService (keypoint) over YOLOClubDetectionService (segmentation)
        let pipeline = try SwingAnalysisPipeline.makeProductionPipeline()

        let source = AssetReaderFrameSource(url: videoURL)
        let meta = try await loadVideoMetadata(url: videoURL)

        return try await pipeline.analyze(
            source: source,
            frameRate: meta.frameRate,
            clubType: clubType,
            displayOrientation: meta.orientation,
            completionConfig: .disabled,
            physicsFilterEnabled: physicsFilterEnabled
        )
    }

    private func loadVideoMetadata(url: URL) async throws
        -> (frameRate: Double, duration: TimeInterval, orientation: VideoOrientation)
    {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw NSError(domain: "TrailAccuracyTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }

        let frameRate = try await Double(videoTrack.load(.nominalFrameRate))
        let duration = try await asset.load(.duration).seconds
        let transform = try await videoTrack.load(.preferredTransform)

        let angle = atan2(transform.b, transform.a)
        let orientation: VideoOrientation = if abs(angle) < 0.1 {
            .landscapeRight
        } else if abs(angle - .pi / 2) < 0.1 {
            .portrait
        } else if abs(angle + .pi / 2) < 0.1 {
            .portraitUpsideDown
        } else {
            .landscapeLeft
        }

        return (frameRate, duration, orientation)
    }

    // MARK: - Club Type Mapping

    private func mapClubType(_ gtClubType: String?) -> ClubType {
        switch gtClubType?.lowercased() {
        case "driver": return .driver
        case "wood", "3_wood", "5_wood": return .wood3
        case "iron", "mid_iron", "7_iron": return .iron7
        case "wedge", "pitching_wedge", "sand_wedge": return .pitchingWedge
        case "putter": return .putter
        default: return .unknown
        }
    }

    // MARK: - Comparison Logic

    private func compareResults(
        pipelineResult: SwingAnalysisResult,
        gt: ClubHeadGT
    ) -> VideoResult {
        let visibleAnnotations = gt.annotations.filter(\.isVisible)

        // Build sorted array of pipeline club head detections for nearest-frame matching.
        // At 240fps with frameSkip=7, the pipeline processes frames 0, 8, 16, 24...
        // GT annotations are on arbitrary frames. We match each GT frame to the nearest
        // pipeline frame within a tolerance window.
        //
        // macOS COORDINATE FIX: On macOS, CIImage.oriented(.right) in the SPM test runner
        // does not physically rotate the pixel data passed to VNImageRequestHandler. The YOLO
        // model processes the raw landscape buffer, so output coordinates are in landscape space.
        // The letterbox correction uses oriented (portrait) dimensions, producing a coordinate
        // space mismatch. Empirically verified: applying (1-y, x) — a 90° CCW rotation — to
        // pipeline output reduces mean error from 0.43 to 0.15 across 14 test videos.
        // On iOS, CIImage.oriented() works correctly and no correction is needed.
        var pipelineDetections: [(frame: Int, pos: CGPoint, source: ClubDetectionSource)] = []
        for (frameIndex, frameData) in pipelineResult.frames {
            if let club = frameData.club, let clubHead = club.clubHead {
                let pos = clubHead.center
                #if os(iOS)
                pipelineDetections.append((frameIndex, pos, club.source))
                #else
                // 90° CCW: landscape (x, y) → portrait (1-y, x)
                let corrected = CGPoint(x: 1.0 - pos.y, y: pos.x)
                pipelineDetections.append((frameIndex, corrected, club.source))
                #endif
            }
        }
        pipelineDetections.sort { $0.frame < $1.frame }

        // At 240fps skip=7, frames are 8 apart. Allow matching within half the skip interval.
        let skipInterval = max(1, Int((gt.frameRate / 30.0).rounded()))
        let matchTolerance = max(4, skipInterval) // At least ±4 frames

        // Per-frame comparison using nearest-frame matching
        var detectedFrames = 0
        var withinTolerance = 0
        var totalError: CGFloat = 0
        var detectedPositions: [(frame: Int, pos: CGPoint)] = []
        var matchedPipelineFrames: Set<Int> = [] // Avoid double-counting
        var perSource: [ClubDetectionSource: (count: Int, totalError: CGFloat)] = [:]

        for annotation in visibleAnnotations {
            let gtPos = CGPoint(x: annotation.x, y: annotation.y)

            // Binary search for nearest pipeline frame
            let nearest = findNearestDetection(
                to: annotation.frameIndex,
                in: pipelineDetections,
                tolerance: matchTolerance
            )

            if let (pipelineFrame, pipelinePos, source) = nearest, !matchedPipelineFrames.contains(pipelineFrame) {
                matchedPipelineFrames.insert(pipelineFrame)
                detectedFrames += 1
                let distance = hypot(pipelinePos.x - gtPos.x, pipelinePos.y - gtPos.y)
                totalError += distance

                if distance < Thresholds.positionTolerance {
                    withinTolerance += 1
                }

                let prev = perSource[source] ?? (count: 0, totalError: 0)
                perSource[source] = (count: prev.count + 1, totalError: prev.totalError + distance)

                detectedPositions.append((annotation.frameIndex, pipelinePos))
            }
        }

        // Phase transition comparison
        let phaseNameMap: [String: SwingPhase] = [
            "address": .address, "toeUp": .toeUp, "midBackswing": .midBackswing,
            "top": .top, "midDownswing": .midDownswing, "impact": .impact,
            "followThrough": .followThrough, "finish": .finish
        ]

        var phaseResults: [PhaseResult] = []
        for (phaseName, gtFrame) in gt.phaseTransitions {
            guard let expectedPhase = phaseNameMap[phaseName] else { continue }

            // Find the pipeline frame closest to this GT transition where the detected phase matches
            let sortedFrames = pipelineResult.frames.sorted { $0.key < $1.key }
            var detectedTransitionFrame: Int?

            // Search for where this phase first appears in pipeline output
            for (frameIdx, frameData) in sortedFrames {
                if frameData.phase?.phase == expectedPhase {
                    detectedTransitionFrame = frameIdx
                    break
                }
            }

            let frameError = detectedTransitionFrame.map { abs($0 - gtFrame) }
            phaseResults.append(PhaseResult(
                phaseName: phaseName,
                gtFrame: gtFrame,
                detectedFrame: detectedTransitionFrame,
                frameError: frameError
            ))
        }

        // Smoothness: measure average acceleration magnitude (lower = smoother)
        let smoothness = computeSmoothness(positions: detectedPositions)

        return VideoResult(
            videoName: gt.videoFileName,
            clubType: gt.clubType ?? "unknown",
            gtFrames: visibleAnnotations.count,
            detectedFrames: detectedFrames,
            withinTolerance: withinTolerance,
            totalPositionError: totalError,
            phaseResults: phaseResults,
            smoothnessScore: smoothness,
            perSource: perSource
        )
    }

    /// Find the nearest pipeline detection (with source tag) to a target frame index.
    /// 3-tuple variant added for W1.5 per-source breakdown — the legacy 2-tuple
    /// helper below is kept for the older test sites that don't need source.
    private func findNearestDetection(
        to targetFrame: Int,
        in detections: [(frame: Int, pos: CGPoint, source: ClubDetectionSource)],
        tolerance: Int
    ) -> (frame: Int, pos: CGPoint, source: ClubDetectionSource)? {
        guard !detections.isEmpty else { return nil }

        // Binary search for insertion point
        var lo = 0, hi = detections.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if detections[mid].frame < targetFrame { lo = mid + 1 } else { hi = mid }
        }

        // Check neighbors at lo-1 and lo
        var bestDist = Int.max
        var bestIdx = -1
        for idx in max(0, lo - 1) ... min(detections.count - 1, lo) {
            let dist = abs(detections[idx].frame - targetFrame)
            if dist < bestDist {
                bestDist = dist
                bestIdx = idx
            }
        }

        if bestIdx >= 0, bestDist <= tolerance {
            return detections[bestIdx]
        }
        return nil
    }

    /// Legacy 2-tuple variant for older test paths that don't need source attribution.
    private func findNearestDetection(
        to targetFrame: Int,
        in detections: [(frame: Int, pos: CGPoint)],
        tolerance: Int
    ) -> (frame: Int, pos: CGPoint)? {
        guard !detections.isEmpty else { return nil }
        var lo = 0, hi = detections.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if detections[mid].frame < targetFrame { lo = mid + 1 } else { hi = mid }
        }
        var bestDist = Int.max
        var bestIdx = -1
        for idx in max(0, lo - 1) ... min(detections.count - 1, lo) {
            let dist = abs(detections[idx].frame - targetFrame)
            if dist < bestDist {
                bestDist = dist
                bestIdx = idx
            }
        }
        if bestIdx >= 0, bestDist <= tolerance {
            return detections[bestIdx]
        }
        return nil
    }

    /// Smoothness score from 0 (very jittery) to 1 (perfectly smooth).
    /// Based on ratio of path length to displacement — a smooth arc has ratio close to 1.
    /// Uses acceleration magnitude as primary signal: low acceleration = smooth.
    private func computeSmoothness(positions: [(frame: Int, pos: CGPoint)]) -> Float {
        guard positions.count >= 3 else { return 1.0 }

        let sorted = positions.sorted { $0.frame < $1.frame }
        var accelerations: [CGFloat] = []

        for i in 1 ..< sorted.count - 1 {
            let dt1 = CGFloat(sorted[i].frame - sorted[i - 1].frame)
            let dt2 = CGFloat(sorted[i + 1].frame - sorted[i].frame)
            guard dt1 > 0, dt2 > 0 else { continue }

            let vx1 = (sorted[i].pos.x - sorted[i - 1].pos.x) / dt1
            let vy1 = (sorted[i].pos.y - sorted[i - 1].pos.y) / dt1
            let vx2 = (sorted[i + 1].pos.x - sorted[i].pos.x) / dt2
            let vy2 = (sorted[i + 1].pos.y - sorted[i].pos.y) / dt2

            let dtAvg = (dt1 + dt2) / 2.0
            let ax = (vx2 - vx1) / dtAvg
            let ay = (vy2 - vy1) / dtAvg
            accelerations.append(hypot(ax, ay))
        }

        guard !accelerations.isEmpty else { return 1.0 }

        // Median acceleration — more robust than mean to outliers
        let sortedAcc = accelerations.sorted()
        let median = sortedAcc[sortedAcc.count / 2]

        // Map to 0-1 score. Typical good trail: median accel < 0.001 at 240fps.
        // Bad trail: > 0.01. Use sigmoid-like mapping.
        let score = Float(1.0 / (1.0 + median * 500.0))
        return min(max(score, 0), 1)
    }

    // MARK: - Tests

    @Test("Full pipeline club trail vs ground truth (all 240fps videos)")
    func fullPipelineTrailAccuracy() async throws {
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found at \(gtDirectory.path)")

        var allResults: [VideoResult] = []
        var skipped: [String] = []

        for gtURL in gtFiles {
            let gt = try loadGT(from: gtURL)

            guard let vidURL = videoURL(for: gt) else {
                skipped.append(gt.videoFileName)
                continue
            }

            let clubType = mapClubType(gt.clubType)

            print("  Processing \(gt.videoFileName) (\(gt.clubType ?? "unknown"), \(gt.annotatedFrames) GT frames)...")
            let result = try await runPipeline(on: vidURL, clubType: clubType)

            let pipelineFrames = result.frames.count
            let pipelineClubFrames = result.frames.values.count(where: { $0.club?.clubHead != nil })
            print("    Pipeline: \(pipelineFrames) frames processed, \(pipelineClubFrames) with club head (\(String(format: "%.1f%%", Double(pipelineClubFrames) / Double(max(pipelineFrames, 1)) * 100)))")

            let comparison = compareResults(pipelineResult: result, gt: gt)
            allResults.append(comparison)

            print("    Coverage: \(String(format: "%.1f%%", comparison.coverage * 100)), "
                + "Accuracy: \(String(format: "%.1f%%", comparison.positionAccuracy * 100)), "
                + "Mean error: \(String(format: "%.4f", comparison.meanError)), "
                + "Smoothness: \(String(format: "%.2f", comparison.smoothnessScore))")

            // W1.5: per-source breakdown — which tier is contributing the worst drift?
            let totalMatched = comparison.detectedFrames
            if totalMatched > 0, !comparison.perSource.isEmpty {
                let inventedCount = comparison.perSource
                    .filter { $0.key != .yolo }
                    .reduce(0) { $0 + $1.value.count }
                let inventedFrac = Double(inventedCount) / Double(totalMatched)
                var breakdown: [String] = []
                for src in [
                    ClubDetectionSource.yolo,
                    .visionTracker,
                    .opticalFlow,
                    .vtOpticalFlow,
                    .interpolated,
                    .kalmanPredicted,
                ] {
                    if let stats = comparison.perSource[src], stats.count > 0 {
                        let mean = stats.totalError / CGFloat(stats.count)
                        breakdown.append("\(src.rawValue):\(stats.count)/μ=\(String(format: "%.3f", mean))")
                    }
                }
                print("    Sources: \(breakdown.joined(separator: " ")) "
                    + "[invented=\(String(format: "%.1f%%", inventedFrac * 100))]")
            }

            // Diagnostic: show a few matched pairs for the first video
            if allResults.count == 1 {
                let visibleGT = gt.annotations.filter(\.isVisible)
                let gtFrameRange = (visibleGT.first?.frameIndex ?? 0)...(visibleGT.last?.frameIndex ?? 0)
                #if os(macOS)
                print("    NOTE: macOS coordinate correction applied (90° CCW for CIImage.oriented bug)")
                #endif
                print("    GT frame range: \(gtFrameRange), matched \(comparison.detectedFrames) GT frames")
            }
        }

        try #require(!allResults.isEmpty, "No videos could be processed (skipped: \(skipped))")

        // Aggregate metrics
        let totalGT = allResults.reduce(0) { $0 + $1.gtFrames }
        let totalDetected = allResults.reduce(0) { $0 + $1.detectedFrames }
        let totalCorrect = allResults.reduce(0) { $0 + $1.withinTolerance }
        let totalError = allResults.reduce(CGFloat(0)) { $0 + $1.totalPositionError }

        let overallCoverage = Float(totalDetected) / Float(max(totalGT, 1))
        let overallAccuracy = Float(totalCorrect) / Float(max(totalDetected, 1))
        let overallMeanError = totalDetected > 0 ? totalError / CGFloat(totalDetected) : 0
        let avgSmoothness = allResults.reduce(Float(0)) { $0 + $1.smoothnessScore } / Float(allResults.count)

        // Report
        print("\n" + String(repeating: "=", count: 75))
        print("TRAIL ACCURACY REPORT — \(allResults.count) videos, \(totalGT) GT frames")
        print(String(repeating: "=", count: 75))
        print(String(format: "  Coverage:           %6.1f%%  (threshold: %.0f%%)", overallCoverage * 100, Thresholds.minCoverage * 100))
        print(String(format: "  Position accuracy:  %6.1f%%  (threshold: %.0f%%)", overallAccuracy * 100, Thresholds.minPositionAccuracy * 100))
        print(String(format: "  Mean position error: %6.4f  (tolerance: %.3f)", overallMeanError, Thresholds.positionTolerance))
        print(String(format: "  Avg smoothness:     %6.2f   (threshold: %.2f)", avgSmoothness, Thresholds.minSmoothness))

        if !skipped.isEmpty {
            print("\n  Skipped (video not found): \(skipped.joined(separator: ", "))")
        }

        print("\n  Per-Video Breakdown:")
        let header = "  " + "Video".padding(toLength: 25, withPad: " ", startingAt: 0)
            + "Club".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "Coverage".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "Accuracy".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "MeanErr".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "Smooth"
        print(header)
        print("  " + String(repeating: "-", count: 73))
        for r in allResults {
            let name = ((r.videoName as NSString).deletingPathExtension).padding(toLength: 25, withPad: " ", startingAt: 0)
            let club = r.clubType.padding(toLength: 10, withPad: " ", startingAt: 0)
            print("  " + name + club
                + String(format: "%7.1f%%  ", r.coverage * 100)
                + String(format: "%7.1f%%  ", r.positionAccuracy * 100)
                + String(format: "%8.4f  ", r.meanError)
                + String(format: "%6.2f", r.smoothnessScore))
        }
        print(String(repeating: "=", count: 75))

        // Assertions
        #expect(
            overallCoverage >= Thresholds.minCoverage,
            "Trail coverage \(String(format: "%.1f%%", overallCoverage * 100)) below \(String(format: "%.0f%%", Thresholds.minCoverage * 100)) threshold"
        )
        #expect(
            overallAccuracy >= Thresholds.minPositionAccuracy,
            "Trail position accuracy \(String(format: "%.1f%%", overallAccuracy * 100)) below \(String(format: "%.0f%%", Thresholds.minPositionAccuracy * 100)) threshold"
        )
    }

    @Test("Phase transition accuracy vs ground truth")
    func phaseTransitionAccuracy() async throws {
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found")

        var totalTransitions = 0
        var withinTolerance = 0
        var missingTransitions = 0
        var allErrors: [(video: String, phase: String, gtFrame: Int, detectedFrame: Int?, error: Int?)] = []

        for gtURL in gtFiles {
            let gt = try loadGT(from: gtURL)
            guard let vidURL = videoURL(for: gt) else { continue }
            guard !gt.phaseTransitions.isEmpty else { continue }

            let result = try await runPipeline(on: vidURL, clubType: mapClubType(gt.clubType))
            let comparison = compareResults(pipelineResult: result, gt: gt)

            for pr in comparison.phaseResults {
                totalTransitions += 1
                if let error = pr.frameError {
                    if error <= Thresholds.phaseTransitionTolerance {
                        withinTolerance += 1
                    }
                    allErrors.append((gt.videoFileName, pr.phaseName, pr.gtFrame, pr.detectedFrame, error))
                } else {
                    missingTransitions += 1
                    allErrors.append((gt.videoFileName, pr.phaseName, pr.gtFrame, nil, nil))
                }
            }
        }

        guard totalTransitions > 0 else {
            print("No phase transitions to test")
            return
        }

        let accuracy = Float(withinTolerance) / Float(totalTransitions)

        print("\n" + String(repeating: "=", count: 75))
        print("PHASE TRANSITION ACCURACY — \(totalTransitions) transitions")
        print(String(repeating: "=", count: 75))
        print(String(format: "  Within ±%d frames: %d/%d (%.1f%%)",
                     Thresholds.phaseTransitionTolerance, withinTolerance, totalTransitions, accuracy * 100))
        print("  Missing (phase not detected): \(missingTransitions)")

        // Per-phase breakdown
        let phaseNames = ["address", "toeUp", "midBackswing", "top", "midDownswing", "impact", "followThrough", "finish"]
        print("\n  Per-Phase:")
        for phase in phaseNames {
            let phaseErrors = allErrors.filter { $0.phase == phase }
            guard !phaseErrors.isEmpty else { continue }
            let detected = phaseErrors.compactMap(\.error)
            let withinTol = detected.filter { $0 <= Thresholds.phaseTransitionTolerance }.count
            let meanErr = detected.isEmpty ? 0 : detected.reduce(0, +) / detected.count
            let missing = phaseErrors.filter { $0.error == nil }.count
            print("    " + phase.padding(toLength: 17, withPad: " ", startingAt: 0)
                + ": \(withinTol)/\(phaseErrors.count) within tolerance, mean error: \(meanErr) frames, missing: \(missing)")
        }

        // Show worst errors
        let sortedErrors = allErrors.compactMap { e -> (String, String, Int, Int, Int)? in
            guard let detected = e.detectedFrame, let error = e.error else { return nil }
            return (e.video, e.phase, e.gtFrame, detected, error)
        }.sorted { $0.4 > $1.4 }

        if !sortedErrors.isEmpty {
            print("\n  Top 5 Worst Phase Errors:")
            for e in sortedErrors.prefix(5) {
                print("    \((e.0 as NSString).deletingPathExtension) \(e.1): GT=\(e.2), detected=\(e.3), error=\(e.4) frames")
            }
        }

        print(String(repeating: "=", count: 75))

        // Note: Phase thresholds are informational for now — not gating
        // because CNN/TCN are known-weak on DTL portrait (trained on landscape)
        print("  NOTE: Phase accuracy is informational — CNN/TCN trained on landscape data")
    }

    @Test("Per-swing-phase position accuracy")
    func perPhasePositionAccuracy() async throws {
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found")

        // Phase buckets: group GT frames by swing phase, measure accuracy per phase
        struct PhaseBucket {
            var frames = 0
            var detected = 0
            var withinTolerance = 0
            var totalError: CGFloat = 0
        }

        var buckets: [String: PhaseBucket] = [:]

        for gtURL in gtFiles {
            let gt = try loadGT(from: gtURL)
            guard let vidURL = videoURL(for: gt) else { continue }

            let result = try await runPipeline(on: vidURL, clubType: mapClubType(gt.clubType))

            // Build sorted pipeline detections with macOS coordinate correction
            var pipelineDetections: [(frame: Int, pos: CGPoint)] = []
            for (frameIndex, frameData) in result.frames {
                if let clubHead = frameData.club?.clubHead {
                    let pos = clubHead.center
                    #if os(iOS)
                    pipelineDetections.append((frameIndex, pos))
                    #else
                    let corrected = CGPoint(x: 1.0 - pos.y, y: pos.x)
                    pipelineDetections.append((frameIndex, corrected))
                    #endif
                }
            }
            pipelineDetections.sort { $0.frame < $1.frame }

            let skipInterval = max(1, Int((gt.frameRate / 30.0).rounded()))
            let matchTolerance = max(4, skipInterval)

            // Build frame→phase mapping from GT phase transitions
            let visibleAnnotations = gt.annotations.filter(\.isVisible)
            let sortedTransitions = gt.phaseTransitions.sorted { $0.value < $1.value }

            for annotation in visibleAnnotations {
                // Determine which phase this frame belongs to
                var phase = "pre-address"
                for (phaseName, startFrame) in sortedTransitions {
                    if annotation.frameIndex >= startFrame {
                        phase = phaseName
                    }
                }

                let gtPos = CGPoint(x: annotation.x, y: annotation.y)
                buckets[phase, default: PhaseBucket()].frames += 1

                if let nearest = findNearestDetection(to: annotation.frameIndex, in: pipelineDetections, tolerance: matchTolerance) {
                    let pipelinePos = nearest.pos
                    let distance = hypot(pipelinePos.x - gtPos.x, pipelinePos.y - gtPos.y)

                    buckets[phase, default: PhaseBucket()].detected += 1
                    buckets[phase, default: PhaseBucket()].totalError += distance

                    if distance < Thresholds.positionTolerance {
                        buckets[phase, default: PhaseBucket()].withinTolerance += 1
                    }
                }
            }
        }

        guard !buckets.isEmpty else { return }

        print("\n" + String(repeating: "=", count: 75))
        print("PER-PHASE POSITION ACCURACY")
        print(String(repeating: "=", count: 75))
        let phaseHeader = "  " + "Phase".padding(toLength: 17, withPad: " ", startingAt: 0)
            + "GT".padding(toLength: 8, withPad: " ", startingAt: 0)
            + "Detected".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "Accuracy".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "MeanErr"
        print(phaseHeader)
        print("  " + String(repeating: "-", count: 55))

        let phaseOrder = ["pre-address", "address", "toeUp", "midBackswing", "top",
                          "midDownswing", "impact", "followThrough", "finish"]

        for phase in phaseOrder {
            guard let b = buckets[phase], b.frames > 0 else { continue }
            let coverage = Float(b.detected) / Float(b.frames)
            let accuracy = b.detected > 0 ? Float(b.withinTolerance) / Float(b.detected) : 0
            let meanErr = b.detected > 0 ? b.totalError / CGFloat(b.detected) : 0
            print("  " + phase.padding(toLength: 17, withPad: " ", startingAt: 0)
                + String(format: "%6d  ", b.frames)
                + String(format: "%5.0f%%    ", coverage * 100)
                + String(format: "%5.1f%%    ", accuracy * 100)
                + String(format: "%8.4f", meanErr))
        }

        print(String(repeating: "=", count: 75))

        // Key insight: downswing (fast motion) should have worst accuracy
        // If address has worse accuracy than downswing, something is wrong
        if let address = buckets["address"], address.detected > 0,
           let downswing = buckets["midDownswing"], downswing.detected > 0
        {
            let addressErr = address.totalError / CGFloat(address.detected)
            let downswingErr = downswing.totalError / CGFloat(downswing.detected)
            print("  Sanity check: address mean error (\(String(format: "%.4f", addressErr))) "
                + "should be < downswing (\(String(format: "%.4f", downswingErr)))")
        }
    }

    @Test("Trail smoothness across all videos")
    func trailSmoothness() async throws {
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found")

        var smoothnessScores: [(video: String, score: Float)] = []

        for gtURL in gtFiles {
            let gt = try loadGT(from: gtURL)
            guard let vidURL = videoURL(for: gt) else { continue }

            let result = try await runPipeline(on: vidURL, clubType: mapClubType(gt.clubType))

            // Extract pipeline club positions in frame order
            var positions: [(frame: Int, pos: CGPoint)] = []
            for (frameIndex, frameData) in result.frames {
                if let clubHead = frameData.club?.clubHead {
                    positions.append((frameIndex, clubHead.center))
                }
            }

            let score = computeSmoothness(positions: positions)
            smoothnessScores.append((gt.videoFileName, score))
        }

        guard !smoothnessScores.isEmpty else { return }

        let avgScore = smoothnessScores.reduce(Float(0)) { $0 + $1.score } / Float(smoothnessScores.count)
        let worst = smoothnessScores.min(by: { $0.score < $1.score })!

        print("\n" + String(repeating: "=", count: 75))
        print("TRAIL SMOOTHNESS")
        print(String(repeating: "=", count: 75))
        print(String(format: "  Average smoothness: %.2f (threshold: %.2f)", avgScore, Thresholds.minSmoothness))
        print("  Worst: \((worst.video as NSString).deletingPathExtension) = \(String(format: "%.2f", worst.score))")

        for s in smoothnessScores.sorted(by: { $0.score < $1.score }) {
            let name = ((s.video as NSString).deletingPathExtension).padding(toLength: 25, withPad: " ", startingAt: 0)
            let flag = s.score >= Thresholds.minSmoothness ? "" : " < threshold"
            print("    " + name + String(format: "%.2f", s.score) + flag)
        }
        print(String(repeating: "=", count: 75))

        #expect(
            avgScore >= Thresholds.minSmoothness,
            "Average trail smoothness \(String(format: "%.2f", avgScore)) below \(String(format: "%.2f", Thresholds.minSmoothness)) threshold"
        )
    }

    // MARK: - Diagnostic: Root Cause Analysis

    @Test("DIAGNOSTIC: Coordinate correction vs model failure vs filter rejection")
    func diagnosticRootCause() async throws {
        // Pick one video with GT that spans impact/downswing
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No GT files found")

        // Find a video with impact phase annotated
        var targetGT: ClubHeadGT?
        var targetURL: URL?
        for gtFile in gtFiles {
            let gt = try loadGT(from: gtFile)
            if gt.phaseTransitions["impact"] != nil, let url = videoURL(for: gt) {
                targetGT = gt
                targetURL = url
                break
            }
        }

        let gt = try #require(targetGT, "No GT file with impact phase found")
        let vidURL = try #require(targetURL, "Video not found for GT")

        print("\n" + String(repeating: "=", count: 75))
        print("DIAGNOSTIC: \(gt.videoFileName)")
        print(String(repeating: "=", count: 75))

        let result = try await runPipeline(on: vidURL, clubType: mapClubType(gt.clubType))

        // =====================================================================
        // QUESTION 0: What frame range did the pipeline actually process?
        // =====================================================================
        let pipelineFrameIndices = result.frames.keys.sorted()
        let clubFrameIndices = result.frames.filter { $0.value.club?.clubHead != nil }.keys.sorted()
        print("\n--- Q0: PIPELINE FRAME RANGE ---")
        print("  Total frames: \(pipelineFrameIndices.count)")
        print("  Frame range: \(pipelineFrameIndices.first ?? -1)...\(pipelineFrameIndices.last ?? -1)")
        print("  Club detections: \(clubFrameIndices.count)")
        if !clubFrameIndices.isEmpty {
            print("  Club frame range: \(clubFrameIndices.first!)...\(clubFrameIndices.last!)")
        }
        print("  GT impact starts at frame: \(gt.phaseTransitions["impact"] ?? -1)")
        print("  GT visible range: \(gt.annotations.filter(\.isVisible).first?.frameIndex ?? -1)...\(gt.annotations.filter(\.isVisible).last?.frameIndex ?? -1)")

        // Check if pipeline frames exist near impact
        let impactFrame = gt.phaseTransitions["impact"] ?? 0
        let nearImpact = pipelineFrameIndices.filter { abs($0 - impactFrame) <= 20 }
        print("  Pipeline frames within ±20 of impact(\(impactFrame)): \(nearImpact)")

        // Count pre-filter vs post-filter club heads
        // Pipeline metrics tracks ALL detections (pre-filter). Result.frames has post-filter.
        let preFilterClubCount = result.pipelineMetrics?.framesWithClub ?? -1
        let postFilterHeadCount = result.frames.values.count(where: { $0.club?.clubHead != nil })
        let postFilterAnyClub = result.frames.values.count(where: { $0.club != nil })
        print("\n  FILTER IMPACT:")
        print("    Pass 1 frames with ANY club: \(preFilterClubCount)")
        print("    Post-filter frames with club head: \(postFilterHeadCount)")
        print("    Post-filter frames with any club component: \(postFilterAnyClub)")
        print("    Club heads STRIPPED by filter: \(preFilterClubCount - postFilterHeadCount)")
        print("    Rejection rate: \(String(format: "%.1f%%", preFilterClubCount > 0 ? Double(preFilterClubCount - postFilterHeadCount) / Double(preFilterClubCount) * 100 : 0))")

        // Check which frames have club (no head) — these were filtered
        let strippedFrames = result.frames.filter { $0.value.club != nil && $0.value.club?.clubHead == nil }
        let strippedIndices = strippedFrames.keys.sorted()
        if !strippedIndices.isEmpty {
            print("    Stripped frame range: \(strippedIndices.first!)...\(strippedIndices.last!)")
            print("    Stripped count: \(strippedIndices.count)")
        }

        // Check what's in frames around impact — club detection state
        print("\n  Frame-by-frame around impact:")
        for fi in nearImpact {
            if let fd = result.frames[fi] {
                let hasClub = fd.club != nil
                let hasHead = fd.club?.clubHead != nil
                let headConf = fd.club?.clubHead?.confidence ?? 0
                let headPos = fd.club?.clubHead?.center
                let hasGrip = fd.club?.grip != nil
                let hasShaft = fd.club?.shaft != nil
                let phase = fd.phase?.phase.displayName ?? "nil"
                let phaseConf = fd.phase?.confidence ?? 0
                let posStr = headPos.map { String(format: "(%.3f,%.3f)", $0.x, $0.y) } ?? "nil"
                print("    f\(fi): club=\(hasClub) head=\(hasHead) conf=\(String(format: "%.2f", headConf)) pos=\(posStr) grip=\(hasGrip) shaft=\(hasShaft) phase=\(phase)(\(String(format: "%.2f", phaseConf)))")
            }
        }

        // Also check last 10 frames WITH club head — where did detection stop?
        let lastClubFrames = clubFrameIndices.suffix(10)
        print("\n  Last 10 frames with club head:")
        for fi in lastClubFrames {
            if let fd = result.frames[fi] {
                let pos = fd.club?.clubHead?.center
                let conf = fd.club?.clubHead?.confidence ?? 0
                print("    f\(fi): conf=\(String(format: "%.2f", conf)) pos=\(pos.map { String(format: "(%.3f,%.3f)", $0.x, $0.y) } ?? "nil")")
            }
        }

        // Check frames 248-320 (transition zone where detection dies)
        print("\n  Transition zone (f248-f320) — where club detection dies:")
        let transitionFrames = pipelineFrameIndices.filter { $0 >= 248 && $0 <= 320 }
        for fi in transitionFrames {
            if let fd = result.frames[fi] {
                let hasHead = fd.club?.clubHead != nil
                let headConf = fd.club?.clubHead?.confidence ?? 0
                let headPos = fd.club?.clubHead?.center
                let posStr = headPos.map { String(format: "(%.3f,%.3f)", $0.x, $0.y) } ?? "nil"
                print("    f\(fi): head=\(hasHead) conf=\(String(format: "%.2f", headConf)) pos=\(posStr)")
            }
        }

        // Show frame skip pattern (first 20 and around impact)
        let first20 = Array(pipelineFrameIndices.prefix(20))
        print("  First 20 pipeline frames: \(first20)")
        if pipelineFrameIndices.count > 20 {
            let last20 = Array(pipelineFrameIndices.suffix(20))
            print("  Last 20 pipeline frames: \(last20)")
        }

        // =====================================================================
        // QUESTION 1: Is the model detecting the club during fast phases?
        // =====================================================================
        print("\n--- Q1: MODEL DETECTION RATE BY PHASE ---")

        if let diag = result.pipelineMetrics?.clubTrackingDiagnostics {
            print("  Overall: YOLO=\(diag.yoloDetections), Vision=\(diag.visionTrackerDetections), "
                + "Flow=\(diag.opticalFlowDetections), Missed=\(diag.missedFrames)")
            print("  YOLO rate: \(String(format: "%.1f%%", diag.yoloRate))")
            print("  Max consecutive YOLO misses: \(diag.maxConsecutiveYoloMisses)")
            print("  Avg gap length: \(String(format: "%.1f", diag.averageGapLength))")

            let phaseNames: [(Int, String)] = [
                (1, "address"), (2, "toeUp"), (3, "midBackswing"), (4, "top"),
                (5, "midDownswing"), (6, "impact"), (7, "followThrough"), (8, "finish")
            ]
            print("\n  Per-phase YOLO detection:")
            for (rawValue, name) in phaseNames {
                if let stats = diag.perPhaseYoloRate[rawValue] {
                    print("    " + name.padding(toLength: 17, withPad: " ", startingAt: 0)
                        + "YOLO=\(stats.yoloHits), Vision=\(stats.visionHits), "
                        + "Flow=\(stats.flowHits), Miss=\(stats.misses), "
                        + "rate=\(String(format: "%.0f%%", stats.yoloRate))")
                }
            }

            if !diag.confidenceBuckets.isEmpty {
                print("\n  Confidence distribution:")
                for bucket in diag.confidenceBuckets {
                    print("    \(bucket.rangeLabel): \(bucket.count)")
                }
            }
        } else {
            print("  No pipeline metrics available")
        }

        // =====================================================================
        // QUESTION 2: Is the coordinate correction wrong for fast phases?
        // Compare RAW pipeline output, CORRECTED output, and GT per-frame
        // =====================================================================
        print("\n--- Q2: RAW vs CORRECTED vs GT (sample frames) ---")

        // Build phase→frame mapping from GT
        let sortedTransitions = gt.phaseTransitions.sorted { $0.value < $1.value }
        let visibleAnnotations = gt.annotations.filter(\.isVisible)

        // Build pipeline detections (BOTH raw and corrected)
        var rawDetections: [(frame: Int, pos: CGPoint)] = []
        var correctedDetections: [(frame: Int, pos: CGPoint)] = []
        for (frameIndex, frameData) in result.frames {
            if let clubHead = frameData.club?.clubHead {
                let raw = clubHead.center
                rawDetections.append((frameIndex, raw))
                let corrected = CGPoint(x: 1.0 - raw.y, y: raw.x)
                correctedDetections.append((frameIndex, corrected))
            }
        }
        rawDetections.sort { $0.frame < $1.frame }
        correctedDetections.sort { $0.frame < $1.frame }

        let skipInterval = max(1, Int((gt.frameRate / 30.0).rounded()))
        let matchTolerance = max(4, skipInterval)

        // Sample: show per-phase error comparison (raw vs corrected)
        struct PhaseErrors {
            var rawErrors: [CGFloat] = []
            var correctedErrors: [CGFloat] = []
            var gtCount = 0
            var rawMatched = 0
            var correctedMatched = 0
        }
        var phaseErrors: [String: PhaseErrors] = [:]

        for annotation in visibleAnnotations {
            var phase = "pre-address"
            for (phaseName, startFrame) in sortedTransitions {
                if annotation.frameIndex >= startFrame { phase = phaseName }
            }

            let gtPos = CGPoint(x: annotation.x, y: annotation.y)
            phaseErrors[phase, default: PhaseErrors()].gtCount += 1

            if let rawNearest = findNearestDetection(to: annotation.frameIndex, in: rawDetections, tolerance: matchTolerance) {
                let rawDist = hypot(rawNearest.pos.x - gtPos.x, rawNearest.pos.y - gtPos.y)
                phaseErrors[phase, default: PhaseErrors()].rawErrors.append(rawDist)
                phaseErrors[phase, default: PhaseErrors()].rawMatched += 1
            }

            if let corrNearest = findNearestDetection(to: annotation.frameIndex, in: correctedDetections, tolerance: matchTolerance) {
                let corrDist = hypot(corrNearest.pos.x - gtPos.x, corrNearest.pos.y - gtPos.y)
                phaseErrors[phase, default: PhaseErrors()].correctedErrors.append(corrDist)
                phaseErrors[phase, default: PhaseErrors()].correctedMatched += 1
            }
        }

        let header1 = "Phase".padding(toLength: 17, withPad: " ", startingAt: 0)
        let header2 = "GT".padding(toLength: 6, withPad: " ", startingAt: 0)
        let header3 = "Raw err".padding(toLength: 10, withPad: " ", startingAt: 0)
        let header4 = "Corr err".padding(toLength: 10, withPad: " ", startingAt: 0)
        let header5 = "Winner".padding(toLength: 10, withPad: " ", startingAt: 0)
        print("  " + header1 + header2 + header3 + header4 + header5 + "Matched")
        print("  " + String(repeating: "-", count: 65))

        let phaseOrder = ["pre-address", "address", "toeUp", "midBackswing", "top",
                          "midDownswing", "impact", "followThrough", "finish"]
        for phase in phaseOrder {
            guard let pe = phaseErrors[phase], pe.gtCount > 0 else { continue }
            let rawMean = pe.rawErrors.isEmpty ? 999.0 : pe.rawErrors.reduce(0, +) / CGFloat(pe.rawErrors.count)
            let corrMean = pe.correctedErrors.isEmpty ? 999.0 : pe.correctedErrors.reduce(0, +) / CGFloat(pe.correctedErrors.count)
            let winner = rawMean < corrMean ? "RAW" : (corrMean < rawMean ? "CORR" : "TIE")
            let fastPhaseNames: Set<String> = ["midDownswing", "impact", "followThrough"]
            let isFast = fastPhaseNames.contains(phase) ? " <<<" : ""
            print("  " + phase.padding(toLength: 17, withPad: " ", startingAt: 0)
                + String(format: "%4d  ", pe.gtCount)
                + String(format: "%7.4f   ", rawMean)
                + String(format: "%7.4f   ", corrMean)
                + winner.padding(toLength: 10, withPad: " ", startingAt: 0)
                + "\(pe.rawMatched)/\(pe.correctedMatched)" + isFast)
        }

        // =====================================================================
        // QUESTION 3: Show actual coordinate values for impact frames
        // =====================================================================
        print("\n--- Q3: ACTUAL COORDINATES AT IMPACT ---")

        let impactStart = gt.phaseTransitions["impact"] ?? 0
        let followStart = gt.phaseTransitions["followThrough"] ?? Int.max
        let impactAnnotations = visibleAnnotations.filter {
            $0.frameIndex >= impactStart && $0.frameIndex < followStart
        }

        let sampleCount = min(10, impactAnnotations.count)
        if sampleCount > 0 {
            print("  " + "GT frame".padding(toLength: 10, withPad: " ", startingAt: 0)
                + "GT (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Raw (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Corr (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Raw dist  Corr dist")
            print("  " + String(repeating: "-", count: 95))

            let stride = max(1, impactAnnotations.count / sampleCount)
            for i in Swift.stride(from: 0, to: impactAnnotations.count, by: stride) {
                let ann = impactAnnotations[i]
                let gtPos = CGPoint(x: ann.x, y: ann.y)

                let rawNearest = findNearestDetection(to: ann.frameIndex, in: rawDetections, tolerance: matchTolerance)
                let corrNearest = findNearestDetection(to: ann.frameIndex, in: correctedDetections, tolerance: matchTolerance)

                let rawStr: String
                let rawDist: String
                if let r = rawNearest {
                    rawStr = String(format: "(%.3f, %.3f)", r.pos.x, r.pos.y)
                    rawDist = String(format: "%.4f", hypot(r.pos.x - gtPos.x, r.pos.y - gtPos.y))
                } else {
                    rawStr = "(no match)"
                    rawDist = "—"
                }

                let corrStr: String
                let corrDist: String
                if let c = corrNearest {
                    corrStr = String(format: "(%.3f, %.3f)", c.pos.x, c.pos.y)
                    corrDist = String(format: "%.4f", hypot(c.pos.x - gtPos.x, c.pos.y - gtPos.y))
                } else {
                    corrStr = "(no match)"
                    corrDist = "—"
                }

                print("  " + String(format: "%6d    ", ann.frameIndex)
                    + String(format: "(%.3f, %.3f)", ann.x, ann.y).padding(toLength: 20, withPad: " ", startingAt: 0)
                    + rawStr.padding(toLength: 20, withPad: " ", startingAt: 0)
                    + corrStr.padding(toLength: 20, withPad: " ", startingAt: 0)
                    + rawDist.padding(toLength: 10, withPad: " ", startingAt: 0) + corrDist)
            }
        } else {
            print("  No impact annotations in GT")
        }

        // =====================================================================
        // QUESTION 4: Same analysis for a SLOW phase (address/backswing) as control
        // =====================================================================
        print("\n--- Q4: ACTUAL COORDINATES AT ADDRESS (control) ---")

        let addressStart = gt.phaseTransitions["address"] ?? 0
        let toeUpStart = gt.phaseTransitions["toeUp"] ?? Int.max
        let addressAnnotations = visibleAnnotations.filter {
            $0.frameIndex >= addressStart && $0.frameIndex < toeUpStart
        }

        let addrSampleCount = min(10, addressAnnotations.count)
        if addrSampleCount > 0 {
            print("  " + "GT frame".padding(toLength: 10, withPad: " ", startingAt: 0)
                + "GT (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Raw (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Corr (x,y)".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "Raw dist  Corr dist")
            print("  " + String(repeating: "-", count: 95))

            let addrStride = max(1, addressAnnotations.count / addrSampleCount)
            for i in Swift.stride(from: 0, to: addressAnnotations.count, by: addrStride) {
                let ann = addressAnnotations[i]
                let gtPos = CGPoint(x: ann.x, y: ann.y)

                let rawNearest = findNearestDetection(to: ann.frameIndex, in: rawDetections, tolerance: matchTolerance)
                let corrNearest = findNearestDetection(to: ann.frameIndex, in: correctedDetections, tolerance: matchTolerance)

                let rawStr: String
                let rawDist: String
                if let r = rawNearest {
                    rawStr = String(format: "(%.3f, %.3f)", r.pos.x, r.pos.y)
                    rawDist = String(format: "%.4f", hypot(r.pos.x - gtPos.x, r.pos.y - gtPos.y))
                } else {
                    rawStr = "(no match)"
                    rawDist = "—"
                }

                let corrStr: String
                let corrDist: String
                if let c = corrNearest {
                    corrStr = String(format: "(%.3f, %.3f)", c.pos.x, c.pos.y)
                    corrDist = String(format: "%.4f", hypot(c.pos.x - gtPos.x, c.pos.y - gtPos.y))
                } else {
                    corrStr = "(no match)"
                    corrDist = "—"
                }

                print("  " + String(format: "%6d    ", ann.frameIndex)
                    + String(format: "(%.3f, %.3f)", ann.x, ann.y).padding(toLength: 20, withPad: " ", startingAt: 0)
                    + rawStr.padding(toLength: 20, withPad: " ", startingAt: 0)
                    + corrStr.padding(toLength: 20, withPad: " ", startingAt: 0)
                    + rawDist.padding(toLength: 10, withPad: " ", startingAt: 0) + corrDist)
            }
        }

        // =====================================================================
        // QUESTION 5: All 8 rotation transforms — which is actually best per phase?
        // =====================================================================
        print("\n--- Q5: ALL ROTATION TRANSFORMS — MEAN ERROR BY PHASE ---")

        let transforms: [(String, (CGPoint) -> CGPoint)] = [
            ("identity     ", { $0 }),                                           // raw
            ("(1-y, x)     ", { CGPoint(x: 1.0 - $0.y, y: $0.x) }),            // 90° CCW
            ("(y, 1-x)     ", { CGPoint(x: $0.y, y: 1.0 - $0.x) }),            // 90° CW
            ("(1-x, 1-y)   ", { CGPoint(x: 1.0 - $0.x, y: 1.0 - $0.y) }),     // 180°
            ("(1-x, y)     ", { CGPoint(x: 1.0 - $0.x, y: $0.y) }),            // flip X
            ("(x, 1-y)     ", { CGPoint(x: $0.x, y: 1.0 - $0.y) }),            // flip Y
            ("(y, x)       ", { CGPoint(x: $0.y, y: $0.x) }),                   // transpose
            ("(1-y, 1-x)   ", { CGPoint(x: 1.0 - $0.y, y: 1.0 - $0.x) }),     // anti-transpose
        ]

        // Header
        var headerLine = "  " + "Transform".padding(toLength: 16, withPad: " ", startingAt: 0)
        for phase in ["address", "top", "impact", "follow", "ALL"] {
            headerLine += phase.padding(toLength: 10, withPad: " ", startingAt: 0)
        }
        print(headerLine)
        print("  " + String(repeating: "-", count: 66))

        for (name, transform) in transforms {
            // Apply this transform to all raw detections
            let transformed = rawDetections.map { (frame: $0.frame, pos: transform($0.pos)) }

            // Compute per-phase mean error
            var phaseMeans: [String: CGFloat] = [:]
            var allErrors: [CGFloat] = []

            for phase in ["address", "top", "midDownswing", "impact", "followThrough"] {
                var errors: [CGFloat] = []
                let phaseAnnotations: [ClubHeadGT.Annotation]
                let phaseStart = gt.phaseTransitions[phase] ?? 0
                let nextPhases = sortedTransitions.drop(while: { $0.key != phase }).dropFirst()
                let phaseEnd = nextPhases.first?.value ?? Int.max

                phaseAnnotations = visibleAnnotations.filter {
                    $0.frameIndex >= phaseStart && $0.frameIndex < phaseEnd
                }

                for ann in phaseAnnotations {
                    let gtPos = CGPoint(x: ann.x, y: ann.y)
                    if let nearest = findNearestDetection(to: ann.frameIndex, in: transformed, tolerance: matchTolerance) {
                        let dist = hypot(nearest.pos.x - gtPos.x, nearest.pos.y - gtPos.y)
                        errors.append(dist)
                    }
                }

                let key = phase == "followThrough" ? "follow" : phase
                phaseMeans[key] = errors.isEmpty ? -1 : errors.reduce(0, +) / CGFloat(errors.count)
                allErrors.append(contentsOf: errors)
            }

            let allMean = allErrors.isEmpty ? -1.0 : allErrors.reduce(0, +) / CGFloat(allErrors.count)

            var line = "  " + name
            for phase in ["address", "top", "impact", "follow"] {
                if let mean = phaseMeans[phase], mean >= 0 {
                    line += String(format: "%8.4f  ", mean)
                } else {
                    line += "     —    "
                }
            }
            line += String(format: "%8.4f", allMean)
            print(line)
        }

        print(String(repeating: "=", count: 75))
    }

    // MARK: - Diagnostic: Filter Bypass Comparison

    @Test("DIAGNOSTIC: Filter bypass — raw YOLO vs filtered accuracy")
    func diagnosticFilterBypass() async throws {
        let gtFiles = discoverGTFiles()
        try #require(!gtFiles.isEmpty, "No GT files found")

        // Run 3 videos: one from each club type
        let targetVideos = ["IMG_9486", "IMG_9491", "IMG_9496"] // wedge, driver, mid_iron
        var foundAny = false

        for gtFile in gtFiles {
            let gt = try loadGT(from: gtFile)
            let stem = (gt.videoFileName as NSString).deletingPathExtension
            guard targetVideos.contains(stem) else { continue }
            guard let vidURL = videoURL(for: gt) else { continue }
            foundAny = true

            let clubType = mapClubType(gt.clubType)

            print("\n" + String(repeating: "=", count: 75))
            print("FILTER BYPASS: \(gt.videoFileName) (\(gt.clubType ?? "unknown"))")
            print(String(repeating: "=", count: 75))

            // Run WITH filter (production)
            let filtered = try await runPipeline(on: vidURL, clubType: clubType, physicsFilterEnabled: true)
            // Run WITHOUT filter (raw YOLO)
            let unfiltered = try await runPipeline(on: vidURL, clubType: clubType, physicsFilterEnabled: false)

            let filteredHeads = filtered.frames.values.count(where: { $0.club?.clubHead != nil })
            let unfilteredHeads = unfiltered.frames.values.count(where: { $0.club?.clubHead != nil })

            print("  Club heads — filtered: \(filteredHeads), unfiltered: \(unfilteredHeads), stripped: \(unfilteredHeads - filteredHeads)")
            if unfilteredHeads > 0 {
                print("  Filter rejection rate: \(String(format: "%.1f%%", Double(unfilteredHeads - filteredHeads) / Double(unfilteredHeads) * 100))")
            }

            // Frame range comparison
            let filteredRange = filtered.frames.filter { $0.value.club?.clubHead != nil }.keys.sorted()
            let unfilteredRange = unfiltered.frames.filter { $0.value.club?.clubHead != nil }.keys.sorted()
            print("  Filtered club range: \(filteredRange.first ?? -1)...\(filteredRange.last ?? -1)")
            print("  Unfiltered club range: \(unfilteredRange.first ?? -1)...\(unfilteredRange.last ?? -1)")

            // Compare accuracy: filtered vs unfiltered vs GT
            let visibleAnnotations = gt.annotations.filter(\.isVisible)
            let skipInterval = max(1, Int((gt.frameRate / 30.0).rounded()))
            let matchTolerance = max(4, skipInterval)

            // Build both detection arrays with macOS correction
            func buildDetections(from result: SwingAnalysisResult) -> [(frame: Int, pos: CGPoint)] {
                var dets: [(frame: Int, pos: CGPoint)] = []
                for (fi, fd) in result.frames {
                    if let head = fd.club?.clubHead {
                        let raw = head.center
                        #if os(iOS)
                        dets.append((fi, raw))
                        #else
                        dets.append((fi, CGPoint(x: 1.0 - raw.y, y: raw.x)))
                        #endif
                    }
                }
                return dets.sorted { $0.frame < $1.frame }
            }

            let filteredDets = buildDetections(from: filtered)
            let unfilteredDets = buildDetections(from: unfiltered)

            // Per-phase accuracy comparison
            let sortedTransitions = gt.phaseTransitions.sorted { $0.value < $1.value }
            let phaseOrder = ["pre-address", "address", "toeUp", "midBackswing", "top",
                              "midDownswing", "impact", "followThrough", "finish"]

            struct PhaseStats {
                var gt = 0
                var filteredMatched = 0
                var filteredErrors: [CGFloat] = []
                var unfilteredMatched = 0
                var unfilteredErrors: [CGFloat] = []
            }
            var stats: [String: PhaseStats] = [:]

            for ann in visibleAnnotations {
                var phase = "pre-address"
                for (name, startFrame) in sortedTransitions {
                    if ann.frameIndex >= startFrame { phase = name }
                }

                let gtPos = CGPoint(x: ann.x, y: ann.y)
                stats[phase, default: PhaseStats()].gt += 1

                if let nearest = findNearestDetection(to: ann.frameIndex, in: filteredDets, tolerance: matchTolerance) {
                    stats[phase, default: PhaseStats()].filteredMatched += 1
                    stats[phase, default: PhaseStats()].filteredErrors.append(hypot(nearest.pos.x - gtPos.x, nearest.pos.y - gtPos.y))
                }

                if let nearest = findNearestDetection(to: ann.frameIndex, in: unfilteredDets, tolerance: matchTolerance) {
                    stats[phase, default: PhaseStats()].unfilteredMatched += 1
                    stats[phase, default: PhaseStats()].unfilteredErrors.append(hypot(nearest.pos.x - gtPos.x, nearest.pos.y - gtPos.y))
                }
            }

            let h1 = "Phase".padding(toLength: 17, withPad: " ", startingAt: 0)
            let h2 = "GT".padding(toLength: 6, withPad: " ", startingAt: 0)
            let h3 = "Filt match".padding(toLength: 12, withPad: " ", startingAt: 0)
            let h4 = "Filt err".padding(toLength: 10, withPad: " ", startingAt: 0)
            let h5 = "Raw match".padding(toLength: 12, withPad: " ", startingAt: 0)
            let h6 = "Raw err".padding(toLength: 10, withPad: " ", startingAt: 0)
            print("\n  " + h1 + h2 + h3 + h4 + h5 + h6 + "Diff")
            print("  " + String(repeating: "-", count: 75))

            for phase in phaseOrder {
                guard let s = stats[phase], s.gt > 0 else { continue }
                let filtErr = s.filteredErrors.isEmpty ? -1.0 : s.filteredErrors.reduce(0, +) / CGFloat(s.filteredErrors.count)
                let unfiltErr = s.unfilteredErrors.isEmpty ? -1.0 : s.unfilteredErrors.reduce(0, +) / CGFloat(s.unfilteredErrors.count)
                let diff = (filtErr >= 0 && unfiltErr >= 0) ? String(format: "%+.4f", unfiltErr - filtErr) : "—"
                let isFast = ["midDownswing", "impact", "followThrough"].contains(phase) ? " <<<" : ""

                print("  " + phase.padding(toLength: 17, withPad: " ", startingAt: 0)
                    + String(format: "%4d  ", s.gt)
                    + String(format: "%4d (%3.0f%%) ", s.filteredMatched, s.gt > 0 ? Double(s.filteredMatched) / Double(s.gt) * 100 : 0)
                    + (filtErr >= 0 ? String(format: "%7.4f   " , filtErr) : "    —     ")
                    + String(format: "%4d (%3.0f%%) ", s.unfilteredMatched, s.gt > 0 ? Double(s.unfilteredMatched) / Double(s.gt) * 100 : 0)
                    + (unfiltErr >= 0 ? String(format: "%7.4f   ", unfiltErr) : "    —     ")
                    + diff + isFast)
            }

            // Overall summary
            let totalGT = visibleAnnotations.count
            let filtTotal = stats.values.reduce(0) { $0 + $1.filteredMatched }
            let unfiltTotal = stats.values.reduce(0) { $0 + $1.unfilteredMatched }
            let filtAllErrs = stats.values.flatMap(\.filteredErrors)
            let unfiltAllErrs = stats.values.flatMap(\.unfilteredErrors)
            let filtMean = filtAllErrs.isEmpty ? 0.0 : filtAllErrs.reduce(0, +) / CGFloat(filtAllErrs.count)
            let unfiltMean = unfiltAllErrs.isEmpty ? 0.0 : unfiltAllErrs.reduce(0, +) / CGFloat(unfiltAllErrs.count)

            print("\n  OVERALL:")
            print("    GT frames: \(totalGT)")
            print("    Filtered:   \(filtTotal) matched (\(String(format: "%.1f%%", Double(filtTotal) / Double(max(totalGT, 1)) * 100))), mean error: \(String(format: "%.4f", filtMean))")
            print("    Unfiltered: \(unfiltTotal) matched (\(String(format: "%.1f%%", Double(unfiltTotal) / Double(max(totalGT, 1)) * 100))), mean error: \(String(format: "%.4f", unfiltMean))")
            if unfiltTotal > filtTotal {
                print("    Filter kills \(unfiltTotal - filtTotal) additional GT matches (\(String(format: "%.1f%%", Double(unfiltTotal - filtTotal) / Double(max(unfiltTotal, 1)) * 100)) of raw matches)")
            }

            print(String(repeating: "=", count: 75))
        }

        try #require(foundAny, "None of the target videos found")
    }
}

// MARK: - Ground Truth Model

/// Decodes `TestVideos/GroundTruth/*_clubhead_gt.json`.
private struct ClubHeadGT: Codable {
    let version: String
    let type: String
    let videoFileName: String
    let videoHash: String
    let totalFrames: Int
    let frameRate: Double
    let width: Int
    let height: Int
    let clubType: String?
    let annotatedFrames: Int
    let visibleFrames: Int
    let phaseTransitions: [String: Int]
    let annotations: [Annotation]

    struct Annotation: Codable {
        let frameIndex: Int
        let x: Double
        let y: Double
        let isVisible: Bool
    }
}

// MARK: - TrailAccuracyFootage

/// Ground-truth and video discovery for `TrailAccuracyTests`.
///
/// Lives at file scope because the suite's `.enabled(if:)` trait cannot reference
/// a static member of the suite type itself (circular macro reference).
private enum TrailAccuracyFootage {
    /// Ground truth files are tracked in the repo at `TestVideos/GroundTruth/`.
    static let gtDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // FlushedGolfCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlushedGolfCore
        .deletingLastPathComponent() // FlushedGolf repo root
        .appendingPathComponent("TestVideos")
        .appendingPathComponent("GroundTruth")

    static func discoverGTFiles() -> [URL] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: gtDirectory, includingPropertiesForKeys: nil) else {
            return []
        }
        return contents
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.contains("clubhead_gt") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func loadGT(from url: URL) throws -> ClubHeadGT {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ClubHeadGT.self, from: data)
    }

    /// Videos are resolved through `TestVideoCatalog` (TestVideos/ or
    /// `$FLUSHEDGOLF_TEST_VIDEOS`), trying the common container extensions.
    static func videoURL(for gt: ClubHeadGT) -> URL? {
        TestVideoCatalog.url(forFilename: gt.videoFileName)
    }

    /// True when at least one `*_clubhead_gt.json` file has its video on disk.
    /// Used by the suite's `.enabled(if:)` trait so every test is reported as
    /// skipped (not failed) on a checkout without footage.
    static var isAvailable: Bool {
        discoverGTFiles().contains { gtURL in
            guard let gt = try? loadGT(from: gtURL) else { return false }
            return videoURL(for: gt) != nil
        }
    }
}
