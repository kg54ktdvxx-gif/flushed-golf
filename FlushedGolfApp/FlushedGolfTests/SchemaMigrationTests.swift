// MARK: - SchemaMigrationTests.swift

// FlushedGolf - A store written before the versioned schema opens with every swing intact
//
// Stage 8 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026). `Fixtures/SchemaV1.store` was written
// by the app's own model classes as they were before `FlushedSchema` (the one-off
// `MakeV1StoreFixture`, run once on 18 Nov and then removed): three swings with known values, and
// one record of each type version 2 drops. Broken once on purpose: see the session log.

@testable import FlushedGolf
import Foundation
import SQLite3
import SwiftData
import Testing

@MainActor
@Suite("Schema migration")
struct SchemaMigrationTests {
    /// Each test works on its own copy, so the fixture is never changed
    private func copyOfFixture(_ name: String = "SchemaV1") throws -> URL {
        let source = try #require(Bundle(for: FixtureBundle.self).url(forResource: name, withExtension: "store"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    /// The tables in the SQLite file, read directly rather than through SwiftData. Opened for writing:
    /// a store in WAL mode with no -shm file beside it (a fresh copy) cannot be opened read-only
    private func tables(in store: URL) throws -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(store.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type = 'table'", -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            names.insert(String(cString: sqlite3_column_text(statement, 0)))
        }
        return names
    }

    @Test("The fixture is a version 1 store with all six types")
    func fixtureIsVersionOne() throws {
        let store = try copyOfFixture()
        let names = try tables(in: store)
        for table in ["ZRECORDEDSWING", "ZPROSWING", "ZPROGOLFER", "ZPRACTICESESSION", "ZRANGESHOT", "ZFITTINGSESSION"] {
            #expect(names.contains(table), "\(table) in the fixture")
        }
    }

