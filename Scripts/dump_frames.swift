// Dump frames exactly as the pipeline's AssetReaderFrameSource sees them:
// AVAssetReader, no timeRange, 32BGRA output, index = count of copyNextSampleBuffer calls,
// rotated to display orientation like the pipeline's overlays.
//
// Why not ffmpeg: iPhone-trimmed clips (Photos "TRIM") carry an edit list, and ffmpeg starts
// its frame 0 later than AVAssetReader does (160 frames later on IMG_9419.TRIM.MOV, 1 Nov 2026).
// Per-frame overlays drawn on ffmpeg frames are then off by that much and misjudge the pipeline.
// Frame numbers written here match PipelineDiagnostics' report and --json output.
//
// Usage: swiftc -O -o /tmp/dump_frames Scripts/dump_frames.swift
//        /tmp/dump_frames <video> <outDir> <first> <last> [jpegQuality]
import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 5 else {
    FileHandle.standardError.write("usage: dump_frames <video> <outDir> <first> <last> [quality]\n".data(using: .utf8)!)
    exit(2)
}
let url = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])
let first = Int(args[3])!, last = Int(args[4])!
let quality = args.count > 5 ? Double(args[5])! : 0.92
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let sem = DispatchSemaphore(value: 0)
Task {
    do {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw NSError(domain: "dump", code: 1) }
        let transform = try await track.load(.preferredTransform)
        let natural = try await track.load(.naturalSize)
        print("naturalSize=\(natural) transform=\(transform)")
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        out.alwaysCopiesSampleData = false
        reader.add(out)
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "dump", code: 2) }
        let ctx = CIContext()
        // Display orientation: same rule as the pipeline's portrait handling (rotate the sensor frame to display).
        let orient: CGImagePropertyOrientation = {
            if transform.a == 0 && transform.b == 1 && transform.c == -1 && transform.d == 0 { return .right }
            if transform.a == 0 && transform.b == -1 && transform.c == 1 && transform.d == 0 { return .left }
            if transform.a == -1 && transform.d == -1 { return .down }
            return .up
        }()
        print("orientation=\(orient.rawValue)")
        var idx = 0
        var written = 0
        while reader.status == .reading, let sb = out.copyNextSampleBuffer() {
            let pts = CMSampleBufferGetPresentationTimeStamp(sb)
            if idx >= first && idx <= last, let pb = CMSampleBufferGetImageBuffer(sb) {
                let ci = CIImage(cvPixelBuffer: pb).oriented(orient)
                if let cg = ctx.createCGImage(ci, from: ci.extent) {
                    let dst = outDir.appendingPathComponent(String(format: "%05d.jpg", idx))
                    if let d = CGImageDestinationCreateWithURL(dst as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                        CGImageDestinationAddImage(d, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                        CGImageDestinationFinalize(d)
                        written += 1
                    }
                }
                if idx == first || idx == last { print("frame \(idx) pts=\(pts.seconds)") }
            }
            if idx > last { break }
            idx += 1
        }
        print("read \(idx) frames, wrote \(written); reader status=\(reader.status.rawValue)")
    } catch {
        FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
        exit(1)
    }
    sem.signal()
}
sem.wait()
