import AVFoundation
@testable import FlushedGolf
import FlushedGolfCore
import SwiftUI
import XCTest

/// Club path colouring by relative speed (TrailColorScheme.relativeSpeeds / relativeSpeedColor)
final class ClubPathSpeedTests: XCTestCase {
    func testConstantSpeed_isFullScaleEverywhere() {
        let points = (0 ..< 10).map { CGPoint(x: Double($0) * 0.01, y: 0.5) }
        let speeds = TrailColorScheme.relativeSpeeds(points: points, frames: Array(0 ..< 10), fps: 240, aspect: 1)
        XCTAssertEqual(speeds.count, 10)
        for speed in speeds {
            XCTAssertEqual(speed, 1, accuracy: 1e-9)
        }
    }

    func testAcceleratingPath_risesFromSlowToFast() {
        // Each step twice as long as the last: the club speeding up into impact
        var x = 0.0
        var points: [CGPoint] = []
        for step in 0 ..< 12 {
            points.append(CGPoint(x: x, y: 0.5))
            x += 0.001 * pow(1.5, Double(step))
        }
        let speeds = TrailColorScheme.relativeSpeeds(points: points, frames: Array(0 ..< 12), fps: 240, aspect: 1)
        XCTAssertLessThan(speeds.first ?? 1, 0.2)
        XCTAssertEqual(speeds.last ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(speeds, speeds.sorted(), "Never slows down")
    }

    func testFrameGaps_measureSpeedPerSecondNotPerSample() {
        // Same distance per sample, but the second half skips frames: half the speed
        let points = (0 ..< 20).map { CGPoint(x: Double($0) * 0.01, y: 0.5) }
        let frames = (0 ..< 10).map { $0 } + (0 ..< 10).map { 10 + $0 * 2 }
        let speeds = TrailColorScheme.relativeSpeeds(points: points, frames: frames, fps: 240, aspect: 1)
        XCTAssertGreaterThan(speeds[3], speeds[16] * 1.8)
    }

    func testRealFrameTimes_decideTheSpeed() {
        // Same distance per sample and consecutive frame numbers, but the second half of the frames
        // arrive twice as far apart, as the Camera app's slow motion does now and then
        let points = (0 ..< 20).map { CGPoint(x: Double($0) * 0.01, y: 0.5) }
        var times: [TimeInterval] = []
        var now = 0.0
        for index in 0 ..< 20 {
            times.append(now)
            now += index < 10 ? 1.0 / 240 : 2.0 / 240
        }
        let speeds = TrailColorScheme.relativeSpeeds(points: points, times: times, aspect: 1)
        XCTAssertGreaterThan(speeds[3], speeds[16] * 1.8)
        XCTAssertEqual(
            TrailColorScheme.relativeSpeeds(points: points, times: [0, 1], aspect: 1),
            Array(repeating: 0, count: 20),
            "Mismatched times are rejected"
        )
    }

    func testAspect_scalesHorizontalMovement() {
        // On a 9:16 video a horizontal step covers fewer pixels than the same vertical step
        let horizontal = (0 ..< 6).map { CGPoint(x: Double($0) * 0.02, y: 0.5) }
        let vertical = (0 ..< 6).map { CGPoint(x: 0.5, y: 0.1 + Double($0) * 0.02) }
        let mixed = horizontal + vertical.map { CGPoint(x: $0.x + 0.1, y: $0.y) }
        let speeds = TrailColorScheme.relativeSpeeds(points: mixed, frames: Array(0 ..< 12), fps: 240, aspect: 9.0 / 16.0)
        XCTAssertLessThan(speeds[2], speeds[9], "Horizontal stretch is slower in video space")
    }

    /// Across a gap (the head at the picture's border, or not found) how far it went is not
    /// known, so neither is its speed: the point after takes the speed of the stretch it begins
    func testAGap_takesTheSpeedOfTheStretchItBegins() {
        // Slow for five points, a jump of half the picture across a gap, then fast
        var points = (0 ..< 5).map { CGPoint(x: 0.1 + 0.001 * Double($0), y: 0.5) }
        points += (0 ..< 5).map { CGPoint(x: 0.6 + 0.02 * Double($0), y: 0.5) }
        let frames = Array(0 ..< 10)
        var afterGap = [Bool](repeating: false, count: 10)
        afterGap[5] = true
        let joined = TrailColorScheme.relativeSpeeds(points: points, frames: frames, fps: 240, aspect: 1)
        let parted = TrailColorScheme.relativeSpeeds(points: points, frames: frames, fps: 240, aspect: 1, afterGap: afterGap)
        XCTAssertEqual(joined.max() ?? 0, 1, accuracy: 1e-9)
        XCTAssertLessThan(joined[9], 0.2, "joined, the jump is the fastest thing by far and the real speeds are washed out")
        XCTAssertEqual(parted[9], 1, accuracy: 1e-9, "parted, the fast stretch is the fastest")
        XCTAssertGreaterThan(parted[5], 0.5, "the point after the gap is nearer its own stretch's speed than the slow one before")
        XCTAssertLessThan(parted[1], 0.2)
    }

    func testDegenerateInput() {
        XCTAssertEqual(TrailColorScheme.relativeSpeeds(points: [], frames: [], fps: 240, aspect: 1), [])
        XCTAssertEqual(TrailColorScheme.relativeSpeeds(points: [.zero], frames: [0], fps: 240, aspect: 1), [0])
        let still = Array(repeating: CGPoint(x: 0.5, y: 0.5), count: 5)
        XCTAssertEqual(TrailColorScheme.relativeSpeeds(points: still, frames: Array(0 ..< 5), fps: 240, aspect: 1), [0, 0, 0, 0, 0])
        XCTAssertEqual(
            TrailColorScheme.relativeSpeeds(points: [.zero, CGPoint(x: 1, y: 1)], frames: [0], fps: 240, aspect: 1),
            [0, 0],
            "Mismatched frames are rejected"
        )
    }

    func testSpeedColour_endsAndSteps() {
        XCTAssertEqual(TrailColorScheme.relativeSpeedColor(0), TrailColorScheme.relativeSpeedColor(-1))
        XCTAssertEqual(TrailColorScheme.relativeSpeedColor(1), TrailColorScheme.relativeSpeedColor(5))
        XCTAssertEqual(TrailColorScheme.relativeSpeedColor(0.52), TrailColorScheme.relativeSpeedColor(0.48), "Same step")
        XCTAssertNotEqual(TrailColorScheme.relativeSpeedColor(0), TrailColorScheme.relativeSpeedColor(1))
        XCTAssertEqual(TrailColorScheme.relativeSpeedColor(.nan), TrailColorScheme.relativeSpeedColor(0))
    }

    // MARK: - Path timing

    func testPresentationTime_usesAnalysedFramesAndFillsBetween() {
        // Frames 0, 8, 16 analysed; the gap from 8 to 16 took twice as long as the one before
        let analysed: [(frameIndex: Int, time: TimeInterval)] = [(0, 1.0), (8, 1.1), (16, 1.3)]
        let time = { VideoPlayerViewModel.presentationTime(forFrame: $0, analysed: analysed, fps: 80) }
        XCTAssertEqual(time(8), 1.1, accuracy: 1e-9)
        XCTAssertEqual(time(4), 1.05, accuracy: 1e-9)
        XCTAssertEqual(time(12), 1.2, accuracy: 1e-9)
        XCTAssertEqual(time(16), 1.3, accuracy: 1e-9)
        XCTAssertEqual(time(20), 1.35, accuracy: 1e-9, "Past the last analysed frame: nominal frame time")
        XCTAssertEqual(
            VideoPlayerViewModel.presentationTime(forFrame: 24, analysed: [], fps: 240), 0.1, accuracy: 1e-9,
            "Nothing analysed: frame number over frame rate"
        )
    }

    func testPathIsRevealedByTime_notByFrameNumber() {
        func point(frame: Int, time: TimeInterval?) -> VideoPlayerViewModel.ProcessedTrailPoint {
            VideoPlayerViewModel.ProcessedTrailPoint(
                point: .zero, frameIndex: frame, color: .white, time: time, source: .yolo, confidence: 1
            )
        }
        // A frame at 17.80 s. Time times frame rate would call 17.75 s frame 4260 on a 240 fps
        // clip whose real frames run behind, and would already show frame 4255's point.
        let late = point(frame: 4255, time: 17.80)
        XCTAssertFalse(ClubTrailOverlayView.isRevealed(late, currentFrame: 4260, currentTime: 17.75))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(late, currentFrame: 4260, currentTime: 17.80))
        // Paused, the path ends on the frame on screen; playing, it runs two frames ahead
        XCTAssertFalse(ClubTrailOverlayView.isRevealed(late, currentFrame: 0, currentTime: 17.795))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(late, currentFrame: 0, currentTime: 17.795, isPlaying: true))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(late, currentFrame: 0, currentTime: 17.7995), "Rounding slack")
        // Without a time on either side the frame number decides, as before
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(late, currentFrame: 4260, currentTime: nil))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(point(frame: 8, time: nil), currentFrame: 8, currentTime: 0))
        XCTAssertFalse(ClubTrailOverlayView.isRevealed(point(frame: 9, time: nil), currentFrame: 8, currentTime: 0))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(point(frame: 10, time: nil), currentFrame: 8, currentTime: 0, isPlaying: true))
        XCTAssertFalse(ClubTrailOverlayView.isRevealed(point(frame: 11, time: nil), currentFrame: 8, currentTime: 0, isPlaying: true))
        XCTAssertTrue(ClubTrailOverlayView.isRevealed(late, currentFrame: 4260, currentTime: .nan))
    }
}

