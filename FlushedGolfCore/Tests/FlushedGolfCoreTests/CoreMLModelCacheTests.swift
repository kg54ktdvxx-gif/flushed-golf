// MARK: - CoreMLModelCacheTests.swift

// FlushedGolfCore
// Tests for CoreMLModelCache: error handling, error descriptions,
// content-keyed caching, legacy cache purge, and ModelFingerprint.

import CoreML
@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - CoreMLModelCacheTests

@Suite("CoreML Model Cache")
struct CoreMLModelCacheTests {
    // MARK: - Error Handling

    @Test("loadModel throws for nonexistent model name")
    func loadNonexistentModel() {
        #expect(throws: CoreMLModelCacheError.self) {
            _ = try CoreMLModelCache.loadModel(
                named: "ThisModelDoesNotExist_XYZ",
                bundle: Bundle.module
            )
        }
    }

    @Test("tryingNames throws when all candidates missing")
    func tryingNamesAllMissing() {
        #expect(throws: CoreMLModelCacheError.self) {
            _ = try CoreMLModelCache.loadModel(
                tryingNames: ["Fake_Model_A", "Fake_Model_B", "Fake_Model_C"],
                bundle: Bundle.module
            )
        }
    }

    @Test("loadModel throws modelNotFound with correct names")
    func modelNotFoundContainsNames() {
        do {
            _ = try CoreMLModelCache.loadModel(
                named: "SpecificMissingModel",
                bundle: Bundle.module
            )
            Issue.record("Expected loadModel to throw")
        } catch let error as CoreMLModelCacheError {
            switch error {
            case .modelNotFound(let names):
                #expect(names.contains("SpecificMissingModel"))
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("tryingNames propagates all candidate names in error")
    func tryingNamesPropagatesAllNames() {
        let candidates = ["CandidateA", "CandidateB", "CandidateC"]
        do {
            _ = try CoreMLModelCache.loadModel(
                tryingNames: candidates,
                bundle: Bundle.module
            )
            Issue.record("Expected loadModel to throw")
        } catch let error as CoreMLModelCacheError {
            switch error {
            case .modelNotFound(let names):
                #expect(names == candidates)
            }
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    // MARK: - Error Description

    @Test("CoreMLModelCacheError has descriptive error message")
    func errorDescription() {
        let error = CoreMLModelCacheError.modelNotFound(["ModelA", "ModelB"])
        let description = error.errorDescription ?? ""
        #expect(description.contains("ModelA"))
        #expect(description.contains("ModelB"))
    }

    @Test("CoreMLModelCacheError single model description is readable")
    func singleModelErrorDescription() {
        let error = CoreMLModelCacheError.modelNotFound(["OnlyModel"])
        let description = error.errorDescription ?? ""
        #expect(description.contains("OnlyModel"))
        #expect(description.contains("not found"))
    }

    // MARK: - Content-Keyed Cache

    @Test("First load compiles into the v2 cache, second load reuses it")
    func compilesOnceThenReuses() throws {
        let fixture = try ModelCacheFixture(modelName: "CacheTestModel")
        defer { fixture.cleanUp() }

        _ = try CoreMLModelCache.loadModel(named: "CacheTestModel", bundle: fixture.bundle, cacheRoot: fixture.cacheRoot)
        let fingerprint = try ModelFingerprint.sha256(ofDirectory: fixture.packageURL)
        let expected = "CacheTestModel-\(fingerprint.prefix(16))-all.mlmodelc"
        #expect(fixture.cacheEntries() == [expected])

        let firstDate = try fixture.modificationDate(of: expected)
        _ = try CoreMLModelCache.loadModel(named: "CacheTestModel", bundle: fixture.bundle, cacheRoot: fixture.cacheRoot)
        #expect(fixture.cacheEntries() == [expected])
        try #expect(fixture.modificationDate(of: expected) == firstDate)
    }

    @Test("Changed model content recompiles under a new key and prunes the old entry")
    func changedContentRecompiles() throws {
        let fixture = try ModelCacheFixture(modelName: "CacheTestModel")
        defer { fixture.cleanUp() }

        _ = try CoreMLModelCache.loadModel(named: "CacheTestModel", bundle: fixture.bundle, cacheRoot: fixture.cacheRoot)
        let before = fixture.cacheEntries()
        #expect(before.count == 1)

        try fixture.flipLastWeightByte()
        _ = try CoreMLModelCache.loadModel(named: "CacheTestModel", bundle: fixture.bundle, cacheRoot: fixture.cacheRoot)
        let after = fixture.cacheEntries()
        #expect(after.count == 1)
        #expect(after != before)
    }

    @Test("Pre-compiled bundle model wins and nothing is cached")
    func bundleCompiledModelWins() throws {
        let fixture = try ModelCacheFixture(modelName: "CacheTestModel", alsoShipCompiled: true)
        defer { fixture.cleanUp() }

        _ = try CoreMLModelCache.loadModel(named: "CacheTestModel", bundle: fixture.bundle, cacheRoot: fixture.cacheRoot)
        #expect(fixture.cacheEntries().isEmpty)
    }

    @Test("Legacy purge removes name-only caches and build-number folders only")
    func purgesLegacyCaches() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-purge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let namespace = root.appendingPathComponent(CoreMLModelCache.cacheFolderName)

        let legacyModel = root.appendingPathComponent("GolfClubKeypoints.mlmodelc")
        let oldBuildFolder = namespace.appendingPathComponent("24507-all")
        let currentFolder = namespace.appendingPathComponent(CoreMLModelCache.currentVersionFolder)
        let unrelated = root.appendingPathComponent("SomeOtherApp.mlmodelc")
        for dir in [legacyModel, oldBuildFolder, currentFolder, unrelated] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        let removed = CoreMLModelCache.purgeLegacyCaches(in: root)

        #expect(Set(removed.map(\.lastPathComponent)) == ["GolfClubKeypoints.mlmodelc", "24507-all"])
        #expect(!fm.fileExists(atPath: legacyModel.path))
        #expect(!fm.fileExists(atPath: oldBuildFolder.path))
        #expect(fm.fileExists(atPath: currentFolder.path))
        #expect(fm.fileExists(atPath: unrelated.path))
    }

    // MARK: - ModelFingerprint

    @Test("Fingerprint depends on content only, not on location or .DS_Store")
    func fingerprintIsContentBased() throws {
        let fixture = try ModelCacheFixture(modelName: "FingerprintModel")
        defer { fixture.cleanUp() }

        let original = try ModelFingerprint.sha256(ofDirectory: ModelCacheFixture.sourcePackageURL)
        let isLowercaseHex = original.allSatisfy { "0123456789abcdef".contains($0) }
        #expect(original.count == 64)
        #expect(isLowercaseHex)
        try #expect(ModelFingerprint.sha256(ofDirectory: fixture.packageURL) == original)

        try Data([0x00]).write(to: fixture.packageURL.appendingPathComponent(".DS_Store"))
        try #expect(ModelFingerprint.sha256(ofDirectory: fixture.packageURL) == original)

        try fixture.flipLastWeightByte()
        try #expect(ModelFingerprint.sha256(ofDirectory: fixture.packageURL) != original)
    }

    #if os(macOS)
        @Test("Fingerprint matches the shell algorithm in compile_shipping_models.sh")
        func fingerprintMatchesShell() throws {
            let package = ModelCacheFixture.sourcePackageURL
            let script = """
            cd "$1" && find . -type f ! -name .DS_Store | sed 's#^\\./##' | LC_ALL=C sort \
              | while IFS= read -r f; do shasum -a 256 "$f"; done | shasum -a 256 | cut -d' ' -f1
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", script, "fingerprint", package.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            process.waitUntilExit()
            let shell = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            #expect(process.terminationStatus == 0)
            try #expect(ModelFingerprint.sha256(ofDirectory: package) == shell)
        }
    #endif
}

// MARK: - ModelCacheFixture

/// A temp "bundle" holding a copy of the club keypoint source package as `Models/<name>.mlpackage`,
/// plus a temp cache root, so cache tests never touch the real Caches directory.
private struct ModelCacheFixture {
    /// Source package, versioned in `MLTraining/Models` (see MLTraining/Models/README.md).
    static let sourcePackageURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // FlushedGolfCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlushedGolfCore
        .deletingLastPathComponent() // repo root
        .appendingPathComponent("MLTraining/Models/golf-club-keypoints-v11/GolfClubKeypoints.mlpackage")

    let root: URL
    let bundle: Bundle
    let packageURL: URL
    let cacheRoot: URL

    init(modelName: String, alsoShipCompiled: Bool = false) throws {
        let fm = FileManager.default
        root = fm.temporaryDirectory.appendingPathComponent("model-cache-\(UUID().uuidString)")
        let bundleDir = root.appendingPathComponent("Fixture.bundle")
        let modelsDir = bundleDir.appendingPathComponent("Models")
        try fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)

        packageURL = modelsDir.appendingPathComponent("\(modelName).mlpackage")
        try fm.copyItem(at: Self.sourcePackageURL, to: packageURL)

        if alsoShipCompiled {
            let compiled = try MLModel.compileModel(at: packageURL)
            try fm.moveItem(at: compiled, to: modelsDir.appendingPathComponent("\(modelName).mlmodelc"))
        }

        guard let bundle = Bundle(url: bundleDir) else {
            throw CocoaError(.fileReadUnknown)
        }
        self.bundle = bundle
        cacheRoot = root.appendingPathComponent("Caches")
    }

    func cacheEntries() -> [String] {
        let dir = CoreMLModelCache.cacheDirectory(root: cacheRoot)
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    func modificationDate(of entry: String) throws -> Date? {
        let url = CoreMLModelCache.cacheDirectory(root: cacheRoot).appendingPathComponent(entry)
        return try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    /// Change one weight value: the package still compiles but its content (and fingerprint) differs.
    func flipLastWeightByte() throws {
        let weights = packageURL.appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin")
        var data = try Data(contentsOf: weights)
        data[data.count - 1] ^= 0x01
        try data.write(to: weights)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}
