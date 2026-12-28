// MARK: - PipelineDiagnostics.swift

// CLI tool for running the full swing analysis pipeline on test videos, and the evaluation
// harness for club tracking (per-phase detection table, motion-streak estimate, batch and
// A/B comparison — see ClubTrackingEvaluation.swift and BatchRunner.swift).
// Usage: swift run PipelineDiagnostics <video_path> [--verbose] [--json <path>] [--height <m>] [--club <type>]
//        swift run PipelineDiagnostics --batch <dir> | --compare <A> <B>
//
// This target uses print() for stdout and fputs() for stderr intentionally.
// AppLog (os.Logger) writes to the unified log, not to stdout/stderr, so it
// cannot be piped or redirected — wrong for a CLI tool.

#if !os(macOS)
    #error("PipelineDiagnostics is a macOS-only CLI tool")
#endif

import AVFoundation
import FlushedGolfCore
import Foundation
import simd

// MARK: - DiagnosticsError

enum DiagnosticsError: Error, CustomStringConvertible {
    case noVideoTrack
    case videoNotFound(String)
    case jsonDirectoryMissing(String)
    case trajectoryExportFailed
    case batchDirectoryMissing(String)
    case batchNoClips(String)

    var description: String {
        switch self {
        case .noVideoTrack:
            "No video track found in file"
        case let .videoNotFound(path):
            "Video not found: \(path)"
        case let .jsonDirectoryMissing(dir):
            "JSON export directory does not exist: \(dir)"
        case .trajectoryExportFailed:
            "exportClubTrajectory() returned nil (JSON encoding failed)"
        case let .batchDirectoryMissing(dir):
            "Batch directory does not exist: \(dir)"
        case let .batchNoClips(dir):
            "No .mov/.mp4 files found in: \(dir)"
        }
    }
}

// MARK: - CLIArgs

enum CLIMode {
    case single(videoPath: String)
    case batch(directory: String)
    case compare(a: String, b: String)
}

struct CLIArgs {
    var mode: CLIMode
    var verbose = false
    var jsonPath: String?
    var trailInputsPath: String?
    var personHeight: Float = 1.75
    var clubType: ClubType = .unknown
    /// Off by default, as in the app since 18 Nov 2026
    var earlyExit = false
    /// `--wrist-crop`: detect the club on a crop around the wrists, as the app did until
    /// 15 Nov 2026, for comparing against the whole-picture default
    var wristGuidedCrop = false
    /// `--no-motion`: leave out the head from what moves in the picture (`MotionHeadStage`), for
    /// comparing against the detector alone
    var motionHeads = true
    /// `--no-sound`: impact from the head's return to the address position only
    var strikeSound = true
    /// `--tracker-fallbacks`: run the Vision tracker and optical flow where the detector misses,
    /// as the app did until 16 Nov 2026 (their heads are not used)
    var trackerFallbacks = false
    /// `--pose-every-frame`: the body pose on every analysed frame, as until 16 Nov 2026
    var poseOnEveryFrame = false
    /// `--body-3d`: the 3D body, 3D club and body measurements, as until 18 Nov 2026
    var bodyIn3D = false
    /// `--club-frames full|plain|sharp`: how a frame is made ready for the club detector
    var clubFrames = ClubFramePreparation.standard
    /// `--bgra`: read the video's frames converted to BGRA, as the app did until 16 Nov 2026
    var bgraFrames = false
    /// `--window-skip <n>`: inside the swing's window run the models on every (n+1)th frame and
    /// leave the frames between to the motion stage
    var windowFrameSkip: Int?
    /// `--rest-skip <n>`: inside the swing's window, while the club is at rest, run the models on
    /// every (n+1)th frame
    var windowRestSkip: Int?
    /// `--outside-skip <n>`: outside the swings' windows run the models on every (n+1)th frame
    var outsideWindowFrameSkip: Int?
    /// `--sidecar auto|<path>`. nil → no sidecar lookup.
    var sidecar: String?
    /// `--ground-truth <gt.json>`: phase transitions fallback when the pipeline emits no phases.
    var groundTruthPath: String?
    /// `--shutter 1/N`: assumed exposure for the streak estimate when no sidecar is available.
    var shutterOverride: Double?
    /// `--every-frame` (0) or `--frame-skip <n>`: frames skipped between processed frames.
    /// nil → the production tier default (every 8th frame at 240 fps, every 4th at 120, every 2nd at 60).
    var frameSkipOverride: Int?
    /// `--impact-frame <n|auto>`: evaluation windows anchored on an impact frame chosen
    /// independently of the pipeline's phase labels. nil → pipeline phases (then ground truth).
    var impactAnchor: ClubTrackingEvaluation.ImpactAnchor?
}

