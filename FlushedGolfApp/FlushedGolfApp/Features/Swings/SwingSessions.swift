// MARK: - SwingSessions.swift

// FlushedGolf - How the library groups and names swings: the filter chips, practice sessions and
// the words for a club and a view
//
// Sessions split where more than 30 minutes pass between swings. Moved out of SwingsView.swift
// when home was rebuilt (redesign R5, 19 Nov 2026).

import FlushedGolfCore
import Foundation
import SwiftData

// MARK: - SwingFilter

enum SwingFilter: String, CaseIterable, Identifiable {
    case all, driver, irons, wedges, starred

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .driver: "Driver"
        case .irons: "Irons"
        case .wedges: "Wedges"
        case .starred: "Starred"
        }
    }

    func matches(_ swing: RecordedSwing) -> Bool {
        let club = swing.club?.lowercased() ?? ""
        switch self {
        case .all: return true
        case .driver: return club.contains("driver") || club.contains("wood")
        case .irons: return club.contains("iron")
        case .wedges: return club.contains("wedge")
        case .starred: return swing.isFavorite
        }
    }
}

// MARK: - ComparePair

/// Two swings picked in Select, for Compare
struct ComparePair: Identifiable {
    let primary: RecordedSwing
    let secondary: RecordedSwing
    var id: UUID { primary.id }
}

// MARK: - SwingSession

/// Swings recorded close together: one practice session
struct SwingSession: Identifiable {
    struct Tile: Identifiable {
        let swing: RecordedSwing
        /// "Swing N" within its day
        let number: Int
        var id: UUID { swing.id }
    }

    /// The swings shown, newest first
    let tiles: [Tile]
    /// Every swing in the session, shown or not: a filter or a search hides some
    var total: Int

    init(tiles: [Tile], total: Int? = nil) {
        self.tiles = tiles
        self.total = total ?? tiles.count
    }

    /// More than this between two swings starts a new session
    static let gap: TimeInterval = 30 * 60

    var id: UUID { tiles.last?.swing.id ?? UUID() }
    var start: Date { tiles.last?.swing.recordedAt ?? .distantPast }
    var end: Date { tiles.first?.swing.recordedAt ?? .distantPast }

    /// "Today", "Yesterday" or "Sat 31 Oct"
    var dayTitle: String { SwingText.dayTitle(start) }

    /// "13:23 – 14:03", or one time for a single swing
    var timeRange: String {
        let first = start.formatted(date: .omitted, time: .shortened)
        let last = end.formatted(date: .omitted, time: .shortened)
        return first == last ? first : "\(first) – \(last)"
    }

    /// The club every swing shown used; two clubs both named, the one used more first ("Irons,
    /// Driver"; level, the one used most recently first); three or more, "Mixed". Until 7 Dec 2026
    /// a club with over half the swings named the whole session.
    var club: String? {
        let clubs = tiles.compactMap { $0.swing.club.map(SwingText.shortClubName) }
        guard !clubs.isEmpty else { return nil }
        let counts = Dictionary(clubs.map { ($0, 1) }, uniquingKeysWith: +)
        guard counts.count <= 2 else { return "Mixed" }
        var names: [String] = []
        for club in clubs where !names.contains(club) { names.append(club) }
        // A stable sort: clubs level on count stay newest first
        return names.sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }.joined(separator: ", ")
    }

    /// The tempos measured in the swings shown
    private var tempos: [Double] {
        tiles.compactMap { tile in
            guard let ratio = tile.swing.decodedMetrics?.tempoRatio, ratio > 0, ratio.isFinite else { return nil }
            return Double(ratio)
        }
    }

    var averageTempo: Double? {
        let ratios = tempos
        guard !ratios.isEmpty else { return nil }
        return ratios.reduce(0, +) / Double(ratios.count)
    }

    /// The line under the day: "6 swings · Irons · Average tempo 3½:1". With some hidden by the Starred
    /// chip, "1 starred of 6 swings"; by another chip or a search, "2 of 6 swings · …".
    func summary(starredOnly: Bool) -> String {
        if starredOnly { return "\(tiles.count) starred of \(Self.count(total))" }
        var parts = [tiles.count < total ? "\(tiles.count) of \(Self.count(total))" : Self.count(total)]
        if let club { parts.append(club) }
        if let averageTempo { parts.append((tempos.count > 1 ? "Average tempo " : "Tempo ") + SwingText.tempo(averageTempo)) }
        return parts.joined(separator: " · ")
    }

    private static func count(_ swings: Int) -> String {
        swings == 1 ? "1 swing" : "\(swings) swings"
    }

    /// The practice sessions of `all` swings, showing the `visible` ones and numbering each within
    /// its day. A session is when the golfer practised, so hiding swings with a chip or a search
    /// doesn't split one in two; a session with nothing to show is left out.
    static func sessions(visible: [RecordedSwing], all: [RecordedSwing]) -> [SwingSession] {
        let calendar = Calendar.current
        var numberByID: [UUID: Int] = [:]
        for (_, daySwings) in Dictionary(grouping: all, by: { calendar.startOfDay(for: $0.recordedAt) }) {
            for (index, swing) in daySwings.sorted(by: { $0.recordedAt < $1.recordedAt }).enumerated() {
                numberByID[swing.id] = index + 1
            }
        }

        let visibleIDs = Set(visible.map(\.id))
        let knownIDs = Set(all.map(\.id))
        let everything = all + visible.filter { !knownIDs.contains($0.id) }

        var result: [SwingSession] = []
        var current: [RecordedSwing] = []
        func close() {
            let shown = current.filter { visibleIDs.contains($0.id) }
            if !shown.isEmpty {
                result.append(SwingSession(
                    tiles: shown.map { Tile(swing: $0, number: numberByID[$0.id] ?? 0) },
                    total: current.count
                ))
            }
            current = []
        }
        for swing in everything.sorted(by: { $0.recordedAt > $1.recordedAt }) {
            if let previous = current.last?.recordedAt,
               previous.timeIntervalSince(swing.recordedAt) > gap || !calendar.isDate(previous, inSameDayAs: swing.recordedAt) {
                close()
            }
            current.append(swing)
        }
        close()
        return result
    }
}

