// MARK: - AppLogger.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Centralized logging with compile-time stripping and runtime filtering

import OSLog

// MARK: - AppLog

/// App-wide logging with automatic debug stripping in release builds
public enum AppLog {
    // MARK: - Subsystem

    private static let subsystem = "com.flushedgolf.app"

    // MARK: - Log Level Control

    /// Enable verbose logging (only in DEBUG builds)
    /// Set via Settings > Developer or UserDefaults
    public static var verboseLogging: Bool {
        #if DEBUG
            return UserDefaults.standard.bool(forKey: "verboseLogging")
        #else
            return false // Always disabled in release
        #endif
    }

    // MARK: - Category Loggers

    /// Camera and capture operations
    public static let camera = Logger(subsystem: subsystem, category: "camera")

    /// Video playback
    public static let playback = Logger(subsystem: subsystem, category: "playback")

    /// Video processing and ML analysis
    public static let processing = Logger(subsystem: subsystem, category: "processing")

    /// 3D rendering and skeleton
    public static let render3D = Logger(subsystem: subsystem, category: "render3d")

    /// Connectivity (Watch, Network)
    public static let connectivity = Logger(subsystem: subsystem, category: "connectivity")

    /// User interface
    public static let ui = Logger(subsystem: subsystem, category: "ui")

    /// Storage and persistence
    public static let storage = Logger(subsystem: subsystem, category: "storage")

    /// General/uncategorized
    public static let general = Logger(subsystem: subsystem, category: "general")

    // MARK: - Convenience Methods

    /// Debug log - stripped in release builds
    @inlinable
    public static func debug(_ logger: Logger, _ message: String) {
        #if DEBUG
            if verboseLogging {
                logger.debug("\(message, privacy: .public)")
            }
        #endif
    }

    /// Info log - always logged
    @inlinable
    public static func info(_ logger: Logger, _ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    /// Warning log - always logged
    @inlinable
    public static func warning(_ logger: Logger, _ message: String) {
        logger.warning("\(message, privacy: .public)")
    }

    /// Error log - always logged with full context
    @inlinable
    public static func error(_ logger: Logger, _ message: String, error: Error? = nil) {
        if let error {
            logger.error("\(message, privacy: .public) - Error: \(error.localizedDescription, privacy: .public)")
        } else {
            logger.error("\(message, privacy: .public)")
        }
    }

    /// Critical fault - always logged, may trigger crash reports
    @inlinable
    public static func fault(_ logger: Logger, _ message: String) {
        logger.fault("\(message, privacy: .public)")
    }
}

// MARK: - Log Category

/// Type-safe log categories for category-aware logging without per-file `import OSLog`.
/// Callsites use `appDebug(.camera, "message")` — no privacy annotations, no capture issues.
public enum LogCategory {
    case camera, playback, processing, render3D, connectivity, ui, storage, general

    var logger: Logger {
        switch self {
        case .camera: AppLog.camera
        case .playback: AppLog.playback
        case .processing: AppLog.processing
        case .render3D: AppLog.render3D
        case .connectivity: AppLog.connectivity
        case .ui: AppLog.ui
        case .storage: AppLog.storage
        case .general: AppLog.general
        }
    }
}

// MARK: - Category-Aware Logging

/// Debug log with category — stripped in release builds.
/// Usage: `appDebug(.camera, "Recording started at", timestamp)`
public func appDebug(_ category: LogCategory, _ items: Any..., separator: String = " ") {
    #if DEBUG
        category.logger.debug("\(items.map { "\($0)" }.joined(separator: separator), privacy: .public)")
    #endif
}

/// Warning log with category — always visible, even in release.
/// Usage: `appWarning(.connectivity, "Session not reachable")`
public func appWarning(_ category: LogCategory, _ items: Any..., separator: String = " ") {
    category.logger.warning("\(items.map { "\($0)" }.joined(separator: separator), privacy: .public)")
}

/// Error log with category — always visible, even in release.
/// Usage: `appError(.camera, "Failed to start recording:", error.localizedDescription)`
public func appError(_ category: LogCategory, _ items: Any..., separator: String = " ") {
    category.logger.error("\(items.map { "\($0)" }.joined(separator: separator), privacy: .public)")
}

// MARK: - DebugFileLog

/// Captures print() and OSLog output to a file for external debugging tools.
/// Writes to the app's Documents directory so it can be read from the host machine.
public final class DebugFileLog: @unchecked Sendable {
    public static let shared = DebugFileLog()