func parseArgs() -> CLIArgs? {
    let args = CommandLine.arguments
    guard args.count >= 2 else {
        printUsage()
        return nil
    }

    var mode: CLIMode?
    var cli = CLIArgs(mode: .single(videoPath: ""))
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--batch":
            i += 1
            guard i < args.count else {
                writeStderr("--batch requires a directory argument")
                return nil
            }
            guard mode == nil else {
                writeStderr("--batch cannot be combined with a video path or --compare")
                return nil
            }
            mode = .batch(directory: args[i])
        case "--compare":
            guard i + 2 < args.count else {
                writeStderr("--compare requires two video paths")
                return nil
            }
            guard mode == nil else {
                writeStderr("--compare cannot be combined with a video path or --batch")
                return nil
            }
            mode = .compare(a: args[i + 1], b: args[i + 2])
            i += 2
        case "--sidecar":
            i += 1
            guard i < args.count else {
                writeStderr("--sidecar requires 'auto' or a path")
                return nil
            }
            cli.sidecar = args[i]
        case "--ground-truth":
            i += 1
            guard i < args.count else {
                writeStderr("--ground-truth requires a path to a *_clubhead_gt.json")
                return nil
            }
            cli.groundTruthPath = args[i]
        case "--shutter":
            i += 1
            guard i < args.count, let seconds = CaptureProbeSidecar.parseShutter(args[i]) else {
                writeStderr("--shutter requires an exposure like 1/2000 or 0.0005")
                return nil
            }
            cli.shutterOverride = seconds
        case "--verbose", "-v":
            cli.verbose = true
        case "--json":
            i += 1
            guard i < args.count else {
                writeStderr("--json requires a path argument")
                return nil
            }
            cli.jsonPath = args[i]
        case "--dump-trail-inputs":
            i += 1
            guard i < args.count else {
                writeStderr("--dump-trail-inputs requires a path argument")
                return nil
            }
            cli.trailInputsPath = args[i]
        case "--height":
            i += 1
            guard i < args.count, let h = Float(args[i]), h >= 1.2, h <= 2.5 else {
                writeStderr("--height requires a realistic value in meters (1.2–2.5)")
                return nil
            }
            cli.personHeight = h
        case "--club":
            i += 1
            guard i < args.count else {
                writeStderr("--club requires a type (driver, iron7, wedge, etc.)")
                return nil
            }
            cli.clubType = parseClubType(args[i])
        case "--early-exit":
            cli.earlyExit = true
        case "--no-early-exit":
            // The default since 18 Nov 2026; still accepted
            cli.earlyExit = false
        case "--wrist-crop":
            cli.wristGuidedCrop = true
        case "--no-motion":
            cli.motionHeads = false
        case "--no-sound":
            cli.strikeSound = false
        case "--tracker-fallbacks":
            cli.trackerFallbacks = true
        case "--pose-every-frame":
            cli.poseOnEveryFrame = true
        case "--body-3d":
            cli.bodyIn3D = true
        case "--club-frames":
            i += 1
            switch i < args.count ? args[i] : "" {
            case "full": cli.clubFrames = .fullSize
            case "plain": cli.clubFrames = .shrunk(sharp: false)
            case "sharp": cli.clubFrames = .shrunk(sharp: true)
            default:
                writeStderr("--club-frames takes full, plain or sharp")
                return nil
            }
        case "--bgra":
            cli.bgraFrames = true
        case "--window-skip":
            i += 1
            guard i < args.count, let value = Int(args[i]), value >= 0 else {
                writeStderr("--window-skip requires a number of frames (0 = every frame)")
                return nil
            }
            cli.windowFrameSkip = value
        case "--rest-skip":
            i += 1
            guard i < args.count, let value = Int(args[i]), value >= 0 else {
                writeStderr("--rest-skip requires a number of frames (0 = every frame)")
                return nil
            }
            cli.windowRestSkip = value
        case "--outside-skip":
            i += 1
            guard i < args.count, let value = Int(args[i]), value >= 0 else {
                writeStderr("--outside-skip requires a number of frames")
                return nil
            }
            cli.outsideWindowFrameSkip = value
        case "--impact-frame":
            i += 1
            guard i < args.count else {
                writeStderr("--impact-frame requires a frame number or 'auto'")
                return nil
            }
            if args[i] == "auto" {
                cli.impactAnchor = .auto
            } else if let n = Int(args[i]), n >= 0 {
                cli.impactAnchor = .explicit(n)
            } else {
                writeStderr("--impact-frame requires a non-negative frame number or 'auto'")
                return nil
            }
        case "--every-frame":
            cli.frameSkipOverride = 0
        case "--frame-skip":
            i += 1
            guard i < args.count, let n = Int(args[i]), n >= 0, n <= 59 else {
                writeStderr("--frame-skip requires a whole number of frames to skip (0–59)")
                return nil
            }
            cli.frameSkipOverride = n
        case "--help", "-h":
            printUsage()
            return nil
        default:
            if args[i].hasPrefix("-") {
                writeStderr("Unknown option: \(args[i])")
                printUsage()
                return nil
            }
            guard mode == nil else {
                writeStderr("Unexpected extra argument: \(args[i])")
                printUsage()
                return nil
            }
            mode = .single(videoPath: args[i])
        }
        i += 1
    }

    guard let mode else {
        writeStderr("A video path, --batch <dir> or --compare <A> <B> is required")
        printUsage()
        return nil
    }
    cli.mode = mode
    return cli
}

