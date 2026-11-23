// MARK: - LiveClubFinder.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The club on one live camera frame, for the plane line a TV shows while the golfer stands at
// address (`LivePlaneLine` in the app).
//
// Why this exists (22 Nov 2026). On the owner's first practice in front of a TV the live plane
// line never appeared. The camera hands its frames over as the sensor has them, lying on their
// side, and the live club finder was told they were upright. The detector still found the club
// (it is as sure of a club on its side, 0.73 to 0.83), but gave its place in the picture on its
// side: the head at (0.70, 0.13) when in the upright picture it lay at (0.86, 0.70), measured on
// frames of that session's clips. The line is only taken with the head on the ground below the
// hands, so it was never taken.
//
// The same reading went through a tracker that filled frames the detector missed from Vision's
// object tracking (begun from a box with its y axis the wrong way up) and called every head it
// passed on 0.9 sure. A line held on the screen as the golfer's own must not be drawn from a
// guess, so here a frame gives what the detector measured on it, or nothing.

import CoreGraphics
import CoreVideo
import Foundation

// MARK: - LiveClubFinder

public enum LiveClubFinder {
    /// What one live frame gave
    public struct Reading: Sendable, Equatable {
        /// Counts the frames looked at since the finder was started
        public let frameIndex: Int
        /// The frame's camera time, seconds
        public let timestamp: TimeInterval
        /// The middle of the club head in the upright picture, 0 to 1 across and down; nil when
        /// the detector found no head it is sure enough of
        public let head: CGPoint?
        /// How sure the detector is of that head; 0 when there is none
        public let confidence: Float
        /// The upright picture's width over its height (9/16 for the phone's camera), so that
        /// distances across and down can be put in one unit
        public let aspect: CGFloat

        public init(frameIndex: Int, timestamp: TimeInterval, head: CGPoint?, confidence: Float, aspect: CGFloat = 9.0 / 16.0) {
            self.frameIndex = frameIndex
            self.timestamp = timestamp
            self.head = head
            self.confidence = confidence
            self.aspect = aspect
        }
    }

    /// How a frame from the phone's back camera is stood upright. The camera hands its frames
    /// over as the sensor has them (`videoRotationAngle = 0`), lying on their side, and the phone
    /// stands upright: the turn a clip filmed that way needs, whose track `VideoOrientation.detect`
    /// reads as `.landscapeRight`. The pose check and the club finder both stand frames up by this.
    public static let cameraFrameOrientation: VideoOrientation = .landscapeRight

    /// A head the detector is less sure of than this is not used. On the 71 analysed swings in
    /// which a clean rest at address was found, the resting head was never below 0.59 (17, 20
    /// and 22 Nov 2026; the middle swing's least sure moment was 0.88). That count leaves out
    /// the swings with no clean rest, and on three of the seven filmed at home on 22 Nov the
    /// detector read the resting head at 0.26 to 0.54 with its mark hopping between the head
    /// and a point up the shaft: unsure, it is not to be trusted with a line, and on those
    /// swings none is taken.
    public static let minHeadConfidence: Float = 0.5

    /// The detector's own club head on a live camera frame, placed in the upright picture.
    ///
    /// Only what was measured on this frame: nothing is carried over from the frames before. A
    /// frame the detector fails on reads as one with no head.
    ///
    /// - Parameters:
    ///   - frame: The frame as the camera delivered it
    ///   - frameIndex: The frame's number, kept in the reading
    ///   - timestamp: The frame's camera time, seconds
    ///   - service: The club detector
    public static func reading(
        of frame: CVPixelBuffer, frameIndex: Int, timestamp: TimeInterval, using service: any ClubDetectionService
    ) async -> Reading {
        // Stood up, the frame's long side is its height
        let width = CGFloat(CVPixelBufferGetWidth(frame)), height = CGFloat(CVPixelBufferGetHeight(frame))
        let isTurned = cameraFrameOrientation == .landscapeRight || cameraFrameOrientation == .landscapeLeft
        let aspect: CGFloat = width > 0 && height > 0 ? (isTurned ? height / width : width / height) : 9.0 / 16.0

        let found = try? await service.detectClub(
            in: frame, frameIndex: frameIndex, timestamp: timestamp, displayOrientation: cameraFrameOrientation
        )
        guard let head = found?.clubHead, head.confidence >= minHeadConfidence else {
            return Reading(frameIndex: frameIndex, timestamp: timestamp, head: nil, confidence: 0, aspect: aspect)
        }
        return Reading(
            frameIndex: frameIndex, timestamp: timestamp,
            head: CGPoint(x: head.boundingBox.midX, y: head.boundingBox.midY), confidence: head.confidence, aspect: aspect
        )
    }
}
