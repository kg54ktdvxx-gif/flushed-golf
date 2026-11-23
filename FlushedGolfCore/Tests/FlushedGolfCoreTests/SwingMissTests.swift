import CoreGraphics
import Foundation
import Testing

@testable import FlushedGolfCore

/// Why no swing was found (`SwingFinder.whyNoSwing`), and that a clip with no swing carries no
/// timing (`SwingMetrics.withoutSwingTiming`), 18 Nov 2026. Before then such a clip showed the phase
/// models' tempo, wrong on three of five clips, on the tiles, in Progress and in the spoken tempo.
@Suite("No swing found")
struct SwingMissTests {
    private let aspect = SwingFinderTwoCameraTests.aspect
    private typealias Arc = SwingFinderTwoCameraTests.Arc

    @Test("A full swing has no reason to give")
    func fullSwing() {
        #expect(SwingFinder().whyNoSwing(in: Arc().samples(), aspect: aspect) == nil)
    }

    @Test("Too few club heads: the club couldn't be followed")
    func tooFewHeads() {
        let few = Array(Arc().samples().prefix(12))
        #expect(SwingFinder().whyNoSwing(in: few, aspect: aspect) == .clubNotFollowed)
    }

    @Test("A club that never moves fast: no swing")
    func noFastMotion() {
        let resting = (0 ..< 400).map { frame in
            SwingFinder.Sample(frameIndex: frame, time: Double(frame) / 240, position: CGPoint(x: 0.5, y: 0.55))
        }
        #expect(SwingFinder().whyNoSwing(in: resting, aspect: aspect) == .noFastMotion)
    }

    @Test("A clip that starts after the takeaway has no address")
    func startsAfterTheTakeaway() {
        // The arc rests until 1.0 s; this clip starts at 1.4 s, part way up the backswing
        let late = Arc().samples().filter { $0.time >= 1.4 }
        #expect(SwingFinder().whyNoSwing(in: late, aspect: aspect) == .noAddress)
    }

    @Test("No swing: backswing, downswing and tempo are cleared; a found swing keeps them")
    func timingCleared() throws {
        let swing = try #require(SwingFinder().findMainSwing(in: Arc().samples(), aspect: aspect))
        let base = SwingMetrics(phases: SwingPhases(address: 240, top: 468, impact: 528), totalDuration: 2.6)
        let timed = base.withSwingTiming(from: swing)
        #expect(timed.tempoRatio > 2)
        let cleared = timed.withoutSwingTiming()
        #expect(cleared.tempoRatio == 0)
        #expect(cleared.backswingDuration == 0)
        #expect(cleared.downswingDuration == 0)
    }

    @Test("A reason survives saving with the analysis")
    func reasonRoundTrips() throws {
        let data = try JSONEncoder().encode(SwingFinder.Miss.noAddress)
        #expect(try JSONDecoder().decode(SwingFinder.Miss.self, from: data) == .noAddress)
    }
}
