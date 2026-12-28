// MARK: - ComponentSnapshotTests.swift

// FlushedGolf - Pictures of the app's own cards and rows, compared with kept references
// (`SnapshotPictures`). Each is drawn from made-up data: no video, no library.

import FlushedGolfCore
import SwiftData
import SwiftUI
import Testing
@testable import FlushedGolf

// MARK: - ReviewVerdictCardSnapshotTests

/// The review's first card for a swing to keep and for one to work on: no fixture swing on the
/// simulator gives a "Work On" card (7 Dec 2026). Drawn without the swing's stills, which need footage.
@Suite("Review verdict card")
@MainActor
struct ReviewVerdictCardSnapshotTests {
    @Test("The card for a swing to keep and for one to work on, at normal and largest text", arguments: [3.0, 2.0])
    func draws(ratio: Double) throws {
        let observations = SwingObservations(tempo: .init(ratio: ratio, backswing: 0.75, downswing: 0.75 / ratio))
        let written = SwingCoaching.written(for: observations)
        #expect((written.focus == .keep) == (ratio == 3.0))
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        for (size, label, height) in [(DynamicTypeSize.medium, "normal", 900.0), (.accessibility5, "largest", 2200.0)] {
            let view = ScrollView {
                ReviewFindingsContent(observations: observations, stills: ReviewStills(), onOpenTempoTrainer: {})
                    .padding()
            }
            .background(Design.Palette.ground)
            .modelContainer(container)
            SnapshotPictures.check(
                view, named: "review-card-\(written.focus == .keep ? "keep" : "work")-\(label)",
                size: CGSize(width: 402, height: height), dynamicTypeSize: size
            )
        }
    }
}

// MARK: - ReviewOwnTempoSnapshotTests

/// The review of a swing with nothing standing out but a tempo well off the golfer's own usual: the
/// tip is at the top in place of "Keep this one." and is not said again in the card below
/// (25 Dec 2026). The fixture library is too small to have a usual.
@Suite("Review card off the golfer's own tempo")
@MainActor
struct ReviewOwnTempoSnapshotTests {
    @Test("The tip against the golfer's own usual, at normal and largest text")
    func draws() throws {
        let observations = SwingObservations(tempo: .init(ratio: 2.5, backswing: 0.75, downswing: 0.3), pathMissing: .faceOn, planeMissing: .faceOn)
        let day = Date(timeIntervalSince1970: 1_796_000_000)
        func sample(_ index: Double, _ back: Double) -> TempoAgainstOwn.Sample {
            .init(id: UUID(), recordedAt: day.addingTimeInterval(-index * 60), ratio: back / 0.3, backswing: back, downswing: 0.3, view: .faceOn)
        }
        let own = TempoAgainstOwn.make(this: sample(0, 0.75), others: (1 ... 6).map { sample(Double($0), 0.99) })
        #expect(own.cue != nil)
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        for (size, label, height) in [(DynamicTypeSize.medium, "normal", 1100.0), (.accessibility5, "largest", 2600.0)] {
            let view = ScrollView {
                ReviewFindingsContent(observations: observations, stills: ReviewStills(), againstOwn: own, onOpenTempoTrainer: {})
                    .padding()
            }
            .background(Design.Palette.ground)
            .modelContainer(container)
            SnapshotPictures.check(
                view, named: "review-card-own-\(label)", size: CGSize(width: 402, height: height), dynamicTypeSize: size
            )
        }
    }
}

// MARK: - CallItFirstSnapshotTests

/// "Was that a good one?" over the camera, with what each button does
@Suite("Call it first")
@MainActor
struct CallItFirstSnapshotTests {
    @Test("The question with its buttons, at normal and largest text")
    func question() {
        for (size, label) in [(DynamicTypeSize.medium, "normal"), (.accessibility5, "largest")] {
            SnapshotPictures.check(
                CallItFirstOverlay(number: 7, showsButtonHint: true) { _ in }.transaction { $0.disablesAnimations = true },
                named: "call-it-first-\(label)", size: CGSize(width: 402, height: 600), dynamicTypeSize: size
            )
        }
    }
}

// MARK: - MeasurementCardSnapshotTests

