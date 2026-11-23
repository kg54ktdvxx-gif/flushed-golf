// MARK: - CoreMLModelCache.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Shared CoreML model compilation and caching utility.
// Eliminates duplicated compile-to-cache logic across 5+ services.

import CoreML
import Foundation
import OSLog

// MARK: - CoreMLModelCache

/// Loads CoreML models with compilation caching.
///
/// Handles the 3-step lookup: pre-compiled bundle → cached compilation → runtime compile + cache.
/// All services should use this instead of implementing their own compile-to-cache logic.
///
/// Shipping models are precompiled (`MLTraining/Scripts/compile_shipping_models.sh`), so step 1
/// normally wins. The runtime cache exists for any model that still ships as `.mlpackage`, and is
/// keyed by a content fingerprint of that package: a changed model can never reuse a stale compile.
public enum CoreMLModelCache {
    /// Model names that older builds cached as `<Caches>/<name>.mlmodelc`, keyed by name only.
    /// Those entries never invalidated, so they are deleted on first use.
    static let legacyCachedModelNames = [
        "GolfClubKeypoints",
        "yolo26_club_v2",
        "GolfClubSegmentation",
        "yolo26_swing_phase_v1",
        "yolo26_phase_v1",
        "SwingPhaseClassifier",
        "SwingPhaseDetection",
        "SwingPhaseTCN",
        "MotionBERT3DLifting",
        "MotionAGFormer3DLifting",
        "GolfPosePro",
        "yolo26_ball_detection_v1",
    ]

    /// Cache namespace under `Caches/`. Folders other than `currentVersionFolder` are from
    /// the old build-number-keyed scheme and are deleted.
    static let cacheFolderName = "com.flushedgolf.mlmodels"
    static let currentVersionFolder = "v2"

    /// Load a CoreML model by name, using cached compilations when available.
    ///
    /// Lookup order:
    /// 1. Pre-compiled `.mlmodelc` in the bundle (always fresh — ships with app)
    /// 2. Cached `.mlmodelc` keyed by the source package's content fingerprint
    /// 3. Source `.mlpackage` in the bundle → compile at runtime → cache result
    ///
    /// - Parameters:
    ///   - modelName: Model name without extension (e.g. "SwingPhaseTCN")
    ///   - bundle: Bundle containing the model resource
    ///   - configuration: MLModel configuration (default: `.computeUnits = .all`)
    ///   - logger: Logger category for status messages
    ///   - cacheRoot: Directory holding the cache (default: the user Caches directory). Tests pass a temp directory.
    /// - Returns: Loaded MLModel ready for inference
    /// - Throws: If the model cannot be found or loaded
    public static func loadModel(
        named modelName: String,
        bundle: Bundle,
        configuration: MLModelConfiguration? = nil,
        logger: Logger? = nil,
        cacheRoot: URL? = nil
    ) throws -> MLModel {
        let log = logger ?? FGLog.ml
        let config = configuration ?? {
            let c = MLModelConfiguration()
            c.computeUnits = .all
            c.allowLowPrecisionAccumulationOnGPU = true
            return c
        }()

        let modelURL = try resolveModelURL(
            named: modelName,
            bundle: bundle,
            configuration: config,
            cacheRoot: cacheRoot,
            logger: log
        )
        let model = try MLModel(contentsOf: modelURL, configuration: config)
        log.info("Model loaded: \(modelURL.lastPathComponent)")
        return model
    }

    /// Whether a model of this name is in the bundle, compiled (`.mlmodelc`) or as a package,
    /// where `loadModel(named:)` looks for it
    public static func isBundled(_ modelName: String, bundle: Bundle) -> Bool {
        for ext in ["mlmodelc", "mlpackage"] {
            if bundle.url(forResource: modelName, withExtension: ext, subdirectory: "Models") != nil
                || bundle.url(forResource: "Models/\(modelName)", withExtension: ext) != nil {
                return true
            }
        }
        return false
    }

