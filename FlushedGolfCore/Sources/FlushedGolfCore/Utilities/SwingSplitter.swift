// MARK: - SwingSplitter.swift

// FlushedGolf - Finds every swing in a long recording and cuts each one out.
//
// A golfer who leaves the phone's camera running at the range comes home with a few long
// recordings and dozens of swings in them (the owner, 20 Nov 2026: five recordings, 22 minutes,
// 51 swings). Imported whole, each recording was one "swing". This goes through a recording with
// the watcher that decides a swing was made while filming (`LiveSwingWatcher`), and cuts each swing
// out as its own movie, from a little before the golfer leaves address to a little after impact.
// The cut is not compressed again: the picture is the camera's own.

import AVFoundation
import CoreMedia
import Foundation
import ImageIO

@available(iOS 18, macOS 15, *)
public enum SwingSplitter {
    /// One swing found in a recording, in the recording's own time (seconds)
    public struct Found: Sendable, Equatable {
        /// Where its movie begins: a little before the hands left address
        public let start: TimeInterval
        /// When the downswing was seen: about impact
        public let impact: TimeInterval
        /// Where its movie ends
        public let end: TimeInterval
    }

    public enum SplitError: LocalizedError {
        case unreadable
        case cutFailed(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable: "The video couldn't be read."
            case let .cutFailed(reason): "A swing couldn't be cut from the video: \(reason)"
            }
        }
    }

    /// Looks a second: the watcher gives the same answer at 60, 30 and 20 on the range clips, and
    /// half as many looks makes a long recording quicker to go through
    public static let looksPerSecond = 30.0

    /// A recording is searched for swings only if it is longer than this, seconds. A single
    /// swing's clip is a few seconds long and is imported whole.
    public static let shortestRecording: TimeInterval = 20

    /// How the picture must be turned to stand upright, from the track's own transform
    static func orientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        switch (transform.a, transform.b, transform.c, transform.d) {
        case (0, 1, -1, 0): .right // filmed upright on a phone, sensor on its side
        case (0, -1, 1, 0): .left
        case (-1, 0, 0, -1): .down
        default: .up
        }
    }

    /// Every swing in the recording, in order.
    /// - Parameters:
    ///   - savedLooks: looks saved for this recording (`LiveSwingTrack`), used in place of the pose
    ///     check. For the iOS simulator, which can't run it.
    ///   - progress: how far through the recording (0 to 1) and how many swings so far
    public static func findSwings(
        in url: URL,
        savedLooks: [LiveSwingTrack.Look]? = nil,
        progress: @Sendable (Double, Int) -> Void = { _, _ in }
    ) async throws -> [Found] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw SplitError.unreadable }
        let transform = try await track.load(.preferredTransform)
        let size = try await track.load(.naturalSize)
        let frameRate = Double(try await track.load(.nominalFrameRate))
        let length = try await asset.load(.duration).seconds
        let orientation = orientation(for: transform)
        let isTurned = orientation == .right || orientation == .left

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw SplitError.unreadable }

        var configuration = LiveSwingWatcher.Configuration()
        if size.width > 0, size.height > 0 {
            configuration.aspect = isTurned ? size.height / size.width : size.width / size.height
        }
        var watcher = LiveSwingWatcher(configuration: configuration)
        let poseService = VisionPose2DService(minConfidence: 0.3, maxConcurrency: 1)
        let stride = max(1, Int(((frameRate > 0 ? frameRate : 30) / looksPerSecond).rounded()))

        var found: [Found] = []
        var pending: (from: TimeInterval, impact: TimeInterval)?
        var index = 0
        var lastReported = -1.0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            index += 1
            guard index % stride == 0, let image = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let pose: LivePose? = if let savedLooks {
                LiveSwingTrack.look(at: time, in: savedLooks)?.pose
            } else {
                await poseService.lookAtBody(in: image, orientation: orientation, timestamp: time).pose
            }
            switch watcher.frame(pose: pose, timestamp: time) {
            case let .started(from):
                pending = (from, time)
            case .confirmed:
                if let swing = pending {
                    // Not back into the swing before it
                    let start = max(0, swing.from, found.last?.end ?? 0)
                    let end = min(length, swing.impact + configuration.tail + 0.2)
                    found.append(Found(start: start, impact: swing.impact, end: end))
                }
                pending = nil
            case .cancelled:
                pending = nil
            case .nothing, .finished:
                break
            }
            if length > 0, time - lastReported >= 1 {
                lastReported = time
                progress(min(1, time / length), found.count)
            }
        }
        guard reader.status == .completed else { throw SplitError.unreadable }
        progress(1, found.count)
        return found
    }

    /// Cuts one swing out of the recording into a movie of its own at `destination`, with its
    /// sound. Nothing is compressed again.
    public static func cut(_ swing: Found, from url: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw SplitError.cutFailed("no exporter")
        }
        try? FileManager.default.removeItem(at: destination)
        session.timeRange = CMTimeRange(
            start: CMTime(seconds: swing.start, preferredTimescale: 600),
            end: CMTime(seconds: swing.end, preferredTimescale: 600)
        )
        do {
            try await session.export(to: destination, as: .mov)
        } catch {
            throw SplitError.cutFailed(error.localizedDescription)
        }
    }
}
