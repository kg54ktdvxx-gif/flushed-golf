import AVFoundation
import CoreGraphics
import ImageIO

// MARK: - VideoOrientation

/// Represents the orientation of a video and provides coordinate transformations
/// Handles all possible iPhone video orientations robustly
public enum VideoOrientation: Sendable {
    /// Portrait mode (home button at bottom, or default portrait)
    case portrait

    /// Portrait upside down (home button at top) - rare but possible
    case portraitUpsideDown

    /// Landscape right (home button on right, device rotated 90° clockwise)
    case landscapeRight

    /// Landscape left (home button on left, device rotated 90° counter-clockwise)
    /// This is the most common for iPhone portrait videos stored as landscape
    case landscapeLeft

    /// Detect orientation from AVAssetTrack's preferred transform
    /// - Parameter transform: The CGAffineTransform from track.preferredTransform
    /// - Returns: The detected video orientation
    public static func detect(from transform: CGAffineTransform) -> VideoOrientation {
        let a = transform.a
        let b = transform.b
        let c = transform.c
        let d = transform.d

        // Analyze transform matrix to determine orientation
        // See: https://developer.apple.com/documentation/avfoundation/avassettrack/1389843-preferredtransform
        //
        // iPhone video recording behavior:
        // - Videos are stored in the sensor's native orientation (typically landscape)
        // - preferredTransform tells players how to rotate for correct display
        //
        // Transform matrices and what they mean for the DISPLAYED result:
        // [1  0]  [0  1]  [-1 0]  [0 -1]
        // [0  1]  [-1 0]  [0 -1]  [1  0]
        //   ↓       ↓       ↓       ↓
        // No rot  90°CW  180°    90°CCW
        //
        // For iPhone PORTRAIT video (phone held upright, video displays tall):
        //   - Storage: 1920x1080 (landscape buffer)
        //   - Transform: [0, 1, -1, 0] → rotate 90° CW for portrait display
        //   - This is our "landscapeRight" case
        //
        // For iPhone LANDSCAPE video (phone held sideways, video displays wide):
        //   - Storage: 1920x1080 (landscape buffer)
        //   - Transform: [1, 0, 0, 1] → identity, no rotation needed
        //   - This is our "portrait" case (confusingly named - means no transform needed)

        if abs(a - 1.0) < 0.01, abs(d - 1.0) < 0.01, abs(b) < 0.01, abs(c) < 0.01 {
            // [1  0]
            // [0  1]
            // Identity - no rotation needed (video displays as stored)
            // This is typically LANDSCAPE video recorded with phone sideways
            return .portrait
        } else if abs(a + 1.0) < 0.01, abs(d + 1.0) < 0.01, abs(b) < 0.01, abs(c) < 0.01 {
            // [-1  0]
            // [ 0 -1]
            // 180° rotation - upside down
            return .portraitUpsideDown
        } else if abs(a) < 0.01, abs(b - 1.0) < 0.01, abs(c + 1.0) < 0.01, abs(d) < 0.01 {
            // [ 0  1]
            // [-1  0]
            // 90° clockwise rotation needed for display
            // This is iPhone PORTRAIT video (phone held upright)
            // Storage is landscape, needs CW rotation to display as portrait
            return .landscapeRight
        } else if abs(a) < 0.01, abs(b + 1.0) < 0.01, abs(c - 1.0) < 0.01, abs(d) < 0.01 {
            // [ 0 -1]
            // [ 1  0]
            // 90° counter-clockwise rotation needed for display
            // This is iPhone PORTRAIT UPSIDE DOWN video (phone upside down)
            return .landscapeLeft
        } else {
            // Unknown transform - log for debugging and default to portrait
            // This handles edge cases like non-standard transforms from screen recordings
            // or videos that have been re-encoded
            FGLog.video
                .debug(
                    "VideoOrientation: Unknown transform matrix [a=\(a), b=\(b), c=\(c), d=\(d)] - defaulting to portrait"
                )
            return .portrait
        }
    }

    /// Whether this orientation requires coordinate transformation
    public var requiresTransform: Bool {
        switch self {
        case .portrait:
            false
        case .portraitUpsideDown, .landscapeLeft, .landscapeRight:
            true
        }
    }