func printUsage() {
    let usage = """
    Usage: PipelineDiagnostics <video_path> [options]
           PipelineDiagnostics --batch <dir> [options]
           PipelineDiagnostics --compare <video_A> <video_B> [options]

    Modes:
      <video_path>            Analyse one clip: full report + "Club Detection by Phase"
      --batch <dir>           Analyse every .mov/.mp4 directly in <dir>; prints one row per clip
                              and writes <dir>/summary.csv
      --compare <A> <B>       Analyse two clips and print their per-phase tables side by side

      --replay-trails <inputs folder> <output folder> [aspect]
                              Replay the club-trail stage and the swing finder on every
                              *.inputs.json (--dump-trail-inputs) in a folder, without the videos;
                              writes <stem>.trail.json each

    Options:
      --verbose, -v           Per-frame detail logging
      --json <path>           Export full results to JSON, plus <stem>_trajectory.json for
                              MLTraining/Scripts/evaluate_club_tracking.py (single mode)
      --dump-trail-inputs <path>
                              Save what the club-trail stage was given (raw heads, wrists,
                              frame times) as compact JSON, to replay the stage without the
                              video. The swing-set fixtures are made this way (single mode)
      --sidecar auto|<path>   Capture-probe sidecar (<clip>.json when 'auto'): exposure samples,
                              requested shutter, thermal state
      --ground-truth <path>   *_clubhead_gt.json; its phaseTransitions define the windows when
                              the pipeline produces no usable phases (single/compare mode)
      --shutter <1/N>         Assumed exposure for the streak estimate when there is no sidecar
      --height <meters>       Person height for 3D scaling (1.2–2.5, default: 1.75)
      --club <type>           Club type hint (driver, iron7, pw, sw, etc.)
      --early-exit            Stop reading once a swing looks finished (off by default, as in
                              the app: a practice swing could end the clip before the real one)
      --wrist-crop            Detect the club on a crop around the wrists (the app's behaviour
                              until 15 Nov 2026). Default: the whole picture.
      --no-motion             Detector only: leave out the club head found from what moves
                              between frames on a still camera
      --no-sound              Impact from the head's return to the address position only, not
                              from the sound of the strike
      --club-frames <way>     How a frame is made ready for the club detector: full (handed to
                              Vision whole, the way until 16 Nov 2026), plain (shrunk first) or
                              sharp (shrunk first with a Lanczos filter; the default)
      --pose-every-frame      Run the body pose on every analysed frame (the way until 16 Nov
                              2026), not only as often as the hands need it
      --body-3d               Lift the body to 3D and compute the body measurements, club speed
                              and plane deviation (the way until 18 Nov 2026; no 3D model ships,
                              so the 3D body is the geometric stand-in)
      --tracker-fallbacks     Run the Vision tracker and optical flow on frames the detector
                              misses (the app's way until 16 Nov 2026; their heads are not used)
      --bgra                  Read frames converted to BGRA (the app's way until 16 Nov 2026).
                              Default: as the decoder produces them, with no conversion
      --window-skip <n>       Inside the swing's window, while the club moves slowly, run the pose
                              and the club detector on every (n+1)th frame (default 1; 0 = every
                              frame). Moving fast or not seen, it is always every frame.
      --rest-skip <n>         The same while the club is at rest: address, the held finish
                              (default 3; 0 = every frame)
      --outside-skip <n>      Outside the swings' windows run them on every (n+1)th frame
                              (default 31; 7 is what it was)
      --every-frame           Process every frame at the clip's native rate. The production
                              default samples ~30 detections/s (every 8th frame at 240 fps)
      --frame-skip <n>        Process every (n+1)th frame (0 = every frame)
      --impact-frame <n|auto> Anchor the per-phase windows on this impact frame instead of the
                              pipeline's phase labels: top→impact = the 0.30 s before it,
                              impact→finish = the 0.50 s after. 'auto' takes the frame of peak
                              raw YOLO head speed. Use when the phase labels are in doubt.
      --help, -h              Show this help

    Examples:
      swift run PipelineDiagnostics ../TestVideos/DTL_test.mp4
      swift run PipelineDiagnostics ../TestVideos/DTL_test.mp4 --verbose
      swift run PipelineDiagnostics ../TestVideos/DTL_test.mp4 --json /tmp/results.json
      swift run PipelineDiagnostics ../TestVideos/DTL_test.mp4 --height 1.83 --club driver
      swift run PipelineDiagnostics clip.mov --sidecar auto --ground-truth ../TestVideos/GroundTruth/clip_clubhead_gt.json
      swift run PipelineDiagnostics --batch ~/CaptureProbe --sidecar auto
      swift run PipelineDiagnostics --compare a.mov b.mov --sidecar auto
    """
    print(usage)
}

func parseClubType(_ str: String) -> ClubType {
    let lower = str.lowercased()
    // Match raw value or display name from the enum
    for club in ClubType.allCases where club.rawValue == lower || club.displayName.lowercased() == lower {
        return club
    }
    // Common CLI shorthands
    switch lower {
    case "d": return .driver
    case "pw": return .pitchingWedge
    case "sw": return .sandWedge
    case "lw": return .lobWedge
    case "gw": return .gapWedge
    default:
        writeStderr("Unknown club type '\(str)', using .unknown")
        return .unknown
    }
}

// MARK: - Output Helpers

func writeStderr(_ msg: String) {
    fputs(msg + "\n", stderr)
}

private let progressBarWidth = 40

func progressBar(_ fraction: Double) {
    let filled = min(progressBarWidth, Int(fraction * Double(progressBarWidth)))
    let bar = String(repeating: "=", count: filled) + String(repeating: " ", count: progressBarWidth - filled)
    fputs("\r[\(bar)] \(Int(fraction * 100))%", stderr)
}

// MARK: - VideoMeta

struct VideoMeta {
    let frameRate: Double
    let duration: TimeInterval
    let orientation: VideoOrientation
    let totalFrames: Int
    /// Physical (storage) resolution before rotation
    let storageWidth: Int
    let storageHeight: Int

    /// The stored picture's width / height, before rotation. The pipeline is given the displayed
    /// picture's instead (see the `analyze` call).
    var aspectRatio: Float {
        guard storageWidth > 0, storageHeight > 0 else { return 16.0 / 9.0 }
        return Float(storageWidth) / Float(storageHeight)
    }

