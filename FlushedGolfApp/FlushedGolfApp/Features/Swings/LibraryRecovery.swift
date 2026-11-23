// MARK: - LibraryRecovery.swift

// FlushedGolf - Swing videos that no swing points to, added back to the library
//
// 19 Nov 2026: the on-device TV test installed a build signed without the app group, and the
// phone's store, which lived in the group's folder, was lost. The videos, in the app's own
// Documents folder, were not. This finds every swing video that no swing points to and adds a
// swing for it the way Import does (details, thumbnail, analysis), one at a time, without moving
// or copying the file. Each swing gets back the time its video was first saved, from the file
// name. If the app's own folder still has an older store (the one used before 17 Nov), the club,
// view and favourite it remembers for a video come back too. Unlike Import, a video whose
// analysis fails is kept: these videos can't be replaced.
//
// Development builds only, from Settings › Developer.

#if DEBUG
import FlushedGolfCore
import Foundation
import SQLite3
import SwiftData
import SwiftUI

// MARK: - LibraryRecovery

@MainActor
@Observable
final class LibraryRecovery {
    static let shared = LibraryRecovery()

    enum State: Equatable {
        case idle
        case adding(done: Int, of: Int)
        /// `notAnalysed` were added and kept; `notSaved` stay as files only
        case finished(added: Int, notAnalysed: Int, notSaved: Int)
    }

    private(set) var state: State = .idle

    var isRunning: Bool {
        if case .adding = state { true } else { false }
    }

    /// What an older store remembers about one video
    struct Remembered: Equatable {
        var club: String?
        var cameraAngle: String?
        var isFavorite: Bool
    }

    // MARK: Finding the videos

    /// The names the app gives a swing's video: Import, the filming screen and the older capture
    nonisolated static let videoPrefixes = ["import_", "swing_", "auto_swing_"]

    /// Swing videos in `folder` that no swing in `known` (video file names) points to, oldest first
    nonisolated static func missing(in folder: URL, known: Set<String>, fileManager: FileManager = .default) -> [URL] {
        let files = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { url in
                let name = url.lastPathComponent
                return url.pathExtension.lowercased() == "mov"
                    && videoPrefixes.contains { name.hasPrefix($0) }
                    && !known.contains(name)
            }
            .sorted { (savedDate(of: $0) ?? .distantPast) < (savedDate(of: $1) ?? .distantPast) }
    }

