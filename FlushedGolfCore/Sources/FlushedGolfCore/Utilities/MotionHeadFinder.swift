// MARK: - MotionHeadFinder.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The club head from what moves in the picture, where the detector misses it or is wrong.
//
// On a still camera a swinging club is the thing that changes. The difference between a frame and
// the frames a little before and after it shows the head as a small patch with a thin line (the
// shaft) leaving it on one side, whatever is behind it. Two faults of the club detector on the
// two-camera session of 15 Nov 2026 come down to this and to nothing a rule on its own heads can
// see:
//   - it loses the driver and the 5 wood on the way down from further back (18% of downswing
//     frames seen on the worst setup);
//   - from behind it marks the top of a net post as the head, confidently and inside the club's
//     reach, for much of the downswing of an iron.
//
// `Extractor` lists, frame by frame, the places that look like a head. `track` takes as fixed the
// frames where the detector is sure AND something is changing where it points, and between them
// (and outwards from the first and last) chooses the whole path at once: the one through the
// listed places that is best supported and bends least.
//
// The detector can propose more than one club on a frame. Until 22 Nov 2026 only its most
// confident was kept, and from behind, at the top of the backswing, that could be a lamp or the
// top of a net post while the real head was its second proposal (Docs/AUDIT_2026-11-22.md, 1.2 A).
// The others now come here too (`alternates`), each with what is changing under it: on the range
// clips of 17 Nov 2026 nothing changes under the lamp (0 to 3% of the pixels) and 14 to 64% do
// under the real head. They take no part in finding the path. Once it is found, a frame whose
// most confident head is away from where the path has the club takes another of its proposals
// that is there (`Path.taken`).
//
// This is the Swift form of `MLTraining/Scripts/two_camera_motion_labels.py`, where the method was
// worked out and measured; the numbers in `Configuration` are that script's. Distances are in
// club lengths, costs in the path's own units (a believable head earns up to about 1.5, a frame
// passed over costs `skip`). Everything is in pixels of the picture the frames came from.
//
// Only valid on a still camera. The caller checks that (`Findings.changedShare`).

import Accelerate
import CoreGraphics
import Foundation

public struct MotionHeadFinder: Sendable {
    // MARK: - Types

    public struct Configuration: Sendable {
        /// The detector is "sure" at this confidence, in a steady run of `anchorRun` frames
        public var anchorConfidence = 0.6
        public var anchorRun = 3
        /// The frames of such a run may be this far apart: the detector need not have run on every frame
        public var anchorMaxGap = 4
        /// Share of the pixels around the detector's head that must be changing for it to be sure
        public var minSupport = 0.03
        /// Grey levels (of 255) of change that count, after a 1 px blur
        public var floor: Float = 7
        /// Frames either side the change is taken against: a fast head, a slower one, one near rest
        public var spacings = [3, 8, 24]
        /// The patch a head fills
        public var headBox = 0.08
        /// How much change around the patch is still a head (a shaft only), and by when it is a body
        public var ringOK = 0.08
        public var ringSpan = 0.3
        public var minDensity = 0.15
        public var perFrame = 6
        /// Nearer the hands than this is the hands
        public var nearHands = 0.22
        /// The detector's point is the club's far end (2 Dec 2026). A sure detector head with a
        /// head-like moving place this much denser or more, within `farEndAngle` degrees of the line
        /// from the hands through it and at least `farEndFurther` club lengths further out, is on
        /// the shaft: the blurred head has swung on and its mark slid down the shaft. Measured on
        /// the 83 analysed clips and the driver swing of 2 Dec, judged on frames
        /// (TestResults/seen-only-path-2026-12-02, beyond.py): the four runs of three frames or
        /// more were all this; of the single frames, two of the moving places were not the head
        /// (a curtain, a roof beam), which the path must then reject on its own.
        public var farEndDensity = 0.8
        public var farEndAngle = 5.0
        public var farEndFurther = 0.15
        /// Degrees either side of the line to the hands a shaft may leave the head
        public var shaftCone = 25.0
        /// The detector's point is the club's far end, so the motion head is too
        public var tipBand = 0.04
        public var tipOut = 0.007
        /// Furthest from the hands a head is looked for
        public var maxReach = 1.3
        /// Frames (of the 84 within 0.2 s, not the nearest 11) with something in the same place:
        /// a shoe, a cap, a net in the wind
        public var persistFull = 14.0
        public var persistRadius = 0.05
        public var densityWeight = 1.0
        public var shaftWeight = 1.0
        public var detectorWeight = 2.0
        public var base = 0.5
        /// A frame passed over at speed, and how many in a row
        public var skip = 0.35
        public var maxSkip = 12
        /// Where the head has hardly moved (the top, the finish) more may be passed over: a
        /// quarter of a second. Until 22 Nov 2026 it was 30. On a range swing of 17 Nov (4K, 120
        /// a second) the club rests at the top for 16 frames with the detector on a lamp all
        /// through them: one place more than the path could cross. It crossed instead by way of
        /// a place in empty sky where the head had been a tenth of a second before and would be
        /// again a tenth after, which the picture's change lists as something there now.
        public var slowSkip = 60
        public var slowDistance = 0.15
        public var slowSkipCost = 0.1
        /// A bend of this much (club lengths a frame, a frame) costs 1
        public var sigmaA = 0.04
        public var accelerationWeight = 1.0
        public var maxSpeed = 0.32
        /// What a path with one free end must earn to be kept, and how many heads it must hold
        public var openMin = 1.5
        public var openMinHeads = 5
        /// Something head-like that is not moving earns nothing, but the path may wait on it when
        /// the club is at rest at the top, if it is already there
        public var stillMin = 0.8
        public var stillCost = 0.08
        public var stillReach = 0.06
        /// A detector head this far from where the path has the club, with nothing changing under
        /// it, is not the club
        public var contradicted = 0.15
        /// A frame the path passed over still has a known place if no more than this many in a row were
        public var shortBridge = 4
        /// How many 240ths of a second one frame of the clip is: 1 at 240 frames a second, 10 at
        /// 24. The path is worked out on a 240ths timeline whatever the clip, so every count of
        /// frames above (and every speed and bend a frame) means the same stretch of time; a
        /// slower clip simply has a frame on only every `frameStep`th place. `spacings` alone are
        /// in the clip's own frames.
        public var frameStep = 1
        /// A candidate with less of a shaft than this is not a head. Nothing at 240 frames a
        /// second, where a slow head's shaft hardly changes between frames; on a slow clip the
        /// whole club has moved from one frame to the next, a real head always has its shaft, and
        /// the path has too few frames to tell a ball in flight from the head by how they move.
        public var minShaft = 0.0
        /// From 60 frames a second down a head must have this much of a shaft. On the 48
        /// two-camera cut-outs re-encoded at 60, 30 and 24 frames a second, 0.35 against none:
        /// motion picks more than 80 px from the 240 path 22 → 15, 30 → 23 and 28 → 26, no
        /// swing lost; 0.2 did less (20, 23, 26) (16 Nov 2026).
        public static let slowClipStep = 4
        public static let slowClipMinShaft = 0.35

