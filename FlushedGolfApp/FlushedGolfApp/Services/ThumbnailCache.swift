import Foundation
import UIKit

/// Disk + memory cache for swing thumbnails.
///
/// - Memory layer: `NSCache` (auto-evicted under pressure)
/// - Disk layer: JPEG files in `Caches/Thumbnails/` (system-managed eviction)
/// - Cache key: `swingID-timestamp-widthxheight`
actor ThumbnailCache {
    static let shared = ThumbnailCache()

    private let memoryCache = NSCache<NSString, NSData>()
    private let cacheDirectory: URL

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.cacheDirectory = caches.appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        memoryCache.countLimit = 100
        memoryCache.totalCostLimit = 10 * 1024 * 1024 // 10 MB
    }

    // MARK: - Public API

    /// Retrieve a cached thumbnail, checking memory then disk.
    func thumbnail(forSwingID swingID: String, timestamp: TimeInterval, size: CGSize) -> Data? {
        let key = cacheKey(swingID: swingID, timestamp: timestamp, size: size)

        // Memory hit
        if let data = memoryCache.object(forKey: key as NSString) {
            return data as Data
        }

        // Disk hit → promote to memory
        let fileURL = cacheDirectory.appendingPathComponent(key)
        if let data = try? Data(contentsOf: fileURL) {
            memoryCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)
            return data
        }

        return nil
    }

    /// Store a thumbnail in both memory and disk.
    func store(_ data: Data, forSwingID swingID: String, timestamp: TimeInterval, size: CGSize) {
        let key = cacheKey(swingID: swingID, timestamp: timestamp, size: size)

        // Memory
        memoryCache.setObject(data as NSData, forKey: key as NSString, cost: data.count)

        // Disk (fire-and-forget, non-critical)
        let fileURL = cacheDirectory.appendingPathComponent(key)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Remove all cached thumbnails for a specific swing (e.g. after deletion).
    func evict(swingID: String) {
        let prefix = "\(swingID)-"
        if let files = try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path) {
            for file in files where file.hasPrefix(prefix) {
                try? FileManager.default.removeItem(at: cacheDirectory.appendingPathComponent(file))
            }
        }
    }

    /// Clear entire cache.
    func clearAll() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Helpers

    private func cacheKey(swingID: String, timestamp: TimeInterval, size: CGSize) -> String {
        "\(swingID)-\(String(format: "%.2f", timestamp))-\(Int(size.width))x\(Int(size.height)).jpg"
    }
}
