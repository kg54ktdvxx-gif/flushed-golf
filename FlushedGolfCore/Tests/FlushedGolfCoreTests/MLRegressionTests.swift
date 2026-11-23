// MARK: - MLRegressionTests.swift

// FlushedGolf ML Regression Testing
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import AVFoundation
import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - MLRegressionTests

/// Automated ML regression tests using human-validated ground truth data
///
/// Two types of tests:
/// 1. **Stored Accuracy Tests** - Quick validation that ground truth exists and was accurate
/// 2. **Live ML Tests** - Actually re-run ML on frames and compare to ground truth
///
/// Run: swift test --filter MLRegressionTests
@Suite("ML Regression Tests")
struct MLRegressionTests {
    // MARK: - Test Configuration

    enum AccuracyThresholds {
        static let clubHead: Float = 0.75
        static let ball: Float = 0.70
        static let phase: Float = 0.80
        static let overall: Float = 0.75
        static let positionTolerance: CGFloat = 0.08 // 8% normalized distance
    }

    // MARK: - Ground Truth Discovery

    /// Repo-level `TestVideos/` directory (tracked: `GroundTruth/`, `ExportedTrajectories/`;
    /// the video clips themselves are gitignored).
    private static let testVideosDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // FlushedGolfCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlushedGolfCore
        .deletingLastPathComponent() // FlushedGolf repo root
        .appendingPathComponent("TestVideos")

