// MARK: - SwingExportService.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Video export service using frame-by-frame rendering with Core Graphics.
// Renders per-frame overlays (skeleton, club trail splines, ball flight)
// matching playback quality — replacing the old CALayer approach.

import AVFoundation
import FlushedGolfCore
import LinkPresentation
import Photos
import SwiftUI
import VideoToolbox

// MARK: - SwingExportService

/// Service for exporting swing videos with visual overlays.
///
/// Uses AVAssetReader + AVAssetWriter with per-frame Core Graphics compositing
/// via `VideoOverlayCompositor`. This enables data-driven per-frame overlays
/// (skeleton, phase-colored club trail splines) that the old CALayer approach couldn't do.
@MainActor
@Observable
final class SwingExportService {
    // MARK: - State

    var isExporting = false
    var exportProgress: Double = 0
    var exportStage: ExportStage = .idle
    var lastExportURL: URL?
    var exportError: Error?

    enum ExportStage: String {
        case idle = ""
        case preparing = "Preparing..."
        case renderingOverlays = "Rendering overlays..."
        case encoding = "Encoding video..."
        case finalizing = "Finalizing..."
        case complete = "Complete"
    }

    // MARK: - Export Configuration

    struct ExportConfig: Sendable {
        // Output settings
        var aspectRatio: AspectRatio = .original
        var quality: Quality = .high

        // Overlay toggles
        var includeSkeleton: Bool = true
        var includeClubTrail: Bool = true
        var includeBallFlight: Bool = true
        var includePhaseMarkers: Bool = false
        var includeWatermark: Bool = true
        /// The plane lines from behind, as the review shows them (29 Nov 2026)
        var includePlaneLines: Bool = false
        /// Strobe Effect: the club heads, added as the swing plays and kept (`ReviewStrobe`)
        var strobe: StrobeSprites?
        /// For the plane's shoulder line: the trail shoulder is the right one for a right-hander
        var isLeftHanded: Bool = false

        // Styling
        var skeletonColor = UIColor(red: 0.08, green: 0.93, blue: 0.36, alpha: 1) // Flushed green
        var clubTrailColor: UIColor = .yellow
        var ballFlightColor: UIColor = .cyan
        var watermarkText: String = "Flushed Golf"

        /// Motion blur strength for cinematic export (0 = off, 1-100 = strength).
        /// Uses VTFrameProcessor ML motion blur when available.
        var motionBlurStrength: Int = 0

        /// Trim
        var trimRange: ClosedRange<Double>?

        enum AspectRatio: String, CaseIterable, Sendable {
            case original = "Original"
            case portrait9x16 = "9:16 (Stories/Reels)"
            case portrait9x16HD = "9:16 HD (Reels)"
            case square1x1 = "1:1 (Square)"
            case landscape16x9 = "16:9 (YouTube)"

            var size: CGSize? {
                switch self {
                case .original: nil
                case .portrait9x16: CGSize(width: 1080, height: 1920)
                case .portrait9x16HD: CGSize(width: 1440, height: 2560)
                case .square1x1: CGSize(width: 1080, height: 1080)
                case .landscape16x9: CGSize(width: 1920, height: 1080)
                }
            }
        }

        enum Quality: String, CaseIterable, Sendable {
            case high = "High"
            case medium = "Medium"
            case social = "Social Optimized"

            /// Target bitrate in bits per second
            var targetBitrate: Int {
                switch self {
                case .high: 25_000_000 // 25 Mbps
                case .medium: 15_000_000 // 15 Mbps
                case .social: 10_000_000 // 10 Mbps (Instagram optimal)
                }
            }

            /// Output frame rate
            var outputFrameRate: Float {
                switch self {
                case .high: 60.0
                case .medium: 30.0
                case .social: 30.0
                }
            }
        }

        static let `default` = Self()

    }

    // MARK: - Export Methods

    /// Export video with per-frame analysis overlays using AVAssetReader/Writer pipeline.
    ///
    /// This renders skeleton, club trail (Catmull-Rom splines), ball flight, and watermark
    /// onto each frame using Core Graphics, matching the playback visual quality.
    ///
    /// - Parameters:
    ///   - sourceURL: URL of the source video file
    ///   - analysisResult: Full swing analysis result with per-frame data
    ///   - config: Export configuration (aspect ratio, quality, overlay toggles)
    /// - Returns: URL of the exported MP4 file
    func exportVideo(
        sourceURL: URL,
        analysisResult: SwingAnalysisResult,
        config: ExportConfig = .default
    ) async throws -> URL {
        isExporting = true
        exportProgress = 0
        exportStage = .preparing
        exportError = nil

        defer {
            isExporting = false
            exportStage = .idle
        }

        do {
            let outputURL = try await performExport(
                sourceURL: sourceURL,
                analysisResult: analysisResult,
                config: config
            )
            lastExportURL = outputURL
            exportProgress = 1.0
            exportStage = .complete
            return outputURL
        } catch {
            exportError = error
            throw error
        }
    }

