// MARK: - LibraryBackupRow.swift

// FlushedGolf - Settings › Swings › Back Up Library, Restore From Backup
//
// The golfer chooses a folder in Files; the library is copied into a dated folder there, or the
// swings of such a folder that the library lacks are added to it (`LibraryBackup`). Either
// belongs to the app, not to the Settings sheet: it goes on when the sheet is closed, and the row
// shows it again when Settings is next opened.

import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// MARK: - LibraryBackupRun

/// The one backup or restore that can be under way, and what the last one came to
@MainActor
@Observable
final class LibraryBackupRun {
    static let shared = LibraryBackupRun()

    /// When the last backup was finished, as seconds since the reference date (0: never)
    static let lastKey = "library_backup_last"

    enum State: Equatable {
        case idle
        /// Making a backup: the share done, 0 to 1
        case running(Double)
        /// Reading one back
        case restoring(Double)
    }

    /// What the golfer is told when a backup ends
    struct Outcome: Equatable {
        var title: String
        var message: String
    }

    private(set) var state: State = .idle
    var outcome: Outcome?
    private var cancelRequested = false

    func start(context: ModelContext, to place: URL) {
        guard state == .idle,
              let videos = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        state = .running(0)
        cancelRequested = false
        outcome = nil
        // A folder chosen in Files is opened for the length of the backup only
        let scoped = place.startAccessingSecurityScopedResource()
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            do {
                let made = try await LibraryBackup.backUp(
                    from: context, videos: videos, to: place,
                    progress: { self.state = .running($0) },
                    isCancelled: { self.cancelRequested }
                )
                UserDefaults.standard.set(Date.now.timeIntervalSinceReferenceDate, forKey: Self.lastKey)
                outcome = Self.outcome(made: made)
                AppLog.storage.info("Backup made: \(made.swings) swings, \(made.videosMissing) without video")
            } catch {
                let failure = error as? LibraryBackup.Failure ?? .couldNotWrite(error.localizedDescription)
                outcome = Self.outcome(failure: failure)
                AppLog.storage.error("Backup not made: \(String(describing: failure))")
            }
            if scoped { place.stopAccessingSecurityScopedResource() }
            // A filming session keeps the screen awake for itself
            if !AnalysisPacing.shared.sessionActive { UIApplication.shared.isIdleTimerDisabled = false }
            state = .idle
        }
    }

    func restore(context: ModelContext, from folder: URL) {
        guard state == .idle,
              let videos = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        state = .restoring(0)
        cancelRequested = false
        outcome = nil
        let scoped = folder.startAccessingSecurityScopedResource()
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            do {
                let restored = try await LibraryBackup.restore(
                    from: folder, into: context, videos: videos,
                    progress: { self.state = .restoring($0) },
                    isCancelled: { self.cancelRequested }
                )
                outcome = Self.outcome(restored: restored)
                AppLog.storage.info("Restore: \(String(describing: restored))")
            } catch {
                let failure = error as? LibraryBackup.Failure ?? .couldNotRead(error.localizedDescription)
                outcome = Self.outcome(failure: failure)
                AppLog.storage.error("Restore failed: \(String(describing: failure))")
            }
            if scoped { folder.stopAccessingSecurityScopedResource() }
            if !AnalysisPacing.shared.sessionActive { UIApplication.shared.isIdleTimerDisabled = false }
            state = .idle
        }
    }

    /// A backup stops after the video being copied, and what was written is removed. A restore
    /// stops after the swing being added, and the swings added by then stay.
    func cancel() {
        cancelRequested = true
    }

    // MARK: Wording

    static func outcome(made: LibraryBackup.Made) -> Outcome {
        let name = made.folder.lastPathComponent
        var message = made.swings == 1 ? "1 swing is in “\(name)”." : "\(made.swings) swings are in “\(name)”."
        if made.videosMissing == 1 {
            message += made.swings == 1 ? " Its video was not on this iPhone." : " 1 of them has no video on this iPhone."
        } else if made.videosMissing > 1 {
            message += " \(made.videosMissing) of them have no video on this iPhone."
        }
        return Outcome(title: "Backup Made", message: message)
    }

    static func outcome(restored: LibraryBackup.Restored) -> Outcome {
        var parts: [String] = []
        if restored.added > 0 {
            parts.append(restored.added == 1 ? "Added 1 swing." : "Added \(restored.added) swings.")
            if restored.alreadyHere > 0 {
                parts.append(restored.alreadyHere == 1 ? "1 was already here." : "\(restored.alreadyHere) were already here.")
            }
        } else if restored.alreadyHere > 0 {
            parts.append(restored.stoppedEarly ? "No swings were added." : "Every swing in this backup is already here.")
        } else if restored.withoutVideo == 0, restored.nameTaken == 0 {
            parts.append(restored.stoppedEarly ? "No swings were added." : "This backup holds no swings.")
        }
        if restored.withoutVideo > 0 {
            parts.append(restored.withoutVideo == 1
                ? "1 swing has no video in the backup and was not added."
                : "\(restored.withoutVideo) swings have no video in the backup and were not added.")
        }
        if restored.nameTaken > 0 {
            parts.append(restored.nameTaken == 1
                ? "1 swing was not added: a different video here has its video's name."
                : "\(restored.nameTaken) swings were not added: different videos here have their videos' names.")
        }
        if restored.stoppedEarly { parts.append("The rest of the backup was not read.") }
        return Outcome(title: restored.stoppedEarly ? "Restore Stopped" : "Restore Done", message: parts.joined(separator: " "))
    }

    /// Nil when the golfer cancelled: they know
    static func outcome(failure: LibraryBackup.Failure) -> Outcome? {
        switch failure {
        case .cancelled:
            return nil
        case let .notEnoughSpace(needed, free):
            let size = { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            return Outcome(title: "Not Enough Space", message: "The backup needs \(size(needed)). That place has \(size(free)) free. Nothing was written.")
        case let .couldNotWrite(reason):
            return Outcome(title: "Backup Not Made", message: "The backup could not be written there, and nothing was left behind. \(reason)")
        case .notABackup:
            return Outcome(title: "Not a Backup", message: "Choose a folder named “Flushed Golf Backup” with its date. Nothing was changed.")
        case .newerBackup:
            return Outcome(title: "Backup Is Newer", message: "This backup was made by a later version of Flushed Golf. Update the app, then restore. Nothing was changed.")
        case let .couldNotRead(reason):
            return Outcome(title: "Backup Not Read", message: "The backup could not be read. \(reason)")
        }
    }

    static func lastBackup(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        let date = Date(timeIntervalSinceReferenceDate: seconds)
        return "Last backed up \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

// MARK: - LibraryBackupRow

struct LibraryBackupRow: View {
    /// How many swings the library holds: with none there is nothing to back up
    let swings: Int

    @Environment(\.modelContext) private var modelContext
    @AppStorage(LibraryBackupRun.lastKey) private var last = 0.0
    @State private var choosing = false
    private let run = LibraryBackupRun.shared

    var body: some View {
        Group {
            switch run.state {
            case .idle:
                Button(action: choose) {
                    DesignRow(
                        title: "Back Up Library",
                        subtitle: LibraryBackupRun.lastBackup(last),
                        tint: swings == 0 ? Design.Palette.secondText : Design.Palette.text
                    ) { DesignRowValue() }
                }
                .buttonStyle(.plain)
                .disabled(swings == 0)
                .accessibilityIdentifier("settings.backUp")
            case let .running(share):
                DesignRow(title: "Backing Up", subtitle: share.formatted(.percent.precision(.fractionLength(0)))) {
                    Button("Cancel") { run.cancel() }
                        .foregroundStyle(Design.Palette.accent)
                        .accessibilityIdentifier("settings.backUp.cancel")
                }
                .accessibilityIdentifier("settings.backingUp")
            case .restoring:
                DesignRow(title: "Back Up Library", tint: Design.Palette.secondText) { DesignRowValue() }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case let .success(place) = result {
                run.start(context: modelContext, to: place)
            }
        }
        .alert(
            run.outcome?.title ?? "",
            isPresented: Binding(get: { run.outcome != nil }, set: { if !$0 { run.outcome = nil } }),
            presenting: run.outcome
        ) { _ in
            Button("OK") {}
        } message: { outcome in
            Text(outcome.message)
        }
    }

    private func choose() {
        #if DEBUG
            // `--backup-folder <path>`: the backup goes there without the folder being asked for,
            // so the row can be checked on the simulator (the verify skill)
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--backup-folder"), index + 1 < arguments.count {
                run.start(context: modelContext, to: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
                return
            }
        #endif
        choosing = true
    }
}

// MARK: - LibraryRestoreRow

/// The swings of a backup that the library lacks, added to it. The outcome is told by the
/// backup row's alert: the two rows share the one run.
struct LibraryRestoreRow: View {
    @Environment(\.modelContext) private var modelContext
    @State private var choosing = false
    private let run = LibraryBackupRun.shared

    var body: some View {
        Group {
            switch run.state {
            case .idle:
                Button(action: choose) {
                    DesignRow(title: "Restore From Backup") { DesignRowValue() }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.restore")
            case let .restoring(share):
                DesignRow(title: "Restoring", subtitle: share.formatted(.percent.precision(.fractionLength(0)))) {
                    Button("Stop") { run.cancel() }
                        .foregroundStyle(Design.Palette.accent)
                        .accessibilityIdentifier("settings.restore.stop")
                }
                .accessibilityIdentifier("settings.restoring")
            case .running:
                DesignRow(title: "Restore From Backup", tint: Design.Palette.secondText) { DesignRowValue() }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result {
                run.restore(context: modelContext, from: folder)
            }
        }
    }

    private func choose() {
        #if DEBUG
            // `--restore-folder <path>`: that backup is read without the folder being asked for
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--restore-folder"), index + 1 < arguments.count {
                // A backup, or a folder of them: then the newest
                var folder = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
                if LibraryBackup.info(of: folder) == nil,
                   let inside = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
                   let newest = inside.filter({ LibraryBackup.info(of: $0) != nil }).max(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    folder = newest
                }
                run.restore(context: modelContext, from: folder)
                return
            }
        #endif
        choosing = true
    }
}
