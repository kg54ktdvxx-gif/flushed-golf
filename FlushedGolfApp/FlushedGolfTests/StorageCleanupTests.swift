// MARK: - StorageCleanupTests.swift

// FlushedGolf - Clear cache and Delete all remove files, never folders, and leave an import in
// progress alone (AppSettings.removeFiles, 18 Nov 2026). Before then Clear cache deleted the
// thumbnail cache's folder, which is only created once, and every temporary file, including the
// video of an import still running (Docs/FEATURE_AUDIT_2026-11-17.md §5).

@testable import FlushedGolf
import Foundation
import Testing

@Suite("Storage clean-up")
@MainActor
struct StorageCleanupTests {
    private let fileManager = FileManager.default

    private func makeFolder() throws -> URL {
        let folder = fileManager.temporaryDirectory.appendingPathComponent("StorageCleanupTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder.appendingPathComponent("Thumbnails"), withIntermediateDirectories: true)
        return folder
    }

    private func write(_ name: String, in folder: URL, modified: Date) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(repeating: 1, count: 64).write(to: url)
        try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        return url
    }

    @Test("Recent files stay when a cutoff is given; older files and nested files go; folders stay")
    func keepsRecentFilesAndFolders() throws {
        let folder = try makeFolder()
        defer { try? fileManager.removeItem(at: folder) }
        let now = Date()
        let importing = try write("import_in_progress.mov", in: folder, modified: now.addingTimeInterval(-60))
        let stale = try write("old_export.mov", in: folder, modified: now.addingTimeInterval(-3600))
        let thumbnail = try write("Thumbnails/a.jpg", in: folder, modified: now.addingTimeInterval(-3600))

        let failures = AppSettings.shared.removeFiles(in: folder, olderThan: now.addingTimeInterval(-10 * 60))

        #expect(failures == 0)
        #expect(fileManager.fileExists(atPath: importing.path))
        #expect(!fileManager.fileExists(atPath: stale.path))
        #expect(!fileManager.fileExists(atPath: thumbnail.path))
        #expect(fileManager.fileExists(atPath: folder.appendingPathComponent("Thumbnails").path))
    }

    @Test("Without a cutoff every file goes, recent or not")
    func removesEverythingWithoutCutoff() throws {
        let folder = try makeFolder()
        defer { try? fileManager.removeItem(at: folder) }
        let recent = try write("swing.mov", in: folder, modified: Date())

        AppSettings.shared.removeFiles(in: folder)

        #expect(!fileManager.fileExists(atPath: recent.path))
        #expect(fileManager.fileExists(atPath: folder.appendingPathComponent("Thumbnails").path))
    }
}
