// MARK: - SessionReadoutSheetTests.swift

// FlushedGolf - The session readout's sheet: how far a swing's analysis has got, and a tool that
// reads every session of a library

import FlushedGolfCore
import SwiftData
import XCTest
@testable import FlushedGolf

final class SessionReadoutSheetTests: XCTestCase {
    private func preview(found: Bool, measure: RepMeasure?) -> SwingPreview {
        var preview = SwingPreview.build(analysisCache: nil, clubs: nil, fps: 240, aspect: 0.5625)
        preview.foundSwing = found
        preview.measure = measure
        return preview
    }

    func testASwingBeingAnalysedIsStillAnalysing() {
        let state = SessionReadoutSheet.state(isProcessing: true, hasAnalysis: true, failed: false, preview: preview(found: true, measure: RepMeasure()), view: .downTheLine)
        XCTAssertEqual(state, .analysing)
    }

    func testAMeasuredSwingCarriesItsMeasureAndView() {
        let measure = RepMeasure(tempoRatio: 3, planeChecked: true)
        let state = SessionReadoutSheet.state(isProcessing: false, hasAnalysis: true, failed: false, preview: preview(found: true, measure: measure), view: .downTheLine)
        XCTAssertEqual(state, .measured(measure, view: .downTheLine))
    }

    func testAVideoWithNoSwingFoundIsNoSwing() {
        let noSwing = SessionReadoutSheet.state(isProcessing: false, hasAnalysis: true, failed: false, preview: preview(found: false, measure: RepMeasure()), view: .faceOn)
        XCTAssertEqual(noSwing, .noSwing)
        let noMeasure = SessionReadoutSheet.state(isProcessing: false, hasAnalysis: true, failed: false, preview: preview(found: true, measure: nil), view: .faceOn)
        XCTAssertEqual(noMeasure, .noSwing)
    }

    func testAFailedAnalysisIsNoSwingAndAWaitingOneIsStillAnalysing() {
        XCTAssertEqual(SessionReadoutSheet.state(isProcessing: false, hasAnalysis: false, failed: true, preview: nil, view: .unknown), .noSwing)
        XCTAssertEqual(SessionReadoutSheet.state(isProcessing: false, hasAnalysis: true, failed: false, preview: nil, view: .unknown), .analysing)
    }
}

