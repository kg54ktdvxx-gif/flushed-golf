// MARK: - ClubRestTrackerTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// When the pipeline may run the models on only some frames: while the club is at rest.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Club rest tracker")
struct ClubRestTrackerTests {
    static let golfer: CGFloat = 0.25
    static let aspect: CGFloat = 1080.0 / 1920.0

    /// A still head whose detected point wanders two pixels (of 1920) from frame to frame
    static func still(_ frame: Int) -> CGPoint {
        CGPoint(x: 0.5 + 2.0 / 1080 * CGFloat(frame % 2), y: 0.7 + 2.0 / 1920 * CGFloat((frame / 2) % 2))
    }

    @Test("A still club counts as at rest after a third of a second, wander and all")
    func settlesAtAddress() {
        var tracker = ClubRestTracker(golferHeight: Self.golfer, aspect: Self.aspect)
        var firstRest: Int?
        for frame in 0 ..< 240 {
            tracker.add(time: Double(frame) / 240, head: Self.still(frame))
            if tracker.isAtRest, firstRest == nil { firstRest = frame }
        }
        #expect(tracker.isAtRest)
        #expect((60 ... 110).contains(firstRest ?? -1), "at rest from frame \(firstRest ?? -1)")
    }

    @Test("A takeaway is noticed within a quarter of a second, even looked at eight frames apart")
    func noticesTheTakeaway() {
        var tracker = ClubRestTracker(golferHeight: Self.golfer, aspect: Self.aspect)
        for frame in 0 ..< 240 { tracker.add(time: Double(frame) / 240, head: Self.still(frame)) }
        #expect(tracker.isAtRest)
        // The club starts back from rest, gathering speed: 2 golfer heights a second, each second
        var noticed: Int?
        for frame in stride(from: 240, to: 480, by: 8) {
            let seconds = CGFloat(frame - 240) / 240
            let travelled = 0.5 * 2.0 * seconds * seconds * Self.golfer
            tracker.add(time: Double(frame) / 240, head: CGPoint(x: 0.5, y: 0.7 - travelled))
            if !tracker.isAtRest, noticed == nil { noticed = frame }
        }
        #expect((noticed ?? 999) <= 240 + 60, "noticed at frame \(noticed ?? -1)")
    }

    @Test("A lost head is not a club at rest")
    func lostIsNotRest() {
        var tracker = ClubRestTracker(golferHeight: Self.golfer, aspect: Self.aspect)
        for frame in 0 ..< 240 { tracker.add(time: Double(frame) / 240, head: Self.still(frame)) }
        tracker.add(time: 1.0, head: nil)
        #expect(!tracker.isAtRest)
        // And it has to be seen still for the full time again
        for frame in 241 ..< 280 { tracker.add(time: Double(frame) / 240, head: Self.still(frame)) }
        #expect(!tracker.isAtRest)
    }

    @Test("Fast or lost wants every frame; a backswing's pace does not")
    func fastOrLost() {
        var tracker = ClubRestTracker(golferHeight: Self.golfer, aspect: Self.aspect)
        // Nothing seen yet: not known, so every frame
        #expect(tracker.isFastOrLost)
        // A backswing's pace: 2.5 golfer heights a second
        for frame in 0 ..< 60 { tracker.add(time: Double(frame) / 240, head: CGPoint(x: 0.5, y: 0.8 - 2.5 * Self.golfer * CGFloat(frame) / 240)) }
        #expect(!tracker.isFastOrLost && !tracker.isAtRest, "speed \(tracker.speed ?? -1)")
        // A downswing's: 15
        for frame in 60 ..< 90 { tracker.add(time: Double(frame) / 240, head: CGPoint(x: 0.5, y: 0.64 + 15 * Self.golfer * CGFloat(frame - 60) / 240)) }
        #expect(tracker.isFastOrLost)
        // Lost
        tracker.add(time: 0.4, head: nil)
        #expect(tracker.isFastOrLost && tracker.speed == nil)
    }

    @Test("A swinging club is never at rest, and a window starts on every frame")
    func movingIsNotRest() {
        var tracker = ClubRestTracker(golferHeight: Self.golfer, aspect: Self.aspect)
        #expect(!tracker.isAtRest)
        for frame in 0 ..< 120 {
            let angle = CGFloat(frame) / 240 * 6
            tracker.add(time: Double(frame) / 240, head: CGPoint(x: 0.5 + 0.2 * cos(angle) / Self.aspect, y: 0.5 + 0.2 * sin(angle)))
            #expect(!tracker.isAtRest)
        }
    }
}
