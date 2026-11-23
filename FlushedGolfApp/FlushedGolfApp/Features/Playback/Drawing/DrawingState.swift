import Foundation
import SwiftUI

// MARK: - DrawingState

/// The drawings on one swing: what exists, what is selected, the tool and style for new shapes, and
/// undo/redo. Every committed change is reported through `onChange` so the player can save it with
/// the swing.
@MainActor
@Observable
final class DrawingState {
    private(set) var annotations: [Annotation] = []
    var selectedID: UUID?

    var currentTool: DrawingTool = .line
    private(set) var currentColor: AnnotationColor = .yellow
    private(set) var currentLineWidth: CGFloat = 3
    var isDrawingEnabled = false {
        didSet {
            if isDrawingEnabled {
                // Drawing into a hidden layer would look like nothing happened
                showsAnnotations = true
            } else {
                selectedID = nil
                draft = nil
                snapLabel = nil
            }
        }
    }

    /// Points snap to the golfer's joints on the frame on screen
    var snapsToJoints = true
    /// New shapes are shown only on the frame they were drawn on
    var drawsOnCurrentFrameOnly = false
    /// The drawings layer (all shapes hidden when off; they are kept)
    var showsAnnotations = true

    /// Shape being drawn right now
    var draft: Annotation?
    /// "Left hip" while a dragged point is snapped to a joint
    var snapLabel: String?

    /// Called after every committed change with the full list, to save it
    @ObservationIgnored var onChange: (([Annotation]) -> Void)?

    // Undo/Redo stacks
    private var undoStack: [[Annotation]] = []
    private var redoStack: [[Annotation]] = []
    private let maxUndoLevels = 50
    /// Snapshot taken when a drag starts, pushed only if the drag changed something
    @ObservationIgnored private var editSnapshot: [Annotation]?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasElements: Bool { !annotations.isEmpty }

    var selected: Annotation? {
        guard let selectedID else { return nil }
        return annotations.first { $0.id == selectedID }
    }

    // MARK: - Loading

    /// Replace the drawings with saved ones. Not undoable and not reported.
    func load(_ saved: [Annotation]) {
        annotations = saved
        undoStack.removeAll()
        redoStack.removeAll()
        selectedID = nil
    }

    // MARK: - Editing

    /// Add a finished shape and select it, so its handles are ready to adjust
    func add(_ annotation: Annotation) {
        pushUndo(annotations)
        annotations.append(annotation)
        selectedID = annotation.id
        commit()
    }

    func delete(id: UUID) {
        guard annotations.contains(where: { $0.id == id }) else { return }
        pushUndo(annotations)
        annotations.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        commit()
    }

    func deleteSelected() {
        if let selectedID { delete(id: selectedID) }
    }

    func clearAll() {
        guard !annotations.isEmpty else { return }
        pushUndo(annotations)
        annotations.removeAll()
        selectedID = nil
        commit()
    }

    /// Start of a drag that reshapes or moves an existing shape
    func beginEdit() {
        editSnapshot = annotations
    }

    /// Live update during a drag. Not undoable on its own: `endEdit` records the whole drag.
    func updateShape(id: UUID, to shape: AnnotationShape) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[index].shape = shape
    }

    func endEdit() {
        defer { editSnapshot = nil }
        guard let snapshot = editSnapshot, snapshot != annotations else { return }
        pushUndo(snapshot)
        commit()
    }

    /// New shapes use this colour; a selected shape changes to it
    func setColor(_ color: AnnotationColor) {
        currentColor = color
        restyleSelected { $0.color = color }
    }

    /// New shapes use this width; a selected shape changes to it
    func setLineWidth(_ width: CGFloat) {
        currentLineWidth = width
        restyleSelected { $0.lineWidth = width }
    }

    // MARK: - Undo/Redo

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(annotations)
        annotations = previous
        dropStaleSelection()
        commit()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(annotations)
        annotations = next
        dropStaleSelection()
        commit()
    }

    // MARK: - Drawing Helpers

    /// Snap a line end to the nearest 15° (in view space) when within 5° of it
    func snapAngle(_ point: CGPoint, from origin: CGPoint) -> CGPoint {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        let distance = hypot(dx, dy)
        let angle = atan2(dy, dx)

        let snapIncrement = CGFloat.pi / 12 // 15 degrees
        let snappedAngle = round(angle / snapIncrement) * snapIncrement

        if abs(angle - snappedAngle) < (5 * .pi / 180) {
            return CGPoint(
                x: origin.x + distance * cos(snappedAngle),
                y: origin.y + distance * sin(snappedAngle)
            )
        }

        return point
    }

    // MARK: - Private

    private func restyleSelected(_ change: (inout Annotation) -> Void) {
        guard let selectedID, let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
        var updated = annotations[index]
        change(&updated)
        guard updated != annotations[index] else { return }
        pushUndo(annotations)
        annotations[index] = updated
        commit()
    }

    private func pushUndo(_ snapshot: [Annotation]) {
        undoStack.append(snapshot)
        if undoStack.count > maxUndoLevels {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
    }

    private func dropStaleSelection() {
        if let selectedID, !annotations.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    private func commit() {
        onChange?(annotations)
    }

    // MARK: - Testing Helpers

    #if DEBUG
        var undoStackCount: Int {
            undoStack.count
        }

        var redoStackCount: Int {
            redoStack.count
        }
    #endif
}
