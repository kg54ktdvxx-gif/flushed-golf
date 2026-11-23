import Foundation
import SwiftUI
import UIKit

/// App-wide settings that persist across sessions
/// Syncs with UserPreferences for consistent behavior
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    // MARK: - Reference to UserPreferences (source of truth)

    private let userPrefs = UserPreferences.shared

    // MARK: - Capture Settings

    /// Whether auto-detect swing is enabled by default
    @ObservationIgnored
    @AppStorage("autoDetectSwing") var autoDetectSwing: Bool = true

    /// Default frame rate for recording (240, 120, 60, 30)
    @ObservationIgnored
    @AppStorage("defaultFrameRate") var defaultFrameRate: Double = 240

    // MARK: - Overlay Settings (sync with UserPreferences)

    /// Show skeleton overlay by default in playback
    var showSkeletonOverlay: Bool {
        get { userPrefs.showSkeleton }
        set { userPrefs.showSkeleton = newValue }
    }

    /// Show club path overlay by default in playback
    var showClubPathOverlay: Bool {
        get { userPrefs.showClubTrail }
        set { userPrefs.showClubTrail = newValue }
    }

    /// Show ball flight overlay by default in playback
    var showBallFlightOverlay: Bool {
        get { userPrefs.showBallFlight }
        set { userPrefs.showBallFlight = newValue }
    }

    /// Show shot tracer overlay by default in playback
    var showShotTracerOverlay: Bool {
        get { userPrefs.showShotTracer }
        set { userPrefs.showShotTracer = newValue }
    }

    /// Show ghost (pro comparison) overlay by default in playback
    var showGhostOverlay: Bool {
        get { userPrefs.showGhostOverlay }
        set { userPrefs.showGhostOverlay = newValue }
    }

    // MARK: - App Info

    /// Current app version from bundle
    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    /// Build number from bundle
    var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    /// Full version string
    var fullVersionString: String {
        "v\(appVersion) (\(buildNumber))"
    }

    // MARK: - Device Info

    /// Device model name
    var deviceModel: String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        return machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
    }

    /// iOS version
    var iosVersion: String {
        UIDevice.current.systemVersion
    }

    // MARK: - Storage

    /// The folders the app writes to. Application Support holds the SwiftData store and the
    /// analysis it keeps outside the database (`.default_SUPPORT/_EXTERNAL_DATA`, hidden), which the
    /// count left out before 18 Nov 2026 (Docs/FEATURE_AUDIT_2026-11-17.md §5).
    private var storageDirectories: [URL] {
        let fileManager = FileManager.default
        let kinds: [FileManager.SearchPathDirectory] = [.documentDirectory, .applicationSupportDirectory, .cachesDirectory]
        return kinds.compactMap { fileManager.urls(for: $0, in: .userDomainMask).first } + [fileManager.temporaryDirectory]
    }

    /// Everything the app stores: videos, the swing database and its analysis, caches and temporary files
    func calculateStorageUsed() -> String {
        formatBytes(storageDirectories.reduce(0) { $0 + directorySize(at: $1) })
    }

    /// Clears caches and temporary files. Folders stay (the thumbnail cache creates its folder only
    /// once), and temporary files touched in the last 10 minutes stay, because an import in
    /// progress keeps its video there.
    func clearCache() {
        let fileManager = FileManager.default
        if let cachesURL = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            removeFiles(in: cachesURL)
        }
        removeFiles(in: fileManager.temporaryDirectory, olderThan: Date().addingTimeInterval(-10 * 60))
    }

    /// Removes every file the app keeps outside the database: videos, capture probe clips, MetricKit
    /// reports, caches and old temporary files. The caller deletes the records.
    /// - Returns: the number of files that could not be removed
    @discardableResult
    func removeAllFiles() -> Int {
        let fileManager = FileManager.default
        var failures = 0
        if let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first {
            failures += removeFiles(in: documentsURL)
        }
        clearCache()
        return failures
    }

    // MARK: - Private Helpers

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: []
        ) else { return 0 }

        var size: Int64 = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            size += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return size
    }

    /// Removes the files under `url` (not the folders), optionally only those last modified before `cutoff`
    /// - Returns: the number of files that could not be removed
    @discardableResult
    func removeFiles(in url: URL, olderThan cutoff: Date? = nil) -> Int {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, options: []) else { return 0 }

        var failures = 0
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            if let cutoff, let modified = values?.contentModificationDate, modified > cutoff { continue }
            do {
                try fileManager.removeItem(at: fileURL)
            } catch {
                failures += 1
                AppLog.storage.error("Could not remove \(fileURL.lastPathComponent, privacy: .public): \(error.localizedDescription)")
            }
        }
        return failures
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
