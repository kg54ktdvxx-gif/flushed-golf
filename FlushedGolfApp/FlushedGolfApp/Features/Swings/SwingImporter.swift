// MARK: - SwingImporter.swift

// FlushedGolf - Bring in videos the golfer already has: from Photos or from Files
//
// Several at once (18 Nov 2026, Docs/APP_EXPERIENCE_PLAN_2026-11-17.md §3.3): the club is asked once
// for the batch, the videos are analysed one after another, and their progress shows in a card at
// the top of Swings instead of a sheet that blocked the list. One video opens in review when it's
// done; a batch stays on Swings with each tile filling in. A video that isn't slow motion says so.
//
// Before that, one video at a time behind a sheet. That sheet fixed the older flow
// (CaptureChooserView), which ignored validation errors and sat at "Importing video 0%"
// (Docs/RESTART_REVIEW.md §9 items 2–3): a failure still says why, and a half-imported swing is
// still removed.

import AVFoundation
import FlushedGolfCore
import Photos
import PhotosUI
import SwiftData
import SwiftUI

// MARK: - SwingImporter

@MainActor
@Observable
final class SwingImporter {
    /// Where a video comes from
    enum Source {
        case photos(PhotosPickerItem)
        /// A movie file outside the app (Files, or "Open in Flushed Golf"); copied, never moved
        case file(URL)
    }

    struct Job: Identifiable {
        enum State: Equatable {
            case waiting
            case loading
            /// A long recording is being gone through for its swings
            case finding(progress: Double, found: Int)
            case analysing(progress: Double, stage: String?)
            /// Imported; kept in the card only to show `note`
            case done
            case failed(String)
        }

        let id = UUID()
        let source: Source
        let club: SimplifiedClubCategory
        /// The video's place in its batch: "Video 2 of 3". For a long recording, the swing being
        /// saved: "Swing 3 of 13".
        var title: String
        var state: State = .waiting
        /// Something the golfer should know about an imported video (not slow motion)
        var note: String?
        /// On its own in its batch, so it opens in review when it is done
        var opensWhenDone = false
        /// A long recording whose swings are being saved: how many were found in it
        var swingCount: Int?

        /// Waiting or being imported
        var isActive: Bool {
            switch state {
            case .waiting, .loading, .finding, .analysing: true
            case .done, .failed: false
            }
        }

    }

    /// Videos being imported, and finished ones with something to say
    private(set) var jobs: [Job] = []

    /// A picked batch waiting for its club
    private(set) var pendingBatch: [Source] = []

    /// Drives the club question
    var isAskingClub = false

    /// Set when a single video finishes; the presenting view opens it and clears it
    var finishedSwing: RecordedSwing?

    /// When the swings of an earlier day that were just saved without opening were filmed: they are
    /// in their own day's list, not at the top, so a card says where (`ImportText.filed`)
    private(set) var filedEarlier: [Date] = []

    /// Whether any video is still being imported
    var isBusy: Bool {
        jobs.contains(where: \.isActive)
    }

    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private weak var modelContext: ModelContext?
    /// Jobs from a batch of one, which open in review when done
    @ObservationIgnored private var opensWhenDone: Set<UUID> = []

    // MARK: - Starting

    /// Imports `sources`, asking the club first unless `club` is given. A video on its own opens
    /// in review when it is done; a batch stays on Swings.
    func start(_ sources: [Source], club: SimplifiedClubCategory? = nil, modelContext: ModelContext) {
        guard !sources.isEmpty else { return }
        self.modelContext = modelContext
        if let club {
            enqueue(sources, club: club)
        } else {
            pendingBatch = sources
            isAskingClub = true
        }
    }

    /// The answer to the club question: the batch starts
    func choose(club: SimplifiedClubCategory) {
        let batch = pendingBatch
        pendingBatch = []
        isAskingClub = false
        enqueue(batch, club: club)
    }

    /// Cancel on the club question: the batch is dropped
    func cancelPending() {
        pendingBatch = []
        isAskingClub = false
    }

    /// Removes a finished or failed job from the card
    func dismiss(_ job: Job) {
        jobs.removeAll { $0.id == job.id && !isRunning($0) }
    }

    /// Dismiss on the card that says where earlier swings went
    func dismissFiled() {
        filedEarlier = []
    }

