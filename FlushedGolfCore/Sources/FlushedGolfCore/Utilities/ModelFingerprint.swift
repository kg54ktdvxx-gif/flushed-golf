// MARK: - ModelFingerprint.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Content fingerprint for CoreML model directories (.mlpackage / .mlmodelc).

import CryptoKit
import Foundation

// MARK: - ModelFingerprint

/// SHA-256 fingerprint of a model directory's contents.
///
/// Used to key compiled-model caches by what the model *is* rather than by name or build number,
/// and to check that a shipped `.mlmodelc` still matches its source `.mlpackage`.
///
/// Algorithm (must stay identical to `MLTraining/Scripts/compile_shipping_models.sh`):
/// 1. Every regular file under the directory except `.DS_Store`, as a path relative to it.
/// 2. Sorted by path in byte order (`LC_ALL=C sort`).
/// 3. One line per file in `shasum -a 256` format: `<sha256 hex>  <relative path>\n`.
/// 4. The fingerprint is the lowercase hex SHA-256 of the concatenated lines.
public enum ModelFingerprint {
    /// Compute the fingerprint of a directory.
    ///
    /// - Parameter directory: A `.mlpackage` or `.mlmodelc` directory
    /// - Returns: 64-character lowercase hex SHA-256
    /// - Throws: If the directory cannot be enumerated or a file cannot be read
    public static func sha256(ofDirectory directory: URL) throws -> String {
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
        ) else {
            throw ModelFingerprintError.unreadableDirectory(directory)
        }

        var relativePaths: [String] = []
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            // `find -type f` semantics: regular files only, symlinks are not followed
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            guard fileURL.lastPathComponent != ".DS_Store" else { continue }

            let path = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard path.hasPrefix(rootPath) else {
                throw ModelFingerprintError.unreadableDirectory(directory)
            }
            relativePaths.append(String(path.dropFirst(rootPath.count)))
        }

        guard !relativePaths.isEmpty else {
            throw ModelFingerprintError.emptyDirectory(directory)
        }

        relativePaths.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }

        var manifest = SHA256()
        for relativePath in relativePaths {
            let fileHash = try sha256Hex(ofFile: root.appendingPathComponent(relativePath))
            manifest.update(data: Data("\(fileHash)  \(relativePath)\n".utf8))
        }
        return hex(manifest.finalize())
    }

    // MARK: - Private

    /// Hash a file in 1 MB chunks so large weight files are never fully loaded into memory.
    private static func sha256Hex(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hex(hasher.finalize())
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - ModelFingerprintError

public enum ModelFingerprintError: Error, LocalizedError {
    case unreadableDirectory(URL)
    case emptyDirectory(URL)

    public var errorDescription: String? {
        switch self {
        case let .unreadableDirectory(url):
            "Cannot read model directory: \(url.path)"
        case let .emptyDirectory(url):
            "Model directory has no files: \(url.path)"
        }
    }
}
