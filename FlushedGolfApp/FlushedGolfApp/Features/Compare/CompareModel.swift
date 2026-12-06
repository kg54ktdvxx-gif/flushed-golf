// MARK: - CompareModel.swift

// FlushedGolf - Two swings on one clock
//
// Stage 5 of Docs/LONG_TERM_PLAN_2026-11-18.md. Until 18 Nov 2026 each loop sought both players
// and set their rates one after the other without waiting for the seeks, and a clip whose start
// fell before the shared start was played from 0 at once: the two drifted apart from the first
// loop. Now every start (play, and each loop) seeks both, waits, prerolls, and starts both
// against the same host-clock moment with `setRate(_:time:atHostTime:)`; a clip that starts
// later in the shared timeline is given a later host time. The playhead is read from that clock.

import AVFoundation
import FlushedGolfCore
import SwiftUI

// MARK: - CompareClip

enum CompareClip: CaseIterable {
    case primary, secondary

    /// Each swing's colour, on its path, its label and its numbers: this swing blue, the other
    /// gold. Until the redesign (19 Nov 2026) they were yellow and blue.
    var tint: Color {
        switch self {
        case .primary: Design.Palette.pathBack
        case .secondary: Design.Palette.top
        }
    }
}

// MARK: - CompareTimeline

/// Two clips on one timeline. Shared time is primary time; the secondary clip runs
/// `secondaryOffset` seconds ahead of it, so both reach impact together when both have one.
struct CompareTimeline: Equatable, Sendable {
    /// Seconds to add to a primary time to get the matching secondary time
    let secondaryOffset: Double
    let isSyncedAtImpact: Bool
    let primaryDuration: Double
    let secondaryDuration: Double

    /// - Parameters: impact times from each swing's found swing; nil where none was found
    init(primaryImpact: Double?, secondaryImpact: Double?, primaryDuration: Double, secondaryDuration: Double) {
        if let primaryImpact, let secondaryImpact {
            secondaryOffset = secondaryImpact - primaryImpact
            isSyncedAtImpact = true
        } else {
            secondaryOffset = 0
            isSyncedAtImpact = false
        }
        self.primaryDuration = max(0, primaryDuration)
        self.secondaryDuration = max(0, secondaryDuration)
    }

    /// From where either clip starts to where either ends, in shared time
    var range: ClosedRange<Double> {
        let start = min(0, -secondaryOffset)
        let end = max(primaryDuration, secondaryDuration - secondaryOffset)
        return start ... max(start + 0.1, end)
    }

    /// The clip's own time at a shared time: negative before the clip starts, past its duration
    /// after it ends
    func clipTime(_ clip: CompareClip, at position: Double) -> Double {
        switch clip {
        case .primary: position
        case .secondary: position + secondaryOffset
        }
    }

    func duration(of clip: CompareClip) -> Double {
        switch clip {
        case .primary: primaryDuration
        case .secondary: secondaryDuration
        }
    }

    /// The frame a clip shows at a shared time: its first frame before it starts, its last after
    /// it ends
    func shownTime(_ clip: CompareClip, at position: Double) -> Double {
        min(max(0, clipTime(clip, at: position)), duration(of: clip))
    }

    /// Shared seconds after `position` before the clip starts moving; 0 when it is already running
    func startDelay(_ clip: CompareClip, from position: Double) -> Double {
        max(0, -clipTime(clip, at: position))
    }

    /// Where playback starts after `elapsed` seconds of host clock at `rate`
    static func position(from start: Double, rate: Double, elapsed: Double) -> Double {
        start + max(0, elapsed) * rate
    }
}

// MARK: - CompareModel

@MainActor
@Observable
final class CompareModel {
    let primaryPlayer: AVPlayer
    let secondaryPlayer: AVPlayer

    private(set) var timeline: CompareTimeline
    private(set) var position: Double = 0
    private(set) var isPlaying = false
    private(set) var rate: Float = 0.5
    /// Both players can start; until then Play waits
    private(set) var isReady = false

    /// Each clip's club path, revealed by its own time; empty until loaded or when there is none
    private(set) var primaryPath: [VideoPlayerViewModel.ProcessedTrailPoint] = []
    private(set) var secondaryPath: [VideoPlayerViewModel.ProcessedTrailPoint] = []
    /// Width and height of each video as displayed (rotation applied)
    private(set) var primarySize: CGSize
    private(set) var secondarySize: CGSize

    let primaryImpact: Double?
    let secondaryImpact: Double?
    private let primarySwing: RecordedSwing
    private let secondarySwing: RecordedSwing
    private let frameDuration: Double

    /// Bumped by every start, pause and seek, so a start still waiting on its seeks gives up
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var clockTask: Task<Void, Never>?

    static let speeds: [Float] = [0.25, 0.5, 0.75, 1.0]