    /// When the video was first saved: the seconds in its name ("import_1794905142.936637.mov"),
    /// or the file's creation date when the name has none
    nonisolated static func savedDate(of url: URL) -> Date? {
        let stem = url.deletingPathExtension().lastPathComponent
        for prefix in videoPrefixes.sorted(by: { $0.count > $1.count }) where stem.hasPrefix(prefix) {
            // "1794905142.936637" → 1794905142.936637; "123.trimmed" → 123
            let parts = stem.dropFirst(prefix.count).split(separator: ".")
            var digits = String(parts.first ?? "")
            if parts.count > 1, parts[1].allSatisfy(\.isNumber) { digits += "." + parts[1] }
            if let seconds = TimeInterval(digits) { return Date(timeIntervalSince1970: seconds) }
        }
        return (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    /// What the store at `store` remembers about each video, by file name. Read straight from the
    /// SQLite file without changing it, so a store of any version works. Empty when there is none.
    nonisolated static func remembered(in store: URL) -> [String: Remembered] {
        guard FileManager.default.fileExists(atPath: store.path) else { return [:] }
        var db: OpaquePointer?
        // immutable: never writes, and needs no -shm beside the file
        let uri = "file:\(store.path)?immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return [:]
        }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        let query = "SELECT ZVIDEOFILENAME, ZCLUB, ZCAMERAANGLE, ZISFAVORITE FROM ZRECORDEDSWING"
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [:] }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String? {
            guard let value = sqlite3_column_text(statement, column) else { return nil }
            return String(cString: value)
        }
        var found: [String: Remembered] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let name = text(0) else { continue }
            found[(name as NSString).lastPathComponent] = Remembered(
                club: text(1), cameraAngle: text(2), isFavorite: sqlite3_column_int(statement, 3) != 0
            )
        }
        return found
    }

    /// The store the app used before it moved to the app group's folder
    nonisolated static var olderStore: URL {
        URL.applicationSupportDirectory.appending(path: "default.store")
    }

    /// How many videos would come back now
    func missingCount(modelContext: ModelContext) -> Int {
        Self.missing(in: URL.documentsDirectory, known: knownNames(modelContext)).count
    }

    private func knownNames(_ modelContext: ModelContext) -> Set<String> {
        let swings = (try? modelContext.fetch(FetchDescriptor<RecordedSwing>())) ?? []
        return Set(swings.map { ($0.videoFileName as NSString).lastPathComponent })
    }

    // MARK: Adding them back

    func start(modelContext: ModelContext) {
        guard !isRunning else { return }
        let videos = Self.missing(in: URL.documentsDirectory, known: knownNames(modelContext))
        let memory = Self.remembered(in: Self.olderStore)
        state = .adding(done: 0, of: videos.count)
        Task { await add(videos, memory: memory, modelContext: modelContext) }
    }

    private func add(_ videos: [URL], memory: [String: Remembered], modelContext: ModelContext) async {
        var added = 0, notAnalysed = 0, notSaved = 0
        for (index, video) in videos.enumerated() {
            state = .adding(done: index, of: videos.count)
            let viewModel = CaptureViewModel(
                cameraService: CameraService(),
                metadataExtractor: MetadataExtractor(),
                thumbnailGenerator: ThumbnailGenerator(),
                modelContext: modelContext,
                services: LiveServiceContainer.shared
            )
            let known = memory[video.lastPathComponent]
            // No club through the view model: setting one there also changes the filming screen's
            // default club. The swing gets the remembered club below, or none.
            viewModel.selectedClubCategory = nil
            viewModel.selectedCameraAngle = known?.cameraAngle.flatMap(DetectedCameraView.init(rawValue:)) ?? .unknown

            let before = viewModel.lastProcessedSwing
            await viewModel.adoptVideo(at: video)
            guard let swing = viewModel.lastProcessedSwing, swing !== before else {
                notSaved += 1
                viewModel.cleanup()
                continue
            }
            swing.club = known?.club
            if let date = Self.savedDate(of: video) { swing.recordedAt = date }
            if known?.isFavorite == true { swing.isFavorite = true }
            try? modelContext.save()

            // One analysis at a time, as Import does
            while swing.isProcessing {
                try? await Task.sleep(for: .milliseconds(250))
            }
            added += 1
            if swing.processingStage == "Failed" { notAnalysed += 1 }
            viewModel.cleanup()
        }
        state = .finished(added: added, notAnalysed: notAnalysed, notSaved: notSaved)
    }
}

// MARK: - LibraryRecoveryRow

/// Settings › Developer: add back the swing videos no swing points to
struct LibraryRecoveryRow: View {
    @Environment(\.modelContext) private var modelContext
    @State private var missing = 0
    private let recovery = LibraryRecovery.shared

    var body: some View {
        Group {
            switch recovery.state {
            case .idle:
                Button("Add back swing videos (\(missing))") { recovery.start(modelContext: modelContext) }
                    .disabled(missing == 0)
            case let .adding(done, total):
                LabeledContent("Adding swing videos", value: "\(min(done + 1, total)) of \(total)")
            case let .finished(added, notAnalysed, notSaved):
                Text(Self.summary(added: added, notAnalysed: notAnalysed, notSaved: notSaved))
            }
        }
        .accessibilityIdentifier("developer.recoverVideos")
        .onAppear { missing = recovery.missingCount(modelContext: modelContext) }
    }

    static func summary(added: Int, notAnalysed: Int, notSaved: Int) -> String {
        var text = added == 1 ? "Added 1 swing." : "Added \(added) swings."
        if notAnalysed > 0 { text += " \(notAnalysed) couldn't be analysed and were kept." }
        if notSaved > 0 { text += " \(notSaved) couldn't be added; their videos are still there." }
        return text
    }
}
#endif
