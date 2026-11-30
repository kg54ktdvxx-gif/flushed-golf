// MARK: - FilmingConditionsTests.swift

// FlushedGolf - The camera's storage, heat and light warnings (`FilmingConditions`, 18 Nov 2026)

@testable import FlushedGolf
import FlushedGolfCore
import Foundation
import SwiftData
import Testing

@Suite("Filming conditions")
@MainActor
struct FilmingConditionsTests {
    private let megabyte: Int64 = 1024 * 1024

    @Test("Storage: nothing with plenty, a count of swings when low, Start off when full")
    func storage() throws {
        #expect(FilmingConditions.storage(freeBytes: 5 * 1024 * megabyte) == nil)
        #expect(FilmingConditions.storage(freeBytes: nil) == nil, "not read yet: say nothing")

        let low = try #require(FilmingConditions.storage(freeBytes: 600 * megabyte))
        #expect(!low.blocks)
        #expect(low.text.contains("about 30 swings"), "\(low.text)")

        let full = try #require(FilmingConditions.storage(freeBytes: 60 * megabyte))
        #expect(full.blocks, "the recorder refuses below 50 MB")
    }

    @Test("Heat: a warning when serious, Start off when critical")
    func heat() throws {
        #expect(FilmingConditions.heat(.nominal) == nil)
        #expect(FilmingConditions.heat(.fair) == nil)
        #expect(try #require(FilmingConditions.heat(.serious)).blocks == false)
        #expect(try #require(FilmingConditions.heat(.critical)).blocks == true)
    }

    @Test("Light: a warning only when it's too dark, and it never stops a session")
    func light() throws {
        #expect(FilmingConditions.light(isLowLight: false) == nil)
        #expect(try #require(FilmingConditions.light(isLowLight: true)).blocks == false)
    }
}

// MARK: - When a swing's analysis runs (28 Nov 2026; Eco Mode chooses since 29 Nov)

