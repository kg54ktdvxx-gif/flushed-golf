// MARK: - StrayPointFinderTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The stray-point step on made-up paths. What it does on real swings is in SwingSetTests.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Stray point finder")
struct StrayPointFinderTests {
    /// A quarter circle sampled at 240 fps, with a little detector jitter
    static func arc(count: Int = 60) -> [StrayPointFinder.Sample] {
        (0 ..< count).map { index in
            let angle = Double(index) / Double(count - 1) * .pi / 2
            // Deterministic jitter of about a thousandth of the frame
            let jitter = 0.001 * sin(Double(index) * 12.9898)
            return StrayPointFinder.Sample(
                time: Double(index) / 240,
                position: CGPoint(x: 0.5 + 0.3 * cos(angle) + jitter, y: 0.5 - 0.3 * sin(angle) - jitter)
            )
        }
    }

    @Test("A clean arc has no strays")
    func cleanArc() {
        #expect(StrayPointFinder().strays(in: Self.arc()).isEmpty)
    }

    @Test("One point pulled off the arc is the only stray")
    func onePointOff() {
        var samples = Self.arc()
        let original = samples[30]
        // A tenth of the frame toward the middle, as when the detector slides down the shaft
        samples[30] = .init(time: original.time, position: CGPoint(x: original.position.x - 0.07, y: original.position.y + 0.07))
        #expect(StrayPointFinder().strays(in: samples) == [30])
    }

    @Test("A sharp turn the neighbours agree on is kept")
    func sharpTurn() {
        // Down a line and straight back up it, the way the head reverses at the ball from behind
        let samples = (0 ..< 41).map { index -> StrayPointFinder.Sample in
            let distance = abs(Double(index) - 20) / 20
            return .init(time: Double(index) / 240, position: CGPoint(x: 0.7 - 0.2 * distance, y: 0.6 - 0.25 * distance))
        }
        // One curve through both sides cannot reach the tip, and without the check on each side
        // alone the three tip points were dropped (15 Nov 2026)
        #expect(StrayPointFinder().strays(in: samples).isEmpty)
    }

    /// The limit, stated as a test: when most of a neighbourhood is wrong together, the fit follows
    /// it and nothing is flagged. The step removes strays; it cannot rescue a stretch the detector
    /// lost.
    @Test("A run of wrong points that agree with each other is not flagged")
    func agreeingRun() {
        var samples = Self.arc()
        for index in 20 ..< 45 {
            let original = samples[index]
            samples[index] = .init(time: original.time, position: CGPoint(x: original.position.x - 0.05, y: original.position.y + 0.05))
        }
        let strays = StrayPointFinder().strays(in: samples)
        #expect(!strays.contains(where: { (24 ..< 41).contains($0) }))
    }

    @Test("Disabled, or with too few points, nothing is flagged")
    func disabledOrShort() {
        var samples = Self.arc()
        samples[30] = .init(time: samples[30].time, position: CGPoint(x: 0.1, y: 0.9))
        #expect(StrayPointFinder(configuration: .init(enabled: false)).strays(in: samples).isEmpty)
        #expect(StrayPointFinder().strays(in: Array(samples.prefix(5))).isEmpty)
    }
}