    /// Display (rotated) resolution: the space the pipeline's normalised club coordinates live in
    /// (`ClubComponent.boundingBox` is display space). A 90° preferredTransform swaps the axes.
    var displayWidth: Int {
        orientation.requiresTransform && orientation != .portraitUpsideDown ? storageHeight : storageWidth
    }

    var displayHeight: Int {
        orientation.requiresTransform && orientation != .portraitUpsideDown ? storageWidth : storageHeight
    }
}

func loadVideoMetadata(url: URL) async throws -> VideoMeta {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    guard let track = tracks.first else {
        throw DiagnosticsError.noVideoTrack
    }

    let frameRate = try await Double(track.load(.nominalFrameRate))
    let duration = try await asset.load(.duration).seconds
    let transform = try await track.load(.preferredTransform)
    let orientation = VideoOrientation.detect(from: transform)
    let totalFrames = Int(duration * frameRate)
    let naturalSize = try await track.load(.naturalSize)

    return VideoMeta(
        frameRate: frameRate,
        duration: duration,
        orientation: orientation,
        totalFrames: totalFrames,
        storageWidth: Int(naturalSize.width),
        storageHeight: Int(naturalSize.height)
    )
}

// MARK: - Verbose Per-Frame Output

func printVerboseFrame(_ frameIndex: Int, _ data: FrameData) {
    let phaseStr = if let p = data.phase {
        "\(p.phase.displayName) conf=\(String(format: "%.2f", p.confidence))"
    } else {
        "none"
    }

    print("Frame \(frameIndex) (t=\(String(format: "%.3f", data.timestamp))s) phase=\(phaseStr)")

    if let pose3D = data.pose3D {
        let keyJoints: [(String, JointIndex)] = [
            ("pelvis", .pelvis), ("lWrist", .leftWrist), ("rWrist", .rightWrist),
            ("lShoulder", .leftShoulder), ("rShoulder", .rightShoulder),
        ]
        for (name, idx) in keyJoints {
            if let j = pose3D.joint(at: idx) {
                let p = j.position
                print(
                    "  3D \(name): (\(String(format: "%.2f", p.x)), \(String(format: "%.2f", p.y)), \(String(format: "%.2f", p.z))) conf=\(String(format: "%.2f", j.confidence))"
                )
            }
        }
    }

    if let club = data.club {
        print("  Club: source=\(club.source) components=\(club.components.count)")
    }
}

// MARK: - Main Report