    private func noteIfFiledEarlier(_ swing: RecordedSwing) {
        if !Calendar.current.isDateInToday(swing.recordedAt) { filedEarlier.append(swing.recordedAt) }
    }

    /// A failed video goes to the back of the queue, to be loaded and analysed again
    func retry(_ job: Job) {
        guard let index = jobs.firstIndex(where: { $0.id == job.id }), case .failed = jobs[index].state else { return }
        var again = jobs.remove(at: index)
        again.state = .waiting
        again.note = nil
        jobs.append(again)
        if again.opensWhenDone { opensWhenDone.insert(again.id) }
        if worker == nil {
            worker = Task { await work() }
        }
    }

    #if DEBUG
        /// Development only. Photos hands over a slow-motion clip as its 30 fps render (a 34 s clip
        /// arrived as 195 s on 15 Nov 2026), so this is how a 240 fps camera clip gets into a
        /// simulator build: `xcrun simctl launch <udid> com.flushedgolf.app --uitesting --import-video <path>`.
        func start(fileURL: URL, modelContext: ModelContext) {
            // No one is there to ask on this path: `--import-club irons`, or the last club used.
            // `--import-ask-club` asks all the same, which is how a UI test sees the question.
            let club = ProcessInfo.processInfo.arguments.contains("--import-ask-club") ? nil : Self.launchImportClub
                ?? UserDefaults.standard.string(forKey: "lastSelectedClubCategory").flatMap(SimplifiedClubCategory.init(rawValue:))
                ?? .driver
            start([.file(fileURL)], club: club, modelContext: modelContext)
        }

