// MARK: - SwingObservationsTests.swift

// FlushedGolf - What this swing shows (stage 6, 18 Nov 2026): tempo against 3:1, the downswing
// against the backswing, the downswing against the plane lines, and the coaching chosen from them.
//
// The geometry is a right-handed golfer filmed from behind: the ball low on the right, the hands
// at address up and to the left of it, the trail shoulder higher still. Away from the golfer
// ("outside", "above") is to the right.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing observations")
struct SwingObservationsTests {
    let ball = CGPoint(x: 0.70, y: 0.85)
    let hands = CGPoint(x: 0.45, y: 0.60)
    let shoulder = CGPoint(x: 0.40, y: 0.35)

    private func swing(hands: CGPoint? = CGPoint(x: 0.45, y: 0.60), back: Double = 1.0, down: Double = 1.0 / 3.0) -> SwingFinder.Swing {
        SwingFinder.Swing(
            address: ball,
            takeaway: .init(frameIndex: 0, time: 0),
            top: .init(frameIndex: 240, time: back),
            impact: .init(frameIndex: 320, time: back + down),
            peakImageSpeed: 5,
            addressHands: hands
        )
    }

    /// Up in a straight line from the ball to the top, then back down the same line moved outward
    /// by `bulge` (picture widths) at its middle and not at all at the ends
    private func path(bulge: CGFloat, back: Double = 1.0, down: Double = 1.0 / 3.0) -> [SwingObservations.PathPoint] {
        let top = CGPoint(x: 0.30, y: 0.15)
        var points: [SwingObservations.PathPoint] = []
        for step in 0 ... 40 {
            let share = CGFloat(step) / 40
            let x = ball.x + (top.x - ball.x) * share
            let y = ball.y + (top.y - ball.y) * share
            points.append(.init(position: CGPoint(x: x, y: y), time: back * Double(share)))
        }
        for step in 1 ... 40 {
            let share = CGFloat(step) / 40
            let x = top.x + (ball.x - top.x) * share + bulge * sin(.pi * share)
            let y = top.y + (ball.y - top.y) * share
            points.append(.init(position: CGPoint(x: x, y: y), time: back + down * Double(share)))
        }
        return points
    }

    @Test("Tempo bands around 3:1")
    func tempo() throws {
        let threeToOne = try #require(SwingObservations.measure(swing: swing(), path: [], shoulder: nil, view: .faceOn, aspect: 1))
        #expect(threeToOne.tempo?.band == .usual)
        #expect(abs((threeToOne.tempo?.ratio ?? 0) - 3) < 1e-9)
        let quick = try #require(SwingObservations.measure(swing: swing(back: 0.66, down: 0.30), path: [], shoulder: nil, view: .faceOn, aspect: 1))
        #expect(quick.tempo?.band == .quickBackswing, "2.2:1, written 2:1")
        #expect(quick.tempo?.written == "2:1")
        // 3.6:1 was coached as slow until 20 Nov 2026; the ratio is only good to about 0.4
        let ordinary = try #require(SwingObservations.measure(swing: swing(back: 0.9, down: 0.25), path: [], shoulder: nil, view: .faceOn, aspect: 1))
        #expect(ordinary.tempo?.band == .usual, "3.6:1")
        #expect(ordinary.tempo?.written == "3½:1")
        #expect(ordinary.tempo?.verdict == "In the usual range")
        let slow = try #require(SwingObservations.measure(swing: swing(back: 1.1, down: 0.25), path: [], shoulder: nil, view: .faceOn, aspect: 1))
        #expect(slow.tempo?.band == .slowBackswing, "4.4:1")
        #expect(slow.tempo?.verdict == "Slow backswing")
        #expect(SwingObservations.Tempo.written(3.0) == "3:1")
        #expect(SwingObservations.Tempo.written(3.26) == "3½:1")
        #expect(SwingObservations.Tempo.written(2.74) == "2½:1")
        #expect(SwingObservations.Tempo.written(4.1) == "4:1")
        #expect(SwingObservations.Tempo.spoken(3.5) == "3 and a half to 1")
        #expect(SwingObservations.Tempo.spoken(3.0) == "3 to 1")
        #expect(SwingObservations.measure(swing: nil, path: [], shoulder: nil, view: .downTheLine, aspect: 1) == nil, "no swing found: nothing to say")
    }

