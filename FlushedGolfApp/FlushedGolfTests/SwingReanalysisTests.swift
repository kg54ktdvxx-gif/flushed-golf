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

    @Test("A chosen camera view is kept when the new analysis works, and put back when it fails")
    func aChosenViewIsPutBackWhenTheAnalysisFails() async throws {
        let swing = try analysedSwing()
        swing.cameraAngle = nil
        let processor = StubProcessor()
        var viewAnalysedWith: String?
        processor.analyse = { swing in
            viewAnalysedWith = swing.cameraAngle
            throw Unreadable()
        }
        #expect(await SwingReanalysis.changeView(of: swing, to: .downTheLine, modelContext: context, processor: processor) == .failed)
        #expect(viewAnalysedWith == "dtl", "the analysis is given the view that was chosen")
        #expect(swing.cameraAngle == nil, "a failed analysis leaves the view as it was")

        processor.analyse = { swing in swing.analysisCache = Data("from behind".utf8) }
        #expect(await SwingReanalysis.changeView(of: swing, to: .downTheLine, modelContext: context, processor: processor) == .analysed)
        #expect(swing.cameraAngle == "dtl")
        // Nothing to do: the same view again, and no view
        #expect(await SwingReanalysis.changeView(of: swing, to: .downTheLine, modelContext: context, processor: processor) == nil)
        #expect(await SwingReanalysis.changeView(of: swing, to: .unknown, modelContext: context, processor: processor) == nil)
        #expect(swing.cameraAngle == "dtl")
    }
}

// MARK: - How an analysis ends (audit A5, A7 and A8, 1 Dec 2026)

private struct Unreadable: LocalizedError {
    var errorDescription: String? { "The video couldn't be read." }
}

@Suite("How an analysis ends")
@MainActor
struct AnalysisEndTests {
    private let container: ModelContainer
    private let context: ModelContext

    init() throws {
        container = try ModelContainer(for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    private func bareSwing() throws -> RecordedSwing {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        context.insert(swing)
        try context.save()
        return swing
    }

    @Test("A cancelled analysis was stopped; anything else failed, with why")
    func stoppedOrFailed() {
        #expect(AnalysisEnd.of(CancellationError(), cancelled: false) == .stopped)
        #expect(AnalysisEnd.of(Unreadable(), cancelled: true) == .stopped, "the task was cancelled: whatever it threw, it was stopped")
        #expect(AnalysisEnd.of(Unreadable(), cancelled: false) == .failed("The video couldn't be read."))
    }

    @Test("A failed analysis is kept with the swing and not tried again; a stopped one is")
    func failedIsRememberedStoppedIsNot() async throws {
        let failing = try bareSwing()
        let stopped = try bareSwing()
        let processor = StubProcessor()
        processor.analyse = { swing in
            if swing.id == failing.id { throw Unreadable() }
            throw CancellationError()
        }
        await AnalysisResume.run([failing, stopped], modelContext: context, processor: processor)
        #expect(failing.analysisFailure == "The video couldn't be read.")
        #expect(stopped.analysisFailure == nil, "stopped is not failed")
        #expect(!failing.isProcessing && !stopped.isProcessing)
        let again = AnalysisResume.unfinished(in: [failing, stopped], fileExists: { _ in true })
        #expect(again.map(\.id) == [stopped.id], "only the stopped one is analysed again")
        #expect(!SwingImporter.isFailedImport(stopped), "an import that was only stopped is kept")
        #expect(SwingImporter.isFailedImport(failing))
    }

    @Test("Analyse Again clears a failure when it works, and keeps it when it fails again")
    func analyseAgainClearsAFailure() async throws {
        let swing = try bareSwing()
        swing.analysisFailure = "The video couldn't be read."
        let processor = StubProcessor()
        processor.analyse = { _ in throw Unreadable() }
        #expect(await SwingReanalysis.run(swing, modelContext: context, processor: processor) == .failed)
        #expect(swing.analysisFailure == "The video couldn't be read.")
        processor.analyse = { swing in swing.analysisCache = Data("analysed".utf8) }
        #expect(await SwingReanalysis.run(swing, modelContext: context, processor: processor) == .analysed)
        #expect(swing.analysisFailure == nil)
    }

    @Test("Deleting a swing stops its analysis, which then writes nothing")
    func deletingStopsTheAnalysis() async throws {
        let swing = try bareSwing()
        let id = swing.id
        let processor = StubProcessor()
        var sawStop = false
        processor.analyse = { _ in
            // A long analysis that notices being stopped
            for _ in 0 ..< 500 {
                if Task.isCancelled { sawStop = true; throw CancellationError() }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        let running = Task { await AnalysisResume.run([swing], modelContext: context, processor: processor) }
        for _ in 0 ..< 200 where !AnalysisTasks.isRunning(id) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(AnalysisTasks.isRunning(id), "the analysis is registered while it runs")
        #expect(SwingDeletion.delete(swing, in: context))
        await running.value
        #expect(sawStop, "the analysis was stopped when its swing was deleted")
        #expect(!AnalysisTasks.isRunning(id))
        #expect(try context.fetchCount(FetchDescriptor<RecordedSwing>()) == 0)
    }

    @Test("A failure survives closing and opening the library")
    func aFailureIsStored() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appendingPathComponent("default.store")
        let id: UUID
        do {
            let container = try ModelContainer.flushedGolf(url: store)
            let context = ModelContext(container)
            let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/x.mov"), frameRate: 240, duration: 3)
            swing.analysisFailure = "The video couldn't be read."
            context.insert(swing)
            try context.save()
            id = swing.id
        }
        let reopened = ModelContext(try ModelContainer.flushedGolf(url: store))
        let swing = try #require(try reopened.fetch(FetchDescriptor<RecordedSwing>()).first { $0.id == id })
        #expect(swing.analysisFailure == "The video couldn't be read.")
        #expect(AnalysisResume.unfinished(in: [swing], fileExists: { _ in true }).isEmpty, "not tried again at the next launch")
    }
}
