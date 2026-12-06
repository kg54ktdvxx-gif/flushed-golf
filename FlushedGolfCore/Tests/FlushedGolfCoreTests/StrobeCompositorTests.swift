// MARK: - StrobeCompositorTests.swift

// FlushedGolf - The multi-exposure picture made from real swings (Docs/MULTI_EXPOSURE_TRAIL_STUDY_2026-12-02.md)
//
// The swings stay outside git. Set FG_STROBE_IN to a folder of `<name>.json` (a stored analysis)
// beside `<name>.mov`, FG_STROBE_LIST to a file of names (one a line), and FG_STROBE_OUT to a folder
// for the pictures. Without them the test is skipped. Judge the pictures by eye.

import AVFoundation
import CoreGraphics
import CoreImage
@testable import FlushedGolfCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

struct StrobeCompositorTests {
    private static let environment = ProcessInfo.processInfo.environment

    @Test("The picture from real swings", .enabled(if: environment["FG_STROBE_IN"] != nil && environment["FG_STROBE_OUT"] != nil))
    func realSwings() async throws {
        let input = URL(fileURLWithPath: Self.environment["FG_STROBE_IN"]!)
        let output = URL(fileURLWithPath: Self.environment["FG_STROBE_OUT"]!)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let names = try Self.environment["FG_STROBE_LIST"].map { try String(contentsOfFile: $0, encoding: .utf8) }?
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            ?? FileManager.default.contentsOfDirectory(atPath: input.path).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }
        var report: [String] = []
        for name in names {
            let video = input.appendingPathComponent(name + ".mov")
            let data = try Data(contentsOf: input.appendingPathComponent(name + ".json"))
            let result = try JSONDecoder().decode(SwingAnalysisResult.self, from: data)
            guard let swing = result.clubSwing else { report.append("\(name)\tno swing"); continue }
            let asset = AVURLAsset(url: video)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let rate = Double(try await track.load(.nominalFrameRate))
            let size = try await track.load(.naturalSize).applying(try await track.load(.preferredTransform))
            let aspect = abs(size.width) / max(abs(size.height), 1)
            let started = Date()
            // FG_STROBE_STYLE "review": exactly what the app draws (every head, full strength)
            let asReviewed = (Self.environment["FG_STROBE_STYLE"] ?? "").contains("review")
            var configuration = asReviewed ? StrobePlan.Configuration.review : StrobePlan.Configuration()
            if (Self.environment["FG_STROBE_STYLE"] ?? "").contains("address") { configuration.background = .address }
            switch StrobePlan.make(swing: swing, marks: StrobeCompositor.marks(from: result, aspect: aspect), frameRate: rate, aspect: aspect, configuration: configuration) {
            case let .failure(refusal):
                report.append("\(name)\trefused: \(refusal.rawValue)")
            case let .success(plan):
                // FG_STROBE_STYLE: comma-separated tweaks for comparing looks
                var style = asReviewed ? StrobeCompositor.Style.review : StrobeCompositor.Style()
                for tweak in (Self.environment["FG_STROBE_STYLE"] ?? "").split(separator: ",") {
                    let parts = tweak.split(separator: "=").map(String.init)
                    switch (parts.first, parts.count > 1 ? Double(parts[1]) : nil) {
                    case ("nogolfer", _): style.removesGolfer = false
                    case ("noshadow", _): style.removesShadows = false
                    case ("background", _): style.cutAgainst = .background
                    case let ("low", value?): style.lowDifference = value
                    case let ("high", value?): style.highDifference = value
                    case let ("oldest", value?): style.oldestOpacity = value
                    case let ("back", value?): style.backswingOpacity = value
                    default: break
                    }
                }
                if let debug = Self.environment["FG_STROBE_DEBUG"] {
                    let folder = URL(fileURLWithPath: debug).appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    style.debugDirectory = folder
                }
                let picture = try await StrobeCompositor.render(video: video, plan: plan, style: style)
                let seconds = Date().timeIntervalSince(started)
                let file = output.appendingPathComponent(name + ".jpg")
                let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(destination, picture, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
                #expect(CGImageDestinationFinalize(destination))
                report.append("\(name)\t\(plan.copies.count) copies\t\(String(format: "%.1f", seconds)) s on this Mac")
            }
        }
        try report.joined(separator: "\n").write(to: output.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        print(report.joined(separator: "\n"))
    }
}
