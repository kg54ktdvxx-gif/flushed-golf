// MARK: - StrikeSound.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Impact from the sound of the strike.
//
// The swing finder times impact by the club head's return to where it sat at address. Face on
// that is right: on the two-camera session of 15 Nov 2026 it was half a frame before the ball
// left the tee (read by eye, 240 frames a second). From behind it is not: the head comes at the
// ball almost straight along the camera's line of sight, reaches the ball's place in the picture
// several frames before it reaches the ball, and impact was called 4.5 to 8.5 frames early on the
// six clips read by eye (19–35 ms), a steady 21 ms before the face-on camera's on all eight
// setups. Nothing in where the head is in the picture can time it better.
//
// The clip's sound can. A strike is a click hundreds of times louder than what precedes it
// (120–1,350 times on that session), its onset is good to a fraction of a millisecond, and it is
// the same event whatever the view. Two corrections turn its arrival into the moment of contact:
//   - Travel. Sound takes 2.9 ms a metre, and the camera is 3–7 m away. How far is read off the
//     golfer's size in the picture (`metresAway`). On the face-on phone the onset less the travel
//     sat 6.3 ms before the finder's impact on every setup from 3.0 to 6.6 m (5.2 to 9.9), so
//     the distances are right to about a tenth.
//   - The recording. On both phones (iPhone 16 and 17 Pro Max, Camera app, 240 frames a second)
//     the sound arrives about 9 ms earlier against the picture than the distance allows: 6 to
//     13 ms on the six clips from behind read by eye, 8 ms face on. `leadOverPicture` puts that
//     back. NOT yet measured on a clip recorded in the app itself.
// What is left is about a frame either way.
//
// The sound is only used when a click is found where the picture says the strike must be (a
// little before the finder's impact to 50 ms after it): another golfer's ball, a practice swing
// or a clip with no sound leave the finder's impact as it was.

import CoreGraphics
import CoreMedia
import Foundation

/// A stretch of a clip's sound as one channel of samples
public struct SoundSamples: Sendable {
    public var samples: [Float]
    public var sampleRate: Double
    /// The clip time of the first sample, seconds
    public var start: TimeInterval

    public init(samples: [Float], sampleRate: Double, start: TimeInterval) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.start = start
    }
}

/// A frame source that can also hand over the clip's sound
public protocol SoundProviding: Sendable {
    /// The sound over a stretch of the clip; nil when the clip has none
    func sound(in range: CMTimeRange) async throws -> SoundSamples?
}

public struct StrikeSound: Sendable {
    // MARK: - Types

    public struct Onset: Sendable, Equatable {
        /// When the click begins, clip time
        public let time: TimeInterval
        /// The click's loudest moment over the level before it
        public let strength: Double
    }

    /// What was heard and what was done with it, for the diagnostics
    public struct Summary: Sendable, Equatable, Codable {
        /// The finder's impact, from the head's return to the address position
        public var impactBySight: TimeInterval
        /// The click's onset; nil when no click was found where the strike must be
        public var onset: TimeInterval?
        public var strength: Double?
        /// Seconds the sound took to reach the camera, from the golfer's size in the picture
        public var travel: TimeInterval?
        /// Impact from the sound; nil when the sound was not used
        public var impact: TimeInterval?
        /// Why the sound was not used
        public var unused: String?
    }

    public struct Configuration: Sendable {
        /// Sound read before and after the finder's impact, seconds. The level before the click
        /// is measured in the part before.
        public var readBefore: TimeInterval = 0.12
        public var readAfter: TimeInterval = 0.12
        /// The click's loudness is averaged over this long
        public var envelopeWindow: TimeInterval = 0.0005
        /// The onset is where the click first passes this share of its loudest moment
        public var onsetShare: Double = 0.1
        /// and this many times the level before it
        public var onsetOverFloor: Double = 6
        /// The onset is looked for no further before the loudest moment than this
        public var maxRise: TimeInterval = 0.02
        /// A click must be this many times the level before it. A strike was 120 or more.
        public var minStrength: Double = 30
        /// Impact from the sound may be this much before the finder's impact (face on the finder
        /// is half a frame early; this leaves three frames) and this much after it (from behind
        /// the finder was up to 35 ms early)
        public var earliest: TimeInterval = -0.012
        public var latest: TimeInterval = 0.05
        /// The sound's lead over the picture in the recording, seconds (see the header)
        public var leadOverPicture: TimeInterval = 0.009
        /// Metres a second
        public var speedOfSound: Double = 343
        /// A golfer's eyes to ankles, metres (0.9 of a 1.72 m stature)
        public var eyesToAnkles: Double = 1.55
        /// The long side of the picture, in metres, at one metre from the camera: a phone's main
        /// camera filming video (about 65 degrees)
        public var longSideAtOneMetre: Double = 1.27

        public init() {}
    }

    public let configuration: Configuration

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    // MARK: - Distance

    /// How far the golfer is from the camera, metres.
    ///
    /// - Parameters:
    ///   - golferHeight: Eyes to ankles in the picture, frame heights (`SwingLocator.golferHeight`)
    ///   - aspect: Width / height of the displayed video
    public func metresAway(golferHeight: CGFloat, aspect: CGFloat) -> Double? {
        guard golferHeight > 0, aspect > 0 else { return nil }
        // The picture's height is its long side when filmed upright, its short side otherwise
        let heightAtOneMetre = aspect <= 1 ? configuration.longSideAtOneMetre : configuration.longSideAtOneMetre / Double(aspect)
        return configuration.eyesToAnkles / (heightAtOneMetre * Double(golferHeight))
    }

