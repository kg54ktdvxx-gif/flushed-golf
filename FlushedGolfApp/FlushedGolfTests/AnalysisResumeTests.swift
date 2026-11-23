// MARK: - AnalysisResumeTests.swift

// FlushedGolf - Which swings are analysed again at launch (`AnalysisResume`, 18 Nov 2026)

@testable import FlushedGolf
import Foundation
import Testing

@Suite("Analysis resume")
@MainActor
struct AnalysisResumeTests {
    private func swing(analysed: Bool, processing: Bool = false, stage: String? = nil, minutesAgo: Double = 0) -> RecordedSwing {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        if analysed { swing.analysisCache = Data("{}".utf8) }
        swing.isProcessing = processing
        swing.processingStage = stage
        swing.recordedAt = Date().addingTimeInterval(-minutesAgo * 60)
        return swing
    }

    @Test("Unanalysed and stale analysing swings are picked, oldest first; finished, failed and missing ones aren't")
    func picksUnfinished() {
        let done = swing(analysed: true)
        let neverAnalysed = swing(analysed: false, minutesAgo: 5)
        let staleProcessing = swing(analysed: true, processing: true, minutesAgo: 10)
        let failed = swing(analysed: false, stage: AnalysisResume.failedStage)
        let videoGone = swing(analysed: false)

        let picked = AnalysisResume.unfinished(
            in: [done, neverAnalysed, staleProcessing, failed, videoGone],
            fileExists: { $0 != videoGone.videoURL }
        )
        #expect(picked.map(\.id) == [staleProcessing.id, neverAnalysed.id])
    }
}
