// MARK: - ClubFrameShrinkerTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// `ClubFrameShrinker`: a frame stored on its side comes out upright at the detector's size, with
// what was where still where it was.

import CoreGraphics
import CoreVideo
@testable import FlushedGolfCore
import Foundation
import ImageIO
import Testing

@Suite("Club frame shrinker")
struct ClubFrameShrinkerTests {
    /// A 1920 × 1080 picture, black with a white block in its top-left corner (a quarter of each side)
    static func stored() -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault, 1920, 1080, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made
        )
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0 ..< 1080 {
            for x in 0 ..< 1920 {
                let level: UInt8 = x < 480 && y < 270 ? 255 : 0
                let at = base + y * rowBytes + x * 4
                at[0] = level; at[1] = level; at[2] = level; at[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    static func level(_ buffer: CVPixelBuffer, x: Int, y: Int) -> UInt8 {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        return base[y * CVPixelBufferGetBytesPerRow(buffer) + x * 4 + 1]
    }

    @Test("Filmed upright and stored on its side: out upright, 360 by 640, the corner block in its turned place", arguments: [false, true])
    func turnsAndShrinks(sharp: Bool) throws {
        let shrinker = ClubFrameShrinker()
        // `.right`: the stored picture is turned a quarter clockwise to stand upright, so its
        // top-left corner becomes the upright picture's top-right
        let small = try #require(shrinker.shrunk(Self.stored(), orientation: .right, sharp: sharp))
        #expect(CVPixelBufferGetWidth(small.buffer) == 360 && CVPixelBufferGetHeight(small.buffer) == 640)
        #expect(small.fullWidth == 1080 && small.fullHeight == 1920)
        #expect(CVPixelBufferGetPixelFormatType(small.buffer) == kCVPixelFormatType_32BGRA)
        // The block is 270 × 480 of the upright 1080 × 1920: 90 × 160 of the small one, at the top right
        #expect(Self.level(small.buffer, x: 315, y: 80) > 200)
        #expect(Self.level(small.buffer, x: 45, y: 80) < 50)
        #expect(Self.level(small.buffer, x: 315, y: 400) < 50)
        #expect(Self.level(small.buffer, x: 45, y: 560) < 50)
    }

    @Test("A picture stored the right way up keeps its shape, and a second frame gets its own buffer")
    func landscape() throws {
        let shrinker = ClubFrameShrinker()
        let first = try #require(shrinker.shrunk(Self.stored(), orientation: .up, sharp: true))
        #expect(CVPixelBufferGetWidth(first.buffer) == 640 && CVPixelBufferGetHeight(first.buffer) == 360)
        #expect(first.fullWidth == 1920 && first.fullHeight == 1080)
        #expect(Self.level(first.buffer, x: 80, y: 45) > 200 && Self.level(first.buffer, x: 400, y: 45) < 50)
        let second = try #require(shrinker.shrunk(Self.stored(), orientation: .up, sharp: true))
        #expect(first.buffer !== second.buffer)
    }

    @Test("The standard way is the sharp shrink")
    func standard() {
        #expect(ClubFramePreparation.standard == .shrunk(sharp: true))
        #expect(YOLOPoseClubDetectionService().framePreparation == .standard)
    }
}
