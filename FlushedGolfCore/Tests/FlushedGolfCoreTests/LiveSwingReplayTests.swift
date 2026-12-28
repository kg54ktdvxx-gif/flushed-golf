import AVFoundation
import CoreMedia
import Vision
import XCTest

@testable import FlushedGolfCore

/// Real swings played through the code that films them.
///
/// The 18 clips the owner filmed at the range on 17 Nov 2026 are raw camera video: 1080p at 240
/// frames a second (some 4K at 120), lying on its side as the sensor delivers it. Each is fed, frame
/// by frame, to the same pieces the camera feeds while filming: every frame to the recorder, every
/// fourth to the pose check and the watcher that decides when a swing has been made. The test
/// then asks whether the swing was caught, whether the saved file holds all of it, and whether
/// anything else (teeing up the next ball) was saved as a swing.
///
/// The clips are not in git (no real video in the code): without them the test is skipped.
/// What it measured is written to `TestResults/live-replay/report.jsonl`.
final class LiveSwingReplayTests: XCTestCase {
    private static let repository = KeptOutsideGit.root
    private static let clips = repository.appendingPathComponent("TestVideos/CaptureProbe/2026-11-17/range")
    private static let marks = repository.appendingPathComponent("TestResults/tempo-validation-2026-11-20/results.jsonl")
    private static let reportFolder = repository.appendingPathComponent("TestResults/live-replay")

    /// Where the swing is in a clip, from the analysis of the whole clip (20 Nov 2026)
    private struct Marks {
        let takeaway: Double
        let impact: Double
    }

    private struct Outcome {
        var started: Double?
        var finished: Double?
        var fileStart: Double?
        var fileFrames = 0
        var askedFrom: Double?
        var triggers = 0
        var confirmed = 0
        var cancelled = 0
        var cancelledFirst = false
        var track: [String] = []
        var statistics = ""
    }

    private func loadMarks() throws -> [String: Marks] {
        let text = try String(contentsOf: Self.marks, encoding: .utf8)
        var result: [String: Marks] = [:]
        for line in text.split(separator: "\n") {
            guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let clip = object["clip"] as? String,
                  let app = object["app"] as? [String: Any],
                  let takeaway = app["takeaway"] as? Double,
                  let impact = app["impact"] as? Double else { continue }
            result[clip] = Marks(takeaway: takeaway, impact: impact)
        }
        return result
    }

    /// Plays one clip through the recorder and the watcher, as the camera does
    private func replay(_ url: URL, into output: URL) async throws -> Outcome {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let transform = try await track.load(.preferredTransform)
        // The phone was upright: the sensor's picture is turned a quarter turn to stand it up
        try XCTSkipUnless(transform.b == 1 && transform.c == -1, "\(url.lastPathComponent) was not filmed upright")
        let frameRate = Double(try await track.load(.nominalFrameRate))

        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        trackOutput.alwaysCopiesSampleData = false
        reader.add(trackOutput)
        XCTAssertTrue(reader.startReading())

        let recorder = RollingSwingRecorder()
        var watcher = LiveSwingWatcher()
        let poseService = VisionPose2DService(minConfidence: 0.3, maxConcurrency: 1)
        // About 60 looks a second, so the saved track can be thinned to any rate the camera uses
        let stride = max(1, Int((frameRate / 60).rounded()))
        var outcome = Outcome()
        var index = 0

        recorder.arm()
        while let sample = trackOutput.copyNextSampleBuffer() {
            guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            recorder.append(sample, frameRate: frameRate)
            index += 1
            guard index % stride == 0 else { continue }

            // The same look the camera makes while filming
            let pose = await poseService.lookAtBody(in: image, orientation: .right, timestamp: time).pose
            outcome.track.append(LiveSwingTrack.line(time: time, pose: pose))
            switch watcher.frame(pose: pose, timestamp: time) {
            case .nothing:
                break
            case let .started(from):
                outcome.triggers += 1
                if outcome.started == nil || outcome.cancelledFirst {
                    outcome.started = time
                    outcome.askedFrom = from
                    try recorder.start(to: output, includesSound: false, notBefore: CMTime(seconds: from, preferredTimescale: 600))
                }
            case .confirmed:
                outcome.confirmed += 1
                outcome.cancelledFirst = false
            case .cancelled:
                outcome.cancelled += 1
                if recorder.isRecording {
                    // The app finishes the file and keeps it for a day, out of the library;
                    // here it is not a swing's file, so it goes
                    if let notASwing = try? await recorder.stop() { try? FileManager.default.removeItem(at: notASwing) }
                    if outcome.confirmed == 0 { outcome.cancelledFirst = true }
                }
            case .finished:
                if outcome.finished == nil, recorder.isRecording {
                    outcome.finished = time
                    _ = try await recorder.stop()
                    outcome.fileStart = recorder.currentStatistics.lastFileStart
                }
            }
        }
        // The clip ended mid-swing: save what there is, as "End session" does
        if recorder.isRecording {
            _ = try await recorder.stop()
            outcome.fileStart = recorder.currentStatistics.lastFileStart
        }
        outcome.statistics = recorder.currentStatistics.description
        recorder.disarm()

        if FileManager.default.fileExists(atPath: output.path) {
            let saved = AVURLAsset(url: output)
            if let savedTrack = try await saved.loadTracks(withMediaType: .video).first {
                let savedReader = try AVAssetReader(asset: saved)
                let savedOutput = AVAssetReaderTrackOutput(track: savedTrack, outputSettings: nil)
                savedReader.add(savedOutput)
                savedReader.startReading()
                while savedOutput.copyNextSampleBuffer() != nil { outcome.fileFrames += 1 }
            }
        }
        return outcome
    }

