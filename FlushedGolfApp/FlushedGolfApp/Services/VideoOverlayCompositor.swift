// MARK: - VideoOverlayCompositor.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Per-frame overlay compositor for video export
// Renders skeleton, club trail, ball flight, and watermark onto each frame
// using Core Graphics for pixel-perfect quality matching playback

import AVFoundation
import CoreGraphics
import CoreVideo
import FlushedGolfCore
import UIKit

// MARK: - VideoOverlayCompositor

/// Composites analysis overlays onto individual video frames using Core Graphics.
///
/// This replaces the old CALayer-based approach (which could only render static paths)
/// with a per-frame renderer that draws data-driven overlays matching the playback quality:
/// - Skeleton: Bones + joints with confidence-based opacity
/// - Club trail: Centripetal Catmull-Rom splines with phase-based coloring
/// - Ball flight: Smooth trajectory with glow, animated post-impact
/// - Watermark: Brand text overlay
final class VideoOverlayCompositor: Sendable {
    // MARK: - Configuration

    let analysisResult: SwingAnalysisResult
    let config: SwingExportService.ExportConfig
    let videoSize: CGSize
    let outputSize: CGSize
    let frameRate: Double
    let totalFrames: Int

    // MARK: - Pre-computed Data

    /// Sorted array of analyzed frame indices for binary search lookup
    private let analyzedFrameIndices: [Int]
    /// Presentation times of `analyzedFrameIndices`, in the same order
    private let analyzedFrameTimes: [TimeInterval]
    /// How far the stored picture must be turned to stand upright, radians, clockwise as seen:
    /// the angle of the video track's preferred transform (π/2 for a clip filmed in portrait)
    private let sourceRotation: CGFloat

    /// Trail points with frame indices for progressive reveal during export
    private let clubTrailPoints: [TrailPointExport]

    /// Pre-computed ball flight path points in pixel coordinates
    private let ballFlightPixelPoints: [CGPoint]

    /// Impact frame index for ball flight animation
    private let impactFrameIndex: Int?

    /// Video frame within output coordinate space
    private let videoFrame: CGRect

    /// The plane lines from behind, in output pixels: the shaft line's two ends and the shoulder
    /// line's far end (as the review's `AddressShaftLineView` draws them); nil: none
    private let planeLines: PlaneLines?

    /// The app's mark for the watermark (`BrandMark`, the app icon)
    private let brandMark: BrandMark?

    struct PlaneLines: Sendable {
        let start: CGPoint
        let shaftEnd: CGPoint
        let shoulderEnd: CGPoint?
    }

    struct BrandMark: @unchecked Sendable {
        let image: UIImage
    }

    // MARK: - Types

    /// A trail point with pixel coordinates, frame index, and colour for progressive reveal.
    struct TrailPointExport: @unchecked Sendable {
        let frameIndex: Int
        let point: CGPoint      // Pixel coordinates in output space
        let color: CGColor
        /// The speed colour's step (`ClubPathStyle.speedStep`): strokes are joined by it
        var step = 0
        /// After impact: drawn faint, as in the review
        var faded = false
        /// When this point's frame is on screen, seconds; nil when the analysis has no time for it
        var time: TimeInterval?
        /// The club head was not seen between the point before this one and this one
        /// (`TrailPoint.afterGap`): no line joins them
        var afterGap = false
    }

    /// Bone style for skeleton rendering
    private struct BoneStyle {
        let color: CGColor
        let width: CGFloat
    }

