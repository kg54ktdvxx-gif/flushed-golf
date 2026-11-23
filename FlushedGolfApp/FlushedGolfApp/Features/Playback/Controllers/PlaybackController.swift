// MARK: - PlaybackController.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Focused controller for AVPlayer playback operations.
// Extracted from VideoPlayerViewModel for better separation of concerns.

@preconcurrency import AVFoundation
import Foundation
import OSLog

private let playbackLogger = Logger(subsystem: "com.flushedgolf.app", category: "Playback")

// MARK: - PlaybackController

/// Manages AVPlayer playback operations including play/pause, seeking, and rate control.
@MainActor
@Observable
final class PlaybackController {
    // MARK: - Properties

    /// The AVPlayer instance
    private(set) var player: AVPlayer

    /// Current playback time
    var currentTime: CMTime = .zero

    /// Total video duration
    var duration: CMTime = .zero

    /// Whether video is currently playing
    private(set) var isPlaying = false

    /// Current playback rate (0.25x, 0.5x, 0.75x, 1.0x)
    var playbackRate: Float = 1.0 {
        didSet {
            if isPlaying {
                player.rate = playbackRate
            }
        }
    }

    /// Whether player is ready to play
    private(set) var isReadyToPlay = false

    /// Error message if playback fails
    var errorMessage: String?

    /// Whether video should loop
    var isLooping = true

    /// The part of the clip playback stays inside, seconds: the swing, when the player is showing
    /// only that. Playing past its end goes back to its start (or stops there when not looping),
    /// and Play from outside it starts at its beginning. Nil plays the whole clip.
    var loopRange: ClosedRange<TimeInterval>?

    /// Set while a jump back to the start of `loopRange` is under way, so the time observer does
    /// not start a second one
    @ObservationIgnored
    private var isRewinding = false

    /// Player volume (0.0 to 1.0)
    var volume: Float = 1.0 {
        didSet {
            player.volume = volume
        }
    }

    /// Whether player is muted
    var isMuted = false {
        didSet {
            player.isMuted = isMuted
        }
    }

    /// Video display size (after rotation transform)
    private(set) var videoSize: CGSize = .zero

    /// Video natural size (before rotation)
    private(set) var videoNaturalSize: CGSize = .zero

    /// Video frame rate
    let frameRate: Double

    // MARK: - Private Properties

    @ObservationIgnored
    private var timeObserver: Any?

    @ObservationIgnored
    private var endObserver: NSObjectProtocol?

    @ObservationIgnored
    private let videoURL: URL

    /// Callback for time updates (for haptics, overlays, etc.)
    var onTimeUpdate: ((CMTime) -> Void)?

    /// Callback when video reaches the end (for voice summary, etc.)
    var onVideoEnded: (() -> Void)?

    // MARK: - Computed Properties

    /// Current frame number based on playback position
    var currentFrameNumber: Int {
        guard frameRate > 0 else { return 0 }
        return Int(currentTime.seconds * frameRate)
    }

    /// Total frame count
    var totalFrameCount: Int {
        guard frameRate > 0 else { return 0 }
        return Int(duration.seconds * frameRate)
    }

    /// Playback progress (0.0 to 1.0)
    var progress: Double {
        guard duration.seconds > 0 else { return 0 }
        return currentTime.seconds / duration.seconds
    }

    // MARK: - Initialization

    init(videoURL: URL, frameRate: Double) {
        self.videoURL = videoURL
        self.frameRate = frameRate

        let asset = AVURLAsset(url: videoURL)
        let playerItem = AVPlayerItem(asset: asset)
        self.player = AVPlayer(playerItem: playerItem)

        setupTimeObserver()
        setupLoopObserver()

        Task {
            await loadAssetMetadata()
        }
    }

    // Swift 6 deinit is nonisolated — MainActor.assumeIsolated crashes if
    // deallocation happens on a background thread. All cleanup handled by cleanup().

    /// Clean up observers and stop playback. Call from SwiftUI lifecycle (.onDisappear)
    /// or before releasing this controller.
    func cleanup() {
        if let observer = timeObserver {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player.pause()
    }

    // MARK: - Playback Control

    /// Start playback
    func play() {
        if let range = activeLoopRange, !Self.isInside(currentTime.seconds, range) {
            // Stepped or stopped outside the swing: Play shows the swing again from its start
            isPlaying = true
            rewind(to: range.lowerBound)
            return
        }
        player.rate = playbackRate
        isPlaying = true
        playbackLogger.debug("▶️ Play at rate \(self.playbackRate)")
    }

    /// `loopRange` cut off at the end of the clip, once the clip's length is known
    private var activeLoopRange: ClosedRange<TimeInterval>? {
        guard let loopRange else { return nil }
        let length = duration.seconds
        guard length.isFinite, length > 0 else { return loopRange }
        let end = min(loopRange.upperBound, length)
        guard end > loopRange.lowerBound else { return nil }
        return loopRange.lowerBound ... end
    }

    /// Whether playback at `time` is still inside the range: from its start up to, not
    /// including, its end
    nonisolated static func isInside(_ time: TimeInterval, _ range: ClosedRange<TimeInterval>) -> Bool {
        // A seek lands within a frame of where it was aimed
        time >= range.lowerBound - 0.02 && time < range.upperBound
    }

    /// Jumps to `seconds` and carries on playing if playback was not paused meanwhile
    private func rewind(to seconds: TimeInterval) {
        guard !isRewinding else { return }
        isRewinding = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.seek(to: CMTime(seconds: seconds, preferredTimescale: 60000))
            self.isRewinding = false
            if self.isPlaying { self.player.rate = self.playbackRate }
        }
    }