        public init() {}

        /// The settings for a clip at `frameRate`: the spacings as near the 240 ones in time as
        /// whole frames allow
        public static func forFrameRate(_ frameRate: Double, from base: Configuration = Configuration()) -> Configuration {
            var configuration = base
            let step = max(1, Int((240 / frameRate).rounded()))
            configuration.frameStep = step
            configuration.spacings = Array(Set(base.spacings.map { max(1, Int((Double($0) / Double(step)).rounded(.up))) })).sorted()
            if step >= slowClipStep { configuration.minShaft = max(configuration.minShaft, slowClipMinShaft) }
            return configuration
        }

        /// The longest run of places the path may pass over while the head moves: `maxSkip`, or
        /// one whole frame of a slow clip
        var movingSkip: Int { max(maxSkip, 2 * frameStep - 1) }
        var restingSkip: Int { max(slowSkip, 3 * frameStep) }
        /// Sure heads count as neighbours this far apart
        var anchorGap: Int { max(anchorMaxGap, frameStep + frameStep / 2) }
    }

    /// A place that looks like a head on one frame
    public struct Candidate: Sendable, Equatable {
        public var position: CGPoint
        /// How full the head-sized patch is, less for change around it (0…1)
        public var density: Double
        /// A line of change on one side and not the other (0…1)
        public var shaft: Double
        public var spacing: Int

        public init(position: CGPoint, density: Double, shaft: Double, spacing: Int = 0) {
            self.position = position
            self.density = density
            self.shaft = shaft
            self.spacing = spacing
        }
    }

    /// The detector's head on one frame
    public struct Head: Sendable {
        public var position: CGPoint
        public var confidence: Double
        /// No further from the hands than the club is long (with the usual margin)
        public var withinReach: Bool
        /// Share of the pixels around it that are changing; nil when not measured (taken as changing)
        public var support: Double?

        public init(position: CGPoint, confidence: Double, withinReach: Bool, support: Double? = nil) {
            self.position = position
            self.confidence = confidence
            self.withinReach = withinReach
            self.support = support
        }
    }

    public enum Kind: String, Sendable {
        /// Seen in the picture's change
        case motion
        /// Seen, head-like and at rest where the path already was
        case still
        /// The detector's own head, chosen by the path
        case detector
        case anchor
    }

    public struct Sighting: Sendable {
        public var position: CGPoint
        public var kind: Kind
    }

    public struct Path: Sendable {
        /// Frames between and beyond the sure ones where the path has the head
        public var sightings: [Int: Sighting] = [:]
        /// Frames where the detector's head was taken as fixed
        public var sure: Set<Int> = []
        /// Frames whose detector head is not the club: the path has it somewhere else
        public var contradicted: Set<Int> = []
        /// Frames where another of the detector's proposals than its most confident is the club
        /// head: which one, by its place in the frame's `alternates`. None of them is in `contradicted`.
        public var taken: [Int: Int] = [:]

        /// Frames whose detector head the path holds: it is sure of it, runs through it, or took
        /// it from the detector's other proposals
        public var held: Set<Int> {
            sure.union(sightings.filter { $0.value.kind == .detector }.keys).union(taken.keys)
        }
    }

    public let configuration: Configuration
    /// The club's length in pixels, as it reads at address: every size in the search is a share of it
    public let clubLength: Double
    /// The longest the club reads from the hands, pixels: how far out a head is looked for
    /// (`maxReach` of it). From behind, a driver's head swings towards the camera on the way back
    /// and reads up to 1.4 times its length at address.
    public let reachLength: Double

    public init(clubLength: Double, reachLength: Double? = nil, configuration: Configuration = Configuration()) {
        self.clubLength = clubLength
        self.reachLength = max(clubLength, reachLength ?? clubLength)
        self.configuration = configuration
    }

    // MARK: - Candidates from the picture

    public struct Findings: Sendable {
        public var candidates: [Candidate] = []
        /// For the detector's head on this frame, when one was given
        public var support: Double?
        /// The same for each of the detector's other proposals on the frame, in the order given
        public var otherSupport: [Double] = []
        /// Share of the searched picture that changed at the shortest spacing: a few percent on a
        /// still camera (the golfer), most of it when the camera moves
        public var changedShare: Double?
    }

    /// Holds the grey frames around the one being looked at and finds its candidates.
    /// Not thread-safe: use from one task.
    public final class Extractor {
        public let width: Int
        public let height: Int
        private let finder: MotionHeadFinder
        private var frames: [Int: [UInt8]] = [:]
        private let capacity: Int
        /// The frame being looked at, as floats: read by every spacing
        private let here: UnsafeMutablePointer<Float>
        /// One set of working pictures for each spacing, so the spacings can be worked on at once
        private let workspaces: [Workspace]
        /// A Gaussian of 1 px, cut at 4
        private let kernel: [Float]

