// MARK: - SoundInStep.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Is the microphone's sound in step with the camera's clock?
//
// A swing's file takes its pictures and its sound as the camera hands them over, each stamped
// with its time. On the owner's first session with the rebuilt filming (22 Nov 2026, at home,
// an Apple TV connected) the sound's stamps ran 8.8% fast from the moment the session started,
// the ratio of 48,000 to 44,100 samples a second. By the seventh swing the sound was stamped
// 19 s ahead of the pictures it belonged with, and the files came out up to 23 s long for 4 s of
// picture, with the sound starting 16 s in. Why the stamps ran fast is not known yet.
//
// Sound cannot come from the future. A buffer whose end is stamped well after the time it is by
// the pictures when the buffer arrives is wrongly stamped, and has no place in a swing's file. A
// swing without sound is analysed from its picture, as every swing was before sound was
// recorded; a swing with its sound seconds out of step is a file of the wrong length with the
// strike in the wrong place.
//
// `take` says, buffer by buffer, whether the sound is in step, and keeps what the filming log
// needs to say how far out it is and how many samples a second really arrive.
//
// "The camera's clock" below is the time by the pictures: the newest picture's stamp plus how
// long ago it arrived. The camera's own clock object is not used: it may be what is wrong.

import Foundation

// MARK: - SoundInStep

public struct SoundInStep: Sendable {
    public struct Configuration: Sendable {
        /// A buffer may end this long after the camera's clock says now. A picture takes longer
        /// to reach the app than sound does (how much longer on the phone is not measured yet;
        /// the filming log now gives it), so healthy sound can read a little ahead. The fault of
        /// 22 Nov 2026 passes this within three seconds of a session starting.
        public var mostAhead: TimeInterval = 0.25
        /// …or this long before it: sound that waited to be handed over
        public var mostBehind: TimeInterval = 0.5
        /// The sound is said to have gone out of step, or come back, once this many buffers in a
        /// row agree (about a fifth of a second): one late buffer is not a fault
        public var buffersToSettle = 10

        public init() {}
    }

    /// Where the sound stands, for the filming log
    public struct Summary: Sendable, Equatable, CustomStringConvertible {
        public var buffers = 0
        /// Buffers that were out of step, and so left out of the swings
        public var refused = 0
        /// How far after the camera's clock the last buffer ended, seconds (negative: before it)
        public var ahead: TimeInterval = 0
        /// Samples a second the buffers say they hold
        public var saidRate: Double = 0
        /// Samples a second that arrive, by the camera's clock; nil until two seconds were heard
        public var arrivingRate: Double?
        /// How fast the sound's stamps run against the camera's clock: 1 in step, 1.088 on
        /// 22 Nov 2026; nil until two seconds were heard
        public var stampRate: Double?
        /// In step, by the last `buffersToSettle` buffers
        public var inStep = true

        public init() {}

        public var description: String {
            guard buffers > 0 else { return "no sound has arrived" }
            let place = ahead >= 0
                ? "ends \(String(format: "%.2f", ahead)) s ahead of the camera's clock"
                : "ends \(String(format: "%.2f", -ahead)) s behind the camera's clock"
            var text = (inStep ? "in step: " : "OUT of step: ") + place + "; \(Int(saidRate.rounded())) samples a second said"
            if let arrivingRate { text += ", \(Int(arrivingRate.rounded())) arriving" }
            if let stampRate { text += ", stamps at \(String(format: "%.3f", stampRate)) of the clock" }
            if refused > 0 { text += "; \(refused) of \(buffers) buffers left out" }
            return text
        }
    }

    // MARK: - Properties

    public let configuration: Configuration
    public private(set) var summary = Summary()

    /// Where the rates are measured from: the clock's time and the sound's own at a buffer's end
    private var mark: (clock: TimeInterval, end: TimeInterval)?
    private var samplesSinceMark = 0
    /// Buffers in a row whose verdict differs from `summary.inStep`
    private var disagreeing = 0

    /// The rates are given once this much sound was heard, and measured afresh after this much
    private static let shortest: TimeInterval = 2
    private static let longest: TimeInterval = 5

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    // MARK: - Taking a buffer

    /// Notes one buffer of sound as it arrives.
    ///
    /// - Parameters:
    ///   - start: The buffer's stamp, seconds
    ///   - length: How long it says it is, seconds
    ///   - samples: How many samples it holds
    ///   - saidRate: The samples a second it says it holds
    ///   - clock: What the camera's clock reads now, seconds (the clock the pictures are stamped by)
    /// - Returns: Whether this buffer is in step and may go into a swing's file
    @discardableResult
    public mutating func take(start: TimeInterval, length: TimeInterval, samples: Int, saidRate: Double, clock: TimeInterval) -> Bool {
        summary.buffers += 1
        summary.saidRate = saidRate
        guard start.isFinite, clock.isFinite else {
            settle(false)
            return false
        }
        let end = start + (length.isFinite ? max(0, length) : 0)
        let ahead = end - clock
        summary.ahead = ahead

        // The rates, over two to five seconds of the camera's clock
        if let from = mark {
            samplesSinceMark += max(0, samples)
            let passed = clock - from.clock
            if passed >= Self.shortest {
                summary.arrivingRate = Double(samplesSinceMark) / passed
                summary.stampRate = (end - from.end) / passed
            }
            if passed >= Self.longest || passed < 0 {
                mark = (clock, end)
                samplesSinceMark = 0
            }
        } else {
            mark = (clock, end)
            samplesSinceMark = 0
        }

        let inStep = ahead <= configuration.mostAhead && ahead >= -configuration.mostBehind
        settle(inStep)
        return inStep
    }

    /// Counts a buffer's verdict, and changes what the summary says once enough agree
    private mutating func settle(_ inStep: Bool) {
        if !inStep { summary.refused += 1 }
        guard inStep != summary.inStep else {
            disagreeing = 0
            return
        }
        disagreeing += 1
        if disagreeing >= max(1, configuration.buffersToSettle) {
            summary.inStep = inStep
            disagreeing = 0
        }
    }
}
