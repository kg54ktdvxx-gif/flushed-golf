import CoreMedia
@testable import FlushedGolf
import FlushedGolfCore
import SwiftData
import XCTest

/// Library sessions, tiles and import cards (SwingSessions.swift, SwingTiles.swift, SwingPreview.swift, ImportViews.swift)
@MainActor
final class SwingLibraryTests: XCTestCase {
    private func swing(at date: Date, club: String? = "Driver (1W - 3W)") -> RecordedSwing {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        swing.recordedAt = date
        swing.club = club
        return swing
    }

    private func date(day: Int, hour: Int, minute: Int) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 10
        components.day = day
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)!
    }

    // MARK: - Sessions

    func testSessions_splitOnThirtyMinuteGapsAndDays() {
        let swings = [
            swing(at: date(day: 31, hour: 13, minute: 23)),
            swing(at: date(day: 31, hour: 13, minute: 29)),
            swing(at: date(day: 31, hour: 14, minute: 3)), // 34 minutes later: new session
            swing(at: date(day: 30, hour: 23, minute: 50)),
            swing(at: date(day: 31, hour: 0, minute: 5)) // 15 minutes later, but the next day
        ]
        let sessions = SwingSession.sessions(visible: swings, all: swings)

        XCTAssertEqual(sessions.map(\.tiles.count), [1, 2, 1, 1])
        XCTAssertEqual(sessions[0].tiles.first?.swing.recordedAt, date(day: 31, hour: 14, minute: 3), "Newest session first")
        XCTAssertEqual(sessions[1].start, date(day: 31, hour: 13, minute: 23))
        XCTAssertEqual(sessions[1].end, date(day: 31, hour: 13, minute: 29))
    }

    func testSessions_numberSwingsWithinTheirDayEvenWhenFiltered() {
        let first = swing(at: date(day: 31, hour: 13, minute: 23), club: "7 Iron")
        let second = swing(at: date(day: 31, hour: 13, minute: 25))
        let third = swing(at: date(day: 31, hour: 13, minute: 27), club: "7 Iron")
        let all = [first, second, third]

        let irons = SwingSession.sessions(visible: [first, third], all: all)
        XCTAssertEqual(irons.flatMap(\.tiles).map(\.number), [3, 1], "Numbers come from the whole day, newest first")
    }

    /// A session names every club in it: until 7 Dec 2026 two drivers and a 7 iron read "Driver"
    func testSessionClub_namesOneOrBothOrMixed() {
        func club(_ clubs: [String]) -> String? {
            let swings = clubs.enumerated().map { swing(at: date(day: 31, hour: 10, minute: $0), club: $1) }
            return SwingSession.sessions(visible: swings, all: []).first?.club
        }
        XCTAssertEqual(club(["Driver", "Driver"]), "Driver")
        XCTAssertEqual(club(["Driver", "Driver", "7 Iron"]), "Driver, 7 Iron", "the club used more comes first")
        XCTAssertEqual(club(["7 Iron", "Driver", "Driver"]), "Driver, 7 Iron")
        XCTAssertEqual(club(["Driver", "7 Iron"]), "7 Iron, Driver", "level: the one used most recently first")
        XCTAssertEqual(club(["Driver", "7 Iron", "PW"]), "Mixed")

        let none = SwingSession.sessions(visible: [swing(at: date(day: 31, hour: 10, minute: 0), club: nil)], all: [])
        XCTAssertNil(none.first?.club)
    }

    func testSessionTimeRange_singleSwingShowsOneTime() {
        let single = SwingSession.sessions(visible: [swing(at: date(day: 31, hour: 14, minute: 3))], all: [])
        XCTAssertFalse(single[0].timeRange.contains("–"))
        let pair = SwingSession.sessions(
            visible: [swing(at: date(day: 31, hour: 13, minute: 23)), swing(at: date(day: 31, hour: 13, minute: 29))],
            all: []
        )
        XCTAssertTrue(pair[0].timeRange.contains("–"))
    }

    func testSessions_emptyInput() {
        XCTAssertTrue(SwingSession.sessions(visible: [], all: []).isEmpty)
    }

    /// A session is when the golfer practised. Hiding a swing with a chip or a search used to
    /// split the session in two where the hidden swing had bridged a gap (found 19 Nov 2026).
    func testSessions_hidingASwingDoesNotSplitItsSession() {
        let first = swing(at: date(day: 31, hour: 13, minute: 0), club: "7 Iron")
        let hidden = swing(at: date(day: 31, hour: 13, minute: 20))
        let last = swing(at: date(day: 31, hour: 13, minute: 40), club: "7 Iron")

        let sessions = SwingSession.sessions(visible: [first, last], all: [first, hidden, last])
        XCTAssertEqual(sessions.count, 1, "40 minutes apart, but one session with the hidden swing between them")
        XCTAssertEqual(sessions[0].tiles.count, 2)
        XCTAssertEqual(sessions[0].total, 3)
    }

    func testSessions_aSessionWithNothingToShowIsLeftOut() {
        let morning = swing(at: date(day: 31, hour: 9, minute: 0))
        let evening = swing(at: date(day: 31, hour: 18, minute: 0), club: "7 Iron")

        let sessions = SwingSession.sessions(visible: [evening], all: [morning, evening])
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(sessions[0].tiles.first?.swing.id, evening.id)
        XCTAssertEqual(sessions[0].total, 1)
    }

    /// The number the phone says and shows for a swing is the number on its tile
    func testNumberToday_isTheNumberOnTheTile() throws {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let first = swing(at: date(day: 31, hour: 10, minute: 0))
        let second = swing(at: date(day: 31, hour: 10, minute: 5))
        for swing in [first, second] { context.insert(swing) }
        try context.save()

        XCTAssertEqual(PracticeSessionController.numberToday(of: first, modelContext: context), 1)
        XCTAssertEqual(PracticeSessionController.numberToday(of: second, modelContext: context), 2)
        let tiles = SwingSession.sessions(visible: [first, second], all: [first, second]).flatMap(\.tiles)
        XCTAssertEqual(tiles.first { $0.swing.id == second.id }?.number, 2, "the same number as on its tile")
    }

    /// Stored measurements with these times, as an analysis leaves them
    private func timing(back: Double, down: Double) throws -> Data {
        let found = SwingFinder.Swing(
            address: .zero, takeaway: .init(frameIndex: 240, time: 1), top: .init(frameIndex: 456, time: 1 + back),
            impact: .init(frameIndex: 528, time: 1 + back + down), peakImageSpeed: 5
        )
        return try JSONEncoder().encode(
            SwingMetrics(phases: SwingPhases(address: 240, top: 456, impact: 528), totalDuration: 2.6).withSwingTiming(from: found)
        )
    }

    func testSessionSummary_saysWhatIsShownAndWhatIsHidden() {
        let irons = [
            swing(at: date(day: 31, hour: 13, minute: 0), club: "7 Iron"),
            swing(at: date(day: 31, hour: 13, minute: 5), club: "7 Iron")
        ]
        let driver = swing(at: date(day: 31, hour: 13, minute: 10))
        let all = irons + [driver]

        let everything = SwingSession.sessions(visible: all, all: all)[0]
        XCTAssertEqual(everything.summary(starredOnly: false), "3 swings · 7 Iron, Driver")

        let filtered = SwingSession.sessions(visible: [driver], all: all)[0]
        XCTAssertEqual(filtered.summary(starredOnly: false), "1 of 3 swings · Driver")
        XCTAssertEqual(filtered.summary(starredOnly: true), "1 starred of 3 swings")

        let single = SwingSession.sessions(visible: [driver], all: [driver])[0]
        XCTAssertEqual(single.summary(starredOnly: false), "1 swing · Driver")

        // One swing's tempo is its own; more than one is an average and says so
        for swing in all {
            swing.metrics = try? timing(back: 0.9, down: 0.3)
        }
        XCTAssertEqual(SwingSession.sessions(visible: all, all: all)[0].summary(starredOnly: false), "3 swings · 7 Iron, Driver · Average tempo 3:1")
        for swing in irons { swing.metrics = nil }
        XCTAssertEqual(SwingSession.sessions(visible: all, all: all)[0].summary(starredOnly: false), "3 swings · 7 Iron, Driver · Tempo 3:1", "one tempo is no average")
        XCTAssertEqual(SwingSession.sessions(visible: [driver], all: [driver])[0].summary(starredOnly: false), "1 swing · Driver · Tempo 3:1")
    }

    // MARK: - Preview

    func testSampledIndices_keepsEverythingWhenShort() {
        XCTAssertEqual(SwingPreview.sampledIndices(count: 5, maximum: 80), [0, 1, 2, 3, 4])
        XCTAssertEqual(SwingPreview.sampledIndices(count: 0, maximum: 80), [])
    }

    func testSampledIndices_evenWithEnds() {
        let indices = SwingPreview.sampledIndices(count: 1000, maximum: 80)
        XCTAssertEqual(indices.count, 80)
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, 999)
        XCTAssertEqual(indices, indices.sorted())
        XCTAssertEqual(Set(indices).count, 80, "No index twice")
    }

    func testBuild_withoutAnalysisIsEmpty() {
        let preview = SwingPreview.build(analysisCache: nil, clubs: nil, fps: 240, aspect: 9.0 / 16.0)
        XCTAssertTrue(preview.path.isEmpty)
        XCTAssertTrue(preview.speeds.isEmpty)
        XCTAssertNil(preview.tracked)
    }

    func testBuild_corruptDataIsEmpty() {
        let junk = Data("not json".utf8)
        let preview = SwingPreview.build(analysisCache: junk, clubs: junk, fps: 240, aspect: 1)
        XCTAssertTrue(preview.path.isEmpty)
    }

    /// Where the top and impact fall on a tile's path, which colours it by part of the swing
    func testPartIndex_firstPointAtOrAfterTheMoment() {
        XCTAssertEqual(SwingPreview.partIndex(in: [10, 20, 30, 40], at: 20), 1)
        XCTAssertEqual(SwingPreview.partIndex(in: [10, 20, 30, 40], at: 25), 2)
        XCTAssertEqual(SwingPreview.partIndex(in: [10, 20, 30, 40], at: 99), 3, "the path stops before it: its last point")
        XCTAssertNil(SwingPreview.partIndex(in: [], at: 5))
    }

    // MARK: - Rows

    /// A row says which swing it is, what it showed and what to work on: the two lines its own
    /// screen rests on, saved with the preview
    func testARowCarriesTheSwingsOwnTwoLines() {
        let swing = swing(at: date(day: 31, hour: 13, minute: 58), club: "Irons (4i - 9i)")
        var preview = SwingPreview(path: [], speeds: [])
        preview.finding = "Tempo about 4½:1: slow backswing."
        preview.action = "Work on: keep the backswing moving to the top."

        let lines = SwingTile.rowLines(for: swing, number: 2, preview: preview)
        XCTAssertTrue(lines.title.hasPrefix("Swing 2 · "))
        XCTAssertTrue(lines.title.hasSuffix(" · Irons"))
        XCTAssertEqual(lines.finding, "Tempo about 4½:1: slow backswing.")
        XCTAssertEqual(lines.action, "Work on: keep the backswing moving to the top.")
    }

    /// A swing with nothing standing out but a tempo off the golfer's own says so on its row, as
    /// its review does: not "Keep this one." (25 Dec 2026)
    @MainActor
    func testARowDoesNotSayToKeepASwingThatIsOffTheGolfersOwn() throws {
        func tempo(_ swing: RecordedSwing, back: Double, down: Double) throws {
            swing.metrics = try timing(back: back, down: down)
        }
        var library = try (1 ... 5).map { day in
            let swing = swing(at: date(day: 20 + day, hour: 10, minute: 0))
            try tempo(swing, back: 0.9, down: 0.3)
            return swing
        }
        let quick = swing(at: date(day: 31, hour: 10, minute: 0))
        try tempo(quick, back: 0.75, down: 0.3)
        let same = swing(at: date(day: 31, hour: 10, minute: 5))
        try tempo(same, back: 0.9, down: 0.3)
        library += [quick, same]
        let preview = SwingPreview(path: [], speeds: [], action: "Keep this one.", nothingStandsOut: true)
        let cue = OwnTempos(library).cue(for: quick)
        XCTAssertEqual(cue, "A quicker backswing than your usual: smooth back, then let it go.")
        XCTAssertEqual(SwingTile.rowLines(for: quick, number: 1, preview: preview, ownCue: cue).action, cue)
        XCTAssertEqual(SwingTile.rowLines(for: quick, number: 1, preview: preview, ownCue: cue).finding, "Tempo about 2½:1.")
        XCTAssertEqual(SwingTile.rowLines(for: same, number: 2, preview: preview, ownCue: OwnTempos(library).cue(for: same)).action, "Keep this one.")
        XCTAssertNil(OwnTempos([quick]).cue(for: quick), "fewer than five earlier swings: no usual")
        XCTAssertNil(OwnTempos().cue(for: quick))
    }

    /// The whole library's tempos are read on each pass of the list: a year of golf must stay cheap
    func testReadingEverySwingsTempoIsCheap() throws {
        let library = try (0 ..< 1000).map { index in
            let swing = swing(at: date(day: 20, hour: 10, minute: 0).addingTimeInterval(Double(index) * 60))
            swing.metrics = try timing(back: 0.9 + Double(index % 7) * 0.02, down: 0.3)
            return swing
        }
        _ = OwnTempos(library)
        let start = Date()
        let tempos = OwnTempos(library)
        for swing in library.suffix(8) { _ = tempos.cue(for: swing) }
        let took = Date().timeIntervalSince(start)
        print("OwnTempos: 1000 swings and 8 rows in \(took * 1000) ms")
        XCTAssertLessThan(took, 0.25)
    }

    /// A swing the golfer called before seeing it says so on its row
    func testARowShowsTheGolfersCall() {
        let swing = swing(at: date(day: 31, hour: 13, minute: 58), club: "Irons (4i - 9i)")
        let preview = SwingPreview(path: [], speeds: [])
        XCTAssertFalse(SwingTile.rowLines(for: swing, number: 2, preview: preview).title.contains("Called"))
        swing.feelCall = "good"
        XCTAssertTrue(SwingTile.rowLines(for: swing, number: 2, preview: preview).title.hasSuffix(" · Irons · Called good"))
        swing.feelCall = "not"
        XCTAssertTrue(SwingTile.rowLines(for: swing, number: 2, preview: preview).title.hasSuffix(" · Called not good"))
    }

    /// With no swing found there are no findings to repeat: the row says so, as the tile does
    func testARowWithNoSwingFoundSaysSo() {
        let swing = swing(at: date(day: 31, hour: 10, minute: 0))
        var preview = SwingPreview(path: [], speeds: [])
        preview.foundSwing = false
        preview.finding = "never shown"
        let lines = SwingTile.rowLines(for: swing, number: 1, preview: preview)
        XCTAssertEqual(lines.finding, "No swing was found in this video.")
        XCTAssertEqual(lines.action, "Open it to see why.")

        XCTAssertEqual(SwingTile.rowLines(for: swing, number: 1, preview: nil).finding, "", "nothing is said before the preview is read")
        swing.isProcessing = true
        XCTAssertEqual(SwingTile.rowLines(for: swing, number: 1, preview: preview).finding, "Analysing…")
        XCTAssertNil(SwingTile.rowLines(for: swing, number: 1, preview: preview).action)
    }

    /// A stored analysis of 240 frames at 120 a second with a swing found in it. On `cutOff` the
    /// detector's box round the club runs to the top of the picture with its head mark below
    /// it: the club is cut off there, as on the owner's indoor swings of 22 Nov 2026. On
    /// `onBorder` the head's mark sits on the picture's top border: the head has gone out there.
    /// With `startUnseenUntil` the swing's start was not seen.
    private func analysis(
        clubCutOffOn cutOff: Range<Int>, markOnBorderOn onBorder: Range<Int> = 0 ..< 0, startUnseenUntil: TimeInterval? = nil
    ) throws -> Data {
        var frames: [Int: FrameData] = [:]
        for index in 0 ..< 240 {
            let time = Double(index) / 120
            var frame = FrameData(
                frameIndex: index, timestamp: time, presentationTime: CMTime(value: Int64(index), timescale: 120), pixelBuffer: nil, frameRate: 120
            )
            let head = CGPoint(x: 0.3 + 0.001 * Double(index), y: onBorder.contains(index) ? 0.004 : 0.2)
            let box = cutOff.contains(index) || onBorder.contains(index)
                ? CGRect(x: 0.2, y: 0, width: 0.4, height: 0.5)
                : CGRect(x: 0.25, y: 0.1, width: 0.3, height: 0.4)
            let headBox = CGRect(x: head.x - 0.01, y: head.y - 0.01, width: 0.02, height: 0.02)
            frame.club = ClubDetection(frameIndex: index, timestamp: time, components: [
                ClubComponent(type: .clubHead, boundingBox: headBox, mask: nil, confidence: 0.7),
                ClubComponent(type: .whole, boundingBox: box, mask: nil, confidence: 0.7)
            ])
            frames[index] = frame
        }
        var analysis = SwingAnalysisResult(version: 2, frames: frames, completionFrame: 200, cameraView: .downTheLine)
        analysis.clubSwing = SwingFinder.Swing(
            address: CGPoint(x: 0.8, y: 0.75), takeaway: .init(frameIndex: 40, time: 40.0 / 120), top: .init(frameIndex: 150, time: 150.0 / 120),
            impact: .init(frameIndex: 200, time: 200.0 / 120), peakImageSpeed: 5, addressHands: CGPoint(x: 0.5, y: 0.5),
            startUnseenUntil: startUnseenUntil
        )
        return try JSONEncoder().encode(analysis)
    }

    /// A head that went to the picture's edge and came back keeps its path, with a gap where its
    /// mark sat on the border (three range swings of 20 Nov 2026 had lost theirs whole)
    func testASwingWhoseClubWentToTheEdgeKeepsItsPathWithAGap() throws {
        let stored = try analysis(clubCutOffOn: 0 ..< 0, markOnBorderOn: 100 ..< 110)
        let preview = SwingPreview.build(analysisCache: stored, clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertTrue(preview.foundSwing)
        XCTAssertGreaterThan(preview.path.count, 10)
        XCTAssertFalse(preview.path.contains { ClubInFrame.isOnBorder($0) }, "nothing drawn where the mark was on the border")
        let gaps = try XCTUnwrap(preview.gaps)
        XCTAssertEqual(gaps.count, 1, "one place where the line stops and starts again")
        // Either side of it: the last point before the border and the first after
        let gap = try XCTUnwrap(gaps.first)
        XCTAssertEqual(preview.path[gap - 1].x, 0.399, accuracy: 0.005)
        XCTAssertEqual(preview.path[gap].x, 0.41, accuracy: 0.005)
        XCTAssertTrue(preview.finding?.hasPrefix("Tempo about") == true, "its findings are its own: \(preview.finding ?? "none")")
        // And it survives being saved on the swing
        let saved = try JSONDecoder().decode(SwingPreview.self, from: JSONEncoder().encode(preview))
        XCTAssertEqual(saved.gaps, gaps)

        // A swing in the picture throughout has no gaps
        XCTAssertNil(SwingPreview.build(analysisCache: try analysis(clubCutOffOn: 0 ..< 0), clubs: nil, fps: 120, aspect: 9.0 / 16.0).gaps)
        // A preview saved before gaps were known reads as having none, and is made again (version)
        let old = try JSONDecoder().decode(SwingPreview.self, from: Data(#"{"version":8,"path":[],"speeds":[],"foundSwing":true}"#.utf8))
        XCTAssertNil(old.gaps)
        XCTAssertNotEqual(old.version, SwingPreview.currentVersion)
    }

    /// The video that is shared draws the path the swing's own screen draws: with the same gap
    func testTheSharedVideosPathHasTheSameGap() throws {
        let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: analysis(clubCutOffOn: 0 ..< 0, markOnBorderOn: 100 ..< 110))
        let points = VideoOverlayCompositor.buildClubTrailPoints(
            analysisResult: result, videoFrame: CGRect(x: 0, y: 0, width: 1080, height: 1920), impactFrame: 200, frameRate: 120
        )
        XCTAssertGreaterThan(points.count, 100)
        XCTAssertEqual(points.filter(\.afterGap).map(\.frameIndex), [110], "the line starts again where the head came back in")
        XCTAssertFalse(points.contains { (100 ..< 110).contains($0.frameIndex) }, "nothing drawn where the mark was on the border")
        XCTAssertFalse(ShareSwingSheet.clubLeftPicture(result), "the path can be shared")
    }

    // MARK: One path everywhere (29 Nov 2026, Docs/FEEDBACK_PLAN_2026-11-29.md items 1 and 4)

    /// The review's path for a stored analysis, as `VideoPlayerViewModel` builds it
    private func reviewPath(_ result: SwingAnalysisResult, aspect: CGFloat) -> [ClubPath.Point] {
        let frames = result.frames.values.sorted { $0.frameIndex < $1.frameIndex }
        let raw = frames.compactMap(\.club).compactMap { club -> ClubTrailProcessor.RawDetection? in
            club.clubHead.map { ClubTrailProcessor.RawDetection(frameIndex: club.frameIndex, point: $0.center, source: club.source, confidence: $0.confidence) }
        }
        return ClubPath.build(
            detections: raw, takeawayFrame: result.clubSwing?.takeaway.frameIndex, impactFrame: result.clubSwing?.impact.frameIndex,
            analysed: frames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) }, fps: 120, aspect: aspect
        )
    }

    /// A tile's path is the review's: the same points and speeds, thinned, with impact kept so the
    /// follow-through can be drawn faint
    func testATilesPathIsTheReviewsPath() throws {
        let stored = try analysis(clubCutOffOn: 0 ..< 0)
        let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: stored)
        let review = reviewPath(result, aspect: 9.0 / 16.0)
        let preview = SwingPreview.build(analysisCache: stored, clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertEqual(preview.version, 18)
        XCTAssertGreaterThan(preview.path.count, 2)
        for (index, point) in preview.path.enumerated() {
            let same = try XCTUnwrap(review.first { $0.point == point }, "point \(index) is one of the review's")
            XCTAssertEqual(preview.speeds[index], same.speed, accuracy: 1e-9, "with the review's speed")
        }
        let impact = try XCTUnwrap(preview.impactIndex)
        XCTAssertEqual(preview.path[impact], try XCTUnwrap(review.first { $0.frameIndex >= 200 }).point, "impact is a kept point")
        XCTAssertLessThan(impact, preview.path.count - 1, "the follow-through after it is on the tile, to be drawn faint")
        XCTAssertNotNil(preview.addressTime)
    }

    /// Thinning by shape keeps a corner that thinning by index cut
    func testThinningATilesPathKeepsItsCorners() {
        // Up 300 points and back down 300: the top is at 300
        let points = (0 ... 600).map { index in CGPoint(x: Double(index) / 600, y: 1 - Double(300 - abs(300 - index)) / 300) }
        let kept = SwingPreview.keptIndices(points: points, afterGap: Array(repeating: false, count: points.count), aspect: 1, maximum: 120)
        XCTAssertLessThanOrEqual(kept.count, 120)
        XCTAssertTrue(kept.contains(300), "the top")
        XCTAssertEqual(kept.first, 0)
        XCTAssertEqual(kept.last, 600)
        let always = SwingPreview.keptIndices(points: points, afterGap: Array(repeating: false, count: points.count), aspect: 1, maximum: 120, always: [123])
        XCTAssertTrue(always.contains(123))
    }

    /// The shared video draws the review's path: the same points, the same speed colours and the
    /// follow-through faint
    func testTheSharedVideosPathIsTheReviewsPath() throws {
        let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: analysis(clubCutOffOn: 0 ..< 0))
        let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let review = reviewPath(result, aspect: frame.width / frame.height)
        let exported = VideoOverlayCompositor.buildClubTrailPoints(analysisResult: result, videoFrame: frame, impactFrame: 200, frameRate: 120)
        XCTAssertEqual(exported.count, review.count)
        for (shared, own) in zip(exported, review) {
            XCTAssertEqual(shared.point.x, own.point.x * 1080, accuracy: 1e-6)
            XCTAssertEqual(shared.point.y, own.point.y * 1920, accuracy: 1e-6)
            XCTAssertEqual(shared.step, ClubPathStyle.speedStep(own.speed))
            XCTAssertEqual(shared.time ?? -1, own.time, accuracy: 1e-9)
            XCTAssertEqual(shared.faded, own.time > 200.0 / 120 + 0.001, "faint after impact, as in the review")
        }
        XCTAssertTrue(exported.contains { $0.faded })
        // The same strokes as the review would make of the same points
        let strokes = ClubPathStyle.strokes(
            positions: exported.map(\.point), colours: exported.map(\.step), faded: exported.map(\.faded), afterGap: exported.map(\.afterGap)
        )
        XCTAssertTrue(strokes.contains { $0.faded })
        XCTAssertTrue(strokes.contains { !$0.faded })
        // The plane lines from behind come with it
        XCTAssertNotNil(VideoOverlayCompositor.planeLines(in: result, videoFrame: frame, isLeftHanded: false))
    }

    /// The watermark: the app's mark and its name, bottom right, far larger than the name alone was
    func testTheWatermarkIsTheLogoBottomRight() {
        let size = CGSize(width: 1080, height: 1920)
        let text = CGSize(width: 260, height: 46)
        let layout = VideoOverlayCompositor.watermarkLayout(outputSize: size, textSize: text)
        XCTAssertGreaterThanOrEqual(layout.icon.width, size.width * 0.07 - 0.5)
        XCTAssertGreaterThanOrEqual(VideoOverlayCompositor.watermarkFontSize(outputWidth: size.width), 37, "about 2.7 times the old 14 px")
        XCTAssertGreaterThan(layout.icon.minX, size.width / 2, "on the right")
        XCTAssertGreaterThan(layout.icon.minY, size.height * 0.85, "at the foot")
        XCTAssertLessThanOrEqual(layout.text.x + text.width, size.width - size.width * 0.03 + 0.5, "inside the margin")
        XCTAssertNotNil(UIImage(named: "BrandMark"), "the mark ships with the app")
    }

    /// With more points than a tile keeps, a gap between two kept points is still a gap
    func testAGapSurvivesTheThinningOfATilesPath() throws {
        // 240 frames, the mark on the border on 60 of them: about 175 points thinned to 80
        let stored = try analysis(clubCutOffOn: 0 ..< 0, markOnBorderOn: 90 ..< 150)
        let preview = SwingPreview.build(analysisCache: stored, clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertLessThanOrEqual(preview.path.count, SwingPreview.maximumPoints)
        XCTAssertEqual(preview.gaps?.count, 1)
    }

    func testGapsAmongTheKeptPoints() {
        // Ten points with a gap before the fifth and the eighth; every third is kept, and the last
        let afterGap = [false, false, false, false, true, false, false, true, false, false]
        XCTAssertEqual(SwingPreview.gaps(in: afterGap, kept: [0, 3, 6, 9]), [2, 3], "the kept points after each gap, by their place among the kept")
        XCTAssertEqual(SwingPreview.gaps(in: afterGap, kept: Array(0 ..< 10)), [4, 7])
        XCTAssertEqual(SwingPreview.gaps(in: [false, false, false], kept: [0, 2]), [])
        XCTAssertEqual(SwingPreview.gaps(in: [], kept: []), [])
    }

    /// The swing's start not seen: no tempo on its row, and the reason in its place
    func testASwingWhoseStartWasNotSeenHasNoTempoAndSaysSo() throws {
        let stored = try analysis(clubCutOffOn: 0 ..< 0, startUnseenUntil: 0.5)
        let preview = SwingPreview.build(analysisCache: stored, clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertTrue(preview.foundSwing)
        XCTAssertGreaterThan(preview.path.count, 10, "its path is drawn as ever")
        XCTAssertFalse(preview.finding?.contains("Tempo about") ?? true, "\(preview.finding ?? "none")")
    }

    /// A club head that left the picture while the swing was made has no path to draw, and its
    /// row says so in place of findings from one (the owner, 22 Nov 2026)
    func testASwingWhoseClubLeftThePictureHasNoPathAndSaysSo() throws {
        let left = SwingPreview.build(analysisCache: try analysis(clubCutOffOn: 100 ..< 110), clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertTrue(left.foundSwing)
        XCTAssertTrue(left.path.isEmpty, "no path of a head that was not in the picture")
        XCTAssertEqual(left.finding, "The club head left the picture at the top, so its path isn't drawn.")
        XCTAssertEqual(left.action, "Move the phone back or lower so the whole swing fits.")

        // The same swing with the club in the picture throughout keeps its path and its findings
        let stayed = SwingPreview.build(analysisCache: try analysis(clubCutOffOn: 0 ..< 0), clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertGreaterThan(stayed.path.count, 10)
        XCTAssertTrue(stayed.finding?.hasPrefix("Tempo about") == true)

        // Leaving in the follow-through takes nothing from the path up to the ball
        let after = SwingPreview.build(analysisCache: try analysis(clubCutOffOn: 210 ..< 230), clubs: nil, fps: 120, aspect: 9.0 / 16.0)
        XCTAssertGreaterThan(after.path.count, 10)
    }

    func testTheReviewsTwoLinesForAClubThatLeftThePicture() {
        let observed = SwingObservations(
            tempo: .init(ratio: 3.0, backswing: 0.75, downswing: 0.25),
            pathMissing: .clubLeftPicture, planeMissing: .clubLeftPicture, leaving: .cutOff([.left, .top])
        )
        let note = SwingCoaching.written(for: observed)
        XCTAssertEqual(
            ReviewSummary.finding(observed, focus: note.focus), "The club head left the picture on the left, so its path isn't drawn."
        )
        // Said as it is: where the phone stands is not something to work on in the swing
        XCTAssertEqual(ReviewSummary.action(cue: note.cue, focus: note.focus), "Move the phone back or lower so the whole swing fits.")
    }

    /// A preview saved before this was known is made again. So is one saved before the path had
    /// gaps (23 Nov 2026): it holds a path joined across them, or none where there is one now. And
    /// one saved before a check needed enough of the head seen (25 Nov 2026). And one saved
    /// before its measure held why a check wasn't made and the frame rate (8 Dec 2026).
    func testAPreviewFromBeforeTheClubLeftThePictureRuleIsNotUsed() {
        XCTAssertEqual(SwingPreview.currentVersion, 18)
    }

    /// No analysis: no lines made up
    func testBuild_withoutAnalysisHasNoFindings() {
        let preview = SwingPreview.build(analysisCache: nil, clubs: nil, fps: 240, aspect: 9.0 / 16.0)
        XCTAssertNil(preview.finding)
        XCTAssertNil(preview.action)
    }

    func testBuild_withoutAFoundSwingSaysSo() {
        let preview = SwingPreview.build(analysisCache: nil, clubs: nil, fps: 240, aspect: 9.0 / 16.0)
        XCTAssertFalse(preview.foundSwing)
        XCTAssertNil(preview.topIndex)
        XCTAssertNil(preview.impactIndex)
    }

    /// A preview saved before the redesign has no parts, so it is built again, not drawn as it is
    func testPreviewSavedBeforeTheRedesignIsNotUsed() {
        let old = Data(#"{"version":3,"path":[[0.1,0.2],[0.3,0.4]],"speeds":[0,1],"tracked":0.9}"#.utf8)
        let decoded = try? JSONDecoder().decode(SwingPreview.self, from: old)
        XCTAssertTrue(decoded == nil || decoded?.version != SwingPreview.currentVersion)
    }

    // MARK: - Tiles

    func testTileFooter_saysWhatIsHappeningBeforeTheClub() {
        let ordinary = swing(at: date(day: 31, hour: 10, minute: 0))
        XCTAssertEqual(SwingTile.footer(for: ordinary, preview: nil), "Driver")

        let found = SwingPreview(path: [], speeds: [], tracked: nil, topIndex: 1, impactIndex: 2, foundSwing: true)
        XCTAssertEqual(SwingTile.footer(for: ordinary, preview: found), "Driver")

        let none = SwingPreview(path: [], speeds: [], tracked: nil, foundSwing: false)
        XCTAssertEqual(SwingTile.footer(for: ordinary, preview: none), "No swing found")

        ordinary.isProcessing = true
        XCTAssertEqual(SwingTile.footer(for: ordinary, preview: none), "Analysing")
    }

    // MARK: - Compare

    /// Choosing the other swing: by day, newest first, however many sessions a day had
    func testSwingDays_groupSessionsOfOneDay() {
        let morning = swing(at: date(day: 31, hour: 9, minute: 0))
        let evening = swing(at: date(day: 31, hour: 18, minute: 0))
        let before = swing(at: date(day: 30, hour: 12, minute: 0))
        let all = [morning, evening, before]

        let days = SwingDay.days(visible: all, all: all)
        XCTAssertEqual(days.map(\.tiles.count), [2, 1], "two sessions on the 31st are one day")
        XCTAssertEqual(days[0].tiles.map(\.number), [2, 1], "newest first, numbered within the day")
        XCTAssertEqual(days[0].tiles.first?.swing.id, evening.id)

        let withoutOne = SwingDay.days(visible: [morning, before], all: all)
        XCTAssertEqual(withoutOne.map(\.tiles.count), [1, 1], "the swing being compared is left out")
        XCTAssertEqual(withoutOne[0].tiles.first?.number, 1, "and the others keep their numbers")
    }

    func testCompareLabelNamesTheSwingAndItsDay() {
        XCTAssertEqual(CompareText.label(name: "Swing 4", recordedAt: Date()), "Swing 4 · Today")
        XCTAssertTrue(CompareText.label(name: "Swing 2", recordedAt: date(day: 31, hour: 10, minute: 0)).hasPrefix("Swing 2 · "))
    }

    /// A swing with no swing found has no numbers to compare
    func testCompareNumbers_areNilWithoutAMeasuredSwing() {
        let numbers = CompareText.numbers(nil)
        XCTAssertNil(numbers.tempo)
        XCTAssertNil(numbers.timing)
        XCTAssertEqual(CompareText.spoken(label: "Swing 1 · Today", metrics: nil, found: .notFound), "Swing 1 · Today, no swing found")
        // Found, with its path and impact, but its start was not seen
        XCTAssertEqual(CompareText.spoken(label: "Swing 1 · Today", metrics: nil, found: .found), "Swing 1 · Today, tempo not measured")
        XCTAssertEqual(CompareText.without(.found), "Tempo not measured")
        // Not known yet is not "no swing found"
        XCTAssertEqual(CompareText.without(.analysing), "Still being analysed")
        XCTAssertEqual(CompareText.unsynced(this: .found, other: .analysing), "the other is still being analysed")
        XCTAssertEqual(CompareText.unsynced(this: .notFound, other: .notAnalysed), "the other hasn't been analysed")
        XCTAssertEqual(CompareText.unsynced(this: .notFound, other: .found), "no swing found in this one")
        XCTAssertEqual(CompareText.unsynced(this: .notFound, other: .notFound), "no swing found in either")
    }

    // MARK: - Deleting

    /// The swing videos' folder and the files in it are set to be available while the phone is
    /// locked (after its first unlock). Set to "complete", saving or analysing a swing failed when
    /// the phone locked part-way, and tests that wrote there failed whenever this Mac's screen
    /// was locked (found 20 Nov 2026). What a file's level is and whether it can be changed
    /// depend on the device being unlocked, so the levels here are given, not read.
    func testSwingVideosAreSetToStayAvailableWhileThePhoneIsLocked() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("protection-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("old.mov")
        let fine = folder.appendingPathComponent("fine.mov")
        try Data([1, 2, 3]).write(to: old)
        try Data([4, 5, 6]).write(to: fine)

        var changed: [String] = []
        SwingFileProtection.apply(
            to: folder,
            current: { $0.lastPathComponent == "fine.mov" ? SwingFileProtection.level : .complete },
            set: { changed.append($0.lastPathComponent) }
        )
        // The folder (so new files take the level) and the file that had another; not the one
        // already right
        XCTAssertEqual(Set(changed), [folder.lastPathComponent, "old.mov"])
        XCTAssertEqual(SwingFileProtection.level, .completeUntilFirstUserAuthentication)

        // One that can't be changed (the phone is locked) doesn't stop the rest
        struct Locked: Error {}
        var tried = 0
        SwingFileProtection.apply(to: folder, current: { _ in .complete }, set: { _ in
            tried += 1
            throw Locked()
        })
        XCTAssertEqual(tried, 3)
    }

    /// A deleted swing is out of the saved library before its video goes: another reader of the
    /// same store no longer finds it. The file used to go first with nothing saved, and closing
    /// the app straight after brought the swing back with no video (found 20 Nov 2026).
    @MainActor
    func testADeletedSwingIsSavedAsGoneAndItsVideoRemoved() throws {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let gone = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/delete-test-\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        let kept = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/delete-test-\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        context.insert(gone)
        context.insert(kept)
        try context.save()
        for swing in [gone, kept] {
            try Data([1, 2, 3]).write(to: swing.videoURL)
        }
        defer { try? FileManager.default.removeItem(at: kept.videoURL) }
        let goneVideo = gone.videoURL
        let keptID = kept.id

        XCTAssertTrue(SwingDeletion.delete(gone, in: context))

        let saved = try ModelContext(container).fetch(FetchDescriptor<RecordedSwing>())
        XCTAssertEqual(saved.map(\.id), [keptID], "the deletion is saved, not only pending in the screen's own context")
        XCTAssertFalse(FileManager.default.fileExists(atPath: goneVideo.path), "its video is removed")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.videoURL.path), "and nothing else is")
    }

    // MARK: - Hands-free buttons

    /// The first button shows the session's last swing again; the second keeps it, which stars it
    @MainActor
    func testHandsFreeButtonsActOnTheLastSwingOfTheSession() throws {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let first = swing(at: date(day: 31, hour: 10, minute: 0))
        let last = swing(at: date(day: 31, hour: 10, minute: 2))
        context.insert(first); context.insert(last)

        let session = PracticeSessionController(state: .ready, savedSwings: [first, last])
        session.replayAgain()
        XCTAssertEqual(session.replaySwing?.id, last.id)
        XCTAssertEqual(session.replayAgainCount, 1)
        session.replayAgain()
        XCTAssertEqual(session.replayAgainCount, 2, "each press starts it over")

        XCTAssertEqual(session.toggleKeep(modelContext: context), true)
        XCTAssertTrue(last.isFavorite)
        XCTAssertFalse(first.isFavorite, "only the last swing")
        XCTAssertEqual(session.toggleKeep(modelContext: context), false, "pressed again, the star comes off")
    }

    /// The card sets this swing against the golfer's own (the owner, 25 Nov 2026: the card said
    /// much the same of every swing)
    func testATempoIsSetAgainstTheGolfersOwn() {
        let day = date(day: 25, hour: 17, minute: 0)
        func sample(_ minutes: Double, _ back: Double, _ down: Double) -> TempoAgainstOwn.Sample {
            .init(id: UUID(), recordedAt: day.addingTimeInterval(minutes * 60), ratio: back / down, backswing: back, downswing: down, view: .downTheLine)
        }
        // Five earlier swings on other days, back 0.95 s and down 0.36 s in the middle
        let earlier = [0.90, 0.93, 0.95, 0.97, 1.00].enumerated().map { index, back in
            sample(-Double(index + 1) * 24 * 60, back, 0.36)
        }
        let today = [sample(0, 0.92, 0.35), sample(2, 0.94, 0.37)]
        let this = sample(4, 0.89, 0.36)
        let own = TempoAgainstOwn.make(this: this, others: earlier + today)
        XCTAssertEqual(own.usual?.count, 7, "the earlier swings of today count too")
        XCTAssertEqual(own.usual?.backswing ?? 0, 0.94, accuracy: 1e-9)
        XCTAssertEqual(own.sentence, "Against your usual 2½:1 (7 swings filmed from behind, last 30 days): 0.05 s quicker back, the same coming down.")
        XCTAssertEqual(own.barsCaption, "Each bar is the tempo of a swing that day. This swing is green.")
        XCTAssertEqual(own.today.map(\.id), today.map(\.id) + [this.id])
        XCTAssertNil(own.cue, "2.47 against a usual of 2.63: near it")
        let quick = TempoAgainstOwn.make(this: sample(6, 0.70, 0.36), others: earlier + today)
        XCTAssertEqual(quick.cue, "A quicker backswing than your usual: smooth back, then let it go.")
        let slow = TempoAgainstOwn.make(this: sample(6, 1.20, 0.36), others: earlier + today)
        XCTAssertEqual(slow.cue, "A slower backswing than your usual: keep it moving to the top.")

        // The tip names the part that changed: the same way back, only the way down slower or quicker
        let slowDown = TempoAgainstOwn.make(this: sample(6, 0.94, 0.48), others: earlier + today)
        XCTAssertEqual(slowDown.cue, "A slower downswing than your usual: smooth back, then let it go.")
        let quickDown = TempoAgainstOwn.make(this: sample(6, 0.94, 0.28), others: earlier + today)
        XCTAssertEqual(quickDown.cue, "A quicker downswing than your usual: keep the backswing moving to the top.")

        // Exactly half a point off, in the review's precision and in a saved swing's: the same tip
        let three = (1 ... 5).map { sample(-Double($0) * 24 * 60, 0.9, 0.3) }
        for ratio in [2.5000000000000004, Double(Float(2.5))] {
            let half = TempoAgainstOwn.Sample(id: UUID(), recordedAt: day, ratio: ratio, backswing: 0.625, downswing: 0.25, view: .downTheLine)
            XCTAssertEqual(TempoAgainstOwn.make(this: half, others: three).cue, "A quicker backswing than your usual: smooth back, then let it go.")
        }

        // Off by half a point with both parts "the same": no part to name, so no tip
        let mixed = [(1.20, 0.30), (0.90, 0.25), (1.05, 0.30), (0.80, 0.32), (0.75, 0.32)].enumerated().map { index, time in
            sample(-Double(index + 1) * 24 * 60, time.0, time.1)
        }
        let between = TempoAgainstOwn.make(this: sample(6, 0.90, 0.30), others: mixed)
        XCTAssertTrue(between.sentence?.hasSuffix("the same back, the same coming down.") == true)
        XCTAssertNil(between.cue)

        // A wedge is set against wedges, the other clubs against the other clubs
        func wedge(_ sample: TempoAgainstOwn.Sample) -> TempoAgainstOwn.Sample { var copy = sample; copy.isWedge = true; return copy }
        let long = (1 ... 6).map { sample(-Double($0) * 24 * 60, 0.99, 0.30) }
        let wedges = (1 ... 5).map { wedge(sample(-Double($0) * 24 * 60 - 5, 0.70, 0.30)) }
        let ordinary = TempoAgainstOwn.make(this: wedge(sample(6, 0.70, 0.30)), others: long + wedges)
        XCTAssertNil(ordinary.cue, "an ordinary wedge is not told its backswing is quick")
        XCTAssertEqual(ordinary.sentence, "Against your usual 2½:1 (5 swings filmed from behind, wedges only, last 30 days): the same back, the same coming down.")
        XCTAssertNil(TempoAgainstOwn.make(this: wedge(sample(6, 0.70, 0.30)), others: long).usual, "six irons are no wedge's usual")
        let iron = TempoAgainstOwn.make(this: sample(6, 0.99, 0.30), others: long + wedges)
        XCTAssertEqual(iron.usual?.count, 6)
        XCTAssertTrue(iron.sentence?.contains("without wedges") == true)

        // Fewer than five earlier swings: no usual, still the day's bars
        let few = TempoAgainstOwn.make(this: this, others: today)
        XCTAssertNil(few.sentence)
        XCTAssertEqual(few.barsCaption, "Each bar is the tempo of a swing that day. This swing is green.")
        // A swing a month and more ago is left out
        let old = TempoAgainstOwn.make(this: this, others: earlier.map {
            .init(id: $0.id, recordedAt: $0.recordedAt.addingTimeInterval(-31 * 24 * 60 * 60), ratio: $0.ratio, backswing: $0.backswing, downswing: $0.downswing, view: $0.view)
        })
        XCTAssertNil(old.usual)
        XCTAssertEqual(ReviewFindingsContent.nominalRate(237.4), 240)
        XCTAssertEqual(ReviewFindingsContent.nominalRate(119.9), 120)
        XCTAssertEqual(ReviewFindingsContent.nominalRate(90), 90)
    }

    /// "Against your usual" keeps to swings filmed the same way (decision C4, 7 Dec 2026): face on,
    /// the same swing reads a higher tempo, so swings filmed the other way never make the usual
    func testAgainstYourUsualKeepsToOneView() {
        let day = date(day: 25, hour: 17, minute: 0)
        func sample(_ minutes: Double, _ back: Double, _ view: DetectedCameraView) -> TempoAgainstOwn.Sample {
            .init(id: UUID(), recordedAt: day.addingTimeInterval(minutes * 60), ratio: back / 0.3, backswing: back, downswing: 0.3, view: view)
        }
        // Five from behind and five face on on earlier days; face on, much slower back
        let behind = (1 ... 5).map { sample(-Double($0) * 24 * 60, 0.9, .downTheLine) }
        let faceOn = (1 ... 5).map { sample(-Double($0) * 24 * 60 - 30, 1.8, .faceOn) }
        let today = [sample(0, 0.9, .faceOn), sample(2, 0.9, .downTheLine)]

        let fromBehind = TempoAgainstOwn.make(this: sample(4, 0.9, .downTheLine), others: behind + faceOn + today)
        XCTAssertEqual(fromBehind.usual?.count, 6, "the five from behind and today's from behind")
        XCTAssertEqual(fromBehind.usual?.ratio ?? 0, 3.0, accuracy: 1e-9, "the face-on 6:1 swings are left out")
        XCTAssertEqual(fromBehind.sentence, "Against your usual 3:1 (6 swings filmed from behind, last 30 days): the same back, the same coming down.")
        XCTAssertNil(fromBehind.cue)
        XCTAssertNil(fromBehind.faceOnNote(for: .owner), "V1 is for a face-on swing")
        XCTAssertEqual(fromBehind.today.count, 2, "today's face-on swing is left out of the bars")
        XCTAssertEqual(fromBehind.barsCaption, "Each bar is the tempo of a swing filmed from behind that day. This swing is green.")

        let face = TempoAgainstOwn.make(this: sample(6, 1.8, .faceOn), others: behind + faceOn + today)
        XCTAssertEqual(face.usual?.count, 6)
        XCTAssertNil(face.cue, "6:1 against a face-on usual of 6:1, not against 3:1 from behind")
        XCTAssertEqual(face.faceOnNote(for: .owner), TempoByView.Words.faceOnUsual.text)
        XCTAssertTrue(face.faceOnNoteAwaitsReview(for: .owner))
        XCTAssertNil(face.faceOnNote(for: .everyone), "V1 is a draft: App Store builds don't show it")
        XCTAssertFalse(face.faceOnNoteAwaitsReview(for: .everyone))

        // A swing with no view set is compared only with others that have none
        let unset = TempoAgainstOwn.make(this: sample(8, 0.9, .unknown), others: behind + faceOn + today)
        XCTAssertNil(unset.usual)
        XCTAssertEqual(unset.barsCaption, nil, "alone today among swings with no view set")
        // A day filmed one way keeps 1.0.7's words
        let oneWay = TempoAgainstOwn.make(this: sample(4, 0.9, .downTheLine), others: behind + [today[1]])
        XCTAssertEqual(oneWay.barsCaption, "Each bar is the tempo of a swing that day. This swing is green.")
    }

    /// A tempo focus counts reps from one view, its baseline too, and counts the other view
    /// apart (decision C4, 7 Dec 2026); a focus checked from behind keeps its stored baseline
    func testATempoFocusCountsOneViewAndTheOtherApart() async throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        func swing(_ minutesAgo: Double, _ tempo: Double?, _ view: DetectedCameraView) -> RecordedSwing {
            let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
            swing.recordedAt = now.addingTimeInterval(-minutesAgo * 60)
            swing.cameraAngle = view == .unknown ? nil : view.rawValue
            swing.previewData = try? JSONEncoder().encode(SwingPreview(path: [], speeds: [], measure: RepMeasure(tempoRatio: tempo)))
            context.insert(swing)
            return swing
        }
        // Before the focus: from behind 3.0 (in range) and 2.0 (quick); face on 6.0 (slow)
        var swings = [swing(60, 3.0, .downTheLine), swing(50, 2.0, .downTheLine), swing(40, 6.0, .faceOn)]
        let focus = TrainingFocus(focus: .tempoQuick, drill: .countIt, setAt: now, baselineMet: 1, baselineJudged: 3)
        context.insert(focus)
        // Since: three from behind in range, two face on (one in range), one with no view set
        swings += [swing(-10, 3.0, .downTheLine), swing(-11, 3.2, .downTheLine), swing(-12, 3.4, .downTheLine)]
        swings += [swing(-13, 3.5, .faceOn), swing(-14, 6.5, .faceOn), swing(-15, 3.0, .unknown)]
        try context.save()

        let measures = await RepMeasures.load(swings, in: context)
        let tally = TrainingFocusStore.tally(for: focus, swings: swings, measures: measures)
        XCTAssertEqual(tally.view, .downTheLine)
        XCTAssertEqual(tally.sessions.map(\.met), [3])
        XCTAssertEqual(tally.sessions.map(\.judged), [3])
        XCTAssertEqual(tally.baselineMet, 1, "the face-on 6.0 is left out of the baseline")
        XCTAssertEqual(tally.baselineJudged, 2)
        XCTAssertEqual(tally.apart, [
            TrainingFocusStore.ApartTally(view: .faceOn, met: 1, judged: 2),
            TrainingFocusStore.ApartTally(view: .unknown, met: 1, judged: 1),
        ])
        XCTAssertEqual(FocusText.apart(tally.apart[0]), "2 swings filmed face on are counted apart: 1 of 2 in range.")
        XCTAssertEqual(FocusText.apart(tally.apart[1]), "1 swing with no view set is counted apart: 1 of 1 in range.")

        // More face on since: the focus counts face on
        swings += [swing(-16, 3.5, .faceOn), swing(-17, 3.5, .faceOn)]
        let moreFaceOn = TrainingFocusStore.tally(for: focus, swings: swings, measures: await RepMeasures.load(swings, in: context))
        XCTAssertEqual(moreFaceOn.view, .faceOn)
        XCTAssertEqual(moreFaceOn.baselineJudged, 1)

        // A focus checked from behind keeps every swing and its stored baseline
        let plane = TrainingFocus(focus: .overTheTop, drill: .pumpDrill, setAt: now, baselineMet: 4, baselineJudged: 9)
        let planeTally = TrainingFocusStore.tally(for: plane, swings: swings, measures: measures)
        XCTAssertNil(planeTally.view)
        XCTAssertEqual(planeTally.baselineJudged, 9)
        XCTAssertTrue(planeTally.apart.isEmpty)
    }

    /// W1 of the coach plan: each session's first five swings against the focus, of the view
    /// the focus counts; nothing where fewer than three of them could be judged
    func testAFocusTalliesEachSessionsFirstFiveSwings() async throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let setAt = Date(timeIntervalSince1970: 1_796_000_000)
        func swing(_ minutes: Double, _ measure: RepMeasure, _ view: DetectedCameraView = .downTheLine) -> RecordedSwing {
            let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
            swing.recordedAt = setAt.addingTimeInterval(minutes * 60)
            swing.cameraAngle = view.rawValue
            swing.previewData = try? JSONEncoder().encode(SwingPreview(path: [], speeds: [], measure: measure))
            context.insert(swing)
            return swing
        }
        func tempo(_ ratio: Double?) -> RepMeasure { RepMeasure(tempoRatio: ratio) }
        // Session 1: quick, in range, a face-on swing (not one of the five), not measured, in
        // range, quick; then three in range that come too late to count
        var swings = [swing(1, tempo(2.0)), swing(2, tempo(3.0)), swing(3, tempo(3.0), .faceOn), swing(4, tempo(nil))]
        swings += [swing(5, tempo(3.1)), swing(6, tempo(2.0)), swing(7, tempo(3.0)), swing(8, tempo(3.0)), swing(9, tempo(3.0))]
        // Session 2, two hours on: only two of its first five were measured
        swings += [swing(120, tempo(3.0)), swing(121, tempo(nil)), swing(122, tempo(nil)), swing(123, tempo(3.0)), swing(124, tempo(nil))]
        swings += [swing(125, tempo(3.0)), swing(126, tempo(3.0))]
        try context.save()
        let measures = await RepMeasures.load(swings, in: context)

        let focus = TrainingFocus(focus: .tempoQuick, drill: .countIt, setAt: setAt, baselineMet: 0, baselineJudged: 0)
        let tally = TrainingFocusStore.tally(for: focus, swings: swings, measures: measures)
        XCTAssertEqual(tally.sessions.count, 2)
        XCTAssertEqual(tally.firstSwings.count, 2, "one for each session, beside it")
        XCTAssertEqual(tally.firstSwings[0].map { [$0.met, $0.judged] }, [2, 4], "the first five from behind: 2.0, 3.0, none, 3.1, 2.0")
        XCTAssertNil(tally.firstSwings[1], "two judged of the first five: nothing is said")

        // A focus judged from behind: face-on swings are passed over, and a swing whose check
        // wasn't made takes one of the five places
        let checked = RepMeasure(planeChecked: true), over = RepMeasure(planeChecked: true, planeFault: .aboveShoulderLine)
        let later = setAt.addingTimeInterval(86400)
        var plane = [swing(1441, RepMeasure(), .faceOn), swing(1442, over), swing(1443, RepMeasure()), swing(1444, checked)]
        plane += [swing(1445, checked), swing(1446, RepMeasure()), swing(1447, over)]
        try context.save()
        let planeFocus = TrainingFocus(focus: .overTheTop, drill: .pumpDrill, setAt: later, baselineMet: 0, baselineJudged: 0)
        let planeTally = TrainingFocusStore.tally(for: planeFocus, swings: plane, measures: await RepMeasures.load(plane, in: context))
        XCTAssertEqual(planeTally.firstSwings.map { $0.map { [$0.met, $0.judged] } }, [[2, 3]], "over, none, clear, clear, none")
    }

    /// After each swing the voice gives one cue from the tempo (the owner, 25 Nov 2026: "Shot
    /// seven, good shot" should help instead); nothing of what is not measured
    func testTheVoiceGivesOneTempoCueAfterEachSwing() {
        typealias Session = PracticeSessionController
        // Against the usual band
        XCTAssertEqual(Session.coachCue(ratio: 2.0, backswing: 0.7, downswing: 0.35, club: .irons, usual: nil), .quick)
        XCTAssertEqual(Session.coachCue(ratio: 5.0, backswing: 1.5, downswing: 0.3, club: .irons, usual: nil), .slow)
        XCTAssertEqual(Session.coachCue(ratio: 3.0, backswing: 0.9, downswing: 0.3, club: .irons, usual: nil), .good)
        // In the band but well off the golfer's own
        XCTAssertEqual(Session.coachCue(ratio: 3.0, backswing: 0.9, downswing: 0.3, club: .irons, usual: 2.4), .slow)
        XCTAssertEqual(Session.coachCue(ratio: 2.6, backswing: 0.78, downswing: 0.3, club: .irons, usual: 3.2), .quick)
        XCTAssertEqual(Session.coachCue(ratio: 2.6, backswing: 0.78, downswing: 0.3, club: .irons, usual: 2.8), .good)

        // One short line, about 2.5 s at the voice's rate (29 Nov 2026)
        XCTAssertEqual(Session.coachLine(number: 7, ratio: 2.0, cue: .quick, previous: nil), "2 to one. Smooth back.")
        XCTAssertEqual(Session.coachLine(number: 8, ratio: 2.1, cue: .quick, previous: .quick), "2 to one. Again, smooth back.")
        XCTAssertEqual(Session.coachLine(number: 9, ratio: 3.0, cue: .good, previous: .quick), "3 to one. Good tempo.")
        XCTAssertEqual(Session.coachLine(number: 9, ratio: 3.5, cue: .slow, previous: nil), "3 and a half to one. Keep it moving.")
        for cue in [Session.Cue.quick, .slow, .good] {
            for previous in [cue, nil] {
                let words = Session.coachLine(number: 1, ratio: 3.5, cue: cue, previous: previous).split(separator: " ").count
                XCTAssertLessThanOrEqual(words, 10, "about 3 s at most; most lines about 2 s")
            }
        }
    }

    /// With a training focus, one line per rep: the outcome and the running count, nothing claimed
    /// for a swing whose figure wasn't measured (Docs/COACH_LOOP_PLAN_2026-12-01.md, change B)
    func testARepLineSaysTheOutcomeAndTheCount() {
        typealias Session = PracticeSessionController
        XCTAssertEqual(Session.repLine(focus: .tempoQuick, outcome: .met, measure: RepMeasure(tempoRatio: 3.0), met: 4, judged: 6), "3, in range. 4 of 6.")
        XCTAssertEqual(Session.repLine(focus: .tempoQuick, outcome: .missed, measure: RepMeasure(tempoRatio: 2.0), met: 4, judged: 7), "2, quick. 4 of 7.")
        XCTAssertEqual(Session.repLine(focus: .overTheTop, outcome: .missed, measure: RepMeasure(planeChecked: true, planeFault: .aboveShoulderLine), met: 2, judged: 5), "Over the top. 2 of 5.")
        XCTAssertEqual(Session.repLine(focus: .overTheTop, outcome: .notJudged, measure: RepMeasure(), met: 2, judged: 5), "Not seen. 2 of 5.")
        XCTAssertEqual(Session.repLine(focus: .fromInside, outcome: .notJudged, measure: RepMeasure(), met: 0, judged: 0), "Not seen.")
        XCTAssertEqual(Session.repLine(focus: .tempoSlow, outcome: .missed, measure: RepMeasure(tempoRatio: 4.5), met: 10, judged: 12), "4 and a half, slow. 10 of 12.")
        for outcome in [RepOutcome.met, .missed, .notJudged] {
            let words = Session.repLine(focus: .tempoSlow, outcome: outcome, measure: RepMeasure(tempoRatio: 3.5), met: 10, judged: 12).split(separator: " ").count
            XCTAssertLessThanOrEqual(words, 10, "one short line, as the tempo line")
        }
        XCTAssertEqual(PracticeText.finished(saved: 10, calledGood: 0, reps: (7, 9)), "10 swings saved · 7 of 9 counted")
        XCTAssertEqual(PracticeText.finished(saved: 3, calledGood: 1, reps: (0, 0)), "3 swings saved · 1 called good", "nothing judged: no count")
    }

    /// The focus's baseline is the golfer's own swings of the 30 days before, judged as reps; a new
    /// focus ends the old one; the sessions since are the library's own sessions
    @MainActor
    func testAFocusTakesItsBaselineAndReplacesTheOldOne() async throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        func swing(_ minutesAgo: Double, _ measure: RepMeasure?) -> RecordedSwing {
            let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
            swing.recordedAt = now.addingTimeInterval(-minutesAgo * 60)
            swing.previewData = try? JSONEncoder().encode(SwingPreview(path: [], speeds: [], measure: measure))
            context.insert(swing)
            return swing
        }
        _ = swing(60, RepMeasure(tempoRatio: 3.0))
        _ = swing(50, RepMeasure(tempoRatio: 2.0))
        _ = swing(40, RepMeasure()) // no tempo measured: not judged
        _ = swing(31 * 24 * 60, RepMeasure(tempoRatio: 3.0)) // before the 30 days
        try context.save()

        let made = await TrainingFocusStore.set(.tempoQuick, drill: .countIt, now: now, in: context)
        let first = try XCTUnwrap(made)
        XCTAssertEqual(first.baselineMet, 1)
        XCTAssertEqual(first.baselineJudged, 2)
        XCTAssertEqual(TrainingFocusStore.active(in: context)?.id, first.id)
        let keep = await TrainingFocusStore.set(.keep, drill: nil, now: now, in: context)
        XCTAssertNil(keep, "keep has no figure to train")

        let replaced = await TrainingFocusStore.set(.overTheTop, drill: .pumpDrill, now: now.addingTimeInterval(1), in: context)
        let second = try XCTUnwrap(replaced)
        XCTAssertEqual(first.endReason, "replaced")
        XCTAssertNotNil(first.endedAt)
        XCTAssertEqual(TrainingFocusStore.active(in: context)?.id, second.id)

        // Two sessions after it was set, an hour apart; one swing seen from behind in each
        let later = [
            swing(-60, RepMeasure(planeChecked: true, planeFault: .aboveShoulderLine)),
            swing(-62, RepMeasure(tempoRatio: 3.0)),
            swing(-120, RepMeasure(planeChecked: true, planeFault: nil)),
        ]
        let measures = await RepMeasures.load(later, in: context)
        let sessions = TrainingFocusStore.sessions(for: second, swings: later, measures: measures)
        XCTAssertEqual(sessions.map(\.met), [0, 1])
        XCTAssertEqual(sessions.map(\.judged), [1, 1])
        XCTAssertEqual(sessions.map(\.notJudged), [1, 0])

        TrainingFocusStore.stop(in: context, now: now.addingTimeInterval(9_000))
        XCTAssertNil(TrainingFocusStore.active(in: context))
        XCTAssertEqual(second.endReason, "stopped")
    }

    // MARK: The voice's rules (29 Nov 2026, Docs/FEEDBACK_PLAN_2026-11-29.md item 3)

    /// A line being said is never cut off; a confirmation comes next, after it, and what was
    /// queued about a swing goes
    @MainActor
    func testTheVoiceNeverCutsALineAndConfirmsAfterIt() {
        UserDefaults.standard.set(true, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }
        var said: [String] = []
        let voice = PracticeVoice(testSpeaker: { said.append($0) })
        voice.say("Swing 3. Good one?", kind: .feedback)
        var droppedTempo = false
        voice.say("3 to one. Good tempo.", kind: .feedback, onDrop: { droppedTempo = true })
        voice.say("Kept.", kind: .confirmation)
        XCTAssertEqual(said, ["Swing 3. Good one?"], "nothing interrupts the line in progress")
        voice.lineEnded()
        XCTAssertEqual(said, ["Swing 3. Good one?", "Kept."], "the confirmation is next")
        XCTAssertTrue(droppedTempo, "the queued feedback is dropped, not said late")
        voice.lineEnded()
        XCTAssertTrue(voice.isQuiet)
    }

    /// Feedback that has gone stale by its turn, or comes while the golfer is at address, is dropped
    @MainActor
    func testTheVoiceDropsALateLine() {
        UserDefaults.standard.set(true, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }
        var said: [String] = []
        let voice = PracticeVoice(testSpeaker: { said.append($0) })
        var nextSwingSaved = false
        voice.say("Your phone is hot.")
        voice.say("3 to one. Good tempo.", kind: .feedback, isStale: { nextSwingSaved })
        nextSwingSaved = true
        voice.lineEnded()
        XCTAssertEqual(said, ["Your phone is hot."])
        XCTAssertEqual(voice.dropped, ["3 to one. Good tempo."])

        voice.golferBusy = true
        voice.say("2 to one. Smooth back.", kind: .feedback)
        voice.say("Your phone has cooled.")
        XCTAssertEqual(said, ["Your phone is hot."], "nothing new starts at address")
        XCTAssertEqual(voice.dropped.last, "2 to one. Smooth back.", "feedback at address is dropped")
        voice.golferBusy = false
        XCTAssertEqual(said.last, "Your phone has cooled.", "a prompt waits for the golfer, then is said")
    }

    /// What the golfer would only find out at the phone is said (25 Dec 2026): the camera has
    /// stopped, even if they were last seen at address, and a swing was not saved
    @MainActor
    func testAStoppedCameraAndALostSwingAreSaid() {
        UserDefaults.standard.set(true, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }
        var said: [String] = []
        let voice = PracticeVoice(testSpeaker: { said.append($0) })
        let session = PracticeSessionController(state: .ready, savedSwings: [], voice: voice)
        session.addressChanged(isInAddress: true)
        session.swingNotSaved()
        session.swingNotSaved()
        XCTAssertEqual(said, [], "at address: it waits")
        session.addressChanged(isInAddress: false)
        XCTAssertEqual(said, ["A swing wasn't saved."])
        voice.lineStarted()
        voice.lineEnded()
        XCTAssertTrue(voice.isQuiet, "two lost while it waited are one line")
        XCTAssertEqual(session.notSaved, 2)
        XCTAssertEqual(PracticeText.notSaved(session.notSaved), "2 swings weren't saved")

        // With no pictures the golfer stays "at address" for good: it is said all the same
        session.addressChanged(isInAddress: true)
        session.cameraStopped(true)
        session.cameraStopped(true)
        XCTAssertEqual(said.last, "The camera has stopped. Check your phone.")
        XCTAssertEqual(said.count, 2, "once")
        voice.lineEnded()
        session.cameraStopped(false)
        XCTAssertTrue(voice.golferBusy, "pictures again: quiet at address, as before")

        // The practice swing itself was lost: another is asked for, or the next real swing would
        // be taken for it and removed
        voice.lineEnded()
        session.addressChanged(isInAddress: false)
        session.askForAPracticeSwing()
        voice.lineEnded()
        session.swingNotSaved()
        XCTAssertEqual(said.last, "That one didn't record. Make another practice swing.")
        XCTAssertEqual(session.notSaved, 2, "a practice swing is not one of the session's")
        let count = said.count

        let idle = PracticeSessionController(state: .idle, savedSwings: [], voice: PracticeVoice(testSpeaker: { said.append($0) }))
        idle.cameraStopped(true)
        idle.swingNotSaved()
        XCTAssertEqual(said.count, count, "outside a session the screen says it")
    }

    /// A swing analysed without a tempo is said too, so silence never leaves the golfer wondering;
    /// one whose analysis was stopped part way is finished later, and nothing is said of it
    @MainActor
    func testASwingWithoutATempoIsSaid() async throws {
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: PracticePreferences.voicePromptsKey)
        defaults.set(false, forKey: PracticeSessionController.CallItFirst.key)
        defaults.set(false, forKey: EcoMode.key)
        defer {
            for key in [PracticePreferences.voicePromptsKey, PracticeSessionController.CallItFirst.key, EcoMode.key] { defaults.removeObject(forKey: key) }
        }
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        var said: [String] = []
        let voice = PracticeVoice(testSpeaker: { said.append($0) })
        let session = PracticeSessionController(state: .ready, savedSwings: [], voice: voice)

        func film(_ minute: Int, stopped: Bool = false) async throws {
            let one = swing(at: date(day: 25, hour: 10, minute: minute))
            one.isProcessing = false
            context.insert(one)
            if stopped { AnalysisPacing.shared.stoppedPartWay(one.id) }
            session.swingSaved(one, modelContext: context)
            for _ in 0 ..< 20 {
                try await Task.sleep(for: .milliseconds(20))
                voice.lineEnded()
            }
        }
        try await film(0)
        XCTAssertEqual(said, ["Swing 1 saved.", "No tempo for that one."])
        try await film(1, stopped: true)
        XCTAssertEqual(said, ["Swing 1 saved.", "No tempo for that one.", "Swing 2 saved."])
    }

    /// The window to answer "Good one?" opens when the question is heard, not when it is queued
    @MainActor
    func testTheCallWindowOpensWhenTheQuestionIsHeard() {
        UserDefaults.standard.set(true, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }
        var said: [String] = []
        let voice = PracticeVoice(testSpeaker: { said.append($0) })
        var opened = false
        voice.say("3 to one. Good tempo.", kind: .feedback)
        voice.say("Swing 4. Good one?", kind: .feedback, onStart: { opened = true })
        voice.lineStarted()
        XCTAssertFalse(opened, "the line before is being heard")
        voice.lineEnded()
        XCTAssertEqual(said.last, "Swing 4. Good one?")
        XCTAssertFalse(opened, "queued to speak, not yet heard")
        voice.lineStarted()
        XCTAssertTrue(opened)
    }

    /// The best voice on the phone speaks, not the basic one (the owner, 25 Nov 2026: "very robotic")
    func testTheBestInstalledVoiceIsChosen() {
        typealias Voice = VoiceChoice.Candidate
        let voices = [
            Voice(identifier: "basic-us", language: "en-US", quality: 1),
            Voice(identifier: "enhanced-gb", language: "en-GB", quality: 2),
            Voice(identifier: "premium-au", language: "en-AU", quality: 3),
            Voice(identifier: "premium-fr", language: "fr-FR", quality: 3),
            Voice(identifier: "basic-gb", language: "en-GB", quality: 1),
        ]
        XCTAssertEqual(VoiceChoice.best(of: voices, for: "en-GB"), "premium-au", "quality first")
        XCTAssertEqual(VoiceChoice.best(of: voices.filter { $0.quality < 3 }, for: "en-GB"), "enhanced-gb")
        XCTAssertEqual(VoiceChoice.best(of: voices.filter { $0.quality == 1 }, for: "en-GB"), "basic-gb", "the phone's own region at the same quality")
        XCTAssertEqual(VoiceChoice.best(of: voices, for: "fr-CA"), "premium-fr")
        XCTAssertNil(VoiceChoice.best(of: voices, for: "de-DE"))
    }

    /// The phone's heat lowering or raising the camera's rate is said once per change, only during
    /// a session (the owner, 25 Nov 2026), and shown as a chip below the full rate
    @MainActor
    func testTheHeatChangingTheFrameRateIsSaidOncePerChange() {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        defer { UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey) }

        let session = PracticeSessionController(state: .ready, savedSwings: [])
        // 240 holds at the first heat level (the owner, 29 Nov 2026): no change, nothing said
        XCTAssertNil(session.filmingRateChanged(to: ThermalAdaptationService.ThermalTier.fair.recommendedFrameRate))
        // A step down is the serious level, and is said
        XCTAssertEqual(
            session.filmingRateChanged(to: 120),
            "Your phone is hot, so it's filming at 120 frames a second. Take it out of its case and shade it between swings."
        )
        XCTAssertNil(session.filmingRateChanged(to: 120), "not again for the same rate")
        XCTAssertEqual(
            session.filmingRateChanged(to: 60),
            "Your phone is very hot, so it's filming at 60 frames a second. Let it cool in the shade before filming more."
        )
        XCTAssertEqual(session.filmingRateChanged(to: 120), "Your phone is cooling. Filming at 120 frames a second.")
        XCTAssertEqual(session.filmingRateChanged(to: 240), "Your phone has cooled. Filming at 240 frames a second again.")
        XCTAssertEqual(session.filmingRateChanged(to: 120)?.hasPrefix("Your phone is hot"), true)
        XCTAssertEqual(session.filmingRateChanged(to: 240), "Your phone has cooled. Filming at 240 frames a second again.")
        // A rise with no warning before it is not said
        XCTAssertNil(PracticeText.heatLine(rate: 240, previous: 120, warned: false))

        let idle = PracticeSessionController(state: .idle, savedSwings: [])
        XCTAssertNil(idle.filmingRateChanged(to: 120), "outside a session only the chip shows it")

        XCTAssertNil(PracticeText.rateChip(240))
        XCTAssertEqual(PracticeText.rateChip(120), "Filming at 120 fps · phone hot")
        XCTAssertEqual(PracticeText.rateChip(60), "Filming at 60 fps · phone very hot")
    }

    /// Outside a session, with no swing yet, or while a swing is being recorded, a press does nothing
    @MainActor
    func testHandsFreeButtonsDoNothingWithoutASwingToActOn() throws {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let one = swing(at: date(day: 31, hour: 10, minute: 0))
        context.insert(one)

        let idle = PracticeSessionController(state: .idle, savedSwings: [one])
        idle.replayAgain()
        XCTAssertNil(idle.replaySwing)
        XCTAssertNil(idle.toggleKeep(modelContext: context))
        XCTAssertFalse(one.isFavorite)

        let empty = PracticeSessionController(state: .ready, savedSwings: [])
        empty.replayAgain()
        XCTAssertEqual(empty.replayAgainCount, 0)
        XCTAssertNil(empty.toggleKeep(modelContext: context))

        let recording = PracticeSessionController(state: .recording, savedSwings: [one])
        recording.replayAgain()
        XCTAssertNil(recording.replaySwing, "a replay would cover the swing being filmed")
    }

    // MARK: - Call it first

    @MainActor
    private func sessionAwaitingACall() throws -> (PracticeSessionController, RecordedSwing, ModelContext) {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        UserDefaults.standard.set(true, forKey: PracticeSessionController.CallItFirst.key)
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let swing = swing(at: Date())
        context.insert(swing)
        let session = PracticeSessionController(state: .ready, savedSwings: [])
        session.swingSaved(swing, modelContext: context)
        return (session, swing, context)
    }

    private func forgetPracticeSettings() {
        UserDefaults.standard.removeObject(forKey: PracticePreferences.voicePromptsKey)
        UserDefaults.standard.removeObject(forKey: PracticeSessionController.CallItFirst.key)
    }

    /// The replay is held until the golfer says; the call is saved with the swing, then it plays
    @MainActor
    func testCallItFirst_holdsTheReplayAndSavesTheCall() throws {
        defer { forgetPracticeSettings() }
        let (session, swing, context) = try sessionAwaitingACall()
        XCTAssertEqual(session.awaitingCall?.id, swing.id)
        XCTAssertNil(session.replaySwing, "not shown until the golfer has said")

        session.secondButton(modelContext: context)
        XCTAssertEqual(swing.feelCall, "good", "volume up is yes")
        XCTAssertNil(session.awaitingCall)
        XCTAssertEqual(session.replaySwing?.id, swing.id, "then the replay")
        XCTAssertEqual(session.calledGood, 1)
        XCTAssertFalse(swing.isFavorite, "answering the question is not keeping the swing")

        let (other, second, otherContext) = try sessionAwaitingACall()
        other.firstButton(modelContext: otherContext)
        XCTAssertEqual(second.feelCall, "not", "volume down is no")
        XCTAssertEqual(other.replayAgainCount, 0, "and not 'again'")
        XCTAssertEqual(other.calledGood, 0)
    }

    /// An AirPods click is not an answer: it skips the question and plays the replay, and after
    /// that it replays, as the menu says (until 25 Dec 2026 it saved "not good")
    @MainActor
    func testAnAirPodsClickSkipsTheQuestionAndReplays() throws {
        defer { forgetPracticeSettings() }
        let (session, swing, context) = try sessionAwaitingACall()
        session.airPodsClick(modelContext: context)
        XCTAssertNil(swing.feelCall, "nothing was said of the swing")
        XCTAssertNil(session.awaitingCall)
        XCTAssertEqual(session.replaySwing?.id, swing.id)
        XCTAssertEqual(session.replayAgainCount, 0)

        session.airPodsClick(modelContext: context)
        XCTAssertEqual(session.replayAgainCount, 1)
        XCTAssertNil(swing.feelCall)
    }

    /// No answer in time: the replay plays and nothing is recorded as said
    @MainActor
    func testCallItFirst_noAnswerSavesNothing() throws {
        defer { forgetPracticeSettings() }
        let (session, swing, context) = try sessionAwaitingACall()
        session.call(nil, modelContext: context)
        XCTAssertNil(swing.feelCall)
        XCTAssertEqual(session.replaySwing?.id, swing.id)
        // A late press is an ordinary button again
        session.secondButton(modelContext: context)
        XCTAssertNil(swing.feelCall, "the question has gone: volume up now keeps the swing")
        XCTAssertTrue(swing.isFavorite)
    }

    /// The next swing starting ends the question; switched off, the replay comes straight away
    @MainActor
    func testCallItFirst_givesWayToTheNextSwingAndCanBeOff() throws {
        defer { forgetPracticeSettings() }
        let (session, swing, context) = try sessionAwaitingACall()
        session.recordingChanged(isRecording: true)
        XCTAssertNil(session.awaitingCall)
        session.call(.good, modelContext: context)
        XCTAssertNil(swing.feelCall, "too late to call a swing once the next has started")

        UserDefaults.standard.set(false, forKey: PracticeSessionController.CallItFirst.key)
        let off = PracticeSessionController(state: .ready, savedSwings: [])
        off.swingSaved(swing, modelContext: context)
        XCTAssertNil(off.awaitingCall)
        XCTAssertEqual(off.replaySwing?.id, swing.id)
    }

    func testTheSessionsSummaryCountsTheGoodCalls() {
        XCTAssertEqual(PracticeText.finished(saved: 1, calledGood: 0), "1 swing saved")
        XCTAssertEqual(PracticeText.finished(saved: 12, calledGood: 7), "12 swings saved · 7 called good")
        XCTAssertEqual(PracticeSessionController.FeelCall.good.said, "You said: good")
        XCTAssertEqual(PracticeSessionController.FeelCall(rawValue: "not")?.said, "You said: not good")
    }

    // MARK: - The practice swing

    /// A swing whose analysed club path is an ellipse `across` wide around the middle of the picture
    private func analysedSwing(across: CGFloat) throws -> RecordedSwing {
        let swing = swing(at: Date())
        let clubs = (0 ..< 400).map { index -> ClubDetection in
            let angle = CGFloat(index) / 400 * 2 * .pi
            let head = CGPoint(x: max(0.1, min(1, 0.5 + across * cos(angle))), y: 0.45 + 0.25 * sin(angle))
            let box = CGRect(x: head.x - 0.01, y: head.y - 0.01, width: 0.02, height: 0.02)
            return ClubDetection(
                frameIndex: index,
                timestamp: Double(index) / 240,
                components: [ClubComponent(type: .clubHead, boundingBox: box, mask: nil, confidence: 0.9)]
            )
        }
        swing.clubs = try JSONEncoder().encode(clubs)
        return swing
    }

    private func swings(in context: ModelContext) throws -> [RecordedSwing] {
        try context.fetch(FetchDescriptor<RecordedSwing>())
    }

    /// The practice swing is judged and thrown away; the swing after it is kept like any other
    func testAPracticeSwingIsCheckedAndThrownAwayAndTheNextSwingIsKept() async throws {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        UserDefaults.standard.set(false, forKey: PracticeSessionController.CallItFirst.key)
        defer { forgetPracticeSettings() }
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let earlier = swing(at: date(day: 31, hour: 9, minute: 0))
        context.insert(earlier)

        let session = PracticeSessionController(state: .ready, savedSwings: [])
        session.askForAPracticeSwing()
        XCTAssertEqual(session.pictureCheck, .waiting)

        let practice = try analysedSwing(across: 0.3)
        context.insert(practice)
        try context.save()
        session.swingSaved(practice, modelContext: context)
        XCTAssertEqual(session.pictureCheck, .checking)
        XCTAssertTrue(session.savedSwings.isEmpty, "a practice swing is not a saved swing")
        XCTAssertNil(session.replaySwing, "and is not replayed")

        await MainThread.wait(upTo: .seconds(5)) { session.pictureVerdict != nil }
        XCTAssertEqual(session.pictureVerdict, .inFrame)
        XCTAssertNil(session.pictureCheck, "the check is over: the next swing counts")
        XCTAssertEqual(try swings(in: context).map(\.id), [earlier.id], "only the practice swing is removed")

        let real = try analysedSwing(across: 0.3)
        context.insert(real)
        try context.save()
        session.swingSaved(real, modelContext: context)
        XCTAssertEqual(session.savedSwings.map(\.id), [real.id])
        XCTAssertNil(session.pictureVerdict, "the note goes when the next swing is saved")
        await MainThread.waitUntilQuiet()
        XCTAssertEqual(Set(try swings(in: context).map(\.id)), [earlier.id, real.id], "a real swing is never thrown away")
    }

    /// The club left the picture: the golfer is told which side, once, and the swings that follow
    /// are kept. (Until 22 Nov 2026 the check asked again, and removed every swing made while it
    /// kept asking.)
    func testAPracticeSwingThatLeavesThePictureIsSaidOnceAndSwingsAreThenKept() async throws {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        defer { forgetPracticeSettings() }
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let session = PracticeSessionController(state: .ready, savedSwings: [])
        session.askForAPracticeSwing()

        let practice = try analysedSwing(across: 0.6)
        context.insert(practice)
        try context.save()
        session.swingSaved(practice, modelContext: context)
        await MainThread.wait(upTo: .seconds(5)) { session.pictureVerdict != nil }
        XCTAssertEqual(session.pictureVerdict, .out([.right]))
        XCTAssertNil(session.pictureCheck, "the check is over: it does not ask again")
        XCTAssertTrue(try swings(in: context).isEmpty, "the practice swing itself is not kept")
        XCTAssertEqual(PracticeText.picture(.out([.right])), "Your club left the picture on the right. Move the phone back if you can.")
        XCTAssertEqual(PracticeText.state(recording: false, pictureCheck: nil), PracticeText.state(recording: false, pictureCheck: session.pictureCheck))

        // The next swing is a swing: saved, counted, and still in the library afterwards
        let real = try analysedSwing(across: 0.6)
        context.insert(real)
        try context.save()
        session.swingSaved(real, modelContext: context)
        XCTAssertEqual(session.savedSwings.map(\.id), [real.id])
        await MainThread.waitUntilQuiet()
        XCTAssertEqual(try swings(in: context).map(\.id), [real.id], "a swing made after the check is never removed, whatever the check found")
    }

    /// With no analysed club path there is nothing to judge: the golfer is told, and filming goes on
    func testAPracticeSwingWithNoClubPathIsSaidOnceAndSwingsAreThenKept() async throws {
        UserDefaults.standard.set(false, forKey: PracticePreferences.voicePromptsKey)
        defer { forgetPracticeSettings() }
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let session = PracticeSessionController(state: .ready, savedSwings: [])
        session.askForAPracticeSwing()
        let practice = swing(at: Date())
        context.insert(practice)
        try context.save()
        session.swingSaved(practice, modelContext: context)
        await MainThread.wait(upTo: .seconds(5)) { session.pictureVerdict != nil }
        XCTAssertEqual(session.pictureVerdict, .noClub)
        XCTAssertNil(session.pictureCheck)
        XCTAssertEqual(PracticeText.picture(.noClub), "The club couldn't be followed.")

        let real = swing(at: Date())
        context.insert(real)
        try context.save()
        session.swingSaved(real, modelContext: context)
        await MainThread.waitUntilQuiet()
        XCTAssertEqual(try swings(in: context).map(\.id), [real.id])
    }

    // MARK: - Waiting

    /// A new clip brings a different thought from the last one, and every thought gets its turn
    func testTheNextThoughtIsNeverTheOneJustShown() {
        var generator = SystemRandomNumberGenerator()
        var last: Int?
        var seen = Set<Int>()
        for _ in 0 ..< 2000 {
            let pick = WaitingThoughts.next(after: last, using: &generator)
            XCTAssertTrue(WaitingThoughts.all.indices.contains(pick))
            XCTAssertNotEqual(pick, last, "the same thought twice running")
            seen.insert(pick)
            last = pick
        }
        XCTAssertEqual(seen.count, WaitingThoughts.all.count, "every thought is shown sooner or later")
        XCTAssertEqual(WaitingThoughts.next(after: 3, count: 1, using: &generator), 0, "one thought: that one")
        XCTAssertEqual(WaitingThoughts.all.count, 50, "the owner's 50 tips (7 Dec 2026)")
        XCTAssertEqual(Set(WaitingThoughts.all.map(\.text)).count, 50, "no thought twice in the list")
    }

    /// Golf Tips in Settings: each tip stays 3.5 seconds, then fades into the next (the owner, 7 Dec 2026)
    func testGolfTipsStayThreeAndAHalfSeconds() {
        XCTAssertEqual(GolfTipsView.hold, .seconds(3.5))
        XCTAssertLessThan(GolfTipsView.fade, 1.5, "a gentle fade, not a long dissolve")
    }

    // MARK: - Filming

    func testFilmingSetupNamesTheViewAndTheClub() {
        XCTAssertEqual(PracticeText.setup(faceOn: false, club: .irons), "From Behind · Irons")
        XCTAssertEqual(PracticeText.setup(faceOn: true, club: .driver), "Face On · Driver")
        XCTAssertEqual(PracticeText.setup(faceOn: false, club: nil), "From Behind · Driver", "no club chosen yet: the camera's default")
    }

    func testFilmingSavedLine() {
        XCTAssertEqual(PracticeText.saved(0), "No swings saved yet.")
        XCTAssertEqual(PracticeText.saved(1), "1 swing saved.")
        XCTAssertEqual(PracticeText.saved(4), "4 swings saved.")
    }

    /// A swing just saved is still being analysed and has no tempo: nothing is shown for it
    func testLastTempo_isNilUntilASwingHasOne() {
        XCTAssertNil(PracticeText.lastTempo([]))
        XCTAssertNil(PracticeText.lastTempo([swing(at: date(day: 31, hour: 10, minute: 0))]))
    }

    /// "Last tempo" is the newest swing's. While that one is being analysed the one before stays
    /// up; once it has been analysed and has none, an earlier swing's number is not shown as its.
    func testLastTempo_isNeverAnEarlierSwingsOnceTheNewestIsAnalysed() throws {
        let found = SwingFinder.Swing(
            address: .zero, takeaway: .init(frameIndex: 240, time: 1.0), top: .init(frameIndex: 456, time: 1.9),
            impact: .init(frameIndex: 528, time: 2.2), peakImageSpeed: 5
        )
        let earlier = swing(at: date(day: 31, hour: 10, minute: 0))
        earlier.metrics = try JSONEncoder().encode(
            SwingMetrics(phases: SwingPhases(address: 240, top: 456, impact: 528), totalDuration: 2.6).withSwingTiming(from: found)
        )
        let itsTempo = try XCTUnwrap(PracticeText.lastTempo([earlier]))

        let newest = swing(at: date(day: 31, hour: 10, minute: 5))
        newest.isProcessing = true
        XCTAssertEqual(PracticeText.lastTempo([earlier, newest]), itsTempo, "still being analysed: the last known tempo stays up")

        newest.isProcessing = false
        XCTAssertNil(PracticeText.lastTempo([earlier, newest]), "analysed, and no swing found in it: not the earlier swing's number")
    }

    func testReplayText() {
        XCTAssertEqual(PracticeReplayText.chip(number: 4), "Swing 4 · ½×")
        XCTAssertEqual(PracticeReplayText.saved(number: 4), "Swing 4 saved.")
        XCTAssertEqual(PracticeReplayText.saved(number: nil), "Swing saved.")
    }

    // MARK: - Import cards

    func testImportNote_splitsIntoWhatHappenedAndWhatToDo() throws {
        let plain = try XCTUnwrap(SwingImporter.slowMotionNote(frameRate: 30, libraryBlocked: false))
        let parts = ImportCards.parts(of: plain)
        XCTAssertEqual(parts.main, "Not slow motion (30 fps): the club path works, but timing and the strike are less exact.")
        XCTAssertEqual(parts.tip, "Use Slo-mo in the Camera app.")

        let blocked = try XCTUnwrap(SwingImporter.slowMotionNote(frameRate: 30, libraryBlocked: true))
        let blockedParts = ImportCards.parts(of: blocked)
        XCTAssertEqual(blockedParts.main, "Imported at 30 fps, not in slow motion: Photos access is limited.")
        XCTAssertEqual(blockedParts.tip, "Allow full access in Settings › Apps › Flushed Golf › Photos, then import it again.")

        XCTAssertNil(ImportCards.parts(of: "One sentence.").tip)
    }

    func testImportCardTitle() {
        XCTAssertEqual(ImportCards.title(count: 1), "Importing a Video")
        XCTAssertEqual(ImportCards.title(count: 3), "Importing 3 Videos")
        // A long recording: what the card says while its swings are found and saved
        XCTAssertEqual(ImportText.finding(found: 0), "Looking for swings…")
        XCTAssertEqual(ImportText.finding(found: 4), "Looking for swings… 4 found")
        XCTAssertEqual(ImportCards.stage(.finding(progress: 0.3, found: 4)), "Looking for swings… 4 found")
        XCTAssertEqual(ImportCards.fraction(.finding(progress: 0.3, found: 4)), 0.3)
        XCTAssertEqual(ImportText.swing(3, of: 13), "Swing 3 of 13")
        XCTAssertEqual(ImportText.partly(saved: 12, of: 13), "12 of 13 swings were imported from this video.")
    }

    /// What a recording becomes, by its length and the swings found in it (audit B8: over a minute
    /// with one swing failed as "Video too long")
    func testImportPlan() {
        XCTAssertEqual(SwingImporter.plan(found: 7, length: 200), .eachSwing)
        XCTAssertEqual(SwingImporter.plan(found: 2, length: 30), .eachSwing)
        XCTAssertEqual(SwingImporter.plan(found: 1, length: 75), .onlySwing)
        XCTAssertEqual(SwingImporter.plan(found: 1, length: 60), .whole, "a minute is still analysed whole")
        XCTAssertEqual(SwingImporter.plan(found: 0, length: 34), .whole)
        XCTAssertEqual(SwingImporter.plan(found: nil, length: 34), .whole)
        XCTAssertEqual(SwingImporter.plan(found: 0, length: 75), .nothingToSave)
        XCTAssertEqual(SwingImporter.plan(found: nil, length: 75), .nothingToSave)
    }

    /// An imported clip is dated when it was filmed (audit B7: it was dated when it was imported)
    func testImportIsDatedWhenItWasFilmed() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        let photos = now.addingTimeInterval(-40 * 86400), movie = now.addingTimeInterval(-30 * 86400)
        XCTAssertEqual(SwingImporter.filmedAt(photos: photos, movie: movie, now: now), photos, "Photos' date first")
        XCTAssertEqual(SwingImporter.filmedAt(photos: nil, movie: movie, now: now), movie)
        XCTAssertNil(SwingImporter.filmedAt(photos: nil, movie: nil, now: now), "dated now")
        // No date at all is written as 1904 in a movie; a clock set wrong gives one still to come
        XCTAssertNil(SwingImporter.filmedAt(photos: nil, movie: Date(timeIntervalSince1970: -2_082_844_800), now: now))
        XCTAssertEqual(SwingImporter.filmedAt(photos: now.addingTimeInterval(3600), movie: movie, now: now), movie)
    }

    /// Swings filmed on an earlier day are not at the top of the list: a card says where they are
    func testWhereEarlierSwingsWent() {
        let day = Date(timeIntervalSince1970: 1_790_000_000), later = day.addingTimeInterval(5 * 86400)
        XCTAssertNil(ImportText.filed([]))
        XCTAssertEqual(ImportText.filed([day]), "1 swing is under the day it was filmed, \(SwingText.dayTitle(day)).")
        XCTAssertEqual(ImportText.filed([day, day]), "2 swings are under the day they were filmed, \(SwingText.dayTitle(day)).")
        XCTAssertEqual(
            ImportText.filed([later, day, day]),
            "3 swings are under the days they were filmed, \(SwingText.dayTitle(day)) to \(SwingText.dayTitle(later))."
        )
    }

    /// Layers and Settings › Reading the Lines say the same of the plane lines (they disagreed until
    /// 25 Dec 2026: Layers still told the golfer to swing between them)
    func testLayersNamesTheLinesAsTheGuideDoes() {
        XCTAssertTrue(ReviewLayersSheet.planeDetail.hasPrefix("Dashed: shaft at address. Dotted: shoulders."))
        XCTAssertFalse(ReviewLayersSheet.planeDetail.contains("between"))
    }

    /// Try Again on a failed import: the video goes back in the queue and is loaded again
    func testImporterRetry_putsAFailedVideoBackInTheQueue() async throws {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let importer = SwingImporter()
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).mov")

        func waitForFailure() async throws {
            for _ in 0 ..< 100 {
                if case .failed = importer.jobs.first?.state { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("the import of a missing file did not fail")
        }

        importer.start([.file(missing)], club: .irons, modelContext: container.mainContext)
        try await waitForFailure()
        XCTAssertFalse(importer.isBusy)

        importer.retry(importer.jobs[0])
        XCTAssertEqual(importer.jobs.count, 1, "the same video, not a second one")
        XCTAssertTrue(importer.jobs[0].isActive, "back in the queue")
        try await waitForFailure()

        importer.dismiss(importer.jobs[0])
        XCTAssertTrue(importer.jobs.isEmpty)
    }

    // MARK: - Opening when done

    func testAVideoOnItsOwnOpensWhenDone_aBatchStaysOnSwings() throws {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).mov")

        let one = SwingImporter()
        one.start([.file(missing)], club: .irons, modelContext: container.mainContext)
        XCTAssertEqual(one.jobs.first?.opensWhenDone, true, "one video opens in review when it is done")

        let batch = SwingImporter()
        batch.start([.file(missing), .file(missing)], club: .irons, modelContext: container.mainContext)
        XCTAssertEqual(batch.jobs.map(\.opensWhenDone), [false, false], "a batch stays on Swings")
    }

    /// A video still waiting when the library has gone fails, with its reason. It used to be
    /// picked again at once, for ever, which froze the app (found 19 Nov 2026).
    func testImporterWhoseLibraryHasGoneFailsRatherThanWaitingForEver() async throws {
        let importer = SwingImporter()
        let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).mov")
        do {
            let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            importer.start([.file(missing), .file(missing)], club: .irons, modelContext: container.mainContext)
        }
        for _ in 0 ..< 100 where importer.isBusy {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(importer.isBusy, "every video has been dealt with")
        XCTAssertEqual(importer.jobs.count, 2)
        for job in importer.jobs {
            guard case .failed = job.state else { return XCTFail("\(job.title) is \(job.state), not failed") }
        }
    }

    func testPreviewRoundTrip() throws {
        let preview = SwingPreview(path: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.4)], speeds: [0, 1], tracked: 0.94)
        let data = try JSONEncoder().encode(preview)
        XCTAssertEqual(try JSONDecoder().decode(SwingPreview.self, from: data), preview)
    }
}

