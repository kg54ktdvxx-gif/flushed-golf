import CoreMedia
import CoreVideo
@testable import FlushedGolf
import FlushedGolfCore
import SwiftData
import XCTest

/// What the filming screen gives up when the phone is hot or short of memory: frames for the
/// live club finder, and nothing the golfer needs.
///
/// Until 22 Nov 2026 heat at "serious" and memory at "critical" switched the body keypoints off,
/// and only setting the screen up again switched them on. For the rest of the session the
/// framing check read as nobody in the picture and the TV's plane line could not be taken.
@MainActor
final class FilmingUnderHeatTests: XCTestCase {
    private func filming() throws -> CaptureViewModel {
        let container = try ModelContainer(for: RecordedSwing.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = CaptureViewModel(
            cameraService: CameraService(),
            metadataExtractor: MetadataExtractor(),
            thumbnailGenerator: ThumbnailGenerator(),
            modelContext: ModelContext(container),
            services: LiveServiceContainer.shared
        )
        // As the filming screen sets it up
        model.showPoseOverlay = true
        model.showClubOverlay = true
        return model
    }

    func testHeatSwitchesOffNothingTheGolferNeeds() async throws {
        let model = try filming()
        for tier in [ThermalAdaptationService.ThermalTier.fair, .serious, .critical, .nominal] {
            await model.applyHeat(tier, frameRate: tier.recommendedFrameRate)
            XCTAssertTrue(model.showPoseOverlay, "the body keypoints go on at \(tier)")
            XCTAssertTrue(model.showClubOverlay, "the club is still looked for at \(tier)")
        }
    }

    /// The owner, 29 Nov 2026: "prefer not to drop fps when possible". 240 holds at the first heat
    /// level; the camera steps down to 120 only at the serious level (60 at critical, where
    /// filming is blocked)
    func testTheFrameRateHolds240UntilThePhoneIsHot() {
        typealias Tier = ThermalAdaptationService.ThermalTier
        XCTAssertEqual(Tier.nominal.recommendedFrameRate, 240)
        XCTAssertEqual(Tier.fair.recommendedFrameRate, 240)
        XCTAssertEqual(Tier.serious.recommendedFrameRate, 120)
        XCTAssertEqual(Tier.critical.recommendedFrameRate, 60)
        XCTAssertTrue(FilmingConditions.heat(.critical)?.blocks == true, "critical blocks filming")
    }

    func testShortMemorySwitchesOffNothingTheGolferNeeds() async throws {
        let model = try filming()
        for (level, share) in [(MemoryPressureHandler.PressureLevel.warning, 0.5), (.critical, 0.25), (.normal, 1.0)] {
            await model.handleMemoryPressure(level, share: share)
            XCTAssertTrue(model.showPoseOverlay, "the body keypoints go on at \(level)")
            XCTAssertTrue(model.showClubOverlay, "the club is still looked for at \(level)")
        }
    }

    // MARK: How often the camera looks for the body (25 Dec 2026)

    func testLooksASecondInASession() {
        XCTAssertEqual(CameraService.sessionLooks(close: true, fewerWhileWaiting: false), 60)
        XCTAssertEqual(CameraService.sessionLooks(close: true, fewerWhileWaiting: true), 60, "a swing is never looked at less, however hot")
        XCTAssertEqual(CameraService.sessionLooks(close: false, fewerWhileWaiting: false), 15)
        XCTAssertEqual(CameraService.sessionLooks(close: false, fewerWhileWaiting: true), 12)
    }

    /// With fewer looks the end of address is noticed later, so the camera's clips start sooner
    func testTheCameraStartsItsClipsSoonerThanTheWatcherAlone() async {
        let leadIn = await CameraService().watcher.configuration.leadIn
        XCTAssertEqual(leadIn, LiveSwingWatcher.Configuration().leadIn + 0.2, accuracy: 0.001)
    }

    func testEcoModeOnAWarmPhoneLooksLessBetweenSwings() async throws {
        let camera = CameraService()
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 6, "before a session")
        await camera.limitLooks(forHeat: .serious, slower: true)
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 6, "heat does not speed up the looks before a session")
        try await camera.enableAutoDetection()
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 12)
        await camera.limitLooks(forHeat: .nominal, slower: true)
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 15, "cool again")
        await camera.limitLooks(forHeat: .serious, slower: false)
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 15, "Eco Mode off: heat changes nothing")
        await camera.disableAutoDetection()
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 6)
    }

    /// Frames through the camera's own callback: few looks at address, many once the hands go back
    func testTheCameraLooksCloselyFromTheTakeaway() async throws {
        let camera = CameraService()
        func look(at time: Double) -> LiveSwingTrack.Look {
            // Hands under the hips for a second, then up to the shoulders in the next 0.8 s
            let height = time < 1 ? -0.3 : min(1.0, -0.3 + (time - 1) * 1.6)
            return (time, LivePose(wrists: [CGPoint(x: 0.5, y: 0.5 - height * 0.06)], shoulderY: 0.44, hipY: 0.5))
        }
        await camera.useFileLooks((0 ..< 480).map { look(at: Double($0) / 240) })
        try await camera.enableAutoDetection()

        var picture: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &picture)
        let buffer = try XCTUnwrap(picture)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        let description = try XCTUnwrap(format)

        var rates: [(time: Double, looks: Double)] = []
        for frame in 0 ..< 440 {
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 240), presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 240), decodeTimeStamp: .invalid
            )
            var sample: CMSampleBuffer?
            CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample)
            camera.handleVideo(try XCTUnwrap(sample))
            try await Task.sleep(for: .milliseconds(2))
            rates.append((Double(frame) / 240, camera.looksNow.withLock { $0 }))
        }
        await camera.disableAutoDetection()

        XCTAssertTrue(rates.filter { $0.time < 1 }.allSatisfy { $0.looks == 15 }, "at address")
        // The hands pass the mark at 1.25 s; the next look at fifteen a second is within 0.07 s
        XCTAssertTrue(rates.filter { $0.time > 1.5 }.allSatisfy { $0.looks == 60 }, "from the takeaway: \(rates.first { $0.looks == 60 }?.time ?? -1)")
        XCTAssertEqual(camera.looksNow.withLock { $0 }, 6, "the session is over")
    }
}
