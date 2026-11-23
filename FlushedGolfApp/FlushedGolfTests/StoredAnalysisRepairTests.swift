// MARK: - StoredAnalysisRepairTests.swift

// FlushedGolf - The one-off repair of swings saved before 18 Nov 2026 clears the timing only where no
// swing was found from the club (`StoredAnalysisRepair`). It rewrites saved data, so it must leave
// every swing with a found swing, and every analysis it can't read, exactly as it was.

@testable import FlushedGolf
import FlushedGolfCore
import Foundation
import SwiftData
import Testing

@Suite("Stored analysis repair")
@MainActor
struct StoredAnalysisRepairTests {
    /// A saved analysis that holds only the found swing (the repair reads nothing else)
    private func analysis(swingFound: Bool) throws -> Data {
        guard swingFound else { return Data(#"{"frames":{}}"#.utf8) }
        return Data(#"{"frames":{},"clubSwing":{"address":[0.5,0.6],"takeaway":{"frameIndex":240,"time":1.0},"top":{"frameIndex":468,"time":1.95},"impact":{"frameIndex":528,"time":2.2},"peakImageSpeed":5}}"#.utf8)
    }

    /// Metrics with a 3:1 tempo, as the phase labels or the club gave
    private func timedMetrics() throws -> Data {
        let swing = SwingFinder.Swing(
            address: .zero,
            takeaway: .init(frameIndex: 240, time: 1.0),
            top: .init(frameIndex: 456, time: 1.9),
            impact: .init(frameIndex: 528, time: 2.2),
            peakImageSpeed: 5
        )
        let metrics = SwingMetrics(phases: SwingPhases(address: 240, top: 456, impact: 528), totalDuration: 2.6)
            .withSwingTiming(from: swing)
        #expect(metrics.tempoRatio > 2.9)
        return try JSONEncoder().encode(metrics)
    }

    private func swing(analysis: Data?, metrics: Data?) -> RecordedSwing {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        swing.analysisCache = analysis
        swing.metrics = metrics
        return swing
    }

    private func tempo(_ swing: RecordedSwing) throws -> Float {
        try JSONDecoder().decode(SwingMetrics.self, from: #require(swing.metrics)).tempoRatio
    }

    @Test("Clears the timing where no swing was found, and nowhere else")
    func clearsOnlyMissedSwings() async throws {
        let store = try TestDataContainer()
        let missed = swing(analysis: try analysis(swingFound: false), metrics: try timedMetrics())
        let found = swing(analysis: try analysis(swingFound: true), metrics: try timedMetrics())
        let unreadable = swing(analysis: Data("not json".utf8), metrics: try timedMetrics())
        let noAnalysisAtAll = swing(analysis: nil, metrics: try timedMetrics())
        let foundData = found.metrics
        let unreadableData = unreadable.metrics
        for swing in [missed, found, unreadable, noAnalysisAtAll] { store.addSwing(swing) }

        let repaired = await StoredAnalysisRepair.clearTimingWithoutSwing(modelContext: store.context)

        #expect(repaired == 2)
        #expect(try tempo(missed) == 0)
        #expect(try tempo(noAnalysisAtAll) == 0, "saved before October 2026: timing from the labels")
        #expect(found.metrics == foundData, "a found swing's saved data is untouched")
        #expect(unreadable.metrics == unreadableData, "an analysis that can't be read is left alone")
    }

    @Test("Runs once per install")
    func runsOnce() async throws {
        let defaults = try #require(UserDefaults(suiteName: "StoredAnalysisRepairTests-\(UUID().uuidString)"))
        let store = try TestDataContainer()
        await StoredAnalysisRepair.runIfNeeded(modelContext: store.context, defaults: defaults)
        #expect(defaults.bool(forKey: StoredAnalysisRepair.doneKey))

        // A swing added after the repair ran is not touched by a second launch
        let later = swing(analysis: try analysis(swingFound: false), metrics: try timedMetrics())
        store.addSwing(later)
        await StoredAnalysisRepair.runIfNeeded(modelContext: store.context, defaults: defaults)
        #expect(try tempo(later) > 2.9)
    }
}
