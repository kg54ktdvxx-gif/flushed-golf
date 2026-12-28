// MARK: - ScreenSnapshotTests.swift

// FlushedGolf - Pictures of the app's own screens that need no camera or video, compared with
// kept references (`SnapshotPictures`). Each is drawn from made-up data in a library kept in memory.

import FlushedGolfCore
import SwiftData
import SwiftUI
import Testing
@testable import FlushedGolf

// MARK: - SessionReadoutSnapshotTests

/// The coach's session readout: something stood out, nothing did, and swings still being analysed
@Suite("Session readout sheet")
@MainActor
struct SessionReadoutSnapshotTests {
    private func sheet(_ measures: [RepMeasure?], named name: String, size: DynamicTypeSize = .medium, height: CGFloat = 874) throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let start = Date(timeIntervalSince1970: 1_796_000_000)
        let swings = try measures.enumerated().map { index, measure in
            let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/snapshot-readout-\(index).mov"), frameRate: 240, duration: 3)
            swing.recordedAt = start.addingTimeInterval(Double(index) * 60)
            swing.cameraAngle = DetectedCameraView.downTheLine.rawValue
            if let measure {
                var preview = SwingPreview(path: [], speeds: [], measure: measure)
                preview.club = swing.club
                swing.previewData = try JSONEncoder().encode(preview)
            } else {
                swing.isProcessing = true
            }
            container.mainContext.insert(swing)
            return swing
        }
        let view = SessionReadoutSheet(swings: swings, when: "Sun, 6 Dec · 13:49 – 13:54", previews: SwingPreviewStore())
            .modelContainer(container)
        SnapshotPictures.check(view, named: name, size: CGSize(width: 402, height: height), dynamicTypeSize: size)
    }

    @Test("A session where the club came down above the way it went back")
    func stoodOut() throws {
        let above = RepMeasure(tempoRatio: 3.0, planeChecked: true, track: .above, filmedAt240: true)
        let same = RepMeasure(tempoRatio: 3.1, planeChecked: true, track: .same, filmedAt240: true)
        try sheet([above, above, above, same, above], named: "readout-stood-out-normal")
        try sheet([above, above, above, same, above], named: "readout-stood-out-largest", size: .accessibility5, height: 2600)
    }

    @Test("A session where nothing stood out")
    func nothingStoodOut() throws {
        let same = RepMeasure(tempoRatio: 3.0, planeChecked: true, track: .same, filmedAt240: true)
        try sheet([same, same, same, same], named: "readout-nothing-stood-out-normal")
    }

    @Test("A session with swings still being analysed")
    func stillAnalysing() throws {
        try sheet([RepMeasure(tempoRatio: 3.0, filmedAt240: true), nil, nil], named: "readout-still-analysing-normal")
    }
}

// MARK: - FocusScreenSnapshotTests

/// The focus screen, with and without the line on the first five swings of the newest session
@Suite("Focus screen")
@MainActor
struct FocusScreenSnapshotTests {
    private func screen(first: FirstSwings.Tally?, named name: String, size: DynamicTypeSize = .medium, height: CGFloat = 1500) throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let setAt = Date(timeIntervalSince1970: 1_796_000_000)
        let focus = TrainingFocus(focus: .tempoQuick, drill: .countIt, setAt: setAt, baselineMet: 6, baselineJudged: 14)
        container.mainContext.insert(focus)
        let sessions = [(1, 5, 9), (3, 7, 12), (6, 9, 11)].map { day, met, judged in
            SessionTally(start: setAt.addingTimeInterval(Double(day) * 86400), met: met, judged: judged, notJudged: 1)
        }
        let status = FocusStatus(
            focus: .tempoQuick, drill: .countIt, setAt: setAt, sessions: sessions,
            progress: .make(baselineMet: 6, baselineJudged: 14, sessions: sessions),
            view: .downTheLine, apart: [], latestFirstSwings: first
        )
        let view = FocusDetailView(focus: focus, status: status).modelContainer(container)
        SnapshotPictures.check(view, named: name, size: CGSize(width: 402, height: height), dynamicTypeSize: size)
    }

    @Test("With what the newest session's first five swings showed")
    func withFirstSwings() throws {
        let first = FirstSwings.Tally(start: Date(timeIntervalSince1970: 1_796_518_400), met: 4, judged: 5)
        try screen(first: first, named: "focus-first-swings-normal")
        try screen(first: first, named: "focus-first-swings-largest", size: .accessibility5, height: 2600)
    }

    @Test("Without it, when too few of the first five could be judged")
    func withoutFirstSwings() throws {
        try screen(first: nil, named: "focus-no-first-swings-normal")
    }
}

// MARK: - AdviceSourcesSnapshotTests

/// Settings › Help › Where the Advice Comes From: the top of the page
@Suite("Advice sources page")
@MainActor
struct AdviceSourcesSnapshotTests {
    @Test("The page's opening and its first sources, at normal and largest text")
    func page() {
        for (size, label) in [(DynamicTypeSize.medium, "normal"), (.accessibility5, "largest")] {
            let view = NavigationStack { AdviceSourcesView() }
            SnapshotPictures.check(view, named: "advice-sources-\(label)", size: CGSize(width: 402, height: 874), dynamicTypeSize: size)
        }
    }
}