// MARK: - Player frame counter and filmstrip labels

final class PlayerFrameCounterTests: XCTestCase {
    /// Analysed frames 0, 1, 2 then a jump to 10 (sparse stretch), with one long gap
    private let frames: [(index: Int, time: TimeInterval)] = [(0, 1.000), (1, 1.004), (2, 1.012), (10, 1.052)]

    private func number(at time: TimeInterval) -> Int? {
        VideoPlayerViewModel.frameNumber(
            atTime: time, count: frames.count, frameIndex: { self.frames[$0].index }, time: { self.frames[$0].time }, fps: 200
        )
    }

    func testFrameCounterFollowsTheAnalysedFrames() {
        XCTAssertEqual(number(at: 1.000), 0)
        XCTAssertEqual(number(at: 1.004), 1, "a frame's own time is that frame")
        XCTAssertEqual(number(at: 1.008), 1, "still on screen until the next frame's time")
        XCTAssertEqual(number(at: 1.012), 2)
        XCTAssertEqual(number(at: 1.032), 6, "between sparse frames it counts on in proportion")
        XCTAssertEqual(number(at: 1.051), 9, "and never reaches the next analysed frame early")
        XCTAssertEqual(number(at: 1.052), 10)
        XCTAssertEqual(number(at: 1.062), 12, "past the last analysed frame: nominal frame time")
        XCTAssertEqual(number(at: 0.990), 0, "before the first: never negative")
        XCTAssertNil(number(at: .nan))
        XCTAssertNil(VideoPlayerViewModel.frameNumber(atTime: 1, count: 0, frameIndex: { $0 }, time: { _ in 0 }, fps: 240))
    }

