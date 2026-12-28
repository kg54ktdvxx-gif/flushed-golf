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
    /// 10: a check from behind only where enough of the club head was seen
    /// (`SwingObservations.minSeenPoints`); new wording when it wasn't (25 Nov 2026)
    /// 11: the review's own path (`ClubPath.build`: each point timed to its frame on screen, so
    /// the speeds and colours match), thinned by shape not by index, keeping the top and impact
    /// (the owner, 29 Nov 2026: "the preview image is different than the one in the video")
    /// 12: what the swing measured for a training focus (`measure`; Docs/COACH_LOOP_PLAN_2026-12-01.md)
    /// 13: coming down under the shaft line is a fact, not "from inside" to work on (the owner,
    /// 1 Dec 2026; Docs/PLANE_LINES_REVIEW_2026-12-01.md)
    /// 14: the findings' wording after the golf research (the owner's decisions D5 and D6, 5 Dec
    /// 2026; Docs/COACH_WORDING_2026-12-01.md §8)
    /// 15: over the top's directions mirrored for a left-handed golfer (6 Dec 2026)
    /// 17: the measure says why a check from behind wasn't made and whether the swing was filmed at 240, for the session readout (8 Dec 2026)
    /// 18: the tour study's figure is no longer in the finding; whether nothing stood out (25 Dec 2026)
    static let currentVersion = 18
    /// Plenty for a tile; keeps the saved preview to a few kilobytes
    static let maximumPoints = 120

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
    /// Whether the tempo was measured and nothing stood out: then a tip against the golfer's own usual tempo, which
    /// changes as swings are added and so isn't saved here, takes the place of `action`. Nil with no
    /// swing found.
    var nothingStandsOut: Bool?
    /// The club the findings were worked out for. A swing whose club is changed afterwards is not
    /// this preview's any more, and gets a new one.
    var club: String?
    /// When the club started back, seconds: the tile's picture is taken there, at the address
    /// (29 Nov 2026; it was 0.5 s into the clip, often before the golfer was set)
    var addressTime: Double?
    /// What the swing measured that a training focus is judged on (`TrainingRules.judge`); nil
    /// with no swing found
    var measure: RepMeasure?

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
        // The review's own path: the same builder, the same times and so the same speeds
        let analysed = frames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) }
        let path = leaving?.hasPath == false ? [] : ClubPath.build(
            detections: raw,
            takeawayFrame: clubSwing?.takeaway.frameIndex,
            impactFrame: clubSwing?.impact.frameIndex,
            analysed: analysed,
            fps: fps,
            aspect: aspect
        )
        let trail = path
        let kept = keptIndices(
            points: path.map(\.point), afterGap: path.map(\.afterGap), aspect: aspect, maximum: maximumPoints,
            always: [clubSwing.flatMap { swing in path.firstIndex { $0.frameIndex >= swing.top.frameIndex } },
                     clubSwing.flatMap { swing in path.firstIndex { $0.frameIndex >= swing.impact.frameIndex } }].compactMap { $0 }
        )
        let gaps = Self.gaps(in: path.map(\.afterGap), kept: kept)

        let tracked: Double? = frames.isEmpty ? nil : StudioMetricsStrip.trackedFraction(
            frames: frames,
            start: clubSwing?.takeaway.time,
            end: clubSwing.map { $0.impact.time + StudioMetricsStrip.trackedTail }
        )

        // Measured once: the tile's two lines and the training focus's figures come from the same
        let observations = clubSwing.flatMap { swing in
            Self.observations(
                swing: swing, frames: frames, trail: trail.map { ($0.frameIndex, $0.point, $0.afterGap, $0.isDrawn ? nil : $0.source.isSeen) }, view: cameraView, fps: fps, aspect: aspect,
                isLeftHanded: isLeftHanded, club: club.flatMap(SimplifiedClubCategory.init(rawValue:)), leaving: leaving
            )
        }
        let words = observations.flatMap(Self.words)

        let keptFrames = kept.map { trail[$0].frameIndex }
        return SwingPreview(
            path: kept.map { trail[$0].point },
            speeds: kept.map { path[$0].speed },
            gaps: gaps.isEmpty ? nil : gaps,
            tracked: tracked,
            topIndex: clubSwing.flatMap { swing in partIndex(in: keptFrames, at: swing.top.frameIndex) },
            impactIndex: clubSwing.flatMap { swing in partIndex(in: keptFrames, at: swing.impact.frameIndex) },
            foundSwing: clubSwing != nil,
            finding: words?.finding,
            action: words?.action,
            nothingStandsOut: observations.map { $0.tempo != nil && SwingCoaching.written(for: $0).focus == .keep },
            club: club,
            addressTime: clubSwing?.takeaway.time,
            measure: observations.map(RepMeasure.init)
        )
    }

    /// The swing screen's two lines, worked out from the saved analysis the way the screen does
    /// (`ReviewScreen.observations`)
    static func findings(
        swing: SwingFinder.Swing,
        frames: [FrameData],
        trail: [(frame: Int, point: CGPoint, afterGap: Bool, seen: Bool?)],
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
        return words(observations)
    }

    /// The swing screen's two lines for these observations
    static func words(_ observations: SwingObservations) -> (finding: String, action: String)? {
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
        trail: [(frame: Int, point: CGPoint, afterGap: Bool, seen: Bool?)],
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
                afterGap: item.afterGap,
                seen: item.seen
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
            swing: swing, path: path, shoulder: shoulder, addressGrip: grip, view: view, aspect: aspect, club: club, leaving: leaving,
            isLeftHanded: isLeftHanded,
            // Until 8 Dec 2026 this was not passed, so every swing was told to film at 240
            // frames a second, the ones filmed at 240 too
            frameRate: fps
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

    /// The points a tile keeps: at most `maximum`, chosen by the path's shape (Douglas-Peucker,
    /// in the picture's own proportions), so the corners at the top and at impact stay where
    /// thinning by index cut them. Each stretch's ends (either side of a gap) and `always` (the
    /// top and impact) are kept.
    static func keptIndices(points: [CGPoint], afterGap: [Bool], aspect: CGFloat, maximum: Int, always: [Int] = []) -> [Int] {
        let count = points.count
        guard count > maximum, maximum >= 2 else { return Array(0 ..< count) }
        var fixed = Set([0, count - 1]).union(always.filter { $0 >= 0 && $0 < count })
        for index in 1 ..< count where afterGap[index] { fixed.insert(index - 1); fixed.insert(index) }
        let scaled = points.map { CGPoint(x: $0.x * aspect, y: $0.y) }

        func simplify(_ tolerance: CGFloat) -> [Int] {
            var keep = fixed
            let anchors = fixed.sorted()
            func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
                let dx = b.x - a.x, dy = b.y - a.y
                let length = dx * dx + dy * dy
                guard length > 0 else { return hypot(p.x - a.x, p.y - a.y) }
                let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length))
                return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
            }
            func split(_ first: Int, _ last: Int) {
                guard last > first + 1 else { return }
                var farthest = first, most: CGFloat = 0
                for index in first + 1 ..< last {
                    let d = distance(scaled[index], scaled[first], scaled[last])
                    if d > most { most = d; farthest = index }
                }
                guard most > tolerance else { return }
                keep.insert(farthest)
                split(first, farthest)
                split(farthest, last)
            }
            for (a, b) in zip(anchors, anchors.dropFirst()) { split(a, b) }
            return keep.sorted()
        }

        var tolerance: CGFloat = 0.0015
        var kept = simplify(tolerance)
        while kept.count > maximum, tolerance < 1 {
            tolerance *= 1.5
            kept = simplify(tolerance)
        }
        // Then evenly spaced points up to the most a tile keeps, so a straight stretch keeps its
        // detail (its speeds change along it) as well as the corners
        var all = Set(kept)
        for index in sampledIndices(count: count, maximum: maximum) where all.count < maximum {
            all.insert(index)
        }
        return all.sorted()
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
            await addressPicture(for: swing, at: preview.addressTime, modelContext: modelContext)
        }
    }

    /// The tile's picture at the address, sharper than the one taken when the swing was saved:
    /// at most 400 points on its long side (about 360 KB decoded; `SwingThumbnail` limits its
    /// cache by cost). Made once, when the swing's preview is first built at this version.
    static let pictureSize = CGSize(width: 400, height: 400)

    private func addressPicture(for swing: RecordedSwing, at time: Double?, modelContext: ModelContext) async {
        guard let time, time.isFinite, time >= 0, FileManager.default.fileExists(atPath: swing.videoURL.path) else { return }
        let url = swing.videoURL
        guard let data = try? await ThumbnailGenerator().generateThumbnail(for: url, atTime: time, maximumSize: Self.pictureSize),
              swing.modelContext != nil, !swing.isDeleted
        else { return }
        swing.thumbnail = data
        SwingThumbnail.forget(swing.id)
        try? modelContext.save()
        revision += 1
    }
}