/// A tool, not a test: with `READOUT_TABLE_STORE` (a library's `default.store`; a copy is read,
/// with the `.default_SUPPORT` folder beside it, and the file is never opened) and `READOUT_TABLE_OUT` (a folder) set, writes `<out>/readouts.md`:
/// every session of that library as Swings groups them, each swing's measurements as the readout
/// takes them, and every sentence its sheet would show in the owner's builds. Pass them to the
/// simulator as `TEST_RUNNER_READOUT_TABLE_STORE=…` and so on. `READOUT_TABLE_LEFT_HANDED=1` for
/// a left-handed golfer.
final class SessionReadoutTableTests: XCTestCase {
    /// Each session's first five swings against each focus that can be trained (coach stage 3,
    /// W1), as if the focus had been set before the library's first swing. Writes
    /// `first_swings.md`; reads the library from a copy.
    @MainActor
    func testWriteEverySessionsFirstFiveSwings() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let store = environment["READOUT_TABLE_STORE"], let out = environment["READOUT_TABLE_OUT"]
        else { throw XCTSkip("a tool: set READOUT_TABLE_STORE and READOUT_TABLE_OUT") }
        let files = FileManager.default
        let outFolder = URL(fileURLWithPath: out)
        try files.createDirectory(at: outFolder, withIntermediateDirectories: true)
        let scratch = files.temporaryDirectory.appendingPathComponent("first-swings-\(UUID().uuidString)")
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }
        let source = URL(fileURLWithPath: store)
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: source.path + suffix)
            guard files.fileExists(atPath: from.path) else { continue }
            try files.copyItem(at: from, to: scratch.appendingPathComponent("default.store" + suffix))
        }
        let support = source.deletingLastPathComponent().appendingPathComponent(".default_SUPPORT")
        if files.fileExists(atPath: support.path) {
            try files.copyItem(at: support, to: scratch.appendingPathComponent(".default_SUPPORT"))
        }
        let container = try ModelContainer.flushedGolf(url: scratch.appendingPathComponent("default.store"))
        let context = container.mainContext
        let all = try context.fetch(FetchDescriptor<RecordedSwing>()).filter { !$0.isSample }
        let measures = await RepMeasures.load(all, in: context)
        let kinds: [CoachingNote.Focus] = [.tempoQuick, .overTheTop, .downAboveBack]

        var lines = [
            "# First five swings of each session: \(all.count) swings",
            "",
            "Library: `\(source.pathComponents.suffix(4).joined(separator: "/"))`. Each focus as if set before the first swing. "
                + "A cell is \"first five · all reps\" as met of judged; – where fewer than \(FirstSwings.fewestJudged) of the first \(FirstSwings.swings) "
                + "could be judged. A tempo focus counts one view (named in its heading).",
            "",
        ]
        var header = "| Session |", rule = "|---|"
        var columnsByStart: [[Date: String]] = []
        for kind in kinds {
            let focus = TrainingFocus(focus: kind, drill: nil, setAt: .distantPast, baselineMet: 0, baselineJudged: 0)
            let tally = TrainingFocusStore.tally(for: focus, swings: all, measures: measures)
            XCTAssertEqual(tally.firstSwings.count, tally.sessions.count, "one first-five tally beside each session")
            header += " \(TrainingRules.title(kind))\(tally.view.flatMap(FilmedViewLabel.text).map { " (\($0))" } ?? "") |"
            rule += "---|"
            // A tempo focus has only its view's sessions: cells are matched to sessions by start
            var byStart: [Date: String] = [:]
            for (session, first) in zip(tally.sessions, tally.firstSwings) {
                byStart[session.start] = "\(first.map { "\($0.met) of \($0.judged)" } ?? "–") · \(session.met) of \(session.judged)"
            }
            columnsByStart.append(byStart)
        }
        lines += [header, rule]
        for start in Set(columnsByStart.flatMap(\.keys)).sorted() {
            lines.append("| \(start.formatted(date: .abbreviated, time: .shortened)) | " + columnsByStart.map { $0[start] ?? "no session" }.joined(separator: " | ") + " |")
        }
        try lines.joined(separator: "\n").write(to: outFolder.appendingPathComponent("first_swings.md"), atomically: true, encoding: .utf8)
    }

    @MainActor
    func testWriteEverySessionsReadout() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let store = environment["READOUT_TABLE_STORE"], let out = environment["READOUT_TABLE_OUT"]
        else { throw XCTSkip("a tool: set READOUT_TABLE_STORE and READOUT_TABLE_OUT") }
        let leftHanded = environment["READOUT_TABLE_LEFT_HANDED"] == "1"
        let files = FileManager.default
        let outFolder = URL(fileURLWithPath: out)
        try files.createDirectory(at: outFolder, withIntermediateDirectories: true)

        // A copy: opening a store may move it to this build's schema
        let scratch = files.temporaryDirectory.appendingPathComponent("readout-table-\(UUID().uuidString)")
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }
        let source = URL(fileURLWithPath: store)
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: source.path + suffix)
            guard files.fileExists(atPath: from.path) else { continue }
            try files.copyItem(at: from, to: scratch.appendingPathComponent("default.store" + suffix))
        }
        // The analyses are kept beside the store, as files
        let support = source.deletingLastPathComponent().appendingPathComponent(".default_SUPPORT")
        if files.fileExists(atPath: support.path) {
            try files.copyItem(at: support, to: scratch.appendingPathComponent(".default_SUPPORT"))
        }
        let container = try ModelContainer.flushedGolf(url: scratch.appendingPathComponent("default.store"))
        let context = container.mainContext
        let all = try context.fetch(FetchDescriptor<RecordedSwing>())
        let focus = TrainingFocusStore.active(in: context)?.focus
        let sessions = SwingSession.sessions(visible: all, all: all)

        var lines = [
            "# Session readouts: \(all.count) swings in \(sessions.count) sessions",
            "",
            "Library: `\(source.pathComponents.suffix(4).joined(separator: "/"))`. "
                + "Focus in force: \(focus.map(TrainingRules.title) ?? "none"). "
                + "Sentences marked (draft) show in the owner's builds only.",
        ]
        for session in sessions {
            var states: [SessionReadout.Swing] = []
            var whys: [String] = []
            var rows: [String] = []
            for tile in session.tiles {
                let swing = tile.swing
                let hasAnalysis = swing.analysisCache != nil || swing.clubs != nil
                let preview = hasAnalysis
                    ? SwingPreview.build(analysisCache: swing.analysisCache, clubs: swing.clubs, fps: swing.frameRate, aspect: RepMeasures.aspect(of: swing), isLeftHanded: leftHanded, club: swing.club)
                    : nil
                let state = SessionReadoutSheet.state(isProcessing: swing.isProcessing, hasAnalysis: hasAnalysis, failed: swing.analysisFailure != nil, preview: preview, view: swing.cameraView)
                states.append(state)
                if case let .measured(measure, _) = state, measure.notChecked != nil {
                    let why = Self.why(swing, leftHanded: leftHanded)
                    XCTAssertEqual(why.measure, measure, "the tool's own measuring must agree with the preview's")
                    whys.append("| \(tile.number) | \(why.row) |")
                }
                rows.append("| \(tile.number) | \(swing.recordedAt.formatted(date: .omitted, time: .shortened)) | \(swing.club ?? "–") | \(Self.cells(state)) |")
            }
            let result = SessionReadout.read(states, focus: focus)
            lines += ["", "## \(session.start.formatted(date: .abbreviated, time: .omitted)), \(session.timeRange): \(session.summary(starredOnly: false))", ""]
            if let tally = result.focus { lines.append("Focus: \(tally.met) of \(tally.judged) counted") }
            for (title, sentences) in [
                ("What stood out", [result.stoodOut]), ("Not checked", [result.notChecked, result.howToFilm]),
                ("Tempo", [result.tempo]), ("Next time", [result.nextTime]), ("Still analysing", [result.stillAnalysing]),
            ] {
                for sentence in sentences.compactMap({ $0 }) {
                    let mark = if case .draft = sentence.review { " (draft)" } else { "" }
                    lines.append("- **\(title)**: \(sentence.text)\(mark)")
                }
            }
            lines += ["", "| Swing | Time | Club | View | Tempo | Plane lines | Down against back | Not checked because |", "|---|---|---|---|---|---|---|---|"]
            lines += rows
            if !whys.isEmpty {
                lines += [
                    "", "Why a check wasn't made. Seen+filled in: the club head positions each check had; a check needs "
                        + "\(SwingObservations.minSeenPoints) seen and no more than a third filled in.",
                    "", "| Swing | Frames a second | Frames top to impact | Whole way down | Track: way back | Track: way down | Compared | Plane: shoulder to hands | Out of sight there | Track | Plane |",
                    "|---|---|---|---|---|---|---|---|---|---|---|",
                ]
                lines += whys
            }
        }
        try lines.joined(separator: "\n").write(to: outFolder.appendingPathComponent("readouts.md"), atomically: true, encoding: .utf8)
    }

    /// What each check from behind had to go on for a swing: the preview's own steps
    /// (`SwingPreview.build`), kept in step by the caller's comparison with the preview's measure
    @MainActor
    private static func why(_ swing: RecordedSwing, leftHanded: Bool) -> (measure: RepMeasure?, row: String) {
        guard let cache = swing.analysisCache, let result = try? JSONDecoder().decode(SwingAnalysisResult.self, from: cache),
              let clubSwing = result.clubSwing else { return (nil, "no analysis to read") }
        let frames = result.frames.values.sorted { $0.frameIndex < $1.frameIndex }
        let detections = frames.compactMap(\.club)
        let raw = detections.compactMap { detection -> ClubTrailProcessor.RawDetection? in
            guard let head = detection.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(frameIndex: detection.frameIndex, point: head.center, source: detection.source, confidence: head.confidence)
        }
        let leaving = ClubInFrame.leaving(during: clubSwing, clubs: detections)
        let aspect = RepMeasures.aspect(of: swing)
        let path = leaving?.hasPath == false ? [] : ClubPath.build(
            detections: raw, takeawayFrame: clubSwing.takeaway.frameIndex, impactFrame: clubSwing.impact.frameIndex,
            analysed: frames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) }, fps: swing.frameRate, aspect: aspect
        )
        guard let observations = SwingPreview.observations(
            swing: clubSwing, frames: frames, trail: path.map { ($0.frameIndex, $0.point, $0.afterGap, $0.isDrawn ? nil : $0.source.isSeen) },
            view: result.cameraView, fps: swing.frameRate, aspect: aspect, isLeftHanded: leftHanded,
            club: swing.club.flatMap(SimplifiedClubCategory.init(rawValue:)), leaving: leaving
        ) else { return (nil, "not measured") }
        func count(_ count: SwingObservations.SeenCount?) -> String { count.map { "\($0.seen)+\($0.filled)" } ?? "–" }
        let counted = observations.counted
        let between = frames.count { $0.timestamp >= clubSwing.top.time && $0.timestamp <= clubSwing.impact.time }
        let row = [
            String(format: "%.0f", swing.frameRate), "\(between)", count(counted.down), count(counted.trackBack), count(counted.trackDown),
            counted.trackCompared ? "yes" : "no", count(counted.plane), counted.planeOutOfSight.map { $0 ? "yes" : "no" } ?? "–",
            observations.pathMissing?.rawValue ?? "made", observations.planeMissing?.rawValue ?? "made",
        ].joined(separator: " | ")
        return (RepMeasure(observations), row)
    }

    private static func cells(_ state: SessionReadout.Swing) -> String {
        switch state {
        case .analysing: return "still analysing | | | |"
        case .noSwing: return "no swing found | | | |"
        case let .measured(measure, view):
            let tempo = measure.tempoRatio.map { String(format: "%.2f:1", $0) } ?? "–"
            let plane = measure.planeChecked ? (measure.planeFault?.rawValue ?? "between the lines") : "–"
            return "\(view.rawValue) | \(tempo) | \(plane) | \(measure.track?.rawValue ?? "–") | \(measure.notChecked?.rawValue ?? "")"
        }
    }
}