    func testFilmstripLabelsDoNotOverlap() {
        // ADDRESS, TOP, IMPACT within a dozen points of each other, as on a 25 s clip
        let widths = ["ADDRESS", "TOP", "IMPACT"].map(StudioTimeline.labelWidth)
        let centres = StudioTimeline.labelCentres(wanted: [211, 222, 225], widths: widths, in: 370)
        for index in 1 ..< centres.count {
            XCTAssertGreaterThanOrEqual(
                centres[index] - centres[index - 1], (widths[index] + widths[index - 1]) / 2 - 0.001, "labels \(index - 1) and \(index)"
            )
        }
        XCTAssertEqual(centres.reduce(0, +) / 3, (211 + 222 + 225) / 3, accuracy: 0.5, "the group stays centred on the marks")

        // Far apart: each stays over its mark
        XCTAssertEqual(StudioTimeline.labelCentres(wanted: [60, 180, 300], widths: widths, in: 370), [60, 180, 300])
        // At the right-hand end the row is kept inside the strip
        let atEnd = StudioTimeline.labelCentres(wanted: [350, 360, 365], widths: widths, in: 370)
        XCTAssertLessThanOrEqual(atEnd[2] + widths[2] / 2, 370.001)
        XCTAssertGreaterThanOrEqual(atEnd[0] - widths[0] / 2, -0.001)
        XCTAssertEqual(StudioTimeline.labelCentres(wanted: [], widths: [], in: 370), [])

        // Near both ends at once (TAKEAWAY close to the left, FINISH close to the right, TOP and
        // IMPACT crowded): the row stays inside the strip at both ends. Shifting the whole row
        // let the left end push FINISH out past the right (seen on the simulator, 18 Nov 2026).
        let four = ["TAKEAWAY", "TOP", "IMPACT", "FINISH"].map(StudioTimeline.labelWidth)
        let both = StudioTimeline.labelCentres(wanted: [20, 190, 226, 350], widths: four, in: 370)
        XCTAssertGreaterThanOrEqual(both[0] - four[0] / 2, -0.001, "TAKEAWAY inside the left end")
        XCTAssertLessThanOrEqual(both[3] + four[3] / 2, 370.001, "FINISH inside the right end")
        for index in 1 ..< both.count {
            XCTAssertGreaterThanOrEqual(both[index] - both[index - 1], (four[index] + four[index - 1]) / 2 - 0.001)
        }
    }
}

// MARK: - Export path timing

final class ExportPathTimingTests: XCTestCase {
    func testExportedPathEndsOnTheFrameBeingDrawn() {
        func point(frame: Int, time: TimeInterval?) -> VideoOverlayCompositor.TrailPointExport {
            VideoOverlayCompositor.TrailPointExport(
                frameIndex: frame, point: .zero, color: CGColor(gray: 1, alpha: 1), time: time
            )
        }
        // By time when the point has one: shown at its own frame, not two frames early
        let timed = point(frame: 3160, time: 15.015)
        XCTAssertFalse(VideoOverlayCompositor.isRevealed(timed, currentFrameIndex: 9999, currentTime: 15.006))
        XCTAssertTrue(VideoOverlayCompositor.isRevealed(timed, currentFrameIndex: 0, currentTime: 15.015))
        XCTAssertTrue(VideoOverlayCompositor.isRevealed(timed, currentFrameIndex: 0, currentTime: 15.0145), "Rounding slack")
        // By frame number otherwise, with no lead
        let untimed = point(frame: 100, time: nil)
        XCTAssertFalse(VideoOverlayCompositor.isRevealed(untimed, currentFrameIndex: 99, currentTime: 0))
        XCTAssertTrue(VideoOverlayCompositor.isRevealed(untimed, currentFrameIndex: 100, currentTime: 0))
    }
}

// MARK: - Export audit

/// Not a pass/fail test. With `EXPORT_AUDIT_VIDEO` (a clip), `EXPORT_AUDIT_REPORT` (its
/// `PipelineDiagnostics --json` report) and `EXPORT_AUDIT_OUT` (where to put the result) set, it runs
/// the share export on the clip and copies the exported movie there, so its frames can be looked
/// at. Pass them to the simulator as `TEST_RUNNER_EXPORT_AUDIT_VIDEO=…` and so on. Does nothing
/// otherwise.
final class ExportAuditTests: XCTestCase {
    @MainActor
    func testExportAClipForInspection() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let video = environment["EXPORT_AUDIT_VIDEO"],
              let report = environment["EXPORT_AUDIT_REPORT"],
              let out = environment["EXPORT_AUDIT_OUT"]
        else { throw XCTSkip("EXPORT_AUDIT_* not set") }