    /// COCO skeleton bone connections matching SkeletonOverlayView.limbConnections
    private static let cocoConnections: [(Int, Int, BoneStyle)] = {
        let limbColor = CGColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1.0) // Light gray
        let defaultStyle = BoneStyle(color: limbColor, width: 5.0)
        return [
            // Torso cross-braces
            (5, 6, defaultStyle), // leftShoulder - rightShoulder
            (11, 12, defaultStyle), // leftHip - rightHip
            // Shoulder-to-hip (side torso)
            (5, 11, defaultStyle), // leftShoulder - leftHip
            (6, 12, defaultStyle), // rightShoulder - rightHip
            // Left arm
            (5, 7, defaultStyle), // leftShoulder - leftElbow
            (7, 9, defaultStyle), // leftElbow - leftWrist
            // Right arm
            (6, 8, defaultStyle), // rightShoulder - rightElbow
            (8, 10, defaultStyle), // rightElbow - rightWrist
            // Left leg
            (11, 13, defaultStyle), // leftHip - leftKnee
            (13, 15, defaultStyle), // leftKnee - leftAnkle
            // Right leg
            (12, 14, defaultStyle), // rightHip - rightKnee
            (14, 16, defaultStyle), // rightKnee - rightAnkle
        ]
    }()

    // MARK: - Initialization

    init(
        analysisResult: SwingAnalysisResult,
        config: SwingExportService.ExportConfig,
        videoSize: CGSize,
        outputSize: CGSize,
        frameRate: Double,
        totalFrames: Int,
        sourceRotation: CGFloat = 0
    ) {
        self.sourceRotation = sourceRotation
        // With no swing found, no phase colours or impact from the phase models' guesses
        let analysisResult = analysisResult.withoutGuessedPhases()
        self.analysisResult = analysisResult
        self.config = config
        self.videoSize = videoSize
        self.outputSize = outputSize
        self.frameRate = frameRate
        self.totalFrames = totalFrames

        // Pre-compute lookup indices
        self.analyzedFrameIndices = Array(analysisResult.frames.keys).sorted()
        self.analyzedFrameTimes = analyzedFrameIndices.map { analysisResult.frames[$0]?.timestamp ?? 0 }

        // Pre-compute video frame position within output
        self.videoFrame = Self.calculateVideoFrame(videoSize: videoSize, outputSize: outputSize)

        // Find impact frame
        self.impactFrameIndex = Self.findImpactFrame(in: analysisResult)

        // Pre-compute club trail
        if config.includeClubTrail {
            let impact = Self.findImpactFrame(in: analysisResult)
            self.clubTrailPoints = Self.buildClubTrailPoints(
                analysisResult: analysisResult,
                videoFrame: videoFrame,
                impactFrame: impact,
                frameRate: frameRate
            )
        } else {
            self.clubTrailPoints = []
        }
        self.planeLines = config.includePlaneLines
            ? Self.planeLines(in: analysisResult, videoFrame: videoFrame, isLeftHanded: config.isLeftHanded)
            : nil
        self.brandMark = config.includeWatermark ? UIImage(named: "BrandMark").map(BrandMark.init) : nil

        // Pre-compute ball flight path from 2D overlay trajectory points
        // Use local variable to avoid capturing `self` before init completes
        let vf = videoFrame
        if config.includeBallFlight, let ballFlight = analysisResult.ballFlight {
            self.ballFlightPixelPoints = ballFlight.overlayData.trajectoryPoints2D.map { point in
                CGPoint(
                    x: vf.origin.x + CGFloat(point.x) * vf.width,
                    y: vf.origin.y + (1 - CGFloat(point.y)) * vf.height
                )
            }
        } else {
            self.ballFlightPixelPoints = []
        }
    }

    // MARK: - Per-Frame Rendering

    /// Render all enabled overlays onto a pixel buffer for the given frame.
    ///
    /// - Parameters:
    ///   - sourceBuffer: The source video frame pixel buffer
    ///   - frameIndex: The source video frame index
    ///   - timestamp: The presentation timestamp
    ///   - destinationPool: Optional pixel buffer pool for reuse
    /// - Returns: A new pixel buffer with overlays composited, or nil on failure
    func renderFrame(
        sourceBuffer: CVPixelBuffer,
        frameIndex: Int,
        timestamp: CMTime,
        destinationPool: CVPixelBufferPool?
    ) -> CVPixelBuffer? {
        let width = Int(outputSize.width)
        let height = Int(outputSize.height)

        // Get or create destination buffer
        var destBuffer: CVPixelBuffer?
        if let pool = destinationPool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destBuffer)
        }
        if destBuffer == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                kCVPixelFormatType_32BGRA,
                attrs as CFDictionary,
                &destBuffer
            )
        }

        guard let dest = destBuffer else { return nil }

        CVPixelBufferLockBaseAddress(dest, [])
        defer { CVPixelBufferUnlockBaseAddress(dest, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(dest) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(dest)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else {
            return nil
        }

        // Clear to black (for letterboxing if aspect ratio doesn't match)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw source video frame into the video frame area
        drawSourceFrame(sourceBuffer, into: context)

        // Look up nearest analysis frame data
        let frameData = nearestAnalysisFrame(for: frameIndex)

        // CGContext has origin at bottom-left, but our coordinates are top-left based
        // Flip the context so we can draw with top-left origin
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        // Draw overlays in order (back to front)
        if config.includeClubTrail {
            drawClubTrail(in: context, currentFrameIndex: frameIndex, currentTime: CMTimeGetSeconds(timestamp))
        }

        if let strobe = config.strobe {
            drawStrobe(strobe, in: context, currentTime: CMTimeGetSeconds(timestamp))
        }

        if let planeLines {
            drawPlaneLines(planeLines, in: context)
        }

        if config.includeBallFlight {
            drawBallFlight(in: context, currentFrameIndex: frameIndex)
        }

        if config.includeSkeleton, let data = frameData {
            drawSkeleton(in: context, frameData: data)
        }

        if config.includeWatermark {
            drawWatermark(in: context)
        }

        context.restoreGState()

        return dest
    }

    // MARK: - Source Frame Drawing

    private func drawSourceFrame(_ buffer: CVPixelBuffer, into context: CGContext) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let srcWidth = CVPixelBufferGetWidth(buffer)
        let srcHeight = CVPixelBufferGetHeight(buffer)

        // Create CGImage from source pixel buffer
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let srcBaseAddress = CVPixelBufferGetBaseAddress(buffer) else { return }
        let srcBytesPerRow = CVPixelBufferGetBytesPerRow(buffer)

        guard let srcContext = CGContext(
            data: srcBaseAddress,
            width: srcWidth,
            height: srcHeight,
            bitsPerComponent: 8,
            bytesPerRow: srcBytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ),
            let srcImage = srcContext.makeImage()
        else {
            return
        }

        // Draw into the video frame area (handles aspect ratio fit with letterboxing)
        // Note: CGContext has origin at bottom-left, videoFrame is in top-left coordinate space
        // The draw call uses bottom-left origin natively
        let drawRect = CGRect(
            x: videoFrame.origin.x,
            y: CGFloat(context.height) - videoFrame.origin.y - videoFrame.height,
            width: videoFrame.width,
            height: videoFrame.height
        )
        // The stored picture is not the displayed one: a clip filmed in portrait is stored on its
        // side with a transform that turns it upright. Drawn as stored it came out on its side and
        // stretched to the portrait frame (seen in the first export of a range clip, 15 Nov 2026).
        guard abs(sourceRotation) > 0.01 else {
            context.draw(srcImage, in: drawRect)
            return
        }
        let quarterTurn = abs(abs(sourceRotation) - .pi / 2) < 0.01
        let size = quarterTurn ? CGSize(width: drawRect.height, height: drawRect.width) : drawRect.size
        context.saveGState()
        context.translateBy(x: drawRect.midX, y: drawRect.midY)
        // This context has its origin bottom-left, where a positive angle turns anticlockwise
        context.rotate(by: -sourceRotation)
        context.draw(srcImage, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    // MARK: - Skeleton Drawing

    // Overlay positions: the analysis gives them in the displayed picture with the origin top-left,
    // and the overlays are drawn after the context has been flipped to top-left, so y maps straight
    // across. It used to be mirrored (1 - y), which drew the skeleton and the path upside down.

    /// The body as the review draws it (`SkeletonOverlayView`): white limbs and joints, a red
    /// spine from the hips' middle through the shoulders' middle to the nose, and a red ring for
    /// the head; the sizes are the review's as shares of the picture's width (29 Nov 2026: the
    /// shared video had its own grey and blue style)
    private func drawSkeleton(in context: CGContext, frameData: FrameData) {
        guard let pose = frameData.pose else { return }
        let minConfidence: Float = 0.3
        let unit = videoFrame.width / 402
        let spineRed = CGColor(red: 0.92, green: 0.30, blue: 0.24, alpha: 1)

        let points: [(CGPoint, Float)] = pose.keypoints.map { kp in
            (CGPoint(x: videoFrame.origin.x + CGFloat(kp.x) * videoFrame.width,
                     y: videoFrame.origin.y + CGFloat(kp.y) * videoFrame.height), kp.confidence)
        }
        func point(_ index: Int) -> (CGPoint, Float)? {
            guard index < points.count, points[index].1 >= minConfidence else { return nil }
            return points[index]
        }
        func middle(_ a: Int, _ b: Int) -> (CGPoint, Float)? {
            guard let p = point(a), let q = point(b) else { return nil }
            return (CGPoint(x: (p.0.x + q.0.x) / 2, y: (p.0.y + q.0.y) / 2), (p.1 + q.1) / 2)
        }

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // Limbs, white, as strong as the two joints are sure
        for (fromIdx, toIdx, _) in Self.cocoConnections {
            guard let from = point(fromIdx), let to = point(toIdx) else { continue }
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.85 * CGFloat((from.1 + to.1) / 2)))
            context.setLineWidth(max(1, 2 * unit))
            context.move(to: from.0)
            context.addLine(to: to.0)
            context.strokePath()
        }
        // The spine
        let spine = [middle(11, 12), middle(5, 6), point(0)].compactMap { $0?.0 }
        if spine.count >= 2 {
            context.setStrokeColor(spineRed)
            context.setLineWidth(max(1.5, 3 * unit))
            context.move(to: spine[0])
            for next in spine.dropFirst() { context.addLine(to: next) }
            context.strokePath()
        }
        // Joints: not the face's, and the hips' and shoulders' middles too
        let radius = max(2, 3 * unit)
        let joints = points.indices.filter { $0 > 4 }.compactMap(point) + [middle(11, 12), middle(5, 6)].compactMap { $0 }
        for (centre, confidence) in joints {
            context.setFillColor(CGColor(gray: 1, alpha: CGFloat(confidence)))
            context.fillEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        }
        // The head
        if let nose = point(0) {
            let head = max(5, 8 * unit)
            let ring = CGRect(x: nose.0.x - head, y: nose.0.y - head, width: head * 2, height: head * 2)
            context.setFillColor(CGColor(gray: 0, alpha: 0.35 * CGFloat(nose.1)))
            context.fillEllipse(in: ring)
            context.setStrokeColor(spineRed.copy(alpha: CGFloat(nose.1)) ?? spineRed)
            context.setLineWidth(max(1.5, 2 * unit))
            context.strokeEllipse(in: ring)
        }
        context.restoreGState()
    }

    // MARK: - Club Trail Drawing

    /// Draw club trail with progressive reveal — only shows trail up to the frame being drawn —
    /// with the review's own line (`ClubPathStyle`): a curve coloured by speed with a soft edge,
    /// faint after impact
    /// Each club head whose moment has played, where it was, kept to the end (Strobe Effect)
    private func drawStrobe(_ strobe: StrobeSprites, in context: CGContext, currentTime: TimeInterval) {
        for sprite in strobe.sprites where sprite.time <= currentTime + 0.0005 {
            let box = strobe.place(sprite, in: videoFrame)
            // The context is flipped to a top-left origin: an image drawn into it stands upside
            // down unless flipped back around its own box
            context.saveGState()
            context.translateBy(x: box.minX, y: box.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(sprite.image, in: CGRect(origin: .zero, size: box.size))
            context.restoreGState()
        }
    }

    private func drawClubTrail(in context: CGContext, currentFrameIndex: Int, currentTime: TimeInterval) {
        let visiblePoints = clubTrailPoints.filter {
            Self.isRevealed($0, currentFrameIndex: currentFrameIndex, currentTime: currentTime)
        }
        guard visiblePoints.count >= 2 else { return }
        let strokes = ClubPathStyle.strokes(
            positions: visiblePoints.map(\.point), colours: visiblePoints.map(\.step),
            faded: visiblePoints.map(\.faded), afterGap: visiblePoints.map(\.afterGap)
        )
        ClubPathStyle.draw(
            strokes, in: context,
            lineWidth: ClubPathStyle.lineWidth(pictureWidth: videoFrame.width, minimum: 2),
            glowWidth: ClubPathStyle.glowWidth(pictureWidth: videoFrame.width, minimum: 2)
        ) { step, alpha in ClubPathStyle.speedCGColor(step: step, alpha: alpha) }
    }

    /// Whether a point of the path has been reached by the frame being drawn. An exported frame is
    /// exactly the frame it is, so the path ends on it: by time when the point has one (1 ms of
    /// slack for rounding), by frame number otherwise. Until 15 Nov 2026 the path ran two frames
    /// ahead, as the player's did, which in the fast part of a downswing put its tip a seventh of
    /// the picture's width past the club head.
    static func isRevealed(_ point: TrailPointExport, currentFrameIndex: Int, currentTime: TimeInterval) -> Bool {
        if let time = point.time, currentTime.isFinite { return time <= currentTime + 0.001 }
        return point.frameIndex <= currentFrameIndex
    }

    // MARK: - Ball Flight Drawing

    /// Draw ball flight trajectory, animated based on frame position relative to impact
    private func drawBallFlight(in context: CGContext, currentFrameIndex: Int) {
        guard ballFlightPixelPoints.count >= 2,
              let impact = impactFrameIndex
        else { return }

        // Only draw after impact
        guard currentFrameIndex > impact else { return }

        // Calculate how much of the trajectory to show
        let framesAfterImpact = currentFrameIndex - impact
        let totalFlightFrames = max(1, totalFrames - impact)
        let progress = min(1.0, Double(framesAfterImpact) / Double(totalFlightFrames))

        // Number of points to draw
        let pointsToShow = max(2, Int(Double(ballFlightPixelPoints.count) * progress))
        let visiblePoints = Array(ballFlightPixelPoints.prefix(pointsToShow))

        guard visiblePoints.count >= 2 else { return }

        // Build path with quadratic curves (matching playback)
        let path = CGMutablePath()
        path.move(to: visiblePoints[0])

        for i in 1 ..< visiblePoints.count {
            let point = visiblePoints[i]
            if i == 1 {
                path.addLine(to: point)
            } else {
                let prev = visiblePoints[i - 1]
                let controlX = (prev.x + point.x) / 2
                path.addQuadCurve(to: point, control: CGPoint(x: controlX, y: prev.y))
            }
        }

        let trailWidth: CGFloat = max(2.5, outputSize.width / 350)

        // Glow effect
        context.saveGState()
        context.setShadow(offset: .zero, blur: 10, color: UIColor.white.withAlphaComponent(0.9).cgColor)
        context.setStrokeColor(config.ballFlightColor.cgColor)
        context.setLineWidth(trailWidth)
        context.setLineCap(.round)
        context.addPath(path)
        context.strokePath()
        context.restoreGState()

        // Core line
        context.setStrokeColor(config.ballFlightColor.cgColor)
        context.setLineWidth(trailWidth)
        context.setLineCap(.round)
        context.addPath(path)
        context.strokePath()
    }

    // MARK: - Watermark Drawing

    /// The app's mark and its name, bottom right (the owner, 29 Nov 2026: the name alone was
    /// "very small"). The icon about 7% of the video's width, the name about 3.5%, white with a
    /// soft shadow so it reads on grass and on sky.
    static func watermarkLayout(outputSize: CGSize, textSize: CGSize) -> (icon: CGRect, text: CGPoint) {
        let side = max(40, outputSize.width * 0.07)
        let margin = max(16, outputSize.width * 0.03)
        let gap = side * 0.25
        let icon = CGRect(x: outputSize.width - margin - textSize.width - gap - side, y: outputSize.height - margin - side, width: side, height: side)
        let text = CGPoint(x: icon.maxX + gap, y: icon.midY - textSize.height / 2)
        return (icon, text)
    }

    static func watermarkFontSize(outputWidth: CGFloat) -> CGFloat { max(18, outputWidth * 0.035) }

    private func drawWatermark(in context: CGContext) {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = max(3, outputSize.width * 0.006)
        shadow.shadowOffset = .zero
        let text = config.watermarkText as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: Self.watermarkFontSize(outputWidth: outputSize.width), weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.92),
            .shadow: shadow
        ]
        let layout = Self.watermarkLayout(outputSize: outputSize, textSize: text.size(withAttributes: attributes))

        // UIKit drawing handles the flipped context (top-left origin here)
        UIGraphicsPushContext(context)
        if let brandMark {
            let rounded = UIBezierPath(roundedRect: layout.icon, cornerRadius: layout.icon.width * 0.225)
            context.saveGState()
            context.setShadow(offset: .zero, blur: shadow.shadowBlurRadius, color: UIColor.black.withAlphaComponent(0.45).cgColor)
            UIColor.black.setFill()
            rounded.fill()
            context.restoreGState()
            context.saveGState()
            rounded.addClip()
            brandMark.image.draw(in: layout.icon)
            context.restoreGState()
        }
        text.draw(at: layout.text, withAttributes: attributes)
        UIGraphicsPopContext()
    }

    // MARK: - Plane Lines

    /// The plane lines from behind, from the analysis the way the review finds them: the head at
    /// address, the hands at address and the trail shoulder at the takeaway
    static func planeLines(in result: SwingAnalysisResult, videoFrame: CGRect, isLeftHanded: Bool) -> PlaneLines? {
        guard let swing = result.clubSwing, let hands = swing.addressHands else { return nil }
        let address = swing.address
        func pixel(_ point: CGPoint) -> CGPoint {
            CGPoint(x: videoFrame.origin.x + point.x * videoFrame.width, y: videoFrame.origin.y + point.y * videoFrame.height)
        }
        let start = pixel(address), grip = pixel(hands)
        let unit = videoFrame.width / 402
        guard hypot(grip.x - start.x, grip.y - start.y) > 8 * unit else { return nil }
        let nearest = result.frames.values.min { abs($0.timestamp - swing.takeaway.time) < abs($1.timestamp - swing.takeaway.time) }
        let shoulderIndex = isLeftHanded ? 5 : 6
        var shoulderEnd: CGPoint?
        if let keypoints = nearest?.pose?.keypoints, shoulderIndex < keypoints.count, keypoints[shoulderIndex].confidence >= 0.3 {
            let top = pixel(CGPoint(x: CGFloat(keypoints[shoulderIndex].x), y: CGFloat(keypoints[shoulderIndex].y)))
            if hypot(top.x - start.x, top.y - start.y) > 8 * unit {
                shoulderEnd = AddressShaftLineView.farEnd(from: start, through: top, reach: 1.25)
            }
        }
        return PlaneLines(start: start, shaftEnd: AddressShaftLineView.farEnd(from: start, through: grip, reach: 2.6), shoulderEnd: shoulderEnd)
    }

    private func drawPlaneLines(_ lines: PlaneLines, in context: CGContext) {
        let unit = videoFrame.width / 402
        context.saveGState()
        context.clip(to: videoFrame)
        context.setLineCap(.round)
        func dashed(_ to: CGPoint, under: CGFloat, width: CGFloat, alpha: CGFloat, underAlpha: CGFloat, dash: [CGFloat]) {
            context.setLineDash(phase: 0, lengths: dash.map { $0 * unit })
            for (lineWidth, colour) in [(under, CGColor(gray: 0, alpha: underAlpha)), (width, CGColor(gray: 1, alpha: alpha))] {
                context.setStrokeColor(colour)
                context.setLineWidth(lineWidth)
                context.move(to: lines.start)
                context.addLine(to: to)
                context.strokePath()
            }
        }
        dashed(lines.shaftEnd, under: 3.5 * unit, width: 2 * unit, alpha: 0.95, underAlpha: 0.3, dash: [7, 6])
        if let shoulderEnd = lines.shoulderEnd {
            dashed(shoulderEnd, under: 3 * unit, width: 1.5 * unit, alpha: 0.57, underAlpha: 0.2, dash: [3, 6])
        }
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        context.setLineWidth(1.5 * unit)
        context.strokeEllipse(in: CGRect(x: lines.start.x - 4 * unit, y: lines.start.y - 4 * unit, width: 8 * unit, height: 8 * unit))
        context.restoreGState()
    }

    // MARK: - Frame Index Lookup

    /// The analysed frame on screen at a presentation time: the one whose own time is nearest.
    /// The frame number used to be worked out as time × nominal frame rate, which on a Camera-app
    /// slow-motion clip (frames 4.2 or 8.3 ms apart) drifts up to a dozen frames from the frame
    /// numbers the analysis counted. Nil when nothing was analysed.
    func frameIndex(at time: TimeInterval) -> Int? {
        guard !analyzedFrameTimes.isEmpty else { return nil }
        var low = 0
        var high = analyzedFrameTimes.count - 1
        while low < high {
            let middle = (low + high) / 2
            if analyzedFrameTimes[middle] < time { low = middle + 1 } else { high = middle }
        }
        if low > 0, time - analyzedFrameTimes[low - 1] <= analyzedFrameTimes[low] - time { low -= 1 }
        return analyzedFrameIndices[low]
    }

    /// Find the nearest analyzed frame for a given source video frame index.
    /// Uses binary search for O(log n) lookup.
    private func nearestAnalysisFrame(for sourceFrameIndex: Int) -> FrameData? {
        guard !analyzedFrameIndices.isEmpty else { return nil }

        // Binary search for insertion point
        var lo = 0
        var hi = analyzedFrameIndices.count - 1

        while lo <= hi {
            let mid = (lo + hi) / 2
            if analyzedFrameIndices[mid] == sourceFrameIndex {
                return analysisResult.frames[sourceFrameIndex]
            } else if analyzedFrameIndices[mid] < sourceFrameIndex {
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        // Find closest between lo and hi
        let closestIdx: Int
        if hi < 0 {
            closestIdx = 0
        } else if lo >= analyzedFrameIndices.count {
            closestIdx = analyzedFrameIndices.count - 1
        } else {
            let distLo = abs(analyzedFrameIndices[lo] - sourceFrameIndex)
            let distHi = abs(analyzedFrameIndices[hi] - sourceFrameIndex)
            closestIdx = distLo <= distHi ? lo : hi
        }

        return analysisResult.frames[analyzedFrameIndices[closestIdx]]
    }

    // MARK: - Static Helpers

    /// Calculate the video frame rectangle within the output size (aspect fit with letterboxing)
    static func calculateVideoFrame(videoSize: CGSize, outputSize: CGSize) -> CGRect {
        let scaleX = outputSize.width / videoSize.width
        let scaleY = outputSize.height / videoSize.height
        let scale = min(scaleX, scaleY)

        let scaledWidth = videoSize.width * scale
        let scaledHeight = videoSize.height * scale
        let x = (outputSize.width - scaledWidth) / 2
        let y = (outputSize.height - scaledHeight) / 2

        return CGRect(x: x, y: y, width: scaledWidth, height: scaledHeight)
    }

    /// Find the impact frame index from the analysis result
    private static func findImpactFrame(in result: SwingAnalysisResult) -> Int? {
        // The swing found from the club's own motion, when there is one
        if let swing = result.clubSwing { return swing.impact.frameIndex }
        // No swing found: no impact (the phase labels are removed by `withoutGuessedPhases`)
        return nil
    }

    // MARK: - Club Trail Pre-computation

    /// The path the swing's own screen draws (`ClubPath.build`, 29 Nov 2026): the found swing
    /// from takeaway to just after impact (every club position with none found), each point at its
    /// frame's time on screen, coloured by speed, faint after impact. A club cut off by the
    /// picture has no path (`ClubInFrame.leaving`), as in the review. Until then the export timed
    /// points by frame number over the clip's nominal rate, which on a slow-motion clip warped the
    /// speeds and paled the colours.
    static func buildClubTrailPoints(
        analysisResult: SwingAnalysisResult,
        videoFrame: CGRect,
        impactFrame: Int?,
        frameRate: Double
    ) -> [TrailPointExport] {
        let sortedFrames = analysisResult.frames.values.sorted { $0.frameIndex < $1.frameIndex }
        let swing = analysisResult.clubSwing
        let clubs = sortedFrames.compactMap(\.club)
        if let leaving = ClubInFrame.leaving(during: swing, clubs: clubs), !leaving.hasPath { return [] }
        let raw = clubs.compactMap { club -> ClubTrailProcessor.RawDetection? in
            guard let head = club.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(frameIndex: club.frameIndex, point: head.center, source: club.source, confidence: head.confidence)
        }
        let aspect = videoFrame.height > 0 ? videoFrame.width / videoFrame.height : 9.0 / 16.0
        let path = ClubPath.build(
            detections: raw,
            takeawayFrame: swing?.takeaway.frameIndex,
            impactFrame: swing?.impact.frameIndex ?? impactFrame,
            analysed: sortedFrames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) },
            fps: frameRate,
            aspect: aspect
        )
        let impactTime = swing?.impact.time
        return path.map { point in
            let step = ClubPathStyle.speedStep(point.speed)
            return TrailPointExport(
                frameIndex: point.frameIndex,
                point: CGPoint(x: videoFrame.origin.x + point.point.x * videoFrame.width, y: videoFrame.origin.y + point.point.y * videoFrame.height),
                color: ClubPathStyle.speedCGColor(step: step),
                step: step,
                faded: impactTime.map { point.time > $0 + 0.001 } ?? false,
                time: point.time,
                afterGap: point.afterGap
            )
        }
    }

    // MARK: - Catmull-Rom Spline

    /// Generate points along a centripetal Catmull-Rom spline segment.
    /// Uses Barry and Goldman's pyramidal formulation with alpha = 0.5.
    private static func centripetalSegment(
        p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint,
        subdivisions: Int
    ) -> [CGPoint] {
        func knotInterval(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = b.x - a.x
            let dy = b.y - a.y
            return pow(dx * dx + dy * dy, 0.25) // alpha = 0.5 → fourth root
        }

        let t0: CGFloat = 0
        let t1 = t0 + knotInterval(p0, p1)
        let t2 = t1 + knotInterval(p1, p2)
        let t3 = t2 + knotInterval(p2, p3)

        guard t2 > t1, t1 > t0, t3 > t2 else {
            // Degenerate — fall back to linear interpolation
            var result: [CGPoint] = []
            for i in 1 ... subdivisions {
                let f = CGFloat(i) / CGFloat(subdivisions)
                result.append(CGPoint(x: p1.x + (p2.x - p1.x) * f, y: p1.y + (p2.y - p1.y) * f))
            }
            return result
        }

        func safeDivide(_ num: CGFloat, _ denom: CGFloat) -> CGFloat {
            abs(denom) > 1e-10 ? num / denom : 0
        }

        func lerp(_ a: CGPoint, _ b: CGPoint, _ f: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
        }

        var result: [CGPoint] = []
        for i in 1 ... subdivisions {
            let t = t1 + (t2 - t1) * CGFloat(i) / CGFloat(subdivisions)

            let a1 = lerp(p0, p1, safeDivide(t - t0, t1 - t0))
            let a2 = lerp(p1, p2, safeDivide(t - t1, t2 - t1))
            let a3 = lerp(p2, p3, safeDivide(t - t2, t3 - t2))

            let b1 = lerp(a1, a2, safeDivide(t - t0, t2 - t0))
            let b2 = lerp(a2, a3, safeDivide(t - t1, t3 - t1))

            let c = lerp(b1, b2, safeDivide(t - t1, t2 - t1))
            result.append(c)
        }
        return result
    }

    /// Calculate adaptive subdivision count based on curve curvature
    private static func adaptiveSubdivisions(
        p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint
    ) -> Int {
        let minSub = 6
        let maxSub = 18

        let incoming = CGPoint(x: p1.x - p0.x, y: p1.y - p0.y)
        let outgoing = CGPoint(x: p2.x - p1.x, y: p2.y - p1.y)

        let magIn = sqrt(incoming.x * incoming.x + incoming.y * incoming.y)
        let magOut = sqrt(outgoing.x * outgoing.x + outgoing.y * outgoing.y)

        guard magIn > 1e-6, magOut > 1e-6 else { return 8 }

        let dot = incoming.x * outgoing.x + incoming.y * outgoing.y
        let cosAngle = max(-1, min(1, dot / (magIn * magOut)))
        let angle = acos(cosAngle)

        let segmentLength = magOut
        let lengthFactor = min(1.0, segmentLength / 50.0)
        let angleFactor = angle / .pi
        let combinedFactor = 0.7 * angleFactor + 0.3 * lengthFactor

        return max(minSub, min(maxSub, minSub + Int(combinedFactor * CGFloat(maxSub - minSub))))
    }
}
