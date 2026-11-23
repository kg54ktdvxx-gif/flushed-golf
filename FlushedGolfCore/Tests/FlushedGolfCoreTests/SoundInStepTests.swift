// MARK: - SoundInStepTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Whether the microphone's sound is in step with the camera's clock (`SoundInStep`): healthy
// sound, the fault of 22 Nov 2026 (stamps running at 48,000 / 44,100 of the clock), and the odd
// late buffer.

@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Sound in step with the camera")
struct SoundInStepTests {
    /// Buffers of 1,024 samples that say they hold 44,100 a second.
    ///
    /// - Parameters:
    ///   - seconds: How long the sound goes on, by the camera's clock
    ///   - realRate: The samples a second that really arrive
    ///   - behind: How long after its end each buffer is handed over
    /// - Returns: Each buffer's verdict, in order
    @discardableResult
    static func hear(
        _ check: inout SoundInStep, from clockStart: TimeInterval = 100, seconds: TimeInterval, realRate: Double = 44_100,
        behind: TimeInterval = 0.02, stampsFrom stampStart: TimeInterval? = nil
    ) -> [Bool] {
        let samples = 1_024
        let said = 44_100.0
        var verdicts: [Bool] = []
        var stamp = stampStart ?? clockStart - behind - Double(samples) / said
        var clock = clockStart
        while clock < clockStart + seconds {
            // A little unevenness in when buffers are handed over, the same every run
            let wobble = 0.004 * sin(clock * 37)
            verdicts.append(check.take(start: stamp, length: Double(samples) / said, samples: samples, saidRate: said, clock: clock + wobble))
            stamp += Double(samples) / said
            clock += Double(samples) / realRate
        }
        return verdicts
    }

    @Test("Healthy sound is in step, and its rates are what it says")
    func healthy() throws {
        var check = SoundInStep()
        let verdicts = Self.hear(&check, seconds: 12)
        #expect(verdicts.allSatisfy { $0 })
        let summary = check.summary
        #expect(summary.inStep && summary.refused == 0)
        #expect(summary.ahead < 0 && summary.ahead > -0.05, "\(summary.ahead)")
        #expect(abs(try #require(summary.arrivingRate) - 44_100) < 450)
        #expect(abs(try #require(summary.stampRate) - 1) < 0.01)
        #expect(summary.description.hasPrefix("in step: ends 0.0"), "\(summary.description)")
    }

    @Test("Sound whose stamps run at 48,000 / 44,100 of the clock is refused within four seconds, and the log says why")
    func stampsRunningFast() throws {
        // As on 22 Nov 2026: 48,000 samples a second arrive in buffers that say 44,100, so each
        // buffer's stamp is 8.8% further on than the clock has moved
        var check = SoundInStep()
        let verdicts = Self.hear(&check, seconds: 12, realRate: 48_000)
        let firstRefused = try #require(verdicts.firstIndex(of: false))
        let secondsIn = Double(firstRefused) * 1_024 / 48_000
        #expect(secondsIn > 2.4 && secondsIn < 3.6, "refused from \(secondsIn) s")
        // Once out, it stays out: the stamps only get further ahead
        #expect(verdicts[firstRefused...].allSatisfy { !$0 })
        let summary = check.summary
        #expect(!summary.inStep && summary.refused == verdicts.count - firstRefused)
        #expect(summary.ahead > 0.9, "\(summary.ahead)")
        #expect(abs(try #require(summary.arrivingRate) - 48_000) < 500)
        #expect(abs(try #require(summary.stampRate) - 48_000.0 / 44_100.0) < 0.01)
        #expect(summary.description.hasPrefix("OUT of step: ends 1."), "\(summary.description)")
        #expect(summary.description.contains("44100 samples a second said") && summary.description.contains("stamps at 1.08"))

        // Break the rule on purpose: allowed any amount ahead, all of it would go into the files
        var lax = SoundInStep.Configuration()
        lax.mostAhead = .infinity
        var trusting = SoundInStep(configuration: lax)
        #expect(Self.hear(&trusting, seconds: 12, realRate: 48_000).allSatisfy { $0 })
    }

    @Test("One late buffer is left out without the sound being called out of step")
    func oneLateBuffer() {
        var check = SoundInStep()
        Self.hear(&check, seconds: 3)
        // A buffer handed over 0.8 s after it ended
        let late = check.take(start: 103.1, length: 0.023, samples: 1_024, saidRate: 44_100, clock: 103.923)
        #expect(!late)
        #expect(check.summary.inStep && check.summary.refused == 1)
        // …and the next ones are taken as before
        let next = check.take(start: 103.92, length: 0.023, samples: 1_024, saidRate: 44_100, clock: 103.96)
        #expect(next)
    }

    @Test("Sound that comes back in step is taken again")
    func backInStep() {
        var check = SoundInStep()
        Self.hear(&check, seconds: 6, realRate: 48_000)
        #expect(!check.summary.inStep)
        // The stamps are set right (as they would be if the camera's sound were set up again)
        let verdicts = Self.hear(&check, from: 200, seconds: 3)
        #expect(verdicts.allSatisfy { $0 })
        #expect(check.summary.inStep)
    }

    @Test("A buffer with no time is refused")
    func noTime() {
        var check = SoundInStep()
        let noStamp = check.take(start: .nan, length: 0.023, samples: 1_024, saidRate: 44_100, clock: 5)
        let noClock = check.take(start: 5, length: 0.023, samples: 1_024, saidRate: 44_100, clock: .infinity)
        #expect(!noStamp && !noClock)
        #expect(check.summary.refused == 2)
        #expect(SoundInStep().summary.description == "no sound has arrived")
    }
}
