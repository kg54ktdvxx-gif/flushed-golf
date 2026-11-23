// MARK: - ShippedModelIntegrityTests.swift

// FlushedGolfCore
// Every compiled model the app ships must be the compile of its versioned source package,
// as recorded by MLTraining/Scripts/compile_shipping_models.sh in MLTraining/Models/shipping-models.json.

@testable import FlushedGolfCore
import Foundation
import Testing

// MARK: - ShippedModelIntegrityTests

@Suite("Shipped Model Integrity")
struct ShippedModelIntegrityTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // FlushedGolfCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlushedGolfCore
        .deletingLastPathComponent() // repo root

    private static let shippedModelsDir = repoRoot
        .appendingPathComponent("FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models")

    /// `source` is nil for compiled-only models whose `.mlpackage` is lost; only their
    /// compiled fingerprint can be checked.
    private struct Entry: Decodable {
        let name: String
        let source: String?
        let sourceSHA256: String?
        let compiledSHA256: String
        let compiledWith: String
    }

    private static func loadManifest() throws -> [Entry] {
        let url = repoRoot.appendingPathComponent("MLTraining/Models/shipping-models.json")
        return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
    }

    @Test("Source packages still match the fingerprints they were compiled from")
    func sourceFingerprintsMatch() throws {
        let entries = try Self.loadManifest()
        #expect(!entries.isEmpty)
        for entry in entries {
            guard let sourcePath = entry.source else { continue }
            let source = Self.repoRoot.appendingPathComponent(sourcePath)
            try #expect(
                ModelFingerprint.sha256(ofDirectory: source) == entry.sourceSHA256,
                "\(entry.name): source changed since it was compiled — run MLTraining/Scripts/compile_shipping_models.sh"
            )
        }
    }

    @Test("Shipped compiled models match the fingerprints the compile script recorded")
    func compiledFingerprintsMatch() throws {
        for entry in try Self.loadManifest() {
            let compiled = Self.shippedModelsDir.appendingPathComponent("\(entry.name).mlmodelc")
            try #expect(
                ModelFingerprint.sha256(ofDirectory: compiled) == entry.compiledSHA256,
                "\(entry.name).mlmodelc was changed outside compile_shipping_models.sh"
            )
        }
    }

    @Test("Shipped compiled weights are byte-identical to the source package weights")
    func compiledWeightsMatchSource() throws {
        // coremlc copies weight.bin verbatim; this ties each .mlmodelc to its .mlpackage
        // independently of the recorded fingerprints and of coremlc's non-deterministic metadata.
        for entry in try Self.loadManifest() {
            guard let sourcePath = entry.source else { continue }
            let sourceWeights = Self.repoRoot.appendingPathComponent(sourcePath)
                .appendingPathComponent("Data/com.apple.CoreML/weights/weight.bin")
            let compiledWeights = Self.shippedModelsDir
                .appendingPathComponent("\(entry.name).mlmodelc/weights/weight.bin")
            let sourceData = try Data(contentsOf: sourceWeights)
            let compiledData = try Data(contentsOf: compiledWeights)
            #expect(sourceData == compiledData, "\(entry.name): shipped weights differ from the source package")
        }
    }

    @Test("Every shipped model is listed in shipping-models.json and none ships as a raw .mlpackage")
    func everyShippedModelIsRecorded() throws {
        let recorded = Set(try Self.loadManifest().map(\.name))
        let contents = try FileManager.default.contentsOfDirectory(atPath: Self.shippedModelsDir.path)

        let compiled = Set(contents.filter { $0.hasSuffix(".mlmodelc") }.map { String($0.dropLast(".mlmodelc".count)) })
        #expect(compiled == recorded, "compiled models on disk \(compiled.sorted()) vs recorded \(recorded.sorted())")
        #expect(contents.filter { $0.hasSuffix(".mlpackage") }.isEmpty, "ship models compiled, not as .mlpackage")
    }
}
