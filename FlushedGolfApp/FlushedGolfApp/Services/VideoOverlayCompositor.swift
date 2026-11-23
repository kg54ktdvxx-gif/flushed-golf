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

    /// Pre-computed club trail spline segments with phase colors (full trail, for legacy use)
    private let clubTrailSegments: [ColoredPathSegment]

    /// Trail points with frame indices for progressive reveal during export
    private let clubTrailPoints: [TrailPointExport]

    /// Pre-computed ball flight path points in pixel coordinates
    private let ballFlightPixelPoints: [CGPoint]

    /// Impact frame index for ball flight animation
    private let impactFrameIndex: Int?

    /// Video frame within output coordinate space
    private let videoFrame: CGRect

    // MARK: - Types

    /// A segment of the club trail with a specific phase color.
    /// Uses @unchecked Sendable because CGPath is immutable and thread-safe,
    /// but doesn't formally conform to Sendable.
    struct ColoredPathSegment: @unchecked Sendable {
        let path: CGPath
        let color: CGColor
    }

    /// A trail point with pixel coordinates, frame index, and phase color for progressive reveal.
    struct TrailPointExport: @unchecked Sendable {
        let frameIndex: Int
        let point: CGPoint      // Pixel coordinates in output space
        let color: CGColor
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
            self.clubTrailSegments = Self.buildClubTrailSegments(
                analysisResult: analysisResult,
                videoFrame: videoFrame,
                videoSize: videoSize,
                impactFrame: impact
            )
            self.clubTrailPoints = Self.buildClubTrailPoints(
                analysisResult: analysisResult,
                videoFrame: videoFrame,
                impactFrame: impact,
                frameRate: frameRate
            )
        } else {
            self.clubTrailSegments = []
            self.clubTrailPoints = []
        }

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

    /// Draw skeleton overlay for a single frame using the same visual style as playback
    private func drawSkeleton(in context: CGContext, frameData: FrameData) {
        guard let pose = frameData.pose else { return }

        let minConfidence: Float = 0.3
        let jointRadius: CGFloat = max(4, outputSize.width / 300)
        let boneWidth: CGFloat = max(2, outputSize.width / 400)

        // Convert normalized keypoints to pixel coordinates within videoFrame
        let points: [(CGPoint, Float)] = pose.keypoints.map { kp in
            let x = videoFrame.origin.x + CGFloat(kp.x) * videoFrame.width
            let y = videoFrame.origin.y + CGFloat(kp.y) * videoFrame.height
            return (CGPoint(x: x, y: y), kp.confidence)
        }

        // Draw bones first (so joints are on top)
        for (fromIdx, toIdx, style) in Self.cocoConnections {
            guard fromIdx < points.count, toIdx < points.count else { continue }
            let (fromPoint, fromConf) = points[fromIdx]
            let (toPoint, toConf) = points[toIdx]
            guard fromConf >= minConfidence, toConf >= minConfidence else { continue }

            context.setStrokeColor(style.color)
            context.setLineWidth(boneWidth * (style.width / 5.0)) // Scale relative to default
            context.setLineCap(.round)
            context.move(to: fromPoint)
            context.addLine(to: toPoint)
            context.strokePath()
        }

        // Draw joints
        for (point, confidence) in points {
            guard confidence >= minConfidence else { continue }

            let alpha = CGFloat(min(1.0, confidence / 0.5)) // Fade low-confidence joints
            let fillRect = CGRect(
                x: point.x - jointRadius,
                y: point.y - jointRadius,
                width: jointRadius * 2,
                height: jointRadius * 2
            )

            // White fill
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
            context.fillEllipse(in: fillRect)

            // Colored border
            context.setStrokeColor(CGColor(red: 0.3, green: 0.7, blue: 1, alpha: alpha))
            context.setLineWidth(max(1, jointRadius / 4))
            context.strokeEllipse(in: fillRect)
        }
    }

    // MARK: - Club Trail Drawing

    /// Draw club trail with progressive reveal — only shows trail up to currentFrameIndex.
    /// Matches the playback view's behavior where the trail grows as the swing progresses.
    private func drawClubTrail(in context: CGContext, currentFrameIndex: Int, currentTime: TimeInterval) {
        // Filter trail points to only those visible at this frame (progressive reveal)
        let visiblePoints = clubTrailPoints.filter {
            Self.isRevealed($0, currentFrameIndex: currentFrameIndex, currentTime: currentTime)
        }
        guard visiblePoints.count >= 2 else { return }

        let trailWidth: CGFloat = max(2, outputSize.width / 400)
        let glowWidth = trailWidth + 4

        // Build color-segmented paths from visible points
        var currentColor = visiblePoints[0].color
        var currentPath = CGMutablePath()
        currentPath.move(to: visiblePoints[0].point)

        func strokeCurrentSegment() {
            guard !currentPath.isEmpty else { return }
            // Glow
            context.saveGState()
            context.setStrokeColor(currentColor.copy(alpha: 0.4) ?? currentColor)
            context.setLineWidth(glowWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(currentPath)
            context.strokePath()
            context.restoreGState()
            // Core
            context.setStrokeColor(currentColor)
            context.setLineWidth(trailWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(currentPath)
            context.strokePath()
        }

        for i in 1..<visiblePoints.count {
            let point = visiblePoints[i]

            if point.afterGap {
                // The club head was not seen since the point before (its mark was on the
                // picture's border, or it was not found): the line stops there and starts again here
                strokeCurrentSegment()
                currentPath = CGMutablePath()
                currentPath.move(to: point.point)
                currentColor = point.color
                continue
            }

            if !Self.colorsEqual(currentColor, point.color) {
                // Color changed — stroke current segment and start new one
                strokeCurrentSegment()
                currentPath = CGMutablePath()
                // Overlap by 1 point for seamless join
                currentPath.move(to: visiblePoints[i - 1].point)
                currentColor = point.color
            }

            currentPath.addLine(to: point.point)
        }

        // Stroke final segment
        strokeCurrentSegment()

        // Draw tip marker at trail end
        if let lastPoint = visiblePoints.last {
            let markerRadius: CGFloat = max(3, outputSize.width / 250)
            let markerRect = CGRect(
                x: lastPoint.point.x - markerRadius,
                y: lastPoint.point.y - markerRadius,
                width: markerRadius * 2,
                height: markerRadius * 2
            )
            context.setFillColor(lastPoint.color)
            context.fillEllipse(in: markerRect)
        }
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

    private func drawWatermark(in context: CGContext) {
        let padding: CGFloat = 16
        let fontSize: CGFloat = max(14, outputSize.width / 80)

        let text = config.watermarkText as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.6)
        ]

        let textSize = text.size(withAttributes: attributes)
        let x = outputSize.width - textSize.width - padding
        let y = outputSize.height - textSize.height - padding

        // Draw using UIGraphicsPushContext (allows NSString drawing in CGContext)
        UIGraphicsPushContext(context)
        text.draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
        UIGraphicsPopContext()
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

    /// Build the full club trail as colored CGPath segments using Catmull-Rom splines.
    /// This matches the visual quality of ClubTrailOverlayView's playback rendering.
    private static func buildClubTrailSegments(
        analysisResult: SwingAnalysisResult,
        videoFrame: CGRect,
        videoSize: CGSize,
        impactFrame: Int?
    ) -> [ColoredPathSegment] {
        // Collect club head positions from all analyzed frames
        let sortedFrames = analysisResult.frames.sorted { $0.key < $1.key }
        var trailPoints: [(frameIndex: Int, point: CGPoint, phase: SwingPhase?)] = []

        for (frameIndex, frameData) in sortedFrames {
            guard let club = frameData.club,
                  let clubHead = club.clubHead
            else { continue }

            // Club head center in normalized coordinates (0-1)
            let center = clubHead.center

            // Convert to pixel coordinates in the output space
            let pixelX = videoFrame.origin.x + center.x * videoFrame.width
            let pixelY = videoFrame.origin.y + center.y * videoFrame.height

            trailPoints.append((
                frameIndex: frameIndex,
                point: CGPoint(x: pixelX, y: pixelY),
                phase: frameData.phase?.phase
            ))
        }

        guard trailPoints.count >= 2 else { return [] }

        // Find phase transition indices
        let topFrame = findTopFrame(in: trailPoints)
        let effectiveImpact = impactFrame ?? findImpactFromVelocity(in: trailPoints, topIndex: topFrame)

        // Split points into colored segments based on swing phase
        var segments: [ColoredPathSegment] = []
        var currentColor: CGColor = SwingPhase.toeUp.trailColor // Backswing cyan
        var currentPoints: [CGPoint] = []

        for tp in trailPoints {
            let newColor: CGColor = if let phase = tp.phase {
                phase.trailColor
            } else if let impact = effectiveImpact {
                // Fallback: green before top, red before impact, white after
                if tp.frameIndex <= (topFrame ?? impact) {
                    SwingPhase.toeUp.trailColor
                } else if tp.frameIndex <= impact {
                    SwingPhase.midDownswing.trailColor
                } else {
                    SwingPhase.followThrough.trailColor
                }
            } else {
                SwingPhase.toeUp.trailColor
            }

            // Check if color changed — start a new segment
            if !currentPoints.isEmpty, !colorsEqual(currentColor, newColor) {
                // Finish current segment
                if currentPoints.count >= 2 {
                    let path = buildCatmullRomPath(through: currentPoints)
                    segments.append(ColoredPathSegment(path: path, color: currentColor))
                }
                // Start new segment with overlap point for continuity
                if let lastPoint = currentPoints.last {
                    currentPoints = [lastPoint]
                }
                currentColor = newColor
            }

            currentPoints.append(tp.point)
        }

        // Finish last segment
        if currentPoints.count >= 2 {
            let path = buildCatmullRomPath(through: currentPoints)
            segments.append(ColoredPathSegment(path: path, color: currentColor))
        }

        return segments
    }

    /// Build trail points with frame indices for progressive reveal during export.
    /// Same data as buildClubTrailSegments but retains per-point frame index.
    static func buildClubTrailPoints(
        analysisResult: SwingAnalysisResult,
        videoFrame: CGRect,
        impactFrame: Int?,
        frameRate: Double
    ) -> [TrailPointExport] {
        let sortedFrames = analysisResult.frames.sorted { $0.key < $1.key }
        var points: [TrailPointExport] = []

        // With a found swing the export draws what the player draws: the path from takeaway to
        // just after impact, built by the same `ClubTrailProcessor`, each point at its frame's own
        // time. Without one it falls back to every club position in the clip, as before.
        if let swing = analysisResult.clubSwing {
            let raw = sortedFrames.compactMap { frameIndex, frameData -> ClubTrailProcessor.RawDetection? in
                guard let club = frameData.club, let head = club.clubHead else { return nil }
                return ClubTrailProcessor.RawDetection(
                    frameIndex: frameIndex, point: head.center, source: club.source, confidence: head.confidence
                )
            }
            let trail = ClubTrailProcessor.buildTrail(
                from: raw,
                takeawayFrame: swing.takeaway.frameIndex,
                impactFrame: swing.impact.frameIndex,
                fps: frameRate
            )
            // Coloured by speed, as on the swing's own screen and its tile (the owner, 20 Nov
            // 2026: one colouring everywhere). Until then a shared video was cyan back, yellow
            // down and green after.
            let times = trail.map { analysisResult.frames[$0.frameIndex]?.timestamp ?? Double($0.frameIndex) / max(frameRate, 1) }
            let aspect = videoFrame.height > 0 ? videoFrame.width / videoFrame.height : 9.0 / 16.0
            let speeds = TrailColorScheme.relativeSpeeds(points: trail.map(\.point), times: times, aspect: aspect, afterGap: trail.map(\.afterGap))
            return trail.enumerated().map { index, trailPoint in
                let color = UIColor(TrailColorScheme.relativeSpeedColor(speeds[index])).cgColor
                return TrailPointExport(
                    frameIndex: trailPoint.frameIndex,
                    point: CGPoint(
                        x: videoFrame.origin.x + trailPoint.point.x * videoFrame.width,
                        y: videoFrame.origin.y + trailPoint.point.y * videoFrame.height
                    ),
                    color: color,
                    time: analysisResult.frames[trailPoint.frameIndex]?.timestamp,
                    afterGap: trailPoint.afterGap
                )
            }
        }

        let topFrame = sortedFrames.first(where: { $0.value.phase?.phase == .top })?.key

        for (frameIndex, frameData) in sortedFrames {
            guard let club = frameData.club,
                  let clubHead = club.clubHead else { continue }

            let center = clubHead.center
            let pixelX = videoFrame.origin.x + center.x * videoFrame.width
            let pixelY = videoFrame.origin.y + center.y * videoFrame.height

            let color: CGColor = if let phase = frameData.phase?.phase {
                phase.trailColor
            } else if let impact = impactFrame {
                if frameIndex <= (topFrame ?? impact) {
                    SwingPhase.toeUp.trailColor
                } else if frameIndex <= impact {
                    SwingPhase.midDownswing.trailColor
                } else {
                    SwingPhase.followThrough.trailColor
                }
            } else {
                SwingPhase.toeUp.trailColor
            }

            points.append(TrailPointExport(
                frameIndex: frameIndex,
                point: CGPoint(x: pixelX, y: pixelY),
                color: color
            ))
        }

        return points
    }

    /// Compare two CGColors for equality
    private static func colorsEqual(_ a: CGColor, _ b: CGColor) -> Bool {
        guard let ac = a.components, let bc = b.components else { return false }
        guard ac.count == bc.count else { return false }
        for (av, bv) in zip(ac, bc) {
            if abs(av - bv) > 0.01 { return false }
        }
        return true
    }

    /// Find the frame index of the top-of-backswing position
    private static func findTopFrame(
        in points: [(frameIndex: Int, point: CGPoint, phase: SwingPhase?)]
    ) -> Int? {
        // Look for explicit top phase annotation
        for tp in points {
            if tp.phase == .top { return tp.frameIndex }
        }
        // Fallback: highest Y position (top of frame = top of backswing for right-handed)
        return points.min(by: { $0.point.y < $1.point.y })?.frameIndex
    }

    /// Find impact frame from velocity spike in club trail
    private static func findImpactFromVelocity(
        in points: [(frameIndex: Int, point: CGPoint, phase: SwingPhase?)],
        topIndex: Int?
    ) -> Int? {
        guard points.count >= 3 else { return nil }
        let startSearch = topIndex.flatMap { topIdx in
            points.firstIndex(where: { $0.frameIndex >= topIdx })
        } ?? points.count / 2

        var maxVelocity: CGFloat = 0
        var maxVelIdx: Int?

        for i in max(1, startSearch) ..< points.count {
            let dist = hypot(
                points[i].point.x - points[i - 1].point.x,
                points[i].point.y - points[i - 1].point.y
            )
            if dist > maxVelocity {
                maxVelocity = dist
                maxVelIdx = points[i].frameIndex
            }
        }
        return maxVelIdx
    }

    // MARK: - Catmull-Rom Spline

    /// Build a centripetal Catmull-Rom spline CGPath through the given points.
    /// Matches the implementation in ClubTrailOverlayView for visual parity.
    private static func buildCatmullRomPath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard points.count >= 2 else { return path }

        if points.count == 2 {
            path.move(to: points[0])
            path.addLine(to: points[1])
            return path
        }

        path.move(to: points[0])

        for i in 0 ..< points.count - 1 {
            let p0 = i > 0 ? points[i - 1] : points[i]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = i + 2 < points.count ? points[i + 2] : points[i + 1]

            let subdivisions = adaptiveSubdivisions(p0: p0, p1: p1, p2: p2, p3: p3)
            let segmentPoints = centripetalSegment(p0: p0, p1: p1, p2: p2, p3: p3, subdivisions: subdivisions)

            for point in segmentPoints {
                path.addLine(to: point)
            }
        }

        return path
    }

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
