// MARK: - SnapshotTestHelper.swift

// FlushedGolf - Snapshot tests that check the picture: a view of the app is drawn from made-up
// data and compared with a kept reference picture (9 Dec 2026). Until then the snapshot tests
// passed whenever any picture came out.
//
// References are in `Reference/` beside this file, recorded on the simulator named in
// `Reference/device.txt`. To record them again, on purpose, after a change that was looked at:
//   TEST_RUNNER_SNAPSHOT_RECORD=1 xcodebuild test … -only-testing:FlushedGolfTests/<suite>
// A changed reference then shows in `git status`. A failed comparison leaves the new picture and
// the reference in `build/verify/snapshots/` for a look.

import SwiftUI
import Testing
import UIKit

// MARK: - SnapshotRenderer

/// Draws a SwiftUI view as the screen would, dark as the app always is
@MainActor
enum SnapshotRenderer {
    /// One pixel a point: a changed word, colour or layout still shows, and the kept pictures
    /// are a ninth of the screen's own size (about 8 MB at two pixels a point, 9 Dec 2026)
    static let scale: CGFloat = 1

    static func render(_ view: some View, size: CGSize, dynamicTypeSize: DynamicTypeSize = .medium) -> Data {
        let hostingController = UIHostingController(
            rootView: view
                .environment(\.colorScheme, .dark)
                .environment(\.dynamicTypeSize, dynamicTypeSize)
        )
        hostingController.view.backgroundColor = .black

        // In a window, and drawn as the screen draws it: a hosting view outside a window, put
        // through `layer.render`, gave a plain black picture of the right size (seen 7 Dec 2026).
        // The tests run inside the app, so its scene is there to draw in.
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = hostingController
        window.isHidden = false
        hostingController.view.frame = window.bounds
        hostingController.view.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        return data
    }
}

// MARK: - SnapshotPictures

/// The kept pictures and the comparison with them
@MainActor
enum SnapshotPictures {
    /// How many pixels may differ before a picture is called changed. A count, not a share: one
    /// changed digit is under a hundred pixels, a ten-thousandth of a tall picture. The same view
    /// draws the same pixels each time on one simulator, so the allowance is small.
    static let allowedPixels = 20
    /// How far one colour channel of a pixel may move (of 255) and still be the same pixel
    static let channelSlack = 12

    private static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    static let references = here.appendingPathComponent("Reference")
    /// `build/verify/snapshots` at the repository's root (ignored by git)
    static let failures = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("build/verify/snapshots")

    static var isRecording: Bool { ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] == "1" }

    /// The simulator the tests run on, as `device.txt` names the one the references were made on
    static var device: String {
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? UIDevice.current.model
        return "\(model), iOS \(UIDevice.current.systemVersion)"
    }

    /// Draws `view` and compares it with the reference called `name`; while recording, keeps the
    /// drawing as the reference instead
    static func check(
        _ view: some View, named name: String, size: CGSize, dynamicTypeSize: DynamicTypeSize = .medium,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let drawn = SnapshotRenderer.render(view, size: size, dynamicTypeSize: dynamicTypeSize)
        let reference = references.appendingPathComponent("\(name).png")
        let files = FileManager.default
        // One flat colour is a drawing that failed, never a view: a window 3,200 points tall came
        // out plain black on 9 Dec 2026, and would have been kept as a reference
        if isBlank(drawn) {
            Issue.record("\(name): nothing was drawn (one flat colour). Is the picture too tall?", sourceLocation: sourceLocation)
            return
        }
        if isRecording {
            do {
                try files.createDirectory(at: references, withIntermediateDirectories: true)
                try drawn.write(to: reference)
                try (device + "\n").write(to: references.appendingPathComponent("device.txt"), atomically: true, encoding: .utf8)
            } catch {
                Issue.record("\(name): the reference could not be written: \(error)", sourceLocation: sourceLocation)
            }
            return
        }
        guard let kept = try? Data(contentsOf: reference) else {
            Issue.record("\(name): no reference picture at \(reference.path). Record one with SNAPSHOT_RECORD=1.", sourceLocation: sourceLocation)
            return
        }
        let verdict = differingPixels(drawn, kept)
        guard verdict.map({ $0 > allowedPixels }) ?? true else { return }
        try? files.createDirectory(at: failures, withIntermediateDirectories: true)
        try? drawn.write(to: failures.appendingPathComponent("\(name)-new.png"))
        try? kept.write(to: failures.appendingPathComponent("\(name)-reference.png"))
        let madeOn = (try? String(contentsOf: references.appendingPathComponent("device.txt"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let what = verdict.map { "\($0) of its pixels differ from the reference" }
            ?? "its size differs from the reference's"
        let where_ = madeOn == device ? "" : " The references were made on \(madeOn); this is \(device)."
        Issue.record(
            "\(name): \(what) (allowed \(allowedPixels)). Both pictures are in \(failures.path).\(where_)",
            sourceLocation: sourceLocation
        )
    }

    /// How many pixels differ between two PNGs; nil when their sizes differ or one can't be read
    static func differingPixels(_ first: Data, _ second: Data) -> Int? {
        guard let a = pixels(first), let b = pixels(second), a.width == b.width, a.height == b.height else { return nil }
        var differing = 0
        let count = a.width * a.height
        for pixel in 0 ..< count {
            let at = pixel * 4
            if abs(Int(a.bytes[at]) - Int(b.bytes[at])) > channelSlack
                || abs(Int(a.bytes[at + 1]) - Int(b.bytes[at + 1])) > channelSlack
                || abs(Int(a.bytes[at + 2]) - Int(b.bytes[at + 2])) > channelSlack {
                differing += 1
            }
        }
        return differing
    }

    /// Whether a PNG is one colour throughout, or can't be read
    static func isBlank(_ png: Data) -> Bool {
        guard let picture = pixels(png), picture.bytes.count >= 4 else { return true }
        let first = Array(picture.bytes[0 ..< 3])
        return !stride(from: 0, to: picture.bytes.count, by: 4).contains { Array(picture.bytes[$0 ..< $0 + 3]) != first }
    }

    private static func pixels(_ png: Data) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let image = UIImage(data: png)?.cgImage else { return nil }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (bytes, width, height) : nil
    }
}
