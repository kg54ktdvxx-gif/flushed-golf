// MARK: - StrobeShadowTests.swift

// FlushedGolf - A shadow on the grass is not part of a club head's cut-out (6 Dec 2026)

import CoreImage
@testable import FlushedGolfCore
import Foundation
import Testing

struct StrobeShadowTests {
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    /// The shadow test's value on one pixel of `over` against `under` (colours 0…1, sRGB)
    private func value(_ over: (Double, Double, Double), on under: (Double, Double, Double)) -> Double {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let image = CIImage(color: CIColor(red: over.0, green: over.1, blue: over.2, colorSpace: space)!).cropped(to: rect)
        let background = CIImage(color: CIColor(red: under.0, green: under.1, blue: under.2, colorSpace: space)!).cropped(to: rect)
        let result = StrobeCompositor.shadow(image, on: background, darkest: 0.25, lightest: 0.85, sameColour: 0.15)
        var pixel = [Float](repeating: 0, count: 4)
        context.render(result, toBitmap: &pixel, rowBytes: 16, bounds: rect, format: .RGBAf, colorSpace: space)
        return Double(pixel[0])
    }

    private let grass = (0.35, 0.55, 0.15)

    @Test func grassInShadowIsAShadow() {
        // The same green at half the light
        #expect(value((0.24, 0.38, 0.10), on: grass) > 0.9)
    }

    @Test func aBlackHeadOnGrassIsNot() {
        #expect(value((0.06, 0.06, 0.06), on: grass) < 0.1)
    }

    @Test func aSilverHeadOnGrassIsNot() {
        #expect(value((0.8, 0.8, 0.82), on: grass) < 0.1)
    }

    @Test func unchangedGrassIsNot() {
        // Not darker: nothing to take out (the difference leaves it out anyway)
        #expect(value(grass, on: grass) < 0.1)
    }

    @Test func aDarkHeadOnSkyIsNot() {
        let sky = (0.55, 0.7, 0.9)
        #expect(value((0.12, 0.12, 0.13), on: sky) < 0.1)
    }
}
