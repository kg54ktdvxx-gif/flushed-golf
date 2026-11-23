// MARK: - LibraryRecoveryTests.swift

// FlushedGolf - Which videos come back to the library, with what they remember
//
// 19 Nov 2026: the phone's store was lost and its videos were not (`LibraryRecovery`). These
// check which files count as swing videos with no swing, the time each gets back, and what an
// older store remembers, read from the stage 8 fixture without changing it.

@testable import FlushedGolf
import Foundation
import Testing

@MainActor
@Suite("Library recovery")
struct LibraryRecoveryTests {
    private func folder(with names: [String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in names {
            try Data([0]).write(to: folder.appendingPathComponent(name))
        }
        return folder
    }

    @Test("Only swing videos no swing points to come back, oldest first")
    func missingVideos() throws {
        let folder = try folder(with: [
            "import_1794905142.936637.mov",
            "swing_1794900000.5.mov",
            "auto_swing_1794800000.mov",
            "import_1794999999.mov", // a swing points to it
            "other.mov", // not a name the app gives a swing
            "import_1794990000.json", // not a video
        ])
        let found = LibraryRecovery.missing(in: folder, known: ["import_1794999999.mov"]).map(\.lastPathComponent)
        #expect(found == ["auto_swing_1794800000.mov", "swing_1794900000.5.mov", "import_1794905142.936637.mov"])
    }

    @Test("A video gets back the time in its name")
    func savedDates() {
        let date = LibraryRecovery.savedDate(of: URL(fileURLWithPath: "/x/import_1794905142.936637.mov"))
        #expect(date == Date(timeIntervalSince1970: 1_794_905_142.936637))
        let trimmed = LibraryRecovery.savedDate(of: URL(fileURLWithPath: "/x/auto_swing_1794800000.trimmed.mov"))
        #expect(trimmed == Date(timeIntervalSince1970: 1_794_800_000))
    }

    @Test("An older store's club, view and favourite are read without changing it")
    func rememberedFromOlderStore() throws {
        let fixture = try #require(Bundle(for: RecoveryFixtureBundle.self).url(forResource: "SchemaV1", withExtension: "store"))
        let before = try Data(contentsOf: fixture)
        let memory = LibraryRecovery.remembered(in: fixture)
        #expect(memory.count == 3)
        #expect(memory["fixture_a.mov"] == LibraryRecovery.Remembered(club: "7i", cameraAngle: "dtl", isFavorite: true))
        #expect(memory["fixture_b.mov"]?.cameraAngle == "face_on")
        #expect(memory["fixture_b.mov"]?.isFavorite == false)
        #expect(try Data(contentsOf: fixture) == before, "the store is unchanged")
    }

    @Test("No older store, nothing remembered")
    func noOlderStore() {
        #expect(LibraryRecovery.remembered(in: URL(fileURLWithPath: "/nonexistent/default.store")).isEmpty)
    }
}

/// Finds the test bundle, where the fixture is
private final class RecoveryFixtureBundle {}
