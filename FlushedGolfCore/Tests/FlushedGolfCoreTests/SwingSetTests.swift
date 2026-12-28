// MARK: - SwingSetTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The standing check for the club path: real swings, scored the same way every time.
//
// Each fixture is what the club-trail stage was given for one clip (`PipelineDiagnostics
// <clip> --every-frame --dump-trail-inputs`, numbers rounded to five places, then
// `compression_tool -encode -a lzfse`), so these tests replay the swing finder, the gate and the
// fill on real detections without the video or the models. Regenerated on 15 Nov 2026 with the
// club detected on the whole picture, as the app now does; the first set, made the same day with
// the crop around the wrists, is in git history (commit bec42c8a). The impact frames were read by
// eye from frame-accurate close-ups (`Scripts/dump_frames.swift`), to within a frame.
//
// Clips: the owner's range session, iPhone 17 Pro Max, Camera app slow motion (1080p, 240 fps
// nominal, about 211 fps achieved), filmed from behind, overcast daylight.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Swing set")
struct SwingSetTests {
    struct Clip: Sendable, CustomTestStringConvertible {
        let name: String
        /// Frame where the head reaches the ball, by eye
        let impactFrame: Int
        /// Frame where the club stops going back, by eye. The head hardly moves for 20–40 frames
        /// around it, so this is good to about ten frames.
        let topFrame: Int
        let club: String
        /// Full swings in the clip, practice swings included
        let swings: Int
        /// The golfer's height in the picture, frame heights: the median height of the body pose's
        /// box over the clip (`PipelineDiagnostics --json`, 15 Nov 2026). The swing locator
        /// measures the head's travel against it.
        let bodyHeight: CGFloat
        var testDescription: String { name }
    }

    static let clips: [Clip] = [
        Clip(name: "IMG_0066", impactFrame: 3750, topFrame: 3705, club: "iron", swings: 1, bodyHeight: 0.360),
        Clip(name: "IMG_0067", impactFrame: 4269, topFrame: 4222, club: "iron", swings: 1, bodyHeight: 0.369),
        Clip(name: "IMG_0068", impactFrame: 3169, topFrame: 3120, club: "iron", swings: 1, bodyHeight: 0.328),
        Clip(name: "IMG_0069", impactFrame: 6532, topFrame: 6486, club: "driver", swings: 2, bodyHeight: 0.321),
        Clip(name: "IMG_0070", impactFrame: 3706, topFrame: 3660, club: "driver", swings: 1, bodyHeight: 0.328),
    ]

    /// All five clips are 1080 × 1920
    static let aspect: CGFloat = 1080.0 / 1920.0