        /// The path after `--import-video` in the launch arguments, if any
        static var launchImportURL: URL? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "--import-video"), index + 1 < arguments.count else { return nil }
            // A path that does not start with "/" is inside the app's own container, which is
            // where `devicectl device copy to --domain-type appDataContainer` puts a file on a phone
            let path = arguments[index + 1]
            return URL(fileURLWithPath: path.hasPrefix("/") ? path : NSHomeDirectory() + "/" + path)
        }

        /// Development only (`--import-looks <track>`): the looks saved for the recording given
        /// with `--import-video` (`LiveSwingTrack`), for the simulator, which can't run the pose check
        static var launchImportLooks: [LiveSwingTrack.Look]? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "--import-looks"), index + 1 < arguments.count,
                  let text = try? String(contentsOfFile: arguments[index + 1], encoding: .utf8) else { return nil }
            return LiveSwingTrack.looks(from: text)
        }

        /// The club after `--import-club` in the launch arguments ("driver", "irons", "wedges"), if any
        static var launchImportClub: SimplifiedClubCategory? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "--import-club"), index + 1 < arguments.count else { return nil }
            return SimplifiedClubCategory.allCases.first { $0.rawValue.lowercased() == arguments[index + 1].lowercased() }
        }
    #else
        static var launchImportLooks: [LiveSwingTrack.Look]? { nil }
    #endif

    // MARK: - The queue

    private func enqueue(_ sources: [Source], club: SimplifiedClubCategory) {
        let added = sources.enumerated().map { index, source in
            let title = sources.count == 1 ? "Video" : "Video \(index + 1) of \(sources.count)"
            return Job(source: source, club: club, title: title, opensWhenDone: sources.count == 1)
        }
        if added.count == 1, let only = added.first { opensWhenDone.insert(only.id) }
        jobs.append(contentsOf: added)
        if worker == nil {
            filedEarlier = []
            worker = Task { await work() }
        }
    }

    /// One video at a time: analysis is heavy, and two at once would be slower than one after another
    private func work() async {
        while let index = jobs.firstIndex(where: { $0.state == .waiting }) {
            await run(jobs[index].id)
        }
        worker = nil
    }

    private func isRunning(_ job: Job) -> Bool {
        switch job.state {
        case .loading, .finding, .analysing: true
        default: false
        }
    }

    private func update(_ id: UUID, _ change: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
    }

    private func run(_ id: UUID) async {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        guard let modelContext else {
            // The library has gone. It never does while the app runs, but returning here with the
            // video still waiting made `work()` pick it again at once, for ever, on the main
            // actor (found 19 Nov 2026, by a test whose store had been released)
            fail(id, "The video couldn't be saved.")
            return
        }
        update(id) { $0.state = .loading }

        // 1. A movie file the importer owns
        let loaded = await load(job.source)
        guard case let .success(movie) = loaded else {
            if case let .failure(failure) = loaded { fail(id, failure.message) }
            return
        }
        let note = await Self.slowMotionNote(for: movie.url, libraryBlocked: movie.libraryBlocked)

        // The clip to save, and when it was filmed. Until 25 Dec 2026 a clip was dated when it was
        // imported, so an old swing counted in this week's tempo (audit B7, 22 Nov 2026)
        var clip = movie.url
        let movieDate = try? await AVURLAsset(url: movie.url).load(.creationDate)?.load(.dateValue)
        var filmedAt = Self.filmedAt(photos: movie.filmedAt, movie: movieDate)

        // 2. A long recording: every swing in it, each saved as its own
        let length = (try? await AVURLAsset(url: movie.url).load(.duration).seconds) ?? 0
        if length > SwingSplitter.shortestRecording {
            update(id) { $0.state = .finding(progress: 0, found: 0) }
            let recording = movie.url
            let savedLooks = Self.launchImportLooks
            // Nil when the recording couldn't be gone through, which is not the same as no swing in it
            let swings = await Task.detached(priority: .userInitiated) { [weak self] in
                try? await SwingSplitter.findSwings(in: recording, savedLooks: savedLooks) { progress, found in
                    Task { @MainActor in
                        self?.update(id) {
                            if case .finding = $0.state { $0.state = .finding(progress: progress, found: found) }
                        }
                    }
                }
            }.value
            switch Self.plan(found: swings?.count, length: length) {
            case .whole:
                break
            case .eachSwing:
                await importSwings(swings ?? [], from: movie.url, filmedAt: filmedAt, libraryBlocked: movie.libraryBlocked, job: job, modelContext: modelContext)
                return
            case .onlySwing:
                // Too long to analyse whole, so its one swing is cut out and goes on as the clip
                // (until 25 Dec 2026 it failed as "Video too long", audit B8)
                guard let found = swings?.first, let cut = await Self.cut(found, from: movie.url) else {
                    try? FileManager.default.removeItem(at: movie.url)
                    fail(id, ImportText.notCut)
                    return
                }
                try? FileManager.default.removeItem(at: movie.url)
                clip = cut
                filmedAt = filmedAt?.addingTimeInterval(found.start)
            case .nothingToSave:
                try? FileManager.default.removeItem(at: movie.url)
                fail(id, (swings == nil ? ImportText.notSearched : ImportText.noSwing) + (movie.libraryBlocked ? Self.accessHint : ""))
                return
            }
        }

        // 3. Saved as a swing and analysed
        switch await importOne(clip, club: job.club, id: id, filmedAt: filmedAt, libraryBlocked: movie.libraryBlocked, modelContext: modelContext) {
        case let .failure(failure):
            fail(id, failure.message)
        case let .success(swing):
            // Done: off the card unless it has something to say
            if let note {
                update(id) {
                    $0.state = .done
                    $0.note = note
                }
            } else {
                jobs.removeAll { $0.id == id }
            }
            if opensWhenDone.remove(id) != nil {
                finishedSwing = swing
            } else {
                noteIfFiledEarlier(swing)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    /// What a recording long enough to be searched becomes
    enum Plan: Equatable {
        /// Imported whole, as a short clip is
        case whole
        /// Its one swing, cut out: the recording is longer than the analysis takes
        case onlySwing
        /// Every swing, cut out and saved as its own
        case eachSwing
        /// Too long to import whole, and no swing to cut from it
        case nothingToSave
    }

    /// - Parameter found: how many swings the search found; nil when it couldn't be done
    static func plan(found: Int?, length: TimeInterval) -> Plan {
        let count = found ?? 0
        if count > 1 { return .eachSwing }
        guard length > VideoValidation.maximumDuration else { return .whole }
        return count == 1 ? .onlySwing : .nothingToSave
    }

    /// When a video was filmed: Photos knows best (the golfer may have put its date right there, and
    /// the picker's file can carry the date it was made), then the movie. Nil when neither has a
    /// date that can be true; the swing is then dated now.
    static func filmedAt(photos: Date?, movie: Date?, now: Date = Date()) -> Date? {
        // 1904 and 1970 are a movie's and a computer's "no date"
        let earliest = Date(timeIntervalSince1970: 946_684_800) // 1 Jan 2000
        #if DEBUG
            // `--import-dated-now`: the simulators' fixture library and the UI tests expect today
            if ProcessInfo.processInfo.arguments.contains("--import-dated-now") { return nil }
        #endif
        return [photos, movie].compactMap(\.self).first { $0 > earliest && $0 <= now }
    }

    /// One swing cut from a recording into a temporary file; nil when it can't be
    private static func cut(_ found: SwingSplitter.Found, from recording: URL) async -> URL? {
        let cut = FileManager.default.temporaryDirectory.appendingPathComponent("swing-\(UUID().uuidString).mov")
        let wasCut = await Task.detached(priority: .userInitiated) {
            (try? await SwingSplitter.cut(found, from: recording, to: cut)) != nil
        }.value
        guard wasCut else {
            try? FileManager.default.removeItem(at: cut)
            return nil
        }
        return cut
    }

    /// One movie file saved as a swing and analysed. The job's state follows the analysis.
    /// - Parameter filmedAt: when the swing was filmed, if known; otherwise it is dated now
    private func importOne(
        _ url: URL,
        club: SimplifiedClubCategory,
        id: UUID,
        filmedAt: Date?,
        libraryBlocked: Bool,
        modelContext: ModelContext
    ) async -> Result<RecordedSwing, LoadFailure> {
        let viewModel = CaptureViewModel(
            cameraService: CameraService(),
            metadataExtractor: MetadataExtractor(),
            thumbnailGenerator: ThumbnailGenerator(),
            modelContext: modelContext,
            services: LiveServiceContainer.shared
        )
        // Imported clips can be from either view; the pipeline detects it
        viewModel.selectedCameraAngle = .unknown
        viewModel.selectedClubCategory = club
        defer { viewModel.cleanup() }

        let swingBeforeImport = viewModel.lastProcessedSwing
        await viewModel.importVideo(url: url)
        guard let swing = viewModel.lastProcessedSwing, swing !== swingBeforeImport else {
            return .failure(LoadFailure(message: (Self.readable(viewModel.error) ?? "The video couldn't be saved.") + (libraryBlocked ? Self.accessHint : "")))
        }
        if let filmedAt {
            swing.recordedAt = filmedAt
            try? modelContext.save()
        }

        update(id) { $0.state = .analysing(progress: 0, stage: nil) }
        while swing.isProcessing {
            let progress = swing.processingProgress, stage = swing.processingStage
            update(id) { $0.state = .analysing(progress: progress, stage: stage) }
            try? await Task.sleep(for: .milliseconds(200))
        }

        // Failed, not stopped: a stopped analysis (the phone locked) keeps the swing, which is
        // finished when the app is back in front (audit A5, 1 Dec 2026)
        if Self.isFailedImport(swing) {
            // Analysis threw (unsupported resolution or frame rate, unreadable track). The swing
            // is useless without analysis and would sit in the list, so remove it and say why.
            let reason = Self.readable(viewModel.error) ?? "The swing couldn't be analysed."
            try? FileManager.default.removeItem(at: swing.videoURL)
            modelContext.delete(swing)
            try? modelContext.save()
            return .failure(LoadFailure(message: reason + (libraryBlocked ? Self.accessHint : "")))
        }
        return .success(swing)
    }

    /// An import whose analysis failed is removed; one whose analysis was only stopped (the phone
    /// locked) is kept and finished later (audit A5, 1 Dec 2026)
    static func isFailedImport(_ swing: RecordedSwing) -> Bool {
        swing.analysisFailure != nil
    }

    /// A long recording's swings, each cut out and imported in turn. The recording itself is not
    /// kept: only its swings are.
    private func importSwings(
        _ swings: [SwingSplitter.Found],
        from recording: URL,
        filmedAt filmed: Date?,
        libraryBlocked: Bool,
        job: Job,
        modelContext: ModelContext
    ) async {
        let id = job.id
        opensWhenDone.remove(id)
        update(id) { $0.swingCount = swings.count }
        var saved = 0
        for (index, found) in swings.enumerated() {
            update(id) {
                $0.title = ImportText.swing(index + 1, of: swings.count)
                $0.state = .loading
            }
            guard let cut = await Self.cut(found, from: recording) else { continue }
            // Dated when it was filmed: the recording's own time plus the swing's place in it
            let result = await importOne(
                cut, club: job.club, id: id, filmedAt: filmed.map { $0.addingTimeInterval(found.start) },
                libraryBlocked: libraryBlocked, modelContext: modelContext
            )
            if case let .success(swing) = result {
                saved += 1
                noteIfFiledEarlier(swing)
            }
            try? FileManager.default.removeItem(at: cut)
        }
        try? FileManager.default.removeItem(at: recording)

        if saved == 0 {
            fail(id, "No swing could be saved from this video.")
        } else if saved < swings.count {
            update(id) {
                $0.state = .done
                $0.note = ImportText.partly(saved: saved, of: swings.count)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            jobs.removeAll { $0.id == id }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    private func fail(_ id: UUID, _ message: String) {
        opensWhenDone.remove(id)
        update(id) { $0.state = .failed(message) }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    // MARK: - Loading

    private struct LoadFailure: Error {
        let message: String
    }

    /// A temporary copy the importer owns, whether Photos refused the slow-motion original, and
    /// Photos' own date for the video where the app may see it
    private func load(_ source: Source) async -> Result<(url: URL, libraryBlocked: Bool, filmedAt: Date?), LoadFailure> {
        switch source {
        case let .file(url):
            return Self.copy(url, securityScoped: true).map { ($0, false, nil) }
        case let .photos(item):
            switch await Self.slowMotionOriginal(for: item) {
            case let .original(url, filmedAt):
                return .success((url, false, filmedAt))
            case let .notAvailable(libraryBlocked, filmedAt):
                // An ordinary video, or the library could not be read: take what the picker gives
                do {
                    guard let loaded = try await item.loadTransferable(type: VideoTransferable.self) else {
                        return .failure(LoadFailure(message: "This video couldn't be loaded from Photos."))
                    }
                    return .success((loaded.url, libraryBlocked, filmedAt))
                } catch {
                    return .failure(LoadFailure(message: "This video couldn't be loaded from Photos. \(error.localizedDescription)"))
                }
            }
        }
    }

    /// Copies a movie to a temporary file. A file from Files or another app is security-scoped:
    /// reading it needs access asked for and given back.
    private nonisolated static func copy(_ url: URL, securityScoped: Bool) -> Result<URL, LoadFailure> {
        let accessing = securityScoped && url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased())
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            return .success(copy)
        } catch {
            return .failure(LoadFailure(message: "This file couldn't be read. \(error.localizedDescription)"))
        }
    }

    // MARK: - Slow motion

    /// Slow motion is from 100 frames a second up; the iPhone films it at 120 or 240
    nonisolated static let slowMotionFrameRate: Float = 100

    /// What to tell the golfer when a video isn't slow motion: the club path still works, timing and
    /// the strike are less exact. Nil for slow motion, or when the frame rate can't be read.
    nonisolated static func slowMotionNote(for url: URL, libraryBlocked: Bool) async -> String? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let rate = try? await track.load(.nominalFrameRate), rate > 0
        else { return nil }
        return slowMotionNote(frameRate: rate, libraryBlocked: libraryBlocked)
    }

    nonisolated static func slowMotionNote(frameRate: Float, libraryBlocked: Bool) -> String? {
        guard frameRate < slowMotionFrameRate else { return nil }
        if libraryBlocked {
            // Probably a slow-motion clip that arrived as its 30 fps render
            return "Imported at \(Int(frameRate.rounded())) fps, not in slow motion: Photos access is limited. "
                + "Allow full access in Settings › Apps › Flushed Golf › Photos, then import it again."
        }
        return "Not slow motion (\(Int(frameRate.rounded())) fps): the club path works, but timing and the strike are less exact. "
            + "Use Slo-mo in the Camera app."
    }

    // MARK: - Slow-motion originals

    enum OriginalResult: Sendable {
        /// The camera's own file, copied to a temporary file the importer owns
        case original(URL, filmedAt: Date?)
        /// Not a slow-motion video, or (`libraryBlocked`) Photos would not let the app look
        case notAvailable(libraryBlocked: Bool, filmedAt: Date? = nil)
    }

    /// The camera's own file for a slow-motion video.
    ///
    /// The picker hands over a slow-motion video with the effect baked in: a 30 fps render several
    /// times the clip's length (a 34 s, 240 fps clip arrived as 195 s on 15 Nov 2026; Apple staff
    /// confirm it, developer.apple.com/forums/thread/693127). The swing needs the 240 frames a
    /// second, and only PhotoKit gives them: the asset's `.video` resource is the original data.
    /// That needs library access, which the picker alone does not; when it is refused the caller
    /// falls back to the picker's file.
    nonisolated static func slowMotionOriginal(for item: PhotosPickerItem) async -> OriginalResult {
        // Only a picker created with `photoLibrary: .shared()` gives identifiers
        guard let identifier = item.itemIdentifier else { return .notAvailable(libraryBlocked: false) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { return .notAvailable(libraryBlocked: true) }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            // With limited access the picked item is only visible if it is in the allowed set
            return .notAvailable(libraryBlocked: status == .limited)
        }
        guard usesOriginal(mediaType: asset.mediaType, subtypes: asset.mediaSubtypes),
              let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .video })
        else { return .notAvailable(libraryBlocked: false, filmedAt: asset.creationDate) }

        let fileExtension = (resource.originalFilename as NSString).pathExtension.lowercased()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension.isEmpty ? "mov" : fileExtension)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true // the original may be in iCloud only
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
            return .original(url, filmedAt: asset.creationDate)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return .notAvailable(libraryBlocked: false, filmedAt: asset.creationDate)
        }
    }

    /// Whether an asset is imported from its original file and not from the picker's version.
    /// Only slow-motion (high frame rate) videos: for any other video the picker's file is the
    /// current edit at its own frame rate, and a trim made in Photos should be respected.
    nonisolated static func usesOriginal(mediaType: PHAssetMediaType, subtypes: PHAssetMediaSubtype) -> Bool {
        mediaType == .video && subtypes.contains(.videoHighFrameRate)
    }

    // MARK: - Messages

    /// Added to a failure when Photos would not give the original: the likeliest cause is a
    /// slow-motion clip arriving as its long 30 fps render.
    private static let accessHint =
        "\n\nSlow-motion videos need full Photos access to import at their real frame rate. Allow it in Settings › Apps › Flushed Golf › Photos."

    /// "Analysis failed: Video resolution 640x360 is below the minimum…" → the part after the prefix.
    private static func readable(_ error: String?) -> String? {
        guard let error, !error.isEmpty else { return nil }
        if let range = error.range(of: "Analysis failed: ") {
            return String(error[range.upperBound...])
        }
        return error
    }
}

