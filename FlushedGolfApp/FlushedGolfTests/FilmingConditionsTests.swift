// MARK: - FilmingConditionsTests.swift

// FlushedGolf - The camera's storage, heat and light warnings (`FilmingConditions`, 18 Nov 2026)

@testable import FlushedGolf
import Foundation
import Testing

@Suite("Filming conditions")
@MainActor
struct FilmingConditionsTests {
    private let megabyte: Int64 = 1024 * 1024

    @Test("Storage: nothing with plenty, a count of swings when low, Start off when full")
    func storage() throws {
        #expect(FilmingConditions.storage(freeBytes: 5 * 1024 * megabyte) == nil)
        #expect(FilmingConditions.storage(freeBytes: nil) == nil, "not read yet: say nothing")

        let low = try #require(FilmingConditions.storage(freeBytes: 600 * megabyte))
        #expect(!low.blocks)
        #expect(low.text.contains("about 30 swings"), "\(low.text)")

        let full = try #require(FilmingConditions.storage(freeBytes: 60 * megabyte))
        #expect(full.blocks, "the recorder refuses below 50 MB")
    }

    @Test("Heat: a warning when serious, Start off when critical")
    func heat() throws {
        #expect(FilmingConditions.heat(.nominal) == nil)
        #expect(FilmingConditions.heat(.fair) == nil)
        #expect(try #require(FilmingConditions.heat(.serious)).blocks == false)
        #expect(try #require(FilmingConditions.heat(.critical)).blocks == true)
    }

    @Test("Light: a warning only when it's too dark, and it never stops a session")
    func light() throws {
        #expect(FilmingConditions.light(isLowLight: false) == nil)
        #expect(try #require(FilmingConditions.light(isLowLight: true)).blocks == false)
    }
}
