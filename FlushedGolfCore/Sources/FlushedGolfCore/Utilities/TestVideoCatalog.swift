// MARK: - TestVideoCatalog.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Utility for discovering and accessing test video footage

import Foundation

// MARK: - TestVideoCatalog

/// Catalog of known test videos for swing analysis testing.
///
/// Test videos are stored in `TestVideos/` directory at the project root.
/// This catalog provides type-safe access to known test videos and
/// supports discovery of additional videos.
public enum TestVideoCatalog {
    // MARK: - Known Videos

    /// Known test videos with documented characteristics
    public enum KnownVideo: String, CaseIterable, Sendable {
        /// Professional swing test video (down-the-line view)
        case proTest = "pro_test"

        /// Down-the-line test video (camera behind golfer, looking at target)
        case dtlTest = "DTL_test"

        /// Face-on test video (camera facing golfer)
        case faceOnTest = "Face On_test"

        /// Sam's test swing video
        case samTest = "sam3_test"

        /// Sam's second test swing video
        case samTest2 = "sam3_test2"

        /// General test video
        case test

        // Legacy cases - mapped to existing videos via filename property
        case amateurSlice = "amateur_slice"
        case lowLight = "low_light"
        case fastTempo = "fast_tempo"

        /// Display name for the video
        public var displayName: String {
            switch self {
            case .proTest: "Pro Test (DTL)"
            case .dtlTest: "DTL Test"
            case .faceOnTest: "Face On Test"
            case .samTest: "Sam Test"
            case .samTest2: "Sam Test 2"
            case .test: "Test"
            case .amateurSlice: "Amateur Slice"
            case .lowLight: "Low Light"
            case .fastTempo: "Fast Tempo"
            }
        }

        /// Filename (without extension)
        /// Legacy cases map to actual existing files
        public var filename: String {
            switch self {
            case .amateurSlice: "sam3_test"
            case .lowLight: "test"
            case .fastTempo: "sam3_test2"
            default: rawValue
            }
        }

        /// Expected video characteristics
        public var characteristics: VideoCharacteristics {
            switch self {
            case .proTest:
                VideoCharacteristics(
                    width: 2160, height: 3572,
                    frameRate: 24, duration: 3.5,
                    cameraAngle: .downTheLine, category: .pro
                )

            case .dtlTest:
                VideoCharacteristics(
                    width: 0, height: 0, // Will be detected
                    frameRate: 30, duration: 0,
                    cameraAngle: .downTheLine, category: .pro
                )

            case .faceOnTest:
                VideoCharacteristics(
                    width: 0, height: 0, // Will be detected
                    frameRate: 30, duration: 0,
                    cameraAngle: .faceOn, category: .pro
                )

            case .samTest, .test:
                VideoCharacteristics(
                    width: 3840, height: 2160,
                    frameRate: 24, duration: 6.9,
                    cameraAngle: .faceOn, category: .amateur
                )

            case .samTest2:
                VideoCharacteristics(
                    width: 2106, height: 2722,
                    frameRate: 24, duration: 4.2,
                    cameraAngle: .faceOn, category: .amateur
                )

            case .amateurSlice, .lowLight, .fastTempo:
                VideoCharacteristics(
                    width: 0, height: 0,
                    frameRate: 24, duration: 0,
                    cameraAngle: .faceOn, category: .edgeCase
                )
            }
        }
    }

    // MARK: - Video Characteristics

    /// Characteristics of a test video
    public struct VideoCharacteristics: Sendable {
        public let width: Int
        public let height: Int
        public let frameRate: Double
        public let duration: TimeInterval
        public let cameraAngle: CameraAngle
        public let category: VideoCategory

        public var resolution: String {
            "\(width)x\(height)"
        }

        public var isPortrait: Bool {
            height > width
        }
    }

    /// Camera angle for the video
    public enum CameraAngle: String, Sendable {
        case faceOn = "face_on"
        case downTheLine = "dtl"
        case behindTarget = "behind_target"
    }

    /// Category of test video
    public enum VideoCategory: String, Sendable {
        case pro
        case amateur
        case edgeCase
    }

    // MARK: - Directory Discovery

    /// The test footage directory URL
    ///
    /// Searches in multiple locations, first match wins:
    /// 1. `FLUSHEDGOLF_TEST_VIDEOS` environment variable (explicit override)
    /// 2. Project TestVideos directory (parent of the working directory)
    /// 3. `~/Projects/FlushedGolf/TestVideos` (macOS only)
    /// 4. `TestVideos` relative to the working directory
    public static var testFootageDirectory: URL? {
        // Explicit override wins. Checked first so it still applies when the
        // repo's TestVideos/ directory exists but holds no footage (it is
        // gitignored; only GroundTruth/ and ExportedTrajectories/ are tracked).
        if let envPath = ProcessInfo.processInfo.environment["FLUSHEDGOLF_TEST_VIDEOS"],
           FileManager.default.fileExists(atPath: envPath) {
            return URL(fileURLWithPath: envPath)
        }

        // Try project TestVideos directory (relative to working directory)
        let projectTestVideos = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .deletingLastPathComponent() // Go up from FlushedGolfCore if we're there
            .appendingPathComponent("TestVideos")

        if FileManager.default.fileExists(atPath: projectTestVideos.path) {
            return projectTestVideos
        }

        // Try home directory path (macOS only - for tests)
        #if os(macOS)
            let homeTestVideos = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Projects/FlushedGolf/TestVideos")
            if FileManager.default.fileExists(atPath: homeTestVideos.path) {
                return homeTestVideos
            }
        #endif

        // Try relative path from current directory
        let relativeTestVideos = URL(fileURLWithPath: "TestVideos")
        if FileManager.default.fileExists(atPath: relativeTestVideos.path) {
            return relativeTestVideos
        }

        return nil
    }

