import AVFoundation
import FlushedGolfCore
import SwiftUI

// MARK: - StrikeSequence

/// The strike, close up: the frames from just before the club reaches the ball to the ball
/// leaving, each cut out tight around the ball.
///
/// The ball's place is where the club head sat at address (`SwingFinder.Swing.address`) and the
/// moment is the swing's impact, which comes from the strike's sound when the clip has it. At 240
/// frames a second that is a dozen frames; at 30 it is one or two, and the view says so.
/// First version, 17 Nov 2026, from the sheets impact was read off by eye on the Mac.
@MainActor
@Observable
final class StrikeSequence {
    struct Frame: Identifiable {
        /// Frames from impact: 0 is the frame nearest it, negative before
        let offset: Int
        let time: TimeInterval
        let image: CGImage
        var id: Int { offset }
    }

    private(set) var frames: [Frame] = []
    private(set) var isLoading = false
    private(set) var failed = false

    /// Frames kept before and after the one nearest impact
    static let before = 7
    static let after = 7
    /// The cut-out's side as a share of the picture's shorter side
    nonisolated static let cropShare: CGFloat = 0.24

    /// The square cut out of a picture `size` around `ball` (0…1), kept inside the picture
    nonisolated static func cropRect(ball: CGPoint, in size: CGSize, share: CGFloat = cropShare) -> CGRect {
        let side = (min(size.width, size.height) * share).rounded()
        let x = min(max(0, ball.x * size.width - side / 2), max(0, size.width - side))
        let y = min(max(0, ball.y * size.height - side / 2), max(0, size.height - side))
        return CGRect(x: x.rounded(), y: y.rounded(), width: side, height: side)
    }

    /// Which of `times` is nearest `impact`
    nonisolated static func nearest(to impact: TimeInterval, in times: [TimeInterval]) -> Int? {
        times.indices.min { abs(times[$0] - impact) < abs(times[$1] - impact) }
    }

    func load(url: URL, impact: TimeInterval, ball: CGPoint, frameRate: Double) async {
        guard frames.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let rate = frameRate > 0 ? frameRate : 240
        // Asked for a little more often than the frames come, so none is passed over where the
        // camera's frames are unevenly spaced; a frame given twice is kept once
        let step = 0.8 / rate
        let span = Double(Self.before + 2) / rate ... Double(Self.after + 2) / rate
        var found: [(time: TimeInterval, image: CGImage)] = []
        var time = impact - span.lowerBound
        while time <= impact + span.upperBound {
            if time >= 0, let result = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 6000)) {
                let actual = result.actualTime.seconds
                if !found.contains(where: { abs($0.time - actual) < 0.0005 }) {
                    let size = CGSize(width: result.image.width, height: result.image.height)
                    if let cut = result.image.cropping(to: Self.cropRect(ball: ball, in: size)) {
                        found.append((actual, cut))
                    }
                }
            }
            time += step
        }
        found.sort { $0.time < $1.time }
        guard let centre = Self.nearest(to: impact, in: found.map(\.time)) else {
            failed = true
            return
        }
        frames = found.enumerated().compactMap { index, frame in
            let offset = index - centre
            return (-Self.before ... Self.after).contains(offset) ? Frame(offset: offset, time: frame.time, image: frame.image) : nil
        }
        failed = frames.isEmpty
    }
}

// MARK: - StrikeSequenceView

struct StrikeSequenceView: View {
    let videoURL: URL
    let impact: TimeInterval
    let ball: CGPoint
    let frameRate: Double

    @State private var sequence = StrikeSequence()
    @State private var selected = 0
    /// The frame in view when a drag across the big picture began
    @State private var dragOrigin: Int?

    static let stripHeight: CGFloat = 60
    /// How far a finger moves across the big picture for each frame
    static let pointsPerFrame: CGFloat = 22

    /// Shows the frame at this offset from impact, held to the frames that exist.
    private func select(_ offset: Int) {
        guard let first = sequence.frames.first?.offset, let last = sequence.frames.last?.offset else { return }
        let held = min(max(offset, first), last)
        if held != selected { selected = held }
    }

    private var currentCaption: String {
        guard let frame = sequence.frames.first(where: { $0.offset == selected }) else { return "" }
        return Self.caption(offset: frame.offset, time: frame.time, impactFrameTime: impactFrameTime)
    }
    /// "Impact", "2 frames before", "3 frames after · 12 ms"
    static func caption(offset: Int, time: TimeInterval, impactFrameTime: TimeInterval) -> String {
        if offset == 0 { return "Impact" }
        let frames = abs(offset) == 1 ? "1 frame" : "\(abs(offset)) frames"
        let milliseconds = Int((abs(time - impactFrameTime) * 1000).rounded())
        return "\(frames) \(offset < 0 ? "before" : "after") · \(milliseconds) ms"
    }

