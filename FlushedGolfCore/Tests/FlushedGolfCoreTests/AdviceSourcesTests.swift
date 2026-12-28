// MARK: - AdviceSourcesTests.swift

// FlushedGolf - The sources listed in Settings: whole, in order, and each with somewhere to read it.
// That the list is the one the research library gives is `Scripts/advice_sources.py --check` (the gate).

import Foundation
import Testing
@testable import FlushedGolfCore

@Suite("Advice sources")
struct AdviceSourcesTests {
    @Test("Every source has its authors, year and title, once, and a secure address")
    func whole() {
        #expect(AdviceSources.all.count >= 20)
        #expect(Set(AdviceSources.all.map(\.id)).count == AdviceSources.all.count)
        for source in AdviceSources.all {
            #expect(!source.authors.isEmpty && !source.title.isEmpty && !source.venue.isEmpty, "\(source.id)")
            #expect(source.year.contains { $0.isNumber }, "\(source.id)")
            #expect(source.link?.scheme == "https", "\(source.id)")
            #expect(!source.entries.isEmpty, "\(source.id) is behind no cited entry")
        }
    }

    @Test("In the order a reader looks a source up: by the first author's surname")
    func ordered() {
        // "A. Morrison, …" is looked up under M: initials before the first surname don't count
        let surnames = AdviceSources.all.map {
            $0.authors.replacing(/^(?:[A-Z]\.\s*)+/, with: "").lowercased()
        }
        #expect(surnames == surnames.sorted())
    }

    @Test("A source the project did not read itself is not listed")
    func onlyWhatWasRead() {
        // Tour Tempo (the book) is known only through Grober and Cholewicki's paper
        #expect(!AdviceSources.all.contains { $0.title == "Tour Tempo" })
        #expect(AdviceSources.all.contains { $0.authors.hasPrefix("Grober RD, Cholewicki J") })
    }
}