    /// Recursively finds JSON files under `TestVideos/` whose name contains `nameFragment`.
    ///
    /// A single recursive walk of `TestVideos/` already covers `TestVideos/GroundTruth/`;
    /// the previous implementation walked both and reported every GT file twice.
    private static func discoverJSONFiles(containing nameFragment: String) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: testVideosDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var seen = Set<String>()
        return enumerator.allObjects
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.contains(nameFragment) }
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
            .sorted { $0.path < $1.path }
    }

    static func discoverGroundTruthFiles() -> [URL] {
        discoverJSONFiles(containing: "ground_truth")
    }

    func discoverGroundTruthFiles() -> [URL] {
        Self.discoverGroundTruthFiles()
    }

    private static func loadGroundTruth(from url: URL) throws -> KeyFrameGroundTruth {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(KeyFrameGroundTruth.self, from: data)
    }

    private func loadGroundTruth(from url: URL) throws -> KeyFrameGroundTruth {
        try Self.loadGroundTruth(from: url)
    }

    /// Video for a key-frame GT file, resolved by its recorded `videoFileName` in the
    /// test footage directory (`TestVideos/` or `$FLUSHEDGOLF_TEST_VIDEOS`).
    private static func videoURL(for gt: KeyFrameGroundTruth) -> URL? {
        TestVideoCatalog.url(forFilename: gt.videoFileName)
    }

    private func videoURL(for gt: KeyFrameGroundTruth) -> URL? {
        Self.videoURL(for: gt)
    }

    /// True when at least one non-stub key-frame GT file has its video on disk.
    /// Gates the live key-frame tests so they report as skipped without footage.
    static var hasKeyFrameFootage: Bool {
        discoverGroundTruthFiles().contains { url in
            guard let gt = try? loadGroundTruth(from: url), !gt.isStub else { return false }
            return videoURL(for: gt) != nil
        }
    }

    /// True when at least one `*_clubhead_gt.json` file has its video on disk.
    /// Gates the annotated-GT regression tests so they report as skipped without footage.
    static var hasClubHeadFootage: Bool {
        discoverClubHeadGroundTruthFiles().contains { url in
            guard let gt = try? loadClubHeadGT(from: url) else { return false }
            return resolveVideoURL(for: gt) != nil
        }
    }

    private static let noKeyFrameFootageComment: Comment =
        "No non-stub *_ground_truth.json has its video on disk. \(TestFootage.enableHint)"

    /// The stored-accuracy tests read only the ground-truth JSON files (TestVideos/GroundTruth), which
    /// are not in the public copy: there they skip.
    static var hasGroundTruthFiles: Bool { !discoverGroundTruthFiles().isEmpty }

    private static let noGroundTruthComment: Comment = "No *_ground_truth.json files on disk (they are not in the public copy)."

    private static let noClubHeadFootageComment: Comment =
        "No *_clubhead_gt.json has its video on disk. \(TestFootage.enableHint)"

    // MARK: - Stored Accuracy Tests (Quick)

    @Test("Stored Club Head Accuracy", .enabled(if: MLRegressionTests.hasGroundTruthFiles, MLRegressionTests.noGroundTruthComment))
    func storedClubHeadAccuracy() throws {
        let groundTruthFiles = discoverGroundTruthFiles()

        try #require(!groundTruthFiles.isEmpty, "No ground truth files found. Run FlushedGolfValidator to create validation data.")

        var totalValidations = 0
        var correctValidations = 0
        var skippedStubs = 0

        for fileURL in groundTruthFiles {
            let groundTruth = try loadGroundTruth(from: fileURL)

            if groundTruth.isStub {
                skippedStubs += 1
                continue
            }

            // Check model version warning
            if !groundTruth.isValidForCurrentModels {
                print("⚠️ Ground truth for \(groundTruth.videoFileName) was validated with older models")
            }

            for validation in groundTruth.validations {
                guard validation.clubHeadPosition != nil else { continue }
                totalValidations += 1
                if validation.clubHeadMLCorrect { correctValidations += 1 }
            }
        }

        if skippedStubs > 0 {
            print("⚠️ Skipped \(skippedStubs) stub file(s) — run FlushedGolfValidator on-device to annotate")
        }

        guard totalValidations > 0 else {
            withKnownIssue("All ground truth files are stubs — run FlushedGolfValidator on-device to populate") {
                Issue.record("No club head validations found across \(groundTruthFiles.count) ground truth files")
            }
            return
        }

        let accuracy = Float(correctValidations) / Float(totalValidations)
        printReport(
            "STORED CLUB HEAD ACCURACY",
            correct: correctValidations,
            total: totalValidations,
            threshold: AccuracyThresholds.clubHead
        )

        #expect(accuracy >= AccuracyThresholds.clubHead)
    }

    @Test("Stored Ball Accuracy", .enabled(if: MLRegressionTests.hasGroundTruthFiles, MLRegressionTests.noGroundTruthComment))
    func storedBallAccuracy() throws {
        let groundTruthFiles = discoverGroundTruthFiles()
        try #require(!groundTruthFiles.isEmpty, "No ground truth files found")

        var total = 0, correct = 0

        for fileURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: fileURL)
            guard !gt.isStub else { continue }
            for v in gt.validations where v.ballPosition != nil {
                total += 1
                if v.ballMLCorrect { correct += 1 }
            }
        }

        guard total > 0 else {
            withKnownIssue("All ground truth files are stubs — run FlushedGolfValidator on-device to populate") {
                Issue.record("No ball validations found across \(groundTruthFiles.count) ground truth files")
            }
            return
        }
        let accuracy = Float(correct) / Float(total)
        printReport("STORED BALL ACCURACY", correct: correct, total: total, threshold: AccuracyThresholds.ball)
        #expect(accuracy >= AccuracyThresholds.ball)
    }

    @Test("Stored Phase Accuracy", .enabled(if: MLRegressionTests.hasGroundTruthFiles, MLRegressionTests.noGroundTruthComment))
    func storedPhaseAccuracy() throws {
        let groundTruthFiles = discoverGroundTruthFiles()
        try #require(!groundTruthFiles.isEmpty, "No ground truth files found")

        var total = 0, correct = 0

        for fileURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: fileURL)
            guard !gt.isStub else { continue }
            for v in gt.validations {
                total += 1
                if v.phaseMLCorrect { correct += 1 }
            }
        }

        guard total > 0 else {
            withKnownIssue("All ground truth files are stubs — run FlushedGolfValidator on-device to populate") {
                Issue.record("No phase validations found across \(groundTruthFiles.count) ground truth files")
            }
            return
        }
        let accuracy = Float(correct) / Float(total)
        printReport("STORED PHASE ACCURACY", correct: correct, total: total, threshold: AccuracyThresholds.phase)
        #expect(accuracy >= AccuracyThresholds.phase)
    }

    // MARK: - Live ML Tests (Re-run Detection)

    @Test(
        "Live Club Head Detection vs Ground Truth",
        .enabled(if: MLRegressionTests.hasKeyFrameFootage, MLRegressionTests.noKeyFrameFootageComment)
    )
    func liveClubHeadDetection() async throws {
        let groundTruthFiles = discoverGroundTruthFiles()
        try #require(!groundTruthFiles.isEmpty, "No ground truth files found")

        let clubService = YOLOClubDetectionService.yolo
        var total = 0, correct = 0
        var errors: [(video: String, frame: Int, expected: CGPoint, got: CGPoint?, error: CGFloat)] = []

        for gtURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: gtURL)
            guard !gt.isStub else { continue }

            // Find video by the GT's recorded filename (the GT lives in GroundTruth/, the clip
            // in the footage directory, so deriving the path from the GT URL never matched).
            guard let videoURL = videoURL(for: gt) else {
                print("⚠️ Video not found: \(gt.videoFileName)")
                continue
            }

            // Extract frames and test
            let extractor = try await FrameExtractor(url: videoURL)

            for validation in gt.validations {
                guard let expectedPos = validation.clubHeadPosition else { continue }
                total += 1

                do {
                    let pixelBuffer = try await extractor.extractFrame(at: validation.frameIndex)
                    let detection = try await clubService.detectClub(
                        in: pixelBuffer,
                        frameIndex: validation.frameIndex,
                        timestamp: validation.timestamp,
                        displayOrientation: .portrait
                    )

                    if let clubHead = detection.clubHead {
                        let detectedPos = CGPoint(
                            x: clubHead.boundingBox.midX,
                            y: clubHead.boundingBox.midY
                        )
                        let distance = detectedPos.distance(to: expectedPos)

                        if distance < AccuracyThresholds.positionTolerance {
                            correct += 1
                        } else {
                            errors.append((gt.videoFileName, validation.frameIndex, expectedPos, detectedPos, distance))
                        }
                    } else {
                        errors.append((gt.videoFileName, validation.frameIndex, expectedPos, nil, 1.0))
                    }
                } catch {
                    print("⚠️ Detection failed frame \(validation.frameIndex): \(error)")
                }
            }
        }

        guard total > 0 else {
            withKnownIssue("No testable frames — GT files are stubs or videos missing") {
                Issue.record("No live club head frames tested across \(groundTruthFiles.count) ground truth files")
            }
            return
        }

        let accuracy = Float(correct) / Float(total)

        print("\n" + String(repeating: "=", count: 60))
        print("LIVE CLUB HEAD DETECTION TEST")
        print(String(repeating: "=", count: 60))
        print("Total: \(total), Correct: \(correct)")
        print("Accuracy: \(formatPercent(accuracy)) (threshold: \(formatPercent(AccuracyThresholds.clubHead)))")
        print("Status: \(accuracy >= AccuracyThresholds.clubHead ? "✅ PASS" : "❌ FAIL")")

        if !errors.isEmpty {
            print("\nTop 5 Errors:")
            for e in errors.prefix(5) {
                let gotStr = e.got.map { "(\(String(format: "%.3f", $0.x)), \(String(format: "%.3f", $0.y)))" } ?? "nil"
                print(
                    "  \(e.video) frame \(e.frame): expected (\(String(format: "%.3f", e.expected.x)), \(String(format: "%.3f", e.expected.y))), got \(gotStr), error: \(String(format: "%.3f", e.error))"
                )
            }
        }
        print(String(repeating: "=", count: 60) + "\n")

        #expect(
            accuracy >= AccuracyThresholds.clubHead,
            "Live club head accuracy \(formatPercent(accuracy)) below threshold"
        )
    }

    @Test(
        "Live Ball Detection vs Ground Truth",
        .enabled(if: MLRegressionTests.hasKeyFrameFootage, MLRegressionTests.noKeyFrameFootageComment)
    )
    func liveBallDetection() async throws {
        let groundTruthFiles = discoverGroundTruthFiles()
        try #require(!groundTruthFiles.isEmpty, "No ground truth files found")

        let ballService = YOLOBallDetectionService.yolo
        var total = 0, correct = 0

        for gtURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: gtURL)
            guard !gt.isStub else { continue }

            guard let videoURL = videoURL(for: gt) else { continue }

            let extractor = try await FrameExtractor(url: videoURL)

            for validation in gt.validations {
                guard let expectedPos = validation.ballPosition else { continue }
                total += 1

                do {
                    let pixelBuffer = try await extractor.extractFrame(at: validation.frameIndex)
                    let detection = try await ballService.detectBall(
                        in: pixelBuffer,
                        frameIndex: validation.frameIndex,
                        timestamp: validation.timestamp,
                        displayOrientation: .portrait
                    )

                    if let ball = detection {
                        let distance = ball.center.distance(to: expectedPos)
                        if distance < AccuracyThresholds.positionTolerance {
                            correct += 1
                        }
                    }
                } catch {
                    // Detection failed
                }
            }
        }

        guard total > 0 else {
            withKnownIssue("No testable frames — GT files are stubs or videos missing") {
                Issue.record("No live ball frames tested across \(groundTruthFiles.count) ground truth files")
            }
            return
        }

        let accuracy = Float(correct) / Float(total)
        printReport("LIVE BALL DETECTION", correct: correct, total: total, threshold: AccuracyThresholds.ball)

        #expect(accuracy >= AccuracyThresholds.ball)
    }

    // MARK: - Model Version Check

    @Test("Ground Truth Model Version Compatibility", .enabled(if: MLRegressionTests.hasGroundTruthFiles, MLRegressionTests.noGroundTruthComment))
    func modelVersionCompatibility() throws {
        let groundTruthFiles = discoverGroundTruthFiles()
        try #require(!groundTruthFiles.isEmpty, "No ground truth files found")

        var outdatedCount = 0
        var currentCount = 0

        for gtURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: gtURL)
            guard !gt.isStub else { continue }

            if gt.isValidForCurrentModels {
                currentCount += 1
            } else {
                outdatedCount += 1
                let version = gt.modelVersions?.clubDetection ?? "unknown"
                print("⚠️ OUTDATED: \(gt.videoFileName) - validated with \(version)")
            }
        }

        print("\n" + String(repeating: "=", count: 60))
        print("MODEL VERSION COMPATIBILITY")
        print(String(repeating: "=", count: 60))
        print("Current Version: \(MLModelVersions.current.clubDetection)")
        print("Ground Truth Files: \(groundTruthFiles.count)")
        print("  Up-to-date: \(currentCount)")
        print("  Outdated:   \(outdatedCount)")

        if outdatedCount > 0 {
            print("\n⚠️ Re-validate outdated ground truth files for accurate regression testing!")
        }
        print(String(repeating: "=", count: 60) + "\n")

        // Don't fail on outdated - just warn
    }

    // MARK: - Club Head Annotation Regression Tests

    /// Discovers clubhead-specific ground truth files (*_clubhead_gt.json) which contain
    /// real human-annotated club head positions — separate from the stub ground_truth files.
    static func discoverClubHeadGroundTruthFiles() -> [URL] {
        discoverJSONFiles(containing: "clubhead_gt")
    }

    func discoverClubHeadGroundTruthFiles() -> [URL] {
        Self.discoverClubHeadGroundTruthFiles()
    }

    private static func loadClubHeadGT(from url: URL) throws -> ClubHeadGroundTruth {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ClubHeadGroundTruth.self, from: data)
    }

    private func loadClubHeadGT(from url: URL) throws -> ClubHeadGroundTruth {
        try Self.loadClubHeadGT(from: url)
    }

    /// Resolves the video file for a clubhead GT in the test footage directory
    /// (`TestVideos/` or `$FLUSHEDGOLF_TEST_VIDEOS`), handling filename mismatches
    /// (e.g., GT says "IMG_8164 (1).MOV" but actual file is "IMG_8164.MOV")
    private static func resolveVideoURL(for gt: ClubHeadGroundTruth) -> URL? {
        // Try exact filename first (with container-extension fallbacks)
        if let exact = TestVideoCatalog.url(forFilename: gt.videoFileName) {
            return exact
        }

        // Try stripping " (1)" suffix (common Finder rename pattern)
        let cleaned = gt.videoFileName.replacingOccurrences(of: " (1)", with: "")
        if cleaned != gt.videoFileName, let cleanedURL = TestVideoCatalog.url(forFilename: cleaned) {
            return cleanedURL
        }

        return nil
    }

    private func resolveVideoURL(for gt: ClubHeadGroundTruth, relativeTo gtURL: URL) -> URL? {
        Self.resolveVideoURL(for: gt)
    }

    @Test(
        "Live Club Head Position Regression (Annotated GT)",
        .enabled(if: MLRegressionTests.hasClubHeadFootage, MLRegressionTests.noClubHeadFootageComment)
    )
    func liveClubHeadPositionRegression() async throws {
        let gtFiles = discoverClubHeadGroundTruthFiles()

        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found in TestVideos/GroundTruth/")

        let clubService = YOLOClubDetectionService.yolo
        var totalFrames = 0
        var withinTolerance = 0
        var totalPositionError: CGFloat = 0
        var missedDetections = 0
        var videosProcessed = 0
        var perVideoResults: [(video: String, frames: Int, correct: Int, meanError: CGFloat)] = []

        for gtURL in gtFiles {
            let gt = try loadClubHeadGT(from: gtURL)

            guard let videoURL = resolveVideoURL(for: gt, relativeTo: gtURL) else {
                print("  SKIP: Video not found for \(gt.videoFileName)")
                continue
            }

            let visibleAnnotations = gt.annotations.filter(\.isVisible)
            guard !visibleAnnotations.isEmpty else { continue }

            videosProcessed += 1
            let extractor = try await FrameExtractor(url: videoURL)

            var videoFrames = 0
            var videoCorrect = 0
            var videoErrorSum: CGFloat = 0

            // Sample up to 30 evenly-spaced frames per video (avoid running 271 YOLO inferences)
            let sampleRate = max(1, visibleAnnotations.count / 30)
            let sampled = stride(from: 0, to: visibleAnnotations.count, by: sampleRate)
                .map { visibleAnnotations[$0] }

            for annotation in sampled {
                let expectedPos = CGPoint(x: annotation.x, y: annotation.y)

                do {
                    let pixelBuffer = try await extractor.extractFrame(at: annotation.frameIndex)
                    let detection = try await clubService.detectClub(
                        in: pixelBuffer,
                        frameIndex: annotation.frameIndex,
                        timestamp: Double(annotation.frameIndex) / gt.frameRate,
                        displayOrientation: .portrait
                    )

                    if let clubHead = detection.clubHead {
                        let detectedPos = CGPoint(
                            x: clubHead.boundingBox.midX,
                            y: clubHead.boundingBox.midY
                        )
                        let distance = detectedPos.distance(to: expectedPos)
                        totalPositionError += distance
                        videoErrorSum += distance
                        totalFrames += 1
                        videoFrames += 1

                        if distance < AccuracyThresholds.positionTolerance {
                            withinTolerance += 1
                            videoCorrect += 1
                        }
                    } else {
                        missedDetections += 1
                    }
                } catch {
                    missedDetections += 1
                }
            }

            if videoFrames > 0 {
                perVideoResults.append((
                    video: gt.videoFileName,
                    frames: videoFrames,
                    correct: videoCorrect,
                    meanError: videoErrorSum / CGFloat(videoFrames)
                ))
            }
        }

        // Report
        print("\n" + String(repeating: "=", count: 70))
        print("CLUB HEAD POSITION REGRESSION (from annotated clubhead_gt.json)")
        print(String(repeating: "=", count: 70))
        print("Videos processed: \(videosProcessed)")
        print("Frames with detection: \(totalFrames) (missed: \(missedDetections))")
        print("Within \(AccuracyThresholds.positionTolerance * 100)% tolerance: \(withinTolerance)")

        if totalFrames > 0 {
            let accuracy = Float(withinTolerance) / Float(totalFrames)
            let meanError = totalPositionError / CGFloat(totalFrames)
            // Position accuracy measured among detected frames only (detection rate is
            // tested separately). macOS has ~20% mean error (vs 8.6% on-device) due to
            // CGImage ARGB→BGRA conversion and no ANE. Thresholds set to catch regressions,
            // not to match on-device accuracy.
            #if os(iOS)
            let threshold = AccuracyThresholds.clubHead // 75%
            #else
            let threshold: Float = 0.15 // macOS baseline: ~25% at 8% tolerance. Gate at 15%.
            #endif

            print("Accuracy: \(formatPercent(accuracy)) (threshold: \(formatPercent(threshold)))")
            print("Mean position error: \(String(format: "%.4f", meanError))")

            print("\nPer-Video Breakdown:")
            for r in perVideoResults {
                let acc = r.frames > 0 ? Float(r.correct) / Float(r.frames) : 0
                print("  \(r.video): \(formatPercent(acc)) (\(r.correct)/\(r.frames)), mean error: \(String(format: "%.4f", r.meanError))")
            }

            print("Status: \(accuracy >= threshold ? "PASS" : "FAIL")")
            print(String(repeating: "=", count: 70) + "\n")

            #expect(
                accuracy >= threshold,
                "Club head position regression: \(formatPercent(accuracy)) below \(formatPercent(threshold)) threshold"
            )
        }
    }

    @Test(
        "Club Head Detection Rate (Annotated GT)",
        .enabled(if: MLRegressionTests.hasClubHeadFootage, MLRegressionTests.noClubHeadFootageComment)
    )
    func clubHeadDetectionRateRegression() async throws {
        let gtFiles = discoverClubHeadGroundTruthFiles()
        try #require(!gtFiles.isEmpty, "No clubhead_gt.json files found")

        let clubService = YOLOClubDetectionService.yolo
        var totalVisible = 0
        var detected = 0

        for gtURL in gtFiles {
            let gt = try loadClubHeadGT(from: gtURL)

            guard let videoURL = resolveVideoURL(for: gt, relativeTo: gtURL) else { continue }

            let visibleAnnotations = gt.annotations.filter(\.isVisible)
            guard !visibleAnnotations.isEmpty else { continue }

            let extractor = try await FrameExtractor(url: videoURL)

            // Sample every 10th visible frame for speed
            let sampled = stride(from: 0, to: visibleAnnotations.count, by: 10)
                .map { visibleAnnotations[$0] }

            for annotation in sampled {
                totalVisible += 1
                do {
                    let pixelBuffer = try await extractor.extractFrame(at: annotation.frameIndex)
                    let detection = try await clubService.detectClub(
                        in: pixelBuffer,
                        frameIndex: annotation.frameIndex,
                        timestamp: Double(annotation.frameIndex) / gt.frameRate,
                        displayOrientation: .portrait
                    )
                    if detection.clubHead != nil {
                        detected += 1
                    }
                } catch {
                    // Detection failed
                }
            }
        }

        guard totalVisible > 0 else { return }

        let detectionRate = Float(detected) / Float(totalVisible)
        // macOS YOLO detection rate is ~50% (no ANE, CGImage conversion artifacts)
        // vs ~92% on-device iOS. Use platform-appropriate threshold.
        #if os(iOS)
        let threshold: Float = 0.70
        #else
        let threshold: Float = 0.40
        #endif

        print("\n" + String(repeating: "=", count: 70))
        print("CLUB HEAD DETECTION RATE (annotated visible frames)")
        print(String(repeating: "=", count: 70))
        print("Visible frames tested: \(totalVisible), Detected: \(detected)")
        print("Detection rate: \(formatPercent(detectionRate)) (threshold: \(formatPercent(threshold)))")
        print("Status: \(detectionRate >= threshold ? "PASS" : "FAIL")")
        print(String(repeating: "=", count: 70) + "\n")

        #expect(
            detectionRate >= threshold,
            "Club head detection rate \(formatPercent(detectionRate)) below 70% threshold"
        )
    }

    // MARK: - Summary Test

    @Test("Overall ML Pipeline Summary")
    func overallSummary() throws {
        let groundTruthFiles = discoverGroundTruthFiles()

        guard !groundTruthFiles.isEmpty else {
            print("""

            ╔════════════════════════════════════════════════════════════╗
            ║  NO GROUND TRUTH DATA FOUND                                ║
            ╠════════════════════════════════════════════════════════════╣
            ║  To create ground truth data:                              ║
            ║  1. Open FlushedGolfValidator app                          ║
            ║  2. Load a test video and run ML analysis                  ║
            ║  3. Switch to Key Frames mode                              ║
            ║  4. Validate each frame (mark ML correct/wrong)            ║
            ║  5. Export ground truth JSON                               ║
            ╚════════════════════════════════════════════════════════════╝

            """)
            return
        }

        var stats = AccuracyStats()

        for gtURL in groundTruthFiles {
            let gt = try loadGroundTruth(from: gtURL)
            guard !gt.isStub else { continue }
            stats.videosProcessed += 1

            if !gt.isValidForCurrentModels {
                stats.outdatedGroundTruth += 1
            }

            for v in gt.validations {
                if v.clubHeadPosition != nil {
                    stats.clubHeadTotal += 1
                    if v.clubHeadMLCorrect { stats.clubHeadCorrect += 1 }
                }
                if v.ballPosition != nil {
                    stats.ballTotal += 1
                    if v.ballMLCorrect { stats.ballCorrect += 1 }
                }
                stats.phaseTotal += 1
                if v.phaseMLCorrect { stats.phaseCorrect += 1 }
            }
        }

        print("""

        ╔════════════════════════════════════════════════════════════╗
        ║              ML PIPELINE REGRESSION SUMMARY                ║
        ╠════════════════════════════════════════════════════════════╣
        ║  Ground Truth Files:  \(String(format: "%3d", groundTruthFiles.count))                                   ║
        ║  Videos Validated:    \(String(format: "%3d", stats.videosProcessed))                                   ║
        ║  Outdated GT Files:   \(String(format: "%3d", stats.outdatedGroundTruth))   \(stats
            .outdatedGroundTruth > 0 ? "⚠️" : "✅")                            ║
        ╠════════════════════════════════════════════════════════════╣
        ║  COMPONENT           ACCURACY      THRESHOLD    STATUS     ║
        ╠════════════════════════════════════════════════════════════╣
        ║  Club Head:          \(formatPercent(stats.clubHeadAccuracy).padding(
            toLength: 8,
            withPad: " ",
            startingAt: 0
        ))      \(formatPercent(AccuracyThresholds.clubHead))       \(stats.clubHeadAccuracy >= AccuracyThresholds
            .clubHead ? "✅ PASS" : "❌ FAIL")    ║
        ║  Ball:               \(formatPercent(stats.ballAccuracy).padding(
            toLength: 8,
            withPad: " ",
            startingAt: 0
        ))      \(formatPercent(AccuracyThresholds.ball))       \(stats.ballAccuracy >= AccuracyThresholds
            .ball ? "✅ PASS" : "❌ FAIL")    ║
        ║  Phase:              \(formatPercent(stats.phaseAccuracy).padding(
            toLength: 8,
            withPad: " ",
            startingAt: 0
        ))      \(formatPercent(AccuracyThresholds.phase))       \(stats.phaseAccuracy >= AccuracyThresholds
            .phase ? "✅ PASS" : "❌ FAIL")    ║
        ╠════════════════════════════════════════════════════════════╣
        ║  OVERALL:            \(formatPercent(stats.overallAccuracy).padding(
            toLength: 8,
            withPad: " ",
            startingAt: 0
        ))      \(formatPercent(AccuracyThresholds.overall))       \(stats.overallAccuracy >= AccuracyThresholds
            .overall ? "✅ PASS" : "❌ FAIL")    ║
        ╚════════════════════════════════════════════════════════════╝

        """)
    }

    // MARK: - Helpers

    private func printReport(_ title: String, correct: Int, total: Int, threshold: Float) {
        let accuracy = Float(correct) / Float(total)
        print("\n" + String(repeating: "=", count: 60))
        print(title)
        print(String(repeating: "=", count: 60))
        print("Total: \(total), Correct: \(correct)")
        print("Accuracy: \(formatPercent(accuracy)) (threshold: \(formatPercent(threshold)))")
        print("Status: \(accuracy >= threshold ? "✅ PASS" : "❌ FAIL")")
        print(String(repeating: "=", count: 60) + "\n")
    }

    private func formatPercent(_ value: Float) -> String {
        String(format: "%.1f%%", value * 100)
    }
}

