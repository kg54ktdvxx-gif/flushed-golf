// MARK: - HalfwayBackClipTests.swift

// FlushedGolf - The whole analysis on three kept clips whose path was wrong halfway back until 25 Dec 2026:
// two 7-irons from behind (`HeadAcrossTheBody`) and a driver face on (`MotionHeadStage.beforeFaceOn`)

import AVFoundation
import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Halfway back on kept clips", .serialized)
struct HalfwayBackClipTests {
    private static let folder = "TestResults/live-replay/saved"
    private static let iron = KeptOutsideGit.url("\(folder)/20261117-173920_dtl_7iron_1920x1080_240fps_Auto.mov")
    private static let ironAt120 = KeptOutsideGit.url("\(folder)/20261117-174012_dtl_7iron_3840x2160_120fps_1-2000.mov")
    private static let driver = KeptOutsideGit.url("\(folder)/20261117-174459_faceon_driver_1920x1080_240fps_Auto.mov")
    private static let onThisMac = [iron, ironAt120, driver].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }

    /// The analysis as the app runs it on an imported clip
    private func analysed(_ clip: URL, frameRate: Double = 240) async throws -> SwingAnalysisResult {
        let track = try #require(try await AVURLAsset(url: clip).loadTracks(withMediaType: .video).first)
        return try await SwingAnalysisPipeline.makeProductionPipeline().analyze(
            source: AssetReaderFrameSource(url: clip), frameRate: frameRate, clubType: .unknown,
            displayOrientation: .detect(from: track.load(.preferredTransform)), completionConfig: .disabled
        )
    }

    private func heads(_ result: SwingAnalysisResult, _ times: ClosedRange<TimeInterval>) -> [CGPoint] {
        result.frames.values.filter { times.contains($0.timestamp) }.compactMap { $0.club?.clubHead?.center }
    }

    /// The one stretch the path was joined across, with a head on every frame of it and none far off
    /// the straight line between its ends
    private func expectJoined(_ result: SwingAnalysisResult, near time: TimeInterval) throws {
        #expect(result.clubSwing != nil && result.cameraView == .downTheLine)
        let stretches = result.clubTrailInputs?.joinedStretches ?? []
        #expect(stretches.count == 1)
        let stretch = try #require(stretches.first)
        #expect(stretch.contains(time))
        let frames = result.frames.values.filter { stretch.contains($0.timestamp) }.sorted { $0.timestamp < $1.timestamp }
        let path = frames.compactMap { $0.club?.clubHead?.center }.map { CGPoint(x: $0.x * 9 / 16, y: $0.y) }
        #expect(path.count == frames.count && path.count > 10, "\(path.count) heads in \(frames.count) frames")
        let from = try #require(path.first), to = try #require(path.last)
        let aside = (path.map { MotionHeadStage.distance($0, toSegment: from, to) }.max() ?? 0) / 0.114
        #expect(aside < 0.15, "\(aside) club lengths off")
    }

    // Until 25 Dec the marks went out to the clubhouse, up to 0.28 and 0.53 club lengths off

    @Test("From behind, the path is joined across the body on the club's way", .enabled(if: onThisMac, "No test video: the range clips of 17 Nov"))
    func theIronKeepsToItsWay() async throws {
        // The sure heads are 0.150 or 0.154 s apart from one run to the next, either side of the limit for filling a gap
        try await expectJoined(analysed(Self.iron), near: 1.6)
    }

    @Test("Also where that is longer than a gap is filled over elsewhere", .enabled(if: onThisMac, "No test video: the range clips of 17 Nov"))
    func theLongerStretchIsJoinedToo() async throws {
        let result = try await analysed(Self.ironAt120, frameRate: 120)
        try expectJoined(result, near: 1.58)
        let stretch = try #require(result.clubTrailInputs?.joinedStretches?.first)
        #expect(stretch.upperBound - stretch.lowerBound > 0.15, "or this clip shows nothing the one above does not")
    }

    @Test("Face on, the driver's head is marked and not its shaft", .enabled(if: onThisMac, "No test video: the range clips of 17 Nov"))
    func theDriverIsOnItsHead() async throws {
        let result = try await analysed(Self.driver)
        #expect(result.clubSwing != nil && result.cameraView == .faceOn)
        // The head is at x 0.118 to 0.134 there; the marks were on the shaft, at 0.162 to 0.196
        let halfway = heads(result, 1.27 ... 1.34)
        #expect(halfway.count >= 6 && halfway.allSatisfy { (0.10 ... 0.145).contains($0.x) }, "\(halfway.map(\.x))")
    }
}
