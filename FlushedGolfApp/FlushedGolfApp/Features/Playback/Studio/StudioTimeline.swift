// MARK: - StudioTimeline.swift

// FlushedGolf - Swing review workspace timeline
//
// Filmstrip scrubber with Address/Top/Impact/Finish marks, millisecond timecode with the frame number,
// and the transport row. Scrubbing snaps to a phase mark (with a tick of haptic feedback) when the
// finger passes within a few points of it, so the key positions are easy to land on frame-exactly.

import AVFoundation
import FlushedGolfCore
import SwiftUI

// MARK: - StudioPhaseMarker

struct StudioPhaseMarker: Identifiable {
    let phase: SwingPhase
    let timestamp: TimeInterval
    let fraction: CGFloat
    /// The first mark is the takeaway when the swing was found from the club: the last still
    /// moment before the club starts back. It was labelled ADDRESS, which is the stretch before it.
    var isTakeaway = false
    var id: Int { phase.rawValue }

    var title: String {
        if isTakeaway { return "TAKEAWAY" }
        return switch phase {
        case .address: "ADDRESS"
        case .top: "TOP"
        case .impact: "IMPACT"
        case .finish: "FINISH"
        default: phase.displayName.uppercased()
        }
    }

    var tint: Color {
        switch phase {
        case .top: AppColors.Studio.gold
        case .impact: AppColors.Studio.impact
        default: AppColors.Studio.textTertiary
        }
    }

    /// First frame of each of the four phases a golfer scrubs between, as a fraction of what the
    /// timeline shows (the found swing, or the whole clip). A phase outside it has no mark.
    @MainActor
    static func markers(for viewModel: VideoPlayerViewModel) -> [StudioPhaseMarker] {
        guard let range = viewModel.visibleRange else { return [] }
        let wanted: Set<SwingPhase> = [.address, .top, .impact, .finish]
        return viewModel.keyPhaseFrames
            .filter { wanted.contains($0.phase) }
            .compactMap { frame in
                VideoPlayerViewModel.fraction(of: frame.timestamp, in: range).map {
                    StudioPhaseMarker(
                        phase: frame.phase, timestamp: frame.timestamp, fraction: CGFloat($0),
                        isTakeaway: frame.phase == .address && viewModel.clubSwing != nil
                    )
                }
            }
    }
}

// MARK: - StudioTimeline

struct StudioTimeline: View {
    let viewModel: VideoPlayerViewModel
    let markers: [StudioPhaseMarker]
    let thumbnails: [UIImage]

    /// Marker the scrub is currently snapped to, so the haptic fires once on arrival
    @State private var snappedMarker: Int?

    /// The phase labels grow with the text size, to a limit: they share the strip's width, and
    /// `labelCentres` keeps them apart by their widths, which grow with them
    @ScaledMetric(relativeTo: .caption2) private var labelScale: CGFloat = 1
    private var cappedLabelScale: CGFloat { min(labelScale, 1.35) }

