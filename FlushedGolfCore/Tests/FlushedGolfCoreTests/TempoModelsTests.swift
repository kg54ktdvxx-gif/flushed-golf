// MARK: - TempoModelsTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Unit tests for TempoModels.swift — shared tempo training models used by
// both iOS and watchOS. Covers SpeedLevel frame counts, TempoPreset timing
// calculations (3:1 and 2:1 ratios), default/watch presets, TempoBeat, and ShotCategory.

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - SpeedLevel Tests

@Suite("SpeedLevel")
struct SpeedLevelTests {
    @Test("All speed levels maintain 3:1 backswing-to-downswing ratio")
    func threeToOneRatio() {
        for speed in SpeedLevel.allCases {
            let ratio = Double(speed.backswingFrames) / Double(speed.downswingFrames)
            #expect(abs(ratio - 3.0) < 0.01, "Speed \(speed.displayName) should have 3:1 ratio, got \(ratio)")
        }
    }

    @Test("totalTime equals (backswing + downswing) / 30fps")
    func totalTimeCalculation() {
        for speed in SpeedLevel.allCases {
            let expected = Double(speed.backswingFrames + speed.downswingFrames) / 30.0
            #expect(abs(speed.totalTime - expected) < 0.0001, "\(speed.displayName) totalTime mismatch")
        }
    }

    @Test("BPM equals 60 / totalTime rounded")
    func bpmCalculation() {
        for speed in SpeedLevel.allCases {
            let expected = Int(round(60.0 / speed.totalTime))
            #expect(speed.bpm == expected, "\(speed.displayName) BPM: expected \(expected), got \(speed.bpm)")
        }
    }

    @Test("Specific frame counts: beginner2=33/11, standard=21/7, fast=18/6")
    func specificFrameCounts() {
        #expect(SpeedLevel.beginner2.backswingFrames == 33)
        #expect(SpeedLevel.beginner2.downswingFrames == 11)
        #expect(SpeedLevel.standard.backswingFrames == 21)
        #expect(SpeedLevel.standard.downswingFrames == 7)
        #expect(SpeedLevel.fast.backswingFrames == 18)
        #expect(SpeedLevel.fast.downswingFrames == 6)
    }

    @Test("allCases has 6 speed levels")
    func allCasesCount() {
        #expect(SpeedLevel.allCases.count == 6)
    }

    @Test("displayName is non-empty for all levels")
    func displayNameNonEmpty() {
        for speed in SpeedLevel.allCases {
            #expect(!speed.displayName.isEmpty)
        }
    }

    @Test("shortName is non-empty for all levels")
    func shortNameNonEmpty() {
        for speed in SpeedLevel.allCases {
            #expect(!speed.shortName.isEmpty)
        }
    }

    @Test("tourTempoNotation format is backswing/downswing")
    func tourTempoNotation() {
        #expect(SpeedLevel.standard.tourTempoNotation == "21/7")
        #expect(SpeedLevel.fast.tourTempoNotation == "18/6")
        #expect(SpeedLevel.beginner2.tourTempoNotation == "33/11")
    }

    @Test("Speed levels are ordered from slowest to fastest")
    func speedOrdering() {
        let speeds = SpeedLevel.allCases
        for i in 0 ..< speeds.count - 1 {
            #expect(
                speeds[i].totalTime > speeds[i + 1].totalTime,
                "\(speeds[i].displayName) should be slower than \(speeds[i + 1].displayName)"
            )
        }
    }
}

// MARK: - TempoPreset Tests

@Suite("TempoPreset")
struct TempoPresetTests {
    @Test("3:1 ratio preset uses exact SpeedLevel frame counts")
    func threeToOneUsesExactFrames() {
        let preset = TempoPreset(
            name: "Test",
            icon: "test",
            category: .driver,
            ratio: 3.0,
            speedLevel: .standard
        )
        #expect(preset.backswingFrames == SpeedLevel.standard.backswingFrames)
        #expect(preset.downswingFrames == SpeedLevel.standard.downswingFrames)
    }

    @Test("3:1 ratio preset ratioDisplay is '3:1'")
    func threeToOneRatioDisplay() {
        let preset = TempoPreset(
            name: "Test",
            icon: "test",
            category: .driver,
            ratio: 3.0,
            speedLevel: .standard
        )
        #expect(preset.ratioDisplay == "3:1")
    }

    @Test("2:1 ratio preset recalculates frames proportionally")
    func twoToOneRecalculates() {
        let preset = TempoPreset(
            name: "Pitch",
            icon: "test",
            category: .shortGame,
            ratio: 2.0,
            speedLevel: .slow // 27/9 = 36 total frames
        )
        // 2:1 ratio: backswing = round(36 * 2/3) = 24, downswing = round(36 * 1/3) = 12
        #expect(preset.backswingFrames == 24)
        #expect(preset.downswingFrames == 12)
    }

    @Test("2:1 ratio preset ratioDisplay is '2:1'")
    func twoToOneRatioDisplay() {
        let preset = TempoPreset(
            name: "Pitch",
            icon: "test",
            category: .shortGame,
            ratio: 2.0,
            speedLevel: .slow
        )
        #expect(preset.ratioDisplay == "2:1")
    }