func printReport(
    videoURL: URL,
    meta: VideoMeta,
    result: SwingAnalysisResult,
    cli: CLIArgs
) {
    let rates = SwingDiagnosticsEngine.detectionRates(from: result.frames)
    let bones = SwingDiagnosticsEngine.boneStats(from: result.frames)
    let phases = SwingDiagnosticsEngine.phaseSequence(from: result.frames)

    // Header
    print("\n\u{2550}\u{2550}\u{2550} Pipeline Diagnostics \u{2550}\u{2550}\u{2550}")
    print(
        "Video: \(videoURL.lastPathComponent) (\(String(format: "%.1f", meta.duration))s, \(Int(meta.frameRate))fps, \(result.frames.count) of \(meta.totalFrames) frames processed, \(meta.orientation.description))"
    )
    if let view = result.cameraView {
        print("Camera View: \(view.rawValue)")
    }
    if let swing = result.clubSwing {
        // A swing whose start was not seen has no tempo: its takeaway is only the last moment
        // the club was seen at rest
        let tempo = swing.startUnseenUntil.map { String(format: "none (the start was not seen: no club head until %.2f s)", $0) }
            ?? String(format: "%.1f:1", swing.tempoRatio)
        let frames = "takeaway f\(swing.takeaway.frameIndex), top f\(swing.top.frameIndex), impact f\(swing.impact.frameIndex)"
        print("Swing (from the club): \(frames), tempo \(tempo)")
    } else {
        print("Swing (from the club): none found")
    }
    if let proposals = result.clubTrailInputs?.proposals {
        print("Club proposals: more than one on \(proposals.withSeveral) frames; another than the most confident is the club on \(proposals.changed)")
        if let atRest = proposals.changedAtRest, let notTheClub = proposals.notTheClubAtRest, atRest + notTheClub > 0 {
            print(
                "Club at rest: on \(atRest) frames the proposal lying on the resting club is the club; "
                    + "on \(notTheClub) the mark is not the club and the frame has none"
            )
        }
    }
    if cli.personHeight != 1.75 {
        print("Person Height: \(String(format: "%.2f", cli.personHeight))m")
    }
    if cli.clubType != .unknown {
        print("Club: \(cli.clubType.displayName)")
    }

    // Timing — read from pipeline metrics for clock consistency
    if let m = result.pipelineMetrics {
        print("\n\u{2500}\u{2500} Timing \u{2500}\u{2500}")
        print("Total:          \(String(format: "%.2f", m.totalDurationSeconds))s")
        print("  Pass 1:       \(String(format: "%.2f", m.pass1DurationSeconds))s (\(Int(m.pass1FPS)) fps effective)")
        print("  Pass 2:       \(String(format: "%.2f", m.pass2DurationSeconds))s")

        let s = m.pass2Stages
        print("    Club Trail:       \(String(format: "%.2f", s.clubTrail))s")
        print("    Phase Refine:     \(String(format: "%.2f", s.phaseRefinement))s")
        print("    Camera View:      \(String(format: "%.2f", s.cameraView))s")
        print("    Biomechanics 3D:  \(String(format: "%.2f", s.biomechanics3D))s")
        print("    Impact Refine:    \(String(format: "%.2f", s.impactRefinement))s")
        print("    Ball Flight:      \(String(format: "%.2f", s.ballFlight))s")
        print("    Shot Outcome:     \(String(format: "%.2f", s.shotOutcome))s")
        print("    Validation:       \(String(format: "%.2f", s.validation))s")
        print(
            "  Frame P50/P95/Max:  \(String(format: "%.1f", m.p50FrameInferenceMs))ms / \(String(format: "%.1f", m.p95FrameInferenceMs))ms / \(String(format: "%.1f", m.maxFrameInferenceMs))ms"
        )
    }

    // Detection Rates
    print("\n\u{2500}\u{2500} Detection Rates \u{2500}\u{2500}")
    print("Pose:  \(rates.formatted(rates.poseCount))")
    print("Club:  \(rates.formatted(rates.clubCount))")
    print("Phase: \(rates.formatted(rates.phaseCount))")
    print("3D:    \(rates.formatted(rates.pose3DCount))")

    // Phase Sequence
    if !phases.isEmpty {
        print("\n\u{2500}\u{2500} Phase Sequence \u{2500}\u{2500}")
        let phaseStrs = phases.map { run in
            if run.startFrame == run.endFrame {
                return "\(run.phase.displayName)(\(run.startFrame))"
            }
            return "\(run.phase.displayName)(\(run.startFrame)-\(run.endFrame))"
        }
        // Wrap at 80 chars
        var line = ""
        for (i, s) in phaseStrs.enumerated() {
            let sep = i == 0 ? "" : " \u{2192} "
            if line.count + sep.count + s.count > 80, !line.isEmpty {
                print(line)
                line = s
            } else {
                line += sep + s
            }
        }
        if !line.isEmpty { print(line) }
    }

    // 3D Pose Quality
    if !bones.isEmpty {
        print("\n\u{2500}\u{2500} 3D Pose Quality \u{2500}\u{2500}")

        if let meanConf = SwingDiagnosticsEngine.meanReconstructionConfidence(from: result.frames) {
            print("Mean reconstruction confidence: \(String(format: "%.2f", meanConf))")
        }

        if let (meanCV, rating) = SwingDiagnosticsEngine.boneQualityRating(from: bones) {
            print("Bone length consistency (CV): \(String(format: "%.1f", meanCV))% (\(rating))")
        }

        for bone in bones {
            print(
                "  \(bone.name.padding(toLength: 16, withPad: " ", startingAt: 0)) \(String(format: "%.3f", bone.meanLength))m \u{00B1} \(String(format: "%.3f", bone.standardDeviation))"
            )
        }
    }

    // Key Metrics
    if let m = result.metrics {
        print("\n\u{2500}\u{2500} Key Metrics \u{2500}\u{2500}")
        print("X-Factor (top):           \(String(format: "%.1f", m.xFactorAtTop))\u{00B0}")
        print("Shoulder turn (top):      \(String(format: "%.1f", m.shoulderRotationAtTop))\u{00B0}")
        print("Hip turn (top):           \(String(format: "%.1f", m.hipRotationAtTop))\u{00B0}")
        print("Spine tilt (impact):      \(String(format: "%.1f", m.spineTiltAtImpact))\u{00B0}")
        // Zero is "none": no downswing found, or the start of the backswing not seen
        print("Tempo ratio:              \(m.tempoRatio > 0 ? String(format: "%.1f:1", m.tempoRatio) : "none")")
        print("Kinematic sequence:       \(String(format: "%.0f", m.kinematicSequenceScore))/100")
        if let speed = m.clubHeadSpeedAtImpact {
            print("Club speed (impact):      \(String(format: "%.1f", speed)) mph")
        }
        if let handSpeed = m.handSpeedAtImpact {
            print("Hand speed (impact):      \(String(format: "%.1f", handSpeed)) mph")
        }
    }

    // Shot Outcome
    if let outcome = result.shotOutcome {
        print("\n\u{2500}\u{2500} Shot Outcome \u{2500}\u{2500}")
        print("Shape:         \(outcome.shape)")
        print("Club path:     \(String(format: "%.1f", outcome.clubPathDegrees))\u{00B0}")
        print("Face angle:    \(String(format: "%.1f", outcome.faceAngleDegrees))\u{00B0}")
        print("Face-to-path:  \(String(format: "%.1f", outcome.faceToPathDegrees))\u{00B0}")
        print("Confidence:    \(String(format: "%.0f", outcome.confidence * 100))%")
    }

    // Validation Summary
    if let validation = result.validationResult {
        print(
            "\nValidation Score: \(String(format: "%.0f", validation.overallScore))/100 (\(validation.featuresEvaluated) features evaluated)"
        )
    }

    // Errors
    if let error = result.error {
        print("\n\u{26A0}\u{FE0F} Pipeline Error: [\(error.code)] \(error.message)")
    }
}

// MARK: - JSON Export

