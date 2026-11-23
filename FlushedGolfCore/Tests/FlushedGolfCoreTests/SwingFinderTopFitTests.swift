// MARK: - SwingFinderTopFitTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The top of the backswing as the lowest point of a curve through the hands' heights
// (`SwingFinder.fittedLowest`), and a moment between two samples.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing finder: the top from the hands' height")
struct SwingFinderTopFitTests {
    /// Heights sampled 60 times a second, a little off the curve each, a few far off
    static func heights(_ curve: (Double) -> Double) -> (times: [Double], values: [Double]) {
        var state: UInt32 = 99
        func noise() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / Double(1 << 24) * 2 - 1
        }
        let times = stride(from: 0.5, through: 1.4, by: 1.0 / 60).map { $0 }
        var values = times.map { curve($0) + 0.002 * noise() }
        for wrong in [7, 23, 31, 40] { values[wrong] += 0.05 }
        return (times, values)
    }

    @Test("Finds the lowest point of the curve through noisy heights with wrong points among them")
    func findsTheTurn() {
        let even = Self.heights { 2 * ($0 - 1) * ($0 - 1) }
        #expect(abs(SwingFinder.fittedLowest(times: even.times, values: even.values, start: 0.9, half: 0.18) - 1.0) < 0.005)
        // Slow up, quick down, as the hands are. A parabola over a window leans towards the
        // quick side: by 15 ms on a curve this lopsided, which the hands' is not
        let lopsided = Self.heights { 2 * ($0 - 1) * ($0 - 1) - 3 * ($0 - 1) * ($0 - 1) * ($0 - 1) }
        let found = SwingFinder.fittedLowest(times: lopsided.times, values: lopsided.values, start: 0.92, half: 0.18)
        #expect(found > 1.0 && found - 1.0 < 0.02, "\(found)")
        // The cubic near it puts that right
        let refined = SwingFinder.cubicLowest(times: lopsided.times, values: lopsided.values, centre: found, half: 0.18, back: 0.02, ahead: 0.06)
        #expect(abs(refined - 1.0) < 0.004, "\(refined)")
        // and goes no further than it is allowed
        let held = SwingFinder.cubicLowest(times: lopsided.times, values: lopsided.values, centre: 0.9, half: 0.18, back: 0.02, ahead: 0.06)
        #expect(held <= 0.96 + 1e-9 && held >= 0.88 - 1e-9)
        #expect(SwingFinder.cubicLowest(times: [1, 1.1], values: [0, 1], centre: 1, half: 0.18, back: 0.02, ahead: 0.06) == 1)
    }

    @Test("Stays where it started when there is too little to fit or no turn in it")
    func staysPutWithoutATurn() {
        #expect(SwingFinder.fittedLowest(times: [0.9, 1.0, 1.1], values: [0.1, 0.0, 0.1], start: 1.0, half: 0.18) == 1.0)
        let falling = Self.heights { -$0 }
        let found = SwingFinder.fittedLowest(times: falling.times, values: falling.values, start: 1.0, half: 0.18)
        #expect(abs(found - 1.0) <= 0.18)
    }

    @Test("The swing carries where the hands were at address, and the top from their height")
    func handsAtAddress() throws {
        let arc = SwingFinderTwoCameraTests.Arc()
        // Hands still at address, rising with the club and coming back down with it
        func hands(_ time: TimeInterval) -> CGPoint {
            CGPoint(x: 0.45, y: 0.5 - 0.2 * CGFloat(min(1, abs(arc.angle(at: time)) / SwingFinderTwoCameraTests.Arc.turn)))
        }
        let samples = arc.samples().map { SwingFinder.Sample(frameIndex: $0.frameIndex, time: $0.time, position: $0.position, hands: hands($0.time)) }
        let swing = try #require(SwingFinder().findMainSwing(in: samples, aspect: SwingFinderTwoCameraTests.aspect))
        let found = try #require(swing.addressHands)
        #expect(abs(found.x - 0.45) < 0.002 && abs(found.y - 0.5) < 0.002)
        // Highest where the backswing ends (1.95 s), on a curve that is flat-topped and lopsided there
        #expect(abs(swing.top.time - 1.95) < 0.03, "\(swing.top.time)")
        // No hands, no line
        let headOnly = try #require(SwingFinder().findMainSwing(in: arc.samples(), aspect: SwingFinderTwoCameraTests.aspect))
        #expect(headOnly.addressHands == nil)
        // An older saved swing has no such field and still loads
        let old = Data(#"{"address":[0.5,0.6],"takeaway":{"frameIndex":1,"time":0.1},"top":{"frameIndex":2,"time":0.2},"impact":{"frameIndex":3,"time":0.3},"peakImageSpeed":5}"#.utf8)
        #expect(try JSONDecoder().decode(SwingFinder.Swing.self, from: old).addressHands == nil)
    }

    @Test("A moment between samples takes its frame from its neighbours")
    func momentBetweenSamples() {
        let times = [1.0, 1.0166, 1.0333], frames = [240, 244, 248]
        #expect(SwingFinder.moment(at: 1.0125, times: times, frames: frames) == SwingFinder.Moment(frameIndex: 243, time: 1.0125))
        #expect(SwingFinder.moment(at: 2.0, times: times, frames: frames).frameIndex == 248)
        #expect(SwingFinder.moment(at: 0.5, times: times, frames: frames).frameIndex == 240)
    }
}