@Suite("When a swing is analysed during a session", .serialized)
struct AnalysisPacingTests {
    private let heats: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]

    private func waits(
        _ timing: FilmingTrials.AnalysisTiming, _ heat: ProcessInfo.ThermalState, session: Bool = true,
        practice: Bool = false, active: Bool = true, recently: Bool = true
    ) -> Bool {
        AnalysisPacing.shouldWait(
            timing: timing, heat: heat, sessionActive: session, isPracticeCheck: practice,
            appActive: active, swingRecently: recently
        )
    }

    @Test("Straight away never waits")
    func straightAway() {
        for heat in heats {
            #expect(!waits(.straightAway, heat))
            #expect(!waits(.straightAway, heat, active: false))
        }
    }

    @Test("In pauses: waits from the first heat level while swings come, never when cool, after a pause, outside a session or in the background")
    func inPauses() {
        #expect(!waits(.inPausesWhenHot, .nominal))
        for heat in heats.dropFirst() {
            #expect(waits(.inPausesWhenHot, heat))
            #expect(!waits(.inPausesWhenHot, heat, recently: false), "a pause: it runs")
            #expect(!waits(.inPausesWhenHot, heat, session: false))
            #expect(!waits(.inPausesWhenHot, heat, active: false))
        }
    }

    @Test("After the session: waits through the session whatever the heat, runs once it ends, never in the background")
    func afterSession() {
        for heat in heats {
            #expect(waits(.afterSession, heat))
            #expect(waits(.afterSession, heat, recently: false), "a pause is not the end")
            #expect(!waits(.afterSession, heat, session: false), "the session ended: it runs")
            #expect(waits(.afterSession, heat, session: false, active: false), "not in the background")
        }
    }

    @Test("The practice swing's check is analysed at once, whatever the setting and the heat")
    func practiceSwing() {
        for timing in FilmingTrials.AnalysisTiming.allCases {
            for heat in heats {
                #expect(!waits(timing, heat, practice: true))
                #expect(!waits(timing, heat, practice: true, active: false))
            }
        }
    }

    /// No swing is lost: an analysis held for the session's end that iOS stops (the app's
    /// background time ran out) says so, is noted for later, and its swing is still one the
    /// launch's resume picks up, not marked failed
    @Test("A held analysis stopped by iOS is left for later, not failed")
    @MainActor
    func stoppedWhileWaiting() async {
        UserDefaults.standard.set(FilmingTrials.AnalysisTiming.afterSession.rawValue, forKey: FilmingTrials.analysisTimingKey)
        defer { UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey) }
        let pacing = AnalysisPacing.shared
        // Shared with the session tests, which may have left a practice swing's check pending
        pacing.practiceCheckPending = false
        pacing.sessionActive = true
        defer { pacing.sessionActive = false }

        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        swing.isProcessing = true
        let id = swing.id
        let waiting = Task { await pacing.waitForTurn(id) }
        try? await Task.sleep(for: .milliseconds(700))
        waiting.cancel()
        #expect(await waiting.value == false, "it did not run")
        #expect(pacing.abandoned.contains(id), "it is noted, to analyse when the app is back in front")
        #expect(AnalysisResume.unfinished(in: [swing], fileExists: { _ in true }).map(\.id) == [id], "and the launch's resume would pick it up")
    }

    /// The progress after a session never stays on the screen: when the batch's last held
    /// analysis is stopped (the app went to the background), the batch ends; picking the stopped
    /// ones up later shows its own progress and ends it too (found in review, 28 Nov 2026)
    @Test("The batch's progress ends when its analyses are stopped, and when they are picked up again")
    @MainActor
    func theBatchNeverSticks() async throws {
        UserDefaults.standard.set(FilmingTrials.AnalysisTiming.afterSession.rawValue, forKey: FilmingTrials.analysisTimingKey)
        let pacing = AnalysisPacing.shared
        defer {
            UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey)
            pacing.appActiveOverride = nil
            pacing.sessionActive = false
        }
        pacing.practiceCheckPending = false
        pacing.appActiveOverride = true
        pacing.sessionActive = true

        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        var swings: [RecordedSwing] = []
        for _ in 0 ..< 2 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pacing-test-\(UUID().uuidString).mov")
            let swing = RecordedSwing(videoURL: url, frameRate: 240, duration: 3)
            // The swing keeps its file's name and looks for it where the app keeps videos: a file
            // of its own there, removed below
            #expect(swing.videoURL.lastPathComponent.hasPrefix("pacing-test-"))
            FileManager.default.createFile(atPath: swing.videoURL.path, contents: Data([0]))
            swing.isProcessing = true
            context.insert(swing)
            swings.append(swing)
        }
        try context.save()
        defer { for swing in swings { try? FileManager.default.removeItem(at: swing.videoURL) } }

        // Two analyses held through the session; it ends with the app in the background
        let waits = swings.map { swing in Task { await pacing.waitForTurn(swing.id) } }
        try await Task.sleep(for: .milliseconds(300))
        pacing.appActiveOverride = false
        pacing.sessionActive = false
        #expect(pacing.batchTotal == 2, "the batch is shown")
        // iOS stops them while they wait
        for wait in waits { wait.cancel() }
        for wait in waits { #expect(await wait.value == false) }
        #expect(pacing.batchTotal == 0, "no progress left on the screen")

        // Back in front: the two are analysed, with the batch's progress while they run
        pacing.appActiveOverride = true
        #expect(swings.allSatisfy { pacing.abandoned.contains($0.id) }, "both are noted for later")
        #expect(try context.fetch(FetchDescriptor<RecordedSwing>()).count == 2)
        #expect(AnalysisResume.unfinished(in: swings).count == 2, "and both are unfinished")
        let processor = BatchStub()
        await pacing.resumeAbandoned(modelContext: context, processor: processor)
        #expect(processor.totalsSeen == [2, 2], "progress shown while each ran")
        #expect(processor.calls == 2)
        #expect(pacing.batchTotal == 0, "and gone once they are done")
        #expect(swings.allSatisfy { !$0.isProcessing })
    }

    /// After the session (Eco Mode) the batch's end says one line for all its swings, while the
    /// app is in front (29 Nov 2026)
    @Test("A batch after the session ends with one summary line")
    @MainActor
    func theBatchEndsWithOneSummaryLine() async throws {
        UserDefaults.standard.set(FilmingTrials.AnalysisTiming.afterSession.rawValue, forKey: FilmingTrials.analysisTimingKey)
        let pacing = AnalysisPacing.shared
        var said: [String] = []
        pacing.summarySpoken = { said.append($0) }
        defer {
            UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey)
            pacing.appActiveOverride = nil
            pacing.sessionActive = false
            pacing.summarySpoken = nil
        }
        pacing.practiceCheckPending = false
        pacing.appActiveOverride = true
        pacing.sessionActive = true
        let ids = [UUID(), UUID()]
        let waits = ids.map { id in Task { await pacing.waitForTurn(id) } }
        try await Task.sleep(for: .milliseconds(300))
        #expect(said.isEmpty, "nothing during the session")
        pacing.sessionActive = false
        #expect(pacing.batchTotal == 2)
        try await Task.sleep(for: .milliseconds(700))
        pacing.finished(ids[0], tempo: 3.1)
        #expect(said.isEmpty, "not after each swing")
        pacing.finished(ids[1], tempo: 2.9)
        for wait in waits { _ = await wait.value }
        #expect(said == ["Two swings analysed. Average tempo 3 to one."])
        #expect(AnalysisPacing.batchSummary(count: 1, tempos: []) == "One swing analysed.")
        #expect(AnalysisPacing.batchSummary(count: 12, tempos: [3.5]) == "Twelve swings analysed. Average tempo 3 and a half to one.")
    }

    /// The owner, 29 Nov 2026: by default no manipulation; Eco Mode adds the cooling rules and
    /// never touches what is captured
    @Test("Eco Mode off: analysis straight away, full looks; on: after the session, fewer looks, dims sooner")
    @MainActor
    func ecoModeRules() {
        UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey)
        UserDefaults.standard.removeObject(forKey: EcoMode.key)
        defer { UserDefaults.standard.removeObject(forKey: EcoMode.key) }
        #expect(!EcoMode.isOn, "off by default")
        #expect(EcoMode.analysisTiming == .straightAway)
        #expect(!EcoMode.slowerLooksWhenHot)
        #expect(EcoMode.dimAfter == 10 && EcoMode.dimLevel == 0.15, "the screen dims for everyone")
        #expect(EcoMode.summary.hasPrefix("Eco Mode off: analysis straight away"))

        UserDefaults.standard.set(true, forKey: EcoMode.key)
        #expect(EcoMode.analysisTiming == .afterSession)
        #expect(EcoMode.slowerLooksWhenHot)
        #expect(EcoMode.dimAfter < 10 && EcoMode.dimLevel < 0.15, "sooner and darker")
        #expect(EcoMode.summary.hasPrefix("Eco Mode on: analysis after the session"))

        // A development build's own timing goes over it
        UserDefaults.standard.set(FilmingTrials.AnalysisTiming.inPausesWhenHot.rawValue, forKey: FilmingTrials.analysisTimingKey)
        defer { UserDefaults.standard.removeObject(forKey: FilmingTrials.analysisTimingKey) }
        #expect(EcoMode.analysisTiming == .inPausesWhenHot)
    }
}

