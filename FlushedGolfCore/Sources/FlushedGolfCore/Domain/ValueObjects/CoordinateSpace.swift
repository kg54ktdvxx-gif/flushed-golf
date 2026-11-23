import CoreGraphics
import Foundation
import SwiftUI

// MARK: - NormalizedSpace

/// Phantom type representing Normalized coordinates (0.0 - 1.0).
/// Origin: Top-Left. All pipeline coordinates are converted to top-left before storage.
/// Note: Apple Vision outputs bottom-left, but Pose2DService converts to top-left in Pass 1.
public enum NormalizedSpace: Sendable {}

// MARK: - ViewSpace

/// Phantom type representing View coordinates (Screen pixels).
/// Origin: Top-Left.
public enum ViewSpace: Sendable {}

// MARK: - ImageSpace

/// Phantom type representing Image/Pixel coordinates.
/// Origin: Top-Left. Size matches CVPixelBuffer.
public enum ImageSpace: Sendable {}

// MARK: - CoordinateSpace

/// Defines distinct coordinate systems via enum.
/// Kept for backward compatibility during migration, but `Point<T>` is preferred.
public enum CoordinateSpace: Hashable, Sendable {
    case normalized
    case pixelBuffer(CGSize)
    case view(CGRect)
    case scene

    public var debugDescription: String {
        switch self {
        case .normalized: "normalized"
        case let .pixelBuffer(size): "pixelBuffer(\(size.width)x\(size.height))"
        case let .view(rect): "view(w:\(rect.width), h:\(rect.height))"
        case .scene: "scene"
        }
    }
}

// MARK: - Point

/// A type-safe wrapper for a point within a specific coordinate space.
/// The `Space` generic parameter prevents mixing up coordinate systems at compile time.
public struct Point<Space>: Sendable, Equatable {
    public let x: CGFloat
    public let y: CGFloat

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }

    public init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = point.x
        self.y = point.y
    }
}

// MARK: - DisplaySpace

/// Display space: [0,1] normalized, top-left origin, AFTER orientation transform.
/// This is the coordinate space used by all pipeline outputs (pose keypoints,
/// club detections, etc.) after Pass 1 transforms them from storage space.
public enum DisplaySpace: Sendable {}

// MARK: - StorageSpace

/// Storage space: [0,1] normalized, top-left origin, BEFORE orientation transform.
/// This is the raw coordinate space of the video pixel buffer. Vision framework
/// trackers and YOLO crop guidance operate in this space.
public enum StorageSpace: Sendable {}

// MARK: - YOLOSpace

/// YOLO space: [0,1] normalized WITH letterbox padding. Use LetterboxParams.toOriginal().
public enum YOLOSpace: Sendable {}

// MARK: - World3DSpace

/// World3D space: meters, RealityKit convention (Y-up, Z-toward-camera).
public enum World3DSpace: Sendable {}

// MARK: - Rect

/// A type-safe wrapper for a rectangle within a specific coordinate space.
/// The `Space` generic parameter prevents mixing up coordinate systems at compile time.
public struct Rect<Space>: Sendable, Equatable {
    public let origin: Point<Space>
    public let size: CGSize

    public var cgRect: CGRect {
        CGRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    public var midX: CGFloat {
        origin.x + size.width / 2
    }

    public var midY: CGFloat {
        origin.y + size.height / 2
    }

    public var center: Point<Space> {
        Point<Space>(x: midX, y: midY)
    }

    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        self.origin = Point<Space>(x: x, y: y)
        self.size = CGSize(width: width, height: height)
    }

    public init(_ rect: CGRect) {
        self.origin = Point<Space>(x: rect.origin.x, y: rect.origin.y)
        self.size = rect.size
    }
}