        let result = try JSONDecoder().decode(
            SwingAnalysisResult.self, from: Data(contentsOf: URL(fileURLWithPath: report))
        )
        var config = SwingExportService.ExportConfig.default
        config.quality = .medium
        // `EXPORT_AUDIT_PLANE=1`: with the plane lines from behind, as the review shows them
        config.includePlaneLines = environment["EXPORT_AUDIT_PLANE"] == "1"
        // `EXPORT_AUDIT_STROBE=1`: with the Strobe Effect's heads, made as the review makes them
        if environment["EXPORT_AUDIT_STROBE"] == "1" {
            let source = URL(fileURLWithPath: video)
            let track = try await AVURLAsset(url: source).loadTracks(withMediaType: .video).first
            let frameRate = try await Double(track?.load(.nominalFrameRate) ?? 0)
            config.strobe = await ReviewStrobe().prepare(videoURL: source, frameRate: frameRate, analysis: result)
            print("EXPORT_AUDIT_STROBE_HEADS \(config.strobe?.sprites.count ?? -1)")
            XCTAssertNotNil(config.strobe, "the heads were made")
        }
        let started = Date.now
        defer { print("EXPORT_AUDIT_SECONDS \(String(format: "%.2f", Date.now.timeIntervalSince(started)))") }
        let exported = try await SwingExportService().exportVideo(
            sourceURL: URL(fileURLWithPath: video), analysisResult: result, config: config
        )
        let destination = URL(fileURLWithPath: out)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: exported, to: destination)
    }
}

// MARK: - Drawn path audit

/// Not a pass/fail test. Tracking is judged by the whole path as the app draws it on the owner's
/// own clips, never by counts of points (the owner, 22 Nov 2026): this draws them.
///
/// With `DRAWN_PATHS_IN` (folders of the `<name>_trajectory.json` paths that `PipelineDiagnostics`
/// keeps, each beside its `<name>.txt` report; several folders joined by ":") and
/// `DRAWN_PATHS_OUT` (a folder for the pictures) set, it draws each swing's club path the way the
/// player does (`ClubInFrame.leaving`, `VideoPlayerViewModel.trailPoints`, `ClubTrailOverlayView`)
/// over `<out>/frames/<name>.jpg` when that picture exists, and writes `<out>/<name>.png` and
/// `<out>/drawn.txt`, a line for each swing. `DRAWN_PATHS_ONLY` (names joined by ",") limits it.
/// Pass them to the simulator as `TEST_RUNNER_DRAWN_PATHS_IN=…` and so on. Does nothing otherwise.
final class DrawnPathAuditTests: XCTestCase {
    private struct Trajectory: Decodable {
        struct Point: Decodable {
            let frameIndex: Int
            let x: CGFloat
            let y: CGFloat
            let time: Double
            let source: String?
            let confidence: Float?
            let club: [CGFloat]?
        }

        let points: [Point]
    }

    @MainActor
    func testDrawTheAnalysedSwingsPaths() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folders = environment["DRAWN_PATHS_IN"], let out = environment["DRAWN_PATHS_OUT"]
        else { throw XCTSkip("DRAWN_PATHS_* not set") }
        let only = environment["DRAWN_PATHS_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let outFolder = URL(fileURLWithPath: out)
        try FileManager.default.createDirectory(at: outFolder, withIntermediateDirectories: true)

        var lines: [String] = []
        for folder in folders.split(separator: ":").map({ URL(fileURLWithPath: String($0)) }) {
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasSuffix("_trajectory.json") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in files {
                let name = file.lastPathComponent.replacingOccurrences(of: "_trajectory.json", with: "")
                if let only, !only.contains(name) { continue }
                lines.append(try draw(name, file: file, into: outFolder))
            }
        }
        try lines.joined(separator: "\n").write(to: outFolder.appendingPathComponent("drawn.txt"), atomically: true, encoding: .utf8)
    }

