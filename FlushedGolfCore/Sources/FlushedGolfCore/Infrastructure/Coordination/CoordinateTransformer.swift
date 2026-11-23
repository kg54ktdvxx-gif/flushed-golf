import CoreGraphics
import Foundation

// MARK: - CoordinateTransformer

/// Centralized logic for transforming points between coordinate systems.
/// Implemented as a Sendable struct for thread-safety and performance.
public struct CoordinateTransformer: Sendable {
    private let videoSize: CGSize
    private let viewRect: CGRect
    private let videoOrientation: VideoOrientation

    public init(videoSize: CGSize, viewRect: CGRect, orientation: VideoOrientation) {
        self.videoSize = videoSize
        self.viewRect = viewRect
        self.videoOrientation = orientation
    }

    // MARK: - Type-Safe API

    /// Transform a point from a source space to a target space.
    /// The spaces are inferred from the Point type and the return type context.
    public func transform<S1, S2>(_ point: Point<S1>, to targetType: S2.Type) -> Point<S2> {
        // Optimization: Identity if types match (compiler should check this, but good for runtime safety if needed)
        if S1.self == S2.self {
            return Point<S2>(point.cgPoint)
        }

        // Footgun guard: DisplaySpace and StorageSpace BOTH map to `.normalized` in `spaceFor`,
        // so the generic path would treat a display<->storage conversion as a `.normalized -> .normalized`
        // identity in `transformInternal` and SILENTLY DROP the required orientation/Y-flip.
        // These spaces are distinct (they differ by the orientation transform) and must NOT be routed
        // through the generic API. Use `displayToStorage`/`storageToDisplay` instead.
        if (S1.self == DisplaySpace.self && S2.self == StorageSpace.self)
            || (S1.self == StorageSpace.self && S2.self == DisplaySpace.self) {
            assertionFailure(
                "CoordinateTransformer: display<->storage conversion routed through the generic transform(_:to:) " +
                "would silently skip the orientation/Y-flip. Use displayToStorage(_:)/storageToDisplay(_:) instead."
            )
        }

        // We defer to the dynamic logic underneath, but keying off the Types
        let sourceSpace = spaceFor(type: S1.self)
        let targetSpace = spaceFor(type: S2.self)

        let resultingPoint = transformInternal(point.cgPoint, from: sourceSpace, to: targetSpace)
        return Point<S2>(resultingPoint)
    }

    /// Helper to map Phantom Type -> Enum Value
    private func spaceFor(type: (some Any).Type) -> CoordinateSpace {
        if type == NormalizedSpace.self { return .normalized }
        if type == ViewSpace.self { return .view(viewRect) }
        if type == ImageSpace.self { return .pixelBuffer(videoSize) }
        if type == DisplaySpace.self { return .normalized } // Display is normalized + orientation applied
        if type == StorageSpace.self { return .normalized } // Storage is normalized pre-orientation
        return .normalized // Fallback/Error
    }

    // MARK: - Display ↔ Storage Convenience

    /// Transform a point from display space (post-orientation) to storage space (pre-orientation).
    public func displayToStorage(_ point: Point<DisplaySpace>) -> Point<StorageSpace> {
        let storagePoint = videoOrientation.inverseTransformPoint(point.cgPoint)
        return Point<StorageSpace>(storagePoint)
    }

    /// Transform a point from storage space (pre-orientation) to display space (post-orientation).
    public func storageToDisplay(_ point: Point<StorageSpace>) -> Point<DisplaySpace> {
        let displayPoint = videoOrientation.transformPoint(point.cgPoint)
        return Point<DisplaySpace>(displayPoint)
    }

    /// Transform a rect from display space (post-orientation) to storage space (pre-orientation).
    public func displayToStorage(_ rect: Rect<DisplaySpace>) -> Rect<StorageSpace> {
        let storageRect = videoOrientation.inverseTransformRect(rect.cgRect)
        return Rect<StorageSpace>(storageRect)
    }

    /// Transform a rect from storage space (pre-orientation) to display space (post-orientation).
    public func storageToDisplay(_ rect: Rect<StorageSpace>) -> Rect<DisplaySpace> {
        let displayRect = videoOrientation.transformRect(rect.cgRect)
        return Rect<DisplaySpace>(displayRect)
    }

    // MARK: - Legacy API (Dynamic)

    /// Transforms a raw point from one space to another uses the runtime enum.
    /// Kept for compatibility with legacy components and tests.
    public func transform(_ point: CGPoint, from: CoordinateSpace, to: CoordinateSpace) -> CGPoint {
        transformInternal(point, from: from, to: to)
    }

    // MARK: - Internal Logic (Dynamic)