    /// Until 22 Nov 2026 the band was judged on the measurement and the figure written to the
    /// nearest half: of the owner's swings written "2½:1", nine were called quick and two usual
    @Test("Two swings written the same figure are called the same")
    func oneFigureOneCall() {
        func tempo(_ ratio: Double) -> SwingObservations.Tempo {
            SwingObservations.Tempo(ratio: ratio, backswing: 0.75, downswing: 0.75 / ratio)
        }
        // Each written figure with the measurements at its two ends
        let figures: [(written: String, band: SwingObservations.Tempo.Band, low: Double, high: Double)] = [
            ("2:1", .quickBackswing, 1.76, 2.24),
            ("2½:1", .usual, 2.26, 2.74),
            ("3:1", .usual, 2.76, 3.24),
            ("4:1", .usual, 3.76, 4.24),
            ("4½:1", .slowBackswing, 4.26, 4.74),
        ]
        for figure in figures {
            for ratio in [figure.low, figure.high] {
                #expect(tempo(ratio).written == figure.written, "\(ratio)")
                #expect(tempo(ratio).band == figure.band, "\(ratio), written \(figure.written)")
            }
        }
        // The owner's own: 2.29 and 2.43 were quick, 2.51 usual, all three written 2½:1
        #expect([2.29, 2.43, 2.51].map { tempo($0).band } == [.usual, .usual, .usual])
        #expect(tempo(2.16).band == .quickBackswing, "written 2:1")
    }

