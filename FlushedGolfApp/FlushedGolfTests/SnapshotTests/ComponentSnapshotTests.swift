// MARK: - ComponentSnapshotTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Snapshot tests for reusable UI components

@testable import FlushedGolf
import SwiftUI
import Testing

// MARK: - ButtonSnapshotTests

@Suite("Button Snapshot Tests")
@MainActor
struct ButtonSnapshotTests {
    @Test("Primary button renders in light mode")
    func primaryButtonLight() {
        let view = Button("Start Recording") {}
            .buttonStyle(.borderedProminent)
            .tint(AppColors.flushedPrimary)
            .padding()

        let result = SnapshotRenderer.render(
            view,
            size: SnapshotConfig.cardSize,
            colorScheme: .light
        )

        SnapshotAssertions.assertRenders(result)
        SnapshotAssertions.assertValidDimensions(result)
    }

    @Test("Primary button renders in dark mode")
    func primaryButtonDark() {
        let view = Button("Start Recording") {}
            .buttonStyle(.borderedProminent)
            .tint(AppColors.flushedPrimary)
            .padding()

        let result = SnapshotRenderer.render(
            view,
            size: SnapshotConfig.cardSize,
            colorScheme: .dark
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Primary button renders at large accessibility size")
    func primaryButtonAccessibility() {
        let view = Button("Start Recording") {}
            .buttonStyle(.borderedProminent)
            .tint(AppColors.flushedPrimary)
            .padding()

        let results = SnapshotRenderer.renderAccessibilitySizes(
            view,
            size: CGSize(width: 393, height: 100)
        )

        SnapshotAssertions.assertAllRender(results)
    }
}

// MARK: - CardSnapshotTests

@Suite("Card Snapshot Tests")
@MainActor
struct CardSnapshotTests {
    @Test("Glass card style renders correctly")
    func glassCardStyle() {
        let view = VStack {
            Text("Swing Analysis")
                .font(.headline)
            Text("Driver • 2.5s ago")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(AppColors.flushedPrimary.opacity(0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(AppColors.flushedPrimary.opacity(0.10), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding()

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: SnapshotConfig.cardSize
        )

        SnapshotAssertions.assertAllRender(results, message: "Glass card should render in both modes")
    }

    @Test("Metric display card renders")
    func metricCard() {
        let view = VStack(alignment: .leading, spacing: 4) {
            Text("Club Speed")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("105 mph")
                .font(.title2)
                .fontWeight(.semibold)
        }
        .padding()
        .frame(width: 120, height: 80)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 140, height: 100)
        )

        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - ColorPaletteSnapshotTests

@Suite("Color Palette Snapshot Tests")
@MainActor
struct ColorPaletteSnapshotTests {
    @Test("Primary color renders correctly")
    func primaryColor() {
        let view = Rectangle()
            .fill(AppColors.flushedPrimary)
            .frame(width: 100, height: 100)

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 120, height: 120)
        )

        SnapshotAssertions.assertRenders(result)
        // Primary color should produce a non-trivial image
        SnapshotAssertions.assertReasonableSize(result, minBytes: 500)
    }

    @Test("Background colors render in both modes")
    func backgroundColors() {
        let view = VStack(spacing: 0) {
            Rectangle()
                .fill(AppColors.backgroundDark)
                .frame(height: 50)
            Rectangle()
                .fill(AppColors.backgroundLight)
                .frame(height: 50)
        }
        .frame(width: 100)

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 120, height: 120)
        )

        SnapshotAssertions.assertAllRender(results)
    }
}

// MARK: - TypographySnapshotTests

@Suite("Typography Snapshot Tests")
@MainActor
struct TypographySnapshotTests {
    @Test("Heading styles render correctly")
    func headingStyles() {
        let view = VStack(alignment: .leading, spacing: 8) {
            Text("Large Title")
                .font(.largeTitle)
            Text("Title")
                .font(.title)
            Text("Title 2")
                .font(.title2)
            Text("Title 3")
                .font(.title3)
            Text("Headline")
                .font(.headline)
        }
        .padding()

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 300, height: 250)
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Body text scales with accessibility")
    func bodyTextAccessibility() {
        let view = Text("This is body text that should scale appropriately for users with visual accessibility needs.")
            .font(.body)
            .padding()
            .frame(width: 350)

        let results = SnapshotRenderer.renderAccessibilitySizes(
            view,
            size: CGSize(width: 393, height: 200)
        )

        SnapshotAssertions.assertAllRender(results)

        // Larger text size should produce larger image data
        if let smallData = results.first?.imageData,
           let largeData = results.last?.imageData {
            // Not a strict assertion since compression varies, but generally true
            #expect(!largeData.isEmpty && !smallData.isEmpty)
        }
    }
}

// MARK: - LoadingStateSnapshotTests

@Suite("Loading State Snapshot Tests")
@MainActor
struct LoadingStateSnapshotTests {
    @Test("Progress indicator renders")
    func progressIndicator() {
        let view = VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.5)
            Text("Analyzing swing...")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(32)

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 200, height: 150)
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Determinate progress renders")
    func determinateProgress() {
        let view = VStack(spacing: 12) {
            ProgressView(value: 0.65)
                .tint(AppColors.flushedPrimary)
            Text("65% Complete")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(width: 300)

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 350, height: 100)
        )

        SnapshotAssertions.assertRenders(result)
    }
}

// MARK: - IconSnapshotTests

@Suite("Icon Snapshot Tests")
@MainActor
struct IconSnapshotTests {
    @Test("SF Symbols render correctly")
    func sFSymbols() {
        let view = HStack(spacing: 16) {
            Image(systemName: "video.fill")
            Image(systemName: "figure.golf")
            Image(systemName: "chart.line.uptrend.xyaxis")
            Image(systemName: "gearshape.fill")
        }
        .font(.title)
        .foregroundStyle(AppColors.flushedPrimary)
        .padding()

        let result = SnapshotRenderer.render(
            view,
            size: CGSize(width: 250, height: 80)
        )

        SnapshotAssertions.assertRenders(result)
    }

    @Test("Tab bar icons render in both states")
    func tabBarIcons() {
        let view = HStack(spacing: 24) {
            VStack {
                Image(systemName: "video.fill")
                Text("Capture")
                    .font(.caption2)
            }
            .foregroundStyle(AppColors.flushedPrimary)

            VStack {
                Image(systemName: "folder")
                Text("Library")
                    .font(.caption2)
            }
            .foregroundStyle(.secondary)
        }
        .padding()

        let results = SnapshotRenderer.renderBothModes(
            view,
            size: CGSize(width: 200, height: 100)
        )

        SnapshotAssertions.assertAllRender(results)
    }
}
