// MARK: - SwingPreview.swift

// FlushedGolf - Club path and coverage for the library tiles
//
// The library draws each swing's club path on its tile and shows how much of the swing the club was
// tracked. Working that out means decoding the whole saved analysis, far too slow for a scrolling
// grid, so it is done once per swing off the main actor and saved small on the swing
// (`RecordedSwing.previewData`). It is cleared whenever the swing is analysed again.
//
// The path comes from the same trail builder as the player (ClubTrailProcessor) and coverage from the
// same function as the player's numbers strip, so a tile and its swing never disagree.

import FlushedGolfCore
import Foundation
import SwiftData
import SwiftUI

// MARK: - SwingPreview

struct SwingPreview: Codable, Equatable, Sendable {
    /// 2: the path and the tracked share cover the found swing, not the whole clip (15 Nov 2026).
    /// 3: with no swing found, the whole clip's path; no longer cut where the phase models' labels
    /// guessed the takeaway and impact (18 Nov 2026)
    /// 4: where the top and impact fall on the path, and whether a swing was found, so a tile
    /// colours the path by part of the swing as the review screen does (redesign R5, 19 Nov 2026)
    /// 5: the swing screen's two lines of findings, for the rows on Swings (20 Nov 2026)
    /// 6: those lines with tempo to the nearest half and its verdict (20 Nov 2026)
    /// 7: the verdict judged by the swing's club: a wedge has its own band (20 Nov 2026)
    /// 8: no path, and a line that says so, when the club head left the picture during the swing;
    /// the tempo's verdict judged on the figure as written; "over the top" and "from inside"
    /// only at half the way or more (22 Nov 2026)
    /// 9: the path only where the club head was seen, with `gaps`; a head that went to the
    /// picture's edge and came back keeps its path and its findings (23 Nov 2026)
    static let currentVersion = 9
    /// Plenty for a tile; keeps the saved preview to a few kilobytes
    static let maximumPoints = 80

    var version = SwingPreview.currentVersion
    /// Club path, normalized to the displayed video frame
    var path: [CGPoint]
    /// Speed of each path point relative to the swing's fastest stretch, 0…1
    var speeds: [Double]
    /// Which points of `path` the club head went unseen before (its mark was on the picture's
    /// border, or it was not found for a while): nothing joins such a point to the one before
    /// it. Nil: none.
    var gaps: [Int]?
    /// Share of the swing with a measured club head, as in the player's numbers strip
    var tracked: Double?
    /// The first path point at or after the top of the backswing; nil with no swing found
    var topIndex: Int?
    /// The first path point at or after impact; nil with no swing found
    var impactIndex: Int?
    /// Whether a swing was found from the club's own motion. Without one the review screen says
    /// "No swing was found in this video", and so does the tile.
    var foundSwing = true
    /// What the swing showed, as its own screen says it at rest; nil with no swing found
    var finding: String?
    /// What to work on, or what to keep; nil with no swing found
    var action: String?
    /// The club the findings were worked out for. A swing whose club is changed afterwards is not
    /// this preview's any more, and gets a new one.
    var club: String?

