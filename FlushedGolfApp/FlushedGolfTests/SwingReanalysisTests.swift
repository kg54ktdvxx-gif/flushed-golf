// MARK: - SwingReanalysisTests.swift

// FlushedGolf - A stored swing analysed again from its video (`SwingReanalysis`, 22 Nov 2026)
//
// The promise tested here: the swing's earlier analysis is there until a new one is whole. An
// analysis that fails takes nothing away.

@testable import FlushedGolf
import Foundation
import SwiftData
import Testing

/// The analysis, played by the test
@MainActor
private final class StubProcessor: VideoProcessingServiceProtocol {
    var isProcessing = false
    var progress = 0.0
    var calls = 0
    /// What "analysing" does to the swing; throws to fail
    var analyse: @MainActor (RecordedSwing) async throws -> Void = { _ in }

    func processSwing(_ swing: RecordedSwing) async throws {
        isProcessing = true
        defer { isProcessing = false }
        calls += 1
        try await analyse(swing)
    }
}

private struct AnalysisFailed: Error {}

@Suite("Analyse again")
@MainActor
struct SwingReanalysisTests {
    private let container: ModelContainer
    private let context: ModelContext

    init() throws {
        container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    /// A swing in the library with an analysis from an earlier day
    private func analysedSwing() throws -> RecordedSwing {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 120, duration: 4)
        swing.analysisCache = Data("the earlier analysis".utf8)
        swing.clubs = Data("the earlier clubs".utf8)
        swing.poses = Data("the earlier poses".utf8)
        swing.metrics = Data("the earlier metrics".utf8)
        swing.previewData = Data("the earlier preview".utf8)
        context.insert(swing)
        try context.save()
        return swing
    }

    @Test("A new analysis takes the earlier one's place")
    func aNewAnalysisReplacesTheEarlierOne() async throws {
        let swing = try analysedSwing()
        let processor = StubProcessor()
        var shownAsAnalysing = false
        processor.analyse = { swing in
            shownAsAnalysing = swing.isProcessing
            swing.analysisCache = Data("the new analysis".utf8)
            swing.previewData = nil
        }

        let outcome = await SwingReanalysis.run(swing, modelContext: context, processor: processor)

        #expect(outcome == .analysed)
        #expect(shownAsAnalysing, "its tile and its screen show it as analysing meanwhile")
        #expect(swing.analysisCache == Data("the new analysis".utf8))
        #expect(!swing.isProcessing)
        #expect(swing.processingProgress == 1)
        #expect(swing.processingStage == nil)
    }

    @Test("An analysis that fails leaves the earlier one as it was")
    func aFailedAnalysisKeepsTheEarlierOne() async throws {
        let swing = try analysedSwing()
        let processor = StubProcessor()
        processor.analyse = { swing in
            // As the real analysis does: it says how far it has got, writes no result, and fails
            swing.processingStage = "Following the club and your body…"
            swing.processingProgress = 0.4
            throw AnalysisFailed()
        }

        let outcome = await SwingReanalysis.run(swing, modelContext: context, processor: processor)

        #expect(outcome == .failed)
        #expect(swing.analysisCache == Data("the earlier analysis".utf8))
        #expect(swing.clubs == Data("the earlier clubs".utf8))
        #expect(swing.poses == Data("the earlier poses".utf8))
        #expect(swing.metrics == Data("the earlier metrics".utf8))
        #expect(swing.previewData == Data("the earlier preview".utf8), "its row on Swings keeps its lines")
        #expect(!swing.isProcessing)
        #expect(swing.processingStage == nil, "not \"Failed\": that marks a swing with no analysis, and it is not tried again at launch")
        #expect(AnalysisResume.unfinished(in: [swing], fileExists: { _ in true }).isEmpty, "nothing is left for the next launch to redo")
    }

    @Test("A swing deleted while it is analysed is not touched again")
    func aSwingDeletedMeanwhileIsLeftAlone() async throws {
        let swing = try analysedSwing()
        let processor = StubProcessor()
        let context = context
        processor.analyse = { swing in
            context.delete(swing)
            try context.save()
            throw AnalysisFailed()
        }

        let outcome = await SwingReanalysis.run(swing, modelContext: context, processor: processor)

        #expect(outcome == .gone)
        #expect(!swing.isStillInLibrary)
        #expect(try context.fetch(FetchDescriptor<RecordedSwing>()).isEmpty)
    }

    @Test("A swing already being analysed is not started again")
    func aSwingAlreadyBeingAnalysedIsNotStartedAgain() async throws {
        let swing = try analysedSwing()
        swing.isProcessing = true
        let processor = StubProcessor()

        #expect(await SwingReanalysis.run(swing, modelContext: context, processor: processor) == .busy)
        #expect(processor.calls == 0)
        #expect(swing.isProcessing, "the analysis that is running still owns it")
    }

    @Test("It waits for an analysis that is already running")
    func itWaitsForAnAnalysisAlreadyRunning() async throws {
        let swing = try analysedSwing()
        let processor = StubProcessor()
        // Another swing is being analysed (a filmed swing, an import)
        processor.isProcessing = true
        var startedWhileBusy = false
        processor.analyse = { _ in startedWhileBusy = true }

        let run = Task { await SwingReanalysis.run(swing, modelContext: context, processor: processor) }
        try await Task.sleep(for: .milliseconds(450))
        #expect(processor.calls == 0, "not started while the other is running")
        #expect(swing.isProcessing, "but shown as waiting to be analysed")
        _ = startedWhileBusy

        processor.isProcessing = false
        #expect(await run.value == .analysed)
        #expect(processor.calls == 1)
    }

    @Test("A swing that is not in the library is not analysed")
    func aSwingNotInTheLibraryIsNotAnalysed() async {
        let loose = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/loose.mov"), frameRate: 120, duration: 4)
        let processor = StubProcessor()
        #expect(await SwingReanalysis.run(loose, modelContext: context, processor: processor) == .gone)
        #expect(processor.calls == 0)
    }
}
