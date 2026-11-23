@testable import FlushedGolf
import XCTest

@MainActor
final class DrawingStateTests: XCTestCase {
    private var state: DrawingState!
    private var reported: [[Annotation]] = []

    override func setUp() async throws {
        try await super.setUp()
        state = DrawingState()
        reported = []
        state.onChange = { [unowned self] in reported.append($0) }
    }

    override func tearDown() async throws {
        state = nil
        try await super.tearDown()
    }

    private func line(_ y: CGFloat = 0.5) -> Annotation {
        Annotation(shape: .line(start: CGPoint(x: 0.1, y: y), end: CGPoint(x: 0.9, y: y)), color: .yellow, lineWidth: 3)
    }

    // MARK: - Initial State

    func testInitialState_defaultValues() {
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertEqual(state.currentTool, .line)
        XCTAssertFalse(state.isDrawingEnabled)
        XCTAssertEqual(state.currentLineWidth, 3)
        XCTAssertEqual(state.currentColor, .yellow)
        XCTAssertTrue(state.snapsToJoints)
        XCTAssertFalse(state.drawsOnCurrentFrameOnly)
        XCTAssertTrue(state.showsAnnotations)
        XCTAssertFalse(state.canUndo)
        XCTAssertFalse(state.canRedo)
        XCTAssertFalse(state.hasElements)
        XCTAssertNil(state.selectedID)
    }

    // MARK: - Adding and deleting

    func testAdd_appendsSelectsAndReports() {
        let added = line()
        state.add(added)

        XCTAssertEqual(state.annotations, [added])
        XCTAssertEqual(state.selectedID, added.id, "A new shape is selected so its handles are ready")
        XCTAssertEqual(reported, [[added]])
    }

    func testDelete_byID() {
        let first = line(0.2)
        let second = line(0.8)
        state.add(first)
        state.add(second)

        state.delete(id: first.id)

        XCTAssertEqual(state.annotations, [second])
        XCTAssertEqual(reported.last, [second])
    }

    func testDelete_unknownID_noEffect() {
        state.add(line())
        let undoDepth = state.undoStackCount
        let reports = reported.count

        state.delete(id: UUID())

        XCTAssertEqual(state.annotations.count, 1)
        XCTAssertEqual(state.undoStackCount, undoDepth)
        XCTAssertEqual(reported.count, reports)
    }

    func testDeleteSelected_clearsSelection() {
        state.add(line())
        state.deleteSelected()

        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertNil(state.selectedID)
    }

    func testClearAll_removesEverything() {
        state.add(line(0.2))
        state.add(line(0.8))

        state.clearAll()

        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertNil(state.selectedID)
        XCTAssertEqual(reported.last, [])
    }

    func testClearAll_whenEmpty_noEffect() {
        state.clearAll()
        XCTAssertFalse(state.canUndo)
        XCTAssertTrue(reported.isEmpty)
    }

    // MARK: - Editing by drag

    func testDragEdit_recordsOneUndoStepAndReportsOnce() {
        let added = line()
        state.add(added)
        let reports = reported.count

        state.beginEdit()
        for step in 1 ... 5 {
            let y = 0.5 + CGFloat(step) * 0.01
            state.updateShape(id: added.id, to: .line(start: CGPoint(x: 0.1, y: y), end: CGPoint(x: 0.9, y: y)))
        }
        state.endEdit()

        XCTAssertEqual(reported.count, reports + 1, "Live updates are not reported; the finished drag is")
        XCTAssertEqual(state.undoStackCount, 2, "Add + one drag")

        state.undo()
        XCTAssertEqual(state.annotations, [added], "One undo restores the shape from before the drag")
    }

    func testDragEdit_withoutChange_recordsNothing() {
        state.add(line())
        let undoDepth = state.undoStackCount
        let reports = reported.count

        state.beginEdit()
        state.endEdit()

        XCTAssertEqual(state.undoStackCount, undoDepth)
        XCTAssertEqual(reported.count, reports)
    }

    // MARK: - Style

    func testSetColor_withSelection_restylesSelectedAndIsUndoable() {
        let added = line()
        state.add(added)

        state.setColor(.cyan)

        XCTAssertEqual(state.currentColor, .cyan)
        XCTAssertEqual(state.annotations.first?.color, .cyan)
        state.undo()
        XCTAssertEqual(state.annotations.first?.color, .yellow)
    }

    func testSetColor_withoutSelection_onlyChangesNewShapes() {
        state.add(line())
        state.selectedID = nil
        let undoDepth = state.undoStackCount

        state.setColor(.red)

        XCTAssertEqual(state.currentColor, .red)
        XCTAssertEqual(state.annotations.first?.color, .yellow)
        XCTAssertEqual(state.undoStackCount, undoDepth)
    }

