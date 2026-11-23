// MARK: - StoredAnalysisRepair.swift

// FlushedGolf - One-off repairs to swings saved by older versions of the analysis

import AVFoundation
import FlushedGolfCore
import Foundation
import SwiftData

// MARK: - StoredAnalysisRepair

/// Clears the swing timing (backswing, downswing, tempo) saved on swings where no swing was found
/// from the club. Their timing came from the phase models' labels, wrong on three of five clips,
/// and reached the Swings tiles and Progress. Analyses from 18 Nov 2026 save none
/// (`SwingMetrics.withoutSwingTiming`); this does the same once for the swings saved before.
///
/// A swing whose saved analysis can't be read is left alone, as is every swing with a found swing.
@MainActor
enum StoredAnalysisRepair {
    static let doneKey = "repair_no_swing_timing_2026_11_18"

    /// Runs the repair once per install
    static func runIfNeeded(modelContext: ModelContext, defaults: UserDefaults = .standard) async {
        guard !defaults.bool(forKey: doneKey) else { return }
        let repaired = await clearTimingWithoutSwing(modelContext: modelContext)
        defaults.set(true, forKey: doneKey)
        AppLog.storage.info("Stored analysis repair: cleared the timing of \(repaired, privacy: .public) swings with no swing found")
    }

    /// - Returns: how many swings had their timing cleared
    @discardableResult
    static func clearTimingWithoutSwing(modelContext: ModelContext) async -> Int {
        let swings = (try? modelContext.fetch(FetchDescriptor<RecordedSwing>())) ?? []
        var repaired = 0
        for swing in swings where !swing.isProcessing {
            guard let metricsData = swing.metrics else { continue }
            let cache = swing.analysisCache
            let swingFound: Bool? = await Task.detached(priority: .utility) {
                Self.swingFound(inAnalysis: cache)
            }.value
            // Unreadable analysis: leave it. Found swing: its timing came from the club
            guard swingFound == false,
                  let metrics = try? JSONDecoder().decode(SwingMetrics.self, from: metricsData),
                  metrics.tempoRatio != 0 || metrics.backswingDuration != 0 || metrics.downswingDuration != 0,
                  let cleared = try? JSONEncoder().encode(metrics.withoutSwingTiming())
            else { continue }
            swing.metrics = cleared
            repaired += 1
        }
        if repaired > 0 {
            try? modelContext.save()
        }
        return repaired
    }

    /// Whether a saved analysis holds a swing found from the club. Only the `clubSwing` field is
    /// decoded, not the frames. No analysis (swings saved before October 2026): false. An analysis
    /// that can't be read: nil.
    nonisolated static func swingFound(inAnalysis data: Data?) -> Bool? {
        guard let data else { return false }
        struct Probe: Decodable {
            let clubSwing: SwingFinder.Swing?
        }
        guard let probe = try? JSONDecoder().decode(Probe.self, from: data) else { return nil }
        return probe.clubSwing != nil
    }
}

// MARK: - StoredClipFiguresRepair

/// Reads again, from the picture, the length and frame rate stored for swings whose stored
/// length does not match their picture.
///
/// Until 22 Nov 2026 both figures were taken from the whole file. The swings filmed that day had
/// their sound stamped up to 19 s late, so a 4 s clip was stored as 6 to 23 s long at 20 to 163
/// frames a second (it was filmed at 118 or 232). Stepping by frame, the strike view, compare and
/// the path's colours all go by the stored rate. Swings saved since read their figures from the
/// picture (`MetadataExtractor`); this does the same once for those saved before.
///
/// The check is cheap (the picture's own length against the stored one); only a swing that
/// fails it has its clip read through. A swing whose video is missing or unreadable is left alone.
@MainActor
enum StoredClipFiguresRepair {
    static let doneKey = "repair_clip_figures_2026_11_22"

    /// The stored length may differ from the picture's by this much, seconds, and by this share
    static let slack: TimeInterval = 0.05
    static let slackShare = 0.02

    /// Runs the repair once per install
    static func runIfNeeded(modelContext: ModelContext, defaults: UserDefaults = .standard) async {
        guard !defaults.bool(forKey: doneKey) else { return }
        let repaired = await rereadFigures(modelContext: modelContext)
        defaults.set(true, forKey: doneKey)
        AppLog.storage.info("Stored clip figures repair: read again the length and frame rate of \(repaired, privacy: .public) swings")
    }

    /// - Returns: how many swings had their figures read again
    @discardableResult
    static func rereadFigures(modelContext: ModelContext, extractor: MetadataExtractor = MetadataExtractor()) async -> Int {
        let swings = (try? modelContext.fetch(FetchDescriptor<RecordedSwing>())) ?? []
        var repaired = 0
        for swing in swings where !swing.isProcessing {
            let url = swing.videoURL
            guard FileManager.default.fileExists(atPath: url.path),
                  let pictureLength = await Self.pictureLength(of: url),
                  abs(swing.duration - pictureLength) > max(slack, slackShare * pictureLength),
                  let metadata = try? await extractor.extractMetadata(from: url),
                  metadata.frameRate > 0, metadata.duration > 0
            else { continue }
            swing.frameRate = metadata.frameRate
            swing.duration = metadata.duration
            repaired += 1
        }
        if repaired > 0 {
            try? modelContext.save()
        }
        return repaired
    }

    /// How long the clip's picture runs, seconds; nil when the file has no picture or cannot be read
    nonisolated static func pictureLength(of url: URL) async -> TimeInterval? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange) else { return nil }
        let seconds = range.duration.seconds
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}