func exportJSON(result: SwingAnalysisResult, to path: String) throws {
    let resolved = URL(fileURLWithPath: path).standardizedFileURL

    // Validate parent directory exists
    let parentDir = resolved.deletingLastPathComponent()
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: parentDir.path, isDirectory: &isDir), isDir.boolValue else {
        throw DiagnosticsError.jsonDirectoryMissing(parentDir.path)
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(result)
    try data.write(to: resolved, options: .atomic)
    print("\nJSON exported to: \(resolved.lastPathComponent) (\(data.count / 1024) KB)")

    // Companion trajectory file for MLTraining/Scripts/evaluate_club_tracking.py:
    // <out stem>_trajectory.json next to the main export.
    let stem = resolved.deletingPathExtension().lastPathComponent
    let trajectoryPath = resolved.deletingLastPathComponent().appendingPathComponent("\(stem)_trajectory.json")
    guard let trajectoryData = result.exportClubTrajectory() else {
        throw DiagnosticsError.trajectoryExportFailed
    }
    try trajectoryData.write(to: trajectoryPath, options: .atomic)
    print("Trajectory exported to: \(trajectoryPath.lastPathComponent) (\(trajectoryData.count / 1024) KB)")
}

// MARK: - Clip Analysis

struct ClipRun {
    let videoURL: URL
    let meta: VideoMeta
    let result: SwingAnalysisResult
    let evaluation: ClubTrackingEvaluation
}

/// Load metadata, run the production pipeline on one clip and build the club-tracking evaluation.
func analyzeClip(path: String, cli: CLIArgs, groundTruth: ClubHeadGroundTruth?) async throws -> ClipRun {
    let videoURL = URL(fileURLWithPath: path).standardizedFileURL
    guard FileManager.default.fileExists(atPath: videoURL.path) else {
        throw DiagnosticsError.videoNotFound(videoURL.path)
    }

    writeStderr("Loading video metadata...")
    let meta = try await loadVideoMetadata(url: videoURL)
    writeStderr(
        "  \(videoURL.lastPathComponent): \(String(format: "%.1f", meta.duration))s, \(Int(meta.frameRate))fps, \(meta.orientation.description)"
    )

    // Sidecar (optional). A missing or non-sidecar file is reported, not fatal.
    var sidecar: CaptureProbeSidecar?
    var sidecarNote: String?
    if let option = cli.sidecar {
        let sidecarURL = resolveSidecarPath(option: option, videoURL: videoURL)
        do {
            sidecar = try loadSidecar(at: sidecarURL)
            writeStderr("  Sidecar: \(sidecarURL.lastPathComponent)")
        } catch {
            sidecarNote = "no sidecar (\(error))"
            writeStderr("  Sidecar: \(error)")
        }
    } else {
        sidecarNote = "no sidecar requested (pass --sidecar auto)"
    }

    // Create pipeline with production services (mirrors LiveServiceContainer)
    let pipeline = try SwingAnalysisPipeline.makeProductionPipeline(clubFrames: cli.clubFrames)
    let source = AssetReaderFrameSource(url: videoURL, pixelFormat: cli.bgraFrames ? .bgra : .native)
    let frameRate = meta.frameRate
    let completionConfig: SwingAnalysisPipeline.CompletionConfig = cli.earlyExit ? .default : .disabled

    writeStderr("Running pipeline...")
    writeStderr(
        "  Resolution: \(meta.storageWidth)x\(meta.storageHeight) (AR: \(String(format: "%.3f", meta.aspectRatio))), display \(meta.displayWidth)x\(meta.displayHeight)"
    )

    let result = try await pipeline.analyze(
        source: source,
        frameRate: frameRate,
        clubType: cli.clubType,
        // Tell Vision how the buffer is oriented, as `analyze(asset:)` does in the app. Without
        // it Vision ran on the unrotated buffer, where VisionPose2DService's inverted-pose check
        // compares shoulder and hip heights of a body lying sideways and flipped 116 of 166
        // frames 180° at random on the owner's 15 Nov face-on driver (17 Nov 2026).
        imageOrientation: meta.orientation.toCGImagePropertyOrientation,
        displayOrientation: meta.orientation,
        // The displayed picture's width / height, as the app passes it
        // (`SwingAnalysisPipeline.analyze(asset:)`). Until 15 Nov 2026 this was the stored
        // picture's, 1.78 for a portrait clip whose club and pose coordinates are in a 0.56 frame:
        // sideways distances came out three times too long, and the swing locator opened a window
        // on IMG_0066 where nothing was swung.
        videoAspectRatio: meta.displayHeight > 0 ? Float(meta.displayWidth) / Float(meta.displayHeight) : meta.aspectRatio,
        personHeight: cli.personHeight,
        totalFrames: meta.totalFrames,
        completionConfig: completionConfig,
        detectionConfig: cli.frameSkipOverride.map {
            AdaptiveDetectionConfig(frameRate: frameRate, frameSkipOverride: $0)
        },
        wristGuidedCrop: cli.wristGuidedCrop,
        motionHeads: cli.motionHeads,
        strikeSound: cli.strikeSound,
        trackerFallbacks: cli.trackerFallbacks,
        poseOnEveryFrame: cli.poseOnEveryFrame,
        bodyIn3D: cli.bodyIn3D,
        windowFrameSkip: cli.windowFrameSkip,
        windowRestSkip: cli.windowRestSkip,
        outsideWindowFrameSkip: cli.outsideWindowFrameSkip,
        onProgress: { @Sendable fraction in
            progressBar(fraction)
        }
    )

    // Clear progress bar
    fputs("\r\(String(repeating: " ", count: progressBarWidth + 8))\r", stderr)
    if let m = result.pipelineMetrics {
        writeStderr("Pipeline complete in \(String(format: "%.2f", m.totalDurationSeconds))s")
    }

    let evaluation = ClubTrackingEvaluation.build(
        clipName: videoURL.lastPathComponent,
        result: result,
        meta: meta,
        sidecar: sidecar,
        sidecarNote: sidecarNote,
        groundTruth: groundTruth,
        shutterOverride: cli.shutterOverride,
        impactAnchor: cli.impactAnchor
    )

    return ClipRun(videoURL: videoURL, meta: meta, result: result, evaluation: evaluation)
}

