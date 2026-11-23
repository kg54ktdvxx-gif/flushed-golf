// MARK: - PerformanceTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Performance benchmarks for critical operations

import CoreMedia
@testable import FlushedGolf
@testable import FlushedGolfCore
import Foundation
import Testing
import XCTest

// MARK: - PerformanceTests

/// Performance benchmarks for FlushedGolf
/// Run with: xcodebuild test -scheme FlushedGolf -only-testing:FlushedGolfTests/PerformanceTests
@Suite("Performance Benchmarks")
struct PerformanceTests {
    // MARK: - Memory Tests

    @Test("Memory allocation stays within limits during analysis")
    func memoryDuringAnalysis() async throws {
        // Baseline memory
        let initialMemory = getMemoryUsage()

        // Simulate frame processing
        for _ in 0 ..< 100 {
            autoreleasepool {
                // Simulate creating frame data
                _ = Data(count: 1920 * 1080 * 4)
            }
        }

        // Check memory didn't grow excessively
        // Memory can be lower afterwards (other suites free theirs meanwhile). The two are
        // unsigned, so a plain subtraction then trapped and took the whole test run down with it
        // (19 Nov 2026).
        let finalMemory = getMemoryUsage()
        let growth = finalMemory > initialMemory ? finalMemory - initialMemory : 0

        // Should not grow more than 50MB during processing
        #expect(growth < 50 * 1024 * 1024, "Memory grew by \(growth / 1024 / 1024)MB, expected < 50MB")
    }

    // MARK: - Service Initialization Tests

    @MainActor
    @Test("LiveServiceContainer initializes within time limit")
    func serviceContainerInitTime() async throws {
        let start = CFAbsoluteTimeGetCurrent()

        // Access container (triggers lazy init)
        _ = LiveServiceContainer.shared

        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // Should initialize in under 100ms
        #expect(elapsed < 0.1, "LiveServiceContainer took \(elapsed * 1000)ms, expected < 100ms")
    }

    @MainActor
    @Test("Deferred services initialize lazily")
    func deferredServiceLazyInit() async throws {
        let container = LiveServiceContainer.shared

        // Timed on the main thread: not while XCTest's tests are holding it (see MainThread)
        await MainThread.waitUntilQuiet()
        let start = CFAbsoluteTimeGetCurrent()

        // First access should trigger initialization
        _ = await container.getBallFlightService()

        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // First access may take up to 500ms for model loading
        #expect(elapsed < 0.5, "Ball flight service took \(elapsed * 1000)ms on first access")

        // Second access should be instant
        let start2 = CFAbsoluteTimeGetCurrent()
        _ = await container.getBallFlightService()
        let elapsed2 = CFAbsoluteTimeGetCurrent() - start2

        // Cached access should be < 50ms (simulator overhead can spike under load)
        #expect(elapsed2 < 0.050, "Cached access took \(elapsed2 * 1000)ms, expected < 50ms")
    }

    // MARK: - Data Structure Tests

    @Test("SwingAnalysisResult encoding is efficient")
    func swingAnalysisResultEncoding() throws {
        // Create a realistic result
        var frames: [Int: FrameData] = [:]
        for i in 0 ..< 240 {
            frames[i] = FrameData(
                frameIndex: i,
                timestamp: Double(i) / 240.0,
                presentationTime: CMTime(value: Int64(i), timescale: 240),
                pixelBuffer: nil,
                frameRate: 240.0
            )
        }

        let result = SwingAnalysisResult(
            version: 2,
            frames: frames,
            completionFrame: 180,
            cameraView: .downTheLine
        )

        let encoder = JSONEncoder()

        let start = CFAbsoluteTimeGetCurrent()
        let data = try encoder.encode(result)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // Should encode in < 50ms
        #expect(elapsed < 0.05, "Encoding took \(elapsed * 1000)ms")

        // Data size should be reasonable (< 500KB for 240 frames)
        #expect(data.count < 500_000, "Encoded size is \(data.count) bytes, expected < 500KB")
    }

    @Test("SwingAnalysisResult decoding is efficient")
    func swingAnalysisResultDecoding() throws {
        // Create and encode a result
        var frames: [Int: FrameData] = [:]
        for i in 0 ..< 240 {
            frames[i] = FrameData(
                frameIndex: i,
                timestamp: Double(i) / 240.0,
                presentationTime: CMTime(value: Int64(i), timescale: 240),
                pixelBuffer: nil,
                frameRate: 240.0
            )
        }

        let result = SwingAnalysisResult(
            version: 2,
            frames: frames,
            completionFrame: 180,
            cameraView: .downTheLine
        )

        let data = try JSONEncoder().encode(result)
        let decoder = JSONDecoder()

        let start = CFAbsoluteTimeGetCurrent()
        _ = try decoder.decode(SwingAnalysisResult.self, from: data)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // Should decode in < 50ms
        #expect(elapsed < 0.05, "Decoding took \(elapsed * 1000)ms")
    }

    // MARK: - Helpers

    private func getMemoryUsage() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4

        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}

// MARK: - PerformanceXCTests

/// XCTest-based performance tests for Instruments integration
final class PerformanceXCTests: XCTestCase {
    func testAppLaunchPerformance() throws {
        // Skip - this test requires UI testing target and physical device
        // Move to FlushedGolfUITests if needed
        throw XCTSkip("Launch performance tests require UI testing target")
    }

    func testFrameDataCreationThroughput() throws {
        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()]) {
            for _ in 0 ..< 1000 {
                autoreleasepool {
                    _ = FrameData(
                        frameIndex: 0,
                        timestamp: 0,
                        presentationTime: .zero,
                        pixelBuffer: nil,
                        frameRate: 240.0
                    )
                }
            }
        }
    }

    func testJSONEncodingThroughput() throws {
        let frames: [Int: FrameData] = Dictionary(
            uniqueKeysWithValues: (0 ..< 240).map { i in
                (i, FrameData(
                    frameIndex: i,
                    timestamp: Double(i) / 240.0,
                    presentationTime: CMTime(value: Int64(i), timescale: 240),
                    pixelBuffer: nil,
                    frameRate: 240.0
                ))
            }
        )

        let result = SwingAnalysisResult(
            version: 2,
            frames: frames,
            completionFrame: 180,
            cameraView: .downTheLine
        )

        let encoder = JSONEncoder()

        measure(metrics: [XCTClockMetric()]) {
            for _ in 0 ..< 10 {
                _ = try? encoder.encode(result)
            }
        }
    }
}
