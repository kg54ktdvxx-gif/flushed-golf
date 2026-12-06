// MARK: - StrobeCompositor.swift

// FlushedGolf - The multi-exposure picture: real club heads from many frames on one frame of the swing
//
// Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md, option A. Each copy is cut from its own frame where
// that frame differs from the background frame, with a soft band rather than a hard threshold (after
// chrono-photo, MIT: a blurred head is part see-through, and a hard edge cuts it badly), inside a
// round window on the head so the shaft fades out, and with the golfer taken out by Apple's person
// mask (the prototype brought bits of arm along). Later copies go on top; earlier ones are fainter.
// Each step is drawn before the next, so only one frame is held at a time.

import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision

public enum StrobeCompositor {
    public struct Style: Equatable, Sendable {
        /// The first backswing copy's opacity; the backswing rises to `backswingOpacity`, and the
        /// downswing from there to fully opaque at its last copy
        public var oldestOpacity: Double = 0.35
        public var backswingOpacity: Double = 0.6
        /// For judging the masks: each cut-out, with its source crop and the masks that made it, is
        /// written here as a picture. Nil in the app.
        public var debugDirectory: URL?
        /// A stand-in head across a hidden stretch: fainter, so it reads as filled in
        public var stampOpacity: Double = 0.75
        /// The colour difference from the background, in the mean of the three channels (0...1),
        /// below which a pixel is background and above which it is the club; between, it is partly
        /// both
        public var lowDifference: Double = 0.06
        public var highDifference: Double = 0.18
        /// Where the round window starts to fade, as a share of the crop's half side
        public var windowSolid: Double = 0.55
        /// Take the golfer out of each copy (Vision's person mask)
        public var removesGolfer = true
        /// Cut the shaft off each head, on the side towards the grip: from `shaftCutStart` to
        /// `shaftCutEnd` of the crop's half side from the mark it fades out
        public var cutsShaft = true
        /// How far each cut-out's edge is pulled in, pixels
        public var edgePull: Double = 2
        /// A shadow on the ground is left out of the cut-out (`shadow`; 6 Dec 2026): the share of
        /// the background's light a shadow keeps, and how alike its colours' shares are
        public var removesShadows = true
        public var shadowDarkest: Double = 0.25
        public var shadowLightest: Double = 0.85
        public var shadowSameColour: Double = 0.15
        /// A head the detector was less sure of than this is replaced by a stand-in
        public var leastConfidence: Double = 0.72
        public var shaftCutStart: Double = 0.15
        public var shaftCutEnd: Double = 0.45
        /// The middle of each head kept whatever the person mask says, as a share of the crop's half
        /// side
        public var headCore: Double = 0.3
        /// A copy is left out when, round its mark, more than this share is the golfer's body: the
        /// head over the legs, or a mark on the cap (2 Dec 2026: these made the smudges over the
        /// body; every clean head measured 0)
        public var mostBodyAtHead: Double = 0.3
        /// ... when less than this share of its crop is kept (no clear head there)
        public var leastHeadCover: Double = 0
        /// ... or when more than this share of what is kept lies outside the crop's middle (a
        /// streak or a smudge, not a compact head)
        public var mostSpread: Double = 1
        /// What each head is cut out against. `.nearbyFrame`: a frame close in time where the head
        /// was elsewhere, so only the club differs and a copy can lie over the golfer at the finish,
        /// as in the owner's reference. `.background`: the background frame itself, which also
        /// takes in whatever differs there (the golfer's body), so copies are kept off the golfer.
        public var cutAgainst: CutAgainst = .nearbyFrame
        /// How far the head must be in the nearby frame, in club lengths
        public var nearbyDistance: Double = 0.8

        public init() {}

        /// What the app's Strobe Effect uses: every head at full strength (2 Dec 2026)
        public static var review: Style {
            var style = Style()
            style.oldestOpacity = 1
            style.backswingOpacity = 1
            return style
        }
    }

    public enum CutAgainst: String, Equatable, Sendable {
        case nearbyFrame, background
    }

    public enum Failure: Error, Equatable {
        case noFrame(TimeInterval)
        case render
    }