    /// The same for whole analyses: with `DRAWN_PATHS_ANALYSES` (reports of `PipelineDiagnostics
    /// --json`, joined by ":") and `DRAWN_PATHS_OUT` set, writes `<out>/said.txt`: for each swing
    /// its row on Swings, and every sentence its own screen would show, measured the way the
    /// screen measures it. `DRAWN_PATHS_LEFT_HANDED=1` for a left-handed golfer.
    func testSayWhatTheAppSaysOfAnAnalysis() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let reports = environment["DRAWN_PATHS_ANALYSES"], let out = environment["DRAWN_PATHS_OUT"]
        else { throw XCTSkip("DRAWN_PATHS_ANALYSES not set") }
        let leftHanded = environment["DRAWN_PATHS_LEFT_HANDED"] == "1"
        let said = try reports.split(separator: ":").map { try whatIsSaid(of: URL(fileURLWithPath: String($0)), leftHanded: leftHanded) }
        try said.joined(separator: "\n\n").write(to: URL(fileURLWithPath: out).appendingPathComponent("said.txt"), atomically: true, encoding: .utf8)
    }

    private func whatIsSaid(of report: URL, leftHanded: Bool) throws -> String {
        let data = try Data(contentsOf: report)
        let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: data)
        let frames = result.frames.values.sorted { $0.frameIndex < $1.frameIndex }
        let fps = frames.first?.frameRate ?? 240
        let aspect: CGFloat = 9.0 / 16.0
        let preview = SwingPreview.build(analysisCache: data, clubs: nil, fps: fps, aspect: aspect, isLeftHanded: leftHanded)
        var lines = [report.deletingPathExtension().lastPathComponent]
        lines.append("  row: \(preview.finding ?? "(nothing)") / \(preview.action ?? "(nothing)")")
        lines.append("  path: \(preview.path.count) points, \(preview.gaps?.count ?? 0) gaps")
        guard let swing = result.clubSwing else { return lines.joined(separator: "\n") }

        let clubs = frames.compactMap(\.club)
        let leaving = ClubInFrame.leaving(during: swing, clubs: clubs)
        let detections = clubs.compactMap { club in
            club.clubHead.map {
                ClubTrailProcessor.RawDetection(frameIndex: club.frameIndex, point: $0.center, source: club.source, confidence: $0.confidence)
            }
        }
        let trail = leaving?.hasPath == false ? [] : ClubTrailProcessor.buildTrail(
            from: detections, takeawayFrame: swing.takeaway.frameIndex, impactFrame: swing.impact.frameIndex, fps: fps
        )
        guard let observed = SwingPreview.observations(
            swing: swing, frames: frames, trail: trail.map { ($0.frameIndex, $0.point, $0.afterGap, $0.isInterpolated ? nil : $0.source.isSeen) }, view: result.cameraView,
            fps: fps, aspect: aspect, isLeftHanded: leftHanded, leaving: leaving
        ) else { return lines.joined(separator: "\n") }
        lines += SwingCoaching.facts(observed).map { "  measured: \($0)" }
        // What each check from behind had to go on: seen+filled in (8 Dec 2026)
        func count(_ count: SwingObservations.SeenCount?) -> String { count.map { "\($0.seen)+\($0.filled)" } ?? "-" }
        let counted = observed.counted
        let between = frames.count { $0.timestamp >= swing.top.time && $0.timestamp <= swing.impact.time }
        lines.append(
            "  counted: view \(result.cameraView?.rawValue ?? "-") fps \(Int(fps.rounded())) frames \(between) down \(count(counted.down)) "
                + "trackBack \(count(counted.trackBack)) trackDown \(count(counted.trackDown)) plane \(count(counted.plane)) "
                + "outOfSight \(counted.planeOutOfSight.map { $0 ? "yes" : "no" } ?? "-") "
                + "track \(observed.pathMissing?.rawValue ?? "made") planeCheck \(observed.planeMissing?.rawValue ?? "made")"
        )
        lines += [SwingCoaching.tempoNote(observed), SwingCoaching.missingNote(observed), SwingCoaching.edgeNote(observed)]
            .compactMap(\.self).map { "  note: \($0)" }
        let written = SwingCoaching.written(for: observed)
        lines.append("  \(written.focus.rawValue): \(written.cue) \(written.cause)")
        return lines.joined(separator: "\n")
    }

    /// The swing the run found, from its report: "takeaway f82, top f226, impact f270"
    private func swing(in report: String, points: [Trajectory.Point], fps: Double) -> SwingFinder.Swing? {
        guard let found = report.firstMatch(of: /takeaway f(\d+), top f(\d+), impact f(\d+)/),
              let takeaway = Int(found.1), let top = Int(found.2), let impact = Int(found.3), let first = points.first
        else { return nil }
        func moment(_ frame: Int) -> SwingFinder.Moment {
            .init(frameIndex: frame, time: points.first { $0.frameIndex >= frame }?.time ?? Double(frame) / fps)
        }
        let rest = points.last { $0.frameIndex <= takeaway } ?? first
        return SwingFinder.Swing(
            address: CGPoint(x: rest.x, y: rest.y), takeaway: moment(takeaway), top: moment(top), impact: moment(impact),
            peakImageSpeed: 0, addressHands: nil
        )
    }

    /// The club as the analysis stores it on each frame: its head and, for the detector's own,
    /// the box round the whole club
    private func clubs(from points: [Trajectory.Point]) -> [ClubDetection] {
        points.map { point in
            var components = [ClubComponent(
                type: .clubHead, boundingBox: CGRect(x: point.x - 0.01, y: point.y - 0.01, width: 0.02, height: 0.02),
                mask: nil, confidence: point.confidence ?? 1
            )]
            if let box = point.club, box.count == 4 {
                let whole = CGRect(x: box[0], y: box[1], width: box[2], height: box[3])
                components.append(ClubComponent(type: .whole, boundingBox: whole, mask: nil, confidence: 1))
            }
            return ClubDetection(
                frameIndex: point.frameIndex, timestamp: point.time, components: components,
                source: point.source.flatMap(ClubDetectionSource.init(rawValue:)) ?? .yolo
            )
        }
    }

    @MainActor
    private func draw(_ name: String, file: URL, into outFolder: URL) throws -> String {
        let points = try JSONDecoder().decode(Trajectory.self, from: Data(contentsOf: file)).points.sorted { $0.frameIndex < $1.frameIndex }
        let report = (try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent(name + ".txt"), encoding: .utf8)) ?? ""
        let shown = report.firstMatch(of: /(\d+)x(\d+) display|display (\d+)x(\d+)/).flatMap { match -> CGSize? in
            guard let width = Double(match.1 ?? match.3 ?? ""), let height = Double(match.2 ?? match.4 ?? ""), height > 0 else { return nil }
            return CGSize(width: width, height: height)
        } ?? CGSize(width: 1080, height: 1920)
        guard let first = points.first, let last = points.last, last.time > first.time else { return "\(name): too little of a path" }
        let fps = Double(last.frameIndex - first.frameIndex) / (last.time - first.time)
        let swing = swing(in: report, points: points, fps: fps)

        // As `VideoPlayerViewModel.updateTrailCache` does it
        let stored = clubs(from: points)
        let leaving = ClubInFrame.leaving(during: swing, clubs: stored)
        let detections = stored.compactMap { club -> ClubTrailProcessor.RawDetection? in
            guard let head = club.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(frameIndex: club.frameIndex, point: head.center, source: club.source, confidence: head.confidence)
        }
        let trail = leaving?.hasPath == false ? [] : VideoPlayerViewModel.trailPoints(
            detections: detections,
            takeawayFrame: swing?.takeaway.frameIndex,
            impactFrame: swing?.impact.frameIndex,
            analysed: points.map { (frameIndex: $0.frameIndex, time: $0.time) },
            fps: fps,
            aspect: shown.width / shown.height,
            color: { _ in .white }
        )

        // A phone's width in points, at a phone's three pixels to the point
        let size = CGSize(width: 360, height: 360 * shown.height / shown.width)
        let frame = UIImage(contentsOfFile: outFolder.appendingPathComponent("frames/\(name).jpg").path)
        let picture = ZStack {
            if let frame {
                Image(uiImage: frame).resizable().frame(width: size.width, height: size.height)
            } else {
                Color.black
            }
            // As `ReviewScreen` shows it, with the whole swing played
            ClubTrailOverlayView(
                fullSmoothedTrail: trail, currentFrame: 10_000_000, videoSize: shown,
                videoRect: CGRect(origin: .zero, size: size), isVisible: true,
                fadeAfter: swing?.impact.time, colorBySpeed: true
            )
        }
        .frame(width: size.width, height: size.height)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage, "\(name): not drawn")
        try XCTUnwrap(image.pngData()).write(to: outFolder.appendingPathComponent(name + ".png"))

        let said: String = switch leaving {
        case let .cutOff(sides): "cut off \(sides.first?.place ?? ""), no path"
        case let .toTheEdge(sides): "to the edge \(sides.first?.place ?? "") and back"
        case nil: "stayed in the picture"
        }
        let gaps = trail.dropFirst().filter(\.afterGap).compactMap(\.time).map { String(format: "%.2f s", $0) }
        return "\(name): \(swing == nil ? "no swing found, " : "")\(said); \(trail.count) points"
            + (gaps.isEmpty ? "" : "; the path starts again at \(gaps.joined(separator: ", "))")
    }
}

