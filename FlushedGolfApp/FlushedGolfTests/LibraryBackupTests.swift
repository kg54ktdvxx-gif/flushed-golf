@testable import FlushedGolf
import FlushedGolfCore
import SwiftData
import XCTest

/// A backup of the library in a folder (LibraryBackup.swift; audit A9, 8 Dec 2026).
///
/// These tests run inside the app, so they never touch its library or its videos: the library
/// they back up is in memory, and its videos are made-up files in a temporary folder.
@MainActor
final class LibraryBackupTests: XCTestCase {
    private var root: URL!
    private var videos: URL!
    private var place: URL!
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-tests-\(UUID().uuidString)", isDirectory: true)
        videos = root.appendingPathComponent("Documents", isDirectory: true)
        place = root.appendingPathComponent("Chosen", isDirectory: true)
        try FileManager.default.createDirectory(at: videos, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        container = try ModelContainer.flushedGolf(inMemory: true)
        context = ModelContext(container)
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: Helpers

    private let made = Date(timeIntervalSince1970: 1_796_740_200) // a fixed moment

    /// A swing with every stored field set to something of its own, and its video in `videos`
    @discardableResult
    private func addSwing(_ number: UInt8, withVideo: Bool = true) throws -> RecordedSwing {
        let name = "swing_\(number).mov"
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/nowhere/\(name)"), frameRate: 240, duration: 3 + Double(number))
        swing.thumbnail = Data([number, 1])
        swing.resolutionWidth = 1080
        swing.resolutionHeight = 1920
        swing.fileSize = 1000 + Int64(number)
        swing.codec = "hvc1"
        swing.poses = Data([number, 2])
        swing.clubs = Data([number, 3])
        swing.phases = Data([number, 4])
        swing.balls = Data([number, 5])
        swing.poses3D = Data([number, 6])
        swing.metrics = Data([number, 7])
        // Larger than a store keeps in its own file, so the store's side folder is backed up too
        swing.analysisCache = Data(repeating: number, count: 300_000)
        swing.pipelineMetricsData = Data([number, 8])
        swing.audioImpactTimeValue = 1200 + Int64(number)
        swing.audioImpactTimeTimescale = 600
        swing.audioImpactConfidence = 0.5
        swing.fusedImpactData = Data([number, 9])
        swing.recordedAt = made.addingTimeInterval(-3600 * Double(number))
        swing.club = "Irons"
        swing.location = "Range"
        swing.notes = "Note \(number)"
        swing.cameraAngle = "dtl"
        swing.isFavorite = number.isMultiple(of: 2)
        swing.annotationsData = Data([number, 10])
        swing.previewData = Data([number, 11])
        swing.isSample = false
        swing.feelCall = "good"
        swing.analysisFailure = number == 3 ? "noSwing" : nil
        context.insert(swing)
        if withVideo {
            try Data(repeating: number, count: 2000).write(to: videos.appendingPathComponent(name))
        }
        try context.save()
        return swing
    }

    private func contents(of folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// The swings in a backup's store, oldest first
    private func swings(inBackup folder: URL) throws -> [RecordedSwing] {
        let store = folder.appendingPathComponent(LibraryBackup.libraryFolder).appendingPathComponent(LibraryBackup.storeName)
        let backup = try ModelContainer.flushedGolf(url: store)
        let read = ModelContext(backup)
        let found = try read.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt)]))
        // The records are read while the store is open
        return found.map { LibraryBackup.copy(of: $0) }
    }

    private func assertSame(_ a: RecordedSwing, _ b: RecordedSwing, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.id, b.id, file: file, line: line)
        XCTAssertEqual(a.videoFileName, b.videoFileName, file: file, line: line)
        XCTAssertEqual(a.thumbnail, b.thumbnail, file: file, line: line)
        XCTAssertEqual(a.frameRate, b.frameRate, file: file, line: line)
        XCTAssertEqual(a.duration, b.duration, file: file, line: line)
        XCTAssertEqual(a.resolutionWidth, b.resolutionWidth, file: file, line: line)
        XCTAssertEqual(a.resolutionHeight, b.resolutionHeight, file: file, line: line)
        XCTAssertEqual(a.fileSize, b.fileSize, file: file, line: line)
        XCTAssertEqual(a.codec, b.codec, file: file, line: line)
        XCTAssertEqual(a.poses, b.poses, file: file, line: line)
        XCTAssertEqual(a.clubs, b.clubs, file: file, line: line)
        XCTAssertEqual(a.phases, b.phases, file: file, line: line)
        XCTAssertEqual(a.balls, b.balls, file: file, line: line)
        XCTAssertEqual(a.poses3D, b.poses3D, file: file, line: line)
        XCTAssertEqual(a.metrics, b.metrics, file: file, line: line)
        XCTAssertEqual(a.analysisCache, b.analysisCache, file: file, line: line)
        XCTAssertEqual(a.pipelineMetricsData, b.pipelineMetricsData, file: file, line: line)
        XCTAssertEqual(a.audioImpactTimeValue, b.audioImpactTimeValue, file: file, line: line)
        XCTAssertEqual(a.audioImpactTimeTimescale, b.audioImpactTimeTimescale, file: file, line: line)
        XCTAssertEqual(a.audioImpactConfidence, b.audioImpactConfidence, file: file, line: line)
        XCTAssertEqual(a.fusedImpactData, b.fusedImpactData, file: file, line: line)
        XCTAssertEqual(a.recordedAt, b.recordedAt, file: file, line: line)
        XCTAssertEqual(a.club, b.club, file: file, line: line)
        XCTAssertEqual(a.location, b.location, file: file, line: line)
        XCTAssertEqual(a.notes, b.notes, file: file, line: line)
        XCTAssertEqual(a.cameraAngle, b.cameraAngle, file: file, line: line)
        XCTAssertEqual(a.isFavorite, b.isFavorite, file: file, line: line)
        XCTAssertEqual(a.annotationsData, b.annotationsData, file: file, line: line)
        XCTAssertEqual(a.previewData, b.previewData, file: file, line: line)
        XCTAssertEqual(a.isSample, b.isSample, file: file, line: line)
        XCTAssertEqual(a.feelCall, b.feelCall, file: file, line: line)
        XCTAssertEqual(a.analysisFailure, b.analysisFailure, file: file, line: line)
    }

    // MARK: Every field

    /// A field added to the library and not to the backup's lists would be left out of every
    /// backup without a word. The copy routines are written from these lists.
    func testTheBackupKnowsEveryFieldTheLibraryStores() throws {
        let schema = Schema(versionedSchema: FlushedSchemaV5.self)
        let swing = try XCTUnwrap(schema.entities.first { $0.name == "RecordedSwing" })
        let focus = try XCTUnwrap(schema.entities.first { $0.name == "TrainingFocus" })
        XCTAssertEqual(Set(swing.storedProperties.map(\.name)), LibraryBackup.swingFields)
        XCTAssertEqual(Set(focus.storedProperties.map(\.name)), LibraryBackup.focusFields)
        XCTAssertEqual(schema.entities.count, 2, "a new kind of record needs its own copy in LibraryBackup")
    }

    // MARK: Making a backup

    func testABackupHoldsEverySwingItsVideoAndTheFocus() async throws {
        let first = try addSwing(1)
        let second = try addSwing(2)
        let third = try addSwing(3)
        let focus = TrainingFocus(focus: .overTheTop, drill: nil, setAt: made.addingTimeInterval(-86_400), baselineMet: 2, baselineJudged: 7)
        focus.endedAt = made
        focus.endReason = "done"
        context.insert(focus)
        try context.save()

        var steps: [Double] = []
        let result = try await LibraryBackup.backUp(
            from: context, videos: videos, to: place, now: made, appVersion: "1.0.8",
            progress: { steps.append($0) }
        )

        XCTAssertEqual(contents(of: place), [result.folder.lastPathComponent], "one finished folder, and no partial one")
        XCTAssertEqual(result.folder.lastPathComponent, LibraryBackup.folderName(madeAt: made))
        XCTAssertEqual(result.swings, 3)
        XCTAssertEqual(result.videosMissing, 0)
        XCTAssertEqual(steps.last, 1)
        XCTAssertEqual(steps, steps.sorted())

        let info = try XCTUnwrap(LibraryBackup.info(of: result.folder))
        XCTAssertEqual(info, LibraryBackup.Info(format: 1, libraryVersion: 5, madeAt: made, swings: 3, videosMissing: 0, appVersion: "1.0.8"))

        XCTAssertEqual(contents(of: result.folder.appendingPathComponent(LibraryBackup.videosFolder)), ["swing_1.mov", "swing_2.mov", "swing_3.mov"])
        for number in [UInt8(1), 2, 3] {
            let copied = try Data(contentsOf: result.folder.appendingPathComponent("Videos/swing_\(number).mov"))
            XCTAssertEqual(copied, Data(repeating: number, count: 2000))
        }

        let stored = try swings(inBackup: result.folder)
        XCTAssertEqual(stored.count, 3)
        // Oldest first: the third swing was filmed earliest
        assertSame(stored[0], third)
        assertSame(stored[1], second)
        assertSame(stored[2], first)

        let store = result.folder.appendingPathComponent(LibraryBackup.libraryFolder).appendingPathComponent(LibraryBackup.storeName)
        let backup = try ModelContainer.flushedGolf(url: store)
        let focuses = try ModelContext(backup).fetch(FetchDescriptor<TrainingFocus>())
        XCTAssertEqual(focuses.count, 1)
        XCTAssertEqual(focuses.first?.id, focus.id)
        XCTAssertEqual(focuses.first?.focusRaw, "overTheTop")
        XCTAssertEqual(focuses.first?.setAt, focus.setAt)
        XCTAssertEqual(focuses.first?.endedAt, made)
        XCTAssertEqual(focuses.first?.endReason, "done")
        XCTAssertNil(focuses.first?.drillRaw)
        XCTAssertEqual(focuses.first?.baselineMet, 2)
        XCTAssertEqual(focuses.first?.baselineJudged, 7)
    }

    func testABackupLeavesTheLibraryAndItsVideosAsTheyWere() async throws {
        try addSwing(1)
        try addSwing(2)
        _ = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<RecordedSwing>()), 2)
        XCTAssertFalse(context.hasChanges)
        XCTAssertEqual(contents(of: videos), ["swing_1.mov", "swing_2.mov"])
    }

    func testASwingWhoseVideoIsGoneIsBackedUpAndCounted() async throws {
        try addSwing(1)
        try addSwing(2, withVideo: false)

        let result = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)

        XCTAssertEqual(result.swings, 2)
        XCTAssertEqual(result.videosMissing, 1)
        XCTAssertEqual(LibraryBackup.info(of: result.folder)?.videosMissing, 1)
        XCTAssertEqual(contents(of: result.folder.appendingPathComponent(LibraryBackup.videosFolder)), ["swing_1.mov"])
        XCTAssertEqual(try swings(inBackup: result.folder).count, 2)
    }

    func testAnEmptyLibraryMakesAnEmptyBackup() async throws {
        let result = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        XCTAssertEqual(result.swings, 0)
        XCTAssertEqual(LibraryBackup.info(of: result.folder)?.swings, 0)
        XCTAssertEqual(try swings(inBackup: result.folder).count, 0)
    }

    // MARK: A backup that does not finish

    func testACancelledBackupLeavesNothingBehind() async throws {
        try addSwing(1)
        try addSwing(2)
        try addSwing(3)
        var asked = 0

        do {
            _ = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made, isCancelled: {
                asked += 1
                return asked > 2 // after two videos are over
            })
            XCTFail("a cancelled backup finished")
        } catch {
            XCTAssertEqual(error as? LibraryBackup.Failure, .cancelled)
        }
        XCTAssertEqual(contents(of: place), [])
        XCTAssertEqual(contents(of: videos).count, 3)
    }

    func testABackupThatWouldNotFitIsRefusedBeforeAnythingIsWritten() async throws {
        try addSwing(1)
        try addSwing(2)

        do {
            _ = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made, freeSpace: { _ in 3999 })
            XCTFail("a backup larger than the space was made")
        } catch {
            XCTAssertEqual(error as? LibraryBackup.Failure, .notEnoughSpace(needed: 4000, free: 3999))
        }
        XCTAssertEqual(contents(of: place), [])
    }

    func testAPlaceThatCannotSayItsSpaceIsNotRefused() async throws {
        try addSwing(1)
        let result = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made, freeSpace: { _ in nil })
        XCTAssertEqual(result.swings, 1)
    }

    func testABackupThatCannotBeWrittenSaysSoAndLeavesNothingBehind() async throws {
        try addSwing(1)
        // A video that cannot be copied: a folder where the file should be, holding a file that
        // cannot be read
        let notAPlace = root.appendingPathComponent("a-file")
        try Data([1]).write(to: notAPlace)

        do {
            _ = try await LibraryBackup.backUp(from: context, videos: videos, to: notAPlace, now: made, freeSpace: { _ in nil })
            XCTFail("a backup was made inside a file")
        } catch {
            guard case .couldNotWrite = error as? LibraryBackup.Failure else {
                return XCTFail("\(error)")
            }
        }
        XCTAssertEqual(contents(of: root), ["Chosen", "Documents", "a-file"])
    }

    // MARK: Names

    func testTheFoldersNameIsItsDateAndTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Dublin")!
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 8
        parts.hour = 14
        parts.minute = 5
        let date = calendar.date(from: parts)!
        XCTAssertEqual(LibraryBackup.folderName(madeAt: date, calendar: calendar), "Flushed Golf Backup 2026-12-08 14.05")
    }

    func testASecondBackupInTheSameMinuteTakesItsOwnName() async throws {
        try addSwing(1)
        let first = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let second = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)

        XCTAssertEqual(second.folder.lastPathComponent, first.folder.lastPathComponent + " 2")
        XCTAssertEqual(contents(of: place).count, 2)
        XCTAssertEqual(try swings(inBackup: first.folder).count, 1, "the first is as it was")
    }

    func testANameAPartialBackupHoldsIsNotTaken() throws {
        try FileManager.default.createDirectory(at: place.appendingPathComponent("Name.partial"), withIntermediateDirectories: true)
        XCTAssertEqual(LibraryBackup.freeName("Name", in: place), "Name 2")
        XCTAssertEqual(LibraryBackup.freeName("Other", in: place), "Other")
    }

    // MARK: Reading a backup back

    /// A second, empty library with its own videos folder: another iPhone, or this one after
    /// the app was deleted
    private func emptyLibrary() throws -> (context: ModelContext, videos: URL, container: ModelContainer) {
        let other = try ModelContainer.flushedGolf(inMemory: true)
        let folder = root.appendingPathComponent("Other-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (ModelContext(other), folder, other)
    }

    func testABackupReadIntoAnEmptyLibraryBringsEverythingBack() async throws {
        let first = try addSwing(1)
        let second = try addSwing(2)
        let focus = TrainingFocus(focus: .overTheTop, drill: nil, setAt: made, baselineMet: 1, baselineJudged: 4)
        context.insert(focus)
        try context.save()
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let before = contents(of: backup.folder.appendingPathComponent(LibraryBackup.libraryFolder))
        let other = try emptyLibrary()

        let result = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        XCTAssertEqual(result, LibraryBackup.Restored(added: 2, alreadyHere: 0, withoutVideo: 0, nameTaken: 0, stoppedEarly: false))
        let found = try other.context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt)]))
        XCTAssertEqual(found.count, 2)
        assertSame(found[0], second)
        assertSame(found[1], first)
        XCTAssertEqual(contents(of: other.videos), ["swing_1.mov", "swing_2.mov"])
        XCTAssertEqual(try Data(contentsOf: other.videos.appendingPathComponent("swing_2.mov")), Data(repeating: 2, count: 2000))
        let focuses = try other.context.fetch(FetchDescriptor<TrainingFocus>())
        XCTAssertEqual(focuses.map(\.id), [focus.id])
        XCTAssertEqual(focuses.first?.isActive, true)
        XCTAssertFalse(other.context.hasChanges)
        XCTAssertEqual(contents(of: backup.folder.appendingPathComponent(LibraryBackup.libraryFolder)), before, "the backup is not written to")
    }

    /// The rule that keeps a restore safe: it only adds. Broken on purpose on 8 Dec 2026 (a
    /// restore that wrote over what was here): this test failed.
    func testReadingABackupLeavesWhatIsHereExactlyAsItIs() async throws {
        let kept = try addSwing(1)
        try addSwing(2)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)

        // Since the backup: the first swing has a new note and a re-made video, the second was
        // deleted, and a third was filmed
        kept.notes = "Written after the backup"
        kept.isFavorite = true
        try Data(repeating: 9, count: 50).write(to: videos.appendingPathComponent("swing_1.mov"))
        let second = try XCTUnwrap(try context.fetch(FetchDescriptor<RecordedSwing>()).first { $0.videoFileName == "swing_2.mov" })
        context.delete(second)
        try FileManager.default.removeItem(at: videos.appendingPathComponent("swing_2.mov"))
        let third = try addSwing(3)
        let ours = TrainingFocus(focus: .tempoQuick, drill: nil, setAt: made, baselineMet: 0, baselineJudged: 0)
        context.insert(ours)
        try context.save()

        let result = try await LibraryBackup.restore(from: backup.folder, into: context, videos: videos)

        XCTAssertEqual(result.added, 1, "the deleted swing is back")
        XCTAssertEqual(result.alreadyHere, 1)
        let found = try context.fetch(FetchDescriptor<RecordedSwing>())
        XCTAssertEqual(found.count, 3)
        let first = try XCTUnwrap(found.first { $0.id == kept.id })
        XCTAssertEqual(first.notes, "Written after the backup")
        XCTAssertTrue(first.isFavorite)
        XCTAssertEqual(try Data(contentsOf: videos.appendingPathComponent("swing_1.mov")), Data(repeating: 9, count: 50))
        XCTAssertNotNil(found.first { $0.id == third.id })
        XCTAssertEqual(try Data(contentsOf: videos.appendingPathComponent("swing_2.mov")), Data(repeating: 2, count: 2000))
        XCTAssertEqual(try context.fetch(FetchDescriptor<TrainingFocus>()).map(\.id), [ours.id])
    }

    func testReadingTheSameBackupTwiceAddsNothingTheSecondTime() async throws {
        try addSwing(1)
        try addSwing(2)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let other = try emptyLibrary()
        _ = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        let again = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        XCTAssertEqual(again, LibraryBackup.Restored(added: 0, alreadyHere: 2))
        XCTAssertEqual(try other.context.fetchCount(FetchDescriptor<RecordedSwing>()), 2)
    }

    func testASwingTheBackupHasNoVideoForIsNotAdded() async throws {
        try addSwing(1)
        try addSwing(2, withVideo: false)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let other = try emptyLibrary()

        let result = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        XCTAssertEqual(result, LibraryBackup.Restored(added: 1, withoutVideo: 1))
        XCTAssertEqual(try other.context.fetch(FetchDescriptor<RecordedSwing>()).map(\.videoFileName), ["swing_1.mov"])
    }

    func testAVideoNameTakenByAnotherFileKeepsTheSwingOutAndTheFileAsItIs() async throws {
        try addSwing(1)
        try addSwing(2)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let other = try emptyLibrary()
        // The same video left behind serves; a different file under the name is not touched
        try Data(repeating: 1, count: 2000).write(to: other.videos.appendingPathComponent("swing_1.mov"))
        try Data([7, 7, 7]).write(to: other.videos.appendingPathComponent("swing_2.mov"))

        let result = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        XCTAssertEqual(result, LibraryBackup.Restored(added: 1, nameTaken: 1))
        XCTAssertEqual(try Data(contentsOf: other.videos.appendingPathComponent("swing_2.mov")), Data([7, 7, 7]))
        XCTAssertEqual(try other.context.fetch(FetchDescriptor<RecordedSwing>()).map(\.videoFileName), ["swing_1.mov"])
    }

    func testARestoreStoppedPartWayKeepsWholeSwingsOnly() async throws {
        try addSwing(1)
        try addSwing(2)
        try addSwing(3)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let other = try emptyLibrary()
        var asked = 0

        let result = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos, isCancelled: {
            asked += 1
            return asked > 2
        })

        XCTAssertEqual(result, LibraryBackup.Restored(added: 2, stoppedEarly: true))
        let names = try other.context.fetch(FetchDescriptor<RecordedSwing>()).map(\.videoFileName).sorted()
        XCTAssertEqual(names, contents(of: other.videos), "every swing added has its video, and no video is without its swing")
    }

    func testABackupFromALaterVersionIsRefusedAndNothingChanges() async throws {
        try addSwing(1)
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let infoFile = backup.folder.appendingPathComponent(LibraryBackup.infoName)
        let other = try emptyLibrary()

        for change in ["\"libraryVersion\" : 5": "\"libraryVersion\" : 6", "\"format\" : 1": "\"format\" : 2"] {
            let original = try String(contentsOf: infoFile, encoding: .utf8)
            XCTAssertTrue(original.contains(change.key))
            try original.replacingOccurrences(of: change.key, with: change.value).write(to: infoFile, atomically: true, encoding: .utf8)
            do {
                _ = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)
                XCTFail("a newer backup was read")
            } catch {
                XCTAssertEqual(error as? LibraryBackup.Failure, .newerBackup)
            }
            try original.write(to: infoFile, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(try other.context.fetchCount(FetchDescriptor<RecordedSwing>()), 0)
        XCTAssertEqual(contents(of: other.videos), [])
    }

    func testAFolderThatIsNotABackupIsRefused() async throws {
        let other = try emptyLibrary()
        do {
            _ = try await LibraryBackup.restore(from: videos, into: other.context, videos: other.videos)
            XCTFail("any folder was read as a backup")
        } catch {
            XCTAssertEqual(error as? LibraryBackup.Failure, .notABackup)
        }
    }

    func testAFocusInForceIsNotAddedBesideTheLibrarysOwn() async throws {
        try addSwing(1)
        let ended = TrainingFocus(focus: .tempoSlow, drill: nil, setAt: made.addingTimeInterval(-9000), baselineMet: 0, baselineJudged: 0)
        ended.endedAt = made.addingTimeInterval(-100)
        context.insert(ended)
        context.insert(TrainingFocus(focus: .overTheTop, drill: nil, setAt: made, baselineMet: 0, baselineJudged: 0))
        try context.save()
        let backup = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        let other = try emptyLibrary()
        let theirs = TrainingFocus(focus: .tempoQuick, drill: nil, setAt: made, baselineMet: 0, baselineJudged: 0)
        other.context.insert(theirs)
        try other.context.save()

        _ = try await LibraryBackup.restore(from: backup.folder, into: other.context, videos: other.videos)

        let focuses = try other.context.fetch(FetchDescriptor<TrainingFocus>())
        XCTAssertEqual(Set(focuses.map(\.id)), [theirs.id, ended.id], "the ended one is history; the one in force would be a second")
        XCTAssertEqual(focuses.filter(\.isActive).map(\.id), [theirs.id])
    }

    // MARK: What the golfer is told

    func testTheWordsWhenABackupEnds() {
        let folder = URL(fileURLWithPath: "/x/Flushed Golf Backup 2026-12-08 14.30")
        typealias Run = LibraryBackupRun
        XCTAssertEqual(
            Run.outcome(made: .init(folder: folder, swings: 14, videosMissing: 0)),
            .init(title: "Backup Made", message: "14 swings are in “Flushed Golf Backup 2026-12-08 14.30”.")
        )
        XCTAssertEqual(Run.outcome(made: .init(folder: folder, swings: 1, videosMissing: 0)).message, "1 swing is in “Flushed Golf Backup 2026-12-08 14.30”.")
        XCTAssertTrue(Run.outcome(made: .init(folder: folder, swings: 14, videosMissing: 2)).message.hasSuffix(" 2 of them have no video on this iPhone."))
        XCTAssertTrue(Run.outcome(made: .init(folder: folder, swings: 14, videosMissing: 1)).message.hasSuffix(" 1 of them has no video on this iPhone."))
        XCTAssertNil(Run.outcome(failure: .cancelled))
        XCTAssertEqual(Run.outcome(failure: .notEnoughSpace(needed: 1_200_000_000, free: 300_000_000))?.title, "Not Enough Space")
        XCTAssertEqual(Run.outcome(failure: .couldNotWrite("No permission."))?.message, "The backup could not be written there, and nothing was left behind. No permission.")
        XCTAssertEqual(Run.outcome(failure: .newerBackup)?.title, "Backup Is Newer")
        XCTAssertEqual(Run.outcome(failure: .notABackup)?.title, "Not a Backup")

        typealias Restored = LibraryBackup.Restored
        XCTAssertEqual(Run.outcome(restored: Restored(added: 4, alreadyHere: 2)), .init(title: "Restore Done", message: "Added 4 swings. 2 were already here."))
        XCTAssertEqual(Run.outcome(restored: Restored(added: 1, alreadyHere: 1)).message, "Added 1 swing. 1 was already here.")
        XCTAssertEqual(Run.outcome(restored: Restored(alreadyHere: 6)).message, "Every swing in this backup is already here.")
        XCTAssertEqual(Run.outcome(restored: Restored()).message, "This backup holds no swings.")
        XCTAssertEqual(
            Run.outcome(restored: Restored(added: 2, withoutVideo: 1, nameTaken: 1)).message,
            "Added 2 swings. 1 swing has no video in the backup and was not added. 1 swing was not added: a different video here has its video's name."
        )
        XCTAssertEqual(
            Run.outcome(restored: Restored(added: 2, stoppedEarly: true)),
            .init(title: "Restore Stopped", message: "Added 2 swings. The rest of the backup was not read.")
        )
        XCTAssertNil(Run.lastBackup(0))
        XCTAssertEqual(Run.lastBackup(1)?.hasPrefix("Last backed up "), true)
    }

    // MARK: Reading what a folder is

    func testAFolderThatIsNotAFinishedBackupIsNotReadAsOne() async throws {
        try addSwing(1)
        let result = try await LibraryBackup.backUp(from: context, videos: videos, to: place, now: made)
        XCTAssertNotNil(LibraryBackup.info(of: result.folder))

        XCTAssertNil(LibraryBackup.info(of: videos), "any folder")
        let partial = place.appendingPathComponent("Half" + LibraryBackup.partialSuffix)
        try FileManager.default.copyItem(at: result.folder, to: partial)
        XCTAssertNil(LibraryBackup.info(of: partial), "a backup that was interrupted")
    }
}