    /// Transforms a raw point from one space to another.
    private func transformInternal(_ point: CGPoint, from: CoordinateSpace, to: CoordinateSpace) -> CGPoint {
        // Optimization: Identity
        if from == to { return point }

        let normalized: CGPoint

        // 1. Source -> Normalized
        switch from {
        case .normalized:
            normalized = point

        case let .pixelBuffer(size):
            // Top-left origin (Pixel) -> Top-left origin (Normalized)
            guard size.width > 0, size.height > 0 else { return .zero }
            normalized = CGPoint(
                x: point.x / size.width,
                y: point.y / size.height
            )

        case let .view(rect):
            // Screen -> Normalized.
            guard rect.width > 0, rect.height > 0 else { return .zero }
            normalized = unscaleFromView(point, videoSize: videoSize, viewRect: rect)

        case .scene:
            normalized = point
        }

        // 2. Normalized -> Target
        switch to {
        case .normalized:
            return normalized

        case let .pixelBuffer(size):
            // Normalized (Top-Left) -> Pixel (Top-Left)
            return CGPoint(
                x: normalized.x * size.width,
                y: normalized.y * size.height
            )

        case let .view(rect):
            // Normalized -> View (Aspect Fit + Rotation)
            let rotated = applyRotation(normalized, orientation: videoOrientation)
            return scaleToView(rotated, videoSize: videoSize, viewRect: rect)

        case .scene:
            return normalized
        }
    }

    // MARK: - Helper Math

    private func applyRotation(_ point: CGPoint, orientation: VideoOrientation) -> CGPoint {
        switch orientation {
        case .portrait: // Identity
            point
        case .portraitUpsideDown: // 180
            CGPoint(x: 1.0 - point.x, y: 1.0 - point.y)
        case .landscapeLeft: // 90 CCW. (x,y) -> (y, 1-x)
            CGPoint(x: point.y, y: 1.0 - point.x)
        case .landscapeRight: // 90 CW. (x,y) -> (1-y, x)
            CGPoint(x: 1.0 - point.y, y: point.x)
        }
    }

    private func scaleToView(_ point: CGPoint, videoSize: CGSize, viewRect: CGRect) -> CGPoint {
        // Guard against zero video size (causes division by zero -> inf/NaN)
        guard videoSize.width > 0, videoSize.height > 0 else {
            // Fallback: just scale the normalized point to the view rect
            return CGPoint(
                x: viewRect.minX + point.x * viewRect.width,
                y: viewRect.minY + point.y * viewRect.height
            )
        }

        // Effective size based on orientation
        let effectiveVideoSize: CGSize = if videoOrientation == .landscapeLeft || videoOrientation == .landscapeRight {
            CGSize(width: videoSize.height, height: videoSize.width)
        } else {
            videoSize
        }

        // Aspect Fit
        let widthRatio = viewRect.width / effectiveVideoSize.width
        let heightRatio = viewRect.height / effectiveVideoSize.height
        let scale = min(widthRatio, heightRatio)

        let scaledWidth = effectiveVideoSize.width * scale
        let scaledHeight = effectiveVideoSize.height * scale
        let xOffset = (viewRect.width - scaledWidth) / 2.0
        let yOffset = (viewRect.height - scaledHeight) / 2.0

        // Map 0-1 (Top-Left) to View (Top-Left)
        // point.x is 0-1. point.y is 0-1.

        return CGPoint(
            x: viewRect.minX + xOffset + (point.x * scaledWidth),
            y: viewRect.minY + yOffset + (point.y * scaledHeight)
        )
    }

    private func unscaleFromView(_ point: CGPoint, videoSize: CGSize, viewRect: CGRect) -> CGPoint {
        // Guard against zero video size (causes division by zero -> inf/NaN)
        guard videoSize.width > 0, videoSize.height > 0,
              viewRect.width > 0, viewRect.height > 0 else {
            // Fallback: return normalized point in view rect
            return CGPoint(
                x: (point.x - viewRect.minX) / max(viewRect.width, 1),
                y: (point.y - viewRect.minY) / max(viewRect.height, 1)
            )
        }

        // 1. Determine effective video size
        let effectiveVideoSize: CGSize = if videoOrientation == .landscapeLeft || videoOrientation == .landscapeRight {
            CGSize(width: videoSize.height, height: videoSize.width)
        } else {
            videoSize
        }

        // 2. Calculate aspect-fit scaling (mirrors scaleToView)
        let widthRatio = viewRect.width / effectiveVideoSize.width
        let heightRatio = viewRect.height / effectiveVideoSize.height
        let scale = min(widthRatio, heightRatio)

        let scaledWidth = effectiveVideoSize.width * scale
        let scaledHeight = effectiveVideoSize.height * scale
        let xOffset = (viewRect.width - scaledWidth) / 2.0
        let yOffset = (viewRect.height - scaledHeight) / 2.0

        // 3. Reverse mapping: View -> Rotated Normalized (0-1)

        let xNorm = (point.x - viewRect.minX - xOffset) / scaledWidth
        let yNorm = (point.y - viewRect.minY - yOffset) / scaledHeight

        // 4. Reverse Rotation: Rotated Normalized -> Storage Normalized
        return unapplyRotation(CGPoint(x: xNorm, y: yNorm), orientation: videoOrientation)
    }

    private func unapplyRotation(_ point: CGPoint, orientation: VideoOrientation) -> CGPoint {
        switch orientation {
        case .portrait: // Identity
            point
        case .portraitUpsideDown: // Identity inverse is itself
            CGPoint(x: 1.0 - point.x, y: 1.0 - point.y)
        case .landscapeLeft: // Forward: (x,y)->(y, 1-x). Inverse: (x,y)->(1-y, x)
            CGPoint(x: 1.0 - point.y, y: point.x)
        case .landscapeRight: // Forward: (x,y)->(1-y, x). Inverse: (x,y)->(y, 1-x)
            CGPoint(x: point.y, y: 1.0 - point.x)
        }
    }
}