    var body: some View {
        ZStack {
            Design.Palette.ground.ignoresSafeArea()
            VStack(spacing: 14) {
                if sequence.frames.isEmpty {
                    Spacer()
                    if sequence.failed {
                        Text("The frames around impact could not be read from this video.")
                            .font(.callout)
                            .foregroundStyle(Design.Palette.secondText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    } else {
                        ProgressView().tint(Design.Palette.text)
                    }
                    Spacer()
                } else {
                    content
                }
            }
            .padding(.top, 8)
        }
        .environment(\.colorScheme, .dark)
        .task { await sequence.load(url: videoURL, impact: impact, ball: ball, frameRate: frameRate) }
    }

    private var impactFrameTime: TimeInterval {
        sequence.frames.first { $0.offset == 0 }?.time ?? impact
    }

    @ViewBuilder
    private var content: some View {
        // The frame in view, as large as the screen is wide. It changes at once, with no slide,
        // so dragging back and forth shows the club coming into the ball and leaving it.
        if let frame = sequence.frames.first(where: { $0.offset == selected }) {
            Image(decorative: frame.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.tile, style: .continuous))
                .padding(.horizontal, 8)
                // The picture is what this screen is for: the words under it give way first
                .layoutPriority(1)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            let origin = dragOrigin ?? selected
                            dragOrigin = origin
                            select(origin + Int((value.translation.width / Self.pointsPerFrame).rounded()))
                        }
                        .onEnded { _ in dragOrigin = nil }
                )
                .accessibilityIdentifier("strike.frame")

            Text(Self.caption(offset: frame.offset, time: frame.time, impactFrameTime: impactFrameTime))
                .font(Design.TextStyle.headline)
                .monospacedDigit()
                .foregroundStyle(frame.offset == 0 ? Design.Palette.impact : Design.Palette.text)
                .accessibilityIdentifier("strike.caption")
        }

        // The whole sequence at once, across the width of the screen: the frame under the finger
        // is the frame in view.
        GeometryReader { geometry in
            let count = max(sequence.frames.count, 1)
            let cell = geometry.size.width / CGFloat(count)
            let index = sequence.frames.firstIndex { $0.offset == selected } ?? 0
            VStack(spacing: 5) {
                HStack(spacing: 0) {
                    ForEach(sequence.frames) { frame in
                        Image(decorative: frame.image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: cell, height: Self.stripHeight)
                            .clipped()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous)
                        .stroke(Design.Palette.playhead, lineWidth: 3)
                        .frame(width: cell + 4, height: Self.stripHeight + 8)
                        .offset(x: CGFloat(index) * cell - 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !sequence.frames.isEmpty else { return }
                        let touched = min(max(Int(value.location.x / cell), 0), sequence.frames.count - 1)
                        select(sequence.frames[touched].offset)
                    }
            )
        }
        .frame(height: Self.stripHeight + 10)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .sensoryFeedback(.selection, trigger: selected)
        .accessibilityElement()
        .accessibilityIdentifier("strike.strip")
        .accessibilityLabel("Frames around impact")
        .accessibilityValue(currentCaption)
        .accessibilityAdjustableAction { direction in
            select(selected + (direction == .increment ? 1 : -1))
        }

        Text("Slide across the frames to move the club through the ball")
            .font(.footnote)
            .foregroundStyle(Design.Palette.secondText)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            // The two notes share the screen with the picture: they grow to the first
            // accessibility size and hold, so neither is cut short
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .fixedSize(horizontal: false, vertical: true)

        Spacer(minLength: 0)
        // Always there: how much the strike shows depends on how the video was filmed
        Text(sequence.frames.count < 6
             ? "Only \(sequence.frames.count) frames around impact in this video. Film in Slo-mo (120 or 240 fps) to see the strike frame by frame."
             : Self.frameRateNote(frameRate: frameRate))
            .font(.caption)
            .foregroundStyle(Design.Palette.secondText)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("strike.note")
    }

    /// The small print under the strike: what this video's frame rate can show.
    static func frameRateNote(frameRate: Double) -> String {
        if frameRate >= 100 {
            return "Filmed at \(Int(frameRate.rounded())) frames a second. The strike is clearest on high frame rate video like this."
        }
        return "Filmed at \(Int(frameRate.rounded())) frames a second, so the club moves a long way between frames. The strike is clearest on high frame rate video: 120 or 240 fps (Slo-mo)."
    }
}
