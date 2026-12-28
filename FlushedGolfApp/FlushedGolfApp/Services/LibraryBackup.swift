// MARK: - LibraryBackup.swift

// FlushedGolf - A copy of the swing library in a folder the golfer chooses, and reading one back
//
// Audit A9 (22 Nov 2026): the library existed only on the phone. The owner chose a backup made
// from Settings, to a folder in Files (8 Dec 2026: "Yes, plan A with B").
//
// A backup is a folder:
//
//     Flushed Golf Backup 2026-12-08 14.30/
//         backup.json      what it is: the format, the library's version, when, how many swings
//         Videos/          each swing's video, under the name the library knows it by
//         Library/         a store of the app's own kind, holding the swings and the focus
//
// The records are a store, not a format of their own, so one routine copies swings from one
// library to another, in either direction, and an older backup is brought up to date by the
// app's own migrations when it is read (`ModelContainer.flushedGolf(url:)`).
//
// The folder is written as "….partial" and renamed only when it is whole, so a backup that was
// interrupted can be told from a finished one. The store is made in the app's own temporary
// folder and copied over at the end: a database is not written in place on iCloud Drive.

import FlushedGolfCore
import Foundation
import SwiftData

// MARK: - LibraryBackup

enum LibraryBackup {
    static let infoName = "backup.json"
    static let videosFolder = "Videos"
    static let libraryFolder = "Library"
    static let storeName = "library.store"
    static let partialSuffix = ".partial"

    /// The backup's own layout. A backup of a later format is not read.
    static let format = 1
    /// The library's version in a backup made by this build
    static var libraryVersion: Int { FlushedSchemaV5.versionIdentifier.major }

    /// What `backup.json` says
    struct Info: Codable, Equatable {
        var format: Int
        var libraryVersion: Int
        var madeAt: Date
        var swings: Int
        /// Swings whose video was not on the phone when the backup was made
        var videosMissing: Int
        var appVersion: String
    }

    /// What a finished backup holds, for the golfer
    struct Made: Equatable {
        var folder: URL
        var swings: Int
        var videosMissing: Int
    }

    enum Failure: Error, Equatable {
        /// Bytes: what the videos take, and what the chosen place has free
        case notEnoughSpace(needed: Int64, free: Int64)
        case couldNotWrite(String)
        case cancelled
        /// The folder chosen is not a finished backup
        case notABackup
        /// The backup was made by a later version of the app than this one
        case newerBackup
        case couldNotRead(String)
    }

    /// What reading a backup back came to, for the golfer
    struct Restored: Equatable {
        /// Swings the library did not have, now in it with their videos
        var added = 0
        /// Swings the library already had: left exactly as they were
        var alreadyHere = 0
        /// Swings the backup holds no video for: not added
        var withoutVideo = 0
        /// Swings whose video's name is taken on this iPhone by a different file: not added
        var nameTaken = 0
        /// True when the golfer stopped it: what was added by then stays, each swing whole
        var stoppedEarly = false
    }

    // MARK: Copying a record

    /// Every stored field of a swing. `LibraryBackupTests` fails when the library gains a field
    /// this list lacks, so a new field cannot be left out of backups unnoticed.
    static let swingFields: Set<String> = [
        "id", "videoFileName", "thumbnail", "frameRate", "duration", "resolutionWidth", "resolutionHeight",
        "fileSize", "codec", "poses", "clubs", "phases", "balls", "poses3D", "metrics", "analysisCache",
        "pipelineMetricsData", "audioImpactTimeValue", "audioImpactTimeTimescale", "audioImpactConfidence",
        "fusedImpactData", "recordedAt", "club", "location", "notes", "cameraAngle", "isFavorite",
        "annotationsData", "previewData", "isSample", "feelCall", "analysisFailure",
    ]

    static let focusFields: Set<String> = [
        "id", "focusRaw", "setAt", "endedAt", "endReason", "drillRaw", "baselineMet", "baselineJudged",
    ]