// MARK: - SwingOnlyTimelineTests

/// The player opens on the found swing: its timeline covers the swing's review window, playback
/// stays inside it, and the swing's club can be read from and written to the saved swing.
final class SwingOnlyTimelineTests: XCTestCase {
    /// IMG_0068's window: takeaway 14.06 s, impact 15.06 s
    private let window: ClosedRange<TimeInterval> = 13.56 ... 16.06

    func testAMomentIsPlacedAcrossTheWindowNotTheClip() throws {
        let impact = try XCTUnwrap(VideoPlayerViewModel.fraction(of: 15.06, in: window))
        let top = try XCTUnwrap(VideoPlayerViewModel.fraction(of: 14.84, in: window))
        XCTAssertEqual(impact, 0.6, accuracy: 1e-9)
        // On a 370 pt strip the downswing is now 32 pt wide; across the 24.7 s clip it was 3
        XCTAssertGreaterThan((impact - top) * 370, 30)
        XCTAssertLessThan((15.06 - 14.84) / 24.7 * 370, 4)
    }

    func testAMomentOutsideTheWindowHasNoPlace() {
        XCTAssertNil(VideoPlayerViewModel.fraction(of: 2.0, in: window))
        XCTAssertNil(VideoPlayerViewModel.fraction(of: 16.07, in: window))
        XCTAssertEqual(VideoPlayerViewModel.fraction(of: 13.56, in: window), 0)
        XCTAssertEqual(VideoPlayerViewModel.fraction(of: 16.06, in: window), 1)
        XCTAssertNil(VideoPlayerViewModel.fraction(of: 1, in: 1 ... 1), "an empty range has no places")
    }

    func testPlaybackIsInsideUpToButNotAtTheEnd() {
        XCTAssertTrue(PlaybackController.isInside(13.56, window))
        XCTAssertTrue(PlaybackController.isInside(13.55, window), "a seek lands within a frame of its aim")
        XCTAssertTrue(PlaybackController.isInside(16.05, window))
        XCTAssertFalse(PlaybackController.isInside(16.06, window), "at the end: Play starts the swing again")
        XCTAssertFalse(PlaybackController.isInside(0, window), "the clip's first frame is not the swing")
    }

