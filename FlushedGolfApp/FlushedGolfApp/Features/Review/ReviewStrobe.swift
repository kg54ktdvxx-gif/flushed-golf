// MARK: - ReviewStrobe.swift

// FlushedGolf - Strobe Effect: real club heads added as the swing plays and kept to the end
//
// Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md. The owner (2 Dec 2026): "lets build this as a
// feature a user can enable in the swing analysis menu. Only avaiable for clips at 240fps. A new
// Icon will appear titled "Strobe effect" Users shoudl be able to export it as a shared video".
// The heads are made once per swing, in the background (`StrobePlan`, `StrobeCompositor` in Core),
// and drawn over the playing video and into the shared one.

import AVFoundation
import FlushedGolfCore
import SwiftUI

// MARK: - StrobeSprites

/// A swing's club heads, made once: drawn by the review and by the shared video
final class StrobeSprites: @unchecked Sendable {
    let sprites: [StrobeCompositor.Sprite]
    /// The upright picture's size in pixels, which the sprites' frames are in
    let size: CGSize

    init(sprites: [StrobeCompositor.Sprite], size: CGSize) {
        self.sprites = sprites
        self.size = size
    }

    /// Where a sprite goes in `rect`, the picture as shown (top-left origin)
    func place(_ sprite: StrobeCompositor.Sprite, in rect: CGRect) -> CGRect {
        let scale = rect.width / max(size.width, 1)
        return CGRect(
            x: rect.minX + sprite.frame.minX * scale, y: rect.minY + sprite.frame.minY * scale,
            width: sprite.frame.width * scale, height: sprite.frame.height * scale
        )
    }
}

// MARK: - ReviewStrobe

@MainActor
@Observable
final class ReviewStrobe {
    enum State: Equatable {
        case idle, making, ready, failed
    }

    /// Shown over the video
    var isOn = false
    private(set) var state: State = .idle
    private(set) var made: StrobeSprites?
    @ObservationIgnored private var making: Task<StrobeSprites?, Never>?

    /// Only for swings filmed at 240 frames a second (the owner: "Icon disappers and abilty to
    /// export if clip is not 240fps"), measured from the picture: a warm phone's 240 fps clip
    /// measures 225 to 240, so the line is drawn at 200 (`StrobePlan.Configuration`)
    nonisolated static func isAvailable(frameRate: Double, hasSwing: Bool) -> Bool {
        hasSwing && frameRate >= StrobePlan.Configuration().minimumFrameRate
    }

    /// The look of the owner's example: every frame the head was seen, at full strength
    nonisolated static var configuration: StrobePlan.Configuration { .review }

    nonisolated static var style: StrobeCompositor.Style { .review }

    /// The heads made for the last few swings, so swiping away and back, or sharing after
    /// watching, doesn't make them again (6 Dec 2026). Keyed by the video and the swing found, so
    /// an analysis done again makes them afresh. About 10 MB a swing.
    private static var recent: [String: StrobeSprites] = [:]
    private static var recentOrder: [String] = []
    private static let recentLimit = 4

    nonisolated static func key(videoURL: URL, analysis: SwingAnalysisResult) -> String {
        let swing = analysis.clubSwing
        return "\(videoURL.lastPathComponent)|\(swing?.takeaway.frameIndex ?? -1)|\(swing?.impact.frameIndex ?? -1)|\(analysis.frames.count)"
    }

    private static func remember(_ sprites: StrobeSprites, as key: String) {
        recent[key] = sprites
        recentOrder.removeAll { $0 == key }
        recentOrder.append(key)
        while recentOrder.count > recentLimit { recent[recentOrder.removeFirst()] = nil }
    }

    /// On or off; the first time on, the heads are made
    func toggle(videoURL: URL, frameRate: Double, analysis: @escaping () -> SwingAnalysisResult) {
        isOn.toggle()
        guard isOn, made == nil else { return }
        Task { _ = await prepare(videoURL: videoURL, frameRate: frameRate, analysis: analysis()) }
    }

    /// The heads, made once; nil when the swing can't have them
    func prepare(videoURL: URL, frameRate: Double, analysis: SwingAnalysisResult) async -> StrobeSprites? {
        if let made { return made }
        if let making { return await making.value }
        let key = Self.key(videoURL: videoURL, analysis: analysis)
        if let kept = Self.recent[key] {
            made = kept
            state = .ready
            return kept
        }
        guard let swing = analysis.clubSwing else {
            state = .failed
            return nil
        }
        state = .making
        let task = Task.detached(priority: .userInitiated) { () -> StrobeSprites? in
            let started = Date()
            let size = await Self.pictureSize(of: videoURL)
            guard size.width > 0 else {
                AppLog.processing.error("Strobe Effect: the video's size could not be read")
                return nil
            }
            let marks = StrobeCompositor.marks(from: analysis, aspect: size.width / size.height)
            switch StrobePlan.make(swing: swing, marks: marks, frameRate: frameRate, aspect: size.width / size.height, configuration: Self.configuration) {
            case let .failure(refusal):
                AppLog.processing.error("Strobe Effect: no plan (\(refusal.rawValue, privacy: .public)), \(marks.count, privacy: .public) marks")
                return nil
            case let .success(plan):
                do {
                    let result = try await StrobeCompositor.sprites(video: videoURL, plan: plan, style: Self.style)
                    // How long making takes on a phone, in the film log, which can be read off the
                    // phone afterwards (6 Dec 2026: measured only on a Mac so far)
                    FilmLog.note(String(
                        format: "Strobe Effect: %d heads from %d copies in %.1f s (%@)",
                        result.sprites.count, plan.copies.count, Date().timeIntervalSince(started), videoURL.lastPathComponent
                    ))
                    return StrobeSprites(sprites: result.sprites, size: result.size)
                } catch {
                    AppLog.processing.error("Strobe Effect: the heads could not be made: \(String(describing: error), privacy: .public)")
                    return nil
                }
            }
        }
        making = task
        let sprites = await task.value
        making = nil
        made = sprites
        if let sprites { Self.remember(sprites, as: key) }
        state = sprites == nil ? .failed : .ready
        if sprites == nil { isOn = false }
        return sprites
    }

    /// The upright picture's size
    nonisolated static func pictureSize(of url: URL) async -> CGSize {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform)
        else { return .zero }
        let upright = natural.applying(transform)
        return CGSize(width: abs(upright.width), height: abs(upright.height))
    }
}

// MARK: - StrobeOverlayView

/// The heads over the playing video: each appears when its moment has played and stays
struct StrobeOverlayView: View {
    let sprites: StrobeSprites
    let currentTime: Double
    /// The picture as shown, zoom included
    let videoRect: CGRect

    var body: some View {
        Canvas { context, _ in
            context.clip(to: Path(videoRect))
            for sprite in sprites.sprites where sprite.time <= currentTime + 0.0005 {
                context.draw(Image(decorative: sprite.image, scale: 1), in: sprites.place(sprite, in: videoRect))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