// MARK: - AccuracyStats

private struct AccuracyStats {
    var videosProcessed = 0
    var outdatedGroundTruth = 0
    var clubHeadTotal = 0
    var clubHeadCorrect = 0
    var ballTotal = 0
    var ballCorrect = 0
    var phaseTotal = 0
    var phaseCorrect = 0

    var clubHeadAccuracy: Float {
        clubHeadTotal > 0 ? Float(clubHeadCorrect) / Float(clubHeadTotal) : 0
    }

    var ballAccuracy: Float {
        ballTotal > 0 ? Float(ballCorrect) / Float(ballTotal) : 0
    }

    var phaseAccuracy: Float {
        phaseTotal > 0 ? Float(phaseCorrect) / Float(phaseTotal) : 0
    }

    var overallAccuracy: Float {
        let total = clubHeadTotal + ballTotal + phaseTotal
        let correct = clubHeadCorrect + ballCorrect + phaseCorrect
        return total > 0 ? Float(correct) / Float(total) : 0
    }
}

// MARK: - MLModelVersions

private struct MLModelVersions: Codable, Equatable {
    let clubDetection: String
    let ballDetection: String
    let phaseClassification: String
    let poseEstimation: String

    static let current = MLModelVersions(
        clubDetection: "GolfClubKeypoints-INT8-v5-real",
        ballDetection: "GolfBallDetection-v1.0",
        phaseClassification: "SwingPhaseTCN-v9+CNN-v2b-INT8",
        poseEstimation: "MotionBERT3DLifting-INT8-v1.0"
    )

