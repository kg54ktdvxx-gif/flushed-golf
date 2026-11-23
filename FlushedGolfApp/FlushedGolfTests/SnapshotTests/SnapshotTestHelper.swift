// MARK: - SnapshotTestHelper.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Lightweight snapshot testing infrastructure for SwiftUI views

import SwiftUI
import Testing

// MARK: - SnapshotConfig

/// Snapshot testing configuration
enum SnapshotConfig {
    /// Standard iPhone 15 Pro size
    static let standardSize = CGSize(width: 393, height: 852)

    /// Compact size for component tests
    static let compactSize = CGSize(width: 393, height: 200)

    /// Card size for isolated component tests
    static let cardSize = CGSize(width: 360, height: 120)

    /// Color scheme variations to test
    static let colorSchemes: [ColorScheme] = [.light, .dark]

    /// Dynamic type sizes to test for accessibility
    static let accessibilitySizes: [DynamicTypeSize] = [.medium, .xxxLarge]
}

// MARK: - SnapshotResult

/// Snapshot test result containing rendered image data
struct SnapshotResult {
    let imageData: Data?
    let size: CGSize
    let colorScheme: ColorScheme
    let dynamicTypeSize: DynamicTypeSize

    var isValid: Bool {
        guard let data = imageData else { return false }
        return !data.isEmpty
    }
}

// MARK: - SnapshotRenderer

/// Helper for rendering SwiftUI views to images for snapshot testing
@MainActor
enum SnapshotRenderer {
    /// Renders a SwiftUI view to image data
    /// - Parameters:
    ///   - view: The SwiftUI view to render
    ///   - size: The size to render at
    ///   - colorScheme: Light or dark mode
    ///   - dynamicTypeSize: Accessibility text size
    /// - Returns: SnapshotResult containing the rendered image data
    @available(iOS 16.0, *)
    static func render(
        _ view: some View,
        size: CGSize = SnapshotConfig.standardSize,
        colorScheme: ColorScheme = .light,
        dynamicTypeSize: DynamicTypeSize = .medium
    ) -> SnapshotResult {
        let hostingController = UIHostingController(
            rootView: view
                .environment(\.colorScheme, colorScheme)
                .environment(\.dynamicTypeSize, dynamicTypeSize)
        )

        hostingController.view.bounds = CGRect(origin: .zero, size: size)
        hostingController.view.backgroundColor = colorScheme == .dark ? .black : .white

        // Force layout
        hostingController.view.layoutIfNeeded()

        // Render to image
        let renderer = UIGraphicsImageRenderer(size: size)
        let imageData = renderer.pngData { context in
            hostingController.view.layer.render(in: context.cgContext)
        }

        return SnapshotResult(
            imageData: imageData,
            size: size,
            colorScheme: colorScheme,
            dynamicTypeSize: dynamicTypeSize
        )
    }

    /// Renders a view in both light and dark mode
    @available(iOS 16.0, *)
    static func renderBothModes(
        _ view: some View,
        size: CGSize = SnapshotConfig.standardSize
    ) -> [SnapshotResult] {
        SnapshotConfig.colorSchemes.map { scheme in
            render(view, size: size, colorScheme: scheme)
        }
    }

    /// Renders a view at different accessibility sizes
    @available(iOS 16.0, *)
    static func renderAccessibilitySizes(
        _ view: some View,
        size: CGSize = SnapshotConfig.standardSize,
        colorScheme: ColorScheme = .light
    ) -> [SnapshotResult] {
        SnapshotConfig.accessibilitySizes.map { typeSize in
            render(view, size: size, colorScheme: colorScheme, dynamicTypeSize: typeSize)
        }
    }
}

// MARK: - SnapshotAssertions

/// Assertions for snapshot tests
enum SnapshotAssertions {
    /// Asserts that a snapshot renders successfully (non-empty image data)
    static func assertRenders(_ result: SnapshotResult, message: String = "Snapshot should render") {
        #expect(result.isValid, "\(message) - got empty image data")
    }

    /// Asserts that all snapshots in a collection render successfully
    static func assertAllRender(_ results: [SnapshotResult], message: String = "All snapshots should render") {
        for (index, result) in results.enumerated() {
            #expect(result.isValid, "\(message) - snapshot \(index) failed to render")
        }
    }

    /// Asserts that a snapshot has reasonable dimensions
    static func assertValidDimensions(_ result: SnapshotResult) {
        #expect(result.size.width > 0, "Width should be positive")
        #expect(result.size.height > 0, "Height should be positive")
    }

    /// Asserts image data size is within expected bounds (helps detect blank renders)
    static func assertReasonableSize(
        _ result: SnapshotResult,
        minBytes: Int = 1000,
        maxBytes: Int = 10_000_000
    ) {
        guard let data = result.imageData else {
            Issue.record("No image data to check size")
            return
        }
        #expect(data.count >= minBytes, "Image too small (\(data.count) bytes) - may be blank")
        #expect(data.count <= maxBytes, "Image too large (\(data.count) bytes) - may indicate issue")
    }
}

// MARK: - SnapshotFixtures

/// Test fixture for common view configurations
@MainActor
enum SnapshotFixtures {
    /// Creates a basic card container for component testing
    static func cardContainer(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding()
            .frame(width: SnapshotConfig.cardSize.width)
            .background(Color(.systemBackground))
    }

    /// Creates a full screen container for view testing
    static func screenContainer(@ViewBuilder content: () -> some View) -> some View {
        NavigationStack {
            content()
        }
    }
}