    /// Transform a normalized point (0-1) from storage coordinates to display coordinates
    /// - Parameter point: Point in storage coordinate system (0,0 = top-left)
    /// - Returns: Point in display coordinate system
    public func transformPoint(_ point: CGPoint) -> CGPoint {
        let x = point.x
        let y = point.y

        switch self {
        case .portrait:
            // No transformation needed
            return point

        case .portraitUpsideDown:
            // 180° rotation - flip both axes
            return CGPoint(x: 1.0 - x, y: 1.0 - y)

        case .landscapeLeft:
            // 90° counter-clockwise (most common iPhone portrait)
            // Stored as landscape (wide), displayed as portrait (tall)
            // Storage (0,0) top-left → Display (0,1) bottom-left
            // Storage (1,0) top-right → Display (0,0) top-left
            // Storage (0.5,0.5) center → Display (0.5,0.5) center
            return CGPoint(x: y, y: 1.0 - x)

        case .landscapeRight:
            // 90° clockwise
            // Storage (0,0) top-left → Display (1,0) top-right
            // Storage (1,0) top-right → Display (1,1) bottom-right
            return CGPoint(x: 1.0 - y, y: x)
        }
    }

    /// Inverse transform - converts from display coordinates back to storage coordinates
    /// Used when AVPlayer automatically rotates video, so we need to undo coordinate rotation
    public func inverseTransformPoint(_ point: CGPoint) -> CGPoint {
        let x = point.x
        let y = point.y

        switch self {
        case .portrait:
            return point

        case .portraitUpsideDown:
            return CGPoint(x: 1.0 - x, y: 1.0 - y)

        case .landscapeLeft:
            // Inverse of (x,y) → (y, 1-x) is (x,y) → (1-y, x)
            return CGPoint(x: 1.0 - y, y: x)

        case .landscapeRight:
            // Inverse of (x,y) → (1-y, x) is (x,y) → (y, 1-x)
            return CGPoint(x: y, y: 1.0 - x)
        }
    }

