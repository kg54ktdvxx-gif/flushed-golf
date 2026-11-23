@preconcurrency import AVFoundation
import FlushedGolfCore

// MARK: - Playback Control & Seeking

extension VideoPlayerViewModel {
    // MARK: - Playback Control (Delegating to PlaybackController)

    /// Toggle play/pause
    func togglePlayPause() {
        playbackController?.togglePlayback()
    }

    /// Start playback
    func play() {
        playbackController?.play()
    }

    /// Pause playback
    func pause() {
        playbackController?.pause()
    }

    /// Set playback rate (0.25x, 0.5x, 0.75x, 1.0x)
    func setPlaybackRate(_ rate: Float) {
        playbackController?.setPlaybackRate(rate)
    }

    // MARK: - Seeking (Delegating to PlaybackController)

    /// Seek to specific time with frame accuracy
    /// - Parameter time: Target time
    func seek(to time: CMTime) async {
        await playbackController?.seek(to: time)
    }

    /// Seek to specific frame number
    /// - Parameters:
    ///   - frameNumber: Target frame number
    ///   - frameRate: Video frame rate
    func seekToFrame(_ frameNumber: Int) async {
        await playbackController?.seek(toFrame: frameNumber)
    }

    /// Step forward one frame
    func stepForward() async {
        await playbackController?.stepForward()
    }

    /// Step backward one frame
    func stepBackward() async {
        await playbackController?.stepBackward()
    }

    /// Seek to percentage of video (0.0 to 1.0)
    func seekToPercentage(_ percentage: Double) async {
        let targetTime = CMTimeMultiplyByFloat64(duration, multiplier: percentage)
        await seek(to: targetTime)
    }

    // MARK: - Visible range

    /// The part of the clip the timeline shows, seconds: the found swing's review window, or the
    /// whole clip when there is none or the golfer asked for all of it. Nil until the clip's
    /// length is known.
    var visibleRange: ClosedRange<TimeInterval>? {
        let length = duration.seconds
        guard length.isFinite, length > 0 else { return nil }
        if !showsWholeClip, let swing = clubSwing {
            let window = swing.reviewWindow(clipDuration: length)
            if window.upperBound > window.lowerBound { return window }
        }
        return 0 ... length
    }

    /// Whether there is a found swing for the timeline to close in on
    var canShowSwingOnly: Bool {
        clubSwing != nil
    }

    /// Where `time` falls in a range, 0 at its start and 1 at its end; nil outside it
    nonisolated static func fraction(of time: TimeInterval, in range: ClosedRange<TimeInterval>) -> Double? {
        let length = range.upperBound - range.lowerBound
        guard length > 0, time >= range.lowerBound, time <= range.upperBound else { return nil }
        return (time - range.lowerBound) / length
    }

    /// Where the playhead is on the timeline, 0 to 1; nil when it is outside what the timeline shows
    var visibleFraction: Double? {
        guard let range = visibleRange else { return nil }
        let time = currentTime.seconds
        // Playback runs a frame or so past the end of the swing before it is sent back
        guard time >= range.lowerBound - 0.03, time <= range.upperBound + 0.03 else { return nil }
        return Self.fraction(of: min(max(time, range.lowerBound), range.upperBound), in: range)
    }

    /// Switches the timeline and the loop between the found swing and the whole clip. Closing in
    /// on the swing with the playhead somewhere else in the clip brings it to the swing's start.
    func toggleWholeClip() async {
        showsWholeClip.toggle()
        guard !showsWholeClip, let range = visibleRange,
              !PlaybackController.isInside(currentTime.seconds, range) else { return }
        await seek(to: CMTime(seconds: range.lowerBound, preferredTimescale: 60000))
    }

    /// Seeks to a place on the timeline, 0 to 1 across what it shows
    func seekToVisibleFraction(_ fraction: Double) async {
        guard let range = visibleRange else { return }
        let seconds = range.lowerBound + min(max(fraction, 0), 1) * (range.upperBound - range.lowerBound)
        await seek(to: CMTime(seconds: seconds, preferredTimescale: 60000))
    }

    // MARK: - Helper Methods

    /// Get current playback percentage (0.0 to 1.0)
    var playbackPercentage: Double {
        playbackController?.progress ?? 0
    }

    /// Format time as MM:SS.f
    func formatTime(_ time: CMTime) -> String {
        let totalSeconds = CMTimeGetSeconds(time)
        let minutes = Int(totalSeconds) / 60
        let seconds = Int(totalSeconds) % 60
        let fraction = Int((totalSeconds.truncatingRemainder(dividingBy: 1)) * 10)
        return String(format: "%02d:%02d.%d", minutes, seconds, fraction)
    }

    /// Get current frame number
    var currentFrameNumber: Int {
        playbackController?.currentFrameNumber ?? 0
    }

    /// Get total frame count
    var totalFrames: Int {
        playbackController?.totalFrameCount ?? 0
    }
}
