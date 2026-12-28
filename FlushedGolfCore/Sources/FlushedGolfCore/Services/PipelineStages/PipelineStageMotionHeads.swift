// MARK: - PipelineStageMotionHeads.swift

// FlushedGolfCore
// The club head from what moves in the picture, as a second source beside the detector.
//
// Runs once the swing is found. It reads the swing's frames again (0.4 s before the top, 0.6 s face
// on in slow motion, to 0.6 s after impact, about 1.4 s), turns them grey, and hands them to `MotionHeadFinder`. What comes
// back changes the club path's measurements in two ways:
//   - a detector head with nothing changing under it, while the path has the club somewhere else,
//     is dropped (on 15 Nov 2026: the top of a net post, from behind, for much of an iron's downswing);
//   - where the detector proposed more than one club on a frame and another than its most
//     confident is the one the path has, that one becomes the frame's club (on 17 Nov 2026: a lamp
//     ahead of the real head for twenty frames at the top, from behind);
//   - a frame the detector missed gets the head the path saw (the driver on the way down).
//
// Only on a still camera and only at slow-motion frame rates: the finder's spacings and speeds
// are in frames of a 240-a-second clip. Otherwise the stage does nothing and says why.

import Accelerate
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// What the motion stage did on one clip, for the log and the diagnostics tool
public struct MotionHeadSummary: Sendable, Codable, Equatable {
    /// Frames where the detector's head was taken as fixed
    public var sure = 0
    /// Frames the detector missed, or had wrong, where the path saw the head moving
    public var seen = 0
    /// The same, with the head at rest (the top of the backswing)
    public var still = 0
    /// Detector heads dropped: nothing changing under them and the club somewhere else
    public var rejected = 0
    /// Frames where another of the detector's proposals than its most confident is the club.
    /// Nil in results saved before more than one was kept.
    public var taken: Int?
    /// Share of the picture that changed between frames, median: a few percent on a still camera
    public var changedShare = 0.0
    public var clubLengthPixels = 0.0
    public var frames = 0
    public var seconds = 0.0
    /// Of those seconds: looking for head-like places on each frame, and choosing the path. The
    /// rest is reading the frames again and turning them grey. Nil in results saved before these
    /// were recorded.
    public var searchSeconds: Double?
    public var pathSeconds: Double?
    /// Sure detector heads found on the shaft, the club's far end further out
    /// (`MotionHeadFinder.isOnTheShaft`). Nil in results saved before 2 Dec 2026.
    public var onTheShaft: Int?
    /// Why nothing was done, when nothing was
    public var skipped: String?

    public init() {}
}

struct MotionHeadStage {
    /// One analysed frame of the clip, in display coordinates (0…1)
    struct Frame {
        var index: Int
        var timestamp: TimeInterval
        /// The wrists the pose is sure of
        var wrists: [CGPoint]
        /// The detector's own head
        var head: (position: CGPoint, confidence: Float)?
        /// The other clubs it proposed on the frame, the most confident first
        var alternates: [(position: CGPoint, confidence: Float)] = []
        /// The golfer's trunk, thighs and head as thick lines, where the pose found them
        var body: [Limb] = []
    }

    /// A part of the body as a line with a thickness, display coordinates (0…1); `radius` in frame heights
    struct Limb {
        var from: CGPoint
        var to: CGPoint
        var radius: CGFloat
    }

    /// A slow clip's frames are far enough apart for a knee or a hip to have moved its own width
    /// between two of them, and what moves is what this stage looks at: at 24 frames a second the
    /// path ran down the golfer's legs while the club was still at the top (16 Nov 2026). From 60
    /// frames a second down, a head-like place on the trunk, a thigh or the head is not looked at.
    /// Shins and feet are left in: the club passes in front of them at the ball.
    static let masksBodyFromStep = 4

