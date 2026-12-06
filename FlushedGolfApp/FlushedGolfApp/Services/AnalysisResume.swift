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
/// keeps why (`RecordedSwing.analysisFailure`, stored since 1 Dec 2026) and is not tried again at
/// the next launch: until then "Failed" was kept only in memory, and it was (audit A8). A swing
/// whose analysis was only stopped (cancelled) is left unfinished and tried again.
@MainActor
enum AnalysisResume {
    static let failedStage = "Failed"

    /// The swings to analyse again, oldest first
    static func unfinished(in swings: [RecordedSwing], fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [RecordedSwing] {
        swings
            .filter { swing in
                guard swing.analysisFailure == nil, swing.processingStage != failedStage, fileExists(swing.videoURL) else { return false }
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
                try await AnalysisTasks.run(swing.id) { try await processor.processSwing(swing) }
                swing.processingStage = nil
                swing.analysisFailure = nil
            } catch {
                guard swing.modelContext != nil, !swing.isDeleted else { continue }
                switch AnalysisEnd.of(error, cancelled: Task.isCancelled) {
                case .stopped:
                    // Left unfinished, for the next time
                    AppLog.processing.info("Analysis resume stopped: \(error.localizedDescription)")
                    swing.processingStage = nil
                case let .failed(reason):
                    AppLog.processing.error("Analysis resume failed: \(reason)")
                    swing.processingStage = failedStage
                    swing.analysisFailure = reason
                }
            }
            swing.isProcessing = false
            swing.processingProgress = 1
            try? modelContext.save()
            onEach()
        }
    }
}

// MARK: - AnalysisEnd

/// How an analysis that threw ended (audit A5 and A8, 1 Dec 2026): stopped, when it was cancelled
/// (iOS took the background time back as the phone locked, or the swing was deleted), or failed.
/// A stopped swing is left unfinished and analysed later; only a failure is kept with the swing.
enum AnalysisEnd: Equatable {
    case stopped
    case failed(String)

    nonisolated static func of(_ error: any Error, cancelled: Bool) -> AnalysisEnd {
        cancelled || error is CancellationError ? .stopped : .failed(error.localizedDescription)
    }
}

// MARK: - AnalysisTasks

/// Every running analysis, by swing, so that deleting a swing stops its analysis (audit A7,
/// 1 Dec 2026). Until then an analysis went on working on a video that had just been removed,
/// holding the phone's time and heat; only filming held such a delete back until it ended.
@MainActor
enum AnalysisTasks {
    private static var running: [UUID: [UUID: () -> Void]] = [:]

    /// Registers a way to stop an analysis of `swing`; `token` tells this one from another of the
    /// same swing. Call `unregister` when it ends.
    static func register(_ swing: UUID, token: UUID, cancel: @escaping () -> Void) {
        running[swing, default: [:]][token] = cancel
    }

    static func unregister(_ swing: UUID, token: UUID) {
        running[swing]?[token] = nil
        if running[swing]?.isEmpty == true { running[swing] = nil }
    }

    /// Stops every analysis of `swing`. It ends as stopped, not failed, and writes nothing to a
    /// swing that has gone.
    static func cancel(_ swing: UUID) {
        running[swing]?.values.forEach { $0() }
    }

    /// Stops every analysis (Settings › Delete All Swings)
    static func cancelAll() {
        running.values.forEach { $0.values.forEach { $0() } }
    }

    static func isRunning(_ swing: UUID) -> Bool { running[swing] != nil }

    /// Runs `work` as an analysis of `swing` that deleting the swing stops. Stopping the caller
    /// stops it too.
    static func run(_ swing: UUID, _ work: @escaping @MainActor () async throws -> Void) async throws {
        let task = Task { @MainActor in try await work() }
        let token = UUID()
        register(swing, token: token) { task.cancel() }
        defer { unregister(swing, token: token) }
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}
