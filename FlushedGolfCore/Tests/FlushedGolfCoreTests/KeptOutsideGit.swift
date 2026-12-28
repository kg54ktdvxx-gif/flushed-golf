import Foundation

/// Where the tests find what is kept outside git: the owner's clips and the analysed swings in
/// `TestVideos/`, `TestResults/` and `Own Swings/`. Those folders exist only in the main checkout,
/// so a test run from a git worktree (`git worktree add ../FlushedGolf-<name>`) looks there and not
/// beside its own sources, where it would find nothing and skip. Found on 6 Dec 2026: five tests
/// that pass in the main checkout skipped in the quick gate run from a worktree.
///
/// Tracked files (models, ground truth) are read from the checkout itself, never from here.
enum KeptOutsideGit {
    /// The root of the checkout these tests were built from
    static let checkout = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // FlushedGolfCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlushedGolfCore
        .deletingLastPathComponent()

    /// The main checkout's root; the same as `checkout` when the tests run there
    static let root: URL = {
        // In a worktree `.git` is a file, "gitdir: <main>/.git/worktrees/<name>", and that folder's
        // `commondir` names the main `.git` (relative to it, usually "../..").
        guard let text = try? String(contentsOf: checkout.appendingPathComponent(".git"), encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else {
            return checkout
        }
        let gitDir = resolve(line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), against: checkout)
        guard let common = try? String(contentsOf: gitDir.appendingPathComponent("commondir"), encoding: .utf8) else {
            return checkout
        }
        return resolve(common.trimmingCharacters(in: .whitespacesAndNewlines), against: gitDir)
            .deletingLastPathComponent()
    }()

    /// A path under the main checkout, such as "TestResults/seen-path-2026-11-23/inputs"
    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private static func resolve(_ path: String, against folder: URL) -> URL {
        (path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)).standardizedFileURL
    }
}