    /// The club head on every analysed frame of an analysis, for `StrobePlan.make`, with whether
    /// it was over the golfer (`StrobeBody`, from that frame's pose or the nearest within two frames)
    /// - Parameter aspect: the picture's width over its height, as shown
    public static func marks(from result: SwingAnalysisResult, aspect: CGFloat) -> [StrobePlan.Mark] {
        let posed = result.frames.values.filter { $0.pose != nil }.sorted { $0.frameIndex < $1.frameIndex }
        func pose(near index: Int) -> FrameKeypoints? {
            if let own = result.frames[index]?.pose { return own }
            return posed.min(by: { abs($0.frameIndex - index) < abs($1.frameIndex - index) })
                .flatMap { abs($0.frameIndex - index) <= 2 ? $0.pose : nil }
        }
        return result.frames.values.compactMap { frame in
            guard let club = frame.club, let head = club.clubHead else { return nil }
            let grip = club.grip.flatMap { $0.confidence >= 0.3 ? $0.center : nil }
            let onBody = pose(near: frame.frameIndex).flatMap { StrobeBody.covers(head.center, pose: $0, aspect: aspect) }
            return StrobePlan.Mark(
                time: frame.timestamp, head: head.center, isSeen: club.source.isSeen, grip: grip,
                confidence: Double(head.confidence), onBody: onBody
            )
        }
    }

    /// One club-head copy ready to draw: the head alone on a clear ground, with when it appears and
    /// where it goes. The still picture draws them all on one frame; a video draws, on each frame,
    /// those whose moment has passed (the owner's example of 2 Dec 2026: heads added as the club
    /// passes and kept to the end).
    public struct Sprite: @unchecked Sendable {
        public let time: TimeInterval
        /// Where it goes, in the upright picture's pixels, origin at the top left
        public let frame: CGRect
        /// The head on a clear ground, premultiplied, already at its opacity
        public let image: CGImage
        public let part: StrobePlan.Part
        public let isStandIn: Bool
    }