    static func inputs(for clip: Clip) throws -> ClubTrailInputs {
        let url = try #require(
            Bundle.module.url(forResource: "\(clip.name).trailinputs", withExtension: "lzfse")
                ?? Bundle.module.url(forResource: "\(clip.name).trailinputs", withExtension: "lzfse", subdirectory: "SwingSet"),
            "Missing fixture for \(clip.name)"
        )
        let compressed = try Data(contentsOf: url)
        let json = try (compressed as NSData).decompressed(using: .lzfse) as Data
        return try JSONDecoder().decode(ClubTrailInputs.self, from: json)
    }

    // MARK: - Finding the swing

    @Test("Impact is found within two frames of the eye-checked frame", arguments: clips)
    func impactFrame(clip: Clip) throws {
        let row = try SwingScorecard().score(Self.inputs(for: clip), aspect: Self.aspect)
        let swing = try #require(row.swing, "No full swing found in \(clip.name)")
        #expect(abs(swing.impact.frameIndex - clip.impactFrame) <= 2, "found \(swing.impact.frameIndex), expected \(clip.impactFrame)")
    }

    @Test("Every full swing is found, and nothing else", arguments: clips)
    func swingCount(clip: Clip) throws {
        let row = try SwingScorecard().score(Self.inputs(for: clip), aspect: Self.aspect)
        #expect(row.swingCount == clip.swings)
    }

    @Test("Takeaway, top and impact are in order with a plausible tempo", arguments: clips)
    func tempo(clip: Clip) throws {
        let row = try SwingScorecard().score(Self.inputs(for: clip), aspect: Self.aspect)
        let swing = try #require(row.swing)
        #expect(swing.takeaway.time < swing.top.time)
        #expect(swing.top.time < swing.impact.time)
        #expect(abs(swing.top.frameIndex - clip.topFrame) <= 12, "top found \(swing.top.frameIndex), by eye \(clip.topFrame)")
        #expect((0.4 ... 2.0).contains(swing.backswingDuration), "backswing \(swing.backswingDuration) s")
        #expect((0.15 ... 0.5).contains(swing.downswingDuration), "downswing \(swing.downswingDuration) s")
        #expect((1.5 ... 5.0).contains(swing.tempoRatio), "tempo \(swing.tempoRatio)")
    }

    // MARK: - Positions

    /// The bar for the path over the swing itself (takeaway to 0.3 s after impact). The floor for
    /// measured frames sits a little under the worst clip on 15 Nov 2026 (88.1%), so a change that
    /// loses detections fails here; the rest of the swing is the stretch after impact where the club
    /// passes behind the golfer, and must be filled.
    @Test("The swing is measured on at least 85% of its frames and the path never breaks", arguments: clips)
    func positions(clip: Clip) throws {
        let row = try SwingScorecard().score(Self.inputs(for: clip), aspect: Self.aspect)
        #expect(row.coverage >= 0.85, "measured \(row.coverage)")
        #expect(row.longestBlindFrames <= 2, "longest stretch with no point: \(row.longestBlindFrames) frames")
        #expect(row.longestGapSeconds <= 0.15, "longest gap between measurements \(row.longestGapSeconds) s")
    }

    // MARK: - Scorecard

    /// Prints the scorecard. Run with `swift test --filter "Swing set"` and read the table.
    @Test("Scorecard")
    func scorecard() throws {
        var lines = ["clip      club    impact (truth)  takeaway  top    tempo  frames  measured  filled  removed  longest gap    blind  removed by"]
        for clip in Self.clips {
            // A missing fixture fails the test but still prints the other rows
            guard let inputs = try? Self.inputs(for: clip) else {
                Issue.record("Missing fixture for \(clip.name)")
                lines.append("\(clip.name)  \(clip.club)  fixture missing")
                continue
            }
            let row = SwingScorecard().score(inputs, aspect: Self.aspect)
            guard let swing = row.swing else {
                lines.append("\(clip.name)  \(clip.club)  no swing found")
                continue
            }
            let reasons = row.removedByReason.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
            lines.append(String(
                format: "%@  %-6@  %5d (%5d)   %5d     %5d  %.1f:1  %5d   %5.1f%%    %4d    %4d     %3d fr / %3.0f ms  %3d  %@",
                clip.name, clip.club, swing.impact.frameIndex, clip.impactFrame, swing.takeaway.frameIndex,
                swing.top.frameIndex, swing.tempoRatio, row.frames, row.coverage * 100, row.filled, row.removed,
                row.longestGapFrames, row.longestGapSeconds * 1000, row.longestBlindFrames, reasons
            ))
        }
        print("\n── Swing set scorecard ──\n" + lines.joined(separator: "\n") + "\n")
    }

    // MARK: - Sampling

    /// Every 2nd frame of these clips finds each swing with the same impact. Every 8th (a clip at
    /// 26 to 30 frames a second) found none until 16 Nov 2026, which is why the app, which looked
    /// at every 8th frame until 15 Nov, analyses the swing itself on every frame
    /// (`AdaptiveDetectionConfig`, `SwingLocator`). The finder now allows for how far apart its
    /// samples are, for clips filmed below slow motion, and finds the swing there too, impact to
    /// within one of those frames: the reason for every frame is now how finely impact is placed.
    @Test("The swing is found on every 2nd frame, and on every 8th to within one of those frames", arguments: clips)
    func sampling(clip: Clip) throws {
        let inputs = try Self.inputs(for: clip)
        let finder = SwingFinder()
        func swings(every step: Int) -> [SwingFinder.Swing] {
            let sparse = Self.subsampled(inputs, every: step)
            return finder.findSwings(
                in: SwingFinder.samples(from: sparse.observations, minConfidence: sparse.minConfidence),
                aspect: Self.aspect
            )
        }
        let half = try #require(swings(every: 2).last, "No swing on every 2nd frame of \(clip.name)")
        #expect(abs(half.impact.frameIndex - clip.impactFrame) <= 2)
        let eighth = try #require(swings(every: 8).last, "No swing on every 8th frame of \(clip.name)")
        #expect(abs(eighth.impact.frameIndex - clip.impactFrame) <= 8, "\(clip.name): impact \(eighth.impact.frameIndex), labelled \(clip.impactFrame)")
    }

    // MARK: - Sparse first, every frame around the swing

    /// The app looks at every 8th frame first and analyses every frame only where `SwingLocator`
    /// sees a swing. Whichever of the eight frames the sparse look starts on, the window it opens
    /// must hold the whole swing: half a second of address before the takeaway to half a second
    /// after impact.
    @Test("The locator's window holds the main swing at every sampling offset", arguments: clips)
    func locatorWindow(clip: Clip) throws {
        let inputs = try Self.inputs(for: clip)
        let swing = try #require(SwingScorecard().score(inputs, aspect: Self.aspect).swing)
        for offset in 0 ..< 8 {
            let windows = SwingLocator().windows(
                in: Self.locatorSamples(inputs, every: 8, offset: offset),
                aspect: Self.aspect,
                bodyHeight: clip.bodyHeight
            )
            #expect(
                windows.contains { $0.lowerBound <= swing.takeaway.time - 0.5 && $0.upperBound >= swing.impact.time + 0.5 },
                "offset \(offset): windows \(windows) miss takeaway \(swing.takeaway.time) – impact \(swing.impact.time)"
            )
            #expect(windows.count <= clip.swings, "offset \(offset): \(windows.count) windows for \(clip.swings) swings")
        }
    }

    /// The same swing and the same path come out of sparse-then-dense analysis as out of every
    /// frame: impact within two frames of the eye-checked frame, the top within twelve, and the
    /// bar for positions (`positions` above) still met.
    @Test("Sparse-then-dense analysis finds the same swing and path", arguments: clips)
    func sparseThenDense(clip: Clip) throws {
        let inputs = try Self.inputs(for: clip)
        for offset in [0, 3, 5] {
            let twoPass = Self.sparseThenDense(inputs, every: 8, offset: offset)
            let row = SwingScorecard().score(twoPass, aspect: Self.aspect)
            let swing = try #require(row.swing, "offset \(offset): no swing found in \(clip.name)")
            #expect(abs(swing.impact.frameIndex - clip.impactFrame) <= 2, "offset \(offset): impact \(swing.impact.frameIndex)")
            #expect(abs(swing.top.frameIndex - clip.topFrame) <= 12, "offset \(offset): top \(swing.top.frameIndex)")
            #expect(row.coverage >= 0.85, "offset \(offset): measured \(row.coverage)")
            #expect(row.longestBlindFrames <= 2, "offset \(offset): blind \(row.longestBlindFrames)")
            let share = Double(twoPass.targets.count + twoPass.observations.count)
                / Double(inputs.targets.count + inputs.observations.count)
            #expect(share < 0.45, "offset \(offset): \(share) of the clip analysed")
        }
    }

    /// The inputs as sparse-then-dense analysis collects them: every `step`-th frame, plus every
    /// frame inside the windows the locator opens from those
    static func sparseThenDense(_ inputs: ClubTrailInputs, every step: Int, offset: Int) -> ClubTrailInputs {
        let windows = SwingLocator().windows(in: locatorSamples(inputs, every: step, offset: offset), aspect: aspect)
        func kept(_ frame: Int, _ time: TimeInterval) -> Bool {
            frame % step == offset % step || windows.contains { $0.contains(time) }
        }
        var result = inputs
        result.observations = inputs.observations.filter { kept($0.frameIndex, $0.timestamp) }
        result.targets = inputs.targets.filter { kept($0.frameIndex, $0.timestamp) }
        result.denseWindows = windows
        return result
    }

    /// What the sparse first look gives the locator: the detector's heads above the confidence
    /// floor on every `step`-th frame, starting at `offset`
    static func locatorSamples(_ inputs: ClubTrailInputs, every step: Int, offset: Int = 0) -> [SwingLocator.Sample] {
        inputs.observations
            .filter { $0.source == .yolo && $0.confidence >= inputs.minConfidence && $0.frameIndex % step == offset % step }
            .map { SwingLocator.Sample(time: $0.timestamp, position: $0.position) }
    }

    /// The inputs as if only every `step`-th frame had been analysed
    static func subsampled(_ inputs: ClubTrailInputs, every step: Int) -> ClubTrailInputs {
        guard step > 1 else { return inputs }
        var sparse = inputs
        sparse.observations = inputs.observations.filter { $0.frameIndex % step == 0 }
        sparse.targets = inputs.targets.filter { $0.frameIndex % step == 0 }
        return sparse
    }

    // MARK: - Stray points

    /// IMG_0066, detections on the whole picture. Read by eye on 15 Nov 2026 with the detector's
    /// point drawn on the frame: on 3625, 3633 and 3667 it is on the club head (with the old crop
    /// around the wrists it was on the shaft on all three). Frame 3740, ten frames before impact,
    /// is the one clear stray: the head is at y 0.119, 0.194, 0.118 on frames 3739–3741, a jump of
    /// 0.075 of the picture's height and back within 9 ms, at confidence 0.93.
    @Test("The stray step drops the one clear stray and keeps the points seen on the head")
    func strayLabels() throws {
        let clip = try #require(Self.clips.first { $0.name == "IMG_0066" })
        let inputs = try Self.inputs(for: clip)
        let trail = ClubTrailPostProcessor(
            configuration: .standard(minConfidence: inputs.minConfidence, aspect: Self.aspect), handedness: inputs.handedness
        ).process(inputs.observations, targets: inputs.targets, frameRate: inputs.frameRate)
        #expect(trail.strayFrames.contains(3740))
        for frame in [3625, 3633, 3667] {
            #expect(!trail.strayFrames.contains(frame), "frame \(frame) is on the head")
            #expect(trail.points.first { $0.frameIndex == frame }?.isMeasured == true, "frame \(frame) should stay measured")
        }
    }

    /// The fast stretch into impact is where a curve fitted through the neighbours is least able
    /// to follow the head, and where a wrongly dropped point costs most. Stricter settings of the
    /// stray step drop true points there, the impact frame included (seen 15 Nov 2026). So: the
    /// impact frame and the two either side are never dropped, and anything dropped in the last
    /// twenty frames must be a kink by a test that owes nothing to the stray step's own fit: the
    /// point is at least twice as far from the middle of its two neighbours as they are from each
    /// other. A head in steady motion sits near that middle.
    @Test("Near impact the stray step drops only kinks, and never the impact frame", arguments: clips)
    func strayStepSparesImpact(clip: Clip) throws {
        let inputs = try Self.inputs(for: clip)
        let trail = ClubTrailPostProcessor(
            configuration: .standard(minConfidence: inputs.minConfidence, aspect: Self.aspect), handedness: inputs.handedness
        ).process(inputs.observations, targets: inputs.targets, frameRate: inputs.frameRate)
        let heads = Dictionary(
            inputs.observations.filter { $0.source == .yolo }.map { ($0.frameIndex, $0.position) },
            uniquingKeysWith: { first, _ in first }
        )
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = (a.x - b.x) * Self.aspect, dy = a.y - b.y
            return (dx * dx + dy * dy).squareRoot()
        }
        for frame in trail.strayFrames where (-20 ... 5).contains(frame - clip.impactFrame) {
            #expect(abs(frame - clip.impactFrame) > 2, "the stray step dropped frame \(frame), at impact")
            let before = try #require(heads[frame - 1], "no neighbour before dropped frame \(frame)")
            let after = try #require(heads[frame + 1], "no neighbour after dropped frame \(frame)")
            let point = try #require(heads[frame])
            let middle = CGPoint(x: (before.x + after.x) / 2, y: (before.y + after.y) / 2)
            #expect(
                distance(point, middle) >= 2 * distance(before, after),
                "frame \(frame) dropped near impact is not a kink: \(distance(point, middle)) from the middle of neighbours \(distance(before, after)) apart"
            )
        }
    }

    /// With `SWINGSET_SCORE_FILE` set to a `--dump-trail-inputs` file, prints its scorecard row and
    /// what the locator made of its first look. Does nothing otherwise.
    @Test("Score a dump",
          .enabled(if: ProcessInfo.processInfo.environment["SWINGSET_SCORE_FILE"] != nil, "a tool: set SWINGSET_SCORE_FILE"))
    func scoreDump() throws {
        let path = ProcessInfo.processInfo.environment["SWINGSET_SCORE_FILE"] ?? ""
        let inputs = try JSONDecoder().decode(ClubTrailInputs.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let row = SwingScorecard().score(inputs, aspect: Self.aspect)
        var lines = ["file: \(path)"]
        if let swing = row.swing {
            lines.append(String(
                format: "swing: takeaway f%d  top f%d  impact f%d (%.2f s)  tempo %.1f:1  swings %d",
                swing.takeaway.frameIndex, swing.top.frameIndex, swing.impact.frameIndex, swing.impact.time,
                swing.tempoRatio, row.swingCount
            ))
            lines.append(String(
                format: "path: frames %d  measured %.1f%%  filled %d  removed %d  longest gap %d fr / %.0f ms  blind %d",
                row.frames, row.coverage * 100, row.filled, row.removed, row.longestGapFrames,
                row.longestGapSeconds * 1000, row.longestBlindFrames
            ))
        } else {
            lines.append("swing: none found")
        }
        if let swing = row.swing {
            // How rough the kept detections are: each predicted from its neighbours within 35 ms
            let trail = ClubTrailPostProcessor(
                configuration: .standard(minConfidence: inputs.minConfidence, aspect: Self.aspect), handedness: inputs.handedness
            ).process(inputs.observations, targets: inputs.targets, frameRate: inputs.frameRate)
            let dropped = Set(trail.rejected.map(\.frameIndex)).union(trail.strayFrames)
            let kept = inputs.observations
                .filter { $0.source == .yolo && $0.confidence >= inputs.minConfidence && !dropped.contains($0.frameIndex) }
                .filter { $0.timestamp >= swing.takeaway.time && $0.timestamp <= swing.impact.time + 0.3 }
                .sorted { $0.frameIndex < $1.frameIndex }
            let misses = Self.neighbourMisses(kept).sorted()
            if !misses.isEmpty {
                lines.append(String(
                    format: "roughness: miss from neighbours p50 %.4f  p90 %.4f  over 0.03: %d of %d",
                    misses[misses.count / 2], misses[misses.count * 9 / 10], misses.count(where: { $0 > 0.03 }), misses.count
                ))
            }
        }
        lines.append("dense windows: \(inputs.denseWindows.map { "\($0)" } ?? "whole clip")")
        if let samples = inputs.locatorSamples {
            var loose = SwingLocator()
            loose.configuration.minTravel = 0.3
            loose.configuration.minShareOfStrongest = 0
            let found = loose.candidates(in: samples, aspect: Self.aspect, bodyHeight: inputs.locatorBodyHeight).prefix(6)
                .map { String(format: "%.2f s: %.2f", $0.time, Double($0.travel)) }.joined(separator: "   ")
            let golfer = inputs.locatorBodyHeight.map { String(format: "%.2f", Double($0)) } ?? "not seen"
            lines.append("locator: \(samples.count) heads; golfer \(golfer) of the height; travel peaks (frame heights) \(found)")
        }
        print("\n── Dump score ──\n" + lines.joined(separator: "\n") + "\n")
    }

    /// How far each point is from where a quadratic through its neighbours within 35 ms puts it,
    /// frame heights. Points with fewer than two neighbours on either side are left out.
    static func neighbourMisses(_ points: [ClubTrailPostProcessor.Observation]) -> [Double] {
        var result: [Double] = []
        for (index, point) in points.enumerated() {
            var taus: [Double] = [], xs: [Double] = [], ys: [Double] = []
            var before = 0, after = 0
            for (other, neighbour) in points.enumerated() where other != index {
                let tau = neighbour.timestamp - point.timestamp
                guard abs(tau) <= 0.035 else { continue }
                taus.append(tau); xs.append(Double(neighbour.position.x)); ys.append(Double(neighbour.position.y))
                if tau < 0 { before += 1 } else { after += 1 }
            }
            let ones = Array(repeating: 1.0, count: taus.count)
            guard before >= 2, after >= 2,
                  let fx = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, xs, ones),
                  let fy = ConfidenceWeightedTrailSmoother.weightedQuadraticAtZero(taus, ys, ones)
            else { continue }
            let dx = (Double(point.position.x) - fx) * Double(aspect), dy = Double(point.position.y) - fy
            result.append((dx * dx + dy * dy).squareRoot())
        }
        return result
    }

    /// With `SWINGSET_DUMP_DIR` set, writes each clip's processed trail and found swing as JSON
    /// there, for drawing overlay sheets on the real frames. Does nothing otherwise.
    @Test("Trail dump for overlay sheets",
          .enabled(if: ProcessInfo.processInfo.environment["SWINGSET_DUMP_DIR"] != nil, "a tool: set SWINGSET_DUMP_DIR"))
    func dumpTrails() throws {
        let directory = ProcessInfo.processInfo.environment["SWINGSET_DUMP_DIR"] ?? ""
        struct Dump: Encodable {
            struct Point: Encodable {
                let frame: Int
                let x: Double
                let y: Double
                let measured: Bool
                let confidence: Float
            }
            let swing: SwingFinder.Swing?
            let points: [Point]
        }
        for clip in Self.clips {
            let inputs = try Self.inputs(for: clip)
            let row = SwingScorecard().score(inputs, aspect: Self.aspect)
            let trail = ClubTrailPostProcessor(configuration: .standard(minConfidence: inputs.minConfidence, aspect: Self.aspect), handedness: inputs.handedness)
                .process(inputs.observations, targets: inputs.targets, frameRate: inputs.frameRate)
            let dump = Dump(swing: row.swing, points: trail.points.map {
                .init(frame: $0.frameIndex, x: $0.position.x, y: $0.position.y, measured: $0.isMeasured, confidence: $0.confidence)
            })
            try JSONEncoder().encode(dump).write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(clip.name).trail.json"))
        }
    }
}