    private static let snapDistance: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            if !markers.isEmpty {
                phaseLabels
            }
            filmstrip
        }
    }

    // MARK: Phase labels

    private var phaseLabels: some View {
        GeometryReader { geo in
            let centres = Self.labelCentres(
                wanted: markers.map { geo.size.width * $0.fraction },
                widths: markers.map { Self.labelWidth($0.title) * cappedLabelScale },
                in: geo.size.width
            )
            ForEach(Array(markers.enumerated()), id: \.element.id) { index, marker in
                Button {
                    jump(to: marker)
                } label: {
                    Text(marker.title)
                        .font(.system(size: 10 * cappedLabelScale, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(marker.tint)
                        .frame(minWidth: 52 * cappedLabelScale, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: centres[index], y: 14)
                .accessibilityLabel("Jump to \(marker.title.lowercased())")
            }
        }
        .frame(height: 28)
    }

    /// Room a label takes: its text at this size and tracking, never less than the tap target
    nonisolated static func labelWidth(_ title: String) -> CGFloat {
        max(52, CGFloat(title.count) * 7.5 + 12)
    }

    /// Where each label is centred. Each wants to sit over its mark; on a long clip the swing is
    /// a few points wide and ADDRESS, TOP and IMPACT were drawn on top of each other. Labels that
    /// would overlap are moved apart just far enough, as a group centred where they wanted to be,
    /// and kept inside the strip. Order (left to right, as the marks are) is never changed.
    nonisolated static func labelCentres(wanted: [CGFloat], widths: [CGFloat], in total: CGFloat) -> [CGFloat] {
        guard !wanted.isEmpty, wanted.count == widths.count else { return wanted }
        var centres = wanted
        // Push each label right until it clears the one before
        for index in 1 ..< centres.count {
            centres[index] = max(centres[index], centres[index - 1] + (widths[index - 1] + widths[index]) / 2)
        }
        // That moved everything right of the first; share the movement so the group stays centred
        let moved = zip(centres, wanted).map { $0 - $1 }.reduce(0, +) / CGFloat(centres.count)
        centres = centres.map { $0 - moved }
        // Left to right again in case centring reopened an overlap, then keep the row inside
        for index in 1 ..< centres.count {
            centres[index] = max(centres[index], centres[index - 1] + (widths[index - 1] + widths[index]) / 2)
        }
        // Keep the row inside the strip, moving only the labels that must move: in from the right
        // end, each clearing the one after; then in from the left. Shifting the whole row instead
        // let the left end push FINISH back out past the right (18 Nov 2026).
        let last = centres.count - 1
        centres[last] = min(centres[last], total - widths[last] / 2)
        for index in stride(from: last - 1, through: 0, by: -1) {
            centres[index] = min(centres[index], centres[index + 1] - (widths[index] + widths[index + 1]) / 2)
        }
        centres[0] = max(centres[0], widths[0] / 2)
        for index in 1 ..< centres.count {
            centres[index] = max(centres[index], centres[index - 1] + (widths[index - 1] + widths[index]) / 2)
        }
        return centres
    }

    // MARK: Filmstrip

    private var filmstrip: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                frames
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                ForEach(markers) { marker in
                    Rectangle()
                        .fill(marker.tint)
                        .frame(width: 2, height: geo.size.height + 6)
                        .offset(x: width * marker.fraction - 1)
                }

                // Playhead; not drawn while the frame on screen is outside what the strip shows
                if let fraction = viewModel.visibleFraction {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(AppColors.Studio.textPrimary)
                        .frame(width: 3, height: geo.size.height + 12)
                        .overlay(RoundedRectangle(cornerRadius: 1.5).strokeBorder(.black.opacity(0.5), lineWidth: 1))
                        .offset(x: width * fraction - 1.5)
                }
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in scrub(to: value.location.x, width: width) }
                    .onEnded { _ in snappedMarker = nil }
            )
        }
        .frame(height: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("Frame \(viewModel.displayFrameNumber) of \(viewModel.totalFrames)")
        .accessibilityAdjustableAction { direction in
            Task {
                switch direction {
                case .increment: await viewModel.stepForward()
                case .decrement: await viewModel.stepBackward()
                @unknown default: break
                }
            }
        }
    }

    @ViewBuilder
    private var frames: some View {
        if thumbnails.isEmpty {
            AppColors.Studio.surfaceRaised
        } else {
            HStack(spacing: 2) {
                ForEach(thumbnails.indices, id: \.self) { index in
                    Image(uiImage: thumbnails[index])
                        .resizable()
                        .scaledToFill()
                        // minHeight 0 as well: without it a portrait thumbnail filled to the
                        // strip's width reported its own height (about 80 pt) and the strip ran
                        // over the timecode under it
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                        .opacity(0.72)
                }
            }
            .background(AppColors.Studio.surfaceRaised)
        }
    }

    // MARK: Actions

    private func scrub(to x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        viewModel.pause()

        if let marker = markers.first(where: { abs(width * $0.fraction - x) < Self.snapDistance }) {
            if snappedMarker != marker.id {
                snappedMarker = marker.id
                UISelectionFeedbackGenerator().selectionChanged()
            }
            Task { await viewModel.seek(to: .showingFrame(at: marker.timestamp)) }
            return
        }

        snappedMarker = nil
        let fraction = Double(min(max(x / width, 0), 1))
        Task { await viewModel.seekToVisibleFraction(fraction) }
    }

    private func jump(to marker: StudioPhaseMarker) {
        viewModel.pause()
        UISelectionFeedbackGenerator().selectionChanged()
        Task { await viewModel.seek(to: .showingFrame(at: marker.timestamp)) }
    }
}

// MARK: - StudioRangeSwitch

/// Switches the timeline between the found swing and the whole clip. It says where a tap goes,
/// with the magnifier a zoom control carries everywhere else.
struct StudioRangeSwitch: View {
    let viewModel: VideoPlayerViewModel