    private let fileHandle: FileHandle?
    private let queue = DispatchQueue(label: "com.flushedgolf.filelog", qos: .utility)

    /// Path to the debug log file (in app tmp directory for easy simulator access)
    public let logFileURL: URL

    private init() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flushed_debug.log")
        self.logFileURL = url

        // Create or truncate the file
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.fileHandle = try? FileHandle(forWritingTo: url)

        // Write header
        let header = "=== FlushedGolf Debug Log - \(Date()) ===\n"
        fileHandle?.write(header.data(using: .utf8) ?? Data())
    }

    /// Write a message to the log file
    public func log(_ message: String, level: String = "INFO") {
        queue.async { [weak self] in
            guard let self, let handle = self.fileHandle else { return }
            let timestamp = Self.timestampFormatter.string(from: Date())
            let line = "[\(timestamp)] [\(level)] \(message)\n"
            if let data = line.data(using: .utf8) {
                handle.seekToEndOfFile()
                handle.write(data)
            }
        }
    }

    /// Redirect stdout/stderr to also write to the log file using a pipe.
    /// Call once at app launch.
    public func captureStdout() {
        #if DEBUG
            // Ignore SIGPIPE to prevent crash when debugger disconnects or pipe breaks.
            // Writing to a broken pipe (e.g., original stdout after debugger detach)
            // sends SIGPIPE which terminates the app by default.
            signal(SIGPIPE, SIG_IGN)

            let pipe = Pipe()
            let originalStdout = dup(STDOUT_FILENO)

            // Redirect stdout to our pipe
            dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
            // A pipe is not a terminal, so print() would hold its lines back until a few kilobytes
            // had gathered, and lose them if the app were closed first. Send each line as it is written.
            setvbuf(stdout, nil, _IOLBF, 0)

            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }

                // Write to original stdout (so Xcode console still shows it)
                write(originalStdout, (data as NSData).bytes, data.count)

                // Also write to our log file
                if let text = String(data: data, encoding: .utf8) {
                    guard let self else { return }
                    self.queue.async { [weak self] in
                        guard let fileHandle = self?.fileHandle else { return }
                        let timestamp = DebugFileLog.timestampFormatter.string(from: Date())
                        let prefixed = text.split(separator: "\n", omittingEmptySubsequences: false)
                            .map { "[\(timestamp)] [PRINT] \($0)" }
                            .joined(separator: "\n")
                        if let prefixedData = (prefixed + "\n").data(using: .utf8) {
                            fileHandle.seekToEndOfFile()
                            fileHandle.write(prefixedData)
                        }
                    }
                }
            }

            log("stdout capture started — log file: \(logFileURL.path)")
        #endif
    }

    private static let timestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

// MARK: - FilmLog

/// What happened while filming, written at once and kept across launches, so it can be read off
/// the phone afterwards (`Library/Caches/film_log.txt` in the app's container).
///
/// On 20 Nov 2026 a session ran with no picture reaching the app and nothing recorded why: the
/// camera's messages are debug-level, and the debug log file starts again at every launch.
enum FilmLog {
    static let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("film_log.txt")

    private static let queue = DispatchQueue(label: "com.flushedgolf.filmlog", qos: .utility)
    /// The file is cut back to its newer half when it passes this size
    private static let limit = 400_000

    static func note(_ message: String) {
        let line = "\(Date.now.ISO8601Format()) \(message)\n"
        AppLog.camera.info("FILM \(message, privacy: .public)")
        queue.async {
            let manager = FileManager.default
            if !manager.fileExists(atPath: url.path) {
                manager.createFile(atPath: url.path, contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.write(contentsOf: Data(line.utf8))
            if size > UInt64(limit), let all = try? Data(contentsOf: url) {
                try? all.suffix(limit / 2).write(to: url)
            }
        }
    }
}