    /// Load a CoreML model trying multiple names in order (for fallback chains).
    ///
    /// - Parameters:
    ///   - modelNames: Model names to try in priority order
    ///   - bundle: Bundle containing the model resource
    ///   - configuration: MLModel configuration
    ///   - logger: Logger category for status messages
    ///   - cacheRoot: Directory holding the cache (default: the user Caches directory)
    /// - Returns: Loaded MLModel ready for inference
    /// - Throws: If no model in the list can be found or loaded
    public static func loadModel(
        tryingNames modelNames: [String],
        bundle: Bundle,
        configuration: MLModelConfiguration? = nil,
        logger: Logger? = nil,
        cacheRoot: URL? = nil
    ) throws -> MLModel {
        let log = logger ?? FGLog.ml

        for name in modelNames {
            do {
                return try loadModel(
                    named: name,
                    bundle: bundle,
                    configuration: configuration,
                    logger: log,
                    cacheRoot: cacheRoot
                )
            } catch {
                log.info("Model '\(name)' not available, trying next...")
            }
        }

        let names = modelNames.joined(separator: ", ")
        log.error("No model found from candidates: \(names)")
        throw CoreMLModelCacheError.modelNotFound(modelNames)
    }

    // MARK: - Cache Layout

    /// Name of the cached compile for a given source fingerprint and compute units,
    /// e.g. `GolfClubKeypoints-3b96ef816f77defb-all.mlmodelc`.
    static func cachedModelFileName(
        modelName: String,
        fingerprint: String,
        configuration: MLModelConfiguration
    ) -> String {
        "\(modelName)-\(fingerprint.prefix(16))-\(computeUnitsKey(configuration)).mlmodelc"
    }