    struct Output {
        /// Every head-like place found, by frame, display coordinates: for the diagnostics
        var candidates: [Int: [MotionCandidateFrame.Candidate]] = [:]
        /// Heads the path saw, display coordinates
        var sightings: [Int: (position: CGPoint, kind: MotionHeadFinder.Kind)] = [:]
        /// Frames whose detector head is not the club
        var rejected: Set<Int> = []
        /// Frames where another of the detector's proposals is the club: which one, by its place
        /// in the frame's `alternates`. None of them is in `rejected`.
        var taken: [Int: Int] = [:]
        /// Frames whose detector head the path holds: it is sure of it, runs through it, or took
        /// it from the detector's other proposals (`MotionHeadFinder.Path.held`)
        var held: Set<Int> = []
        /// What was changing under each of a frame's proposals, its most confident first (share
        /// of the pixels around it), on the frames that have more than one: for the diagnostics
        var support: [Int: [Double]] = [:]
        /// When each frame of the stretch was, by frame number: the path's heads can fall on frames
        /// the models were not run on
        var times: [Int: TimeInterval] = [:]
        var summary = MotionHeadSummary()
    }

    /// Slowest clip it is tried on. Until 16 Nov 2026 this was 200: the finder's settings were
    /// counts of 240-a-second frames. They are now stretches of time (`Configuration.frameStep`),
    /// checked on the two-camera cut-outs with frames dropped down to 24 a second.
    static let minFrameRate = 20.0
    /// More of the picture changing than this, frame to frame, and the camera is not still
    static let maxChangedShare = 0.12
    static let before: TimeInterval = 0.4
    /// Face on it starts earlier: with the club level the detector marks a driver's shaft for its
    /// head, against the trees, and until 25 Dec 2026 those marks came before the stage began (two
    /// of three drivers of 17 Nov, up to a quarter of a club's length down the shaft for 0.1 to
    /// 0.2 s). Looked at on the 12 face-on range swings' frames: 0.6 s mends both and leaves none
    /// worse; 0.7 and 0.9 s mend no more. Not from behind: there the head passes in front of the
    /// golfer at that moment and his arm and shoulder, which move with it, were taken for it.
    static let beforeFaceOn: TimeInterval = 0.6
    /// Only in slow motion: with the same clips at 60 and 30 frames a second the earlier start put
    /// both drivers' path up to a club's length off halfway back (25 Dec 2026; 120 and 240 were
    /// looked at and are right).
    static let earlierFrom = 100.0
    /// How long before the top it starts; a view not known starts as from behind
    static func before(_ view: DetectedCameraView, frameRate: Double) -> TimeInterval {
        view == .faceOn && frameRate >= earlierFrom ? beforeFaceOn : before
    }
    static let after: TimeInterval = 0.6
    /// The finder works on the picture shrunk until the club is this many pixels long (never
    /// enlarged). Its cost goes with the number of pixels: at full size a far golfer's swing
    /// (club 250–300 px, search window most of the picture) took 4–5 s on a Mac and a near one's,
    /// then at half size, 1–2 s. At one working size they cost the same.
    static let workingClubLength = 180.0

    var configuration = MotionHeadFinder.Configuration()

    /// The search reaches no further than this many address lengths, however long the club read on
    /// the way back (1.4 to 1.7 when the detector was on a net post)
    static let reachCap: CGFloat = 1.6