    /// Pause playback
    func pause() {
        player.pause()
        isPlaying = false
        playbackLogger.debug("⏸️ Pause")
    }

    /// Toggle play/pause
    func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    /// Seek to specific time
    func seek(to time: CMTime) async {
        await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = time
        // CRITICAL: Immediately notify listener so overlays update without waiting for next periodic callback
        onTimeUpdate?(time)
    }

    /// Seek to specific frame, counted as time × frame rate. Aims at the middle of that frame's
    /// slot: aiming at its start, rounded to 1/600 s, could land a fraction before it, and the
    /// frame number worked out from the time was then one short.
    func seek(toFrame frame: Int) async {
        guard frameRate > 0 else { return }
        let seconds = (Double(frame) + 0.5) / frameRate
        let time = CMTime(seconds: seconds, preferredTimescale: 60000)
        await seek(to: time)
    }

    /// Step forward one frame
    func stepForward() async {
        await step(by: 1)
    }

    /// Step backward one frame
    func stepBackward() async {
        await step(by: -1)
    }

    /// Steps by the video's own frames. A step used to be a seek to (frame number ± 1) / frame
    /// rate, which assumes evenly spaced frames: on a Camera-app slow-motion clip (210.5 fps on
    /// average, frames 4.2 or 8.3 ms apart) the forward step landed back on the same frame and the
    /// button did nothing (seen 15 Nov 2026). The player item knows where its frames are.
    private func step(by count: Int) async {
        guard let item = player.currentItem else { return }
        guard count > 0 ? item.canStepForward : item.canStepBackward else {
            let target = currentFrameNumber + count
            guard target >= 0, target < totalFrameCount else { return }
            await seek(toFrame: target)
            return
        }
        if isPlaying { pause() }
        item.step(byCount: count)
        let time = item.currentTime()
        currentTime = time
        onTimeUpdate?(time)
    }

    /// Set playback rate
    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player.rate = rate
        }
    }

    // MARK: - Setup

    private func setupTimeObserver() {
        let interval = CMTime(value: 1, timescale: 60) // 60fps updates
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.isPlaying, !self.isRewinding, let range = self.activeLoopRange, time.seconds >= range.upperBound {
                    if self.isLooping {
                        self.rewind(to: range.lowerBound)
                    } else {
                        // Left at the end, so that the next Play starts the swing again
                        self.pause()
                        self.currentTime = time
                        self.onTimeUpdate?(time)
                    }
                    return
                }
                self.currentTime = time
                self.onTimeUpdate?(time)
            }
        }
    }

    private func setupLoopObserver() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }

                // Notify listener that video ended (for voice summary, etc.)
                self.onVideoEnded?()

                // Handle looping
                if self.isLooping {
                    let start = self.activeLoopRange?.lowerBound ?? 0
                    await self.seek(to: CMTime(seconds: start, preferredTimescale: 60000))
                    self.play()
                }
            }
        }
    }

    private func loadAssetMetadata() async {
        guard let item = player.currentItem else { return }
        let asset = item.asset

        let result: (duration: CMTime, size: CGSize, naturalSize: CGSize, isPlayable: Bool)? = await Task.detached {
            do {
                let duration = try await asset.load(.duration)
                let isPlayable = try await asset.load(.isPlayable)

                var size: CGSize = .zero
                var naturalSize: CGSize = .zero

                if let track = try await asset.loadTracks(withMediaType: .video).first {
                    let trackNaturalSize = try await track.load(.naturalSize)
                    let transform = try await track.load(.preferredTransform)
                    let rect = CGRect(origin: .zero, size: trackNaturalSize).applying(transform)
                    size = CGSize(width: abs(rect.width), height: abs(rect.height))
                    naturalSize = trackNaturalSize
                }

                return (duration, size, naturalSize, isPlayable)
            } catch {
                playbackLogger.error("Failed to load asset: \(error.localizedDescription)")
                return nil
            }
        }.value

        if let result, result.isPlayable {
            self.duration = result.duration
            self.videoSize = result.size
            self.videoNaturalSize = result.naturalSize
            self.isReadyToPlay = true
            playbackLogger
                .info("✅ Video ready: \(result.size.width)x\(result.size.height), \(result.duration.seconds)s")
        } else {
            errorMessage = "Failed to load video"
        }
    }
}

// MARK: - Asking a player for the frame at a moment

extension CMTime {
    /// A fifth of a millisecond: far less than one frame at 240 frames a second (4.2 ms)
    static let frameNudge: TimeInterval = 0.0002

    /// The time to ask a player for so that it shows the frame at `seconds`.
    ///
    /// A player asked for a time shows the frame that time falls in. A frame's own time, rounded
    /// before asking, can come out a hair before it, and the frame before is shown. Jumps to the
    /// timeline's marks rounded to 1/600 s; the app's clips kept their frame times to 1/600 s
    /// too until 22 Nov 2026, so the two agreed, and Camera-app clips never did. The clips now
    /// keep the camera's own times (`RollingSwingRecorder.frameTimeScale`). So the time asked for
    /// is kept to a millionth of a second and set a fifth of a millisecond inside the frame.
    static func showingFrame(at seconds: TimeInterval) -> CMTime {
        CMTime(seconds: seconds + frameNudge, preferredTimescale: 1_000_000)
    }
}