    var isCurrentVersion: Bool {
        self == MLModelVersions.current
    }
}

// MARK: - KeyFrameGroundTruth

private struct KeyFrameGroundTruth: Codable {
    let version: String?
    let videoFileName: String
    let videoHash: String
    let totalFrames: Int
    let frameRate: Double
    let modelVersions: MLModelVersions?
    let validations: [KeyFrameValidation]
    let validatedBy: String
    let exportedAt: Date

    var isValidForCurrentModels: Bool {
        modelVersions?.isCurrentVersion ?? false
    }

    /// Stub/template files have placeholder data (frameIndex=-1, validatedBy contains "STUB"/"TEMPLATE")
    /// and should be skipped in accuracy tests until on-device annotation is complete.
    var isStub: Bool {
        validatedBy.contains("STUB") || validatedBy.contains("TEMPLATE") || validatedBy
            .contains("NOT VALIDATED") || totalFrames == -1
    }
}

// MARK: - KeyFrameValidation

private struct KeyFrameValidation: Codable {
    let frameIndex: Int
    let timestamp: TimeInterval
    let clubHeadPosition: CGPoint?
    let clubHeadMLCorrect: Bool
    let ballPosition: CGPoint?
    let ballMLCorrect: Bool
    let phase: SwingPhase
    let phaseMLCorrect: Bool
    let validatedAt: Date