    @MainActor
    func testClubIsReadAndWrittenAsACategory() {
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString).mov"), frameRate: 240, duration: 3)
        XCTAssertNil(swing.clubCategory)
        swing.clubCategory = .irons
        XCTAssertEqual(swing.club, "Irons")
        swing.club = "Driver (1W - 3W)"
        XCTAssertEqual(swing.clubCategory, .driver, "an older swing's full club name")
        swing.club = "7 Iron"
        XCTAssertEqual(swing.clubCategory, .irons)
    }

    func testPathAfterImpact_isDrawnFainter() {
        func point(time: TimeInterval?) -> VideoPlayerViewModel.ProcessedTrailPoint {
            VideoPlayerViewModel.ProcessedTrailPoint(point: .zero, frameIndex: 0, color: .white, time: time, source: .yolo, confidence: 1)
        }
        func overlay(fadeAfter: TimeInterval?) -> ClubTrailOverlayView {
            ClubTrailOverlayView(
                fullSmoothedTrail: [], currentFrame: 0, videoSize: CGSize(width: 1080, height: 1920),
                videoRect: CGRect(x: 0, y: 0, width: 300, height: 533), isVisible: true, fadeAfter: fadeAfter
            )
        }
        let faded = overlay(fadeAfter: 2.2)
        XCTAssertFalse(faded.isFaded(point(time: 2.1)), "The way down is at full strength")
        XCTAssertFalse(faded.isFaded(point(time: 2.2)), "So is the point at impact")
        XCTAssertTrue(faded.isFaded(point(time: 2.3)), "The follow-through is fainter")
        // A point with no time, or a swing with no found impact: nothing is faded
        XCTAssertFalse(faded.isFaded(point(time: nil)))
        XCTAssertFalse(overlay(fadeAfter: nil).isFaded(point(time: 2.3)))
        XCTAssertLessThan(faded.fadedOpacity, 0.25)
    }

    /// The line stops at a gap and starts again: a point's curve bends only towards points it
    /// is joined to
    func testThePathIsPartedAtAGap() {
        let stretches = ClubTrailOverlayView.stretches(afterGap: [false, false, false, true, false, true, false])
        XCTAssertEqual(stretches.first, [0, 0, 0, 3, 3, 5, 5])
        XCTAssertEqual(stretches.last, [2, 2, 2, 4, 4, 6, 6])
        // A path's first point starts it, whatever came before the part of it that is shown
        XCTAssertEqual(ClubTrailOverlayView.stretches(afterGap: [true, false]).first, [0, 0])
        XCTAssertEqual(ClubTrailOverlayView.stretches(afterGap: [false, false, false]).last, [2, 2, 2])
        XCTAssertTrue(ClubTrailOverlayView.stretches(afterGap: []).first.isEmpty)
    }

    func testPathIsACurveThroughItsPoints() {
        // Four points round a corner: the curve leaves the second towards the third and arrives
        // from the second's side, bending the way the points turn
        let controls = ClubTrailOverlayView.curveControls(
            before: CGPoint(x: 0, y: 0), from: CGPoint(x: 60, y: 0), to: CGPoint(x: 120, y: 60), after: CGPoint(x: 120, y: 120)
        )
        XCTAssertGreaterThan(controls.first.x, 60)
        XCTAssertGreaterThan(controls.first.y, 0, "leans the way the path is turning")
        XCTAssertLessThan(controls.second.y, 60)
        // Points in a straight line give a straight line
        let straight = ClubTrailOverlayView.curveControls(
            before: CGPoint(x: 0, y: 0), from: CGPoint(x: 30, y: 0), to: CGPoint(x: 60, y: 0), after: CGPoint(x: 90, y: 0)
        )
        XCTAssertEqual(straight.first.y, 0, accuracy: 1e-9)
        XCTAssertEqual(straight.second.y, 0, accuracy: 1e-9)
        // A far-off neighbour cannot pull the curve into a loop: handles stay within a third of the stretch
        let uneven = ClubTrailOverlayView.curveControls(
            before: CGPoint(x: -900, y: 0), from: CGPoint(x: 0, y: 0), to: CGPoint(x: 30, y: 0), after: CGPoint(x: 30, y: 900)
        )
        XCTAssertLessThanOrEqual(hypot(uneven.first.x, uneven.first.y), 10 + 1e-9)
        XCTAssertLessThanOrEqual(hypot(uneven.second.x - 30, uneven.second.y), 10 + 1e-9)
    }

    func testStrikeCloseUp_cutOutAndCaptions() {
        // A square a quarter of the shorter side, centred on the ball
        let rect = StrikeSequence.cropRect(ball: CGPoint(x: 0.5, y: 0.5), in: CGSize(width: 1080, height: 1920))
        XCTAssertEqual(rect.width, 259, accuracy: 1)
        XCTAssertEqual(rect.width, rect.height)
        XCTAssertEqual(rect.midX, 540, accuracy: 1)
        XCTAssertEqual(rect.midY, 960, accuracy: 1)
        // A ball near the edge: the square stays inside the picture
        let corner = StrikeSequence.cropRect(ball: CGPoint(x: 0.98, y: 0.99), in: CGSize(width: 1080, height: 1920))
        XCTAssertLessThanOrEqual(corner.maxX, 1080)
        XCTAssertLessThanOrEqual(corner.maxY, 1920)
        // Frame 0 is the one nearest impact
        XCTAssertEqual(StrikeSequence.nearest(to: 2.003, in: [1.992, 1.996, 2.0, 2.004, 2.008]), 3)
        XCTAssertNil(StrikeSequence.nearest(to: 2, in: []))
        XCTAssertEqual(StrikeSequenceView.caption(offset: 0, time: 2, impactFrameTime: 2), "Impact")
        XCTAssertEqual(StrikeSequenceView.caption(offset: 3, time: 2.0125, impactFrameTime: 2), "3 frames after · 13 ms")
        XCTAssertEqual(StrikeSequenceView.caption(offset: -1, time: 1.9958, impactFrameTime: 2), "1 frame before · 4 ms")
    }
}