// MARK: - SwingDay

/// A day's swings, newest first, for choosing one to compare with
struct SwingDay: Identifiable {
    let start: Date
    let tiles: [SwingSession.Tile]

    var id: Date { start }
    var title: String { SwingText.dayTitle(start) }

    /// The `visible` swings by day, newest day first, each numbered within its day among `all`
    static func days(visible: [RecordedSwing], all: [RecordedSwing]) -> [SwingDay] {
        let calendar = Calendar.current
        var result: [SwingDay] = []
        for session in SwingSession.sessions(visible: visible, all: all) {
            let day = calendar.startOfDay(for: session.start)
            if let last = result.last, last.start == day {
                result[result.count - 1] = SwingDay(start: day, tiles: last.tiles + session.tiles)
            } else {
                result.append(SwingDay(start: day, tiles: session.tiles))
            }
        }
        return result
    }
}

// MARK: - SwingDeletion

/// Deleting a swing for good: its place in the library, then its video
enum SwingDeletion {
    /// Takes the swing out of the library and saves that before the video file is touched. Until
    /// 20 Nov 2026 the file went first and nothing was saved: closing the app in the next second
    /// or two brought the swing back with no video to play.
    /// - Returns: false if the library could not be saved; the swing and its video are then kept
    @MainActor
    @discardableResult
    static func delete(_ swing: RecordedSwing, in context: ModelContext, fileManager: FileManager = .default) -> Bool {
        let video = swing.videoURL
        // Its analysis stops first, so nothing goes on working on a video about to go (audit A7)
        AnalysisTasks.cancel(swing.id)
        context.delete(swing)
        do {
            try context.save()
        } catch {
            context.rollback()
            AppLog.storage.error("Failed to delete a swing: \(error.localizedDescription)")
            return false
        }
        do {
            try fileManager.removeItem(at: video)
        } catch {
            // The swing is gone from the library; a file left behind is found by Settings' recovery row
            AppLog.storage.error("Failed to delete video file: \(error.localizedDescription)")
        }
        return true
    }
}

// MARK: - SwingText

/// How a swing's club, view and tempo are written across the app
enum SwingText {
    /// "Driver (1W - 3W)" → "Driver".
    static func shortClubName(_ club: String) -> String {
        club.components(separatedBy: " (").first ?? club
    }

    static func viewName(_ cameraAngle: String?) -> String? {
        switch cameraAngle {
        case "dtl": "From behind"
        case "face_on": "Face on"
        default: nil
        }
    }

    /// "3½:1": to the nearest half, as fine as the measurement is (20 Nov 2026; it was "3.4:1")
    static func tempo(_ ratio: Double) -> String {
        SwingObservations.Tempo.written(ratio)
    }

    /// "tempo about 3 and a half to 1", for VoiceOver
    static func tempoSpoken(_ ratio: Double) -> String {
        "tempo about " + SwingObservations.Tempo.spoken(ratio)
    }

    /// "Today", "Yesterday" or "Sat 31 Oct"
    static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

// MARK: - SwingFileProtection

/// How the swing videos are protected on the phone.
///
/// Until 20 Nov 2026 the Documents folder was set to "complete" protection: nothing in it can be
/// opened, and no file made in it, while the phone is locked. But swings are imported, saved and
/// analysed in the background, and all of that fails the moment the phone locks part-way. (It
/// showed on the Mac first: with its screen locked, the simulator could not make a file there.)
/// The store itself, in the app group, was never set that way.
///
/// Now it is the protection iPhone gives app files by default: encrypted with the passcode until
/// the phone is first unlocked after a restart, and available from then on.
enum SwingFileProtection {
    static let level = URLFileProtection.completeUntilFirstUserAuthentication

    /// Sets the folder, so new files take the level, and each file already in it that has another.
    /// A file can't be changed while the phone is locked; the app does this when it is opened,
    /// and what could not be changed is tried again the next time.
    static func apply(
        to folder: URL,
        fileManager: FileManager = .default,
        current: (URL) -> URLFileProtection? = { try? $0.resourceValues(forKeys: [.fileProtectionKey]).fileProtection },
        set: (URL) throws -> Void = { try ($0 as NSURL).setResourceValue(level, forKey: .fileProtectionKey) }
    ) {
        var urls = [folder]
        urls += (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileProtectionKey])) ?? []
        for url in urls where current(url) != level {
            do {
                try set(url)
            } catch {
                AppLog.general.error("Could not set file protection on \(url.lastPathComponent, privacy: .public): \(error.localizedDescription)")
            }
        }
    }
}

extension SwingSession {
    /// Every swing the sessions show, in the order they are shown: sessions top to bottom, each
    /// session's swings as its card lists them
    static func reviewOrder(of sessions: [SwingSession]) -> [UUID] {
        sessions.flatMap { $0.tiles.map(\.swing.id) }
    }
}