    func testSetLineWidth_withSelection_restylesSelected() {
        state.add(line())
        state.setLineWidth(5)
        XCTAssertEqual(state.currentLineWidth, 5)
        XCTAssertEqual(state.annotations.first?.lineWidth, 5)
    }

    // MARK: - Undo/Redo

    func testUndo_restoresPreviousState() {
        state.add(line())
        state.undo()
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertTrue(state.canRedo)
        XCTAssertEqual(reported.last, [], "Undo is saved too")
    }

    func testRedo_restoresUndoneState() {
        let added = line()
        state.add(added)
        state.undo()
        state.redo()
        XCTAssertEqual(state.annotations, [added])
        XCTAssertFalse(state.canRedo)
    }

    func testUndoRedo_whenEmpty_noEffect() {
        state.undo()
        state.redo()
        XCTAssertTrue(state.annotations.isEmpty)
        XCTAssertTrue(reported.isEmpty)
    }

    func testRedoInvalidatedByNewAdd() {
        state.add(line(0.2))
        state.undo()
        state.add(line(0.8))
        XCTAssertFalse(state.canRedo)
    }

    func testUndoAfterClear_restoresShapes() {
        state.add(line(0.2))
        state.add(line(0.8))
        state.clearAll()
        state.undo()
        XCTAssertEqual(state.annotations.count, 2)
    }

    func testUndo_dropsSelectionOfShapeThatNoLongerExists() {
        state.add(line())
        XCTAssertNotNil(state.selectedID)
        state.undo()
        XCTAssertNil(state.selectedID)
    }

    func testUndoStackLimit_respectsMax() {
        for index in 0 ..< 60 {
            state.add(line(CGFloat(index) / 100))
        }
        XCTAssertEqual(state.undoStackCount, 50)
    }

    // MARK: - Loading

    func testLoad_replacesWithoutReportingOrUndo() {
        state.add(line(0.2))
        let saved = [line(0.3), line(0.7)]
        reported = []

        state.load(saved)

        XCTAssertEqual(state.annotations, saved)
        XCTAssertFalse(state.canUndo)
        XCTAssertFalse(state.canRedo)
        XCTAssertNil(state.selectedID)
        XCTAssertTrue(reported.isEmpty, "Loading is not an edit and must not re-save")
    }

    // MARK: - Drawing mode

    func testLeavingDrawingMode_clearsSelectionAndDraft() {
        state.isDrawingEnabled = true
        state.add(line())
        state.draft = line(0.9)
        state.snapLabel = "Left hip"

        state.isDrawingEnabled = false

        XCTAssertNil(state.selectedID)
        XCTAssertNil(state.draft)
        XCTAssertNil(state.snapLabel)
        XCTAssertEqual(state.annotations.count, 1, "Leaving drawing mode keeps the drawings")
    }

    func testEnteringDrawingMode_showsHiddenDrawings() {
        state.showsAnnotations = false
        state.isDrawingEnabled = true
        XCTAssertTrue(state.showsAnnotations)
    }

    // MARK: - Snap Angle

    func testSnapAngle_snapsTo0Degrees() {
        let origin = CGPoint(x: 100, y: 100)
        // Point at ~2 degrees (within 5-degree threshold)
        let point = CGPoint(x: 200, y: 100 + 3.5)

        let snapped = state.snapAngle(point, from: origin)

        XCTAssertEqual(snapped.y, origin.y, accuracy: 0.01)
    }

    func testSnapAngle_snapsTo45Degrees() {
        let origin = CGPoint(x: 100, y: 100)
        let distance: CGFloat = 100
        let nearAngle = 44 * CGFloat.pi / 180
        let point = CGPoint(
            x: origin.x + distance * cos(nearAngle),
            y: origin.y + distance * sin(nearAngle)
        )

        let snapped = state.snapAngle(point, from: origin)

        let snappedAngle = atan2(snapped.y - origin.y, snapped.x - origin.x)
        XCTAssertEqual(snappedAngle, CGFloat.pi / 4, accuracy: 0.01)
    }

    func testSnapAngle_noSnapWhenFar() {
        let origin = CGPoint(x: 100, y: 100)
        let distance: CGFloat = 100
        // 22 degrees: more than 5 degrees from both 15 and 30
        let farAngle = 22 * CGFloat.pi / 180
        let point = CGPoint(
            x: origin.x + distance * cos(farAngle),
            y: origin.y + distance * sin(farAngle)
        )

        let snapped = state.snapAngle(point, from: origin)

        XCTAssertEqual(snapped.x, point.x, accuracy: 0.01)
        XCTAssertEqual(snapped.y, point.y, accuracy: 0.01)
    }

    func testSnapAngle_snapsTo90Degrees() {
        let origin = CGPoint(x: 100, y: 100)
        let point = CGPoint(x: 100 + 3, y: 200)

        let snapped = state.snapAngle(point, from: origin)

        XCTAssertEqual(snapped.x, origin.x, accuracy: 0.01)
    }
}