    /// Builds the preview from a swing's saved analysis. Prefers the full analysis result, and falls
    /// back to the separate club array that older swings saved. `aspect` is the displayed
    /// video's width / height.
    static func build(analysisCache: Data?, clubs: Data?, fps: Double, aspect: CGFloat, isLeftHanded: Bool = false, club: String? = nil) -> SwingPreview {
        let decoder = JSONDecoder()
        var frames: [FrameData] = []
        // The swing found from the club's own motion; nil for analyses saved before 15 Nov 2026
        var clubSwing: SwingFinder.Swing?
        var cameraView: DetectedCameraView?
        if let analysisCache, let result = try? decoder.decode(SwingAnalysisResult.self, from: analysisCache) {
            frames = result.frames.values.sorted { $0.frameIndex < $1.frameIndex }
            clubSwing = result.clubSwing
            cameraView = result.cameraView
        }

        let detections: [ClubDetection] = frames.isEmpty
            ? (clubs.flatMap { try? decoder.decode([ClubDetection].self, from: $0) } ?? []).sorted { $0.frameIndex < $1.frameIndex }
            : frames.compactMap(\.club)

        let raw = detections.compactMap { detection -> ClubTrailProcessor.RawDetection? in
            guard let head = detection.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(
                frameIndex: detection.frameIndex,
                point: head.center,
                source: detection.source,
                confidence: head.confidence
            )
        }
        // A club cut off by the picture has no path to draw (`ClubInFrame.leaving`)
        let leaving = ClubInFrame.leaving(during: clubSwing, clubs: detections)
        // The found swing cuts the path to the swing. With none found the path is every club position
        // in the clip: the phase models' guesses at the takeaway and impact are wrong on three clips
        // in five, and cut real swings short
        let trail = leaving?.hasPath == false ? [] : ClubTrailProcessor.buildTrail(
            from: raw,
            takeawayFrame: clubSwing?.takeaway.frameIndex,
            impactFrame: clubSwing?.impact.frameIndex,
            fps: fps
        )
        let speeds = TrailColorScheme.relativeSpeeds(
            points: trail.map(\.point),
            frames: trail.map(\.frameIndex),
            fps: fps,
            aspect: aspect,
            afterGap: trail.map(\.afterGap)
        )
        let kept = sampledIndices(count: trail.count, maximum: maximumPoints)
        let gaps = Self.gaps(in: trail.map(\.afterGap), kept: kept)

        let tracked: Double? = frames.isEmpty ? nil : StudioMetricsStrip.trackedFraction(
            frames: frames,
            start: clubSwing?.takeaway.time,
            end: clubSwing.map { $0.impact.time + StudioMetricsStrip.trackedTail }
        )

        let words = clubSwing.flatMap { swing in
            findings(
                swing: swing, frames: frames, trail: trail.map { ($0.frameIndex, $0.point, $0.afterGap) }, view: cameraView, fps: fps, aspect: aspect,
                isLeftHanded: isLeftHanded, club: club.flatMap(SimplifiedClubCategory.init(rawValue:)), leaving: leaving
            )
        }

        let keptFrames = kept.map { trail[$0].frameIndex }
        return SwingPreview(
            path: kept.map { trail[$0].point },
            speeds: kept.map { speeds[$0] },
            gaps: gaps.isEmpty ? nil : gaps,
            tracked: tracked,
            topIndex: clubSwing.flatMap { swing in partIndex(in: keptFrames, at: swing.top.frameIndex) },
            impactIndex: clubSwing.flatMap { swing in partIndex(in: keptFrames, at: swing.impact.frameIndex) },
            foundSwing: clubSwing != nil,
            finding: words?.finding,
            action: words?.action,
            club: club
        )
    }

    /// The swing screen's two lines, worked out from the saved analysis the way the screen does
    /// (`ReviewScreen.observations`)
    static func findings(
        swing: SwingFinder.Swing,
        frames: [FrameData],
        trail: [(frame: Int, point: CGPoint, afterGap: Bool)],
        view: DetectedCameraView?,
        fps: Double,
        aspect: CGFloat,
        isLeftHanded: Bool,
        club: SimplifiedClubCategory? = nil,
        leaving: ClubInFrame.Leaving? = nil
    ) -> (finding: String, action: String)? {
        guard let observations = observations(
            swing: swing, frames: frames, trail: trail, view: view, fps: fps, aspect: aspect,
            isLeftHanded: isLeftHanded, club: club, leaving: leaving
        ) else { return nil }
        let written = SwingCoaching.written(for: observations)
        let finding = ReviewSummary.finding(observations, focus: written.focus)
        guard !finding.isEmpty else { return nil }
        return (finding, ReviewSummary.action(cue: written.cue, focus: written.focus))
    }

