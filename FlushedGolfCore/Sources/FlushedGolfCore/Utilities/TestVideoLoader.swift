// MARK: - TestVideoLoader.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Utility for loading and managing test video files

import AVFoundation
import Foundation

// MARK: - TestVideoLoader

/// Utility class for loading test videos.
///
/// Provides convenient methods to load videos by category and print
/// diagnostic information about the test video environment.
public final class TestVideoLoader: Sendable {
    // MARK: - Singleton

    /// Shared instance
    public static let shared = TestVideoLoader()

    // MARK: - Initialization

    public init() {}

    // MARK: - Video Loading

    /// Load all pro-level test videos
    ///
    /// - Returns: Array of URLs for pro-level test videos
    public func loadProVideos() -> [URL] {
        let proVideos: [TestVideoCatalog.KnownVideo] = [.proTest]
        return proVideos.compactMap { TestVideoCatalog.url(for: $0) }
    }

    /// Load all amateur test videos
    ///
    /// - Returns: Array of URLs for amateur test videos
    public func loadAmateurVideos() -> [URL] {
        // Return videos in amateur category
        let amateurVideos: [TestVideoCatalog.KnownVideo] = [.samTest, .samTest2, .test]
        var seen = Set<String>()
        return amateurVideos.compactMap { video -> URL? in
            guard let url = TestVideoCatalog.url(for: video) else { return nil }
            let path = url.path
            if seen.contains(path) { return nil }
            seen.insert(path)
            return url
        }
    }

    /// Load all edge case test videos
    ///
    /// - Returns: Array of URLs for edge case test videos
    public func loadEdgeCaseVideos() -> [URL] {
        let edgeCaseVideos: [TestVideoCatalog.KnownVideo] = [.lowLight, .fastTempo]
        var seen = Set<String>()
        return edgeCaseVideos.compactMap { video -> URL? in
            guard let url = TestVideoCatalog.url(for: video) else { return nil }
            let path = url.path
            if seen.contains(path) { return nil }
            seen.insert(path)
            return url
        }
    }

    /// Load all available test videos
    ///
    /// - Returns: Array of all test video URLs
    public func loadAllVideos() -> [URL] {
        TestVideoCatalog.discoverVideos()
    }

    // MARK: - Video Info

    /// Get video information for a URL
    ///
    /// - Parameter url: Video file URL
    /// - Returns: VideoInfo if video is valid
    public func getVideoInfo(url: URL) async -> VideoInfo? {
        let asset = AVURLAsset(url: url)

        do {
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)

            guard let videoTrack = tracks.first else { return nil }

            let size = try await videoTrack.load(.naturalSize)
            let frameRate = try await videoTrack.load(.nominalFrameRate)
            let transform = try await videoTrack.load(.preferredTransform)

            // Check if video is rotated (portrait mode)
            let isPortrait = abs(transform.b) == 1 && abs(transform.c) == 1
            let actualWidth = isPortrait ? Int(size.height) : Int(size.width)
            let actualHeight = isPortrait ? Int(size.width) : Int(size.height)

            return await VideoInfo(
                url: url,
                width: actualWidth,
                height: actualHeight,
                frameRate: Double(frameRate),
                duration: CMTimeGetSeconds(duration),
                codec: getCodecName(for: videoTrack)
            )
        } catch {
            return nil
        }
    }

    private func getCodecName(for track: AVAssetTrack) async -> String {
        do {
            let formatDescriptions = try await track.load(.formatDescriptions)
            if let formatDesc = formatDescriptions.first {
                let fourCC = CMFormatDescriptionGetMediaSubType(formatDesc)
                return fourCCToString(fourCC)
            }
        } catch {
            // Ignore
        }
        return "unknown"
    }

    private func fourCCToString(_ code: FourCharCode) -> String {
        let chars: [Character] = [
            Character(UnicodeScalar(UInt8((code >> 24) & 0xFF))),
            Character(UnicodeScalar(UInt8((code >> 16) & 0xFF))),
            Character(UnicodeScalar(UInt8((code >> 8) & 0xFF))),
            Character(UnicodeScalar(UInt8(code & 0xFF)))
        ]
        return String(chars)
    }

    // MARK: - Diagnostics

    /// Print diagnostic information about test video setup
    public func printDiagnostics() {
        _ = TestVideoCatalog.testFootageDirectory

        for video in TestVideoCatalog.availableKnownVideos() {
            _ = TestVideoCatalog.url(for: video)
        }

        let allVideos = TestVideoCatalog.discoverVideos()
        for url in allVideos {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            _ = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }
    }
}

// MARK: - VideoInfo

/// Information about a video file
public struct VideoInfo: Sendable {
    public let url: URL
    public let width: Int
    public let height: Int
    public let frameRate: Double
    public let duration: TimeInterval
    public let codec: String

    public var filename: String {
        url.lastPathComponent
    }

    public var resolution: String {
        "\(width)x\(height)"
    }

    public var isPortrait: Bool {
        height > width
    }

    public var estimatedFrameCount: Int {
        Int(duration * frameRate)
    }
}