// MARK: - The app's own sound kept out of the swings (fixed in review, 28 Nov 2026)

@Suite("The app's own sound is kept out of the swings")
struct AppSoundWindowTests {
    /// The camera's pictures arrive with a few milliseconds' jitter, so a host time worked out on
    /// the camera's clock from a newer picture differs a little. The window opened when a prompt
    /// began must still be closed when it ends, and nothing after the end must be silenced.
    @Test("A prompt's window closes at its end, though the camera's picture moved on between")
    func theWindowClosesAtTheEnd() {
        let camera = CameraService()
        // Picture A: stamp 100 s, arrived at host 5,000 s
        camera.notePicture(stamp: 100, arrived: 5_000)
        let start = camera.appSoundBegan(atHost: 5_001)
        #expect(start == 101)
        #expect(camera.recorder.currentSoundQuiet.quiet == [AppSoundQuiet.Window(start: 101, end: 161)], "open while it is spoken")

        // Picture B, half a second later, arrived 3 ms late: the clocks' offset moved by 3 ms
        camera.notePicture(stamp: 100.5, arrived: 5_000.503)
        camera.appSoundEnded("I can't see you.", startedAt: start, endedAtHost: 5_002.2, padding: 0.4)

        let windows = camera.recorder.currentSoundQuiet.quiet
        #expect(windows.count == 1, "the open window was closed, not left beside a new one")
        let end = 100.5 + (5_002.2 - 5_000.503) + 0.4
        #expect(abs((windows.first?.end ?? 0) - end) < 1e-9)
        // A swing filmed a second after the prompt ended keeps all its sound
        #expect(camera.recorder.currentSoundQuiet.silencedSamples(start: end + 1, count: 48_000, rate: 48_000).isEmpty)
        // And while it was spoken, the sound is silenced
        #expect(camera.recorder.currentSoundQuiet.silencedSamples(start: 101.5, count: 480, rate: 48_000) == [0 ..< 480])
    }
}

/// Analyses nothing; notes the batch's size each time it is asked
@MainActor
private final class BatchStub: VideoProcessingServiceProtocol {
    var isProcessing = false
    var progress = 0.0
    var calls = 0
    var totalsSeen: [Int] = []

    func processSwing(_ swing: RecordedSwing) async throws {
        calls += 1
        totalsSeen.append(AnalysisPacing.shared.batchTotal)
        swing.analysisCache = Data("{}".utf8)
    }
}
