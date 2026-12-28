// MARK: - SessionReadoutSheet.swift

// FlushedGolf - What one session showed: the coach's readout (stage 2 of
// Docs/COACH_PLAN_2026-12-07.md; the owner, 8 Dec 2026: "Yes")
//
// Counted by `SessionReadout` from what each swing's preview stores. Nothing is stored for it.
// Its sentences are coach text: an App Store build shows only those a golf coach has reviewed,
// which leaves it the plain counts until then.

import FlushedGolfCore
import SwiftData
import SwiftUI

struct SessionReadoutSheet: View {
    /// Every swing of the session
    let swings: [RecordedSwing]
    /// "Sun, 6 Dec · 13:49 – 13:51"
    let when: String
    let previews: SwingPreviewStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        let focus = TrainingFocusStore.active(in: modelContext)?.focus
        let result = SessionReadout.read(swings.map(state), focus: focus)
        let audience = CoachPreview.audience
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.gap) {
                Text(when)
                    .font(Design.TextStyle.detail)
                    .foregroundStyle(Design.Palette.secondText)
                    .padding(.horizontal, 4)

                DesignGroup {
                    DesignRow(title: Self.saved(result.swings)) { EmptyView() }
                    if let tally = result.focus, let focus {
                        DesignRow(title: TrainingRules.title(focus), subtitle: "Your focus") {
                            DesignRowValue(text: "\(tally.met) of \(tally.judged) counted", opens: false)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                part("What stood out", [result.stoodOut], audience)
                part("Not checked", [result.notChecked, result.howToFilm], audience)
                part("Tempo", [result.tempo], audience)
                part("Next time", [result.nextTime], audience)
                part("Still analysing", [result.stillAnalysing], audience)

                CoachPreviewNote(shows: result.sentences(for: audience).contains { !$0.isReviewed })
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, Design.Space.tight)
            .padding(.bottom, 24)
        }
        .designSheet(title: "Session Readout") { dismiss() }
        .accessibilityIdentifier("readout")
        .task(id: swings.map(\.isProcessing)) {
            // A swing scrolled past on Swings may have no preview of this version yet
            for swing in swings {
                previews.prepare(swing, aspect: RepMeasures.aspect(of: swing), modelContext: modelContext)
            }
        }
    }

    /// One part of the readout: its sentences this build may show, or nothing
    @ViewBuilder
    private func part(_ title: String, _ sentences: [CoachSentence?], _ audience: CoachAudience) -> some View {
        let shown = sentences.compactMap { $0 }.filter { $0.isShown(to: audience) }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(Design.TextStyle.note.weight(.semibold))
                    .foregroundStyle(Design.Palette.secondText)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(shown.enumerated()), id: \.offset) { index, sentence in
                    Text(sentence.text)
                        .font(Design.TextStyle.body)
                        .foregroundStyle(index == 0 ? Design.Palette.text : Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .designCard()
            .accessibilityIdentifier("readout.\(title)")
        }
    }

    static func saved(_ count: Int) -> String {
        count == 1 ? "1 swing" : "\(count) swings"
    }

    /// How far the swing's analysis has got, and what it measured
    private func state(_ swing: RecordedSwing) -> SessionReadout.Swing {
        Self.state(
            isProcessing: swing.isProcessing,
            hasAnalysis: swing.analysisCache != nil || swing.clubs != nil,
            failed: swing.analysisFailure != nil,
            preview: previews.preview(for: swing),
            view: swing.cameraView
        )
    }

    static func state(isProcessing: Bool, hasAnalysis: Bool, failed: Bool, preview: SwingPreview?, view: DetectedCameraView) -> SessionReadout.Swing {
        if isProcessing { return .analysing }
        if let preview {
            guard preview.foundSwing, let measure = preview.measure else { return .noSwing }
            return .measured(measure, view: view)
        }
        // Analysed with nothing to show for it, or its preview is being made, or it waits its turn
        return failed ? .noSwing : .analysing
    }
}