/// The card beside a measurement, folded as it first shows
@Suite("Measurement card")
@MainActor
struct MeasurementCardSnapshotTests {
    @Test("The tempo card of a quick backswing, at normal and largest text")
    func tempoCard() throws {
        let observations = SwingObservations(tempo: .init(ratio: 2.0, backswing: 0.6, downswing: 0.3))
        let card = try #require(MeasurementCards.tempo(observations, for: .owner))
        for (size, label, height) in [(DynamicTypeSize.medium, "normal", 360.0), (.accessibility5, "largest", 1100.0)] {
            let view = ScrollView { MeasurementCardView(card: card).padding() }
                .background(Design.Palette.ground)
            SnapshotPictures.check(
                view, named: "measurement-card-tempo-\(label)", size: CGSize(width: 402, height: height), dynamicTypeSize: size
            )
        }
    }
}

// MARK: - ImportSourceSheetSnapshotTests

/// The Import tab's question: Photos or Files
@Suite("Import sheet")
@MainActor
struct ImportSourceSheetSnapshotTests {
    @Test("Where a video comes from, at normal and largest text")
    func sheet() {
        for (size, label, height) in [(DynamicTypeSize.medium, "normal", 260.0), (.accessibility5, "largest", 520.0)] {
            SnapshotPictures.check(
                ImportSourceSheet { _ in }, named: "import-sheet-\(label)",
                size: CGSize(width: 402, height: height), dynamicTypeSize: size
            )
        }
    }
}

// MARK: - SwingRowSnapshotTests

/// A swing as a row on Swings: its tile and the two lines its own screen rests on
@Suite("Swings row")
@MainActor
struct SwingRowSnapshotTests {
    @Test("A row with what the swing showed and what to work on, at normal and largest text")
    func row() throws {
        let container = try ModelContainer(
            for: RecordedSwing.self, TrainingFocus.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let swing = RecordedSwing(videoURL: URL(fileURLWithPath: "/tmp/snapshot-row.mov"), frameRate: 240, duration: 3)
        swing.recordedAt = Date(timeIntervalSince1970: 1_796_000_000)
        swing.club = "driver"
        var preview = SwingPreview(path: [], speeds: [], measure: RepMeasure(tempoRatio: 2.0))
        preview.club = swing.club
        preview.finding = "Tempo 2 to 1: a quick backswing."
        preview.action = "Smooth back, then let it go."
        swing.previewData = try JSONEncoder().encode(preview)
        container.mainContext.insert(swing)
        for (size, label, height) in [(DynamicTypeSize.medium, "normal", 220.0), (.accessibility5, "largest", 700.0)] {
            let view = VStack(spacing: 0) {
                SwingTile(swing: swing, number: 2, previews: SwingPreviewStore(), asRow: true).padding()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .background(Design.Palette.ground)
            .modelContainer(container)
            SnapshotPictures.check(view, named: "swings-row-\(label)", size: CGSize(width: 402, height: height), dynamicTypeSize: size)
        }
    }
}

// MARK: - SnapshotComparisonTests

/// The comparison itself: it must tell a changed picture from the same one
@Suite("Snapshot comparison")
@MainActor
struct SnapshotComparisonTests {
    private func picture(_ text: String) -> Data {
        SnapshotRenderer.render(
            Text(text).font(.title).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black),
            size: CGSize(width: 300, height: 120)
        )
    }

    @Test("The same view drawn twice is the same picture; another word is not")
    func tellsAChange() throws {
        let same = try #require(SnapshotPictures.differingPixels(picture("4 of 5 last session"), picture("4 of 5 last session")))
        #expect(same == 0)
        let changed = try #require(SnapshotPictures.differingPixels(picture("4 of 5 last session"), picture("1 of 5 last session")))
        #expect(changed > SnapshotPictures.allowedPixels, "one changed digit is over the allowance: \(changed) pixels")
        let bigger = SnapshotRenderer.render(Text("x"), size: CGSize(width: 300, height: 140))
        #expect(SnapshotPictures.differingPixels(picture("x"), bigger) == nil, "another size is never the same picture")
        #expect(!SnapshotPictures.isBlank(picture("x")))
        #expect(SnapshotPictures.isBlank(SnapshotRenderer.render(Color.black, size: CGSize(width: 300, height: 120))), "one flat colour is no drawing")
    }
}
