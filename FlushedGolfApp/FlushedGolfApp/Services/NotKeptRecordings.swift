// MARK: - NotKeptRecordings.swift

// FlushedGolf - Recordings judged "not a swing", kept for a day
//
// While a session waits for a swing, a downswing starts a file. If no follow-through is seen
// within 1.2 s the watcher says it was not a swing (`LiveSwingWatcher`), and the same happens
// when the session is ended between the downswing and the follow-through. Until 22 Nov 2026 the
// file was deleted there and then. On the owner's first practice in front of a TV two of ten
// recordings went that way, between two slow swings, and with the files gone nobody can say what
// they were (Docs/FULL_APP_AUDIT_2026-11-22.md, A4).
//
// Now the file is finished like any other and moved into `Documents/NotKept` under its own name.
// What has been there longer than a day is removed when the app is opened and whenever another
// recording is put there.
//
// The folder is inside Documents so that Settings › Delete All Swings removes it with the rest
// and the storage figure counts it. It is left out of the phone's backup. `LibraryRecovery` reads
// Documents itself and not the folders in it, so these are never taken for lost swings.
//
// There is no screen for them yet: they can be read off the phone, and the film log names each.
// Delete All Swings is switched off while the library is empty, so with no swings these can only
// be removed by waiting the day out or deleting the app; a screen for them should carry a delete.

import Foundation

enum NotKeptRecordings {
    /// How long a recording stays
    static let keptFor: TimeInterval = 24 * 60 * 60

    static let folderName = "NotKept"

    /// `Documents/NotKept`
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(folderName, isDirectory: true)
    }

    /// Moves a finished recording into the folder under its own name, then removes what has been
    /// there longer than a day.
    ///
    /// - Returns: where the recording now is. Nil when it could not be put there: it is then
    ///   removed, as it used to be, because a video left among the swings' videos with no swing
    ///   pointing to it would stay for good.
    @discardableResult
    static func keep(_ recording: URL, in folder: URL = folder, now: Date = .now, fileManager: FileManager = .default) -> URL? {
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            var outOfBackup = URLResourceValues()
            outOfBackup.isExcludedFromBackup = true
            var folderItself = folder
            try? folderItself.setResourceValues(outOfBackup)

            let place = folder.appendingPathComponent(recording.lastPathComponent)
            // A file's name is the moment it was started, so nothing should be there already;
            // if something is, the newer recording takes its place rather than failing to move
            if fileManager.fileExists(atPath: place.path) { try fileManager.removeItem(at: place) }
            try fileManager.moveItem(at: recording, to: place)
            removeOld(in: folder, now: now, fileManager: fileManager)
            return place
        } catch {
            AppLog.storage.error("Could not keep \(recording.lastPathComponent, privacy: .public): \(error.localizedDescription)")
            try? fileManager.removeItem(at: recording)
            return nil
        }
    }

    /// Removes the recordings that have been in the folder longer than a day.
    ///
    /// A recording's age is taken from when its file was made, which is when it was filmed. One
    /// whose date cannot be read cannot be shown to be less than a day old, and goes.
    ///
    /// Nothing is ever removed that does not lie directly in a folder of this one's name. The
    /// swings' own videos lie one level up, and this runs every time the app is opened: on 22 Nov
    /// 2026 a copy of it broken on purpose for a test (made to read that level) ran at the
    /// start of the tests' host app and removed the simulator's five videos. So the folder's name
    /// is checked, and then each file's own place, whatever the lines between come to say.
    ///
    /// - Returns: how many were removed and how many stay
    @discardableResult
    static func removeOld(in folder: URL = folder, now: Date = .now, fileManager: FileManager = .default) -> (removed: Int, staying: Int) {
        guard folder.lastPathComponent == folderName else { return (0, 0) }
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var removed = 0
        var staying = 0
        for file in files where file.deletingLastPathComponent().lastPathComponent == folderName {
            let dates = try? file.resourceValues(forKeys: Set(keys))
            if let made = dates?.creationDate ?? dates?.contentModificationDate, now.timeIntervalSince(made) < keptFor {
                staying += 1
                continue
            }
            do {
                try fileManager.removeItem(at: file)
                removed += 1
            } catch {
                staying += 1
                AppLog.storage.error("Could not remove \(file.lastPathComponent, privacy: .public): \(error.localizedDescription)")
            }
        }
        return (removed, staying)
    }
}