    init(primary: RecordedSwing, secondary: RecordedSwing) {
        primarySwing = primary
        secondarySwing = secondary
        primaryPlayer = AVPlayer(url: primary.videoURL)
        secondaryPlayer = AVPlayer(url: secondary.videoURL)
        for player in [primaryPlayer, secondaryPlayer] {
            player.isMuted = true
            // Required by setRate(_:time:atHostTime:)
            player.automaticallyWaitsToMinimizeStalling = false
            player.actionAtItemEnd = .pause
        }
        // The review's Sound setting (users' request, 5 Dec 2026): the first swing's sound only,
        // since two strikes at once would clash
        primaryPlayer.isMuted = !UserPreferences.shared.reviewSoundOn
        primaryImpact = Self.impactTime(of: primary)
        secondaryImpact = Self.impactTime(of: secondary)
        frameDuration = 1 / max(30, min(primary.frameRate, secondary.frameRate))
        primarySize = Self.fallbackSize(primary)
        secondarySize = Self.fallbackSize(secondary)
        // Known as soon as the swings are, so the screen never says "not lined up" while loading
        timeline = CompareTimeline(
            primaryImpact: primaryImpact, secondaryImpact: secondaryImpact,
            primaryDuration: 0, secondaryDuration: 0
        )
    }

    var range: ClosedRange<Double> { timeline.range }

    func prepare() async {
        let primaryURL = primarySwing.videoURL
        let secondaryURL = secondarySwing.videoURL
        async let primaryInfo = Self.videoInfo(primaryURL)
        async let secondaryInfo = Self.videoInfo(secondaryURL)
        let (first, second) = await (primaryInfo, secondaryInfo)
        primarySize = first.size ?? primarySize
        secondarySize = second.size ?? secondarySize
        timeline = CompareTimeline(
            primaryImpact: primaryImpact, secondaryImpact: secondaryImpact,
            primaryDuration: first.duration, secondaryDuration: second.duration
        )
        position = timeline.isSyncedAtImpact ? max(range.lowerBound, (primaryImpact ?? 0) - 0.8) : range.lowerBound
        await seekBoth(to: position)

        // Players report ready shortly after their items load
        for _ in 0 ..< 50 where !(primaryPlayer.status == .readyToPlay && secondaryPlayer.status == .readyToPlay) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        isReady = primaryPlayer.status == .readyToPlay && secondaryPlayer.status == .readyToPlay

        primaryPath = await Self.path(of: primarySwing, tint: CompareClip.primary.tint, size: primarySize)
        secondaryPath = await Self.path(of: secondarySwing, tint: CompareClip.secondary.tint, size: secondarySize)
    }

    func stop() {
        pause()
        clockTask?.cancel()
        clockTask = nil
    }

