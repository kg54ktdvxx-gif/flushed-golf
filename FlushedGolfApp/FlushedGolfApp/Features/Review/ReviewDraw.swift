// MARK: - ReviewDraw.swift

// FlushedGolf - Drawing on the swing: the tools, colours and switches in the review's sheet
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn on the canvas (R3, "Review: drawing"). The
// video keeps its full width while drawing. Every tool is here, one tap away (the owner, 1 Nov
// 2026: the tools matter); what the drawing does is unchanged (DrawingState, DrawingCanvasView).

import SwiftUI

extension DrawingTool {
    /// The tool's name, for VoiceOver
    var name: String {
        switch self {
        case .select: "Select"
        case .line: "Line"
        case .arrow: "Arrow"
        case .angle: "Angle"
        case .circle: "Circle"
        case .freehand: "Freehand"
        case .plane: "Plane line"
        case .rectangle: "Box"
        case .hLine: "Horizontal line"
        case .vLine: "Vertical line"
        }
    }

    /// The tool's symbol; nil for the plane line, which has a glyph of its own
    var symbol: Design.Symbol? {
        switch self {
        case .select: .select
        case .line: .line
        case .arrow: .arrow
        case .angle: .angle
        case .circle: .circle
        case .freehand: .freehand
        case .plane: nil
        case .rectangle: .rectangle
        case .hLine: .horizontalLine
        case .vLine: .verticalLine
        }
    }
}

struct ReviewDrawPanel: View {
    @Bindable var drawingState: DrawingState

    /// In the order they are reached for: pick, the shapes, then the reference lines
    private static let tools: [DrawingTool] = [.select, .line, .angle, .rectangle, .circle, .arrow, .freehand, .plane, .vLine, .hLine]
    private static let widths: [(name: String, width: CGFloat)] = [("Thin", 2), ("Medium", 3), ("Thick", 5)]

    var body: some View {
        VStack(spacing: Design.Space.gap) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Self.tools) { tool in
                        toolButton(tool)
                    }
                }
            }
            HStack(spacing: Design.Space.tight) {
                ForEach(AnnotationColor.palette, id: \.color) { entry in
                    colourButton(entry.name, entry.color)
                }
                Spacer(minLength: 4)
                ForEach(Self.widths, id: \.width) { entry in
                    widthButton(entry.name, entry.width)
                }
            }
            HStack(spacing: Design.Space.gap) {
                Toggle("Snap to joints", isOn: $drawingState.snapsToJoints)
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.text)
                    .tint(Design.Palette.accent)
                    .fixedSize()
                Picker("Show new drawings", selection: $drawingState.drawsOnCurrentFrameOnly) {
                    Text("Whole clip").tag(false)
                    Text("This frame").tag(true)
                }
                .pickerStyle(.segmented)
            }
        }
        // Dense controls: they grow with the text size up to a point, then hold
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func toolButton(_ tool: DrawingTool) -> some View {
        let isOn = drawingState.currentTool == tool
        return Button {
            drawingState.currentTool = tool
            drawingState.isDrawingEnabled = true
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Group {
                if let symbol = tool.symbol {
                    Image(symbol: symbol)
                } else {
                    DashedLineGlyph()
                }
            }
            .font(Design.TextStyle.body.weight(.semibold))
            .foregroundStyle(isOn ? Design.Palette.text : Design.Palette.secondText)
            .frame(width: Design.Space.target, height: Design.Space.target)
            .background(isOn ? Design.Palette.onSurface : .clear, in: RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tool.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("draw.tool.\(tool.rawValue)")
    }

    /// The selected drawing's style when one is selected, otherwise the style for new drawings
    private var activeColor: AnnotationColor { drawingState.selected?.color ?? drawingState.currentColor }
    private var activeWidth: CGFloat { drawingState.selected?.lineWidth ?? drawingState.currentLineWidth }

    private func colourButton(_ name: String, _ color: AnnotationColor) -> some View {
        Button { drawingState.setColor(color) } label: {
            Circle()
                .fill(color.color)
                .frame(width: 26, height: 26)
                .overlay(
                    Circle()
                        .strokeBorder(Design.Palette.playhead, lineWidth: activeColor == color ? 2 : 0)
                        .padding(-4)
                )
                .frame(width: 36, height: Design.Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(activeColor == color ? .isSelected : [])
    }

    private func widthButton(_ name: String, _ width: CGFloat) -> some View {
        Button { drawingState.setLineWidth(width) } label: {
            Capsule()
                .fill(Design.Palette.text)
                .frame(width: 18, height: width + 0.5)
                .frame(width: 38, height: 32)
                .background(
                    activeWidth == width ? Design.Palette.onSurface : Design.Palette.raised,
                    in: RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous)
                )
                .frame(height: Design.Space.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) line")
        .accessibilityAddTraits(activeWidth == width ? .isSelected : [])
    }
}

// MARK: - Drawing hints

extension DrawingState {
    /// One line on what the chosen tool does, shown on the video while drawing
    var hint: String {
        if selectedID != nil {
            return snapsToJoints ? "Drag a point · snaps to joints" : "Drag a point to adjust"
        }
        return switch currentTool {
        case .select: "Tap a drawing to edit it"
        case .line, .arrow: snapsToJoints ? "Drag · snaps to joints" : "Drag to draw"
        case .angle: "Drag out from the corner"
        case .rectangle, .circle: "Drag to draw"
        case .freehand: "Draw with your finger"
        case .plane: snapsToJoints ? "Ball to hands · snaps to both" : "Drag from ball to hands"
        case .hLine, .vLine: snapsToJoints ? "Tap · snaps to joints" : "Tap or drag to place"
        }
    }
}