    /// `<root>/com.flushedgolf.mlmodels/v2`, created if missing.
    static func cacheDirectory(root: URL) -> URL {
        let dir = root
            .appendingPathComponent(cacheFolderName)
            .appendingPathComponent(currentVersionFolder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Delete caches written by older builds under `root`:
    /// name-only `<root>/<name>.mlmodelc` entries and build-number-keyed folders.
    ///
    /// - Returns: The removed URLs (for logging and tests)
    @discardableResult
    static func purgeLegacyCaches(in root: URL, logger: Logger? = nil) -> [URL] {
        let log = logger ?? FGLog.ml
        let fileManager = FileManager.default
        var removed: [URL] = []

        for name in legacyCachedModelNames {
            let legacyURL = root.appendingPathComponent("\(name).mlmodelc")
            if fileManager.fileExists(atPath: legacyURL.path), (try? fileManager.removeItem(at: legacyURL)) != nil {
                removed.append(legacyURL)
            }
        }

        let namespace = root.appendingPathComponent(cacheFolderName)
        let children = (try? fileManager.contentsOfDirectory(at: namespace, includingPropertiesForKeys: nil)) ?? []
        for child in children where child.lastPathComponent != currentVersionFolder {
            if (try? fileManager.removeItem(at: child)) != nil {
                removed.append(child)
            }
        }

        for url in removed {
            log.info("Removed stale model cache: \(url.lastPathComponent)")
        }
        return removed
    }

    // MARK: - Private

    /// Default cache root: the user Caches directory (temp directory as a last resort).
    private static var defaultCacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
    }

    /// Purges legacy caches under the default root once per process (lazy static init is thread-safe).
    private static let defaultRootPurge: Void = {
        purgeLegacyCaches(in: defaultCacheRoot)
    }()

    private static func computeUnitsKey(_ config: MLModelConfiguration) -> String {
        // Include compute units in cache key — changing .all → .cpuAndGPU must invalidate cache
        switch config.computeUnits {
        case .all: "all"
        case .cpuAndGPU: "cpuGPU"
        case .cpuOnly: "cpu"
        case .cpuAndNeuralEngine: "cpuANE"
        @unknown default: "unknown"
        }
    }

    private static func resolveModelURL(
        named modelName: String,
        bundle: Bundle,
        configuration: MLModelConfiguration,
        cacheRoot: URL?,
        logger log: Logger
    ) throws -> URL {
        let root: URL
        if let cacheRoot {
            root = cacheRoot
        } else {
            _ = defaultRootPurge
            root = defaultCacheRoot
        }

        // 1. Check for pre-compiled .mlmodelc in bundle (always fresh — ships with app)
        if let bundleURL = bundle.url(forResource: modelName, withExtension: "mlmodelc", subdirectory: "Models")
            ?? bundle.url(forResource: "Models/\(modelName)", withExtension: "mlmodelc") {
            return bundleURL
        }

        let sourceURL = bundle.url(forResource: modelName, withExtension: "mlpackage", subdirectory: "Models")
            ?? bundle.url(forResource: "Models/\(modelName)", withExtension: "mlpackage")

        guard let source = sourceURL else {
            throw CoreMLModelCacheError.modelNotFound([modelName])
        }

        // 2. Check the cache entry for exactly this package content
        let fingerprint = try ModelFingerprint.sha256(ofDirectory: source)
        let cacheDir = cacheDirectory(root: root)
        let fileName = cachedModelFileName(modelName: modelName, fingerprint: fingerprint, configuration: configuration)
        let cachedModelURL = cacheDir.appendingPathComponent(fileName)

        if FileManager.default.fileExists(atPath: cachedModelURL.path) {
            log.info("Using cached compiled model: \(fileName)")
            return cachedModelURL
        }

        // 3. Compile from .mlpackage source and cache
        log.info("Compiling CoreML model at runtime: \(modelName)")
        log.info("Cache directory: \(cacheDir.path)")
        let tempCompiledURL = try MLModel.compileModel(at: source)

        // Try to move into the cache for future launches.
        // If move fails (permissions, disk space), fall back to the temp URL
        // which is still valid for this process lifetime.
        guard (try? FileManager.default.moveItem(at: tempCompiledURL, to: cachedModelURL)) != nil else {
            if FileManager.default.fileExists(atPath: cachedModelURL.path) {
                // Another load compiled the same content concurrently — use its result
                try? FileManager.default.removeItem(at: tempCompiledURL)
                return cachedModelURL
            }
            log.warning("Model compiled but caching failed, using temp path: \(modelName)")
            return tempCompiledURL
        }

        log.info("Model compiled and cached: \(fileName)")
        pruneSupersededEntries(of: modelName, keeping: fileName, in: cacheDir, logger: log)
        return cachedModelURL
    }

    /// Remove older compiles of the same model (different fingerprint or compute units are
    /// both `<name>-<16 hex>-<units>.mlmodelc`; only the entry just written is kept).
    private static func pruneSupersededEntries(
        of modelName: String,
        keeping keptFileName: String,
        in cacheDir: URL,
        logger log: Logger
    ) {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []
        let prefix = "\(modelName)-"
        for entry in entries where entry != keptFileName && entry.hasPrefix(prefix) && entry.hasSuffix(".mlmodelc") {
            // "<16 hex>-<units>" — guards against another model whose name starts with this one
            let middle = entry.dropFirst(prefix.count).dropLast(".mlmodelc".count)
            let parts = middle.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 16, parts[0].allSatisfy(\.isHexDigit) else { continue }

            if (try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(entry))) != nil {
                log.info("Removed superseded model cache: \(entry)")
            }
        }
    }
}

// MARK: - CoreMLModelCacheError

public enum CoreMLModelCacheError: Error, LocalizedError {
    case modelNotFound([String])

    public var errorDescription: String? {
        switch self {
        case let .modelNotFound(names):
            "CoreML model not found: \(names.joined(separator: ", "))"
        }
    }
}
