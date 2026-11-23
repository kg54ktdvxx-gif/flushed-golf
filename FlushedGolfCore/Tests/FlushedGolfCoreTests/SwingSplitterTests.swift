import AVFoundation
import XCTest

@testable import FlushedGolfCore

/// A long recording gives up its swings (`SwingSplitter`). Run on one of the owner's recordings
/// of 20 Nov 2026, which is kept outside git: without it the test is skipped.
final class SwingSplitterTests: XCTestCase {
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testTheOrientationIsReadFromTheTracksTransform() {
        XCTAssertEqual(SwingSplitter.orientation(for: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)), .right)
        XCTAssertEqual(SwingSplitter.orientation(for: .identity), .up)
        XCTAssertEqual(SwingSplitter.orientation(for: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920)), .left)
        XCTAssertEqual(SwingSplitter.orientation(for: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080)), .down)
    }

    /// `IMG_0217`: 3 minutes 25 seconds, seven swings (counted on 20 Nov from the sound, the
    /// hands and frames). Each is found, cut into its own movie with its sound, and the movie
    /// holds the swing: about a second before the takeaway to a second and a half after impact.
    func testARangeRecordingIsCutIntoItsSwings() async throws {
        let recording = Self.repository.appendingPathComponent("Own Swings/IMG_0217.MOV")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: recording.path), "The owner's recording of 20 Nov is not on this Mac (it is kept outside git)")

        let swings = try await SwingSplitter.findSwings(in: recording)
        XCTAssertEqual(swings.count, 7)
        // Where the live watcher, at 60 looks a second, noticed them
        let expected = [35.64, 55.44, 79.98, 108.47, 133.20, 162.05, 182.69]
        for (swing, time) in zip(swings, expected) {
            XCTAssertEqual(swing.impact, time, accuracy: 0.08)
            XCTAssertLessThan(swing.start, swing.impact - 1.5, "the movie starts well before impact")
            XCTAssertEqual(swing.end, swing.impact + 1.8, accuracy: 0.01)
        }

        let folder = Self.repository.appendingPathComponent("TestResults/range-2026-11-20/split")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, swing) in swings.enumerated() {
            let movie = folder.appendingPathComponent(String(format: "IMG_0217_split%02d.mov", index + 1))
            try await SwingSplitter.cut(swing, from: recording, to: movie)
            let asset = AVURLAsset(url: movie)
            let length = try await asset.load(.duration).seconds
            XCTAssertEqual(length, swing.end - swing.start, accuracy: 0.1, "swing \(index + 1)")
            let video = try await asset.loadTracks(withMediaType: .video)
            let sound = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(video.count, 1)
            XCTAssertGreaterThanOrEqual(sound.count, 1, "the strike's sound comes with the swing")
            let track = try XCTUnwrap(video.first)
            let rate = try await track.load(.nominalFrameRate)
            XCTAssertEqual(Double(rate), 240, accuracy: 3)
            let transform = try await track.load(.preferredTransform)
            XCTAssertEqual(SwingSplitter.orientation(for: transform), .right, "it still stands upright")
        }
    }
}