    var body: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            Task { await viewModel.toggleWholeClip() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: viewModel.showsWholeClip ? "plus.magnifyingglass" : "minus.magnifyingglass")
                    .font(.caption2.weight(.bold))
                Text(viewModel.showsWholeClip ? "SWING" : "WHOLE CLIP")
                    .font(.caption2.weight(.bold))
                    .tracking(0.5)
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundStyle(AppColors.Studio.textSecondary)
            .padding(.horizontal, 10)
            .frame(minHeight: 24)
            .background(AppColors.Studio.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
            // A 44 pt target without making the timecode line taller
            .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(viewModel.showsWholeClip ? "Show the swing only" : "Show the whole clip")
        .accessibilityIdentifier("timeline.rangeSwitch")
    }
}

// MARK: - StudioTransport

struct StudioTransport: View {
    let viewModel: VideoPlayerViewModel
    @Binding var playbackSpeed: Double

    private static let speeds: [Float] = [0.25, 0.5, 0.75, 1.0]

    var body: some View {
        HStack {
            Button(action: cycleSpeed) {
                Text(Self.speedLabel(viewModel.playbackRate))
                    .font(.footnote.weight(.bold))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(AppColors.Studio.textPrimary)
                    .frame(minWidth: 48, minHeight: 36)
                    .background(AppColors.Studio.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.1)))
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback speed \(Self.speedLabel(viewModel.playbackRate))")
            .accessibilityHint("Changes to the next speed")

            Spacer()

            Button { viewModel.isLooping.toggle() } label: {
                plainIcon("repeat", tint: viewModel.isLooping ? AppColors.Studio.accent : AppColors.Studio.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Loop")
            .accessibilityValue(viewModel.isLooping ? "On" : "Off")

            Spacer()

            Button { Task { await viewModel.stepBackward() } } label: {
                filledIcon("backward.frame.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back one frame")

            Spacer()

            Button { viewModel.togglePlayPause() } label: {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AppColors.Studio.ground)
                    .frame(width: 56, height: 56)
                    .background(AppColors.Studio.textPrimary, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.isPlaying ? "Pause" : "Play")

            Spacer()

            Button { Task { await viewModel.stepForward() } } label: {
                filledIcon("forward.frame.fill")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Forward one frame")

        }
        .frame(height: 56)
    }

    private func filledIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(AppColors.Studio.textPrimary)
            .frame(width: 44, height: 44)
            .background(AppColors.Studio.surface, in: Circle())
            .contentShape(Circle())
    }

    private func plainIcon(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    private func cycleSpeed() {
        let current = viewModel.playbackRate
        let next = Self.speeds.first(where: { $0 > current + 0.001 }) ?? Self.speeds[0]
        viewModel.setPlaybackRate(next)
        playbackSpeed = Double(next)
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// 0.25 → "¼×"
    static func speedLabel(_ rate: Float) -> String {
        switch rate {
        case 0.25: "¼×"
        case 0.5: "½×"
        case 0.75: "¾×"
        case 1.0: "1×"
        default: String(format: "%.2g×", rate)
        }
    }
}

// MARK: - FilmstripThumbnails

/// Evenly spaced frames for the filmstrip, from the part of the clip the timeline shows.
/// Generated once per swing and range.
@MainActor
@Observable
final class FilmstripThumbnails {
    private(set) var images: [UIImage] = []
    @ObservationIgnored private var loadedURL: URL?
    @ObservationIgnored private var loadedRange: ClosedRange<TimeInterval>?

    /// - Parameter range: The seconds of the clip to take the frames from; nil for all of it
    func load(url: URL, range: ClosedRange<TimeInterval>? = nil, count: Int = 8) async {
        // Marked loaded only once the images are in, so a cancelled first load is retried
        guard loadedURL != url || loadedRange != range else { return }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 200)
        // A filmstrip cell does not need the exact frame; a tolerance makes generation much faster
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return }
        let start = min(max(range?.lowerBound ?? 0, 0), duration.seconds)
        let end = min(max(range?.upperBound ?? duration.seconds, start), duration.seconds)

        var result: [UIImage] = []
        for index in 0 ..< count {
            let seconds = start + (end - start) * (Double(index) + 0.5) / Double(count)
            guard !Task.isCancelled else { return }
            do {
                let (cgImage, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
                result.append(UIImage(cgImage: cgImage))
            } catch {
                AppLog.processing.debug("Filmstrip frame \(index) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard !result.isEmpty else { return }
        images = result
        loadedURL = url
        loadedRange = range
    }
}
