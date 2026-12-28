// MARK: - SwingReanalysis.swift

// FlushedGolf - A stored swing analysed again from its video
//
// The analysis changes, and a swing keeps the result it was given on the day. On 22 Nov 2026 the
// app learned not to draw a club path when the club head left the picture, and the owner's seven
// indoor swings, analysed that morning, could not show it: their stored analysis holds no box
// round the club, which is the only sign of a club cut off by the picture's edge. The video is
// still there, so the swing is analysed again from it.
//
// The old analysis stays until the new one is whole. `VideoProcessingService.processSwing` writes
// nothing to the swing until it has finished, so an analysis that fails, or that is cut short by
// the app being closed, leaves every result as it was. (Closed part way, the swing is still
// marked as analysing, and `AnalysisResume` analyses it again at the next launch.)
//
// One analysis runs at a time: this waits for one that is already running.

import FlushedGolfCore
import Foundation
import SwiftData

extension RecordedSwing {
    /// Still in the library. A swing can be deleted while it is being analysed, and nothing may
    /// be written to it afterwards.
    var isStillInLibrary: Bool {
        modelContext != nil && !isDeleted
    }
}

@MainActor
enum SwingReanalysis {
    enum Outcome: Equatable {
        /// The swing has a new analysis
        case analysed
        /// It could not be analysed again; its earlier analysis is as it was
        case failed
        /// It was already being analysed, so nothing was started
        case busy
        /// It was deleted meanwhile
        case gone
    }

    /// How often it looks whether another analysis has ended
    static let waitStep: Duration = .milliseconds(200)

    /// Analyses `swing` again from its video, with the analysis the app has now.
    ///
    /// The swing shows as analysing while this runs (its tile and its own screen read
    /// `isProcessing`), and its own screen reads the new analysis when that goes off.
    @discardableResult
    static func run(_ swing: RecordedSwing, modelContext: ModelContext, processor: any VideoProcessingServiceProtocol) async -> Outcome {
        guard swing.isStillInLibrary else { return .gone }
        guard !swing.isProcessing else { return .busy }
        swing.isProcessing = true
        swing.processingProgress = 0
        swing.processingStage = nil
        try? modelContext.save()

        // One at a time: the models and the pipeline are shared with filming and importing
        while processor.isProcessing {
            try? await Task.sleep(for: waitStep)
            guard swing.isStillInLibrary else { return .gone }
        }

        var outcome = Outcome.analysed
        var failure: String?
        do {
            try await AnalysisTasks.run(swing.id) { try await processor.processSwing(swing) }
        } catch {
            AppLog.processing.error("Analysing a swing again failed: \(error.localizedDescription)")
            outcome = .failed
            if case let .failed(reason) = AnalysisEnd.of(error, cancelled: Task.isCancelled) { failure = reason }
        }
        guard swing.isStillInLibrary else { return .gone }
        swing.isProcessing = false
        swing.processingProgress = 1
        // Never "Failed" on a swing that keeps its old analysis; a swing with none keeps why it failed
        swing.processingStage = nil
        let hasAnalysis = swing.analysisCache != nil || swing.clubs != nil || swing.poses != nil
        if outcome == .analysed {
            swing.analysisFailure = nil
        } else if !hasAnalysis, let failure {
            swing.analysisFailure = failure
        }
        try? modelContext.save()
        return outcome
    }

    /// Sets the camera view the golfer chose and analyses the swing again with it: the checks from
    /// behind depend on the view. If that analysis fails the view goes back to what it was, so the
    /// swing never says one view over an analysis made with another. Returns nil when there was
    /// nothing to do: the same view, no view, or a swing already being analysed.
    ///
    /// From Swings (touch and hold › View) and from the review, where an unrecognised view is asked.
    @discardableResult
    static func changeView(
        of swing: RecordedSwing, to view: DetectedCameraView, modelContext: ModelContext, processor: any VideoProcessingServiceProtocol
    ) async -> Outcome? {
        guard view != .unknown, swing.cameraAngle != view.rawValue, !swing.isProcessing, swing.isStillInLibrary else { return nil }
        let previous = swing.cameraAngle
        swing.cameraAngle = view.rawValue
        let outcome = await run(swing, modelContext: modelContext, processor: processor)
        if outcome == .failed {
            swing.cameraAngle = previous
            try? modelContext.save()
        }
        return outcome
    }
}