    /// Transform a normalized bounding rect from storage coordinates to display coordinates
    /// Transforms all 4 corners and returns the axis-aligned bounding rect
    public func transformRect(_ rect: CGRect) -> CGRect {
        guard requiresTransform else { return rect }
        let c1 = transformPoint(CGPoint(x: rect.minX, y: rect.minY))
        let c2 = transformPoint(CGPoint(x: rect.maxX, y: rect.minY))
        let c3 = transformPoint(CGPoint(x: rect.minX, y: rect.maxY))
        let c4 = transformPoint(CGPoint(x: rect.maxX, y: rect.maxY))
        let minX = min(c1.x, c2.x, c3.x, c4.x)
        let maxX = max(c1.x, c2.x, c3.x, c4.x)
        let minY = min(c1.y, c2.y, c3.y, c4.y)
        let maxY = max(c1.y, c2.y, c3.y, c4.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Inverse transform a normalized bounding rect from display coordinates to storage coordinates
    /// Transforms all 4 corners and returns the axis-aligned bounding rect
    public func inverseTransformRect(_ rect: CGRect) -> CGRect {
        guard requiresTransform else { return rect }
        let c1 = inverseTransformPoint(CGPoint(x: rect.minX, y: rect.minY))
        let c2 = inverseTransformPoint(CGPoint(x: rect.maxX, y: rect.minY))
        let c3 = inverseTransformPoint(CGPoint(x: rect.minX, y: rect.maxY))
        let c4 = inverseTransformPoint(CGPoint(x: rect.maxX, y: rect.maxY))
        let minX = min(c1.x, c2.x, c3.x, c4.x)
        let maxX = max(c1.x, c2.x, c3.x, c4.x)
        let minY = min(c1.y, c2.y, c3.y, c4.y)
        let maxY = max(c1.y, c2.y, c3.y, c4.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Human-readable description
    public var description: String {
        switch self {
        case .portrait:
            "Portrait (no rotation)"
        case .portraitUpsideDown:
            "Portrait Upside Down (180°)"
        case .landscapeRight:
            "Landscape Right (90° CW)"
        case .landscapeLeft:
            "Landscape Left (90° CCW)"
        }
    }

    /// Debug description with transform info
    public var debugDescription: String {
        switch self {
        case .portrait:
            "Portrait - No transform needed (identity matrix)"
        case .portraitUpsideDown:
            "Portrait Upside Down - 180° rotation (a=-1, d=-1)"
        case .landscapeRight:
            "Landscape Right - 90° clockwise (b=1, c=-1)"
        case .landscapeLeft:
            "Landscape Left - 90° counter-clockwise (b=-1, c=1)"
        }
    }

    /// Convert to CGImagePropertyOrientation for Vision framework
    public var toCGImagePropertyOrientation: CGImagePropertyOrientation {
        switch self {
        case .portrait:
            .up
        case .portraitUpsideDown:
            .down
        case .landscapeRight:
            .right
        case .landscapeLeft:
            .left
        }
    }
}

// MARK: Equatable, Hashable

extension VideoOrientation: Equatable, Hashable {}

// MARK: Codable

extension VideoOrientation: Codable {
    enum CodingKeys: String, CodingKey {
        case rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)

        switch rawValue {
        case "portrait": self = .portrait
        case "portraitUpsideDown": self = .portraitUpsideDown
        case "landscapeRight": self = .landscapeRight
        case "landscapeLeft": self = .landscapeLeft
        default: self = .portrait
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        let rawValue = switch self {
        case .portrait: "portrait"
        case .portraitUpsideDown: "portraitUpsideDown"
        case .landscapeRight: "landscapeRight"
        case .landscapeLeft: "landscapeLeft"
        }
        try container.encode(rawValue)
    }
}

// MARK: - AVCaptureVideoOrientation Conversion

extension VideoOrientation {
    /// Convert to AVCaptureVideoOrientation for camera capture
    /// Note: AVCaptureVideoOrientation deprecated in iOS 17+, but still functional
    @available(iOS, deprecated: 17.0, message: "Use AVCaptureDeviceRotationCoordinator for new code")
    public var avCaptureOrientation: AVCaptureVideoOrientation {
        switch self {
        case .portrait:
            .portrait
        case .portraitUpsideDown:
            .portraitUpsideDown
        case .landscapeRight:
            .landscapeRight
        case .landscapeLeft:
            .landscapeLeft
        }
    }

    /// Create from AVCaptureVideoOrientation (deprecated in iOS 17+)
    /// For iOS 17+, prefer using AVCaptureDevice.RotationCoordinator
    @available(iOS, deprecated: 17.0, message: "Use AVCaptureDevice.RotationCoordinator for iOS 17+")
    public init(from avOrientation: AVCaptureVideoOrientation) {
        switch avOrientation {
        case .portrait:
            self = .portrait
        case .portraitUpsideDown:
            self = .portraitUpsideDown
        case .landscapeRight:
            self = .landscapeRight
        case .landscapeLeft:
            self = .landscapeLeft
        @unknown default:
            self = .portrait
        }
    }

    // MARK: - iOS 17+ Rotation Angle APIs

    /// Create VideoOrientation from rotation angle (iOS 17+ compatible)
    ///
    /// This initializer supports AVCaptureDeviceRotationCoordinator's angle-based API.
    ///
    /// **Angle Convention:**
    /// - 0° = Portrait (landscape video, no rotation needed)
    /// - 90° = Landscape Right (portrait video)
    /// - 180° = Portrait Upside Down
    /// - 270° = Landscape Left
    ///
    /// Angles are normalized to 0-360° and mapped to the nearest cardinal direction.
    ///
    /// - Parameter rotationAngle: Rotation angle in degrees (0-360)
    @available(iOS 17, *)
    public init(rotationAngle: CGFloat) {
        let normalized = Int(rotationAngle.truncatingRemainder(dividingBy: 360))
        switch normalized {
        case 0 ..< 45, 315 ..< 360:
            self = .portrait // 0° ± 45°
        case 45 ..< 135:
            self = .landscapeRight // 90° ± 45°
        case 135 ..< 225:
            self = .portraitUpsideDown // 180° ± 45°
        case 225 ..< 315:
            self = .landscapeLeft // 270° ± 45°
        default:
            self = .portrait
        }
    }

    /// Convert to rotation angle in degrees (iOS 17+ compatible)
    ///
    /// This property supports AVCaptureDeviceRotationCoordinator's angle-based API.
    ///
    /// **Angle Convention:**
    /// - Portrait → 0° (landscape video, no rotation needed)
    /// - Landscape Right → 90° (portrait video)
    /// - Portrait Upside Down → 180°
    /// - Landscape Left → 270°
    ///
    /// - Returns: Rotation angle in degrees (0, 90, 180, or 270)
    @available(iOS 17, *)
    public var rotationAngle: CGFloat {
        switch self {
        case .portrait:
            0
        case .landscapeRight:
            90
        case .portraitUpsideDown:
            180
        case .landscapeLeft:
            270
        }
    }
}
