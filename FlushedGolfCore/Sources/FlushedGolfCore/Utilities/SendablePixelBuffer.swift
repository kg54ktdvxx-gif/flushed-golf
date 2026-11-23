// MARK: - SendablePixelBuffer.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Thread-safe wrapper for CVPixelBuffer enabling safe concurrent processing

import CoreVideo
import Foundation

// MARK: - SendablePixelBuffer

/// Thread-safe wrapper for CVPixelBuffer that makes concurrency semantics explicit.
///
/// CVPixelBuffer is internally thread-safe for concurrent reads (Core Video manages
/// the underlying IOSurface and reference counting), but is not marked Sendable in
/// Apple's SDK. This wrapper makes the thread-safety contract explicit and enables
/// safe usage across concurrency boundaries.
///
/// **Safety guarantees:**
/// - The wrapped CVPixelBuffer is retained and will not be deallocated while in use
/// - Concurrent reads are safe (Core Video manages internal locking for pixel data access)
/// - The buffer is immutable once wrapped (no modifications allowed after wrapping)
/// - Proper lock/unlock is required when accessing pixel data
///
/// **Usage:**
/// ```swift
/// let sendableBuffer = SendablePixelBuffer(pixelBuffer)
/// Task.detached {
///     // Safe to use across concurrency boundaries
///     let buffer = sendableBuffer.pixelBuffer
///     // Process buffer...
/// }
/// ```
///
/// **Why this is safe:**
/// CVPixelBuffer uses Core Video's IOSurface for memory management, which is:
/// - Reference counted (thread-safe refcounting)
/// - Immutable once created (pixel data doesn't change unless explicitly locked/unlocked)
/// - Protected by Core Video's internal synchronization for lock/unlock operations
///
/// The `@unchecked Sendable` conformance is justified because:
/// 1. CVPixelBuffer's underlying IOSurface is thread-safe
/// 2. We treat wrapped buffers as immutable (read-only)
/// 3. Vision framework and CoreML accept CVPixelBuffer from any thread
@available(iOS 18, macOS 14, watchOS 11, *)
public struct SendablePixelBuffer: @unchecked Sendable {
    /// The underlying pixel buffer (immutable reference)
    private let buffer: CVPixelBuffer

    /// Create a sendable pixel buffer wrapper.
    ///
    /// - Parameter buffer: The CVPixelBuffer to wrap. This buffer should not be
    ///   modified after wrapping for thread-safety.
    public init(_ buffer: CVPixelBuffer) {
        self.buffer = buffer
    }

    /// Access the underlying CVPixelBuffer.
    ///
    /// - Warning: Do not modify the returned buffer. Modifications are not thread-safe.
    ///   Always lock/unlock when accessing pixel data.
    public var pixelBuffer: CVPixelBuffer {
        buffer
    }

    /// Width of the pixel buffer in pixels
    public var width: Int {
        CVPixelBufferGetWidth(buffer)
    }

    /// Height of the pixel buffer in pixels
    public var height: Int {
        CVPixelBufferGetHeight(buffer)
    }

    /// Pixel format type
    public var pixelFormat: OSType {
        CVPixelBufferGetPixelFormatType(buffer)
    }
}