    @Test("totalSwingTime equals backswingTime + downswingTime")
    func totalSwingTimeConsistency() {
        for preset in TempoPreset.defaultPresets {
            let sum = preset.backswingTime + preset.downswingTime
            #expect(
                abs(preset.totalSwingTime - sum) < 0.0001,
                "\(preset.name) totalSwingTime inconsistent"
            )
        }
    }

    @Test("BPM equals 60 / totalSwingTime rounded")
    func bpmCalculation() {
        for preset in TempoPreset.defaultPresets {
            let expected = Int(round(60.0 / preset.totalSwingTime))
            #expect(preset.bpm == expected, "\(preset.name) BPM mismatch")
        }
    }

    @Test("backswingTime and downswingTime derived from frames at 30fps")
    func timingFromFrames() {
        let preset = TempoPreset(
            name: "Test",
            icon: "test",
            category: .irons,
            ratio: 3.0,
            speedLevel: .standard
        )
        #expect(abs(preset.backswingTime - Double(21) / 30.0) < 0.0001)
        #expect(abs(preset.downswingTime - Double(7) / 30.0) < 0.0001)
    }
}

// MARK: - Default Presets Tests

@Suite("Default Presets")
struct DefaultPresetsTests {
    @Test("6 default presets")
    func defaultPresetsCount() {
        #expect(TempoPreset.defaultPresets.count == 6)
    }

    @Test("First default preset is Driver with 3:1 ratio and standard speed")
    func firstPresetIsDriver() {
        let first = TempoPreset.defaultPresets[0]
        #expect(first.name == "Driver")
        #expect(first.ratio == 3.0)
        #expect(first.speedLevel == .standard)
        #expect(first.category == .driver)
    }

    @Test("Pitch preset has 2:1 ratio and slow speed")
    func pitchPreset() {
        let pitch = TempoPreset.defaultPresets.first { $0.name == "Pitch" }
        #expect(pitch != nil)
        #expect(pitch?.ratio == 2.0)
        #expect(pitch?.speedLevel == .slow)
        #expect(pitch?.category == .shortGame)
    }

    @Test("4 watch presets (subset of defaults)")
    func watchPresetsCount() {
        #expect(TempoPreset.watchPresets.count == 4)
    }

    @Test("Watch presets match defaults on name, ratio, speedLevel, and category")
    func watchPresetsMatchDefaults() {
        for watchPreset in TempoPreset.watchPresets {
            let matching = TempoPreset.defaultPresets.first { $0.name == watchPreset.name }
            #expect(matching != nil, "\(watchPreset.name) not found in defaults")
            #expect(matching?.ratio == watchPreset.ratio, "\(watchPreset.name) ratio mismatch")
            #expect(matching?.speedLevel == watchPreset.speedLevel, "\(watchPreset.name) speedLevel mismatch")
            #expect(matching?.category == watchPreset.category, "\(watchPreset.name) category mismatch")
        }
    }

    @Test("All presets have unique IDs")
    func uniqueIDs() {
        let ids = TempoPreset.defaultPresets.map(\.id)
        #expect(Set(ids).count == ids.count, "Preset IDs should be unique")
    }
}

// MARK: - TempoBeat Tests

@Suite("TempoBeat")
struct TempoBeatTests {
    @Test("Labels: none='', start='START', top='TOP', impact='HIT'")
    func labels() {
        #expect(TempoBeat.none.label == "")
        #expect(TempoBeat.start.label == "START")
        #expect(TempoBeat.top.label == "TOP")
        #expect(TempoBeat.impact.label == "HIT")
    }

    @Test("Descriptions: non-none beats have non-empty descriptions")
    func descriptions() {
        #expect(TempoBeat.none.description == "")
        #expect(!TempoBeat.start.description.isEmpty)
        #expect(!TempoBeat.top.description.isEmpty)
        #expect(!TempoBeat.impact.description.isEmpty)
    }

    @Test("Raw values: none=0, start=1, top=2, impact=3")
    func rawValues() {
        #expect(TempoBeat.none.rawValue == 0)
        #expect(TempoBeat.start.rawValue == 1)
        #expect(TempoBeat.top.rawValue == 2)
        #expect(TempoBeat.impact.rawValue == 3)
    }

    @Test("CaseIterable has 4 cases")
    func allCasesCount() {
        #expect(TempoBeat.allCases.count == 4)
    }
}

// MARK: - ShotCategory Tests

@Suite("ShotCategory")
struct ShotCategoryTests {
    @Test("CaseIterable has 6 categories")
    func allCasesCount() {
        #expect(ShotCategory.allCases.count == 6)
    }

    @Test("All categories have non-empty icons")
    func iconsNonEmpty() {
        for category in ShotCategory.allCases {
            #expect(!category.icon.isEmpty, "\(category.rawValue) has empty icon")
        }
    }

    @Test("Known raw values")
    func rawValues() {
        #expect(ShotCategory.driver.rawValue == "Driver")
        #expect(ShotCategory.woods.rawValue == "Fairway Woods")
        #expect(ShotCategory.irons.rawValue == "Irons")
        #expect(ShotCategory.wedges.rawValue == "Wedges")
        #expect(ShotCategory.shortGame.rawValue == "Short Game")
        #expect(ShotCategory.putting.rawValue == "Putting")
    }
}