    // MARK: The same swings, from their saved body tracks

    private static let tracks = reportFolder.appendingPathComponent("tracks")

    /// The pose check may not manage 60 looks a second on a warm phone. The body tracks saved by
    /// the replay (60 looks a second) are thinned to 30 and 20 a second: each clip must still give
    /// exactly one swing. Takes a moment, so it is the test to run after changing a threshold.
    func testEachRangeSwingIsFoundOnceAtLowerLookRates() throws {
        let manager = FileManager.default
        try XCTSkipUnless(manager.fileExists(atPath: Self.tracks.path), "No saved body tracks: run the replay test first")
        let files = try manager.contentsOfDirectory(at: Self.tracks, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "csv" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(files.isEmpty, "No saved body tracks: run the replay test first")

        for every in [1, 2, 3] {
            for file in files {
                let looks = LiveSwingTrack.looks(from: try String(contentsOf: file, encoding: .utf8))
                var watcher = LiveSwingWatcher()
                var confirmed = 0
                var finished = 0
                for (index, look) in looks.enumerated() where index % every == 0 {
                    switch watcher.frame(pose: look.pose, timestamp: look.time) {
                    case .confirmed: confirmed += 1
                    case .finished: finished += 1
                    default: break
                    }
                }
                XCTAssertEqual(confirmed, 1, "\(file.lastPathComponent) at \(60 / every) looks a second")
                XCTAssertEqual(finished, 1, "\(file.lastPathComponent) at \(60 / every) looks a second")
            }
        }
    }

    // MARK: At the rate the camera looks

    /// The saved looks the camera would have had: the next one as soon after the last as the watcher
    /// asks (`wantsCloseLooks`), or later by up to a whole interval when `late`, as on a warm phone
    /// (8 Dec 2026: sixty asked for, a median of 35 had)
    private func playAtTheCameraRate(
        _ looks: [LiveSwingTrack.Look], waiting: Double, startingAt part: Double, late: Bool, chance: inout Chance
    ) -> (swings: Int, looks: Int, firstFileFrom: Double?) {
        var watcher = LiveSwingWatcher(configuration: .camera)
        var swings = 0
        var askedFrom: Double?
        var firstFileFrom: Double?
        var used = 0
        var next = (looks.first?.time ?? 0) + part / waiting
        for look in looks where look.time >= next - 0.002 {
            used += 1
            switch watcher.frame(pose: look.pose, timestamp: look.time) {
            case let .started(from): askedFrom = from
            case .confirmed:
                swings += 1
                firstFileFrom = firstFileFrom ?? askedFrom
            default: break
            }
            let step = 1 / (watcher.wantsCloseLooks ? LiveSwingWatcher.LookRate.close : waiting)
            next = look.time + step + (late ? Double.random(in: 0 ... 1, using: &chance) * step : 0)
        }
        return (swings, used, firstFileFrom)
    }

    /// The same numbers every run
    private struct Chance: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// Few looks while the golfer waits, many in the swing (25 Dec 2026): the 18 range swings of
    /// 17 Nov and the 51 of 20 Nov are each found once, from four starting points, on time and
    /// late, and the range session takes less than half the looks. Each file starts at least 0.75 s
    /// before the takeaway, as at sixty looks a second. Runs on the saved body tracks.
    func testEverySwingIsFoundAtTheRatesTheCameraLooks() throws {
        let manager = FileManager.default
        var expected: [(file: URL, swings: Int)] = ((try? manager.contentsOfDirectory(at: Self.tracks, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "csv" }.map { ($0, 1) }
        let session = ["IMG_0216": 13, "IMG_0217": 7, "IMG_0218": 14, "IMG_0219": 8, "IMG_0220": 9]
        expected += session.map { (Self.reportFolder.appendingPathComponent("tracks-other/\($0.key).csv"), $0.value) }
        try XCTSkipUnless(expected.count > session.count && expected.allSatisfy { manager.fileExists(atPath: $0.file.path) }, "The saved body tracks are not on this Mac")

        let marks = try loadMarks()
        var chance = Chance(state: 25)
        for (file, swings) in expected.sorted(by: { $0.file.path < $1.file.path }) {
            let looks = LiveSwingTrack.looks(from: try String(contentsOf: file, encoding: .utf8))
            for waiting in [LiveSwingWatcher.LookRate.waiting, LiveSwingWatcher.LookRate.waitingWarm] {
                for late in [false, true] {
                    for part in [0, 0.25, 0.5, 0.75] {
                        let found = playAtTheCameraRate(looks, waiting: waiting, startingAt: part, late: late, chance: &chance)
                        XCTAssertEqual(found.swings, swings, "\(file.lastPathComponent), waiting at \(waiting), late \(late), from \(part)")
                        if let mark = marks[file.deletingPathExtension().lastPathComponent + ".mov"] {
                            let from = try XCTUnwrap(found.firstFileFrom, file.lastPathComponent)
                            XCTAssertGreaterThan(mark.takeaway - from, 0.75, "\(file.lastPathComponent): film before the takeaway")
                        }
                        if swings > 1 { XCTAssertLessThan(found.looks, looks.count / 2, "\(file.lastPathComponent): few looks between swings") }
                    }
                }
            }
        }
    }

    /// The tempo comes about 10 s after a swing (8 Dec 2026: 9 to 15) and "Good one?" about 5. They
    /// are said unless the golfer is over the next ball. Over the 46 waits of the 20 Nov session, by
    /// `isInAddress` 5 to 9 tempos were said; by `isOverTheBall` 29 to 38, and none
    /// runs into the takeaway (a line takes about 2 s; 2.5 with the synthesizer's start).
    func testTheTempoIsSaidBetweenRangeSwings() throws {
        var chance = Chance(state: 8)
        let names = ["IMG_0216", "IMG_0217", "IMG_0218", "IMG_0219", "IMG_0220"]
        let files = names.map { Self.reportFolder.appendingPathComponent("tracks-other/\($0).csv") }
        try XCTSkipUnless(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "The 20 Nov session's body tracks are not on this Mac")
        let tracks = try files.map { LiveSwingTrack.looks(from: try String(contentsOf: $0, encoding: .utf8)) }

        for (waiting, late) in [(LiveSwingWatcher.LookRate.waiting, false), (LiveSwingWatcher.LookRate.waiting, true), (LiveSwingWatcher.LookRate.waitingWarm, true)] {
            var waits = 0
            var said: [Double: (old: Int, new: Int)] = [:]
            var closest = Double.infinity
            var missedAtAddress = 0
            for looks in tracks {
                var watcher = LiveSwingWatcher(configuration: .camera)
                var next = looks[0].time
                var seen: [(time: Double, address: Bool, over: Bool)] = []
                var last: Double?
                var started: (time: Double, takeaway: Double)?
                for look in looks where look.time >= next - 0.002 {
                    switch watcher.frame(pose: look.pose, timestamp: look.time) {
                    case let .started(from): started = (look.time, from + watcher.configuration.leadIn)
                    case .confirmed:
                        guard let swing = started else { break }
                        if let last {
                            waits += 1
                            for after in [5.0, 9, 10, 11, 13] {
                                guard let then = seen.first(where: { $0.time >= last + after }), then.time < swing.takeaway else { continue }
                                said[after, default: (0, 0)].old += then.address ? 0 : 1
                                guard !then.over else { continue }
                                said[after, default: (0, 0)].new += 1
                                closest = min(closest, swing.takeaway - then.time)
                            }
                            // Settled, in the last three seconds before the takeaway
                            missedAtAddress += seen.filter { $0.time > swing.takeaway - 3 && $0.time < swing.takeaway && $0.address && !$0.over }.count
                        }
                        last = swing.time
                        seen = []
                    default: break
                    }
                    seen.append((look.time, watcher.isInAddress, watcher.isOverTheBall))
                    let step = 1 / (watcher.wantsCloseLooks ? LiveSwingWatcher.LookRate.close : waiting)
                    next = look.time + step + (late ? Double.random(in: 0 ... 1, using: &chance) * step : 0)
                }
            }
            print("VOICE at \(waiting) looks, late \(late): \(waits) waits; said before and now " + said.sorted { $0.key < $1.key }
                .map { "\(Int($0.key)) s: \($0.value.old), \($0.value.new)" }.joined(separator: "; ") + String(format: "; closest to a takeaway %.1f s", closest))
            XCTAssertEqual(waits, 46)
            // Measured 25 Dec 2026: 29 to 38 now, 5 to 9 before
            for after in [9.0, 10, 11] { XCTAssertGreaterThanOrEqual(said[after]?.new ?? 0, 27, "tempos \(after) s after the swing") }
            XCTAssertGreaterThanOrEqual(said[5]?.new ?? 0, 43, "\"Good one?\" 5 s after the swing")
            XCTAssertGreaterThan(closest, 2.5, "a line runs into the next swing")
            XCTAssertLessThanOrEqual(missedAtAddress, 5, "looks at a settled golfer taken as not over the ball")
        }
    }

    /// Clips from other days and places than the 18 the watcher was set on, played through the
    /// pose check and the watcher only (no recorder, so it is quicker). Nothing is known about
    /// where their swings are, so nothing is asserted beyond "it ran": what was seen in each is
    /// written to `TestResults/live-replay/other-days.jsonl` to be read against the clips.
    func testSwingsFromOtherDaysAreReported() async throws {
        let manager = FileManager.default
        // LIVE_REPLAY_FOLDERS (paths from the repository, separated by ":") picks other folders,
        // and LIVE_REPLAY_ONLY a part of the file names wanted
        let chosen = ProcessInfo.processInfo.environment["LIVE_REPLAY_FOLDERS"]?.split(separator: ":").map(String.init)
        let only = ProcessInfo.processInfo.environment["LIVE_REPLAY_ONLY"]
        let folders = (chosen ?? ["Own Swings", "TestResults/phone-imports-2026-11-19", "TestVideos/CaptureProbe/2026-11-01"])
            .map { Self.repository.appendingPathComponent($0) }
            .filter { manager.fileExists(atPath: $0.path) }
        try XCTSkipIf(folders.isEmpty, "No other clips on this Mac (they are kept outside git)")
        let poseService = VisionPose2DService(minConfidence: 0.3, maxConcurrency: 1)
        var lines: [String] = []

        for folder in folders {
            let clips = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "mov" }
                .filter { only == nil || $0.lastPathComponent.contains(only ?? "") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for clip in clips {
                let asset = AVURLAsset(url: clip)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else { continue }
                var rows: [String] = []
                var confirmedAt: [Double] = []
                var cancelledAt: [Double] = []
                let transform = try await track.load(.preferredTransform)
                guard transform.b == 1, transform.c == -1 else {
                    lines.append("{\"clip\": \"\(clip.lastPathComponent)\", \"skipped\": \"not filmed upright\"}")
                    continue
                }
                let frameRate = Double(try await track.load(.nominalFrameRate))
                let reader = try AVAssetReader(asset: asset)
                let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ])
                output.alwaysCopiesSampleData = false
                reader.add(output)
                reader.startReading()
                let stride = max(1, Int((frameRate / 60).rounded()))
                var watcher = LiveSwingWatcher()
                var index = 0
                var looks = 0
                var bodies = 0
                var started: [Double] = []
                var confirmed = 0
                var cancelled = 0
                var heights: [Double] = []
                var last = 0.0
                while let sample = output.copyNextSampleBuffer() {
                    guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
                    index += 1
                    guard index % stride == 0 else { continue }
                    let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                    last = time
                    let pose = await poseService.lookAtBody(in: image, orientation: .right, timestamp: time).pose
                    looks += 1
                    if pose != nil { bodies += 1 }
                    rows.append(LiveSwingTrack.line(time: time, pose: pose))
                    switch watcher.frame(pose: pose, timestamp: time) {
                    case .started: started.append(time)
                    case .confirmed:
                        confirmed += 1
                        if let at = started.last { confirmedAt.append(at) }
                    case .cancelled:
                        cancelled += 1
                        if let at = started.last { cancelledAt.append(at) }
                    default: break
                    }
                    if pose != nil, let height = watcher.lastHandsHeight { heights.append(Double(height)) }
                }
                let low = heights.min() ?? 0
                let high = heights.max() ?? 0
                // The body's track, so the watcher can be tried again on this clip in a moment
                let trackFolder = Self.reportFolder.appendingPathComponent("tracks-other")
                try manager.createDirectory(at: trackFolder, withIntermediateDirectories: true)
                try rows.joined(separator: "\n").write(
                    to: trackFolder.appendingPathComponent(clip.deletingPathExtension().lastPathComponent + ".csv"),
                    atomically: true, encoding: .utf8
                )
                let noticed = confirmedAt.map { String(format: "%.2f", $0) }.joined(separator: ", ")
                let thrown = cancelledAt.map { String(format: "%.2f", $0) }.joined(separator: ", ")
                lines.append("{\"clip\": \"\(folder.lastPathComponent)/\(clip.lastPathComponent)\", \"seconds\": \(String(format: "%.1f", last)), "
                    + "\"looks\": \(looks), \"bodySeen\": \(bodies), \"handsLowest\": \(String(format: "%.2f", low)), \"handsHighest\": \(String(format: "%.2f", high)), "
                    + "\"swingsAt\": [\(noticed)], \"thrownAwayAt\": [\(thrown)], \"swings\": \(confirmed), \"thrownAway\": \(cancelled)}")
                print("OTHER \(lines.last!)")
            }
        }
        try manager.createDirectory(at: Self.reportFolder, withIntermediateDirectories: true)
        let report = chosen == nil ? "other-days.jsonl" : "chosen-folders.jsonl"
        try (lines.joined(separator: "\n") + "\n").write(to: Self.reportFolder.appendingPathComponent(report), atomically: true, encoding: .utf8)
        XCTAssertFalse(lines.isEmpty)
    }

    /// A whole range session, as a camera left running sees it: the owner's five recordings of
    /// 20 Nov 2026, 22 minutes from behind, with walking, teeing up and waiting between swings.
    /// Their 51 swings were counted three ways (the strike in the sound, the hands' movement, and
    /// by eye on the doubtful moments): the watcher must find each once and nothing else, also
    /// when it looks half or a third as often. Runs on the saved body tracks, in a moment.
    func testTheRangeSessionOf20NovGivesItsFiftyOneSwings() throws {
        let folder = Self.reportFolder.appendingPathComponent("tracks-other")
        let expected = ["IMG_0216": 13, "IMG_0217": 7, "IMG_0218": 14, "IMG_0219": 8, "IMG_0220": 9]
        for (name, swings) in expected.sorted(by: { $0.key < $1.key }) {
            let file = folder.appendingPathComponent(name + ".csv")
            try XCTSkipUnless(FileManager.default.fileExists(atPath: file.path), "The 20 Nov session's body tracks are not on this Mac")
            let looks = LiveSwingTrack.looks(from: try String(contentsOf: file, encoding: .utf8))
            for every in [1, 2, 3] {
                var watcher = LiveSwingWatcher()
                var confirmed = 0
                var cancelled = 0
                for (index, look) in looks.enumerated() where index % every == 0 {
                    switch watcher.frame(pose: look.pose, timestamp: look.time) {
                    case .confirmed: confirmed += 1
                    case .cancelled: cancelled += 1
                    default: break
                    }
                }
                XCTAssertEqual(confirmed, swings, "\(name) at \(60 / every) looks a second")
                XCTAssertEqual(cancelled, 0, "\(name) at \(60 / every) looks a second: nothing should even be started and thrown away")
            }
        }
    }

    func testTheRangeSwingsOf17NovAreCaughtAndSavedWhole() async throws {
        let manager = FileManager.default
        try XCTSkipUnless(manager.fileExists(atPath: Self.clips.path), "The 17 Nov range clips are not on this Mac (they are kept outside git)")
        try XCTSkipUnless(manager.fileExists(atPath: Self.marks.path), "The swing times measured on 20 Nov are not on this Mac")
        let marks = try loadMarks()
        let clips = try manager.contentsOfDirectory(at: Self.clips, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "mov" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        try XCTSkipIf(clips.isEmpty, "No clips found")

        try manager.createDirectory(at: Self.reportFolder, withIntermediateDirectories: true)
        var lines: [String] = []
        var caught = 0
        var whole = 0
        var extra = 0

        for clip in clips {
            guard let mark = marks[clip.lastPathComponent] else { continue }
            // Kept (outside git) so the app's analysis can be run on what the recorder saved
            let savedFolder = Self.reportFolder.appendingPathComponent("saved")
            try manager.createDirectory(at: savedFolder, withIntermediateDirectories: true)
            let output = savedFolder.appendingPathComponent(clip.lastPathComponent)
            let outcome = try await replay(clip, into: output)
            // The body's track, for the quick test of lower look rates
            try manager.createDirectory(at: Self.tracks, withIntermediateDirectories: true)
            try outcome.track.joined(separator: "\n").write(
                to: Self.tracks.appendingPathComponent(clip.deletingPathExtension().lastPathComponent + ".csv"),
                atomically: true, encoding: .utf8
            )

            // Caught: one swing confirmed, and the file reaches back before the first movement
            let leadIn = outcome.fileStart.map { mark.takeaway - $0 }
            let wasCaught = outcome.confirmed == 1 && (leadIn ?? -1) > 0.3
            // Whole: it also runs on past impact into the follow-through
            let afterImpact = outcome.finished.map { $0 - mark.impact }
            let isWhole = wasCaught && (afterImpact ?? -1) > 1.0
            // Noticed at about impact, as designed
            let noticedAfterImpact = outcome.started.map { $0 - mark.impact }
            if wasCaught { caught += 1 }
            if isWhole { whole += 1 }
            if outcome.confirmed > 1 { extra += 1 }

            func text(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "null" }
            lines.append("{\"clip\": \"\(clip.lastPathComponent)\", \"takeaway\": \(text(mark.takeaway)), \"impact\": \(text(mark.impact)), "
                + "\"noticedAfterImpact\": \(text(noticedAfterImpact)), \"fileStart\": \(text(outcome.fileStart)), \"leadIn\": \(text(leadIn)), "
                + "\"afterImpact\": \(text(afterImpact)), \"frames\": \(outcome.fileFrames), \"swings\": \(outcome.confirmed), "
                + "\"thrownAway\": \(outcome.cancelled), \"caught\": \(wasCaught), \"whole\": \(isWhole)}")
            print("REPLAY \(lines.last!)")
        }
        try (lines.joined(separator: "\n") + "\n").write(to: Self.reportFolder.appendingPathComponent("report.jsonl"), atomically: true, encoding: .utf8)

        XCTAssertEqual(caught, lines.count, "Every swing should be saved with its start")
        XCTAssertEqual(whole, lines.count, "Every saved swing should run on through the follow-through")
        XCTAssertEqual(extra, 0, "Nothing else in a clip should be saved as a swing")
    }
}