    // Optional ML predictions (for newer exports)
    let mlClubHeadPosition: CGPoint?
    let mlClubHeadConfidence: Float?
    let mlBallPosition: CGPoint?
    let mlBallConfidence: Float?
    let mlPhase: SwingPhase?
    let mlPhaseConfidence: Float?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        frameIndex = try container.decode(Int.self, forKey: .frameIndex)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        clubHeadPosition = try container.decodeIfPresent(CGPoint.self, forKey: .clubHeadPosition)
        clubHeadMLCorrect = try container.decode(Bool.self, forKey: .clubHeadMLCorrect)
        ballPosition = try container.decodeIfPresent(CGPoint.self, forKey: .ballPosition)
        ballMLCorrect = try container.decode(Bool.self, forKey: .ballMLCorrect)
        phase = try container.decode(SwingPhase.self, forKey: .phase)
        phaseMLCorrect = try container.decode(Bool.self, forKey: .phaseMLCorrect)
        validatedAt = try container.decode(Date.self, forKey: .validatedAt)

        // Optional fields
        mlClubHeadPosition = try container.decodeIfPresent(CGPoint.self, forKey: .mlClubHeadPosition)
        mlClubHeadConfidence = try container.decodeIfPresent(Float.self, forKey: .mlClubHeadConfidence)
        mlBallPosition = try container.decodeIfPresent(CGPoint.self, forKey: .mlBallPosition)
        mlBallConfidence = try container.decodeIfPresent(Float.self, forKey: .mlBallConfidence)
        mlPhase = try container.decodeIfPresent(SwingPhase.self, forKey: .mlPhase)
        mlPhaseConfidence = try container.decodeIfPresent(Float.self, forKey: .mlPhaseConfidence)
    }
}