    /// Seconds the strike's sound takes to reach the camera
    public func travel(golferHeight: CGFloat, aspect: CGFloat) -> TimeInterval? {
        metresAway(golferHeight: golferHeight, aspect: aspect).map { $0 / configuration.speedOfSound }
    }

    // MARK: - Onset

    /// The loudest click whose loudest moment lies in `peakWithin`, and where it begins.
    ///
    /// The samples are differenced first: a strike is broadband, wind and voices are low, and the
    /// difference of neighbours keeps the first and drops most of the second.
    public func onset(in sound: SoundSamples, peakWithin: ClosedRange<TimeInterval>? = nil) -> Onset? {
        let samples = sound.samples
        let rate = sound.sampleRate
        guard rate > 0, samples.count > Int(rate * 0.05) else { return nil }
        let width = max(1, Int(rate * configuration.envelopeWindow))
        // Running mean of the differenced samples' size, centred
        var sizes = [Double](repeating: 0, count: samples.count)
        for index in 1 ..< samples.count { sizes[index] = Double(abs(samples[index] - samples[index - 1])) }
        var sums = [Double](repeating: 0, count: samples.count + 1)
        for index in sizes.indices { sums[index + 1] = sums[index] + sizes[index] }
        let half = width / 2
        let envelope: [Double] = sizes.indices.map { index in
            let from = max(0, index - half), to = min(sizes.count, index - half + width)
            return (sums[to] - sums[from]) / Double(width)
        }
        var first = 0
        var last = envelope.count - 1
        if let peakWithin {
            first = max(0, Int(((peakWithin.lowerBound - sound.start) * rate).rounded()))
            last = min(envelope.count - 1, Int(((peakWithin.upperBound - sound.start) * rate).rounded()))
        }
        guard first <= last, let peak = (first ... last).max(by: { envelope[$0] < envelope[$1] }) else { return nil }
        // The level before the click: everything up to 20 ms before its loudest moment
        let quiet = peak - Int(rate * configuration.maxRise)
        guard quiet > Int(rate * 0.01) else { return nil }
        let before = envelope[0 ..< quiet].sorted()
        let floor = before[before.count / 2]
        let strength = envelope[peak] / (floor + 1e-12)
        guard strength >= configuration.minStrength else { return nil }
        let threshold = max(configuration.onsetShare * envelope[peak], configuration.onsetOverFloor * floor)
        var start = peak
        while start > 0, envelope[start - 1] >= threshold, peak - start < Int(rate * configuration.maxRise) { start -= 1 }
        return Onset(time: sound.start + Double(start) / rate, strength: strength)
    }

    // MARK: - Impact

    /// Impact from an onset already found: the onset, less the sound's travel, plus the
    /// recording's lead. Nil when that is not where the picture says the strike must be.
    ///
    /// - Parameter slack: How much further either way the picture's impact may be out: a frame's
    ///   length on a clip whose frames are far apart, where it is read off a line between two of them
    public func impact(onset: TimeInterval, bySight: TimeInterval, travel: TimeInterval, slack: TimeInterval = 0) -> TimeInterval? {
        let impact = onset - travel + configuration.leadOverPicture
        return (bySight + configuration.earliest - slack ... bySight + configuration.latest + slack).contains(impact) ? impact : nil
    }

    /// When the loudest moment of a strike at `bySight` could be heard
    func peakWindow(bySight: TimeInterval, travel: TimeInterval, slack: TimeInterval = 0) -> ClosedRange<TimeInterval> {
        let shift = travel - configuration.leadOverPicture
        return (bySight + configuration.earliest - slack + shift) ... (bySight + configuration.latest + slack + shift + 0.005)
    }

    /// Impact for a swing whose impact the finder put at `bySight`, from the clip's sound.
    public func impact(
        bySight: TimeInterval, golferHeight: CGFloat?, aspect: CGFloat, slack: TimeInterval = 0, from provider: any SoundProviding
    ) async -> Summary {
        var summary = Summary(impactBySight: bySight)
        guard let golferHeight, let travel = travel(golferHeight: golferHeight, aspect: aspect) else {
            summary.unused = "the golfer's size in the picture is not known"
            return summary
        }
        summary.travel = travel
        let from = max(0, bySight - configuration.readBefore - slack)
        let range = CMTimeRange(
            start: CMTime(seconds: from, preferredTimescale: 48000),
            end: CMTime(seconds: bySight + configuration.latest + slack + travel + configuration.readAfter, preferredTimescale: 48000)
        )
        let sound: SoundSamples?
        do {
            sound = try await provider.sound(in: range)
        } catch {
            summary.unused = "the sound could not be read: \(error.localizedDescription)"
            return summary
        }
        guard let sound else {
            summary.unused = "the clip has no sound"
            return summary
        }
        guard let found = onset(in: sound, peakWithin: peakWindow(bySight: bySight, travel: travel, slack: slack)) else {
            summary.unused = "no click where the strike must be"
            return summary
        }
        summary.onset = found.time
        summary.strength = found.strength
        guard let impact = impact(onset: found.time, bySight: bySight, travel: travel, slack: slack) else {
            summary.unused = "the click is not where the strike must be"
            return summary
        }
        summary.impact = impact
        return summary
    }
}
