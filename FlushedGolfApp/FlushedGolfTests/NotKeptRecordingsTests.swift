@testable import FlushedGolf
import XCTest

/// A recording the swing watcher judged "not a swing" is kept for a day, out of the library,
/// instead of being deleted on the spot (the owner, 22 Nov 2026).
final class NotKeptRecordingsTests: XCTestCase {
    private var documents: URL!
    private var folder: URL { documents.appendingPathComponent(NotKeptRecordings.folderName, isDirectory: true) }
    private let now = Date(timeIntervalSince1970: 1_795_400_000)

    override func setUpWithError() throws {
        documents = FileManager.default.temporaryDirectory.appendingPathComponent("not-kept-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: documents)
    }

    /// A file made `hoursAgo` hours before `now`
    @discardableResult
    private func file(_ name: String, in directory: URL, hoursAgo: Double = 0, holding text: String = "a recording") throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        let made = now.addingTimeInterval(-hoursAgo * 3_600)
        try FileManager.default.setAttributes([.creationDate: made, .modificationDate: made], ofItemAtPath: url.path)
        return url
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func testTheFolderIsInDocuments() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(NotKeptRecordings.folder.lastPathComponent, "NotKept")
        XCTAssertEqual(NotKeptRecordings.folder.deletingLastPathComponent().standardizedFileURL.path, documents.standardizedFileURL.path)
        XCTAssertEqual(NotKeptRecordings.keptFor, 86_400)
    }

    func testARecordingIsMovedIntoTheFolderUnderItsOwnName() throws {
        let recording = try file("auto_swing_1795399990.5.mov", in: documents, holding: "the downswing")

        let kept = try XCTUnwrap(NotKeptRecordings.keep(recording, in: folder, now: now))

        XCTAssertEqual(kept, folder.appendingPathComponent("auto_swing_1795399990.5.mov"))
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "the downswing")
        XCTAssertFalse(exists(recording), "it no longer lies among the swings' videos")
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testWhatHasBeenThereLongerThanADayIsRemovedAndTheRestStays() throws {
        let old = try file("auto_swing_1.mov", in: folder, hoursAgo: 25)
        let nearlyADay = try file("auto_swing_2.mov", in: folder, hoursAgo: 23.9)
        let new = try file("auto_swing_3.mov", in: folder, hoursAgo: 0.1)

        let result = NotKeptRecordings.removeOld(in: folder, now: now)

        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.staying, 2)
        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(nearlyADay), "a day has not passed")
        XCTAssertTrue(exists(new))
    }

    func testKeepingAnotherRemovesWhatIsOverADayOld() throws {
        let old = try file("auto_swing_1.mov", in: folder, hoursAgo: 30)
        let yesterdayEvening = try file("auto_swing_2.mov", in: folder, hoursAgo: 12)
        let recording = try file("auto_swing_3.mov", in: documents)

        let kept = try XCTUnwrap(NotKeptRecordings.keep(recording, in: folder, now: now))

        XCTAssertFalse(exists(old))
        XCTAssertTrue(exists(yesterdayEvening))
        XCTAssertTrue(exists(kept))
    }

    /// The swings' own videos lie beside the folder, and the clear-out reads the folder alone
    func testNothingOutsideTheFolderIsTouched() throws {
        let swing = try file("auto_swing_1795000000.mov", in: documents, hoursAgo: 24 * 30)
        let imported = try file("import_1794000000.mov", in: documents, hoursAgo: 24 * 40)
        try file("auto_swing_1.mov", in: folder, hoursAgo: 48)

        let result = NotKeptRecordings.removeOld(in: folder, now: now)

        XCTAssertEqual(result.removed, 1)
        XCTAssertTrue(exists(swing))
        XCTAssertTrue(exists(imported))
    }

    /// The clear-out removes nothing from a folder that is not its own, whoever asks: on 22 Nov
    /// 2026 a version broken on purpose read the folder above and removed five real videos
    func testAFolderOfAnotherNameIsNeverCleared() throws {
        let swing = try file("auto_swing_1795000000.mov", in: documents, hoursAgo: 24 * 30)
        let elsewhere = documents.appendingPathComponent("Exports", isDirectory: true)
        let export = try file("swing.mov", in: elsewhere, hoursAgo: 24 * 30)

        for wrong in [try XCTUnwrap(documents), elsewhere] {
            let result = NotKeptRecordings.removeOld(in: wrong, now: now)
            XCTAssertEqual(result.removed, 0)
        }
        XCTAssertTrue(exists(swing))
        XCTAssertTrue(exists(export))
    }

    func testAnEmptyOrMissingFolderIsNoTrouble() {
        let result = NotKeptRecordings.removeOld(in: folder, now: now)
        XCTAssertEqual(result.removed, 0)
        XCTAssertEqual(result.staying, 0)
    }

    /// A recording that cannot be put in the folder is removed, as it was before: left in
    /// Documents with no swing pointing to it, it would stay for good
    func testARecordingThatCannotBeMovedIsRemoved() throws {
        // Something that is not a folder stands where the folder should be
        try Data("in the way".utf8).write(to: folder)
        let recording = try file("auto_swing_4.mov", in: documents)

        XCTAssertNil(NotKeptRecordings.keep(recording, in: folder, now: now))
        XCTAssertFalse(exists(recording))
    }

    func testARecordingOfTheSameNameTakesTheOldOnesPlace() throws {
        try file("auto_swing_5.mov", in: folder, hoursAgo: 1, holding: "the first")
        let recording = try file("auto_swing_5.mov", in: documents, holding: "the second")

        let kept = try XCTUnwrap(NotKeptRecordings.keep(recording, in: folder, now: now))

        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "the second")
    }
}