    // MARK: - Export Implementation

    /// Core export pipeline: AVAssetReader → VideoOverlayCompositor → AVAssetWriter.
    /// Loads source properties on the current actor, then dispatches the heavy
    /// frame-by-frame rendering loop to a background thread.
    private func performExport(
        sourceURL: URL,
        analysisResult: SwingAnalysisResult,
        config: ExportConfig
    ) async throws -> URL {
        // Load source asset properties (async, fine on MainActor)
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let sourceFrameRate = try await videoTrack.load(.nominalFrameRate)

        // Calculate video size after transform (handles portrait rotation)
        let transformedSize = naturalSize.applying(transform)
        let videoSize = CGSize(
            width: abs(transformedSize.width),
            height: abs(transformedSize.height)
        )

        let outputSize = config.aspectRatio.size ?? videoSize
        let outputFrameRate = config.quality.outputFrameRate
        let totalFrames = Int(CMTimeGetSeconds(duration) * Double(sourceFrameRate))

        exportProgress = 0.05

        // Determine time range (trimmed or full)
        let timeRange: CMTimeRange
        if let trim = config.trimRange {
            let startTime = CMTime(seconds: trim.lowerBound, preferredTimescale: 600)
            let endTime = CMTime(seconds: trim.upperBound, preferredTimescale: 600)
            timeRange = CMTimeRange(start: startTime, end: endTime)
        } else {
            timeRange = CMTimeRange(start: .zero, duration: duration)
        }

        // Initialize the per-frame overlay compositor (Sendable — safe to pass to background)
        let compositor = VideoOverlayCompositor(
            analysisResult: analysisResult,
            config: config,
            videoSize: videoSize,
            outputSize: outputSize,
            frameRate: Double(sourceFrameRate),
            totalFrames: totalFrames,
            sourceRotation: atan2(transform.b, transform.a)
        )

        exportProgress = 0.1
        exportStage = .renderingOverlays

        // Capture only Sendable values for the background task
        let capturedSourceURL = sourceURL
        let capturedOutputSize = outputSize
        let capturedOutputFrameRate = outputFrameRate
        let capturedSourceFrameRate = sourceFrameRate
        let capturedTimeRange = timeRange
        let capturedConfig = config

        // Use a stream to ferry progress updates back to MainActor without capturing self in detached task
        let (progressStream, progressContinuation) = AsyncStream<(Double, ExportStage?)>.makeStream()

        let exportTask = Task.detached {
            defer { progressContinuation.finish() }
            return try await Self.processFrames(
                sourceURL: capturedSourceURL,
                compositor: compositor,
                outputSize: capturedOutputSize,
                outputFrameRate: capturedOutputFrameRate,
                sourceFrameRate: capturedSourceFrameRate,
                timeRange: capturedTimeRange,
                config: capturedConfig
            ) { progress, stage in
                progressContinuation.yield((progress, stage))
            }
        }

        // Drain progress updates on MainActor concurrently
        let progressTask = Task {
            for await (progress, stage) in progressStream {
                self.exportProgress = progress
                if let stage { self.exportStage = stage }
            }
        }

        let outputURL = try await exportTask.value
        progressTask.cancel()
        return outputURL
    }

    /// Heavy frame-processing loop that runs off the main thread.
    /// Reads frames via AVAssetReader, composites overlays, writes via AVAssetWriter.
    private nonisolated static func processFrames(
        sourceURL: URL,
        compositor: VideoOverlayCompositor,
        outputSize: CGSize,
        outputFrameRate: Float,
        sourceFrameRate: Float,
        timeRange: CMTimeRange,
        config: ExportConfig,
        progressCallback: @Sendable (Double, ExportStage?) -> Void
    ) async throws -> URL {
        // Load asset and tracks in this non-isolated context (avoids Sendable issues)
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.noVideoTrack
        }

