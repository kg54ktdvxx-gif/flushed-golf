// MARK: - YOLOPostProcessor+SwingPhase.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Swing phase detection processing for YOLO model outputs

import CoreML
import Foundation
import Vision

// MARK: - Swing Phase Detection Extension

extension YOLOPostProcessor {
    /// Process YOLO output for swing phase detection
    ///
    /// Model output: [1, 12, 8400] where 12 = 4 (bbox) + 8 (phase classes)
    /// Classes: address, toeUp, midBackswing, top, midDownswing, impact, followThrough, finish
    public func processSwingPhaseDetections(
        from observations: [VNObservation]
    ) -> (phase: SwingPhase, confidence: Float, boundingBox: CGRect?, allConfidences: [SwingPhase: Float])? {
        let featureObservations = observations.compactMap { $0 as? VNCoreMLFeatureValueObservation }

        // Find the detection tensor output
        guard let (multiArray, isTransposed) = findDetectionTensor(in: featureObservations) else {
            return nil
        }

        // Swing phase classes (8 phases) - match SwingPhase enum order
        let classLabels = [
            "address", "toe_up", "mid_backswing", "top",
            "mid_downswing", "impact", "follow_through", "finish"
        ]

        let detections: [YOLODetection] = if isTransposed {
            processDetectionsTransposed(
                detectionOutput: multiArray,
                classLabels: classLabels
            )
        } else {
            processDetections(
                detectionOutput: multiArray,
                classLabels: classLabels
            )
        }

        // Find highest confidence detection
        guard let best = detections.max(by: { $0.confidence < $1.confidence }) else {
            return nil
        }

        // Map to SwingPhase enum
        let phase = mapToSwingPhase(best.className)

        // Build all confidences map - aggregate by phase
        var allConfidences: [SwingPhase: Float] = [:]
        for detection in detections {
            let detPhase = mapToSwingPhase(detection.className)
            if let existing = allConfidences[detPhase] {
                allConfidences[detPhase] = max(existing, detection.confidence)
            } else {
                allConfidences[detPhase] = detection.confidence
            }
        }

        return (
            phase: phase,
            confidence: best.confidence,
            boundingBox: best.boundingBox, // Use Top-Left to match project standard
            allConfidences: allConfidences
        )
    }

    /// Map class name string to SwingPhase enum
    private func mapToSwingPhase(_ className: String) -> SwingPhase {
        switch className.lowercased() {
        case "address": .address
        case "toe_up", "toeup", "toe-up": .toeUp
        case "mid_backswing", "midbackswing", "mid-backswing": .midBackswing
        case "top": .top
        case "mid_downswing", "middownswing", "mid-downswing": .midDownswing
        case "impact": .impact
        case "follow_through", "followthrough", "follow-through": .followThrough
        case "finish": .finish
        default: .address
        }
    }
}
