// MARK: - ClubKeypointReferenceTests.swift

// FlushedGolfCore
// The shipped club keypoint model must reproduce the PyTorch reference on held-out frames.
// Guards against the app loading a different model than the one versioned in MLTraining/Models
// (in Oct 2026 a stale cached compile silently replaced it; see MLTraining/Models/README.md).

import CoreGraphics
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import ImageIO
import Testing

// MARK: - ClubKeypointReferenceTests

@Suite("Club Keypoint Reference")
struct ClubKeypointReferenceTests {
    /// Swift (Vision + YOLOPostProcessor) vs PyTorch measured 0.1–1.6 px on these frames with v10.
    private static let maxKeypointErrorPixels: Double = 3.0
    /// The INT8 Core ML score against PyTorch's: 0.917 vs 0.918 for v10 (31 Oct 2026). Until v11
    /// (19 Nov 2026) this was a fixed floor of 0.7, set from v10's scores on this swing (0.77–0.93);
    /// v11 scored the old frame 42 at 0.59, though on the 17 Nov range clips its median score on the heads
    /// both models found is v10's within 0.01. Matching the reference tests what this suite is for.
    private static let maxConfidenceDifference: Double = 0.05

    @Test("Shipped club keypoint model matches the PyTorch reference on held-out frames")
    func matchesPyTorchReference() async throws {
        let reference = try Self.loadReference()
        #expect(reference.frames.count == 3)

        let service = YOLOPoseClubDetectionService.keypointPose
        for (index, frame) in reference.frames.enumerated() {
            let buffer = try Self.pixelBuffer(named: frame.file)
            let detection = try await service.detectClub(
                in: buffer,
                frameIndex: index,
                timestamp: Double(index),
                displayOrientation: .portrait
            )

            let expected: [(ClubComponentType, [Double])] = [
                (.grip, frame.grip),
                (.shaft, frame.shaft),
                (.clubHead, frame.clubHead),
            ]
            for (type, point) in expected {
                guard let component = detection.components.first(where: { $0.type == type }) else {
                    Issue.record("\(frame.file): no \(type.rawValue) keypoint")
                    continue
                }
                let dx = (Double(component.boundingBox.midX) - point[0]) * Double(reference.frameSize)
                let dy = (Double(component.boundingBox.midY) - point[1]) * Double(reference.frameSize)
                let error = (dx * dx + dy * dy).squareRoot()
                #expect(
                    error <= Self.maxKeypointErrorPixels,
                    "\(frame.file) \(type.rawValue): \(String(format: "%.1f", error)) px from reference"
                )
                #expect(
                    abs(Double(component.confidence) - frame.confidence) <= Self.maxConfidenceDifference,
                    "\(frame.file) \(type.rawValue): confidence \(component.confidence), reference \(frame.confidence)"
                )
            }
        }
    }

    // MARK: - Fixtures

    private struct Reference: Decodable {
        struct Frame: Decodable {
            let file: String
            let confidence: Double
            let grip: [Double]
            let shaft: [Double]
            let clubHead: [Double]
        }

        let frameSize: Int
        let frames: [Frame]
    }

    private static func resourceURL(_ fileName: String) throws -> URL {
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        guard let url = Bundle.module.url(forResource: name, withExtension: ext)
            ?? Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: fileName])
        }
        return url
    }

    private static func loadReference() throws -> Reference {
        try JSONDecoder().decode(Reference.self, from: Data(contentsOf: resourceURL("club_keypoint_reference.json")))
    }

    private static func pixelBuffer(named fileName: String) throws -> CVPixelBuffer {
        guard let source = CGImageSourceCreateWithURL(try resourceURL(fileName) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: fileName])
        }

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            ] as CFDictionary,
            &buffer
        )
        guard let buffer else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: fileName])
        }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }
}
