// MARK: - ClubRestTracker.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Whether the club is at rest, from the heads the detector has given so far.
//
// Inside a swing's window the body pose and the club detector run on every frame, about 1,200 of
// them, and that is two thirds of the time an analysis takes (16 Nov 2026: 11 s of 17 on a Mac).
// For nearly half of the window the golfer is standing at address or holding the finish. While the
// club is at rest the pipeline runs the models on every few frames only, and on every frame again
// as soon as it moves or is lost.
//
// Speed is read over a tenth of a second, not from one frame to the next: the detector's point
// wanders a pixel or two on a still club, which from frame to frame at 240 a second reads as fast
// as a backswing.

import CoreGraphics
import Foundation

public struct ClubRestTracker: Sendable {
    /// Slower than this, golfer heights a second, is at rest. A takeaway passes it within about
    /// 0.2 s of starting; a still club's wander over a tenth of a second is a fraction of it.
    public var restSpeed: CGFloat = 0.3
    /// The club must stay that slow for this long to count as at rest, seconds
    public var settleTime: TimeInterval = 0.3
    /// How far back the head's position is compared with, seconds
    public var baseline: TimeInterval = 0.1
    /// Faster than this, golfer heights a second, the models run on every frame whatever else is
    /// set. A backswing peaks at 3 or 4; a downswing passes 18. With the models on every second
    /// frame all through, one driver swing face on from far back was no longer found (16 Nov
    /// 2026): the detector sees too little of that downswing to spare half of it.
    public var fastSpeed: CGFloat = 5.0

    public let golferHeight: CGFloat
    /// Width / height of the displayed video
    public let aspect: CGFloat

    /// False until the club has been seen to be still: a window starts on every frame
    public private(set) var isAtRest = false
    /// The head's speed over the last baseline, golfer heights a second; nil when it is not known
    /// (the window has just begun, or the head is lost)
    public private(set) var speed: CGFloat?
    /// Moving fast, or not seen: either way every frame is wanted
    public var isFastOrLost: Bool { speed.map { $0 >= fastSpeed } ?? true }

    private var history: [(time: TimeInterval, position: CGPoint)] = []
    private var slowSince: TimeInterval?

    public init(golferHeight: CGFloat, aspect: CGFloat) {
        self.golferHeight = golferHeight
        self.aspect = aspect
    }

    /// One analysed frame: its time and the club head the detector found, if any
    public mutating func add(time: TimeInterval, head: CGPoint?) {
        guard let head, golferHeight > 0 else {
            // Lost: it may be moving too fast to see
            reset()
            return
        }
        history.append((time, head))
        history.removeAll { time - $0.time > 3 * baseline }
        // The newest position at least a baseline old
        guard let earlier = history.last(where: { time - $0.time >= baseline - 1e-9 }) else { return }
        let moved = hypot((head.x - earlier.position.x) * aspect, head.y - earlier.position.y) / golferHeight
        speed = moved / CGFloat(time - earlier.time)
        if moved / CGFloat(time - earlier.time) > restSpeed {
            isAtRest = false
            slowSince = nil
        } else {
            let since = slowSince ?? earlier.time
            slowSince = since
            if time - since >= settleTime - 1e-9 { isAtRest = true }
        }
    }

    /// Forget what was seen: at the start of a window, or when the head is lost
    public mutating func reset() {
        isAtRest = false
        slowSince = nil
        speed = nil
        history.removeAll()
    }
}