        // Set up AVAssetReader for video
        let reader = try AVAssetReader(asset: asset)
        let videoReaderSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let videoReaderOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: videoReaderSettings
        )
        videoReaderOutput.alwaysCopiesSampleData = false
        reader.timeRange = timeRange
        reader.add(videoReaderOutput)

        // Set up AVAssetWriter
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("swing_export_\(UUID().uuidString).mp4")

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        // Use HEVC on device (hardware encoder), fall back to H.264 on simulator
        let codec: AVVideoCodecType
        let compressionProperties: [String: Any]
        #if targetEnvironment(simulator)
        codec = .h264
        compressionProperties = [
            AVVideoAverageBitRateKey: config.quality.targetBitrate,
            AVVideoExpectedSourceFrameRateKey: outputFrameRate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
        #else
        codec = .hevc
        compressionProperties = [
            AVVideoAverageBitRateKey: config.quality.targetBitrate,
            AVVideoExpectedSourceFrameRateKey: outputFrameRate,
            AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel
        ]
        #endif

        let videoWriterSettings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(outputSize.width),
            AVVideoHeightKey: Int(outputSize.height),
            AVVideoCompressionPropertiesKey: compressionProperties
        ]

        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: videoWriterSettings
        )
        videoWriterInput.expectsMediaDataInRealTime = false

        let pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoWriterInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(outputSize.width),
                kCVPixelBufferHeightKey as String: Int(outputSize.height),
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
        )

        writer.add(videoWriterInput)

        // Set up audio passthrough (if audio track exists)
        var audioReaderOutput: AVAssetReaderTrackOutput?
        var audioWriterInput: AVAssetWriterInput?

        if Self.copiesSound, let audioTrack = try await asset.loadTracks(withMediaType: .audio).first {
            let audioOutput = AVAssetReaderTrackOutput(
                track: audioTrack,
                outputSettings: nil
            )
            reader.add(audioOutput)
            audioReaderOutput = audioOutput

            // Passthrough requires a sourceFormatHint for .mp4 container
            let audioFormatDescriptions = try await audioTrack.load(.formatDescriptions)
            let formatHint = audioFormatDescriptions.first
            let audioInput = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: nil,
                sourceFormatHint: formatHint
            )
            audioInput.expectsMediaDataInRealTime = false
            writer.add(audioInput)
            audioWriterInput = audioInput
        }

        // Start reading and writing
        guard reader.startReading() else {
            throw ExportError.exportFailed(
                reader.error ?? NSError(domain: "SwingExport", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to start reading"
                ])
            )
        }
        guard writer.startWriting() else {
            throw ExportError.exportFailed(
                writer.error ?? NSError(domain: "SwingExport", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to start writing"
                ])
            )
        }
        writer.startSession(atSourceTime: .zero)

        progressCallback(0.15, .encoding)

        // Calculate frame skip interval for output frame rate
        let frameSkip = max(1, Int(round(Double(sourceFrameRate) / Double(outputFrameRate))))
        let exportDuration = CMTimeGetSeconds(timeRange.duration)
        let expectedOutputFrames = max(1, Int(exportDuration * Double(outputFrameRate)))

        // Motion blur setup (VTFrameProcessor, iOS 26+ device only)
        // Use type-erased optional to avoid availability issues on the variable declaration.
        #if !targetEnvironment(simulator)
        var motionBlurApply: ((CVPixelBuffer?, CVPixelBuffer, CVPixelBuffer?, Int) async throws -> CVPixelBuffer)?
        if #available(iOS 26.0, *),
           config.motionBlurStrength > 0,
           VTMotionBlurService.isSupported {
            let blurService = VTMotionBlurService()
            try await blurService.prepare(width: Int(outputSize.width), height: Int(outputSize.height))
            let strength = config.motionBlurStrength
            motionBlurApply = { prev, current, next, str in
                try await blurService.applyBlur(previous: prev, current: current, next: next, strength: strength)
            }
        }
        #endif

        // Process video frames
        // Sliding window for motion blur: (previous, current, next) composited buffers
        var framesRead = 0
        var framesWritten = 0
        var previousComposited: CVPixelBuffer?
        var currentComposited: (buffer: CVPixelBuffer, pts: CMTime)?

        // Sound, when it is copied at all (`copiesSound`), is written alongside the picture, a
        // little at a time: a writer with two inputs keeps them in step, and fed all the video
        // first it stops taking video and waits for sound that was only due afterwards.
        var pendingAudio: CMSampleBuffer?
        var audioFinished = audioReaderOutput == nil || audioWriterInput == nil
        func writeAudio(upTo videoTime: CMTime?) async throws {
            guard !audioFinished, let audioOutput = audioReaderOutput, let audioInput = audioWriterInput else { return }
            while true {
                if pendingAudio == nil { pendingAudio = audioOutput.copyNextSampleBuffer() }
                guard let buffer = pendingAudio else {
                    audioInput.markAsFinished()
                    audioFinished = true
                    return
                }
                // Video times start at zero; the sound keeps the clip's own times
                let audioTime = CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(buffer), timeRange.start)
                if let videoTime, CMTimeCompare(audioTime, videoTime) > 0 { return }
                try await Self.waitUntilReady(audioInput, writer: writer)
                audioInput.append(buffer)
                pendingAudio = nil
            }
        }

        while let sampleBuffer = videoReaderOutput.copyNextSampleBuffer() {
            framesRead += 1

            // Skip frames to match output frame rate
            guard framesRead % frameSkip == 0 else { continue }

            // Compositing inside autoreleasepool (synchronous only — no await)
            let compositedBuffer: CVPixelBuffer? = autoreleasepool {
                guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return nil }
                let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                // The analysed frame on screen at this time, by the analysis's own frame times
                let seconds = CMTimeGetSeconds(pts)
                let sourceFrameIndex = compositor.frameIndex(at: seconds) ?? Int(seconds * Double(sourceFrameRate))
                return compositor.renderFrame(
                    sourceBuffer: pixelBuffer,
                    frameIndex: sourceFrameIndex,
                    timestamp: pts,
                    destinationPool: pixelBufferAdaptor.pixelBufferPool
                )
            }

            guard let compositedBuffer else { continue }

            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

            // Sliding window: write the PREVIOUS frame (which now has a "next" for blur)
            if let current = currentComposited {
                let outputPTS = CMTime(
                    value: CMTimeValue(framesWritten),
                    timescale: CMTimeScale(outputFrameRate)
                )

                var outputBuffer = current.buffer

                // Apply motion blur if enabled (OUTSIDE autoreleasepool — await is safe here)
                #if !targetEnvironment(simulator)
                if let applyBlur = motionBlurApply {
                    if let blurred = try? await applyBlur(
                        previousComposited, current.buffer, compositedBuffer,
                        config.motionBlurStrength
                    ) {
                        outputBuffer = blurred
                    }
                }
                #endif

                try await Self.waitUntilReady(videoWriterInput, writer: writer)
                pixelBufferAdaptor.append(outputBuffer, withPresentationTime: outputPTS)
                framesWritten += 1
                try await writeAudio(upTo: outputPTS)
            }

            previousComposited = currentComposited?.buffer
            currentComposited = (buffer: compositedBuffer, pts: pts)

            // Update progress periodically (every 10 frames to avoid flooding MainActor)
            if framesWritten % 10 == 0 {
                let frameProgress = Double(framesWritten) / Double(expectedOutputFrames)
                progressCallback(0.15 + frameProgress * 0.7, nil)
            }
        }

        // Write the final buffered frame (no "next" for blur — write as-is)
        if let current = currentComposited {
            let outputPTS = CMTime(
                value: CMTimeValue(framesWritten),
                timescale: CMTimeScale(outputFrameRate)
            )
            try await Self.waitUntilReady(videoWriterInput, writer: writer)
            pixelBufferAdaptor.append(current.buffer, withPresentationTime: outputPTS)
            framesWritten += 1
        }

        // Motion blur service teardown handled by closure deallocation (deinit calls endSession)

        videoWriterInput.markAsFinished()

        // Whatever sound is left after the last picture
        progressCallback(0.85, .finalizing)
        try await writeAudio(upTo: nil)

        progressCallback(0.90, .finalizing)

        // Finalize writing
        await writer.finishWriting()

        if let writerError = writer.error {
            throw ExportError.exportFailed(writerError)
        }

        guard writer.status == .completed else {
            throw ExportError.exportFailed(NSError(domain: "SwingExport", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Writer finished with status: \(writer.status.rawValue)"
            ]))
        }

        progressCallback(0.95, nil)
        return outputURL
    }

    // MARK: - Sharing Helpers

    /// Present native share sheet with rich preview
    func shareVideo(url: URL, thumbnail: UIImage? = nil, title: String = "My Golf Swing") {
        let itemSource = SwingVideoActivityItem(
            videoURL: url,
            thumbnail: thumbnail,
            title: title
        )

        let activityVC = UIActivityViewController(
            activityItems: [itemSource],
            applicationActivities: nil
        )

        activityVC.excludedActivityTypes = [
            .assignToContact,
            .addToReadingList,
            .openInIBooks
        ]

        activityVC.completionWithItemsHandler = { [weak self] _, completed, _, _ in
            if completed {
                self?.cleanupExportedFiles()
            }
        }

        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let rootVC = windowScene.keyWindow?.rootViewController {
            // Walk the presented VC chain to find the topmost non-dismissing controller
            var topVC = rootVC
            while let presented = topVC.presentedViewController, !presented.isBeingDismissed {
                topVC = presented
            }
            if let popover = activityVC.popoverPresentationController {
                popover.sourceView = topVC.view
                popover.sourceRect = CGRect(
                    x: topVC.view.bounds.midX,
                    y: topVC.view.bounds.maxY - 100,
                    width: 0,
                    height: 0
                )
                popover.permittedArrowDirections = .down
            }
            topVC.present(activityVC, animated: true)
        }
    }

    /// Adds the exported video to Photos. Asks for add-only access the first time; the old
    /// version called UISaveVideoAtPathToSavedPhotosAlbum with no completion and no
    /// NSPhotoLibraryAddUsageDescription, which crashes (18 Nov 2026). The Instagram, TikTok and
    /// WhatsApp buttons went the same day: Stories have needed a Meta app ID since January 2023,
    /// and the system share sheet reaches all three (owner's decision).
    func saveToPhotos(url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ExportError.photosNotAllowed }
        do {
            try await Self.addVideoToPhotos(url)
        } catch {
            throw ExportError.exportFailed(error)
        }
    }

    /// Off the main actor: Photos runs the change block on its own queue, and a block formed on
    /// the main actor trapped there (SIGTRAP on the simulator, 18 Nov 2026)
    @concurrent
    private nonisolated static func addVideoToPhotos(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    // MARK: - Cleanup

    /// Clean up temporary export files
    func cleanupExportedFiles() {
        let tempDir = FileManager.default.temporaryDirectory
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: tempDir,
                includingPropertiesForKeys: nil
            )
            for file in files where file.lastPathComponent.hasPrefix("swing_export_") {
                try? FileManager.default.removeItem(at: file)
            }
        } catch {
            // Cleanup failure is non-critical
        }
    }

    /// Clean up old export files (older than 1 hour)
    func cleanupOldExports() {
        let tempDir = FileManager.default.temporaryDirectory
        let oneHourAgo = Date().addingTimeInterval(-3600)

        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: tempDir,
                includingPropertiesForKeys: [.creationDateKey]
            )
            for file in files where file.lastPathComponent.hasPrefix("swing_export_") {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
                   let created = attrs[.creationDate] as? Date,
                   created < oneHourAgo {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        } catch {
            // Cleanup failure is non-critical
        }
    }
}