// MARK: - The library and the iPhone's own backup

/// Settings tells the golfer their swings are in the iPhone's backup (audit A9, 8 Dec 2026): this
/// keeps that true. These tests run inside the app, on the simulator's real library.
final class LibraryInDeviceBackupTests: XCTestCase {
    func testAFileLeftOutOfTheBackupIsFound() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = folder.appendingPathComponent("kept.mov")
        var leftOut = folder.appendingPathComponent("left-out.mov")
        try Data([1]).write(to: kept)
        try Data([1]).write(to: leftOut)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try leftOut.setResourceValues(values)

        let found = LibraryInDeviceBackup.leftOut(of: [kept, leftOut, folder.appendingPathComponent("missing.mov")])
        XCTAssertEqual(found.map(\.lastPathComponent), ["left-out.mov"])
    }

    func testNothingOfTheLibraryIsLeftOutOfTheBackup() throws {
        let places = LibraryInDeviceBackup.places()
        XCTAssertGreaterThanOrEqual(places.count, 3, "the videos' folder, and the store with its folder in the app group")
        // Every video, but not the recordings that were not kept: those are left out on purpose
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let files = (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        let videos = files.filter { $0.lastPathComponent != NotKeptRecordings.folderName }
        XCTAssertEqual(LibraryInDeviceBackup.leftOut(of: places + videos).map(\.lastPathComponent), [])
    }
}
