// MARK: - ReviewLayers.swift

// FlushedGolf - What is drawn over the swing: the club path, the body, the plane line, the spine
// angle, the phase marks and your own drawings
//
// R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn on the canvas (R3, "Review: layers"). The
// switches and what they do are unchanged; the sheet closes at the leading side.

import SwiftUI

struct ReviewLayersSheet: View {
    @Binding var showClubPath: Bool
    /// The path coloured by speed; otherwise by part of the swing (back, down, after)
    @Binding var showBody: Bool
    @Binding var showSwingPlane: Bool
    @Binding var showSpineAngle: Bool
    @Binding var showPhaseMarks: Bool
    @Bindable var drawingState: DrawingState

    let hasClubPath: Bool
    let hasBody: Bool
    let canShowSwingPlane: Bool
    let hasPhases: Bool
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            DesignGroup {
                layer(
                    "Club Path",
                    hasClubPath ? "Coloured by speed: pale where slow, orange where fast" : "No club tracked in this swing",
                    .clubPath, isOn: $showClubPath, available: hasClubPath
                )
                layer("Body", hasBody ? "Skeleton and joints" : "No body found in this swing", .golfer, isOn: $showBody, available: hasBody)
                layer(
                    "Swing Plane", canShowSwingPlane ? Self.planeDetail : "From behind only",
                    .angle, isOn: $showSwingPlane, available: canShowSwingPlane
                )
                layer(
                    "Spine Angle", hasBody ? "Hips to shoulders against vertical, every frame" : "Needs the body",
                    .spine, isOn: $showSpineAngle, available: hasBody
                )
                layer(
                    "Phase Marks", hasPhases ? "Takeaway, top, impact and finish" : "No phases found in this swing",
                    .phaseMarks, isOn: $showPhaseMarks, available: hasPhases
                )
                layer("Drawings", drawingsDetail, .draw, isOn: $drawingState.showsAnnotations, available: drawingState.hasElements)
            }
            .padding(Design.Space.margin)
        }
        .designSheet(title: "Layers", onClose: onClose)
    }

    /// What the two plane lines are (users' feedback, 28 Nov 2026: they weren't sure what the
    /// dashed and dotted lines meant). The same words name them on the picture.
    static let planeDetail = "Dashed: the club's angle at address. Dotted: the top of the plane, through your shoulders. Swing between them."

    private var drawingsDetail: String {
        let count = drawingState.annotations.count
        return switch count {
        case 0: "None yet. Tap Draw on the video."
        case 1: "1 on this swing"
        default: "\(count) on this swing"
        }
    }

    private func layer(_ title: String, _ detail: String, _ symbol: Design.Symbol, isOn: Binding<Bool>, available: Bool) -> some View {
        DesignRow(title: title, subtitle: detail, symbol: symbol, tint: available ? Design.Palette.text : Design.Palette.secondText) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(Design.Palette.accent)
                .disabled(!available)
        }
        .opacity(available ? 1 : 0.6)
    }
}