    // MARK: Playback

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard isReady, !isPlaying else { return }
        isPlaying = true
        let from = position >= range.upperBound - 0.02 ? range.lowerBound : position
        Task { await start(from: from) }
    }

    func pause() {
        generation += 1
        clockTask?.cancel()
        primaryPlayer.pause()
        secondaryPlayer.pause()
        guard isPlaying else { return }
        isPlaying = false
        // Settle both on the frame for the playhead, so the pause shows the same moment in both
        Task { await seekBoth(to: position) }
    }

    func cycleSpeed() {
        let next = Self.speeds.first(where: { $0 > rate + 0.001 }) ?? Self.speeds[0]
        rate = next
        if isPlaying {
            // Restart from here at the new speed, on one clock again
            Task { await start(from: position) }
        }
    }

    func scrub(to value: Double) {
        if isPlaying { pause() }
        position = min(max(value, range.lowerBound), range.upperBound)
        let target = position
        Task { await seekBoth(to: target) }
    }

    func step(by frames: Int) {
        scrub(to: position + Double(frames) * frameDuration)
    }

    func jumpToImpact() {
        guard timeline.isSyncedAtImpact, let impact = primaryImpact else { return }
        scrub(to: impact)
    }

    /// The time a clip shows now, for its path
    func shownTime(_ clip: CompareClip) -> Double {
        timeline.shownTime(clip, at: position)
    }

    // MARK: - Private

    private func player(_ clip: CompareClip) -> AVPlayer {
        clip == .primary ? primaryPlayer : secondaryPlayer
    }

    /// Seeks both, waits, prerolls, then starts both against one host-clock moment
    private func start(from start: Double) async {
        generation += 1
        let mine = generation
        clockTask?.cancel()
        primaryPlayer.pause()
        secondaryPlayer.pause()
        position = start

        await seekBoth(to: start)
        guard mine == generation, isPlaying else { return }
        for clip in CompareClip.allCases where player(clip).status == .readyToPlay {
            _ = await Self.preroll(player(clip), rate: rate)
        }
        guard mine == generation, isPlaying else { return }

        let clock = CMClockGetHostTimeClock()
        let hostStart = CMTimeAdd(CMClockGetTime(clock), CMTime(seconds: 0.06, preferredTimescale: 1_000_000_000))
        for clip in CompareClip.allCases {
            let delay = timeline.startDelay(clip, from: start) / Double(rate)
            let itemTime = CMTime.showingFrame(at: timeline.shownTime(clip, at: start))
            let hostTime = CMTimeAdd(hostStart, CMTime(seconds: delay, preferredTimescale: 1_000_000_000))
            player(clip).setRate(rate, time: itemTime, atHostTime: hostTime)
        }

        let startSeconds = hostStart.seconds
        let speed = Double(rate)
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, mine == self.generation, self.isPlaying else { return }
                let now = CMClockGetTime(clock).seconds
                let next = CompareTimeline.position(from: start, rate: speed, elapsed: now - startSeconds)
                if next >= self.range.upperBound - 0.005 {
                    // Loop: start both again from the shared start, on one clock again
                    await self.start(from: self.range.lowerBound)
                    return
                }
                if self.timeline.isSyncedAtImpact, let impact = self.primaryImpact, self.position < impact, next >= impact {
                    // How far apart the two pictures are at impact, for checking the sync
                    let first = self.primaryPlayer.currentTime().seconds - impact
                    let second = self.secondaryPlayer.currentTime().seconds - (self.secondaryImpact ?? 0)
                    appDebug(.playback, String(format: "Compare at impact: this %+.3f s, other %+.3f s, apart %.3f s (from %.2f)", first, second, abs(first - second), start))
                }
                self.position = next
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func seekBoth(to shared: Double) async {
        async let first: Bool = Self.seek(primaryPlayer, to: timeline.shownTime(.primary, at: shared))
        async let second: Bool = Self.seek(secondaryPlayer, to: timeline.shownTime(.secondary, at: shared))
        _ = await (first, second)
    }

    private static func seek(_ player: AVPlayer, to seconds: Double) async -> Bool {
        await withCheckedContinuation { continuation in
            player.seek(
                to: .showingFrame(at: seconds),
                toleranceBefore: .zero,
                toleranceAfter: .zero
            ) { finished in
                continuation.resume(returning: finished)
            }
        }
    }

    private static func preroll(_ player: AVPlayer, rate: Float) async -> Bool {
        await withCheckedContinuation { continuation in
            player.preroll(atRate: rate) { finished in
                continuation.resume(returning: finished)
            }
        }
    }

    private struct VideoInfo: Sendable {
        var duration: Double
        var size: CGSize?
    }

    private nonisolated static func videoInfo(_ url: URL) async -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let loaded = try? await track.load(.naturalSize, .preferredTransform)
        else { return VideoInfo(duration: duration.isFinite ? duration : 0) }
        let shown = loaded.0.applying(loaded.1)
        return VideoInfo(
            duration: duration.isFinite ? duration : 0,
            size: CGSize(width: abs(shown.width), height: abs(shown.height))
        )
    }

    /// Portrait unless the recorded resolution is clearly landscape; replaced once the video loads
    private static func fallbackSize(_ swing: RecordedSwing) -> CGSize {
        let size = swing.resolution
        guard size.width > 0, size.height > 0 else { return CGSize(width: 9, height: 16) }
        return CGSize(width: min(size.width, size.height), height: max(size.width, size.height))
    }

    /// The club path the review draws, in one colour, from the saved analysis
    private static func path(of swing: RecordedSwing, tint: Color, size: CGSize) async -> [VideoPlayerViewModel.ProcessedTrailPoint] {
        guard let data = swing.analysisCache else { return [] }
        let decoded = await Task.detached(priority: .userInitiated) { () -> (frames: [FrameData], swing: SwingFinder.Swing?)? in
            guard let result = try? JSONDecoder().decode(SwingAnalysisResult.self, from: data) else { return nil }
            return (result.frames.values.sorted { $0.frameIndex < $1.frameIndex }, result.clubSwing)
        }.value
        guard let decoded else { return [] }
        let clubs = decoded.frames.compactMap(\.club)
        // No path of a club cut off by the picture, as on the swing's own screen. (Until 23 Nov
        // 2026 Compare drew it: the rule of 22 Nov was never applied here.)
        if ClubInFrame.leaving(during: decoded.swing, clubs: clubs)?.hasPath == false { return [] }
        let detections = clubs.compactMap { detection -> ClubTrailProcessor.RawDetection? in
            guard let head = detection.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(
                frameIndex: detection.frameIndex, point: head.center,
                source: detection.source, confidence: head.confidence
            )
        }
        return VideoPlayerViewModel.trailPoints(
            detections: detections,
            takeawayFrame: decoded.swing?.takeaway.frameIndex,
            impactFrame: decoded.swing?.impact.frameIndex,
            analysed: decoded.frames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) },
            fps: swing.frameRate,
            aspect: size.width / max(size.height, 1),
            color: { _ in tint }
        )
    }

    /// Impact of the swing found from the club's own motion. Nil without one: the phase models'
    /// impact is wrong on three range clips in five, and since stage 2 (18 Nov 2026) no screen
    /// lines anything up on a guess.
    static func impactTime(of swing: RecordedSwing) -> Double? {
        // Only the found swing is decoded from the saved analysis, not its thousands of frames
        struct FoundSwing: Decodable { let clubSwing: SwingFinder.Swing? }
        guard let data = swing.analysisCache,
              let found = try? JSONDecoder().decode(FoundSwing.self, from: data).clubSwing
        else { return nil }
        return found.impact.time
    }
}
