// MARK: - OverlayLayoutHelper.swift

// FlushedGolf - Where a video sits inside the space it is given, so every overlay lines up with it.
// Moved out of the old review screen when that was removed (redesign R5, 19 Nov 2026).

import AVFoundation
import AVKit
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - OverlayLayoutHelper

/// Helper for calculating layout rects for video overlays.
/// Decouples layout math from SwiftUI views to ensure consistency.
enum OverlayLayoutHelper {
    /// Calculate the actual rect where video is rendered with aspect-fit inside a container.
    /// This mimics AVPlayerLayer.videoGravity = .resizeAspect
    ///
    /// - Parameters:
    ///   - containerSize: The size of the UI container (e.g. from GeometryReader)
    ///   - videoSize: The intrinsic size of the video (naturalSize)
    /// - Returns: The CGRect within containerSize where the video is actually drawn
    static func calculateVideoRect(containerSize: CGSize, videoSize: CGSize) -> CGRect {
        // Guard against invalid dimensions
        guard videoSize.width > 0, videoSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }

        let videoAspectRatio = videoSize.width / videoSize.height
        let containerAspectRatio = containerSize.width / containerSize.height

        if videoAspectRatio > containerAspectRatio {
            // Video is wider - letterboxing on top/bottom
            // Width fills container, height is scaled
            let scaledHeight = containerSize.width / videoAspectRatio
            let yOffset = (containerSize.height - scaledHeight) / 2
            return CGRect(x: 0, y: yOffset, width: containerSize.width, height: scaledHeight)
        } else {
            // Video is taller - pillarboxing on left/right
            // Height fills container, width is scaled
            let scaledWidth = containerSize.height * videoAspectRatio
            let xOffset = (containerSize.width - scaledWidth) / 2
            return CGRect(x: xOffset, y: 0, width: scaledWidth, height: containerSize.height)
        }
    }
}