    /// What the swing showed, measured from the saved analysis the way its own screen measures
    /// it: the found swing, the club path with its times, the trail shoulder and the grip at
    /// address, and the view
    static func observations(
        swing: SwingFinder.Swing,
        frames: [FrameData],
        trail: [(frame: Int, point: CGPoint, afterGap: Bool)],
        view: DetectedCameraView?,
        fps: Double,
        aspect: CGFloat,
        isLeftHanded: Bool,
        club: SimplifiedClubCategory? = nil,
        leaving: ClubInFrame.Leaving? = nil
    ) -> SwingObservations? {
        var view = view ?? .unknown
        if view == .unknown {
            let poses = frames.compactMap(\.pose)
            if poses.count >= 5 { view = CameraViewDetector().detectView(from: poses).view }
        }
        let analysed = frames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) }
        let path = trail.map { item in
            SwingObservations.PathPoint(
                position: item.point,
                time: VideoPlayerViewModel.presentationTime(forFrame: item.frame, analysed: analysed, fps: fps),
                afterGap: item.afterGap
            )
        }
        // The trail shoulder on the frame nearest the takeaway
        let address = frames.min { abs($0.timestamp - swing.takeaway.time) < abs($1.timestamp - swing.takeaway.time) }
        let joint = address?.pose.flatMap { isLeftHanded ? $0.leftShoulder : $0.rightShoulder }
        let shoulder = joint.flatMap { $0.confidence >= 0.3 ? CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) : nil }
        // The grip in the still third of a second before the takeaway: the middle of what was seen
        let grips = frames
            .filter { $0.timestamp >= swing.takeaway.time - 0.3 && $0.timestamp <= swing.takeaway.time }
            .compactMap { $0.club?.grip.flatMap { $0.confidence >= 0.3 ? $0.center : nil } }
        var grip: CGPoint?
        if grips.count >= 3 {
            let xs = grips.map(\.x).sorted()
            let ys = grips.map(\.y).sorted()
            grip = CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
        }
        return SwingObservations.measure(
            swing: swing, path: path, shoulder: shoulder, addressGrip: grip, view: view, aspect: aspect, club: club, leaving: leaving
        )
    }

    /// Which of the kept points come after a gap in the whole path: a gap anywhere since the
    /// kept point before, so that thinning the path for a tile never joins what was apart
    static func gaps(in afterGap: [Bool], kept: [Int]) -> [Int] {
        kept.indices.dropFirst().filter { position in
            afterGap[(kept[position - 1] + 1) ... kept[position]].contains(true)
        }
    }

    /// The first of `frames` at or after `frame`; the last one when the path stops before it
    static func partIndex(in frames: [Int], at frame: Int) -> Int? {
        guard !frames.isEmpty else { return nil }
        return frames.firstIndex { $0 >= frame } ?? frames.count - 1
    }

    /// Evenly spaced indices into `count` items, at most `maximum`, always keeping the first and last
    static func sampledIndices(count: Int, maximum: Int) -> [Int] {
        guard count > maximum, maximum >= 2 else { return Array(0 ..< count) }
        return (0 ..< maximum).map { Int((Double($0) * Double(count - 1) / Double(maximum - 1)).rounded()) }
    }
}

// MARK: - SwingPreviewStore

/// Hands tiles their saved preview, and builds and saves one in the background for swings that have
/// an analysis but no current preview.
@MainActor
@Observable
final class SwingPreviewStore {
    /// Bumped when a preview is saved, so tiles showing a placeholder redraw
    private(set) var revision = 0

    @ObservationIgnored private var decoded: [UUID: (data: Data, preview: SwingPreview)] = [:]
    @ObservationIgnored private var building: Set<UUID> = []

    func preview(for swing: RecordedSwing) -> SwingPreview? {
        _ = revision
        guard let data = swing.previewData else { return nil }
        if let cached = decoded[swing.id], cached.data == data, cached.preview.club == swing.club { return cached.preview }
        guard let preview = try? JSONDecoder().decode(SwingPreview.self, from: data),
              preview.version == SwingPreview.currentVersion,
              // Its findings were judged for another club: build it again
              preview.club == swing.club
        else { return nil }
        decoded[swing.id] = (data, preview)
        return preview
    }

    func prepare(_ swing: RecordedSwing, aspect: CGFloat, modelContext: ModelContext) {
        guard !swing.isProcessing,
              preview(for: swing) == nil,
              !building.contains(swing.id),
              swing.analysisCache != nil || swing.clubs != nil
        else { return }

        building.insert(swing.id)
        let analysisCache = swing.analysisCache
        let clubs = swing.clubs
        let fps = swing.frameRate
        let id = swing.id
        let isLeftHanded = UserPreferences.shared.handedness == .left
        let club = swing.club
        Task {
            let preview = await Task.detached(priority: .utility) {
                SwingPreview.build(analysisCache: analysisCache, clubs: clubs, fps: fps, aspect: aspect, isLeftHanded: isLeftHanded, club: club)
            }.value
            building.remove(id)
            // Deleted while the preview was being built
            guard swing.modelContext != nil, !swing.isDeleted else { return }
            swing.previewData = try? JSONEncoder().encode(preview)
            try? modelContext.save()
            revision += 1
        }
    }
}