// MARK: - FramingCheckTests

/// The camera screen's framing check (`FramingCheck`): judged from where the golfer's head and
/// feet are in the picture
final class FramingCheckTests: XCTestCase {
    /// Before a session the framing is said aloud (25 Dec 2026): once it has held for two seconds,
    /// each answer once, and again only after the golfer has been out of the picture
    func testTheFramingIsSaidOnceItHolds() {
        var teller = FramingTeller()
        func said(_ checks: [FramingCheck]) -> [FramingCheck] { checks.compactMap { teller.look($0) } }
        func hold(_ check: FramingCheck, _ looks: Int = 20) -> [FramingCheck] { Array(repeating: check, count: looks) }

        XCTAssertEqual(said(hold(.noGolfer)), [], "nobody there: nothing to say")
        XCTAssertEqual(said([.tooFar, .tooFar, .tooFar, .tooClose, .tooClose, .tooClose]), [], "walking in: nothing holds")
        XCTAssertEqual(said(hold(.tooClose)), [.tooClose], "once, however long they stand there")
        // A look that finds nobody neither helps nor breaks it
        XCTAssertEqual(said([.good, .noGolfer, .good, .noGolfer, .good, .good]), [.good])
        // At the edge between two answers it does not go on and on
        XCTAssertEqual(said(hold(.tooClose) + hold(.good) + hold(.tooClose)), [])
        // The phone is moved: they are out of the picture, then stand to it again
        XCTAssertEqual(said(hold(.noGolfer, FramingTeller.gone) + hold(.tooClose)), [.tooClose], "the new place is judged aloud too")

        XCTAssertNil(FramingCheck.noGolfer.spoken)
        XCTAssertNil(FramingCheck.tooFar.spoken, "a body that small is most likely somebody else: the chip only")
        for check in [FramingCheck.cutOff, .tooClose, .good] {
            let words = check.spoken?.split(separator: " ").count ?? 99
            XCTAssertLessThanOrEqual(words, 11, "one short line")
        }
    }

    /// Why no swing was found never says to film closer: the phone may already be too close, and
    /// nothing here can tell
    @MainActor
    func testNoSwingFoundNeverSaysToFilmCloser() {
        let misses: [SwingFinder.Miss?] = [.clubNotFollowed, .noFastMotion, .noAddress, .noBackswing, .noImpact, .tooQuick, nil]
        for miss in misses {
            let words = AnalysisCacheManager.notice(swing: nil, miss: miss, error: nil) ?? ""
            XCTAssertFalse(words.isEmpty)
            XCTAssertFalse(words.lowercased().contains("closer"), words)
        }
    }

    func testGolferAThirdOfThePictureFromBehindIsGood() {
        XCTAssertEqual(FramingCheck.judge(head: 0.40, feet: 0.75, faceOn: false), .good)
        XCTAssertTrue(FramingCheck.good.isOK)
    }

    func testTheSameGolferFaceOnIsTooClose() {
        // Face on the swing is nearly twice as wide as the golfer is tall
        XCTAssertEqual(FramingCheck.judge(head: 0.40, feet: 0.75, faceOn: true), .tooClose)
        XCTAssertEqual(FramingCheck.judge(head: 0.45, feet: 0.72, faceOn: true), .good)
    }

    func testTooCloseTooFarAndCutOff() {
        XCTAssertEqual(FramingCheck.judge(head: 0.25, feet: 0.80, faceOn: false), .tooClose)
        // Small enough, but no room above the head for the club at the top
        XCTAssertEqual(FramingCheck.judge(head: 0.10, feet: 0.45, faceOn: false), .tooClose)
        XCTAssertEqual(FramingCheck.judge(head: 0.50, feet: 0.60, faceOn: false), .tooFar)
        XCTAssertEqual(FramingCheck.judge(head: 0.50, feet: 0.99, faceOn: false), .cutOff)
        XCTAssertEqual(FramingCheck.judge(head: 0.01, feet: 0.30, faceOn: false), .cutOff)
    }

    func testNoBodyMeansNoVerdict() {
        XCTAssertEqual(FramingCheck.judge(pose: nil, faceOn: false), .noGolfer)
        XCTAssertFalse(FramingCheck.noGolfer.isOK)
        XCTAssertEqual(FramingCheck.judge(head: 0.5, feet: 0.52, faceOn: false), .noGolfer)
    }
}
