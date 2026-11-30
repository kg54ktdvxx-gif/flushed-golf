import AVFoundation
import CoreMedia
import UIKit

// MARK: - ThumbnailGenerator

final class ThumbnailGenerator: Sendable {
    #if !os(watchOS)
        private let cache = ThumbnailCache.shared
    #endif

    func generateThumbnail(
        for videoURL: URL,
        atTime time: TimeInterval = 0.5,
        swingID: String? = nil,
        maximumSize size: CGSize = CGSize(width: 200, height: 150)
    ) async throws -> Data {

        #if !os(watchOS)
            // Check cache first
            if let id = swingID,
               let cached = await cache.thumbnail(forSwingID: id, timestamp: time, size: size) {
                return cached
            }
        #endif

        let asset = AVURLAsset(url: videoURL)
        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.maximumSize = size

        // Extract frame at specified time (default 0.5s - after address position)
        let cmTime = CMTime(seconds: time, preferredTimescale: 600)
        let (cgImage, _) = try await imageGenerator.image(at: cmTime)

        let uiImage = UIImage(cgImage: cgImage)
        guard let jpegData = uiImage.jpegData(compressionQuality: 0.8) else {
            throw ThumbnailError.compressionFailed
        }

        #if !os(watchOS)
            // Store in cache
            if let id = swingID {
                await cache.store(jpegData, forSwingID: id, timestamp: time, size: size)
            }
        #endif

        return jpegData
    }

    func generateMultipleThumbnails(
        for videoURL: URL,
        count: Int = 10
    ) async throws -> [Data] {
        let asset = AVURLAsset(url: videoURL)
        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)

        let imageGenerator = AVAssetImageGenerator(asset: asset)
        imageGenerator.appliesPreferredTrackTransform = true
        imageGenerator.maximumSize = CGSize(width: 150, height: 100)

        var thumbnails: [Data] = []

        for i in 0 ..< count {
            let timeSeconds = durationSeconds * Double(i) / Double(count)
            let cmTime = CMTime(seconds: timeSeconds, preferredTimescale: 600)

            do {
                let (cgImage, _) = try await imageGenerator.image(at: cmTime)
                let uiImage = UIImage(cgImage: cgImage)
                if let jpegData = uiImage.jpegData(compressionQuality: 0.7) {
                    thumbnails.append(jpegData)
                }
            } catch {
                // Skip failed thumbnails
                continue
            }
        }

        return thumbnails
    }
}

// MARK: - ThumbnailError

enum ThumbnailError: Error {
    case compressionFailed
}
