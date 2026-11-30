// MARK: - AnalysisResume.swift

// FlushedGolf - Finishes analyses that were stopped part way

import FlushedGolfCore
import Foundation
import SwiftData

// MARK: - AnalysisResume

/// At launch, analyses again every swing whose analysis never finished: one with no analysis saved,
/// or one still marked as analysing from an earlier run (nothing can be analysing yet at launch).
///
/// Until 18 Nov 2026 an import or a filmed swing whose analysis was stopped (the app closed by iOS
/// in the background, the phone restarted) stayed as a bare video, with "Import the video again"
/// over it, or showed "Analysing" for ever. Found on the simulator when it rebooted during an import.
///
/// One at a time, as imports are; the library tiles show the progress. A swing whose analysis fails
/// is marked "Failed" and not tried again at the next launch.
@MainActor
enum AnalysisResume {
    static let failedStage = "Failed"

    /// The swings to analyse again, oldest first
    static func unfinished(in swings: [RecordedSwing], fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [RecordedSwing] {
        swings
            .filter { swing in
                guard swing.processingStage != failedStage, fileExists(swing.videoURL) else { return false }
                let hasAnalysis = swing.analysisCache != nil || swing.clubs != nil || swing.poses != nil
                return swing.isProcessing || !hasAnalysis
            }
            .sorted { $0.recordedAt < $1.recordedAt }
    }

    static func runAtLaunch(modelContext: ModelContext, processor: any VideoProcessingServiceProtocol) async {
        let swings = (try? modelContext.fetch(FetchDescriptor<RecordedSwing>())) ?? []
        let pending = unfinished(in: swings)
        guard !pending.isEmpty else { return }
        AppLog.processing.info("Analysis resume: \(pending.count, privacy: .public) swings were not finished")
        // Every one shows "Analysing" on its tile straight away
        await run(pending, modelContext: modelContext, processor: processor)
    }

    /// Analyses `pending` one at a time, marking each analysing, then done or failed; `onEach`
    /// after each one
    static func run(
        _ pending: [RecordedSwing], modelContext: ModelContext, processor: any VideoProcessingServiceProtocol,
        onEach: () -> Void = {}
    ) async {
        guard !pending.isEmpty else { return }
        for swing in pending {
            swing.isProcessing = true
            swing.processingProgress = 0
            swing.processingStage = nil
        }
        try? modelContext.save()

        for swing in pending where swing.modelContext != nil && !swing.isDeleted {
            do {
                try await processor.processSwing(swing)
                swing.processingStage = nil
            } catch {
                AppLog.processing.error("Analysis resume failed: \(error.localizedDescription)")
                swing.processingStage = failedStage
            }
            swing.isProcessing = false
            swing.processingProgress = 1
            try? modelContext.save()
            onEach()
        }
    }
}