// MARK: - ClubHeadGroundTruth (for *_clubhead_gt.json files)

/// Decodes the clubhead-specific ground truth format, which contains real human-annotated
/// club head positions and phase transition frames. These files are NOT stubs.
private struct ClubHeadGroundTruth: Codable {
    let version: String
    let type: String
    let videoFileName: String
    let videoHash: String
    let totalFrames: Int
    let frameRate: Double
    let width: Int
    let height: Int
    let annotatedFrames: Int
    let visibleFrames: Int
    let phaseTransitions: [String: Int]
    let annotations: [ClubHeadAnnotation]
}

private struct ClubHeadAnnotation: Codable {
    let frameIndex: Int
    let x: Double
    let y: Double
    let isVisible: Bool
}

// MARK: - FrameExtractor

private actor FrameExtractor {
    private let generator: AVAssetImageGenerator
    private let frameRate: Double

    init(url: URL) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw NSError(domain: "MLRegressionTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }

        self.frameRate = try await Double(videoTrack.load(.nominalFrameRate))
        self.generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
    }

    func extractFrame(at frameIndex: Int) throws -> CVPixelBuffer {
        let timestamp = Double(frameIndex) / frameRate
        let time = CMTime(seconds: timestamp, preferredTimescale: 600)
        let cgImage = try generator.copyCGImage(at: time, actualTime: nil)

        // Convert to CVPixelBuffer
        let width = cgImage.width
        let height = cgImage.height
        var pixelBuffer: CVPixelBuffer?

        // BGRA format — matches what the camera/pipeline produces on-device.
        // Previously used ARGB + noneSkipFirst, which swapped R↔B channels
        // and caused catastrophic YOLO detection failure on macOS.
        CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true
            ] as CFDictionary,
            &pixelBuffer
        )

        guard let buffer = pixelBuffer else {
            throw NSError(
                domain: "MLRegressionTests",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create pixel buffer"]
            )
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        )
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        return buffer
    }
}

// MARK: - CGPoint Extension

extension CGPoint {
    fileprivate func distance(to other: CGPoint) -> CGFloat {
        sqrt(pow(x - other.x, 2) + pow(y - other.y, 2))
    }
}