// MARK: - SwingVideoActivityItem

/// Custom activity item source for rich share sheet preview
final class SwingVideoActivityItem: NSObject, UIActivityItemSource {
    let videoURL: URL
    let thumbnail: UIImage?
    let title: String

    init(videoURL: URL, thumbnail: UIImage?, title: String) {
        self.videoURL = videoURL
        self.thumbnail = thumbnail
        self.title = title
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        videoURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        videoURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        title
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.originalURL = videoURL

        if let thumbnail {
            let provider = NSItemProvider(object: thumbnail)
            metadata.iconProvider = provider
            metadata.imageProvider = provider
        }

        return metadata
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        "public.mpeg-4"
    }
}

// MARK: - SwingExportService.ExportError

extension SwingExportService {
    /// Whether the clip's sound track is copied into the export. Off: with it the writer stops
    /// taking video and the export never finishes, for any clip that has sound (every Camera-app
    /// clip). Writing the sound in step with the picture (`writeAudio`) did not cure it; without
    /// the sound track the same clip exports in 32 s (15 Nov 2026). Clips recorded in the app
    /// have no sound track, so their exports were always silent.
    private nonisolated static let copiesSound = false

    /// Waits for the writer to take another frame. A writer that has failed never becomes ready:
    /// without the status check the export waited for ever and the share sheet with it (seen as a
    /// hang on the simulator, 15 Nov 2026).
    private nonisolated static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            guard writer.status == .writing else {
                throw ExportError.exportFailed(
                    writer.error ?? NSError(domain: "SwingExport", code: -3, userInfo: [
                        NSLocalizedDescriptionKey: "The video writer stopped (status \(writer.status.rawValue))"
                    ])
                )
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    enum ExportError: LocalizedError {
        case noVideoTrack
        case compositionFailed
        case exportSessionFailed
        case exportFailed(Error)
        case photosNotAllowed

        var errorDescription: String? {
            switch self {
            case .noVideoTrack:
                "No video track found"

            case .compositionFailed:
                "Failed to create composition"

            case .exportSessionFailed:
                "Failed to create export session"

            case let .exportFailed(error):
                "Export failed: \(error.localizedDescription)"

            case .photosNotAllowed:
                "Flushed Golf isn't allowed to add to Photos. Turn it on in Settings › Privacy › Photos."
            }
        }
    }
}
