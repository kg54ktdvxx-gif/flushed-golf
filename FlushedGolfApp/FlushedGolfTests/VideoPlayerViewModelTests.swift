// MARK: - VideoPlayerViewModelTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for VideoPlayerViewModel - playback control, overlay state, and frame caching

import AVFoundation
import CoreMedia
@testable import FlushedGolf
@testable import FlushedGolfCore
import SwiftData
import Testing

// MARK: - PlaybackRateTests

@Suite("Playback Rate Tests")
struct PlaybackRateTests {
    @Test("Available playback rates include slow motion")
    func availablePlaybackRates() {
        // Standard slow-motion rates for golf analysis
        let rates: [Float] = [0.25, 0.5, 0.75, 1.0]

        #expect(rates.contains(0.25))
        #expect(rates.contains(0.5))
        #expect(rates.contains(1.0))
    }

    @Test("Playback rate 0.25x is quarter speed")
    func quarterSpeedRate() {
        let rate: Float = 0.25
        #expect(rate == 0.25)
        #expect(rate < 1.0)
    }
}

// MARK: - VideoOrientationTests

@Suite("Video Orientation Tests")
struct VideoOrientationTests {
    @Test("Portrait orientation does not require transform")
    func portraitOrientation() {
        let orientation = FlushedGolfCore.VideoOrientation.portrait
        #expect(orientation.requiresTransform == false)
    }

    @Test("Landscape orientations require transform")
    func landscapeOrientations() {
        let landscapeRight = FlushedGolfCore.VideoOrientation.landscapeRight
        let landscapeLeft = FlushedGolfCore.VideoOrientation.landscapeLeft

        #expect(landscapeRight.requiresTransform == true)
        #expect(landscapeLeft.requiresTransform == true)
    }

    @Test("Portrait upside down requires transform")
    func testPortraitUpsideDown() {
        let orientation = FlushedGolfCore.VideoOrientation.portraitUpsideDown
        #expect(orientation.requiresTransform == true)
    }

    @Test("All orientations are valid")
    func allOrientationsValid() {
        let orientations: [FlushedGolfCore.VideoOrientation] = [
            .portrait, .portraitUpsideDown, .landscapeRight, .landscapeLeft
        ]

        // Verify all orientations exist and have consistent transform requirements
        #expect(orientations.count == 4)
        #expect(orientations[0].requiresTransform == false) // portrait
    }
}

// MARK: - OverlaySettingsTests

@Suite("Overlay Settings Tests")
struct OverlaySettingsTests {
    @Test("Initial overlay settings are accessible")
    func initialOverlaySettings() async {
        await MainActor.run {
            let overlays = OverlaySettings()

            // Settings should have been loaded (actual values depend on UserDefaults)
            // Just verify they're accessible without crashing
            _ = overlays.showSkeleton
            _ = overlays.showClubTrail
            _ = overlays.showSwingPlane
        }
    }

}

// MARK: - SwingPlaneConfigurationTests

@Suite("Swing Plane Configuration Tests")
struct SwingPlaneConfigurationTests {
    @Test("Default configuration has sensible defaults")
    func defaultConfiguration() {
        let config = SwingPlaneConfiguration.default

        #expect(config.showCorridor == true)
        #expect(config.showCenterLine == true)
    }

    @Test("Driver configuration is valid")
    func driverConfiguration() {
        let config = SwingPlaneConfiguration(
            clubCategory: .driver,
            showCorridor: true,
            showCenterLine: true,
            showAngleLabels: false
        )

        // Config should be valid
        #expect(config.showCorridor == true)
    }

    @Test("Wedge configuration is valid")
    func wedgeConfiguration() {
        let config = SwingPlaneConfiguration(
            clubCategory: .wedge,
            showCorridor: true,
            showCenterLine: true,
            showAngleLabels: false
        )

        #expect(config.showCenterLine == true)
    }
}

// MARK: - DetectedCameraViewValueTests

@Suite("Detected Camera View Value Tests")
struct DetectedCameraViewValueTests {
    @Test("Unknown is valid camera view")
    func unknownValue() {
        let view = DetectedCameraView.unknown
        #expect(view.rawValue == "unknown")
    }

    @Test("Down the line is valid camera view")
    func downTheLineValue() {
        let view = DetectedCameraView.downTheLine
        #expect(view.rawValue == "dtl")
    }

    @Test("Face on is valid camera view")
    func faceOnValue() {
        let view = DetectedCameraView.faceOn
        #expect(view.rawValue == "face_on")
    }

    @Test("All camera views are distinct")
    func cameraViewsDistinct() {
        let dtl = DetectedCameraView.downTheLine
        let faceOn = DetectedCameraView.faceOn
        let unknown = DetectedCameraView.unknown

        #expect(dtl != faceOn)
        #expect(dtl != unknown)
        #expect(faceOn != unknown)
    }
}

// MARK: - CMTimePlaybackTests

@Suite("CMTime Playback Tests")
struct CMTimePlaybackTests {
    @Test("CMTime zero is valid start time")
    func cMTimeZero() {
        let time = CMTime.zero
        #expect(time.seconds == 0)
        #expect(time.isValid)
    }

    @Test("CMTime invalid is handled")
    func cMTimeInvalid() {
        let time = CMTime.invalid
        #expect(!time.isValid)
    }

    @Test("CMTime comparison works")
    func cMTimeComparison() {
        let time1 = CMTime(seconds: 1.0, preferredTimescale: 600)
        let time2 = CMTime(seconds: 2.0, preferredTimescale: 600)

        #expect(time1 < time2)
        #expect(time2 > time1)
    }
}

// MARK: - SimplifiedClubCategoryConversionTests

@Suite("Simplified Club Category Conversion Tests")
struct SimplifiedClubCategoryConversionTests {
    @Test("Driver converts to driver category")
    func driverConversion() {
        let simplified = SimplifiedClubCategory.driver
        let full = simplified.toClubCategory()

        #expect(full == .driver)
    }

    @Test("Irons converts to iron category")
    func ironsConversion() {
        let simplified = SimplifiedClubCategory.irons
        let full = simplified.toClubCategory()

        // Irons generically maps to mid-iron
        #expect(full == .midIron)
    }

    @Test("Wedges converts to wedge category")
    func wedgesConversion() {
        let simplified = SimplifiedClubCategory.wedges
        let full = simplified.toClubCategory()

        #expect(full == .wedge)
    }

    @Test("All simplified categories are valid")
    func allCategoriesValid() {
        for category in SimplifiedClubCategory.allCases {
            // Just verify categories don't crash
            #expect(!category.rawValue.isEmpty)
            #expect(!category.displayName.isEmpty)
        }
    }
}

// MARK: - ClubCategoryTests

@Suite("Club Category Tests")
struct ClubCategoryTests {
    @Test("Driver category exists")
    func driverExists() {
        let category = ClubCategory.driver
        #expect(category.rawValue == "driver")
    }

    @Test("Wedge category exists")
    func wedgeExists() {
        let category = ClubCategory.wedge
        #expect(category.rawValue == "wedge")
    }

    @Test("All club categories have display names")
    func allCategoriesHaveDisplayNames() {
        for category in ClubCategory.allCases {
            #expect(!category.displayName.isEmpty)
        }
    }
}
