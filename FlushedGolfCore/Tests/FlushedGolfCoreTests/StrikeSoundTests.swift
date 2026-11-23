// MARK: - StrikeSoundTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// `StrikeSound`: where a click begins in drawn sound, how far the golfer is from the camera by
// their size in the picture, when a click counts as the strike, and the same from a sound file
// read through the frame source.

import AVFoundation
import CoreMedia
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Strike sound")
struct StrikeSoundTests {
    static let rate = 48000.0

    /// Quiet hiss with clicks: (time, loudness)
    static func sound(start: TimeInterval = 2.0, length: TimeInterval = 0.5, clicks: [(time: TimeInterval, level: Float)]) -> SoundSamples {
        var state: UInt32 = 12345
        func noise() -> Float {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24) * 2 - 1
        }
        var samples = (0 ..< Int(length * rate)).map { _ in 0.001 * noise() }
        for click in clicks {
            let first = Int((click.time - start) * rate)
            for offset in 0 ..< 480 where first + offset < samples.count && first + offset >= 0 {
                samples[first + offset] += click.level * exp(-Float(offset) / 100) * noise()
            }
        }
        return SoundSamples(samples: samples, sampleRate: rate, start: start)
    }

    @Test("Finds where a click begins to within half a millisecond")
    func findsTheOnset() throws {
        let found = try #require(StrikeSound().onset(in: Self.sound(clicks: [(2.3, 0.6)])))
        #expect(abs(found.time - 2.3) < 0.0005, "\(found.time)")
        #expect(found.strength > 100)
    }

    @Test("Takes the click where the strike must be, not a louder one elsewhere")
    func keepsToTheWindow() throws {
        let sound = Self.sound(clicks: [(2.15, 0.9), (2.3, 0.3)])
        let anywhere = try #require(StrikeSound().onset(in: sound))
        #expect(abs(anywhere.time - 2.15) < 0.0005)
        let within = try #require(StrikeSound().onset(in: sound, peakWithin: 2.28 ... 2.34))
        #expect(abs(within.time - 2.3) < 0.0005)
    }

    @Test("Hears nothing in hiss, or in sound too short to have a level before the click")
    func hearsNothingWithoutAClick() {
        #expect(StrikeSound().onset(in: Self.sound(clicks: [])) == nil)
        #expect(StrikeSound().onset(in: Self.sound(length: 0.02, clicks: [(2.01, 0.6)])) == nil)
        // A click at the very start has nothing before it to be louder than
        #expect(StrikeSound().onset(in: Self.sound(clicks: [(2.005, 0.6)])) == nil)
    }

    @Test("The golfer's size in the picture gives the distance, upright or on its side")
    func distanceFromSize() throws {
        let strike = StrikeSound()
        // Setup 4 of the two-camera session: 0.215 of an upright picture
        let upright = try #require(strike.metresAway(golferHeight: 0.215, aspect: 0.5625))
        #expect(abs(upright - 5.68) < 0.05)
        #expect(try abs(#require(strike.travel(golferHeight: 0.215, aspect: 0.5625)) - 0.01655) < 0.0002)
        // The same golfer at the same distance fills more of a picture on its side
        let sideways = try #require(strike.metresAway(golferHeight: 0.215 * 16 / 9, aspect: 16.0 / 9))
        #expect(abs(sideways - upright) < 0.01)
        #expect(strike.metresAway(golferHeight: 0, aspect: 0.5625) == nil)
    }

    @Test("A click counts as the strike only where the picture says the strike is")
    func impactFromTheOnset() throws {
        let strike = StrikeSound()
        let travel = 0.0166
        // From behind: the finder is 21 ms early. Onset = contact + travel - the recording's lead
        let contact = 3.4937
        let onset = contact + travel - strike.configuration.leadOverPicture
        let impact = try #require(strike.impact(onset: onset, bySight: contact - 0.021, travel: travel))
        #expect(abs(impact - contact) < 1e-9)
        // Another golfer's ball a tenth of a second later, or one before the club got there
        #expect(strike.impact(onset: onset + 0.1, bySight: contact - 0.021, travel: travel) == nil)
        #expect(strike.impact(onset: onset - 0.05, bySight: contact, travel: travel) == nil)
    }

    /// Something that hands over drawn sound
    struct Drawn: SoundProviding {
        var sound: SoundSamples?
        func sound(in _: CMTimeRange) async throws -> SoundSamples? { sound }
    }

    @Test("Impact moves to the strike when it is heard, and stays put when it is not")
    func impactForASwing() async throws {
        let strike = StrikeSound()
        let travel = try #require(strike.travel(golferHeight: 0.215, aspect: 0.5625))
        let contact = 2.3
        let heard = await strike.impact(
            bySight: contact - 0.021, golferHeight: 0.215, aspect: 0.5625,
            from: Drawn(sound: Self.sound(clicks: [(contact + travel - strike.configuration.leadOverPicture, 0.6)]))
        )
        #expect(try abs(#require(heard.impact) - contact) < 0.0005)
        #expect(heard.unused == nil && heard.impactBySight == contact - 0.021)

        let silent = await strike.impact(bySight: 2.28, golferHeight: 0.215, aspect: 0.5625, from: Drawn(sound: nil))
        #expect(silent.impact == nil && silent.unused == "the clip has no sound")
        let hiss = await strike.impact(bySight: 2.28, golferHeight: 0.215, aspect: 0.5625, from: Drawn(sound: Self.sound(clicks: [])))
        #expect(hiss.impact == nil && hiss.unused != nil)
        // The rule broken on purpose: a click a tenth of a second before the club arrives is not the strike
        let early = await strike.impact(bySight: 2.4, golferHeight: 0.215, aspect: 0.5625, from: Drawn(sound: Self.sound(clicks: [(2.3, 0.6)])))
        #expect(early.impact == nil)
        let unsized = await strike.impact(bySight: 2.28, golferHeight: nil, aspect: 0.5625, from: Drawn(sound: Self.sound(clicks: [(2.3, 0.6)])))
        #expect(unsized.impact == nil && unsized.unused != nil)
    }

    @Test("The frame source reads a clip's sound with its own times")
    func readsSoundFromAFile() async throws {
        // A 16-bit sound file with a click 0.3 s in
        let drawn = Self.sound(start: 0, length: 0.6, clicks: [(0.3, 0.6)])
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let bytes = UInt32(drawn.samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes).littleEndian); data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16).littleEndian); append(UInt16(1).littleEndian); append(UInt16(1).littleEndian)
        append(UInt32(Self.rate).littleEndian); append(UInt32(Self.rate * 2).littleEndian); append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        data.append(contentsOf: Array("data".utf8)); append(bytes.littleEndian)
        for sample in drawn.samples { append(Int16(max(-1, min(1, sample)) * 32767).littleEndian) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strike-\(UUID().uuidString).wav")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let source = AssetReaderFrameSource(url: url)
        let range = CMTimeRange(start: CMTime(seconds: 0.1, preferredTimescale: 48000), end: CMTime(seconds: 0.5, preferredTimescale: 48000))
        let sound = try #require(try await source.sound(in: range))
        #expect(sound.sampleRate == Self.rate)
        #expect(abs(sound.start - 0.1) < 0.03)
        let found = try #require(StrikeSound().onset(in: sound))
        #expect(abs(found.time - 0.3) < 0.001, "\(found.time)")
    }
}