    /// Resolve an arbitrary video filename (e.g. `"IMG_9486.mov"`) in the test
    /// footage directory, trying the common container extensions when the exact
    /// name is absent.
    ///
    /// - Parameter filename: File name with or without extension.
    /// - Returns: URL if a matching file exists, nil otherwise.
    public static func url(forFilename filename: String) -> URL? {
        guard let directory = testFootageDirectory else { return nil }

        let exact = directory.appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: exact.path) {
            return exact
        }

        let stem = (filename as NSString).deletingPathExtension
        for ext in ["mp4", "mov", "m4v", "MP4", "MOV", "M4V"] {
            let candidate = directory.appendingPathComponent("\(stem).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        return nil
    }

    // MARK: - Video Access

    /// Get URL for a known test video
    ///
    /// Searches in order:
    /// 1. Test bundle resources (for embedded test videos)
    /// 2. Main bundle resources
    /// 3. Test footage directory on disk
    ///
    /// - Parameter video: The known video to retrieve
    /// - Returns: URL if the video exists, nil otherwise
    public static func url(for video: KnownVideo) -> URL? {
        let extensions = ["mp4", "mov", "m4v", "MP4", "MOV"]

        // 1. Check test bundle resources first (for unit tests)
        if let testBundle = Bundle(identifier: "FlushedGolf.FlushedGolfCoreTests") {
            for ext in extensions {
                if let url = testBundle.url(forResource: video.filename, withExtension: ext) {
                    return url
                }
            }
        }

        // 2. Check main bundle resources
        for ext in extensions {
            if let url = Bundle.main.url(forResource: video.filename, withExtension: ext) {
                return url
            }
        }

        // 3. Check module bundle (SwiftPM resources)
        #if SWIFT_PACKAGE
            for ext in extensions {
                if let url = Bundle.module.url(forResource: video.filename, withExtension: ext) {
                    return url
                }
            }
        #endif

        // 4. Fall back to test footage directory on disk
        guard let directory = testFootageDirectory else { return nil }

        for ext in extensions {
            let url = directory.appendingPathComponent("\(video.filename).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }

        return nil
    }

    /// Discover all video files in the test footage directory
    ///
    /// - Returns: Array of video URLs found
    public static func discoverVideos() -> [URL] {
        guard let directory = testFootageDirectory else { return [] }

        let videoExtensions = Set(["mp4", "mov", "m4v", "MP4", "MOV", "M4V"])

        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )

            return contents.filter { url in
                videoExtensions.contains(url.pathExtension)
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch {
            return []
        }
    }

    /// Get all available known videos
    ///
    /// - Returns: Array of known videos that exist on disk
    public static func availableKnownVideos() -> [KnownVideo] {
        // Use Set to avoid duplicates from legacy mappings
        var seen = Set<String>()
        return KnownVideo.allCases.filter { video in
            guard url(for: video) != nil else { return false }
            let key = video.filename
            if seen.contains(key) { return false }
            seen.insert(key)
            return true
        }
    }
}

// MARK: - TestFootage

/// Cheap availability checks for test footage, intended for test-enablement
/// traits such as `@Test(.enabled(if: TestFootage.has(.dtlTest)))` so that
/// suites report **skipped** (not failed) when the clips are absent.
///
/// Test videos are gitignored; a fresh checkout has none. Point
/// `FLUSHEDGOLF_TEST_VIDEOS` at a directory of clips to enable these tests.
public enum TestFootage {
    /// Hint appended to skip comments explaining how to enable footage tests.
    public static let enableHint =
        "Add clips to TestVideos/ or set FLUSHEDGOLF_TEST_VIDEOS to a directory of test videos."

    /// True when at least one video file is present in the footage directory.
    public static var any: Bool {
        !TestVideoCatalog.discoverVideos().isEmpty
    }

    /// True when the named known video resolves to a file.
    public static func has(_ video: TestVideoCatalog.KnownVideo) -> Bool {
        TestVideoCatalog.url(for: video) != nil
    }

    /// True when at least one of the given known videos resolves to a file.
    public static func hasAny(of videos: [TestVideoCatalog.KnownVideo]) -> Bool {
        videos.contains { has($0) }
    }

    /// True when a video with the given filename (any common extension) exists
    /// in the footage directory.
    public static func has(filename: String) -> Bool {
        TestVideoCatalog.url(forFilename: filename) != nil
    }
}