func loadGroundTruthIfRequested(_ cli: CLIArgs) -> ClubHeadGroundTruth? {
    guard let path = cli.groundTruthPath else { return nil }
    do {
        return try loadGroundTruth(at: path)
    } catch {
        writeStderr("Failed to load ground truth \(path): \(error)")
        Foundation.exit(1)
    }
}

// MARK: - Modes

func runSingle(videoPath: String, cli: CLIArgs) async throws {
    let groundTruth = loadGroundTruthIfRequested(cli)
    let run = try await analyzeClip(path: videoPath, cli: cli, groundTruth: groundTruth)

    // Verbose per-frame output
    if cli.verbose {
        print("\n\u{2500}\u{2500} Per-Frame Detail \u{2500}\u{2500}")
        for frameIndex in run.result.frames.keys.sorted() {
            if let data = run.result.frames[frameIndex] {
                printVerboseFrame(frameIndex, data)
            }
        }
    }

    // Summary report (always)
    printReport(videoURL: run.videoURL, meta: run.meta, result: run.result, cli: cli)
    printClubDetectionByPhase(run.evaluation)

    if let trailInputsPath = cli.trailInputsPath {
        do {
            guard let inputs = run.result.clubTrailInputs else {
                writeStderr("No club-trail inputs: the pipeline stopped before the club stage")
                Foundation.exit(1)
            }
            let data = try JSONEncoder().encode(inputs)
            try data.write(to: URL(fileURLWithPath: trailInputsPath).standardizedFileURL, options: .atomic)
            print("\nClub-trail inputs: \(inputs.observations.count) observations, \(inputs.targets.count) frames without a head (\(data.count / 1024) KB)")
        } catch {
            writeStderr("Failed to save club-trail inputs: \(error)")
            Foundation.exit(1)
        }
    }

    // JSON export (+ trajectory companion)
    if let jsonPath = cli.jsonPath {
        do {
            try exportJSON(result: run.result, to: jsonPath)
        } catch {
            writeStderr("Failed to export JSON: \(error)")
            Foundation.exit(1)
        }
    }
}

func runBatch(directory: String, cli: CLIArgs) async throws {
    let dir = URL(fileURLWithPath: directory).standardizedFileURL
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
        throw DiagnosticsError.batchDirectoryMissing(dir.path)
    }
    let clips = try batchClipURLs(in: dir)
    guard !clips.isEmpty else {
        throw DiagnosticsError.batchNoClips(dir.path)
    }
    if cli.jsonPath != nil {
        writeStderr("--json is ignored in --batch mode (summary.csv is written instead)")
    }

    var rows: [BatchRow] = []
    for (index, clip) in clips.enumerated() {
        writeStderr("\n[\(index + 1)/\(clips.count)] \(clip.lastPathComponent)")
        do {
            let run = try await analyzeClip(path: clip.path, cli: cli, groundTruth: nil)
            rows.append(BatchRow.from(evaluation: run.evaluation))
            if cli.verbose {
                printClubDetectionByPhase(run.evaluation)
            }
        } catch {
            writeStderr("  FAILED: \(error)")
            rows.append(BatchRow.failed(name: clip.lastPathComponent, error: "\(error)"))
        }
    }

    printBatchTable(rows)
    let csvURL = dir.appendingPathComponent("summary.csv")
    try writeBatchCSV(rows, to: csvURL)
    print("\nCSV written to: \(csvURL.path)")
}

func runCompare(a: String, b: String, cli: CLIArgs) async throws {
    let groundTruth = loadGroundTruthIfRequested(cli)
    if cli.jsonPath != nil {
        writeStderr("--json is ignored in --compare mode")
    }
    let runA = try await analyzeClip(path: a, cli: cli, groundTruth: groundTruth)
    let runB = try await analyzeClip(path: b, cli: cli, groundTruth: groundTruth)

    print("\n\u{2550}\u{2550}\u{2550} A: \(runA.videoURL.lastPathComponent) \u{2550}\u{2550}\u{2550}")
    printClubDetectionByPhase(runA.evaluation)
    print("\n\u{2550}\u{2550}\u{2550} B: \(runB.videoURL.lastPathComponent) \u{2550}\u{2550}\u{2550}")
    printClubDetectionByPhase(runB.evaluation)
    printComparison(runA.evaluation, runB.evaluation)
}

// MARK: - Replay