    /// The same swing, not yet in any library
    @MainActor
    static func copy(of swing: RecordedSwing) -> RecordedSwing {
        let copy = RecordedSwing(videoURL: URL(fileURLWithPath: swing.videoFileName), frameRate: swing.frameRate, duration: swing.duration)
        copy.id = swing.id
        copy.videoFileName = swing.videoFileName
        copy.thumbnail = swing.thumbnail
        copy.resolutionWidth = swing.resolutionWidth
        copy.resolutionHeight = swing.resolutionHeight
        copy.fileSize = swing.fileSize
        copy.codec = swing.codec
        copy.poses = swing.poses
        copy.clubs = swing.clubs
        copy.phases = swing.phases
        copy.balls = swing.balls
        copy.poses3D = swing.poses3D
        copy.metrics = swing.metrics
        copy.analysisCache = swing.analysisCache
        copy.pipelineMetricsData = swing.pipelineMetricsData
        copy.audioImpactTimeValue = swing.audioImpactTimeValue
        copy.audioImpactTimeTimescale = swing.audioImpactTimeTimescale
        copy.audioImpactConfidence = swing.audioImpactConfidence
        copy.fusedImpactData = swing.fusedImpactData
        copy.recordedAt = swing.recordedAt
        copy.club = swing.club
        copy.location = swing.location
        copy.notes = swing.notes
        copy.cameraAngle = swing.cameraAngle
        copy.isFavorite = swing.isFavorite
        copy.annotationsData = swing.annotationsData
        copy.previewData = swing.previewData
        copy.isSample = swing.isSample
        copy.feelCall = swing.feelCall
        copy.analysisFailure = swing.analysisFailure
        return copy
    }

    /// The same focus, not yet in any library
    @MainActor
    static func copy(of focus: TrainingFocus) -> TrainingFocus {
        let copy = TrainingFocus(focus: .keep, drill: nil, setAt: focus.setAt, baselineMet: focus.baselineMet, baselineJudged: focus.baselineJudged)
        copy.id = focus.id
        copy.focusRaw = focus.focusRaw
        copy.endedAt = focus.endedAt
        copy.endReason = focus.endReason
        copy.drillRaw = focus.drillRaw
        return copy
    }

    // MARK: Names