    /// - Parameters:
    ///   - frames: Every analysed frame, in order
    ///   - clubLength: The club's length in the picture as it reads at address, frame heights (display)
    ///   - longestReach: The longest it read from the hands on the way back, frame heights; nil
    ///     when not measured
    ///   - before: How long before the top the stretch looked at starts, seconds
    func run(
        source: any FrameSource,
        frames: [Frame],
        swing: SwingFinder.Swing,
        clubLength: CGFloat,
        longestReach: CGFloat? = nil,
        before: TimeInterval,
        frameRate: Double,
        displayOrientation: VideoOrientation
    ) async throws -> Output {
        let started = CFAbsoluteTimeGetCurrent()
        var output = Output()
        func skip(_ reason: String) -> Output {
            output.summary.skipped = reason
            output.summary.seconds = CFAbsoluteTimeGetCurrent() - started
            return output
        }
        guard frameRate >= Self.minFrameRate else { return skip("frame rate \(Int(frameRate)) is below \(Int(Self.minFrameRate))") }
        guard clubLength > 0 else { return skip("club length not measured") }
        // This clip's settings: spacings in its own frames, everything else on a 240ths timeline
        let configuration = MotionHeadFinder.Configuration.forFrameRate(frameRate, from: configuration)
        let step = configuration.frameStep

        // The stretch looked at, as a run of consecutive frame numbers
        let wantedFrames = frames.filter { $0.timestamp >= swing.top.time - before && $0.timestamp <= swing.impact.time + Self.after }
        guard let first = wantedFrames.first, let last = wantedFrames.last, last.index > first.index else { return skip("no frames around the swing") }
        let wanted = first.index ... last.index
        // The models need not have run on every frame, but often enough to say where the hands are
        // and to give the path sure heads to hold on to
        let widest = zip(wantedFrames, wantedFrames.dropFirst()).map { $1.index - $0.index }.max() ?? 0
        // (every 8th frame at 240 a second; every frame from 30 a second down)
        guard widest * step <= max(8, step) else { return skip("the swing was analysed on too few frames (\(widest) apart)") }
        let byIndex = Dictionary(frames.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        let maxSpacing = configuration.spacings.max() ?? 0
        let period = 1.0 / frameRate
        let range = CMTimeRange(
            start: CMTime(seconds: max(0, first.timestamp - Double(maxSpacing + 2) * period), preferredTimescale: 600_000),
            end: CMTime(seconds: last.timestamp + Double(maxSpacing + 2) * period, preferredTimescale: 600_000)
        )

        var extractor: MotionHeadFinder.Extractor?
        var finder: MotionHeadFinder?
        var geometry: Geometry?
        var hands: [Int: CGPoint] = [:] // pixels of the cut-out
        var offset: Int? // frame number of a read frame = its place in the read + offset
        var times: [TimeInterval] = []
        var candidates: [Int: [MotionHeadFinder.Candidate]] = [:]
        var support: [Int: Double] = [:]
        var otherSupport: [Int: [Double]] = [:]
        var changed: [Double] = []
        var next = 0 // the next read frame to look at

        // The body on a frame, in the finder's pixels: its own, or the nearest analysed frame's
        let withBody = frames.filter { !$0.body.isEmpty }
        func limbs(_ index: Int, _ geometry: Geometry) -> [(from: CGPoint, to: CGPoint, radius: Double)]? {
            guard let nearest = withBody.min(by: { abs($0.index - index) < abs($1.index - index) }), abs(nearest.index - index) <= 2 else { return nil }
            return nearest.body.map { limb in
                (geometry.pixel(limb.from), geometry.pixel(limb.to), Double(limb.radius) * Double(geometry.displayHeight) / Double(geometry.scale))
            }
        }

        var searching = 0.0
        func look(upTo arrived: Int, finished: Bool) {
            guard let extractor, let geometry, let offset else { return }
            let began = CFAbsoluteTimeGetCurrent()
            defer { searching += CFAbsoluteTimeGetCurrent() - began }
            while next <= arrived, finished || next + maxSpacing <= arrived {
                let index = next + offset
                if wanted.contains(index) {
                    let detector = byIndex[index]?.head.map { geometry.pixel($0.position) }
                    let others = byIndex[index]?.alternates.map { geometry.pixel($0.position) } ?? []
                    if let findings = extractor.findings(at: next, hand: hands[index], detector: detector, others: others) {
                        var found = findings.candidates
                        if step >= Self.masksBodyFromStep, let parts = limbs(index, geometry) {
                            found.removeAll { candidate in parts.contains { Self.distance(candidate.position, toSegment: $0.from, $0.to) <= $0.radius } }
                        }
                        candidates[index] = found
                        if let share = findings.support { support[index] = share }
                        if !findings.otherSupport.isEmpty { otherSupport[index] = findings.otherSupport }
                        if let share = findings.changedShare { changed.append(share) }
                    }
                }
                extractor.remove(at: next - maxSpacing)
                next += 1
            }
        }

        let stream = try await source.frames(in: range)
        var place = -1
        for try await frame in stream {
            if Task.isCancelled { break }
            place += 1
            times.append(frame.seconds)
            if geometry == nil {
                // The first picture says how big the picture is: now the cut-out can be chosen
                let size = (width: CVPixelBufferGetWidth(frame.pixelBuffer), height: CVPixelBufferGetHeight(frame.pixelBuffer))
                var made = Geometry(bufferWidth: size.width, bufferHeight: size.height, orientation: displayOrientation)
                let length = Double(clubLength) * Double(made.displayHeight)
                let reach = Double(min(max(clubLength, longestReach ?? clubLength), Self.reachCap * clubLength)) * Double(made.displayHeight)
                let known = wantedFrames.compactMap { frame -> (Int, CGPoint)? in
                    guard !frame.wrists.isEmpty else { return nil }
                    let middle = CGPoint(
                        x: frame.wrists.map(\.x).reduce(0, +) / CGFloat(frame.wrists.count),
                        y: frame.wrists.map(\.y).reduce(0, +) / CGFloat(frame.wrists.count)
                    )
                    return (frame.index, made.bufferPixel(middle))
                }
                guard !known.isEmpty else { return skip("no wrists found around the swing") }
                let pad = configuration.maxReach * reach + 12
                let x0 = max(0, Int((known.map(\.1.x).min() ?? 0) - pad)), y0 = max(0, Int((known.map(\.1.y).min() ?? 0) - pad))
                let x1 = min(size.width, Int((known.map(\.1.x).max() ?? 0) + pad)), y1 = min(size.height, Int((known.map(\.1.y).max() ?? 0) + pad))
                guard x1 - x0 >= 32, y1 - y0 >= 32 else { return skip("the golfer is not in the picture") }
                made.crop = (x0, y0, x1 - x0, y1 - y0)
                let shrink = max(1, length / Self.workingClubLength)
                made.small = (max(16, Int(Double(x1 - x0) / shrink)), max(16, Int(Double(y1 - y0) / shrink)))
                geometry = made
                let made2 = MotionHeadFinder(
                    clubLength: length / Double(made.scale), reachLength: reach / Double(made.scale), configuration: configuration
                )
                finder = made2
                extractor = MotionHeadFinder.Extractor(width: made.small.width, height: made.small.height, finder: made2)
                output.summary.clubLengthPixels = length
                // Hands on every frame: the pose's, or a straight line across up to 24 frames without
                for (index, point) in known { hands[index] = made.cropPixel(fromBuffer: point) }
                for (earlier, later) in zip(known, known.dropFirst()) where later.0 - earlier.0 > 1 && later.0 - earlier.0 <= max(1, 24 / step) {
                    for index in earlier.0 + 1 ..< later.0 {
                        let share = CGFloat(index - earlier.0) / CGFloat(later.0 - earlier.0)
                        let between = CGPoint(x: earlier.1.x + share * (later.1.x - earlier.1.x), y: earlier.1.y + share * (later.1.y - earlier.1.y))
                        hands[index] = made.cropPixel(fromBuffer: between)
                    }
                }
            }
            guard let extractor, let geometry else { continue }
            guard let gray = Self.gray(frame.pixelBuffer, crop: geometry.crop, size: geometry.small) else {
                return skip("the picture's format is not one the motion stage reads")
            }
            extractor.add(gray, at: place)
            // Which analysed frame this is: by its time
            // (the nearest one: two frames a few milliseconds apart must not both claim the first)
            if let match = wantedFrames.min(by: { abs($0.timestamp - frame.seconds) < abs($1.timestamp - frame.seconds) }),
               abs(match.timestamp - frame.seconds) < 0.4 * period {
                if let offset {
                    guard match.index == place + offset else {
                        return skip("the frames read a second time do not line up with the first (frame \(match.index) at \(String(format: "%.4f", match.timestamp)) s came as number \(place + offset) at \(String(format: "%.4f", frame.seconds)) s)")
                    }
                } else {
                    offset = match.index - place
                }
            }
            look(upTo: place, finished: false)
            // As in the main pass: let this frame's picture go before the next
            await Task.yield()
        }
        look(upTo: place, finished: true)
        guard let finder, let geometry, offset != nil else { return skip("the swing's frames could not be read again") }

        output.summary.frames = candidates.count
        let sortedChanged = changed.sorted()
        output.summary.changedShare = sortedChanged.isEmpty ? 0 : sortedChanged[sortedChanged.count / 2]
        guard output.summary.changedShare <= Self.maxChangedShare else {
            return skip("the camera is moving (\(Int(output.summary.changedShare * 100))% of the picture changes between frames)")
        }

        // The detector's heads, with whether a club could be there and whether anything moves under them
        var heads: [Int: MotionHeadFinder.Head] = [:]
        if let offset { for (place, time) in times.enumerated() { output.times[place + offset] = time } }
        // The path works in 240ths of a second: this clip's frame n is place n × step there
        let around = max(1, configuration.anchorGap / step)
        for index in wanted.lowerBound - around ... wanted.upperBound + around {
            guard let frame = byIndex[index], let head = frame.head else { continue }
            let position = geometry.pixel(head.position)
            var within = false
            if !frame.wrists.isEmpty {
                let middle = geometry.pixel(CGPoint(
                    x: frame.wrists.map(\.x).reduce(0, +) / CGFloat(frame.wrists.count),
                    y: frame.wrists.map(\.y).reduce(0, +) / CGFloat(frame.wrists.count)
                ))
                within = hypot(Double(position.x - middle.x), Double(position.y - middle.y)) <= 1.2 * finder.reachLength
            }
            heads[index * step] = MotionHeadFinder.Head(
                position: position, confidence: Double(head.confidence), withinReach: within,
                support: wanted.contains(index) ? (support[index] ?? 0) : nil
            )
        }
        // Its other proposals on the frames looked at, judged the same way
        let proposed = Self.otherProposals(
            on: wanted.compactMap { byIndex[$0] }, geometry: geometry, reachLength: finder.reachLength, support: support, otherSupport: otherSupport
        )
        let others = Dictionary(uniqueKeysWithValues: proposed.heads.map { ($0.key * step, $0.value) })
        output.support = proposed.support
        // The detector's sure heads that are on the shaft: the club's far end is further out (2 Dec 2026).
        // From takeaway to impact only, where it was measured and judged on frames: after impact,
        // from behind, the head goes behind the golfer and neither mark is on it.
        var onTheShaft = Set<Int>()
        for index in wanted where (byIndex[index]?.timestamp ?? .infinity) <= swing.impact.time {
            guard let head = heads[index * step], head.confidence >= configuration.anchorConfidence,
                  let hand = hands[index], let found = candidates[index]
            else { continue }
            if finder.isOnTheShaft(head: head.position, hand: hand, candidates: found) { onTheShaft.insert(index * step) }
        }
        output.summary.onTheShaft = onTheShaft.count
        let pathBegan = CFAbsoluteTimeGetCurrent()
        let path = finder.track(
            frames: wanted.lowerBound * step ... wanted.upperBound * step,
            candidates: Dictionary(uniqueKeysWithValues: candidates.map { ($0.key * step, $0.value) }), heads: heads, alternates: others,
            onTheShaft: onTheShaft
        )
        output.summary.pathSeconds = CFAbsoluteTimeGetCurrent() - pathBegan
        output.summary.searchSeconds = searching
        for (place, sighting) in path.sightings where (sighting.kind == .motion || sighting.kind == .still) && place % step == 0 {
            output.sightings[place / step] = (geometry.display(sighting.position), sighting.kind)
        }
        output.rejected = Set(path.contradicted.filter { $0 % step == 0 }.map { $0 / step })
        output.taken = Dictionary(uniqueKeysWithValues: path.taken.filter { $0.key.isMultiple(of: step) }.map { ($0.key / step, $0.value) })
        output.summary.taken = output.taken.count
        output.held = Set(path.held.filter { $0.isMultiple(of: step) }.map { $0 / step })
        for (index, found) in candidates {
            output.candidates[index] = found.map { .init(position: geometry.display($0.position), density: $0.density, shaft: $0.shaft) }
        }
        output.summary.sure = path.sure.count
        output.summary.seen = output.sightings.values.filter { $0.kind == .motion }.count
        output.summary.still = output.sightings.values.filter { $0.kind == .still }.count
        output.summary.rejected = path.contradicted.count
        output.summary.seconds = CFAbsoluteTimeGetCurrent() - started
        return output
    }

    /// The detector's other proposals on each frame that has them, as the finder takes them (in
    /// its pixels, with whether the hands can reach them and what is changing under them), and
    /// what was changing under each of the frame's proposals, its most confident first
    private static func otherProposals(
        on frames: [Frame], geometry: Geometry, reachLength: Double, support: [Int: Double], otherSupport: [Int: [Double]]
    ) -> (heads: [Int: [MotionHeadFinder.Head]], support: [Int: [Double]]) {
        var heads: [Int: [MotionHeadFinder.Head]] = [:]
        var changing: [Int: [Double]] = [:]
        for frame in frames where frame.head != nil && !frame.alternates.isEmpty {
            let middle = frame.wrists.isEmpty ? nil : geometry.pixel(CGPoint(
                x: frame.wrists.map(\.x).reduce(0, +) / CGFloat(frame.wrists.count),
                y: frame.wrists.map(\.y).reduce(0, +) / CGFloat(frame.wrists.count)
            ))
            let measured = otherSupport[frame.index] ?? []
            let under = frame.alternates.indices.map { measured.indices.contains($0) ? measured[$0] : 0 }
            heads[frame.index] = frame.alternates.enumerated().map { order, other in
                let position = geometry.pixel(other.position)
                let within = middle.map { hypot(Double(position.x - $0.x), Double(position.y - $0.y)) <= 1.2 * reachLength } ?? false
                return MotionHeadFinder.Head(position: position, confidence: Double(other.confidence), withinReach: within, support: under[order])
            }
            changing[frame.index] = [support[frame.index] ?? 0] + under
        }
        return (heads, changing)
    }

    /// How far a point is from the nearest point of a line between two others
    static func distance(_ point: CGPoint, toSegment from: CGPoint, _ to: CGPoint) -> Double {
        MotionHeadFinder.distance(point, toSegment: from, to)
    }

    // MARK: - Where things are

    /// Display coordinates (0…1, the way the video is shown) to pixels of the stored picture and of
    /// the cut-out the finder works on, and back
    struct Geometry {
        var bufferWidth: Int
        var bufferHeight: Int
        var orientation: VideoOrientation
        /// x, y, width, height of the cut-out in the stored picture
        var crop: (x: Int, y: Int, width: Int, height: Int) = (0, 0, 0, 0)
        /// The size the finder works on the cut-out at: the cut-out's own, or smaller
        var small: (width: Int, height: Int) = (0, 0)
        /// How many pixels of the cut-out one working pixel covers
        var scale: CGFloat { small.width > 0 ? CGFloat(crop.width) / CGFloat(small.width) : 1 }
        private var scaleY: CGFloat { small.height > 0 ? CGFloat(crop.height) / CGFloat(small.height) : 1 }

        /// The shown picture's height in pixels: lengths in frame heights are measured against it
        var displayHeight: Int {
            switch orientation {
            case .landscapeLeft, .landscapeRight: bufferWidth
            case .portrait, .portraitUpsideDown: bufferHeight
            }
        }

        func bufferPixel(_ display: CGPoint) -> CGPoint {
            let stored = orientation.inverseTransformPoint(display)
            return CGPoint(x: stored.x * CGFloat(bufferWidth), y: stored.y * CGFloat(bufferHeight))
        }

        func cropPixel(fromBuffer point: CGPoint) -> CGPoint {
            CGPoint(x: (point.x - CGFloat(crop.x)) / scale, y: (point.y - CGFloat(crop.y)) / scaleY)
        }

        /// Display coordinates to pixels of the cut-out
        func pixel(_ display: CGPoint) -> CGPoint {
            cropPixel(fromBuffer: bufferPixel(display))
        }

        /// Pixels of the cut-out to display coordinates
        func display(_ pixel: CGPoint) -> CGPoint {
            orientation.transformPoint(CGPoint(
                x: (pixel.x * scale + CGFloat(crop.x)) / CGFloat(bufferWidth),
                y: (pixel.y * scaleY + CGFloat(crop.y)) / CGFloat(bufferHeight)
            ))
        }
    }

    // MARK: - Grey

    /// The cut-out as grey levels, row by row, shrunk to `size` when that is smaller. BGRA and
    /// the two-plane 4:2:0 formats; nil for others.
    static func gray(_ buffer: CVPixelBuffer, crop: (x: Int, y: Int, width: Int, height: Int), size: (width: Int, height: Int)? = nil) -> [UInt8]? {
        guard var full = fullSizeGray(buffer, crop: crop) else { return nil }
        guard let size, size.width != crop.width || size.height != crop.height else { return full }
        var small = [UInt8](repeating: 0, count: size.width * size.height)
        let failed = full.withUnsafeMutableBytes { source -> Bool in
            small.withUnsafeMutableBytes { target -> Bool in
                var input = vImage_Buffer(data: source.baseAddress, height: vImagePixelCount(crop.height), width: vImagePixelCount(crop.width), rowBytes: crop.width)
                var output = vImage_Buffer(
                    data: target.baseAddress, height: vImagePixelCount(size.height), width: vImagePixelCount(size.width), rowBytes: size.width
                )
                return vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageHighQualityResampling)) != kvImageNoError
            }
        }
        return failed ? nil : small
    }

    /// Video-range luma (16…235) to full range (0…255)
    private static let fullRange: [UInt8] = (0 ..< 256).map { UInt8(max(0, min(255, (Double($0) - 16) * 255 / 219)).rounded()) }

    private static func fullSizeGray(_ buffer: CVPixelBuffer, crop: (x: Int, y: Int, width: Int, height: Int)) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var out = [UInt8](repeating: 0, count: crop.width * crop.height)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_32BGRA:
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            var source = vImage_Buffer(
                data: base + crop.y * rowBytes + crop.x * 4,
                height: vImagePixelCount(crop.height), width: vImagePixelCount(crop.width), rowBytes: rowBytes
            )
            // Rec. 709 luma from B, G, R, A in memory order, in 256ths
            let weights: [Int16] = [18, 184, 54, 0]
            let failed = out.withUnsafeMutableBytes { target -> Bool in
                var destination = vImage_Buffer(
                    data: target.baseAddress, height: vImagePixelCount(crop.height), width: vImagePixelCount(crop.width), rowBytes: crop.width
                )
                return vImageMatrixMultiply_ARGB8888ToPlanar8(&source, &destination, weights, 256, nil, 0, vImage_Flags(kvImageNoFlags)) != kvImageNoError
            }
            return failed ? nil : out
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
            let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let videoRange = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            var failed = false
            out.withUnsafeMutableBytes { target in
                guard let start = target.baseAddress else { return }
                if videoRange {
                    // Luma from 16 to 235 stretched to 0 to 255, so a change counts the same as
                    // it does in a picture that came as BGRA
                    var source = vImage_Buffer(
                        data: UnsafeMutableRawPointer(mutating: base + crop.y * rowBytes + crop.x),
                        height: vImagePixelCount(crop.height), width: vImagePixelCount(crop.width), rowBytes: rowBytes
                    )
                    var destination = vImage_Buffer(data: start, height: vImagePixelCount(crop.height), width: vImagePixelCount(crop.width), rowBytes: crop.width)
                    failed = vImageTableLookUp_Planar8(&source, &destination, Self.fullRange, vImage_Flags(kvImageNoFlags)) != kvImageNoError
                } else {
                    for row in 0 ..< crop.height {
                        memcpy(start + row * crop.width, base + (crop.y + row) * rowBytes + crop.x, crop.width)
                    }
                }
            }
            return failed ? nil : out
        default:
            return nil
        }
    }
}