    @Test("The checks from behind say why they are missing")
    func missing() throws {
        let faceOn = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0), shoulder: shoulder, view: .faceOn, aspect: 1))
        #expect(faceOn.path == nil && faceOn.pathMissing == .faceOn && faceOn.planeMissing == .faceOn)
        let unknown = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0), shoulder: shoulder, view: .unknown, aspect: 1))
        #expect(unknown.pathMissing == .viewUnknown)
        let noHands = try #require(SwingObservations.measure(swing: swing(hands: nil), path: path(bulge: 0), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(noHands.pathMissing == .noHands && noHands.planeMissing == .noHands)
        let gripOnly = try #require(SwingObservations.measure(swing: swing(hands: nil), path: path(bulge: 0.05), shoulder: nil, addressGrip: hands, view: .downTheLine, aspect: 1))
        #expect(gripOnly.path?.track == .above, "the grip stands in for hands the pose did not find")
        let noShoulder = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0), shoulder: nil, view: .downTheLine, aspect: 1))
        #expect(noShoulder.path != nil, "the track needs only the club and the hands")
        #expect(noShoulder.planeMissing == .noShoulder)
        let sparse = try #require(SwingObservations.measure(swing: swing(), path: Array(path(bulge: 0).prefix(3)), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(sparse.pathMissing == .tooFewPoints)
    }

    @Test("Downswing above, along or below the backswing")
    func track() throws {
        // The club is about 0.35 picture heights long here, so 0.05 at the middle is about 0.14 club lengths
        let above = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0.05), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(above.path?.track == .above)
        let same = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(same.path?.track == .same)
        #expect(abs(same.path?.offset ?? 1) < 1e-6)
        let below = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: -0.05), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(below.path?.track == .below)
        #expect((below.path?.offset ?? 0) < -SwingObservations.sameTrack)
    }

    @Test("A left-hander, mirrored, reads the same")
    func mirrored() throws {
        func mirror(_ point: CGPoint) -> CGPoint { CGPoint(x: 1 - point.x, y: point.y) }
        let left = SwingFinder.Swing(
            address: mirror(ball), takeaway: .init(frameIndex: 0, time: 0), top: .init(frameIndex: 240, time: 1),
            impact: .init(frameIndex: 320, time: 4.0 / 3.0), peakImageSpeed: 5, addressHands: mirror(hands)
        )
        let points = path(bulge: 0.05).map { SwingObservations.PathPoint(position: mirror($0.position), time: $0.time) }
        let observed = try #require(SwingObservations.measure(swing: left, path: points, shoulder: mirror(shoulder), view: .downTheLine, aspect: 1))
        #expect(observed.path?.track == .above)
        #expect(SwingObservations.distanceAbove(CGPoint(x: 0.3, y: 0.75), from: mirror(ball), through: mirror(hands)) > 0)
        #expect(SwingObservations.distanceAbove(CGPoint(x: 0.7, y: 0.75), from: ball, through: hands) > 0)
    }

    @Test("The downswing against the shaft line and the shoulder line")
    func plane() throws {
        // At each height between shoulder and hands: the shaft line's x and the shoulder line's x
        func shaftX(_ y: CGFloat) -> CGFloat { ball.x + (y - ball.y) * (hands.x - ball.x) / (hands.y - ball.y) }
        func shoulderX(_ y: CGFloat) -> CGFloat { ball.x + (y - ball.y) * (shoulder.x - ball.x) / (shoulder.y - ball.y) }
        let heights = stride(from: CGFloat(0.36), through: 0.59, by: 0.01).map { $0 }
        let length = hypot(hands.x - ball.x, hands.y - ball.y)

        let between = heights.map { CGPoint(x: (shaftX($0) + shoulderX($0)) / 2, y: $0) }
        #expect(SwingObservations.planeZone(downswing: between, ball: ball, hands: hands, shoulder: shoulder, clubLength: length)?.zone == .betweenLines)
        let over = heights.map { CGPoint(x: shoulderX($0) + 0.08, y: $0) }
        let overZone = try #require(SwingObservations.planeZone(downswing: over, ball: ball, hands: hands, shoulder: shoulder, clubLength: length))
        #expect(overZone.zone == .aboveShoulderLine && overZone.share == 1)
        let under = heights.map { CGPoint(x: shaftX($0) - 0.08, y: $0) }
        #expect(SwingObservations.planeZone(downswing: under, ball: ball, hands: hands, shoulder: shoulder, clubLength: length)?.zone == .belowShaftLine)
        // A stretch shared between the three: the zone with most is reported with its share, and
        // it is not a fault. Until 22 Nov 2026 nine positions in twenty-four read as over the top.
        let mixed = heights.enumerated().map { index, height in
            CGPoint(x: index < 9 ? shoulderX(height) + 0.08 : index < 16 ? (shaftX(height) + shoulderX(height)) / 2 : shaftX(height) - 0.08, y: height)
        }
        let mixedZone = try #require(SwingObservations.planeZone(downswing: mixed, ball: ball, hands: hands, shoulder: shoulder, clubLength: length))
        #expect(mixedZone.zone == .aboveShoulderLine && abs(mixedZone.share - 9.0 / 24.0) < 1e-9)
        #expect(mixedZone.fault == nil, "under half the way is not called")
        #expect(overZone.fault == .aboveShoulderLine)
        // Half the way is enough, and no more is asked
        let half = heights.enumerated().map { index, height in
            CGPoint(x: index < 12 ? shoulderX(height) + 0.08 : (shaftX(height) + shoulderX(height)) / 2, y: height)
        }
        let halfZone = try #require(SwingObservations.planeZone(downswing: half, ball: ball, hands: hands, shoulder: shoulder, clubLength: length))
        #expect(halfZone.zone == .aboveShoulderLine && halfZone.share == 0.5 && halfZone.fault == .aboveShoulderLine)
        // Under the shaft line is a fact, never a fault (the owner, 1 Dec 2026)
        #expect(SwingObservations.Plane(zone: .belowShaftLine, share: 0.49).fault == nil)
        #expect(SwingObservations.Plane(zone: .belowShaftLine, share: 0.5).fault == nil)
        #expect(!SwingObservations.Plane(zone: .belowShaftLine, share: 0.49).underShaftLine)
        #expect(SwingObservations.Plane(zone: .belowShaftLine, share: 0.5).underShaftLine)
        #expect(SwingObservations.Plane(zone: .betweenLines, share: 0.9).fault == nil, "between the lines is no fault")
        // Only points between shoulder and hand height count
        #expect(SwingObservations.planeZone(downswing: [CGPoint(x: 0.9, y: 0.2), CGPoint(x: 0.9, y: 0.8)], ball: ball, hands: hands, shoulder: shoulder, clubLength: length) == nil)
    }

    /// 6 Dec 2026: the ball's directions for over the top follow the golfer's hand
    @Test("Over the top: the ball's directions follow the golfer's hand")
    func overTheTopForEitherHand() {
        var observed = SwingObservations(tempo: .init(ratio: 3.0, backswing: 0.75, downswing: 0.25))
        observed.plane = .init(zone: .aboveShoulderLine, share: 0.7)
        #expect(SwingCoaching.written(for: observed).cause.hasSuffix("the ball starts left, curves right, or both."))
        observed.isLeftHanded = true
        #expect(SwingCoaching.written(for: observed).cause.hasSuffix("the ball starts right, curves left, or both."))
    }

    @Test("Coaching picks over the top first, then the track, then tempo; under the shaft line is no fault")
    func focus() {
        var observed = SwingObservations(tempo: .init(ratio: 2.2, backswing: 0.66, downswing: 0.3))
        #expect(SwingCoaching.focus(for: observed) == .tempoQuick)
        observed.path = .init(track: .above, offset: 0.2)
        #expect(SwingCoaching.focus(for: observed) == .downAboveBack)
        // Under the shaft line is not a thing to work on (1 Dec 2026): the next thing measured is
        observed.plane = .init(zone: .belowShaftLine, share: 0.7)
        #expect(SwingCoaching.focus(for: observed) == .downAboveBack)
        observed.plane = .init(zone: .aboveShoulderLine, share: 0.7)
        #expect(SwingCoaching.focus(for: observed) == .overTheTop)
        #expect(SwingCoaching.written(for: observed).drills == [.headcoverOutside, .pumpDrill])
        // Above the shoulder line for under half the way is not called over the top: the next
        // thing measured is
        observed.plane = .init(zone: .aboveShoulderLine, share: 0.45)
        #expect(SwingCoaching.focus(for: observed) == .downAboveBack)
        observed.plane = .init(zone: .belowShaftLine, share: 0.45)
        #expect(SwingCoaching.focus(for: observed) == .downAboveBack)
        observed.path = .init(track: .same, offset: 0.02)
        #expect(SwingCoaching.focus(for: observed) == .tempoQuick)
        observed.plane = .init(zone: .aboveShoulderLine, share: 0.5)
        #expect(SwingCoaching.focus(for: observed) == .overTheTop, "half the way is called")
        let quiet = SwingObservations(tempo: .init(ratio: 3.0, backswing: 0.75, downswing: 0.25), path: .init(track: .below, offset: -0.15), plane: .init(zone: .betweenLines, share: 0.9))
        #expect(SwingCoaching.written(for: quiet).focus == .keep, "a shallower downswing inside the lines is not a fault")
        #expect(SwingCoaching.written(for: quiet).drills.isEmpty)
        // Under the shaft line, it is kept and said as it was
        let under = SwingObservations(tempo: .init(ratio: 3.0, backswing: 0.75, downswing: 0.25), path: .init(track: .below, offset: -0.3), plane: .init(zone: .belowShaftLine, share: 0.8))
        let note = SwingCoaching.written(for: under)
        #expect(note.focus == .keep)
        #expect(note.cause.contains("under the shaft line"), Comment(rawValue: note.cause))
        #expect(!note.cause.contains("between the plane lines"))
    }

    @Test("The facts in words")
    func facts() {
        let observed = SwingObservations(
            tempo: .init(ratio: 2.45, backswing: 0.71, downswing: 0.29),
            path: .init(track: .above, offset: 0.18),
            plane: .init(zone: .aboveShoulderLine, share: 0.75)
        )
        let lines = SwingCoaching.facts(observed)
        #expect(lines.count == 3)
        #expect(lines[0] == "Backswing 0.71 s, downswing 0.29 s: a tempo of about 2½:1. A small study of tour professionals measured about 3:1.")
        #expect(lines[1].contains("above the way it went back, by about 0.2 club lengths"))
        #expect(lines[2].contains("(75% of the way)"))
        let tempo = SwingCoaching.written(for: SwingObservations(tempo: .init(ratio: 0.66 / 0.30, backswing: 0.66, downswing: 0.30)))
        #expect(tempo.cause.hasPrefix("A 3:1 tempo with your 0.66 s backswing would have a 0.22 s downswing; yours took 0.30 s. Or, with your downswing, a 0.90 s backswing."))
        // A tempo written 2½:1 is in the usual range and is not coached
        #expect(SwingCoaching.written(for: SwingObservations(tempo: .init(ratio: 0.70 / 0.29, backswing: 0.70, downswing: 0.29))).focus == .keep)
                #expect(SwingCoaching.missingNote(SwingObservations(pathMissing: .faceOn, planeMissing: .faceOn)) == "The club's track and the plane lines need a video from behind.")
        // A swing filmed from behind whose way down was not seen enough is not asked to be filmed from behind
        let usual = SwingObservations.Tempo(ratio: 3, backswing: 0.9, downswing: 0.3)
        let fromBehind = SwingCoaching.written(for: SwingObservations(tempo: usual, pathMissing: .tooFewPoints, planeMissing: .tooFewPoints))
        #expect(fromBehind.cause == "Your tempo is in the usual range. The club head wasn't seen in enough frames to check its track.")
        let faceOn = SwingCoaching.written(for: SwingObservations(tempo: usual, pathMissing: .faceOn, planeMissing: .faceOn))
        #expect(faceOn.cause.contains("Film from behind"))
        // A view the app didn't recognise may have been from behind: it asks, and doesn't say to film again
        let unknownView = SwingObservations(tempo: usual, pathMissing: .viewUnknown, planeMissing: .viewUnknown)
        #expect(SwingCoaching.written(for: unknownView).cause == "Your tempo is in the usual range. Tell the app the camera view, below, and it can check the club's track as well.")
        #expect(SwingCoaching.missingNote(unknownView) == "The camera view wasn't recognised. Which was it?")
    }

    @Test("A tip against the golfer's own usual takes the place of Keep this one, and of nothing else")
    func ownCueInPlaceOfKeep() {
        let usual = SwingObservations.Tempo(ratio: 3, backswing: 0.9, downswing: 0.3)
        let checked = SwingObservations(tempo: usual, path: .init(track: .same, offset: 0))
        #expect(SwingCoaching.written(for: checked).cue == "Keep this one.")
        let own = SwingCoaching.written(for: checked, ownCue: "Tip.")
        #expect(own.focus == .keep)
        #expect(own.cue == "Tip.")
        #expect(own.cause == "Nothing else measured here stands out: the club coming down on its own track.")
        // Only the tempo checked
        let tempoOnly = SwingObservations(tempo: usual, pathMissing: .faceOn, planeMissing: .faceOn)
        let tempoOwn = SwingCoaching.written(for: tempoOnly, ownCue: "Tip.")
        #expect(tempoOwn.cue == "Tip.")
        #expect(tempoOwn.cause == "Your tempo is in the app's range, but not near your own usual. Film from behind and the app can check the club's track as well.")
        // Something measured stands out: that stays the thing to work on
        let slow = SwingObservations(tempo: .init(ratio: 4.4, backswing: 1.10, downswing: 0.25))
        #expect(SwingCoaching.written(for: slow, ownCue: "Tip.") == SwingCoaching.written(for: slow))
    }

    // MARK: The start of the swing not seen

    @Test("The start of the backswing not seen: no tempo, and a sentence that says why")
    func startNotSeen() throws {
        let unseen = SwingFinder.Swing(
            address: ball, takeaway: .init(frameIndex: 0, time: 0), top: .init(frameIndex: 240, time: 1.0),
            impact: .init(frameIndex: 320, time: 1.0 + 1.0 / 3.0), peakImageSpeed: 5, addressHands: hands, startUnseenUntil: 0.2
        )
        // From behind, with its track and plane measured: those stand, the tempo does not
        let observed = try #require(SwingObservations.measure(swing: unseen, path: path(bulge: 0), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(observed.tempo == nil && observed.startNotSeen)
        #expect(observed.path?.track == .same && observed.plane != nil)
        #expect(SwingCoaching.tempoNote(observed) == "The club head wasn't seen as the swing started, so its tempo wasn't measured.")
        let note = SwingCoaching.written(for: observed)
        #expect(note.focus == .keep)
        #expect(note.cause == "Nothing measured here stands out: the club coming down on its own track, between the plane lines. The club head wasn't seen as the swing started, so its tempo wasn't measured.")
        #expect(note.cue == "Keep this one.")
        #expect(SwingCoaching.facts(observed).count == 2, "no sentence for a tempo that wasn't measured")
        // Only what was checked is named (25 Nov 2026: the plane alone was called the track)
        #expect(SwingCoaching.checkedClause(SwingObservations(plane: observed.plane)) == "the club coming down between the plane lines")
        #expect(SwingCoaching.checkedClause(SwingObservations(path: observed.path)) == "the club coming down on its own track")

        // Face on, nothing else is measured: there is nothing to keep, and nothing to work on
        let faceOn = try #require(SwingObservations.measure(swing: unseen, path: [], shoulder: nil, view: .faceOn, aspect: 1))
        let bare = SwingCoaching.written(for: faceOn)
        #expect(bare.cause == "The club head wasn't seen as the swing started, so its tempo wasn't measured.")
        #expect(bare.cue == "Nothing to work on from this one.")

        // A fault in the track is still what to work on
        let over = try #require(SwingObservations.measure(swing: unseen, path: path(bulge: 0.08), shoulder: nil, view: .downTheLine, aspect: 1))
        #expect(SwingCoaching.focus(for: over) == .downAboveBack)

        // A swing whose start was seen says nothing of it
        let seen = try #require(SwingObservations.measure(swing: swing(), path: [], shoulder: nil, view: .faceOn, aspect: 1))
        #expect(seen.tempo != nil && !seen.startNotSeen && SwingCoaching.tempoNote(seen) == nil)
    }

    // MARK: A club that left the picture

    /// On the owner's indoor swings (22 Nov 2026) the head was outside the picture for most of the
    /// swing and the app coached from a path made of marks on the shaft and on his clothes
    @Test("A club cut off by the picture: nothing is said of its path")
    func clubLeftPicture() throws {
        // Whatever the path holds, it is not measured
        let observed = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08), shoulder: shoulder, view: .downTheLine, aspect: 1, leaving: .cutOff([.top, .left])
        ))
        #expect(observed.path == nil && observed.plane == nil)
        #expect(observed.pathMissing == .clubLeftPicture && observed.planeMissing == .clubLeftPicture)
        #expect(observed.leaving == .cutOff([.top, .left]))
        #expect(observed.tempo?.written == "3:1", "the tempo is still given")

        #expect(SwingCoaching.focus(for: observed) == .clubLeftPicture, "before anything about the swing")
        let note = SwingCoaching.written(for: observed)
        #expect(note.cause == "The club head left the picture at the top during the swing, so the app could not follow it. Its path isn't drawn and its track wasn't checked.")
        #expect(note.cue == "Move the phone back or lower so the whole swing fits.")
        #expect(note.drills.isEmpty)
        #expect(SwingCoaching.missingNote(observed) == "The club head left the picture at the top during the swing, so its track and the plane lines weren't checked.")
        #expect(SwingCoaching.edgeNote(observed) == nil, "said once")
        #expect(SwingCoaching.facts(observed).count == 1, "only the tempo's sentence")

        // A quick tempo is not what to work on either, until the swing can be seen
        var quick = observed
        quick.tempo = .init(ratio: 2.0, backswing: 0.6, downswing: 0.3)
        #expect(SwingCoaching.focus(for: quick) == .clubLeftPicture)

        // Face on too: the path is what is missing, whatever the view
        let faceOn = try #require(SwingObservations.measure(swing: swing(), path: [], shoulder: nil, view: .faceOn, aspect: 1, leaving: .cutOff([.left])))
        #expect(faceOn.pathMissing == .clubLeftPicture)
        #expect(SwingCoaching.leftPictureSentence([.left]) == "The club head left the picture on the left")
        let stayed = try #require(SwingObservations.measure(swing: swing(), path: path(bulge: 0), shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(stayed.leaving == nil && stayed.path != nil)
        #expect(SwingCoaching.edgeNote(stayed) == nil)
    }

    // MARK: A club head that went to the picture's edge and came back

    /// `path(bulge:)` without the points between two heights on one way, the first point after
    /// them marked as coming after a gap: the head was not seen there
    private func path(bulge: CGFloat, unseenFrom upper: CGFloat, to lower: CGFloat, onTheWayDown: Bool) -> [SwingObservations.PathPoint] {
        var points: [SwingObservations.PathPoint] = []
        var gapOpen = false
        for point in path(bulge: bulge) {
            let thisWay = onTheWayDown ? point.time > 1.0 : point.time <= 1.0
            if thisWay, point.position.y > upper, point.position.y < lower {
                gapOpen = true
                continue
            }
            points.append(.init(position: point.position, time: point.time, afterGap: gapOpen))
            gapOpen = false
        }
        return points
    }

    /// Three range swings of 20 Nov 2026 lost their whole path because the head was at the
    /// picture's edge for a fifth of a second early in the backswing
    @Test("A head that went to the edge and came back: the checks stand where it was seen")
    func wentToTheEdge() throws {
        // Out of sight low in the backswing, below every height the checks look at
        let low = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.70, to: 0.80, onTheWayDown: false),
            shoulder: shoulder, view: .downTheLine, aspect: 1, leaving: .toTheEdge([.right])
        ))
        #expect(low.path?.track == .above && low.plane != nil, "both checks made")
        #expect(low.pathMissing == nil && low.planeMissing == nil)
        #expect(SwingCoaching.focus(for: low) != .clubLeftPicture, "the swing is coached as any other")
        #expect(SwingCoaching.missingNote(low) == nil)
        #expect(SwingCoaching.edgeNote(low) == "The club head went to the edge of the picture on the right, so its path has a gap there.")

        // Face on, where the checks from behind are not made for another reason, the gap in the
        // path is still explained
        let faceOn = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.70, to: 0.80, onTheWayDown: false),
            shoulder: nil, view: .faceOn, aspect: 1, leaving: .toTheEdge([.left])
        ))
        #expect(SwingCoaching.missingNote(faceOn) == "The club's track and the plane lines need a video from behind.")
        #expect(SwingCoaching.edgeNote(faceOn) == "The club head went to the edge of the picture on the left, so its path has a gap there.")

        // Out of sight on the way down between shoulder and hand height: no plane, whatever the
        // rest shows. The track is still compared at the heights seen both ways.
        let down = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.40, to: 0.50, onTheWayDown: true),
            shoulder: shoulder, view: .downTheLine, aspect: 1, leaving: .toTheEdge([.left])
        ))
        #expect(down.plane == nil && down.planeMissing == .clubLeftPicture)
        #expect(down.path != nil, "enough of the nine heights were seen both ways")
        #expect(SwingCoaching.missingNote(down) == "The club head went to the edge of the picture on the left during the swing, so the plane lines weren't checked.")
        #expect(SwingCoaching.edgeNote(down) == nil, "said once")

        // Out of sight for most of the way back: too few heights to compare the two ways
        let back = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.38, to: 0.62, onTheWayDown: false),
            shoulder: shoulder, view: .downTheLine, aspect: 1, leaving: .toTheEdge([.left])
        ))
        #expect(back.path == nil && back.pathMissing == .clubLeftPicture)
        #expect(back.plane != nil, "the way down was seen whole")
        #expect(SwingCoaching.missingNote(back) == "The club head went to the edge of the picture on the left during the swing, so its track wasn't checked.")
    }

    /// The drawing joined every gap until 23 Nov 2026, and the checks read positions off the join
    @Test("A stretch with no club head found: nothing is measured across it")
    func notSeenForAStretch() throws {
        let down = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.40, to: 0.50, onTheWayDown: true),
            shoulder: shoulder, view: .downTheLine, aspect: 1
        ))
        #expect(down.plane == nil && down.planeMissing == .tooFewPoints)
        #expect(SwingCoaching.missingNote(down) == "The club head wasn't seen on enough of the way down from shoulder to hand height to check the plane lines.")
        let back = try #require(SwingObservations.measure(
            swing: swing(), path: path(bulge: 0.08, unseenFrom: 0.38, to: 0.62, onTheWayDown: false),
            shoulder: shoulder, view: .downTheLine, aspect: 1
        ))
        #expect(back.path == nil && back.pathMissing == .tooFewPoints)
        #expect(SwingCoaching.missingNote(back) == "The club head wasn't seen in enough frames, on the way back or on the way down, to check its track. Film at 240 frames a second, with the phone in the shade, to see more of it.")
        // The same without a gap: a line across those heights was measured as if seen
        let joined = path(bulge: 0.08, unseenFrom: 0.38, to: 0.62, onTheWayDown: false).map { SwingObservations.PathPoint(position: $0.position, time: $0.time) }
        #expect(try #require(SwingObservations.measure(swing: swing(), path: joined, shoulder: shoulder, view: .downTheLine, aspect: 1)).path != nil)
    }

    /// The owner, 25 Nov 2026: the card said the same of most swings; its checks read one to five
    /// points, mostly filled in. A check is made only where enough of the head was seen.
    @Test("A check from behind needs enough of the head seen where it looks")
    func enoughSeen() throws {
        let all = path(bulge: 0.08)
        func marked(_ seen: (SwingObservations.PathPoint) -> Bool) -> [SwingObservations.PathPoint] {
            all.map { .init(position: $0.position, time: $0.time, afterGap: $0.afterGap, seen: seen($0)) }
        }
        let seen = try #require(SwingObservations.measure(swing: swing(), path: marked { _ in true }, shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(seen.path?.track == .above)
        #expect(seen.plane != nil)
        #expect(seen.downswingSeen == 1)

        // Every other downswing position filled in: half, more than a third
        var index = 0
        let half = try #require(SwingObservations.measure(swing: swing(), path: marked { point in
            index += 1
            return point.time <= 1.0 || index.isMultiple(of: 2)
        }, shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(half.path == nil && half.pathMissing == .tooFewPoints)
        #expect(half.plane == nil && half.planeMissing == .tooFewPoints)
        #expect(abs((half.downswingSeen ?? 0) - 0.5) < 0.05)

        // A quarter filled in is still enough
        index = 0
        let quarter = try #require(SwingObservations.measure(swing: swing(), path: marked { point in
            index += 1
            return point.time <= 1.0 || !index.isMultiple(of: 4)
        }, shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(quarter.path?.track == .above)

        // Points the drawing put in (nil) are not counted; with none known, as before
        let unknown = try #require(SwingObservations.measure(swing: swing(), path: all, shoulder: shoulder, view: .downTheLine, aspect: 1))
        #expect(unknown.path?.track == .above)
        #expect(unknown.downswingSeen == nil)

        // A path that knows what was seen, with nothing counted on the way down (every position
        // there put in by the drawing): no check is made from nothing. Until 8 Dec 2026 both were.
        let emptyDown = try #require(SwingObservations.measure(
            swing: swing(),
            path: all.map { .init(position: $0.position, time: $0.time, afterGap: $0.afterGap, seen: $0.time <= 1.0 ? true : nil) },
            shoulder: shoulder, view: .downTheLine, aspect: 1
        ))
        #expect(emptyDown.path == nil && emptyDown.pathMissing == .tooFewPoints)
        #expect(emptyDown.plane == nil && emptyDown.planeMissing == .tooFewPoints)
        #expect(SwingObservations.SeenCount(seen: 3, filled: 0).isEnough == false, "fewer than four seen")
        #expect(SwingObservations.SeenCount(seen: 4, filled: 2).isEnough)
        #expect(SwingObservations.SeenCount(seen: 4, filled: 3).isEnough == false)
    }

    @Test("Unseen on the way down: only a gap through shoulder-to-hand height counts")
    func unseenOnTheWayDown() {
        func point(_ y: CGFloat, _ time: Double, afterGap: Bool = false) -> SwingObservations.PathPoint {
            .init(position: CGPoint(x: 0.5, y: y), time: time, afterGap: afterGap)
        }
        func unseen(_ path: [SwingObservations.PathPoint]) -> Bool {
            SwingObservations.unseenOnTheWayDown(path, top: 1.0, impact: 1.3, from: 0.35, to: 0.60)
        }
        #expect(!unseen([point(0.8, 0.2), point(0.5, 0.6, afterGap: true), point(0.2, 1.0), point(0.5, 1.15), point(0.8, 1.3)]), "a gap on the way back")
        #expect(!unseen([point(0.2, 1.0), point(0.22, 1.02), point(0.30, 1.08, afterGap: true), point(0.8, 1.3)]), "a gap above shoulder height")
        #expect(unseen([point(0.2, 1.0), point(0.30, 1.05), point(0.45, 1.12, afterGap: true), point(0.8, 1.3)]), "it came back into sight below shoulder height")
        #expect(unseen([point(0.2, 1.0), point(0.45, 1.1), point(0.55, 1.18, afterGap: true), point(0.8, 1.3)]), "a gap inside the stretch")
        #expect(!unseen([point(0.2, 1.0), point(0.65, 1.2), point(0.8, 1.3, afterGap: true)]), "a gap below hand height")
        // Lost on the way back and found again on the way down: it came down from the top unseen
        #expect(unseen([point(0.7, 0.3), point(0.5, 1.15, afterGap: true), point(0.8, 1.3)]))
        #expect(!unseen([point(0.7, 0.3), point(0.30, 1.05, afterGap: true), point(0.8, 1.3)]), "found again above shoulder height")
        // Lost on the way down and not found again until after impact: it went on down unseen
        #expect(unseen([point(0.2, 1.0), point(0.5, 1.15), point(0.7, 1.5, afterGap: true)]))
        #expect(!unseen([point(0.2, 1.0), point(0.65, 1.25), point(0.7, 1.5, afterGap: true)]), "lost below hand height")
        #expect(!unseen([point(0.2, 1.0), point(0.5, 1.15), point(0.8, 1.3)]), "no gap")
    }

    @Test("Why a check is missing is said for the check that is missing")
    func missingNotes() {
        let track = SwingObservations.DownswingPath(track: .same, offset: 0)
        // No shoulder and no track: until 23 Nov 2026 nothing was said
        #expect(SwingCoaching.missingNote(SwingObservations(pathMissing: .tooFewPoints, planeMissing: .noShoulder))
            == "The club head wasn't seen in enough frames, on the way back or on the way down, to check its track. Film at 240 frames a second, with the phone in the shade, to see more of it.")
        #expect(SwingCoaching.missingNote(SwingObservations(path: track, planeMissing: .noShoulder))
            == "Your shoulder wasn't found at address, so the plane lines couldn't be checked.")
        #expect(SwingCoaching.missingNote(SwingObservations(pathMissing: .tooFewPoints, planeMissing: .tooFewPoints))
            == "The club head wasn't seen in enough frames, on the way back or on the way down, to check its track. Film at 240 frames a second, with the phone in the shade, to see more of it.")
        #expect(SwingCoaching.missingNote(SwingObservations(path: track, planeMissing: .tooFewPoints))
            == "The club head wasn't seen on enough of the way down from shoulder to hand height to check the plane lines.")
        #expect(SwingCoaching.missingNote(SwingObservations(path: track, plane: .init(zone: .betweenLines, share: 0.9))) == nil)

        // Filmed at 240 already: the shade, without the 240 (the owner, 6 Dec 2026); slower, or not known, both
        var filmed = SwingObservations(pathMissing: .tooFewPoints, planeMissing: .tooFewPoints)
        for rate in [240.0, 239.7, 228.0] {
            filmed.frameRate = rate
            #expect(SwingCoaching.missingNote(filmed)
                == "The club head wasn't seen in enough frames, on the way back or on the way down, to check its track. Film with the phone in the shade, to see more of it.", "\(rate)")
        }
        for rate in [120.0, 60.0, 30.0] {
            filmed.frameRate = rate
            #expect(SwingCoaching.missingNote(filmed)?.contains("Film at 240 frames a second, with the phone in the shade") == true, "\(rate)")
        }
    }

    // MARK: A wedge's own tempo band

    /// A wedge swing is shorter and its tempo naturally lower: a tempo written 2:1 is usual for a
    /// wedge and a quick backswing for any other club (the owner's range session of 20 Nov 2026)
    @Test("A wedge is judged by its own tempo band")
    func wedgeBand() {
        func band(_ ratio: Double, _ club: SimplifiedClubCategory?) -> SwingObservations.Tempo.Band {
            SwingObservations.Tempo(ratio: ratio, backswing: 0.75, downswing: 0.75 / ratio, club: club).band
        }
        #expect(band(2.2, .wedges) == .usual)
        #expect(band(2.2, .irons) == .quickBackswing)
        #expect(band(2.2, .driver) == .quickBackswing)
        // With no club given, the general band
        #expect(band(2.2, nil) == .quickBackswing)
        // A really rushed wedge is still quick (written 1½:1), and a slow one is slow sooner
        #expect(band(1.7, .wedges) == .quickBackswing)
        #expect(band(3.8, .wedges) == .slowBackswing)
        #expect(band(3.8, .irons) == .usual)
        #expect(SwingObservations.Tempo(ratio: 2.25, backswing: 0.75, downswing: 0.33, club: .wedges).verdict == "In the usual range")
    }
}