    /// "Flushed Golf Backup 2026-12-08 14.30": sorts by date in Files, and has no character a
    /// disk refuses
    static func folderName(madeAt: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: madeAt)
        return String(
            format: "Flushed Golf Backup %04d-%02d-%02d %02d.%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
        )
    }

    /// A name not taken in `parent`: the name itself, or with " 2", " 3" after it
    static func freeName(_ name: String, in parent: URL, fileManager: FileManager = .default) -> String {
        var candidate = name
        var number = 2
        while fileManager.fileExists(atPath: parent.appendingPathComponent(candidate).path)
            || fileManager.fileExists(atPath: parent.appendingPathComponent(candidate + partialSuffix).path) {
            candidate = "\(name) \(number)"
            number += 1
        }
        return candidate
    }

    // MARK: Making a backup

    /// Writes a backup of the library in `context` into `parent`.
    ///
    /// - Parameters:
    ///   - videos: the folder the library's videos are in
    ///   - freeSpace: what the chosen place has free, in bytes; nil when it cannot say
    ///   - progress: the share of the work done, 0 to 1, as each video is copied
    ///   - isCancelled: asked before each video; true stops the backup and removes what was written
    /// - Returns: the finished folder and what it holds
    @MainActor
    static func backUp(
        from context: ModelContext,
        videos: URL,
        to parent: URL,
        now: Date = .now,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        fileManager: FileManager = .default,
        freeSpace: (URL) -> Int64? = { try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage },
        progress: @MainActor (Double) -> Void = { _ in },
        isCancelled: @MainActor () -> Bool = { false }
    ) async throws -> Made {
        let swings = try context.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt)]))
        let focuses = try context.fetch(FetchDescriptor<TrainingFocus>())

        // What has to fit, asked before anything is written. A place that cannot say how much it
        // has free (some of Files' providers) is not refused.
        let sources = swings.map { videos.appendingPathComponent($0.videoURL.lastPathComponent) }
        let present = sources.filter { fileManager.fileExists(atPath: $0.path) }
        let needed = present.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        if let free = freeSpace(parent), free > 0, free < needed {
            throw Failure.notEnoughSpace(needed: needed, free: free)
        }

        let count = swings.count
        let name = freeName(folderName(madeAt: now), in: parent, fileManager: fileManager)
        let partial = parent.appendingPathComponent(name + partialSuffix, isDirectory: true)
        let scratch = fileManager.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: scratch) }

        do {
            // The records first, and in one go: a store made in the app's own temporary folder
            // before this routine first waits, so a swing deleted while the videos are copied
            // is not read after it has gone
            try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
            try writeStore(swings: swings, focuses: focuses, in: scratch)

            try fileManager.createDirectory(at: partial.appendingPathComponent(videosFolder), withIntermediateDirectories: true)

            // The videos, one at a time, off the main thread
            var missing = 0
            for (index, source) in sources.enumerated() {
                if isCancelled() { throw Failure.cancelled }
                if fileManager.fileExists(atPath: source.path) {
                    let target = partial.appendingPathComponent(videosFolder).appendingPathComponent(source.lastPathComponent)
                    try await Task.detached(priority: .userInitiated) {
                        try FileManager.default.copyItem(at: source, to: target)
                    }.value
                } else {
                    missing += 1
                }
                progress(Double(index + 1) / Double(max(sources.count, 1)))
            }
            if isCancelled() { throw Failure.cancelled }

            // The store is copied over whole
            try fileManager.copyItem(at: scratch, to: partial.appendingPathComponent(libraryFolder))

            let info = Info(
                format: format, libraryVersion: libraryVersion, madeAt: now,
                swings: count, videosMissing: missing, appVersion: appVersion
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(info).write(to: partial.appendingPathComponent(infoName))

            // Whole: it takes its name
            let finished = parent.appendingPathComponent(name, isDirectory: true)
            try fileManager.moveItem(at: partial, to: finished)
            return Made(folder: finished, swings: count, videosMissing: missing)
        } catch {
            try? fileManager.removeItem(at: partial)
            if let failure = error as? Failure { throw failure }
            throw Failure.couldNotWrite(error.localizedDescription)
        }
    }

    /// A store in `folder` holding copies of the swings and focuses, saved and closed
    @MainActor
    private static func writeStore(swings: [RecordedSwing], focuses: [TrainingFocus], in folder: URL) throws {
        let container = try ModelContainer.flushedGolf(url: folder.appendingPathComponent(storeName))
        let target = ModelContext(container)
        target.autosaveEnabled = false
        for swing in swings { target.insert(copy(of: swing)) }
        for focus in focuses { target.insert(copy(of: focus)) }
        try target.save()
    }

    // MARK: Reading a backup

    /// Adds to the library in `context` the swings of the backup in `folder` that it does not
    /// have. It only adds: a swing already in the library, and any file already among its
    /// videos, is left exactly as it is. Each swing is added whole (its video first, then its
    /// record, saved), so stopping part-way leaves nothing half-added.
    ///
    /// The backup is never written to: its store is copied to the app's temporary folder and
    /// opened there, where the app's own migrations bring an older one up to date.
    ///
    /// - Parameters:
    ///   - videos: the folder the library's videos are in
    ///   - isCancelled: asked before each swing
    @MainActor
    static func restore(
        from folder: URL,
        into context: ModelContext,
        videos: URL,
        fileManager: FileManager = .default,
        freeSpace: (URL) -> Int64? = { try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage },
        progress: @MainActor (Double) -> Void = { _ in },
        isCancelled: @MainActor () -> Bool = { false }
    ) async throws -> Restored {
        guard let info = info(of: folder) else { throw Failure.notABackup }
        guard info.format <= format, info.libraryVersion <= libraryVersion else { throw Failure.newerBackup }

        let scratch = fileManager.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: scratch) }
        let backup: ModelContainer
        let theirs: [RecordedSwing]
        do {
            try fileManager.copyItem(at: folder.appendingPathComponent(libraryFolder), to: scratch)
            backup = try ModelContainer.flushedGolf(url: scratch.appendingPathComponent(storeName))
        } catch {
            throw Failure.couldNotRead(error.localizedDescription)
        }
        let reading = ModelContext(backup)
        do {
            theirs = try reading.fetch(FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt)]))
        } catch {
            throw Failure.couldNotRead(error.localizedDescription)
        }

        let ours = try context.fetch(FetchDescriptor<RecordedSwing>())
        var here = Set(ours.map(\.id))
        let backedUp = folder.appendingPathComponent(videosFolder)

        // What has to fit, asked before anything is added
        let needed = theirs.filter { !here.contains($0.id) }.reduce(Int64(0)) { sum, swing in
            let file = backedUp.appendingPathComponent(swing.videoURL.lastPathComponent)
            return sum + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        if let free = freeSpace(videos), free > 0, free < needed {
            throw Failure.notEnoughSpace(needed: needed, free: free)
        }

        var result = Restored()
        for (index, swing) in theirs.enumerated() {
            if isCancelled() {
                result.stoppedEarly = true
                break
            }
            defer { progress(Double(index + 1) / Double(theirs.count)) }
            if here.contains(swing.id) {
                result.alreadyHere += 1
                continue
            }
            let name = swing.videoURL.lastPathComponent
            let from = backedUp.appendingPathComponent(name)
            let to = videos.appendingPathComponent(name)
            guard fileManager.fileExists(atPath: from.path) else {
                result.withoutVideo += 1
                continue
            }
            // A file already there is never written over. The same video (a swing deleted here
            // whose file stayed) serves; a different one under the name keeps the swing out.
            var copied = false
            if fileManager.fileExists(atPath: to.path) {
                guard fileManager.contentsEqual(atPath: from.path, andPath: to.path) else {
                    result.nameTaken += 1
                    continue
                }
            } else {
                let arriving = videos.appendingPathComponent(name + partialSuffix)
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try? FileManager.default.removeItem(at: arriving)
                        try FileManager.default.copyItem(at: from, to: arriving)
                        try FileManager.default.moveItem(at: arriving, to: to)
                    }.value
                } catch {
                    try? fileManager.removeItem(at: arriving)
                    throw Failure.couldNotRead(error.localizedDescription)
                }
                copied = true
            }
            do {
                context.insert(copy(of: swing))
                try context.save()
            } catch {
                context.rollback()
                if copied { try? fileManager.removeItem(at: to) }
                throw Failure.couldNotWrite(error.localizedDescription)
            }
            here.insert(swing.id)
            result.added += 1
        }

        // The focus history, when everything was read: a focus the library lacks is added,
        // but never a second one in force beside the library's own
        if !result.stoppedEarly {
            let theirFocuses = (try? reading.fetch(FetchDescriptor<TrainingFocus>())) ?? []
            let ourFocuses = try context.fetch(FetchDescriptor<TrainingFocus>())
            let known = Set(ourFocuses.map(\.id))
            var inForce = ourFocuses.contains { $0.isActive }
            for focus in theirFocuses.sorted(by: { $0.setAt > $1.setAt }) where !known.contains(focus.id) {
                if focus.isActive {
                    if inForce { continue }
                    inForce = true
                }
                context.insert(copy(of: focus))
            }
            do {
                try context.save()
            } catch {
                context.rollback()
                throw Failure.couldNotWrite(error.localizedDescription)
            }
        }
        return result
    }

    /// What the folder says it is, or nil when it is not a finished backup
    static func info(of folder: URL) -> Info? {
        guard !folder.lastPathComponent.hasSuffix(partialSuffix),
              let data = try? Data(contentsOf: folder.appendingPathComponent(infoName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Info.self, from: data)
    }
}