        /// The working pictures of one spacing
        private final class Workspace {
            let before, after, change, scratch, mask, small, mid, big: UnsafeMutablePointer<Float>
            let mask8, box8: UnsafeMutablePointer<UInt8>

            init(capacity: Int) {
                func floats() -> UnsafeMutablePointer<Float> { UnsafeMutablePointer<Float>.allocate(capacity: capacity) }
                before = floats(); after = floats(); change = floats(); scratch = floats()
                mask = floats(); small = floats(); mid = floats(); big = floats()
                mask8 = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
                box8 = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
            }

            deinit {
                for pointer in [before, after, change, scratch, mask, small, mid, big] { pointer.deallocate() }
                mask8.deallocate()
                box8.deallocate()
            }
        }

        /// What one spacing found on one frame
        private struct Pass {
            var candidates: [Candidate] = []
            /// What is changing under each of the detector's proposals, in the order given
            var support: [Double] = []
            var changedShare: Double?
        }

        public init(width: Int, height: Int, finder: MotionHeadFinder) {
            self.width = width
            self.height = height
            self.finder = finder
            capacity = width * height
            here = UnsafeMutablePointer<Float>.allocate(capacity: width * height)
            workspaces = finder.configuration.spacings.map { _ in Workspace(capacity: width * height) }
            let weights = (-4 ... 4).map { Float(exp(-0.5 * Double($0 * $0))) }
            let total = weights.reduce(0, +)
            kernel = weights.map { $0 / total }
        }

        deinit {
            here.deallocate()
        }

        /// A grey frame, `width` × `height`, row by row
        public func add(_ gray: [UInt8], at index: Int) {
            precondition(gray.count == capacity, "MotionHeadFinder.Extractor: frame is not width × height")
            frames[index] = gray
        }

        public func remove(at index: Int) {
            frames.removeValue(forKey: index)
        }

        public var heldFrames: Int { frames.count }

        /// The places on frame `index` that look like a club head.
        ///
        /// - Parameters:
        ///   - hand: The middle of the wrists, if the pose found them: the search is kept to where
        ///     the club can reach from there
        ///   - detector: The detector's head, to measure what is changing under it
        ///   - others: The detector's other proposals on the frame, measured the same way
        /// - Returns: nil when the frame is not held
        public func findings(at index: Int, hand: CGPoint?, detector: CGPoint?, others: [CGPoint] = []) -> Findings? {
            guard let frame = frames[index] else { return nil }
            let settings = finder.configuration
            let length = finder.clubLength
            var x0 = 0, y0 = 0, x1 = width, y1 = height
            if let hand {
                let pad = settings.maxReach * finder.reachLength + 0.5 * length
                x0 = Int(max(0, Double(hand.x) - pad))
                y0 = Int(max(0, Double(hand.y) - pad))
                x1 = Int(min(Double(width), Double(hand.x) + pad))
                y1 = Int(min(Double(height), Double(hand.y) + pad))
                guard x1 - x0 >= 16, y1 - y0 >= 16 else { return Findings() }
            }
            let window = Window(x0: x0, y0: y0, w: x1 - x0, h: y1 - y0)
            load(frame, into: here, window: window)

            // The detector's proposals, its head first when it has one
            let proposals = (detector.map { [$0] } ?? []) + others
            // The spacings do not depend on one another: each on its own core, into its own slot
            let spacings = settings.spacings
            var passes = [Pass](repeating: Pass(), count: spacings.count)
            passes.withUnsafeMutableBufferPointer { slots in
                let results = slots
                DispatchQueue.concurrentPerform(iterations: spacings.count) { order in
                    guard let earlier = frames[index - spacings[order]], let later = frames[index + spacings[order]] else { return }
                    results[order] = look(
                        earlier: earlier, later: later, spacing: spacings[order], first: order == 0,
                        window: window, hand: hand, proposals: proposals, work: workspaces[order]
                    )
                }
            }

            var result = Findings()
            result.changedShare = passes.first?.changedShare
            // Under each proposal: the most that any spacing saw changing
            var support: [Double] = []
            for pass in passes where pass.support.count == proposals.count {
                support = support.isEmpty ? pass.support : zip(support, pass.support).map { max($0, $1) }
            }
            if !support.isEmpty {
                if detector != nil { result.support = support[0] }
                result.otherSupport = Array(support.dropFirst(detector == nil ? 0 : 1))
            }
            // The same head seen at two spacings is one head
            let found = passes.flatMap(\.candidates)
            for candidate in found.sorted(by: { $0.density + $0.shaft > $1.density + $1.shaft }) {
                let apart = result.candidates.allSatisfy {
                    hypot(Double($0.position.x - candidate.position.x), Double($0.position.y - candidate.position.y)) > 0.05 * length
                }
                if apart { result.candidates.append(candidate) }
            }
            return result
        }

        /// The part of the picture searched on one frame
        private struct Window {
            var x0: Int
            var y0: Int
            var w: Int
            var h: Int
        }

