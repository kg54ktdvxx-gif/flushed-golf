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
}
