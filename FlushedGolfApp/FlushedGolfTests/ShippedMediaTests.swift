// MARK: - ShippedMediaTests.swift

// FlushedGolf - The app ships no video, and its source holds none
//
// The owner, 19 Nov 2026: "i dont want any real video in the app / code". Until then the app
// carried a sample swing (`SampleSwing.mov`, the owner's own swing at the range), offered on an
// empty library and added at first open. It and everything that used it were taken out. These
// checks fail if a video comes back.

@testable import FlushedGolf
import XCTest

final class ShippedMediaTests: XCTestCase {
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "qt", "avi", "mkv", "hevc", "3gp", "mts", "webm"]

    private func videos(under folder: URL) -> [String] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return files
            .filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
            .map { $0.path.replacingOccurrences(of: folder.path + "/", with: "") }
    }

    /// The built app, as installed: nothing in it is a video
    func testTheAppShipsNoVideo() throws {
        let app = Bundle.main.bundleURL
        let contents = try FileManager.default.contentsOfDirectory(atPath: app.path)
        XCTAssertFalse(contents.isEmpty, "the app's bundle can be read")
        let found = videos(under: app)
        XCTAssertTrue(found.isEmpty, "Videos shipped in the app: \(found)")
    }

    /// The source the app is built from: the app, its tests, and the Core package's sources
    func testTheSourceHoldsNoVideo() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        try XCTSkipUnless(
            FileManager.default.fileExists(atPath: project.appendingPathComponent("FlushedGolfApp").path),
            "the source is only there on the Mac that built this"
        )
        let folders = [
            project.appendingPathComponent("FlushedGolfApp"),
            project.appendingPathComponent("FlushedGolfTests"),
            project.appendingPathComponent("FlushedGolfUITests"),
            project.deletingLastPathComponent().appendingPathComponent("FlushedGolfCore/Sources"),
        ]
        for folder in folders {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "\(folder.lastPathComponent) is where it was")
            let found = videos(under: folder)
            XCTAssertTrue(found.isEmpty, "Videos in \(folder.lastPathComponent): \(found)")
        }
    }
}