    /// The sprites in the order they are drawn: the backswing, then the stand-ins, then the
    /// downswing on top; and the picture's size
    public static func sprites(video: URL, plan: StrobePlan, style: Style = Style()) async throws -> (sprites: [Sprite], size: CGSize) {
        let asset = AVURLAsset(url: video)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let duration = try await asset.load(.duration).seconds

        func frame(at time: TimeInterval) async throws -> CGImage {
            let clamped = min(max(0, time), max(0, duration - 0.01))
            do {
                return try await generator.image(at: CMTime(seconds: clamped, preferredTimescale: 600)).image
            } catch {
                throw Failure.noFrame(time)
            }
        }

        let context = CIContext(options: [.cacheIntermediates: false])
        let background = try await frame(at: plan.backgroundTime)
        let width = CGFloat(background.width), height = CGFloat(background.height)
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let backgroundImage = CIImage(cgImage: background)
        let keepBackground = style.removesGolfer ? notPerson(in: background) : nil
        let half = CGFloat(plan.cropHalfHeight) * height
        // Core Image's origin is at the bottom left; the plan's at the top left
        func pixel(_ head: CGPoint) -> CGPoint { CGPoint(x: head.x * width, y: (1 - head.y) * height) }

        /// A copy's head and its mask (white keeps it), cropped round the head; drawn once each
        var cutOuts: [TimeInterval: (image: CIImage, mask: CIImage)] = [:]
        func cutOut(_ copy: StrobePlan.Copy) async throws -> (image: CIImage, mask: CIImage)? {
            if let done = cutOuts[copy.time] { return done }
            let center = pixel(copy.head)
            let crop = CGRect(x: center.x - half, y: center.y - half, width: 2 * half, height: 2 * half).intersection(whole)
            guard !crop.isEmpty else { return nil }
            let source = try await frame(at: copy.time)
            let sourceImage = CIImage(cgImage: source)
            let plate: CIImage
            let againstBackground: Bool
            if style.cutAgainst == .nearbyFrame, let other = nearby(copy, in: plan, distance: style.nearbyDistance) {
                plate = CIImage(cgImage: try await frame(at: other.time))
                againstBackground = false
            } else {
                plate = backgroundImage
                againstBackground = true
            }
            let differenceMask = difference(sourceImage, plate, low: style.lowDifference, high: style.highDifference)
            var mask = multiply(differenceMask, window(center: center, half: half, solid: style.windowSolid))
            // Only by the ground: against an overcast or pale sky a grey head is darker by the same
            // share in every colour too, and was taken for a shadow (the owner's 2 Dec and 28 Nov
            // swings, 6 Dec 2026)
            if style.removesShadows, copy.head.y > plan.handsHeight {
                let shade = shadow(
                    sourceImage, on: plate, darkest: style.shadowDarkest, lightest: style.shadowLightest, sameColour: style.shadowSameColour
                )
                mask = multiply(mask, shade.applyingFilter("CIColorInvert"))
            }
            // The head alone: the shaft, on the side towards the grip, is cut off. A head blurred
            // across the trees came out as the shaft smeared into bands, and stacked frame on frame
            // they made a fan over the golfer's back (the driver swing of 25 Nov, 2 Dec 2026).
            if style.cutsShaft, let grip = copy.grip {
                let towards = pixel(grip)
                let length = hypot(towards.x - center.x, towards.y - center.y)
                if length > 1 {
                    let unit = CGPoint(x: (towards.x - center.x) / length, y: (towards.y - center.y) / length)
                    let start = half * CGFloat(style.shaftCutStart), end = half * CGFloat(style.shaftCutEnd)
                    let cut = CIFilter(name: "CILinearGradient", parameters: [
                        "inputPoint0": CIVector(x: center.x + unit.x * start, y: center.y + unit.y * start),
                        "inputPoint1": CIVector(x: center.x + unit.x * end, y: center.y + unit.y * end),
                        "inputColor0": CIColor.white,
                        "inputColor1": CIColor.black,
                    ])?.outputImage
                    if let cut { mask = multiply(mask, cut) }
                }
            }
            // The golfer out, but never the middle of the head: Vision counts a club against the
            // legs as part of the person (seen 2 Dec 2026), and arms are never at the head's middle
            let person = style.removesGolfer ? notPerson(in: source) : nil
            let keepSource = person.map {
                $0.applyingFilter("CIMaximumCompositing", parameters: [
                    kCIInputBackgroundImageKey: window(center: center, half: half * CGFloat(style.headCore), solid: 0.6),
                ])
            }
            if let keepSource { mask = multiply(mask, keepSource) }
            if againstBackground, style.removesGolfer, let keepBackground { mask = multiply(mask, keepBackground) }

            // Is it a clean head? (2 Dec 2026: the smudges over the arms came from heads over the
            // body, and blurred heads that came out as streaks.) Measured round the mark and over
            // the whole crop.
            // The tracked mark is not the head's middle (Docs/AUDIT_2026-11-22.md), so "round the
            // mark" is a wide middle, and the body is judged on a smaller one
            let middle = CGRect(x: center.x - half * 0.65, y: center.y - half * 0.65, width: half * 1.3, height: half * 1.3).intersection(crop)
            let spot = CGRect(x: center.x - half * 0.3, y: center.y - half * 0.3, width: half * 0.6, height: half * 0.6).intersection(crop)
            let total = average(mask, in: crop, context: context) * Double(crop.width * crop.height)
            let inMiddle = average(mask, in: middle, context: context) * Double(middle.width * middle.height)
            let headCover = total / Double(crop.width * crop.height)
            let spread = total > 0 ? max(0, 1 - inMiddle / total) : 1
            let bodyAtHead = person.map { 1 - average($0, in: spot, context: context) } ?? 0
            // Over the golfer: from the tracked body where it was measured, Vision's outline only
            // where it wasn't (that outline holds the club too: 6 Dec 2026, `StrobeBody`)
            let overBody = copy.onBody ?? (bodyAtHead > style.mostBodyAtHead)
            let clean = !overBody && headCover >= style.leastHeadCover && spread <= style.mostSpread

            if let directory = style.debugDirectory {
                // Source crop | plate crop | difference | person kept | final, side by side
                var strip = [sourceImage, plate, differenceMask, keepSource ?? CIImage(color: .white), mask]
                if againstBackground, let keepBackground { strip[3] = multiply(strip[3], keepBackground) }
                let size = crop.width
                var row = CIImage.empty()
                for (slot, image) in strip.enumerated() {
                    row = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX + CGFloat(slot) * size, y: -crop.minY)).composited(over: row)
                }
                if let picture = context.createCGImage(row, from: CGRect(x: 0, y: 0, width: 5 * size, height: crop.height)),
                   let destination = CGImageDestinationCreateWithURL(
                       directory.appendingPathComponent(String(
                           format: "%@_%.3f_body%.2f_head%.2f_spread%.2f%@.png",
                           copy.part.rawValue, copy.time, bodyAtHead, headCover, spread, clean ? "" : "_SKIP"
                       )) as CFURL, "public.png" as CFString, 1, nil
                   ) {
                    CGImageDestinationAddImage(destination, picture, nil)
                    CGImageDestinationFinalize(destination)
                }
            }
            guard clean else { return nil }
            // Drawn now, so the frames behind it can go
            guard let image = context.createCGImage(sourceImage.cropped(to: crop), from: crop),
                  // Pulled in at the edge, so no rim of the background comes with the head: over a
                  // dark shirt a rim of sky showed as a white outline (2 Dec 2026)
                  let maskImage = context.createCGImage(
                      mask.applyingFilter("CIMorphologyMinimum", parameters: [kCIInputRadiusKey: style.edgePull]).cropped(to: crop), from: crop
                  ) else { throw Failure.render }
            let move = CGAffineTransform(translationX: crop.minX, y: crop.minY)
            let done = (CIImage(cgImage: image).transformed(by: move), CIImage(cgImage: maskImage).transformed(by: move))
            cutOuts[copy.time] = done
            return done
        }

        /// The cut-out on a clear ground at `opacity`, moved by `move` (Core Image's coordinates)
        func sprite(_ cut: (image: CIImage, mask: CIImage), move: CGAffineTransform, opacity: Double, time: TimeInterval, part: StrobePlan.Part, standIn: Bool) throws -> Sprite? {
            let faded = cut.mask.transformed(by: move).applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(opacity), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(opacity), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(opacity), w: 0),
            ])
            let head = cut.image.transformed(by: move)
            let box = head.extent.intersection(whole).integral
            guard !box.isEmpty else { return nil }
            let clear = CIImage(color: .clear).cropped(to: box)
            let alone = head.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: clear,
                kCIInputMaskImageKey: faded,
            ]).cropped(to: box)
            guard let image = context.createCGImage(alone, from: box, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) else {
                throw Failure.render
            }
            // To the top-left origin the plan and drawing code use
            let frame = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
            return Sprite(time: time, frame: frame, image: image, part: part, isStandIn: standIn)
        }

        // Every copy cut out first: those that fail the checks (the head over the body) become
        // stand-ins, like the hidden stretches (the owner, 2 Dec 2026: "add extra images to fill
        // in the gaps")
        var cuts: [TimeInterval: (image: CIImage, mask: CIImage)] = [:]
        // A head the detector was unsure of is usually a smear (the driver swing of 25 Nov: 0.6 to
        // 0.77 across the trees, 0.74 to 0.87 for crisp heads): its place goes to a stand-in
        for copy in plan.copies where copy.confidence >= style.leastConfidence {
            if let cut = try await cutOut(copy) { cuts[copy.time] = cut }
        }
        // The path's direction at each point, on screen (Core Image's y up), from its neighbours
        let points = (plan.copies.map { ($0.time, pixel($0.head)) } + plan.stamps.map { ($0.time, pixel($0.head)) }).sorted { $0.0 < $1.0 }
        func direction(at time: TimeInterval) -> Double {
            guard let index = points.firstIndex(where: { $0.0 == time }) else { return 0 }
            let a = points[max(index - 1, 0)].1, b = points[min(index + 1, points.count - 1)].1
            return atan2(Double(b.y - a.y), Double(b.x - a.x))
        }
        /// The nearest real head of the same half of the swing that passed the checks, moved to
        /// `head` and turned to follow the path there
        func standIn(time: TimeInterval, head: CGPoint, part: StrobePlan.Part) async throws -> Sprite? {
            // Never where the golfer's body covered the head on that frame: the club was behind
            // them, and a head drawn there is a phantom (the owner, 2 Dec 2026: "we obviously
            // captured phantom club head images here")
            let at = pixel(head)
            let spot = CGRect(x: at.x - half * 0.3, y: at.y - half * 0.3, width: half * 0.6, height: half * 0.6).intersection(whole)
            if let keep = notPerson(in: try await frame(at: time)), 1 - average(keep, in: spot, context: context) > style.mostBodyAtHead {
                return nil
            }
            let sources = plan.copies.filter { $0.part == part && cuts[$0.time] != nil }
            guard let source = sources.min(by: { abs($0.time - time) < abs($1.time - time) }), let cut = cuts[source.time] else { return nil }
            var turn = direction(at: time) - direction(at: source.time)
            turn = atan2(sin(turn), cos(turn))
            let from = pixel(source.head), to = pixel(head)
            let move = CGAffineTransform(translationX: -from.x, y: -from.y)
                .concatenating(CGAffineTransform(rotationAngle: CGFloat(turn)))
                .concatenating(CGAffineTransform(translationX: to.x, y: to.y))
            return try sprite(cut, move: move, opacity: style.stampOpacity, time: time, part: part, standIn: true)
        }

        func ramp(_ index: Int, of count: Int, from low: Double, to high: Double) -> Double {
            count > 1 ? low + (high - low) * Double(index) / Double(count - 1) : high
        }
        /// One half of the swing: its real heads and its stand-ins, in time order
        func spritesOf(_ part: StrobePlan.Part, from low: Double, to high: Double) async throws -> (real: [Sprite], standIns: [Sprite]) {
            let copies = plan.copies.filter { $0.part == part }
            var real: [Sprite] = [], standIns: [Sprite] = []
            for (index, copy) in copies.enumerated() {
                if let cut = cuts[copy.time] {
                    if let made = try sprite(cut, move: .identity, opacity: ramp(index, of: copies.count, from: low, to: high), time: copy.time, part: part, standIn: false) {
                        real.append(made)
                    }
                } else if let made = try await standIn(time: copy.time, head: copy.head, part: part) {
                    standIns.append(made)
                }
            }
            for stamp in plan.stamps where stamp.part == part {
                if let made = try await standIn(time: stamp.time, head: stamp.head, part: part) { standIns.append(made) }
            }
            return (real, standIns.sorted { $0.time < $1.time })
        }
        // Drawn in this order: the backswing, then the downswing on top; stand-ins under the real
        // heads of their half
        let back = try await spritesOf(.backswing, from: style.oldestOpacity, to: style.backswingOpacity)
        let down = try await spritesOf(.downswing, from: style.backswingOpacity, to: 1)
        let sprites = back.standIns + back.real + down.standIns + down.real
        return (sprites, CGSize(width: width, height: height))
    }

    /// Draws `sprites` over `frame` (an upright picture of the same size); only those that have
    /// appeared by `time` when it is given
    public static func draw(_ sprites: [Sprite], over frame: CGImage, until time: TimeInterval? = nil) -> CGImage? {
        let width = frame.width, height = frame.height
        guard let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        canvas.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
        for sprite in sprites where time.map({ sprite.time <= $0 }) ?? true {
            // CGContext's origin is at the bottom left
            let box = CGRect(x: sprite.frame.minX, y: CGFloat(height) - sprite.frame.maxY, width: sprite.frame.width, height: sprite.frame.height)
            canvas.draw(sprite.image, in: box)
        }
        return canvas.makeImage()
    }

    /// The still picture, at the video's own size, upright: every sprite on the background frame
    public static func render(video: URL, plan: StrobePlan, style: Style = Style()) async throws -> CGImage {
        let made = try await sprites(video: video, plan: plan, style: style)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let duration = try await AVURLAsset(url: video).load(.duration).seconds
        let at = min(max(0, plan.backgroundTime), max(0, duration - 0.01))
        let background = try await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
        guard let picture = draw(made.sprites, over: background) else { throw Failure.render }
        return picture
    }

    /// The copy nearest in time whose head was at least `distance` club lengths away: its frame
    /// shows the same scene without the club where this one's is
    static func nearby(_ copy: StrobePlan.Copy, in plan: StrobePlan, distance: Double) -> StrobePlan.Copy? {
        // Display space is compared in picture heights, the plan's club length too; widths are close
        // enough for choosing a frame
        plan.copies
            .filter { hypot(Double($0.head.x - copy.head.x), Double($0.head.y - copy.head.y)) >= distance * plan.clubLength }
            .min { abs($0.time - copy.time) < abs($1.time - copy.time) }
    }

    // MARK: Masks (white keeps the copy, black keeps the background)

    /// How far each pixel is from the background, as a soft band from `low` to `high`
    /// White where the change from `background` is only a shadow: every colour darker by about the
    /// same share (6 Dec 2026: face on, a driver's head and its shadow on the grass were cut out
    /// together, and stacked over the slow takeaway they made a dark band along the ground). A
    /// black head on grass darkens the colours by very different shares, and a light head is
    /// brighter, so neither is taken for a shadow.
    /// - Parameters:
    ///   - darkest, lightest: the share of the background's brightness a shadow keeps
    ///   - sameColour: how far apart the three colours' shares may be
    static func shadow(_ image: CIImage, on background: CIImage, darkest: Double, lightest: Double, sameColour: Double) -> CIImage {
        // Each colour's share of the background's: the frame over the background. Core Image's
        // divide is the background image over the input (and its subtract the background minus
        // the input), checked on solid colours (StrobeShadowTests)
        let share = background.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        let most = share.applyingFilter("CIMaximumComponent")
        let least = share.applyingFilter("CIMinimumComponent")
        // A band: 1 inside [low, high], falling to 0 over `soft` either side, on one grey channel
        func band(_ grey: CIImage, low: Double, high: Double, soft: Double) -> CIImage {
            func ramp(_ input: CIImage, from: Double, to: Double) -> CIImage {
                // 0 at `from`, 1 at `to` (either way round), clamped
                let gain = CGFloat(1 / (to - from))
                return input.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: gain, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                    "inputBiasVector": CIVector(x: CGFloat(-from) * gain, y: CGFloat(-from) * gain, z: CGFloat(-from) * gain, w: 0),
                ]).applyingFilter("CIColorClamp")
            }
            return multiply(ramp(grey, from: low - soft, to: low), ramp(grey, from: high + soft, to: high))
        }
        // Darker, but not black: the brightest colour's share in [darkest, lightest] and the
        // darkest colour's share above `darkest` too
        let darker = multiply(band(most, low: darkest, high: lightest, soft: 0.05), band(least, low: darkest, high: lightest, soft: 0.05))
        // The same colour: the shares within `sameColour` of each other
        let apart = least.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: most])
        let alike = band(apart, low: -1, high: sameColour, soft: 0.05)
        return multiply(darker, alike)
    }

    static func difference(_ image: CIImage, _ background: CIImage, low: Double, high: Double) -> CIImage {
        let span = max(high - low, 0.001)
        // |a - b| per channel, then the mean of the three, then the band
        let gain = CGFloat(1 / (3 * span))
        return image.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: background])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: gain, z: gain, w: 0),
                "inputGVector": CIVector(x: gain, y: gain, z: gain, w: 0),
                "inputBVector": CIVector(x: gain, y: gain, z: gain, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: CGFloat(-low / span), y: CGFloat(-low / span), z: CGFloat(-low / span), w: 0),
            ])
            .applyingFilter("CIColorClamp")
    }

    /// White on the head, fading to black at the crop's edge
    static func window(center: CGPoint, half: CGFloat, solid: Double) -> CIImage {
        CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(cgPoint: center),
            "inputRadius0": half * CGFloat(solid),
            "inputRadius1": half,
            "inputColor0": CIColor.white,
            "inputColor1": CIColor.black,
        ])?.outputImage ?? CIImage(color: .white)
    }

    /// The mean of a mask's grey over `rect`, 0...1
    static func average(_ mask: CIImage, in rect: CGRect, context: CIContext) -> Double {
        guard !rect.isEmpty else { return 0 }
        let mean = mask.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(mean, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        return Double(pixel[0]) / 255
    }

    static func multiply(_ a: CIImage, _ b: CIImage) -> CIImage {
        a.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: b])
    }

    /// White everywhere but the person, at the frame's size; nil when Vision finds no one or fails
    static func notPerson(in frame: CGImage) -> CIImage? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: frame)
        guard (try? handler.perform([request])) != nil, let buffer = request.results?.first?.pixelBuffer else { return nil }
        let mask = CIImage(cvPixelBuffer: buffer)
        let scaled = mask.transformed(by: CGAffineTransform(
            scaleX: CGFloat(frame.width) / mask.extent.width, y: CGFloat(frame.height) / mask.extent.height
        ))
        // Widened a little and softened, so arm edges don't come along
        return scaled
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 6])
            .applyingGaussianBlur(sigma: 3)
            .applyingFilter("CIColorInvert")
            .cropped(to: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
    }
}
