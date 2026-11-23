import AVFoundation
import CoreMedia
import Foundation

// MARK: - VideoMetadata

struct VideoMetadata {
    let frameRate: Double
    let duration: TimeInterval
    let resolution: CGSize
    let codec: String
    let fileSize: Int64

    /// Whether video appears to have variable frame rate
    let isVariableFrameRate: Bool

    /// Nominal frame rate from metadata (may differ from actual)
    let nominalFrameRate: Double
}

// MARK: - MetadataExtractor

final class MetadataExtractor: Sendable {
    func extractMetadata(from videoURL: URL) async throws -> VideoMetadata {
        let asset = AVURLAsset(url: videoURL)

        // Load tracks
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw MetadataError.noVideoTrack
        }

        // Get nominal frame rate from metadata
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)

        // Duration: the picture's own. A sound track can run on after the picture or start late,
        // and the whole file is then longer than the swing. On the swings filmed on 22 Nov 2026
        // the sound began up to 16 s late: a 4 s clip was stored as 23 s long at 20 frames a
        // second (it was 118), and its analysis was made on those figures.
        let wholeFile = try await CMTimeGetSeconds(asset.load(.duration))
        let pictureOnly = try await CMTimeGetSeconds(videoTrack.load(.timeRange).duration)
        let durationSeconds = pictureOnly.isFinite && pictureOnly > 0 ? pictureOnly : wholeFile

        // The frame rate as it was filmed: the frames counted over the time they cover. This is
        // more accurate than the track's nominal rate for imported videos with a variable one.
        let (actualFrameRate, isVFR) = await calculateActualFrameRate(
            asset: asset,
            videoTrack: videoTrack,
            nominalFrameRate: Double(nominalFrameRate),
            duration: durationSeconds
        )

        let frameRate = actualFrameRate

        // Log frame rate info
        if isVFR {
            AppLog.processing.info("MetadataExtractor: Variable frame rate detected")
            AppLog.processing
                .info(
                    "MetadataExtractor: Nominal FPS: \(nominalFrameRate, privacy: .public), Actual FPS: \(String(format: "%.2f", actualFrameRate), privacy: .public)"
                )
        } else {
            AppLog.processing
                .info("MetadataExtractor: Frame rate: \(String(format: "%.2f", frameRate), privacy: .public) fps")
        }

        // Resolution
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)

        // Apply transform to get correct dimensions
        // Use CGRect transform to handle all rotation/mirror cases correctly consistently
        let rect = CGRect(origin: .zero, size: naturalSize)
        let transformedRect = rect.applying(transform)
        // Use absolute values as transform can result in negative coordinates
        let resolution = CGSize(
            width: abs(transformedRect.width),
            height: abs(transformedRect.height)
        )

        // Codec
        let formatDescriptions = try await videoTrack.load(.formatDescriptions)
        let codec: String
        if let formatDesc = formatDescriptions.first {
            let fourCC = CMFormatDescriptionGetMediaSubType(formatDesc)
            codec = fourCCToString(fourCC)
        } else {
            codec = "Unknown"
        }

        // File size
        let fileSize = try FileManager.default.attributesOfItem(
            atPath: videoURL.path
        )[.size] as? Int64 ?? 0

        return VideoMetadata(
            frameRate: frameRate,
            duration: durationSeconds,
            resolution: resolution,
            codec: codec,
            fileSize: fileSize,
            isVariableFrameRate: isVFR,
            nominalFrameRate: Double(nominalFrameRate)
        )
    }

    /// The frame rate by counting the frames over the time they themselves cover (not the file's
    /// length, which a sound track can stretch).
    /// Returns (actualFrameRate, isVariableFrameRate)
    private func calculateActualFrameRate(
        asset: AVURLAsset,
        videoTrack: AVAssetTrack,
        nominalFrameRate: Double,
        duration: TimeInterval
    ) async -> (Double, Bool) {
        guard duration > 0 else {
            return (nominalFrameRate, false)
        }

        do {
            // Create asset reader to count frames
            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            let readerOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
            readerOutput.alwaysCopiesSampleData = false // Performance optimization
            reader.add(readerOutput)
            reader.startReading()

            var frameCount = 0
            var firstTime: TimeInterval?
            var lastTime: TimeInterval = 0
            var timestamps: [TimeInterval] = []
            let sampleTimestamps = min(
                100,
                Int(nominalFrameRate * duration)
            ) // Sample up to 100 frames for VFR detection

            while let sampleBuffer = readerOutput.copyNextSampleBuffer() {
                frameCount += 1
                let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                guard seconds.isFinite else { continue }
                if firstTime == nil { firstTime = seconds }
                lastTime = max(lastTime, seconds)

                // Collect timestamps for first N frames to detect VFR
                if timestamps.count < sampleTimestamps {
                    timestamps.append(seconds)
                }
            }

            reader.cancelReading()

            guard frameCount > 0 else {
                return (nominalFrameRate, false)
            }

            // n frames cover n − 1 gaps
            let covered = lastTime - (firstTime ?? lastTime)
            let actualFrameRate = frameCount > 1 && covered > 0 ? Double(frameCount - 1) / covered : Double(frameCount) / duration

            // Detect variable frame rate by checking timestamp intervals
            let isVFR = detectVariableFrameRate(timestamps: timestamps, nominalFrameRate: nominalFrameRate)

            // Check for significant mismatch between nominal and actual
            let mismatchThreshold = 1.5 // fps
            let hasSignificantMismatch = abs(actualFrameRate - nominalFrameRate) > mismatchThreshold

            if hasSignificantMismatch {
                AppLog.processing
                    .info(
                        "MetadataExtractor: Frame count = \(frameCount, privacy: .public), calculated FPS = \(String(format: "%.2f", actualFrameRate), privacy: .public)"
                    )
            }

            return (actualFrameRate, isVFR || hasSignificantMismatch)
        } catch {
            appWarning(.processing, "MetadataExtractor: Could not count frames, using nominal rate: \(error)")
            return (nominalFrameRate, false)
        }
    }

    /// Detect variable frame rate by analyzing timestamp intervals
    private func detectVariableFrameRate(timestamps: [TimeInterval], nominalFrameRate: Double) -> Bool {
        guard timestamps.count > 10 else { return false }

        let expectedInterval = 1.0 / nominalFrameRate
        let tolerance = expectedInterval * 0.15 // 15% tolerance

        var irregularCount = 0
        for i in 1 ..< timestamps.count {
            let interval = timestamps[i] - timestamps[i - 1]
            if abs(interval - expectedInterval) > tolerance {
                irregularCount += 1
            }
        }

        // If more than 10% of frames have irregular timing, consider it VFR
        let irregularRatio = Double(irregularCount) / Double(timestamps.count - 1)
        return irregularRatio > 0.10
    }

    private func fourCCToString(_ fourCC: FourCharCode) -> String {
        switch fourCC {
        case kCMVideoCodecType_HEVC:
            return "HEVC"

        case kCMVideoCodecType_H264:
            return "H.264"

        default:
            let bytes: [UInt8] = [
                UInt8((fourCC >> 24) & 0xFF),
                UInt8((fourCC >> 16) & 0xFF),
                UInt8((fourCC >> 8) & 0xFF),
                UInt8(fourCC & 0xFF)
            ]
            return String(bytes: bytes, encoding: .ascii) ?? "Unknown"
        }
    }
}

// MARK: - MetadataError

enum MetadataError: Error {
    case noVideoTrack
    case invalidURL
}