        /// One spacing on one frame: what changed against the frames `spacing` before and after, and
        /// the head-like places in it
        private func look(
            earlier: [UInt8], later: [UInt8], spacing: Int, first: Bool,
            window: Window, hand: CGPoint?, proposals: [CGPoint], work: Workspace
        ) -> Pass {
            let settings = finder.configuration
            let length = finder.clubLength
            let x0 = window.x0, y0 = window.y0, w = window.w, h = window.h, count = w * h
            let length32 = vDSP_Length(count)
            var pass = Pass()
            // Sizes of the head patch and of the two around it, odd, in pixels
            let smallHalf = max(3, Int((settings.headBox * length / 2).rounded()))
            let midHalf = max(smallHalf + 2, Int((0.14 * length / 2).rounded()))
            let bigHalf = max(smallHalf + 4, Int((0.32 * length / 2).rounded()))
            let smallSide = 2 * smallHalf + 1, midSide = 2 * midHalf + 1, bigSide = 2 * bigHalf + 1
            let clear = 2 * max(2, Int((0.12 * length / 2).rounded()))
            let blob = Int((0.09 * length).rounded())
            let directions = stride(from: 0.0, to: 360.0, by: 3.0).map { $0 * .pi / 180 }
            let ray = Array(stride(from: 0.10 * length, to: 0.45 * length, by: 2.0))

            load(earlier, into: work.before, window: window)
            load(later, into: work.after, window: window)
            // What is here and was not, and will not be: min(|here − before|, |here − after|)
            vDSP_vsub(work.before, 1, here, 1, work.before, 1, length32)
            vDSP_vabs(work.before, 1, work.before, 1, length32)
            vDSP_vsub(work.after, 1, here, 1, work.after, 1, length32)
            vDSP_vabs(work.after, 1, work.after, 1, length32)
            vDSP_vmin(work.before, 1, work.after, 1, work.scratch, 1, length32)
            blur(work.scratch, into: work.change, temporary: work.before, w: w, h: h)
            // 1 where it changed, 0 where not
            var floor = settings.floor, one: Float = 1, halfValue: Float = 0.5
            vDSP_vthrsc(work.change, 1, &floor, &one, work.mask, 1, length32)
            vDSP_vsmsa(work.mask, 1, &halfValue, &halfValue, work.mask, 1, length32)
            var changed: Float = 0
            vDSP_sve(work.mask, 1, &changed, length32)
            if first { pass.changedShare = Double(changed) / Double(count) }

            /// The share of the pixels around a point that changed
            func changing(around point: CGPoint) -> Double {
                let reach = max(4, Int((0.05 * length).rounded()))
                let cx = Int(Double(point.x)) - x0, cy = Int(Double(point.y)) - y0
                let xa = max(0, cx - reach), xb = min(w, cx + reach + 1), ya = max(0, cy - reach), yb = min(h, cy + reach + 1)
                guard xb > xa, yb > ya else { return 0 }
                var sum: Float = 0
                for y in ya ..< yb {
                    var row: Float = 0
                    vDSP_sve(work.mask + y * w + xa, 1, &row, vDSP_Length(xb - xa))
                    sum += row
                }
                return Double(sum) / Double((xb - xa) * (yb - ya))
            }
            pass.support = proposals.map { changing(around: $0) }
            guard changed >= 40 else { return pass }

            // How full a head-sized patch is, and how full the ring around it
            var scale: Float = 255
            vDSP_vsmul(work.mask, 1, &scale, work.scratch, 1, length32)
            vDSP_vfixru8(work.scratch, 1, work.mask8, 1, length32)
            boxMean(side: smallSide, into: work.small, work: work, w: w, h: h)
            boxMean(side: midSide, into: work.mid, work: work, w: w, h: h)
            boxMean(side: bigSide, into: work.big, work: work, w: w, h: h)
            // ring = (big·B² − mid·M²) / (B² − M²)
            let bigArea = Float(bigSide * bigSide), midArea = Float(midSide * midSide)
            var bigShare = bigArea / (bigArea - midArea), midShare = -midArea / (bigArea - midArea)
            vDSP_vsmul(work.big, 1, &bigShare, work.big, 1, length32)
            vDSP_vsma(work.mid, 1, &midShare, work.big, 1, work.big, 1, length32)
            // score = small · (1 − clip((ring − ok) / span, 0, 1))
            var slope = Float(-1 / settings.ringSpan), offset = Float(1 + settings.ringOK / settings.ringSpan)
            vDSP_vsmsa(work.big, 1, &slope, &offset, work.big, 1, length32)
            var low: Float = 0, high: Float = 1
            vDSP_vclip(work.big, 1, &low, &high, work.big, 1, length32)
            vDSP_vmul(work.small, 1, work.big, 1, work.small, 1, length32)

            var picked = 0, tries = 0
            while picked < settings.perFrame, tries < settings.perFrame * 4 {
                tries += 1
                var value: Float = 0
                var at: vDSP_Length = 0
                vDSP_maxvi(work.small, 1, &value, &at, length32)
                guard Double(value) >= settings.minDensity else { break }
                let row = Int(at) / w, column = Int(at) % w
                for y in max(0, row - clear) ..< min(h, row + clear + 1) {
                    let xa = max(0, column - clear)
                    vDSP_vclr(work.small + y * w + xa, 1, vDSP_Length(min(w, column + clear + 1) - xa))
                }
                if let hand, hypot(Double(column + x0) - Double(hand.x), Double(row + y0) - Double(hand.y)) > settings.maxReach * finder.reachLength {
                    continue
                }
                picked += 1
                if let candidate = candidate(
                    row: row, column: column, value: Double(value), spacing: spacing, hand: hand,
                    x0: x0, y0: y0, w: w, h: h, blob: blob, directions: directions, ray: ray, work: work
                ) {
                    pass.candidates.append(candidate)
                }
            }
            return pass
        }

        // MARK: Private

        private func load(_ frame: [UInt8], into target: UnsafeMutablePointer<Float>, window: Window) {
            frame.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress else { return }
                for row in 0 ..< window.h {
                    vDSP_vfltu8(base + (window.y0 + row) * width + window.x0, 1, target + row * window.w, 1, vDSP_Length(window.w))
                }
            }
        }

        private func blur(_ source: UnsafeMutablePointer<Float>, into target: UnsafeMutablePointer<Float>, temporary: UnsafeMutablePointer<Float>, w: Int, h: Int) {
            var input = vImage_Buffer(data: source, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * MemoryLayout<Float>.stride)
            var middle = vImage_Buffer(data: temporary, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * MemoryLayout<Float>.stride)
            var output = vImage_Buffer(data: target, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * MemoryLayout<Float>.stride)
            let taps = UInt32(kernel.count)
            vImageConvolve_PlanarF(&input, &middle, nil, 0, 0, kernel, 1, taps, 0, vImage_Flags(kvImageEdgeExtend))
            vImageConvolve_PlanarF(&middle, &output, nil, 0, 0, kernel, taps, 1, 0, vImage_Flags(kvImageEdgeExtend))
        }