/// What the club-trail stage and the swing finder make of saved inputs (`--dump-trail-inputs`),
/// without the video or the models: for scoring a change to either on a whole clip set in seconds.
/// Writes `<stem>.trail.json` per inputs file: the found swing, every trail point and what was
/// dropped, rule by rule.
func runReplay(inputs folder: String, output: String, aspect: Double) throws {
    struct Replay: Encodable {
        struct Point: Encodable {
            let frame: Int
            let time: Double
            let x: Double
            let y: Double
            let measured: Bool
        }

        let swing: SwingFinder.Swing?
        let golferHeight: Double?
        let points: [Point]
        let beyondReach: [Int]
        let strays: [Int]
        let rejected: [String: Int]
        /// The frames each of the gate's rules dropped, by the rule's short name
        let rejectedFrames: [String: [Int]]
    }
    let manager = FileManager.default
    try manager.createDirectory(atPath: output, withIntermediateDirectories: true)
    let files = try manager.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".inputs.json") }.sorted()
    let replayOnsets = try ProcessInfo.processInfo.environment["REPLAY_SOUND_ONSETS"].map {
        try JSONDecoder().decode([String: Double].self, from: Data(contentsOf: URL(fileURLWithPath: $0)))
    }
    for file in files {
        let inputs = try JSONDecoder().decode(
            ClubTrailInputs.self, from: Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(file))
        )
        let environment = ProcessInfo.processInfo.environment
        // Inputs saved before 16 Nov 2026 hold the pose's wrists as they came; tracking the hands
        // again over ones saved since changes nothing
        let observations = HandsTracker().cleaned(inputs.observations, aspect: CGFloat(aspect), golferHeight: inputs.golferHeight)
        let samples = SwingFinder.samples(from: observations, minConfidence: inputs.minConfidence, within: inputs.denseWindows)
        var swing = SwingFinder().findMainSwing(in: samples, aspect: CGFloat(aspect), golferHeight: inputs.golferHeight, hands: inputs.handsPath ?? [])
        // REPLAY_EXPLAIN: why no swing was found in a clip
        if swing == nil, environment["REPLAY_EXPLAIN"] != nil {
            print("\(file): \(samples.count) samples, windows \(inputs.denseWindows.map { "\($0.count)" } ?? "none")")
            _ = SwingFinder().findSwings(in: samples, aspect: CGFloat(aspect), golferHeight: inputs.golferHeight, hands: inputs.handsPath ?? []) { print("   " + $0) }
        }
        // Saved inputs hold no sound: the run's own summary when it has one, or onsets found
        // elsewhere (REPLAY_SOUND_ONSETS, a JSON file of clip stem to onset time)
        let stem = file.replacingOccurrences(of: ".inputs.json", with: "")
        let heardOnset = environment["REPLAY_NO_SOUND"] != nil ? nil : (replayOnsets?[stem] ?? inputs.strikeSound?.onset)
        var heardAt: TimeInterval?
        if let found = swing, let onset = heardOnset, let golferHeight = inputs.golferHeight {
            let strike = StrikeSound()
            // The finder's own impact, not one a strike sound has already moved
            if let travel = strike.travel(golferHeight: golferHeight, aspect: CGFloat(aspect)),
               let time = strike.impact(
                   onset: onset, bySight: found.impact.time, travel: travel, slack: inputs.frameRate < 200 ? 1 / inputs.frameRate : 0
               ) {
                heardAt = time
                let sorted = observations.sorted { $0.timestamp < $1.timestamp }
                swing = found.with(impact: SwingFinder.moment(at: time, times: sorted.map(\.timestamp), frames: sorted.map(\.frameIndex)))
            }
        }
        let trail = ClubTrailPostProcessor(
            configuration: .standard(
                minConfidence: inputs.minConfidence, aspect: CGFloat(aspect), golferHeight: inputs.golferHeight,
                swing: swing.map { (observations, $0) }, faceOn: !inputs.isDTL,
                strikeHeardAt: environment["REPLAY_NO_STRIKE"] != nil ? nil : heardAt
            ),
            handedness: inputs.handedness
        ).process(observations, targets: inputs.targets, frameRate: inputs.frameRate, joining: inputs.joinedStretches ?? [])
        let replay = Replay(
            swing: swing,
            golferHeight: inputs.golferHeight.map { Double($0) },
            points: trail.points.map {
                .init(frame: $0.frameIndex, time: $0.timestamp, x: Double($0.position.x), y: Double($0.position.y), measured: $0.isMeasured)
            },
            beyondReach: trail.beyondReachFrames,
            strays: trail.strayFrames,
            rejected: trail.rejectionBreakdown,
            rejectedFrames: Dictionary(grouping: trail.rejected, by: { $0.reason.kind }).mapValues { $0.map(\.frameIndex).sorted() }
        )
        let name = file.replacingOccurrences(of: ".inputs.json", with: ".trail.json")
        try JSONEncoder().encode(replay).write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
    }
    print("Replayed \(files.count) clips into \(output)")
}

// MARK: - PipelineDiagnosticsApp

@main
struct PipelineDiagnosticsApp {
    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.count >= 2, arguments[1] == "--replay-trails" {
            guard arguments.count >= 4 else {
                writeStderr("--replay-trails <folder of *.inputs.json> <output folder> [aspect, default 0.5625]")
                Foundation.exit(1)
            }
            do {
                try runReplay(inputs: arguments[2], output: arguments[3], aspect: arguments.count > 4 ? Double(arguments[4]) ?? 0.5625 : 0.5625)
            } catch {
                writeStderr("\(error)")
                Foundation.exit(1)
            }
            return
        }
        guard let cli = parseArgs() else {
            Foundation.exit(1)
        }

        do {
            switch cli.mode {
            case let .single(videoPath):
                try await runSingle(videoPath: videoPath, cli: cli)
            case let .batch(directory):
                try await runBatch(directory: directory, cli: cli)
            case let .compare(a, b):
                try await runCompare(a: a, b: b, cli: cli)
            }
        } catch {
            writeStderr("\(error)")
            Foundation.exit(1)
        }
    }
}