    @Test("A version 1 store opens with every swing as it was")
    func swingsSurvive() throws {
        let store = try copyOfFixture()
        let container = try ModelContainer.flushedGolf(url: store)
        let swings = try ModelContext(container).fetch(
            FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)])
        )
        #expect(swings.map(\.id.uuidString) == [
            "00000000-0000-0000-0000-00000000000A",
            "00000000-0000-0000-0000-00000000000B",
            "00000000-0000-0000-0000-00000000000C",
        ])
        guard swings.count == 3 else { return }

        let a = swings[0]
        #expect(a.videoFileName == "fixture_a.mov")
        #expect(a.recordedAt == Date(timeIntervalSince1970: 1_794_883_800))
        #expect(a.frameRate == 240)
        #expect(a.duration == 10)
        #expect(a.resolutionWidth == 1920)
        #expect(a.resolutionHeight == 1080)
        #expect(a.fileSize == 123_456)
        #expect(a.codec == "hvc1")
        #expect(a.thumbnail == Data([1, 2, 3]))
        #expect(a.metrics == Data(#"{"tempo":3.3}"#.utf8))
        #expect(a.analysisCache == Data(repeating: 7, count: 2048))
        #expect(a.pipelineMetricsData == Data([4, 5]))
        #expect(a.audioImpactTimeValue == 797)
        #expect(a.audioImpactTimeTimescale == 240)
        #expect(a.audioImpactConfidence == 0.9)
        #expect(a.club == "7i")
        #expect(a.location == "Range")
        #expect(a.notes == "first")
        #expect(a.cameraAngle == "dtl")
        #expect(a.isFavorite)
        #expect(!a.isSample)
        #expect(a.annotationsData == Data([9]))
        #expect(a.previewData == Data([8]))

        let b = swings[1]
        #expect(b.videoFileName == "fixture_b.mov")
        #expect(b.frameRate == 120)
        #expect(b.duration == 5.5)
        #expect(b.codec == "avc1")
        #expect(b.cameraAngle == "face_on")
        #expect(b.isSample)
        #expect(!b.isFavorite)
        #expect(b.analysisCache == nil)

        let c = swings[2]
        #expect(c.videoFileName == "fixture_c.mov")
        #expect(c.recordedAt == Date(timeIntervalSince1970: 1_794_900_000))
        #expect(c.notes == nil)
    }

    @Test("Opening a version 1 store removes the five dropped types' records and keeps the swings' table")
    func droppedTypesAreGone() throws {
        let store = try copyOfFixture()
        do {
            let container = try ModelContainer.flushedGolf(url: store)
            _ = try ModelContext(container).fetchCount(FetchDescriptor<RecordedSwing>())
        }
        let names = try tables(in: store)
        #expect(names.contains("ZRECORDEDSWING"))
        for table in ["ZPROSWING", "ZPROGOLFER", "ZPRACTICESESSION", "ZRANGESHOT", "ZFITTINGSESSION"] {
            #expect(!names.contains(table), "\(table) removed")
        }
    }

    @Test("A moved store opens again at version 2, and a new store starts there")
    func reopenAndNew() throws {
        let store = try copyOfFixture()
        do { _ = try ModelContainer.flushedGolf(url: store) }
        let again = try ModelContainer.flushedGolf(url: store)
        #expect(try ModelContext(again).fetchCount(FetchDescriptor<RecordedSwing>()) == 3)

        let fresh = try ModelContainer.flushedGolf(inMemory: true)
        let context = ModelContext(fresh)
        context.insert(RecordedSwing(videoURL: URL(fileURLWithPath: "/x/new.mov"), frameRate: 240, duration: 3))
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<RecordedSwing>()) == 1)
    }

    /// 19 Nov 2026: hand-signed builds had the app group and Xcode-signed builds didn't, so they
    /// opened different stores. The app now declares the group and names it.
    @Test("The app's store is in the app group's folder")
    func storeIsInTheAppGroup() throws {
        let group = try #require(
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ModelContainer.appGroup),
            "The app is signed with its app group (FlushedGolf.entitlements)"
        )
        let configuration = ModelContainer.storeConfiguration(schema: Schema(versionedSchema: FlushedSchemaV5.self))
        #expect(configuration.url.standardizedFileURL.path.hasPrefix(group.standardizedFileURL.path),
                "\(configuration.url.path) is in \(group.path)")
        #expect(configuration.url.lastPathComponent == "default.store")
    }

    // MARK: Version 2 to 3 (20 Nov 2026): a swing gains `feelCall`

    /// The columns of the swings' table, read from the SQLite file itself
    private func swingColumns(in store: URL) throws -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(store.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(ZRECORDEDSWING)", -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            names.insert(String(cString: sqlite3_column_text(statement, 1)))
        }
        return names
    }

    @Test("The version 2 fixture was written before a swing had a call")
    func versionTwoFixtureHasNoCall() throws {
        let store = try copyOfFixture("SchemaV2")
        let columns = try swingColumns(in: store)
        #expect(columns.contains("ZISFAVORITE"))
        #expect(!columns.contains("ZFEELCALL"), "the fixture is from before the field")
        #expect(try tables(in: store).contains("ZPROSWING") == false, "and after the five types went")
    }

    @Test("A version 2 store opens with every swing as it was, and no call on any")
    func versionTwoSwingsSurvive() throws {
        let store = try copyOfFixture("SchemaV2")
        let container = try ModelContainer.flushedGolf(url: store)
        let swings = try ModelContext(container).fetch(
            FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)])
        )
        #expect(swings.map(\.id.uuidString) == [
            "00000000-0000-0000-0000-00000000002A",
            "00000000-0000-0000-0000-00000000002B",
            "00000000-0000-0000-0000-00000000002C",
        ])
        guard swings.count == 3 else { return }

        let a = swings[0]
        #expect(a.videoFileName == "v2_a.mov")
        #expect(a.recordedAt == Date(timeIntervalSince1970: 1_795_000_000))
        #expect(a.frameRate == 240)
        #expect(a.duration == 10)
        #expect(a.resolutionWidth == 1920)
        #expect(a.resolutionHeight == 1080)
        #expect(a.fileSize == 654_321)
        #expect(a.codec == "hvc1")
        #expect(a.thumbnail == Data([1, 2, 3]))
        #expect(a.metrics == Data(#"{"tempo":3.5}"#.utf8))
        #expect(a.analysisCache == Data(repeating: 7, count: 2048))
        #expect(a.pipelineMetricsData == Data([4, 5]))
        #expect(a.poses == Data([11]))
        #expect(a.clubs == Data([12]))
        #expect(a.phases == Data([13]))
        #expect(a.balls == Data([14]))
        #expect(a.poses3D == Data([15]))
        #expect(a.fusedImpactData == Data([16]))
        #expect(a.audioImpactTimeValue == 797)
        #expect(a.audioImpactTimeTimescale == 240)
        #expect(a.audioImpactConfidence == 0.9)
        #expect(a.club == "Irons (4i - 9i)")
        #expect(a.location == "Range")
        #expect(a.notes == "kept")
        #expect(a.cameraAngle == "dtl")
        #expect(a.isFavorite)
        #expect(!a.isSample)
        #expect(a.annotationsData == Data([9]))
        #expect(a.previewData == Data([8]))

        #expect(swings[1].videoFileName == "v2_b.mov")
        #expect(swings[1].frameRate == 120)
        #expect(swings[1].cameraAngle == "face_on")
        #expect(swings[1].isSample)
        #expect(swings[2].recordedAt == Date(timeIntervalSince1970: 1_795_001_200))

        for swing in swings {
            #expect(swing.feelCall == nil, "a swing saved before the field has no call")
        }
    }

    @Test("A moved version 2 store has the new column, keeps a call, and opens again")
    func versionTwoStoreTakesACall() throws {
        let store = try copyOfFixture("SchemaV2")
        do {
            let container = try ModelContainer.flushedGolf(url: store)
            let context = ModelContext(container)
            let swings = try context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
            try #require(swings.count == 3)
            swings[0].feelCall = "good"
            try context.save()
            // Read while the store is open, as the version 1 test does: straight after it closes
            // the file could not be opened
            #expect(try swingColumns(in: store).contains("ZFEELCALL"))
        }
        let again = try ModelContainer.flushedGolf(url: store)
        let swings = try ModelContext(again).fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
        #expect(swings.map(\.feelCall) == ["good", nil, nil])
        #expect(swings.count == 3)
    }

    @Test("A version 1 store reaches version 3 in one opening")
    func versionOneReachesThree() throws {
        let store = try copyOfFixture()
        let container = try ModelContainer.flushedGolf(url: store)
        let swings = try ModelContext(container).fetch(FetchDescriptor<RecordedSwing>())
        #expect(swings.count == 3)
        #expect(swings.allSatisfy { $0.feelCall == nil })
        #expect(try swingColumns(in: store).contains("ZFEELCALL"))
    }

    // MARK: Version 3 to 4 (1 Dec 2026): a training focus, a new type

    @Test("The version 3 fixture was written before the training focus")
    func versionThreeFixtureHasNoFocus() throws {
        let store = try copyOfFixture("SchemaV3")
        #expect(try swingColumns(in: store).contains("ZFEELCALL"))
        #expect(try tables(in: store).contains("ZTRAININGFOCUS") == false, "the fixture is from before the type")
    }

    @Test("A version 3 store opens with every swing as it was, and no focus")
    func versionThreeSwingsSurvive() throws {
        let store = try copyOfFixture("SchemaV3")
        let container = try ModelContainer.flushedGolf(url: store)
        let context = ModelContext(container)
        let swings = try context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
        #expect(swings.map(\.id.uuidString) == [
            "00000000-0000-0000-0000-00000000003A",
            "00000000-0000-0000-0000-00000000003B",
            "00000000-0000-0000-0000-00000000003C",
        ])
        guard swings.count == 3 else { return }
        let a = swings[0]
        #expect(a.videoFileName == "v3_a.mov")
        #expect(a.recordedAt == Date(timeIntervalSince1970: 1_796_000_000))
        #expect(a.frameRate == 240)
        #expect(a.fileSize == 765_432)
        #expect(a.codec == "hvc1")
        #expect(a.thumbnail == Data([1, 2, 3]))
        #expect(a.metrics == Data(#"{"tempo":3.0}"#.utf8))
        #expect(a.analysisCache == Data(repeating: 7, count: 2048))
        #expect(a.club == "Driver")
        #expect(a.cameraAngle == "dtl")
        #expect(a.isFavorite)
        #expect(a.annotationsData == Data([9]))
        #expect(a.previewData == Data([8]))
        #expect(swings.map(\.feelCall) == ["good", "not", nil])
        #expect(swings[1].cameraAngle == "face_on")
        #expect(try context.fetchCount(FetchDescriptor<TrainingFocus>()) == 0)
    }

    @Test("A moved version 3 store keeps a focus, and opens again")
    func versionThreeStoreTakesAFocus() throws {
        let store = try copyOfFixture("SchemaV3")
        let setAt = Date(timeIntervalSince1970: 1_796_100_000)
        do {
            let container = try ModelContainer.flushedGolf(url: store)
            let context = ModelContext(container)
            context.insert(TrainingFocus(focus: .tempoQuick, drill: .countIt, setAt: setAt, baselineMet: 4, baselineJudged: 10))
            try context.save()
            #expect(try tables(in: store).contains("ZTRAININGFOCUS"))
        }
        let again = try ModelContainer.flushedGolf(url: store)
        let context = ModelContext(again)
        let focuses = try context.fetch(FetchDescriptor<TrainingFocus>())
        #expect(focuses.count == 1)
        #expect(focuses.first?.focus == .tempoQuick)
        #expect(focuses.first?.drill == .countIt)
        #expect(focuses.first?.setAt == setAt)
        #expect(focuses.first?.baselineMet == 4)
        #expect(focuses.first?.baselineJudged == 10)
        #expect(focuses.first?.isActive == true)
        #expect(try context.fetchCount(FetchDescriptor<RecordedSwing>()) == 3)
    }

    @Test("A version 1 store reaches version 4 in one opening")
    func versionOneReachesFour() throws {
        let store = try copyOfFixture()
        let container = try ModelContainer.flushedGolf(url: store)
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<RecordedSwing>()) == 3)
        #expect(try context.fetchCount(FetchDescriptor<TrainingFocus>()) == 0)
        #expect(try tables(in: store).contains("ZTRAININGFOCUS"))
    }

    // MARK: Version 4 to 5 (1 Dec 2026): a swing keeps why its analysis failed

    @Test("The version 4 fixture was written before a swing kept a failure")
    func versionFourFixtureHasNoFailure() throws {
        let store = try copyOfFixture("SchemaV4")
        let columns = try swingColumns(in: store)
        #expect(columns.contains("ZFEELCALL"))
        #expect(!columns.contains("ZANALYSISFAILURE"), "the fixture is from before the field")
        #expect(try tables(in: store).contains("ZTRAININGFOCUS"))
    }

    @Test("A version 4 store opens with every swing and focus as they were, and no failure")
    func versionFourSurvives() throws {
        let store = try copyOfFixture("SchemaV4")
        let container = try ModelContainer.flushedGolf(url: store)
        let context = ModelContext(container)
        let swings = try context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
        #expect(swings.map(\.id.uuidString) == [
            "00000000-0000-0000-0000-00000000004A",
            "00000000-0000-0000-0000-00000000004B",
            "00000000-0000-0000-0000-00000000004C",
        ])
        guard swings.count == 3 else { return }
        let a = swings[0]
        #expect(a.videoFileName == "v4_a.mov")
        #expect(a.recordedAt == Date(timeIntervalSince1970: 1_796_200_000))
        #expect(a.fileSize == 876_543)
        #expect(a.thumbnail == Data([1, 2, 3]))
        #expect(a.analysisCache == Data(repeating: 7, count: 2048))
        #expect(a.club == "Irons (4i - 9i)")
        #expect(a.isFavorite)
        #expect(a.previewData == Data([8]))
        #expect(swings.map(\.feelCall) == ["good", "not", nil])
        #expect(swings.allSatisfy { $0.analysisFailure == nil }, "a swing saved before the field has no failure")
        let focuses = try context.fetch(FetchDescriptor<TrainingFocus>(sortBy: [SortDescriptor(\.setAt)]))
        #expect(focuses.map(\.focusRaw) == ["overTheTop", "tempoQuick"])
        #expect(focuses.map(\.isActive) == [false, true])
        #expect(focuses.last?.baselineMet == 4)
        #expect(focuses.first?.endReason == "replaced")
    }

    @Test("A moved version 4 store keeps a failure, and opens again")
    func versionFourStoreTakesAFailure() throws {
        let store = try copyOfFixture("SchemaV4")
        do {
            let container = try ModelContainer.flushedGolf(url: store)
            let context = ModelContext(container)
            let swings = try context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
            try #require(swings.count == 3)
            swings[2].analysisFailure = "The video couldn't be read."
            try context.save()
            #expect(try swingColumns(in: store).contains("ZANALYSISFAILURE"))
        }
        let again = try ModelContainer.flushedGolf(url: store)
        let swings = try ModelContext(again).fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.videoFileName)]))
        #expect(swings.map(\.analysisFailure) == [nil, nil, "The video couldn't be read."])
    }

    @Test("A version 1 store reaches version 5 in one opening")
    func versionOneReachesFive() throws {
        let store = try copyOfFixture()
        let container = try ModelContainer.flushedGolf(url: store)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<RecordedSwing>()) == 3)
        #expect(try swingColumns(in: store).contains("ZANALYSISFAILURE"))
    }
}

/// Finds the test bundle, where the fixture is
private final class FixtureBundle {}