        /// The share of `mask8` that is set in the square of `side` pixels around each pixel, 0…1
        private func boxMean(side: Int, into target: UnsafeMutablePointer<Float>, work: Workspace, w: Int, h: Int) {
            var input = vImage_Buffer(data: work.mask8, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            var output = vImage_Buffer(data: work.box8, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            vImageBoxConvolve_Planar8(&input, &output, nil, 0, 0, UInt32(side), UInt32(side), 0, vImage_Flags(kvImageBackgroundColorFill))
            vDSP_vfltu8(work.box8, 1, target, 1, vDSP_Length(w * h))
            var scale: Float = 1 / 255
            vDSP_vsmul(target, 1, &scale, target, 1, vDSP_Length(w * h))
        }

        /// The head at one picked patch: its far end, and whether a shaft leaves it on one side
        private func candidate(
            row: Int, column: Int, value: Double, spacing: Int, hand: CGPoint?,
            x0: Int, y0: Int, w: Int, h: Int, blob: Int, directions: [Double], ray: [Double], work: Workspace
        ) -> Candidate? {
            let mask = work.mask, change = work.change
            let settings = finder.configuration
            let length = finder.clubLength
            var xs: [Double] = [], ys: [Double] = [], weights: [Double] = []
            for y in max(0, row - blob) ..< min(h, row + blob + 1) {
                for x in max(0, column - blob) ..< min(w, column + blob + 1) where mask[y * w + x] > 0.5 {
                    xs.append(Double(x)); ys.append(Double(y)); weights.append(Double(change[y * w + x]))
                }
            }
            guard xs.count >= 6 else { return nil }
            let total = weights.reduce(0, +)
            guard total > 0 else { return nil }
            let mx = zip(xs, weights).reduce(0) { $0 + $1.0 * $1.1 } / total
            let my = zip(ys, weights).reduce(0) { $0 + $1.0 * $1.1 } / total

            // A shaft: one direction from the patch with change along it, and little either side
            var along: [Double] = []
            along.reserveCapacity(directions.count)
            for direction in directions {
                let dx = cos(direction), dy = sin(direction)
                var hits = 0
                for distance in ray {
                    let x = min(w - 1, max(0, Int(mx + distance * dx))), y = min(h - 1, max(0, Int(my + distance * dy)))
                    if mask[y * w + x] > 0.5 { hits += 1 }
                }
                along.append(ray.isEmpty ? 0 : Double(hits) / Double(ray.count))
            }
            guard var strongest = along.indices.max(by: { along[$0] < along[$1] }) else { return nil }
            if let hand {
                // The shaft runs to the hands: only a line that way counts. A ball in flight, a
                // leg's edge or a net cord has change beside it too, but not towards the hands.
                let toHands = atan2(Double(hand.y) - (my + Double(y0)), Double(hand.x) - (mx + Double(x0)))
                let cone = settings.shaftCone * .pi / 180
                var best = -1.0
                for index in directions.indices {
                    let off = abs(atan2(sin(directions[index] - toHands), cos(directions[index] - toHands)))
                    if off <= cone, along[index] > best { best = along[index]; strongest = index }
                }
            }
            // A head has the shaft on one side only: the middle of a shaft, or the hands, have something opposite too
            let directionCount = directions.count
            let opposite = (-4 ... 4).map { along[((strongest + directionCount / 2 + $0) % directionCount + directionCount) % directionCount] }.max() ?? 0
            let sorted = along.sorted()
            let median = (sorted[directionCount / 2 - 1] + sorted[directionCount / 2]) / 2
            let shaft = max(0, min(along[strongest] - median, along[strongest] - opposite))

            var ux = -cos(directions[strongest]), uy = -sin(directions[strongest])
            if let hand {
                let fromHand = hypot(mx + Double(x0) - Double(hand.x), my + Double(y0) - Double(hand.y))
                if fromHand < settings.nearHands * length { return nil }
                // The far end is the end furthest from the hands
                if fromHand > 0.15 * length {
                    ux = mx + Double(x0) - Double(hand.x)
                    uy = my + Double(y0) - Double(hand.y)
                }
            }
            let norm = hypot(ux, uy)
            guard norm > 0 else { return nil }
            ux /= norm; uy /= norm
            let reach = zip(xs, ys).map { ($0 - mx) * ux + ($1 - my) * uy }
            let farEnd = Self.percentile(reach, 0.98)
            var endX = 0.0, endY = 0.0, endWeight = 0.0
            for index in reach.indices where reach[index] >= farEnd - settings.tipBand * length {
                endX += xs[index] * weights[index]; endY += ys[index] * weights[index]; endWeight += weights[index]
            }
            guard endWeight > 0 else { return nil }
            var tipX = endX / endWeight, tipY = endY / endWeight
            // The detector's point is the very end, not the middle of the last few pixels
            let shift = farEnd + settings.tipOut * length - ((tipX - mx) * ux + (tipY - my) * uy)
            tipX += shift * ux; tipY += shift * uy
            return Candidate(position: CGPoint(x: tipX + Double(x0), y: tipY + Double(y0)), density: value, shaft: shaft, spacing: spacing)
        }

        private static func percentile(_ values: [Double], _ share: Double) -> Double {
            let sorted = values.sorted()
            let position = share * Double(sorted.count - 1)
            let lower = Int(position.rounded(.down)), upper = min(sorted.count - 1, lower + 1)
            return sorted[lower] + (position - Double(lower)) * (sorted[upper] - sorted[lower])
        }
    }

    // MARK: - The club's far end

    /// Whether the detector's head is on the shaft: a head-like place lies further out along the
    /// line from the hands through it (`farEndDensity`, `farEndAngle`, `farEndFurther`).
    /// Positions in the finder's pixels.
    public func isOnTheShaft(head: CGPoint, hand: CGPoint, candidates: [Candidate]) -> Bool {
        let toHead = hypot(Double(head.x - hand.x), Double(head.y - hand.y))
        guard toHead > 0 else { return false }
        let headAngle = atan2(Double(head.y - hand.y), Double(head.x - hand.x))
        return candidates.contains { candidate in
            guard candidate.density >= configuration.farEndDensity else { return false }
            let out = hypot(Double(candidate.position.x - hand.x), Double(candidate.position.y - hand.y))
            guard out - toHead >= configuration.farEndFurther * clubLength else { return false }
            var apart = abs(atan2(Double(candidate.position.y - hand.y), Double(candidate.position.x - hand.x)) - headAngle)
            if apart > .pi { apart = 2 * .pi - apart }
            return apart * 180 / .pi <= configuration.farEndAngle
        }
    }

    // MARK: - The path

    /// The path through the candidates.
    ///
    /// - Parameters:
    ///   - frames: The frames looked at (`MotionHeadStage.before` the top to 0.6 s after impact)
    ///   - candidates: What `Extractor` found on each
    ///   - heads: The detector's heads, with `support` from `Extractor` where it was measured.
    ///     Heads one frame outside `frames` are used for the path's direction at its ends.
    ///   - alternates: The detector's other proposals on a frame, the most confident first, each
    ///     with its `support` (one not measured counts as not changing)
    ///   - onTheShaft: Frames whose detector head is on the shaft (`isOnTheShaft`): never sure,
    ///     never a node of the path, and dropped
    public func track(
        frames: ClosedRange<Int>, candidates: [Int: [Candidate]], heads allHeads: [Int: Head], alternates: [Int: [Head]] = [:],
        onTheShaft: Set<Int> = []
    ) -> Path {
        var path = Path()
        let heads = allHeads.filter { !onTheShaft.contains($0.key) }
        let stays = persistence(of: candidates)
        let sure = anchors(heads)
        path.sure = sure.filter { frames.contains($0) }
        let anchored = frames.filter { sure.contains($0) }

        func nodes(at frame: Int) -> [Node] {
            var list: [Node] = []
            for (index, candidate) in (candidates[frame] ?? []).enumerated() where candidate.shaft >= configuration.minShaft {
                let stay = min(1.0, (stays[frame]?[index] ?? 0) / configuration.persistFull)
                let worth = configuration.densityWeight * candidate.density + configuration.shaftWeight * candidate.shaft
                let cost = configuration.base - (1 - stay) * worth
                if cost < configuration.base - 0.05 {
                    list.append(Node(x: Double(candidate.position.x), y: Double(candidate.position.y), cost: cost, kind: .motion))
                } else if stay >= 1.0, worth >= configuration.stillMin {
                    list.append(Node(x: Double(candidate.position.x), y: Double(candidate.position.y), cost: configuration.stillCost, kind: .still))
                }
            }
            if let head = heads[frame], head.confidence >= 0.3, head.withinReach {
                let moving = min(1.0, (head.support ?? 1.0) / (2 * configuration.minSupport))
                let cost = configuration.base - configuration.detectorWeight * head.confidence * moving
                list.append(Node(x: Double(head.position.x), y: Double(head.position.y), cost: cost, kind: .detector))
            }
            return list
        }
        func anchor(_ frame: Int) -> Node? {
            guard sure.contains(frame), let head = heads[frame] else { return nil }
            return Node(x: Double(head.position.x), y: Double(head.position.y), cost: 0, kind: .anchor)
        }
        /// The sure head nearest `frame` on one side, and how many frames away: the direction the
        /// path arrives from or leaves in
        func neighbour(of frame: Int, towards step: Int) -> (node: Node, frames: Double)? {
            for distance in 1 ... max(1, configuration.anchorGap) {
                if let node = anchor(frame + step * distance) { return (node, Double(distance)) }
            }
            return nil
        }
        func keep(_ found: [Int: Node], frame: (Int) -> Int) {
            for (local, node) in found {
                path.sightings[frame(local)] = Sighting(position: CGPoint(x: node.x, y: node.y), kind: node.kind)
            }
        }

        // Between two sure frames
        for (first, last) in zip(anchored, anchored.dropFirst()) where last - first > 1 {
            guard let start = anchor(first), let end = anchor(last) else { continue }
            var list: [[Node]] = [[start]]
            for frame in first + 1 ..< last { list.append(nodes(at: frame)) }
            list.append([end])
            keep(solve(list, before: neighbour(of: first, towards: -1), after: neighbour(of: last, towards: 1), closed: true)) { first + $0 }
        }
        // Before the first sure frame and after the last there is only one end to hold on to
        if let first = anchored.first, first > frames.lowerBound + 2, let start = anchor(first) {
            var list: [[Node]] = [[start]]
            for frame in stride(from: first - 1, through: frames.lowerBound, by: -1) { list.append(nodes(at: frame)) }
            keep(solve(list, before: neighbour(of: first, towards: 1), after: nil, closed: false)) { first - $0 }
        }
        if let last = anchored.last, last < frames.upperBound - 2, let start = anchor(last) {
            var list: [[Node]] = [[start]]
            for frame in last + 1 ... frames.upperBound { list.append(nodes(at: frame)) }
            keep(solve(list, before: neighbour(of: last, towards: -1), after: nil, closed: false)) { last + $0 }
        }

        // Where the path has the club on a frame, and how far from there it may be: nothing extra
        // where the path saw it, or passed over only a few frames; where it passed over more (the
        // club at rest at the top), anywhere between the two heads either side, which are close together
        var known: [Int: CGPoint] = [:]
        for frame in path.sure { if let head = heads[frame] { known[frame] = head.position } }
        for (frame, sighting) in path.sightings { known[frame] = sighting.position }
        let order = known.keys.sorted()
        /// `resting`: the two heads either side of a frame the path passed over, when the club is
        /// at rest between them (it has hardly moved from one to the other)
        func whereabouts(_ frame: Int) -> (place: CGPoint, slack: Double, resting: (from: CGPoint, to: CGPoint)?)? {
            if let place = known[frame] { return (place, 0, nil) }
            guard let next = order.firstIndex(where: { $0 > frame }), next > 0 else { return nil }
            let earlier = order[next - 1], later = order[next]
            guard let from = known[earlier], let to = known[later] else { return nil }
            let moved = hypot(Double(to.x - from.x), Double(to.y - from.y))
            // On a slow clip one frame passed over is a longer bridge in time, and the
            // head's arc bows out from the straight line across it by up to a quarter of its length
            let bridge = max(configuration.shortBridge, 2 * configuration.frameStep - 1)
            let short = later - earlier - 1 <= bridge
            guard short || moved <= configuration.slowDistance * clubLength else { return nil }
            let share = CGFloat(frame - earlier) / CGFloat(later - earlier)
            let place = CGPoint(x: from.x + share * (to.x - from.x), y: from.y + share * (to.y - from.y))
            let slack = short ? (later - earlier - 1 <= configuration.shortBridge ? 0 : 0.25 * moved) : moved
            return (place, slack, moved <= configuration.slowDistance * clubLength ? (from, to) : nil)
        }
        func apart(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

        // Which of the detector's proposals is the club, frame by frame
        for frame in frames where !sure.contains(frame) {
            guard let head = heads[frame], path.sightings[frame]?.kind != .detector else { continue }
            guard let club = whereabouts(frame) else { continue }
            let reach = configuration.contradicted * clubLength + club.slack
            guard apart(club.place, head.position) > reach else { continue }
            // Its most confident is somewhere else. Another of its proposals is the head when it
            // is where the path has the club: as near as its most confident would have to be,
            // with something changing under it; or, with nothing changing (a head at rest at the
            // top), right where the path rests.
            let fitting = (alternates[frame] ?? []).enumerated().filter { _, other in
                guard other.withinReach else { return false }
                return (other.support ?? 0) >= configuration.minSupport
                    ? apart(club.place, other.position) <= reach
                    : club.resting.map { Self.distance(other.position, toSegment: $0.from, $0.to) <= configuration.stillReach * clubLength } ?? false
            }
            if let nearest = fitting.min(by: { apart(club.place, $0.element.position) < apart(club.place, $1.element.position) }) {
                path.taken[frame] = nearest.offset
            } else if (head.support ?? 1.0) < configuration.minSupport || path.sightings[frame] != nil {
                // None is: a head with nothing changing under it (or on a frame where the path
                // saw the club itself) is not the club
                path.contradicted.insert(frame)
            }
        }
        // A head on the shaft is not the club, whatever the path did there
        path.contradicted.formUnion(onTheShaft.filter { frames.contains($0) && allHeads[$0] != nil })
        return path
    }

    /// How far a point is from the nearest point of the line between two others
    static func distance(_ point: CGPoint, toSegment from: CGPoint, _ to: CGPoint) -> Double {
        let along = CGPoint(x: to.x - from.x, y: to.y - from.y)
        let lengthSquared = along.x * along.x + along.y * along.y
        let share = lengthSquared > 0 ? max(0, min(1, ((point.x - from.x) * along.x + (point.y - from.y) * along.y) / lengthSquared)) : 0
        return Double(hypot(point.x - (from.x + share * along.x), point.y - (from.y + share * along.y)))
    }

    /// Frames whose detector head is sure: confident, within reach, something changing under it,
    /// and in a steady run
    func anchors(_ heads: [Int: Head]) -> Set<Int> {
        let good = heads.filter {
            $0.value.confidence >= configuration.anchorConfidence && $0.value.withinReach && ($0.value.support ?? 1.0) >= configuration.minSupport
        }.keys.sorted()
        var sure = Set<Int>()
        let run = configuration.anchorRun
        guard run >= 3, good.count >= run else { return sure }
        for start in 0 ... good.count - run {
            let members = Array(good[start ..< start + run])
            // Neighbours in time: the next frame, or a few on when the detector did not run on every one
            guard zip(members, members.dropFirst()).allSatisfy({ $1 - $0 <= max(1, configuration.anchorGap) }) else { continue }
            let points = members.compactMap { heads[$0]?.position }
            var bend = 0.0
            for index in 1 ..< points.count - 1 {
                let before = Double(members[index] - members[index - 1]), after = Double(members[index + 1] - members[index])
                let mean = (before + after) / 2
                bend = max(bend, hypot(
                    Double((points[index + 1].x - points[index].x)) / after - Double((points[index].x - points[index - 1].x)) / before,
                    Double((points[index + 1].y - points[index].y)) / after - Double((points[index].y - points[index - 1].y)) / before
                ) / mean)
            }
            if bend <= 0.1 * clubLength { members.forEach { sure.insert($0) } }
        }
        return sure
    }

    /// For each candidate, how many other frames up to 0.2 s away (at 240 a second) have one in the same place
    func persistence(of candidates: [Int: [Candidate]]) -> [Int: [Double]] {
        var result: [Int: [Double]] = [:]
        let radius = configuration.persistRadius * clubLength
        for (frame, here) in candidates where !here.isEmpty {
            var counts = [Double](repeating: 0, count: here.count)
            for other in frame - 48 ... frame + 48 where abs(other - frame) >= 6 {
                guard let there = candidates[other], !there.isEmpty else { continue }
                for (index, candidate) in here.enumerated() {
                    let near = there.contains {
                        hypot(Double($0.position.x - candidate.position.x), Double($0.position.y - candidate.position.y)) <= radius
                    }
                    if near { counts[index] += 1 }
                }
            }
            // A slow clip has a frame on one place in `frameStep`: each stands for that many
            if configuration.frameStep > 1 { counts = counts.map { $0 * Double(configuration.frameStep) } }
            result[frame] = counts
        }
        return result
    }

    // MARK: - Choosing the whole path at once

    struct Node {
        var x: Double
        var y: Double
        var cost: Double
        var kind: Kind
    }

    private struct Table {
        var rows: Int
        var columns: Int
        var cost: [Double]
        /// For each (j, k): the frame before j and its node, or -1 at the start
        var fromFrame: [Int32]
        var fromNode: [Int32]
    }

    /// The cheapest path from the one node of `list[0]`.
    ///
    /// - Parameters:
    ///   - list: Nodes frame by frame. `list[0]` holds the sure head it starts from; when `closed`
    ///     the last entry holds the sure head it must end on.
    ///   - before: The sure head just before the start and how many frames before, for the direction it leaves in
    ///   - after: The sure head just after the end and how many frames after (closed only)
    /// - Returns: The chosen node at each index strictly between the ends (and at the end, when open)
    func solve(_ list: [[Node]], before: (node: Node, frames: Double)?, after: (node: Node, frames: Double)?, closed: Bool) -> [Int: Node] {
        let last = list.count - 1
        guard last >= 1, list[0].count == 1, !closed || list[last].count == 1 else { return [:] }
        let sigma = configuration.sigmaA * clubLength
        let fastest = configuration.maxSpeed * clubLength
        let slow = configuration.slowDistance * clubLength
        let stillReach = configuration.stillReach * clubLength
        let maxSkip = configuration.movingSkip, far = configuration.restingSkip
        let frameStep = max(1, configuration.frameStep)
        let weight = configuration.accelerationWeight

        func bend(_ a: Node, _ b: Node, _ c: Node, _ first: Double, _ second: Double) -> Double {
            let mean = (first + second) / 2
            let ax = ((c.x - b.x) / second - (b.x - a.x) / first) / mean
            let ay = ((c.y - b.y) / second - (b.y - a.y) / first) / mean
            let x = hypot(ax, ay) / sigma
            return weight * (x <= 1.5 ? x * x : 3 * x - 2.25) * mean
        }

        var tables: [Int: Table] = [:]
        let stride = last + 2
        for k in 1 ... last where !list[k].isEmpty {
            for j in max(0, k - far - 1) ..< k where !list[j].isEmpty {
                let gap = k - j
                // What passing over costs is counted in the clip's own frames: on a slow clip the
                // places between two neighbouring frames are not frames anyone skipped
                let missed = (gap - 1) / frameStep, limit = maxSkip / frameStep
                let quiet = Double(min(missed, limit)) * configuration.skip + Double(max(0, missed - limit)) * configuration.slowSkipCost
                let rows = list[j].count, columns = list[k].count
                var table = Table(
                    rows: rows, columns: columns,
                    cost: [Double](repeating: .infinity, count: rows * columns),
                    fromFrame: [Int32](repeating: -1, count: rows * columns),
                    fromNode: [Int32](repeating: -1, count: rows * columns)
                )
                var any = false
                for jn in 0 ..< rows {
                    let from = list[j][jn]
                    for kn in 0 ..< columns {
                        let to = list[k][kn]
                        let whole = hypot(to.x - from.x, to.y - from.y)
                        // A long silence is only allowed where the head has hardly moved; something
                        // that is not moving is the head only if the path is already there
                        if whole / Double(gap) > fastest { continue }
                        if whole > slow, gap - 1 > maxSkip { continue }
                        if from.kind == .still || to.kind == .still, whole > stillReach { continue }
                        let step = to.cost + quiet
                        if j == 0 {
                            table.cost[jn * columns + kn] = step + (before.map { bend($0.node, from, to, $0.frames, Double(gap)) } ?? 0)
                            any = true
                            continue
                        }
                        var best = Double.infinity
                        var bestFrame: Int32 = -1, bestNode: Int32 = -1
                        for i in max(0, j - far - 1) ..< j {
                            guard let earlier = tables[i * stride + j] else { continue }
                            for node in 0 ..< earlier.rows {
                                let sofar = earlier.cost[node * earlier.columns + jn]
                                guard sofar < best else { continue }
                                let cost = sofar + bend(list[i][node], from, to, Double(j - i), Double(gap))
                                if cost < best {
                                    best = cost; bestFrame = Int32(i); bestNode = Int32(node)
                                }
                            }
                        }
                        if best.isFinite {
                            table.cost[jn * columns + kn] = best + step
                            table.fromFrame[jn * columns + kn] = bestFrame
                            table.fromNode[jn * columns + kn] = bestNode
                            any = true
                        }
                    }
                }
                if any { tables[j * stride + k] = table }
            }
        }

        // Where it ends
        var endJ = -1, endJNode = 0, endK = last, endKNode = 0
        if closed {
            var cheapest = Double.infinity
            for j in max(0, last - far - 1) ..< last {
                guard let table = tables[j * stride + last] else { continue }
                for node in 0 ..< table.rows {
                    var cost = table.cost[node * table.columns]
                    if let after { cost += bend(list[j][node], list[last][0], after.node, Double(last - j), after.frames) }
                    if cost < cheapest { cheapest = cost; endJ = j; endJNode = node }
                }
            }
            guard endJ >= 0, cheapest.isFinite else { return [:] }
        } else {
            // Wherever the path so far is cheapest: it must have paid its way
            var cheapest = -configuration.openMin * max(0.4, 1 / Double(frameStep))
            for (key, table) in tables {
                for index in table.cost.indices where table.cost[index] < cheapest {
                    cheapest = table.cost[index]
                    endJ = key / stride; endK = key % stride
                    endJNode = index / table.columns; endKNode = index % table.columns
                }
            }
            guard endJ >= 0 else { return [:] }
        }

        var chosen: [Int: Node] = [:]
        if !closed { chosen[endK] = list[endK][endKNode] }
        var j = endJ, jn = endJNode, k = endK, kn = endKNode
        while j != 0 {
            chosen[j] = list[j][jn]
            guard let table = tables[j * stride + k] else { return [:] }
            let fromFrame = Int(table.fromFrame[jn * table.columns + kn]), fromNode = Int(table.fromNode[jn * table.columns + kn])
            guard fromFrame >= 0 else { return [:] }
            k = j; kn = jn; j = fromFrame; jn = fromNode
        }
        // As many heads as the same stretch of time holds on this clip, and never fewer than two
        if !closed, chosen.count < max(2, (configuration.openMinHeads + frameStep - 1) / frameStep) { return [:] }
        return chosen
    }
}