// MARK: - VideoTransferable

/// A movie from Photos, copied to a temporary file the importer owns.
struct VideoTransferable: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("mov")
            try FileManager.default.copyItem(at: received.file, to: tempURL)
            return Self(url: tempURL)
        }
    }
}

// MARK: - ImportText

/// What Import says about a long recording, worked out apart from the views
enum ImportText {
    /// While a long recording is gone through: "Looking for swings…", then "Looking for swings… 4 found"
    static func finding(found: Int) -> String {
        found == 0 ? "Looking for swings…" : "Looking for swings… \(found) found"
    }

    /// "Swing 3 of 13"
    static func swing(_ number: Int, of count: Int) -> String {
        "Swing \(number) of \(count)"
    }

    /// A recording over a minute with no swing found in it, one that couldn't be gone through, and
    /// one whose swing couldn't be cut out
    /// (It doesn't say to trim it in Photos: a slow-motion video is imported from its original,
    /// which a trim leaves as it was.)
    static let noSwing = "No swing was found in this video, and it's too long to import whole. A minute is the most."
    static let notSearched = "This video couldn't be searched for swings. Keep the app open and try again."
    static let notCut = "The swing couldn't be cut from this video."

    /// Where swings filmed on an earlier day went: "3 swings are under the day they were filmed,
    /// Wed 20 Nov."
    static func filed(_ dates: [Date]) -> String? {
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let from = SwingText.dayTitle(first), to = SwingText.dayTitle(last)
        let what = dates.count == 1 ? "1 swing is" : "\(dates.count) swings are"
        guard from != to else { return "\(what) under the day \(dates.count == 1 ? "it was" : "they were") filmed, \(from)." }
        return "\(what) under the days they were filmed, \(from) to \(to)."
    }

    /// When some of a recording's swings could not be saved
    static func partly(saved: Int, of count: Int) -> String {
        "\(saved) of \(count) swings were imported from this video."
    }
}
