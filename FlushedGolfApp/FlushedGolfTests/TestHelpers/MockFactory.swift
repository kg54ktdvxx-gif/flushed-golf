// MARK: - MockFactory.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Factory for creating mock objects used in unit tests

@testable import FlushedGolf
import Foundation
import SwiftData
import XCTest

// MARK: - TestDataContainer

/// In-memory SwiftData container for testing
@MainActor
final class TestDataContainer {
    let container: ModelContainer

    init() throws {
        let schema = Schema([RecordedSwing.self])
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [configuration])
    }

    var context: ModelContext {
        container.mainContext
    }

    func addSwing(_ swing: RecordedSwing) {
        context.insert(swing)
    }

    func fetchSwings() throws -> [RecordedSwing] {
        let descriptor = FetchDescriptor<RecordedSwing>(
            sortBy: [SortDescriptor(\RecordedSwing.recordedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }
}

// MARK: - AsyncTestHelpers

/// Utilities for testing async code
enum AsyncTestHelpers {
    /// Waits for a condition to become true
    static func waitFor(
        timeout: TimeInterval = 5.0,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)

        while !condition() {
            if Date() > deadline {
                throw TestError.timeout
            }
            try await Task.sleep(nanoseconds: 100_000_000) // 0.1 second
        }
    }

    /// Runs a block and expects it to throw
    static func expectThrows(
        _ expression: @autoclosure () async throws -> some Any,
        errorType: (any Error.Type)? = nil
    ) async -> Bool {
        do {
            _ = try await expression()
            return false
        } catch {
            if let expectedType = errorType {
                return type(of: error) == expectedType
            }
            return true
        }
    }
}

// MARK: - TestError

enum TestError: Error {
    case timeout
    case setupFailed
    case unexpectedNil
}

// MARK: - XCTestCase Extensions

extension XCTestCase {
    /// Asserts that an async expression throws an error
    func XCTAssertThrowsErrorAsync(
        _ expression: @autoclosure () async throws -> some Any,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath,
        line: UInt = #line,
        errorHandler: ((Error) -> Void)? = nil
    ) async {
        do {
            _ = try await expression()
            XCTFail(message().isEmpty ? "Expected error but none was thrown" : message(), file: file, line: line)
        } catch {
            errorHandler?(error)
        }
    }

    /// Asserts two floating point values are equal within a percentage
    func XCTAssertEqualWithinPercent(
        _ expression1: Double,
        _ expression2: Double,
        percent: Double = 5.0,
        _ message: @autoclosure () -> String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let tolerance = abs(expression2) * (percent / 100.0)
        XCTAssertEqual(expression1, expression2, accuracy: max(tolerance, 0.001), message(), file: file, line: line)
    }
}
